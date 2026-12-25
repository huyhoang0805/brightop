import Foundation
import IOKit

/// The chip that runs the fans. Reading works for everyone, writing only for root.
public final class SMC {
    public struct Failure: Error, Equatable {
        public let code: Int32
        public var needsRoot: Bool { code == kIOReturnNotPrivileged }
    }

    private let connection: io_connect_t

    public init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection = io_connect_t()
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        self.connection = connection
    }

    deinit { IOServiceClose(connection) }

    // The driver takes an 80-byte C struct. Swift lays structs out differently, so fields are
    // placed by hand: key 0, data size 28, data type 32, result 40, command 42, data 48.
    private enum Command: UInt8 { case read = 5, write = 6, info = 9 }

    private func call(_ command: Command, _ key: String, size: UInt32 = 0, data: [UInt8] = []) throws -> [UInt8] {
        var input = [UInt8](repeating: 0, count: 80), output = input, outputSize = 80
        let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        input.withUnsafeMutableBytes {
            $0.storeBytes(of: code, toByteOffset: 0, as: UInt32.self)
            $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            $0[42] = command.rawValue
            for (index, byte) in data.prefix(32).enumerated() { $0[48 + index] = byte }
        }
        let status = IOConnectCallStructMethod(connection, 2, input, 80, &output, &outputSize)
        guard status == KERN_SUCCESS else { throw Failure(code: status) }
        guard output[40] == 0 else { throw Failure(code: Int32(output[40])) }
        return output
    }

    private func info(_ key: String) throws -> (size: UInt32, type: String) {
        let answer = try call(.info, key)
        return answer.withUnsafeBytes {
            ($0.loadUnaligned(fromByteOffset: 28, as: UInt32.self),
             String(decoding: $0[32..<36].reversed(), as: UTF8.self))
        }
    }

    public func read(_ key: String) -> Double? {
        guard let info = try? info(key), let answer = try? call(.read, key, size: info.size) else { return nil }
        switch info.type {
        case "flt ": return Double(answer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 48, as: Float32.self) })
        case "ui8 ": return Double(answer[48])
        default: return nil
        }
    }

    public func write(_ key: String, _ value: Double) throws {
        let info = try info(key)
        switch info.type {
        case "flt ": _ = try call(.write, key, size: info.size, data: withUnsafeBytes(of: Float32(value)) { Array($0) })
        case "ui8 ": _ = try call(.write, key, size: info.size, data: [UInt8(max(0, min(255, value)))])
        default: throw Failure(code: kIOReturnUnsupported)
        }
    }
}

public struct Fan: Equatable {
    public let index: Int
    public let speed: Double, minimum: Double, maximum: Double
    public let isManual: Bool
}

public extension SMC {
    /// Empty on Macs without a fan, such as MacBook Air.
    var fans: [Fan] {
        (0..<Int(read("FNum") ?? 0)).compactMap { index in
            guard let speed = read("F\(index)Ac"), let minimum = read("F\(index)Mn"), let maximum = read("F\(index)Mx"),
                  maximum > minimum, minimum > 0 else { return nil }
            return Fan(index: index, speed: speed, minimum: minimum, maximum: maximum,
                       isManual: modeKey(index).flatMap(read) == 1)
        }
    }

    /// M5 spells the key in lower case.
    private func modeKey(_ index: Int) -> String? {
        ["F\(index)Md", "F\(index)md"].first { read($0) != nil }
    }

    /// `share` runs from the fan's lowest speed (0) to its highest (1); nil gives the fans back to macOS.
    func setFans(_ share: Double?) throws {
        for fan in fans {
            guard let mode = modeKey(fan.index) else { throw Failure(code: kIOReturnUnsupported) }
            if let share {
                let target = fan.minimum + (fan.maximum - fan.minimum) * min(1, max(0, share))
                if !fan.isManual { try write(mode, 1) }
                try write("F\(fan.index)Tg", target)
            } else if fan.isManual {
                try write(mode, 0)
            }
        }
    }
}
