import Foundation
import IOKit
import IOKit.hid

enum LegionUSB {
    static let vendorID = 0x048D  // ITE Tech
    static let usagePage = 0xFF89
    static let usage = 0x00CC
    static let reportID: UInt8 = 0xCC
    /// Fn+Space cycles five presets (byte 1 of the 0xCC feature report, 0-4). Preset index 3
    /// ("preset 4") is the software slot: any 0xCC write is stored there and switches the
    /// keyboard to it; the other four are presets stored in the keyboard (measured on c995).
    static let softwarePreset = 3

    /// 4-zone controllers known to upstream L5P-Keyboard-RGB.
    static let models: [Int: String] = [
        0xC995: "Legion Pro 2024", 0xC994: "Legion 2024", 0xC993: "LOQ 2024",
        0xC985: "Legion Pro 2023", 0xC984: "Legion 2023", 0xC983: "LOQ 2023",
        0xC975: "Legion 2022", 0xC973: "IdeaPad Gaming 2022",
        0xC965: "Legion 2021", 0xC963: "IdeaPad Gaming 2021",
        0xC955: "Legion 2020",
    ]
}

// IOReturn codes are function-like macros that Swift does not import.
let kIOReturnNotPermittedCode = IOReturn(bitPattern: 0xE000_02E2)
let kIOReturnNotPrivilegedCode = IOReturn(bitPattern: 0xE000_02C1)

enum HardwareEffect: Equatable {
    case staticColor, breath, smooth, wave(Direction)
}

/// Everything the controller takes in one feature report.
struct HardwareState: Equatable {
    var effect: HardwareEffect = .staticColor
    var speed: UInt8 = 1
    var brightness: UInt8 = 1
    var colors = [UInt8](repeating: 0, count: 12)

    var showsColors: Bool { effect == .staticColor || effect == .breath }

    /// The 33-byte feature report: CC 16, effect, speed 1-4, brightness 1-2,
    /// R G B for zones 1-4, and the wave direction flag at byte 18 (right) or 19 (left).
    var report: [UInt8] {
        var r = [UInt8](repeating: 0, count: 33)
        r[0] = LegionUSB.reportID
        r[1] = 0x16
        switch effect {
        case .staticColor: r[2] = 0x01
        case .breath: r[2] = 0x03
        case .smooth: r[2] = 0x06
        case .wave(let direction):
            r[2] = 0x04
            r[direction == .left ? 19 : 18] = 0x01
        }
        r[3] = min(max(speed, 1), 4)
        r[4] = min(max(brightness, 1), 2)
        if showsColors {
            for i in 0..<min(colors.count, 12) { r[5 + i] = colors[i] }
        }
        return r
    }
}

/// Finds the 4-zone RGB controller and sends it feature reports.
final class KeyboardDevice {
    struct Info: Equatable {
        let productID: Int
        let product: String
        let overUSB: Bool

        var model: String { LegionUSB.models[productID] ?? "unlisted model" }
        var usbID: String { String(format: "048d:%04x", productID) }
    }

    /// How reports reach the controller.
    private enum Transport {
        /// HID SET_REPORT as a USB control transfer to `interface`. Needs no open,
        /// so no Input Monitoring (the controller's HID interface is also a keyboard).
        case usb(OpaquePointer, interface: UInt16)
        /// IOHIDDeviceSetReport, for a controller that is not a USB device.
        case hid(IOHIDDevice)
    }

    /// Prints reports instead of sending them.
    var dryRun = false
    /// Called on the main thread when the controller appears or goes away.
    var onChange: ((Info?) -> Void)?
    /// Called on the sending thread with every state that reached the keyboard.
    var onSend: ((HardwareState) -> Void)?
    /// Called on the main thread with the new preset (0-4) after Fn+Space.
    var onPresetChange: ((Int) -> Void)?

    private(set) var info: Info?
    private(set) var lastError: String?
    /// The last open failed for lack of Input Monitoring permission.
    private(set) var needsPermission = false

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let lock = NSLock()
    private var device: IOHIDDevice?
    private var transport: Transport?
    private var lastReport: [UInt8]?
    private var knownPreset: Int?
    /// Writes stop after Fn+Space picked another preset, until `resumeWrites`.
    private var paused = false

    init() {
        let matching: [String: Int] = [
            kIOHIDVendorIDKey: LegionUSB.vendorID,
            kIOHIDDeviceUsagePageKey: LegionUSB.usagePage,
            kIOHIDDeviceUsageKey: LegionUSB.usage,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
    }

    /// One-off lookup, enough for the command line.
    @discardableResult
    func connect() -> Bool {
        if dryRun {
            info = Info(productID: 0xC995, product: "dry run", overUSB: true)
            return true
        }
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !devices.isEmpty else {
            lastError = "No 4-zone RGB controller found (USB 048d:c9xx with HID usage page 0xFF89)."
            return false
        }
        let known = devices.first { LegionUSB.models[Self.productID(of: $0)] != nil }
        return attach(known ?? devices.first!)
    }

    /// Follows the controller across hot plugs, on the main run loop.
    func watch() {
        if dryRun {
            connect()
            onChange?(info)
            return
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            let me = Unmanaged<KeyboardDevice>.fromOpaque(context!).takeUnretainedValue()
            if me.attach(device) { me.onChange?(me.info) } else { me.onChange?(nil) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            Unmanaged<KeyboardDevice>.fromOpaque(context!).takeUnretainedValue().detach(device)
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }

    /// Makes the next send go out even if it repeats the last report
    /// (for example after Fn+Space changed the lights behind our back).
    func invalidate() {
        lock.withLock { lastReport = nil }
    }

    /// The keyboard preset Fn+Space selects (0-4), as last read from the controller.
    var preset: Int? { lock.withLock { knownPreset } }

    /// Reads the preset now. If Fn+Space moved to one of the keyboard's own presets, writes
    /// pause (so that preset stays on the keys); any change goes to `onPresetChange`.
    func checkPreset() {
        let changed: Int? = lock.withLock { updatePreset() }
        if let changed { DispatchQueue.main.async { self.onPresetChange?(changed) } }
    }

    /// Lets writes through again after a preset change, e.g. once the app applies something.
    func resumeWrites() {
        lock.withLock {
            paused = false
            lastReport = nil
        }
    }

    /// Byte 1 of the controller's 0xCC feature report is the active Fn+Space preset.
    private func readPreset() -> Int? {
        guard case .usb(let usb, let interface) = transport else { return nil }
        var bytes = [UInt8](repeating: 0, count: 33)
        var length = UInt16(bytes.count)
        guard LRGBUSBGetReport(usb, interface, 3, LegionUSB.reportID, &bytes, &length) == kIOReturnSuccess,
              length >= 2, bytes[0] == LegionUSB.reportID else { return nil }
        return Int(bytes[1])
    }

    /// Call with the lock held. Returns the new preset when it changed.
    private func updatePreset() -> Int? {
        guard let now = readPreset() else { return nil }
        defer { knownPreset = now }
        guard let old = knownPreset, old != now else { return nil }
        if now != LegionUSB.softwarePreset { paused = true }
        return now
    }

    /// Sends one state; a report identical to the previous one is skipped.
    @discardableResult
    func send(_ state: HardwareState) -> Bool {
        let report = state.report
        var presetChange: Int?
        let sent: Bool = lock.withLock {
            if report == lastReport { return true }
            if dryRun {
                print(report.map { String(format: "%02x", $0) }.joined(separator: " "))
                lastReport = report
                return true
            }
            guard let transport, !paused else { return false }
            // Check the preset before every write, so an effect does not paint over
            // a preset picked with Fn+Space.
            if let changed = updatePreset() {
                presetChange = changed
                // Arriving on the software slot (our own write does that too) is fine.
                if changed != LegionUSB.softwarePreset { return false }
            }
            var bytes = report
            let result: IOReturn
            switch transport {
            case .usb(let usb, let interface):
                result = LRGBUSBSetReport(usb, interface, 3, LegionUSB.reportID, &bytes, UInt16(bytes.count))
            case .hid(let device):
                result = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(LegionUSB.reportID), &bytes, bytes.count)
            }
            guard result == kIOReturnSuccess else {
                lastReport = nil
                lastError = String(format: "Writing to the keyboard failed (IOReturn 0x%08x).", result)
                return false
            }
            lastReport = report
            return true
        }
        if let presetChange { DispatchQueue.main.async { self.onPresetChange?(presetChange) } }
        if sent { onSend?(state) }
        return sent
    }

    private func attach(_ newDevice: IOHIDDevice) -> Bool {
        if lock.withLock({ device == newDevice }) { return true }
        let newTransport: Transport
        if let (usb, interface) = Self.usbControlPipe(for: newDevice) {
            newTransport = .usb(usb, interface: interface)
        } else {
            let result = IOHIDDeviceOpen(newDevice, IOOptionBits(kIOHIDOptionsTypeNone))
            guard result == kIOReturnSuccess else {
                // Interfaces that also carry keyboard collections need Input Monitoring.
                needsPermission = result == kIOReturnNotPermittedCode || result == kIOReturnNotPrivilegedCode
                if needsPermission { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
                lastError = needsPermission
                    ? "macOS refused access to the keyboard controller. Allow Legion RGB (or your terminal, for the command line) under System Settings > Privacy & Security > Input Monitoring, then try again."
                    : String(format: "Could not open the keyboard controller (IOReturn 0x%08x).", result)
                return false
            }
            newTransport = .hid(newDevice)
        }
        needsPermission = false
        lock.withLock {
            Self.release(transport)
            device = newDevice
            transport = newTransport
            lastReport = nil
        }
        let product = IOHIDDeviceGetProperty(newDevice, kIOHIDProductKey as CFString) as? String ?? "ITE Device"
        var overUSB = false
        if case .usb = newTransport { overUSB = true }
        info = Info(productID: Self.productID(of: newDevice), product: product, overUSB: overUSB)
        lastError = nil
        return true
    }

    private func detach(_ oldDevice: IOHIDDevice) {
        let wasOurs: Bool = lock.withLock {
            guard device == oldDevice else { return false }
            Self.release(transport)
            device = nil
            transport = nil
            lastReport = nil
            knownPreset = nil
            return true
        }
        guard wasOurs else { return }
        info = nil
        onChange?(nil)
    }

    private static func release(_ transport: Transport?) {
        if case .usb(let usb, _) = transport { LRGBUSBDeviceRelease(usb) }
    }

    /// The USB device above a HID interface, and that interface's number.
    private static func usbControlPipe(for device: IOHIDDevice) -> (OpaquePointer, UInt16)? {
        var entry = IOHIDDeviceGetService(device)
        guard entry != 0 else { return nil }
        IOObjectRetain(entry)
        var interface: UInt16?
        while entry != 0 {
            if interface == nil, IOObjectConformsTo(entry, "IOUSBHostInterface") != 0 {
                let number = IORegistryEntryCreateCFProperty(entry, "bInterfaceNumber" as CFString, kCFAllocatorDefault, 0)
                interface = (number?.takeRetainedValue() as? NSNumber)?.uint16Value
            }
            if IOObjectConformsTo(entry, "IOUSBHostDevice") != 0 {
                defer { IOObjectRelease(entry) }
                guard let interface, let usb = LRGBUSBDeviceCreate(entry) else { return nil }
                return (usb, interface)
            }
            var parent: io_registry_entry_t = 0
            let result = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            guard result == KERN_SUCCESS else { return nil }
            entry = parent
        }
        return nil
    }

    /// Reads the controller's 0xCC feature report back (it answers with its USB IDs),
    /// to prove the control pipe works. For `legionrgb status`.
    func probe() -> String? {
        lock.withLock {
            guard case .usb(let usb, let interface) = transport else { return nil }
            var bytes = [UInt8](repeating: 0, count: 33)
            var length = UInt16(bytes.count)
            let result = LRGBUSBGetReport(usb, interface, 3, LegionUSB.reportID, &bytes, &length)
            guard result == kIOReturnSuccess else { return String(format: "GET_REPORT failed (IOReturn 0x%08x)", result) }
            return bytes.prefix(Int(length)).map { String(format: "%02x", $0) }.joined(separator: " ")
        }
    }

    private static func productID(of device: IOHIDDevice) -> Int {
        IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
    }

    /// Every ITE HID interface macOS can see, for `legionrgb status`.
    static func iteInterfaces() -> [String] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: LegionUSB.vendorID] as CFDictionary)
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        return devices.map { device -> String in
            let pid = productID(of: device)
            let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "?"
            let pairs = IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Int]] ?? []
            let usages = pairs.map {
                String(format: "%04x:%02x", $0[kIOHIDDeviceUsagePageKey] ?? 0, $0[kIOHIDDeviceUsageKey] ?? 0)
            }
            return String(format: "048d:%04x  %@  usages %@", pid, name, usages.joined(separator: " "))
        }.sorted()
    }
}

/// A stop request an effect loop can wait on.
final class StopToken {
    private let condition = NSCondition()
    private var stopped = false

    var isStopped: Bool {
        condition.lock()
        defer { condition.unlock() }
        return stopped
    }

    func stop() {
        condition.lock()
        stopped = true
        condition.broadcast()
        condition.unlock()
    }

    /// Sleeps for `ms` milliseconds. Returns false, early, once stopped.
    @discardableResult
    func sleep(ms: Int) -> Bool {
        let deadline = Date().addingTimeInterval(Double(max(ms, 0)) / 1000)
        condition.lock()
        defer { condition.unlock() }
        while !stopped, condition.wait(until: deadline) {}
        return !stopped
    }

    func waitUntilStopped() {
        while sleep(ms: 60_000) {}
    }
}

/// The effect thread's handle on the keyboard. It keeps the last state, so each call
/// only changes what it names (upstream's `Keyboard`).
final class Lights {
    let device: KeyboardDevice
    let stop: StopToken
    var state: HardwareState
    /// Reports a problem to the user interface, e.g. a missing permission.
    var onMessage: ((String?) -> Void)?

    init(device: KeyboardDevice, stop: StopToken, state: HardwareState = HardwareState()) {
        self.device = device
        self.stop = stop
        self.state = state
    }

    func refresh() {
        device.send(state)
    }

    func setColors(_ colors: [UInt8]) {
        guard state.showsColors else { return }
        state.colors = Array((colors + Array(repeating: 0, count: 12)).prefix(12))
        refresh()
    }

    func setZone(_ zone: Int, to rgb: [UInt8]) {
        var colors = state.colors
        colors.replaceSubrange(zone * 3..<zone * 3 + 3, with: rgb.prefix(3))
        setColors(colors)
    }

    func setAll(_ rgb: [UInt8]) {
        setColors(Array([[UInt8]](repeating: Array(rgb.prefix(3)), count: 4).joined()))
    }

    /// Fades to `target` in `steps` writes, `delay` ms apart. Returns false when the
    /// effect was stopped or `interrupt` fired before the end.
    @discardableResult
    func transition(to target: [UInt8], steps: Int, delay: Int, interrupt: (() -> Bool)? = nil) -> Bool {
        guard state.showsColors else { return true }
        let target = Array((target + Array(repeating: 0, count: 12)).prefix(12))
        let steps = max(steps, 1)
        let start = state.colors.map(Double.init)
        let delta = (0..<12).map { (Double(target[$0]) - start[$0]) / Double(steps) }
        for step in 1...steps {
            if stop.isStopped || interrupt?() == true { return false }
            state.colors = (0..<12).map { UInt8(clamping: Int((start[$0] + delta[$0] * Double(step)).rounded())) }
            refresh()
            if delay > 0, !stop.sleep(ms: delay) { return false }
        }
        setColors(target)
        return true
    }
}
