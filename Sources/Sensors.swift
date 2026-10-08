import CoreGraphics
import Foundation
import IOKit

enum Sensors {
    /// Seconds since the last keyboard, mouse or trackpad event. Needs no permission.
    static func idleSeconds() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }
}

/// Minimal AppleSMC client. VirtualSMC's SMCProcessor publishes the CPU sensors.
final class SMC {
    private var connection: io_connect_t = 0

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }

    deinit {
        IOServiceClose(connection)
    }

    /// CPU package temperature in °C (TC0P, falling back to the die sensors).
    func cpuTemperature() -> Double? {
        for key in ["TC0P", "TC0D", "TC0E", "TC0F"] {
            if let value = readSP78(key), value > 0 { return value }
        }
        return nil
    }

    // SMCKeyData_t is 80 bytes: key @0, keyInfo.dataSize @28, keyInfo.dataType @32,
    // result @40, data8 (command) @42, data32 @44, bytes[32] @48.
    private func call(_ input: [UInt8]) -> [UInt8]? {
        var input = input
        var output = [UInt8](repeating: 0, count: 80)
        var outputSize = 80
        let result = IOConnectCallStructMethod(connection, 2, &input, 80, &output, &outputSize)
        return result == KERN_SUCCESS && output[40] == 0 ? output : nil
    }

    private func readSP78(_ key: String) -> Double? {
        let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        var request = [UInt8](repeating: 0, count: 80)
        withUnsafeBytes(of: code.littleEndian) { request.replaceSubrange(0..<4, with: $0) }
        request[42] = 9  // read key info
        guard let info = call(request) else { return nil }
        let size = Int(info[28])
        guard size == 2, Array(info[32..<36]) == Array("87ps".utf8) else { return nil }  // "sp78", little endian
        request[28] = UInt8(size)
        request[42] = 5  // read key
        guard let value = call(request) else { return nil }
        return Double(Int16(bitPattern: UInt16(value[48]) << 8 | UInt16(value[49]))) / 256
    }
}
