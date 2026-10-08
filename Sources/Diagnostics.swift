import Foundation
import IOKit

/// Setup check: what a hackintosh still needs before the lighting works, with the exact fix.
/// Used by the app's Setup section and by `legionrgb doctor`.
enum Diagnostics {
    struct Check {
        enum State { case ok, warning, failed }

        let state: State
        let title: String
        let detail: String
    }

    static let guideURL = URL(string: "https://github.com/Ammarrrrrrr/legion-rgb-macos/blob/main/docs/GUIDE.md")!

    /// Takes about `stabilitySeconds` (watching for the reset loop); call it off the main thread.
    /// `assumeMissing` (a test aid) pretends the controller and its map entry are not there.
    static func run(stabilitySeconds: Double = 2, assumeMissing: Bool = false) -> [Check] {
        var ite = USBDevice.all(vendor: LegionUSB.vendorID)
        if assumeMissing, let rgb = ite.first(where: \.isLightingController) {
            ite = ite.filter { !$0.isLightingController }.map { $0.withoutMapEntry(forPort: rgb.port?.number) }
        }
        guard let rgb = ite.first(where: \.isLightingController) else {
            return [missingController(keys: ite.first, windows: WindowsLogs.sightings())]
        }
        var checks = [visible(rgb)]
        checks.append(stability(of: rgb, seconds: stabilitySeconds))
        checks.append(control())
        return checks
    }

    static func report(_ checks: [Check]) -> String {
        checks.map { check in
            let mark = switch check.state {
            case .ok: "✓"
            case .warning: "!"
            case .failed: "✗"
            }
            let detail = check.detail.split(separator: "\n", omittingEmptySubsequences: false).map { "    " + $0 }.joined(separator: "\n")
            return "\(mark) \(check.title)\n\(detail)"
        }.joined(separator: "\n\n")
    }

    // MARK: Checks

    private static func visible(_ rgb: USBDevice) -> Check {
        var detail = "\(rgb.name), USB \(rgb.usbID) (\(LegionUSB.models[rgb.productID] ?? "unlisted model"))"
        if let port = rgb.port {
            detail += "\non \(port.name) (port \(port.number.map(String.init) ?? "?")\(port.connector == 255 ? ", internal" : ""))"
            if !port.map.isEmpty { detail += " · USB map: \(port.map.count) of 15 ports" }
        }
        return Check(state: .ok, title: "RGB controller visible to macOS", detail: detail)
    }

    private static func missingController(keys: USBDevice?, windows: [WindowsLogs.Sighting]) -> Check {
        var lines: [String] = []
        if let keys {
            lines.append("macOS sees the keyboard (\(keys.usbID), \(keys.name)) but not the 4-zone RGB controller (048d:c9xx).")
            lines.append("On a hackintosh this means the controller's internal USB port is not in your USB map.")
        } else {
            lines.append("macOS sees no ITE (048d) USB device at all. This is not a Legion with an ITE keyboard, or your USB map leaves out the keyboard's ports too.")
        }

        // Where Windows saw it, on the same root hub as the keys.
        let rgbSightings = windows.filter { LegionUSB.models[$0.productID] != nil }
        let keySighting = keys.flatMap { k in windows.first { $0.productID == k.productID } }
        let rgbPort = rgbSightings.first { $0.hub == keySighting?.hub } ?? rgbSightings.first
        if let rgbPort {
            var line = String(format: "Windows saw the controller (048d:%04x) on root hub port %d", rgbPort.productID, rgbPort.port)
            if let keySighting, keySighting.hub == rgbPort.hub {
                line += ", on the same USB controller as the keyboard (port \(keySighting.port))"
                if let macPort = keys?.port?.number, macPort == keySighting.port { line += ", which matches what macOS shows" }
            }
            lines.append(line + ".")
        } else {
            lines.append("Find its port: Windows' USBToolBox lists it as a USB Composite Device (VID 048D, PID C9xx) on its port, or see step 2 of the guide.")
        }

        // The map entry to add.
        if let map = keys?.port?.map, !map.isEmpty {
            let used = map.keys.sorted()
            lines.append("Your USB map has \(map.count) of 15 ports: \(used.joined(separator: " ")).")
            if map.count >= 15 {
                let lanes = map.filter { $0.key.hasPrefix("SS") && $0.value.connector == 3 }.keys.sorted()
                lines.append("macOS allows 15 per controller, so remove one first. The cheapest is the USB 3 lane of a USB-A socket (it keeps working at USB 2 speed): \(lanes.isEmpty ? "an SS port" : lanes.joined(separator: ", ")).")
            }
            if let port = rgbPort?.port {
                let name = (1...99).map { String(format: "HS%02d", $0) }.first { map[$0] == nil } ?? "HS99"
                let bytes = withUnsafeBytes(of: UInt32(port).littleEndian, Array.init)
                let hex = bytes.map { String(format: "%02x", $0) }.joined()
                let base64 = Data(bytes).base64EncodedString()
                lines.append("Add the controller's port as Internal: \(name) = port <\(hex)>, UsbConnector 255. With USBToolBox's UTBMap.kext:")
                lines.append("  plutil -insert IOKitPersonalities.XHCI.IOProviderMergeProperties.ports.\(name) -xml '<dict><key>UsbConnector</key><integer>255</integer><key>port</key><data>\(base64)</data></dict>' EFI/OC/Kexts/UTBMap.kext/Contents/Info.plist")
                if let highest = map.values.compactMap(\.number).max(), port > highest {
                    let count = Data(withUnsafeBytes(of: UInt32(port).littleEndian, Array.init)).base64EncodedString()
                    lines.append("  plutil -replace IOKitPersonalities.XHCI.IOProviderMergeProperties.port-count -data \(count) EFI/OC/Kexts/UTBMap.kext/Contents/Info.plist")
                }
            }
        }
        lines.append("Then reboot and run this check again.")
        return Check(state: .failed, title: "RGB controller not visible to macOS", detail: lines.joined(separator: "\n"))
    }

    private static func stability(of rgb: USBDevice, seconds: Double) -> Check {
        Thread.sleep(forTimeInterval: seconds)
        let again = USBDevice.all(vendor: LegionUSB.vendorID).first(where: \.isLightingController)
        let stable = again?.registryID == rgb.registryID
        let current = again ?? rgb

        if let fix = current.interfaces.first(where: { $0.drivers == ["IOService"] }) {
            return Check(state: stable ? .ok : .warning, title: stable ? "Controller stable" : "Controller still resetting",
                         detail: "LegionRGBUSBFix.kext is active on interface \(fix.number).")
        }
        if stable {
            return Check(state: .ok, title: "Controller stable", detail: "No reset loop; LegionRGBUSBFix.kext is not needed.")
        }

        // The loop comes from a HID interface with an interrupt IN endpoint but no input reports.
        let quiet = current.interfaces.first { $0.isHID && $0.maxInputReportSize == 0 }
        var lines = ["The controller drops off USB and comes back (a new registry entry within \(Int(seconds)) s): macOS keeps polling an interface that never answers, then resets the device."]
        lines.append("Fix: copy LegionRGBUSBFix.kext to EFI/OC/Kexts, add it to config.plist (Kernel > Add, or ProperTree's OC Snapshot) and reboot.")
        if let quiet, current.productID != 0xC995 || quiet.number != 1 {
            lines.append("Your controller differs from the tested one: in the kext's Info.plist set idProduct to \(current.productID) and bInterfaceNumber to \(quiet.number).")
        }
        return Check(state: .failed, title: "Controller keeps resetting", detail: lines.joined(separator: "\n"))
    }

    private static func control() -> Check {
        let device = KeyboardDevice()
        guard device.connect(), let info = device.info else {
            return Check(state: .failed, title: "Lighting control", detail: device.lastError ?? "The controller could not be opened.")
        }
        guard info.overUSB else {
            return Check(state: .warning, title: "Lighting control", detail: "Not a USB device, so it goes through IOHID and needs Input Monitoring.")
        }
        guard let reply = device.probe(), !reply.contains("failed") else {
            return Check(state: .failed, title: "Lighting control", detail: "The controller did not answer a USB request: \(device.probe() ?? "no reply").")
        }
        return Check(state: .ok, title: "Lighting control", detail: "The controller answers over USB (\(reply)); no permission needed.")
    }
}

/// A snapshot of one USB device in the I/O Registry.
struct USBDevice {
    struct Port {
        let name: String
        let number: Int?
        let connector: Int?
        /// The USB map merged into the controller (USBToolBox / USBMap), by port name.
        let map: [String: (number: Int?, connector: Int?)]
    }

    struct Interface {
        let number: Int
        let usages: [String]
        let maxInputReportSize: Int
        let drivers: [String]
        var isHID: Bool { !usages.isEmpty }
    }

    let registryID: UInt64
    let productID: Int
    let name: String
    let port: Port?
    let interfaces: [Interface]

    var usbID: String { String(format: "048d:%04x", productID) }
    var isLightingController: Bool {
        LegionUSB.models[productID] != nil
            || interfaces.contains { $0.usages.contains(String(format: "%04x:%02x", LegionUSB.usagePage, LegionUSB.usage)) }
    }

    func withoutMapEntry(forPort number: Int?) -> USBDevice {
        guard let port else { return self }
        let map = port.map.filter { $0.value.number != number }
        return USBDevice(registryID: registryID, productID: productID, name: name,
                         port: Port(name: port.name, number: port.number, connector: port.connector, map: map),
                         interfaces: interfaces)
    }

    private init(registryID: UInt64, productID: Int, name: String, port: Port?, interfaces: [Interface]) {
        self.registryID = registryID
        self.productID = productID
        self.name = name
        self.port = port
        self.interfaces = interfaces
    }

    static func all(vendor: Int) -> [USBDevice] {
        // USB matching rejects idVendor on its own, so match the class and filter here.
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var devices: [USBDevice] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            if Registry.int(entry, "idVendor") == vendor { devices.append(USBDevice(entry)) }
            IOObjectRelease(entry)
        }
        return devices
    }

    private init(_ entry: io_registry_entry_t) {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(entry, &id)
        registryID = id
        productID = Registry.int(entry, "idProduct") ?? 0
        name = Registry.string(entry, "USB Product Name") ?? Registry.name(entry)
        interfaces = Registry.children(entry).compactMap { child in
            defer { IOObjectRelease(child) }
            guard IOObjectConformsTo(child, "IOUSBHostInterface") != 0, let number = Registry.int(child, "bInterfaceNumber") else { return nil }
            var usages: [String] = []
            var maxInput = 0
            var drivers: [String] = []
            for driver in Registry.children(child) {
                drivers.append(Registry.className(driver))
                if let pairs = Registry.property(driver, "DeviceUsagePairs") as? [[String: Int]] {
                    usages += pairs.map { String(format: "%04x:%02x", $0["DeviceUsagePage"] ?? 0, $0["DeviceUsage"] ?? 0) }
                    maxInput = Registry.int(driver, "MaxInputReportSize") ?? 0
                }
                IOObjectRelease(driver)
            }
            return Interface(number: number, usages: usages, maxInputReportSize: maxInput, drivers: drivers)
        }.sorted { $0.number < $1.number }

        // Device -> its port -> the controller -> the controller's PCI device (holds the merged map).
        guard let portEntry = Registry.parent(entry), IOObjectConformsTo(portEntry, "AppleUSBHostPort") != 0 else {
            port = nil
            return
        }
        defer { IOObjectRelease(portEntry) }
        var map: [String: (number: Int?, connector: Int?)] = [:]
        var ancestor = Registry.parent(portEntry)
        var depth = 0
        while let node = ancestor, depth < 3 {
            if let ports = Registry.property(node, "ports") as? [String: [String: Any]] {
                for (name, info) in ports {
                    map[name] = (Registry.littleEndian(info["port"] as? Data), info["UsbConnector"] as? Int)
                }
            }
            ancestor = map.isEmpty ? Registry.parent(node) : nil
            IOObjectRelease(node)
            depth += 1
        }
        if let node = ancestor { IOObjectRelease(node) }
        port = Port(name: Registry.name(portEntry),
                    number: Registry.littleEndian(Registry.property(portEntry, "port") as? Data),
                    connector: Registry.int(portEntry, "UsbConnector"),
                    map: map)
    }
}

/// Small I/O Registry helpers (every returned entry must be released).
private enum Registry {
    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func int(_ entry: io_registry_entry_t, _ key: String) -> Int? { (property(entry, key) as? NSNumber)?.intValue }
    static func string(_ entry: io_registry_entry_t, _ key: String) -> String? { property(entry, key) as? String }

    static func littleEndian(_ data: Data?) -> Int? {
        guard let data, !data.isEmpty else { return nil }
        return data.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
    }

    static func name(_ entry: io_registry_entry_t) -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        IORegistryEntryGetName(entry, &buffer)
        return String(cString: buffer)
    }

    static func className(_ entry: io_registry_entry_t) -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        IOObjectGetClass(entry, &buffer)
        return String(cString: buffer)
    }

    static func parent(_ entry: io_registry_entry_t) -> io_registry_entry_t? {
        var parent: io_registry_entry_t = 0
        return IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS ? parent : nil
    }

    static func children(_ entry: io_registry_entry_t) -> [io_registry_entry_t] {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var children: [io_registry_entry_t] = []
        while case let child = IOIteratorNext(iterator), child != 0 { children.append(child) }
        return children
    }
}

/// Windows logs every USB device it has seen, with the root hub port at the end of the
/// instance ID (`USB\VID_048D&PID_C995\5&14d9a93&0&1` is port 1). Readable from macOS
/// when the Windows partition is mounted.
enum WindowsLogs {
    struct Sighting: Hashable {
        let productID: Int
        let hub: String
        let port: Int
    }

    static func sightings() -> [Sighting] {
        guard let regex = try? NSRegularExpression(pattern: #"USB\\VID_048D&PID_([0-9A-F]{4})\\([0-9]&[0-9A-F]+)&[0-9]&([0-9]+)"#, options: .caseInsensitive) else { return [] }
        var found = Set<Sighting>()
        let volumes = (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? []
        for volume in volumes {
            let folder = "/Volumes/\(volume)/Windows/INF"
            let logs = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.lowercased().hasPrefix("setupapi.dev") }
            for log in logs {
                guard let data = FileManager.default.contents(atPath: "\(folder)/\(log)") else { continue }
                let text = String(decoding: data, as: UTF8.self)
                for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let pid = Range(match.range(at: 1), in: text).flatMap({ Int(text[$0], radix: 16) }),
                          let hub = Range(match.range(at: 2), in: text).map({ text[$0].lowercased() }),
                          let port = Range(match.range(at: 3), in: text).flatMap({ Int(text[$0]) }) else { continue }
                    found.insert(Sighting(productID: pid, hub: hub, port: port))
                }
            }
        }
        return found.sorted { ($0.productID, $0.port) < ($1.productID, $1.port) }
    }
}
