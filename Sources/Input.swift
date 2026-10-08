import CoreGraphics
import Foundation

/// Listen-only key event tap for the Ripple effect. Needs Input Monitoring permission.
final class KeyMonitor {
    struct Event {
        let code: UInt16
        let down: Bool
    }

    static var hasAccess: Bool { CGPreflightListenEventAccess() }

    @discardableResult
    static func requestAccess() -> Bool { CGRequestListenEventAccess() }

    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private let lock = NSLock()
    private var events: [Event] = []

    func start() -> Bool {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                Unmanaged<KeyMonitor>.fromOpaque(context!).takeUnretainedValue().handle(type, event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: context)
        else { return false }
        self.tap = tap

        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Legion RGB key monitor"
        thread.start()
        ready.wait()
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop { CFRunLoopStop(runLoop) }
        tap = nil
        runLoop = nil
    }

    func drain() -> [Event] {
        lock.withLock {
            defer { events.removeAll() }
            return events
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let down: Bool
        switch type {
        case .keyDown: down = true
        case .keyUp: down = false
        case .flagsChanged: down = KeyZones.modifierIsDown(code, flags: event.flags)
        default: return
        }
        lock.withLock {
            if events.count < 256 { events.append(Event(code: code, down: down)) }
        }
    }
}

/// Which of the four lighting zones each key sits in (upstream's zones.rs, in macOS key codes).
enum KeyZones {
    private static let zones: [[UInt16]] = [
        // Esc F1-F4 ` 1-4 Tab Q W E Caps A S D LShift Z X LCtrl LCmd(Win) LOpt(Alt) ISO §
        [53, 122, 120, 99, 118, 50, 18, 19, 20, 21, 48, 12, 13, 14, 57, 0, 1, 2, 56, 6, 7, 59, 55, 58, 10],
        // F5-F10 5-9 R T Y U I F G H J K C V B N M , Space ROpt RCmd
        [96, 97, 98, 100, 101, 109, 23, 22, 26, 28, 25, 15, 17, 16, 32, 34, 3, 5, 4, 38, 40, 8, 9, 11, 45, 46, 43, 49, 61, 54],
        // F11 F12 Ins Del 0 - = Backspace O P [ ] Return L ; ' \ . / RShift RCtrl arrows
        [103, 111, 114, 117, 29, 27, 24, 51, 31, 35, 33, 30, 36, 37, 41, 39, 42, 47, 44, 60, 62, 126, 125, 123, 124],
        // Home End PgUp PgDn and the numpad
        [115, 119, 116, 121, 71, 75, 67, 78, 89, 91, 92, 86, 87, 88, 69, 83, 84, 85, 82, 65, 76],
    ]

    static func zone(of code: UInt16) -> Int? {
        zones.firstIndex { $0.contains(code) }
    }

    /// flagsChanged carries no up/down; the device-dependent flag bits tell left from right.
    static func modifierIsDown(_ code: UInt16, flags: CGEventFlags) -> Bool {
        let bits: [UInt16: UInt64] = [
            59: 0x0001, 62: 0x2000,  // control
            56: 0x0002, 60: 0x0004,  // shift
            55: 0x0008, 54: 0x0010,  // command
            58: 0x0020, 61: 0x0040,  // option
        ]
        if let bit = bits[code] { return flags.rawValue & bit != 0 }
        if code == 57 { return flags.contains(.maskAlphaShift) }
        return false
    }
}
