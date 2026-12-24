import CoreGraphics
import Foundation
import IOKit

/// Private IOKit / DisplayServices entry points, resolved at runtime.
/// There is no public macOS API for monitor brightness.
enum PrivateAPI {
    typealias AVCreate = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias AVTransfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    typealias AVCopyEDID = @convention(c) (CFTypeRef, UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn
    typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let ioKit = "/System/Library/Frameworks/IOKit.framework/IOKit"
    private static let displayServices =
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"

    static let avCreate = symbol(ioKit, "IOAVServiceCreateWithService", AVCreate.self)
    static let avRead = symbol(ioKit, "IOAVServiceReadI2C", AVTransfer.self)
    static let avWrite = symbol(ioKit, "IOAVServiceWriteI2C", AVTransfer.self)
    static let avCopyEDID = symbol(ioKit, "IOAVServiceCopyEDID", AVCopyEDID.self)
    static let getBrightness = symbol(displayServices, "DisplayServicesGetBrightness", GetBrightness.self)
    static let setBrightness = symbol(displayServices, "DisplayServicesSetBrightness", SetBrightness.self)

    private static func symbol<T>(_ library: String, _ name: String, _ type: T.Type) -> T? {
        guard let handle = dlopen(library, RTLD_NOW), let address = dlsym(handle, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }
}

/// DDC/CI over I2C to one external monitor (Apple Silicon).
final class DDCChannel {
    enum Code: UInt8 { case brightness = 0x10, volume = 0x62 }

    struct Identity: Equatable { let vendor, product, serial: UInt32 }

    let identity: Identity?
    private let service: CFTypeRef
    private let queue = DispatchQueue(label: "brightop.ddc", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: [Code: UInt16] = [:]
    private var draining = false

    private init(service: CFTypeRef) {
        self.service = service
        identity = Self.readIdentity(service)
    }

    /// One channel per external video output that currently has a monitor.
    static func discover() -> [DDCChannel] {
        guard let create = PrivateAPI.avCreate else { return [] }
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator)
            == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var channels: [DDCChannel] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, nil, 0)?
                .takeRetainedValue() as? String
            guard location == "External", let service = create(nil, entry)?.takeRetainedValue() else { continue }
            channels.append(DDCChannel(service: service))
        }
        return channels
    }

    private static func readIdentity(_ service: CFTypeRef) -> Identity? {
        var raw: Unmanaged<CFData>?
        guard let copy = PrivateAPI.avCopyEDID, copy(service, &raw) == KERN_SUCCESS,
              let edid = raw?.takeRetainedValue() as Data?, edid.count >= 16 else { return nil }
        let b = edid.prefix(16).map(UInt32.init)
        return Identity(vendor: b[8] << 8 | b[9],
                        product: b[10] | b[11] << 8,
                        serial: b[12] | b[13] << 8 | b[14] << 16 | b[15] << 24)
    }

    // MARK: Reading

    func read(_ code: Code, completion: @escaping ((current: Int, max: Int)?) -> Void) {
        queue.async {
            let value = self.readSync(code)
            DispatchQueue.main.async { completion(value) }
        }
    }

    private func readSync(_ code: Code) -> (current: Int, max: Int)? {
        guard let write = PrivateAPI.avWrite, let read = PrivateAPI.avRead else { return nil }
        for _ in 0..<4 {
            var request: [UInt8] = [0x82, 0x01, code.rawValue]
            request.append(request.reduce(0x6E ^ 0x51, ^))
            _ = write(service, 0x37, 0x51, &request, UInt32(request.count))
            usleep(50_000)

            var reply = [UInt8](repeating: 0, count: 11)
            let status = read(service, 0x37, 0x51, &reply, UInt32(reply.count))
            let checksum = reply.dropLast().reduce(0x50, ^)
            if status == KERN_SUCCESS, checksum == reply[10],
               reply[2] == 0x02, reply[3] == 0, reply[4] == code.rawValue {
                return (Int(reply[8]) << 8 | Int(reply[9]), Int(reply[6]) << 8 | Int(reply[7]))
            }
            usleep(40_000)
        }
        return nil
    }

    // MARK: Writing

    /// Keeps only the newest value per control, so dragging a slider never queues up stale writes.
    func set(_ code: Code, to value: Int) {
        lock.lock()
        pending[code] = UInt16(clamping: value)
        let mustStart = !draining
        draining = true
        lock.unlock()
        if mustStart { queue.async(execute: drain) }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let (code, value) = pending.popFirst() else {
                draining = false
                lock.unlock()
                return
            }
            lock.unlock()
            writeSync(code, value)
        }
    }

    private func writeSync(_ code: Code, _ value: UInt16) {
        guard let write = PrivateAPI.avWrite else { return }
        var packet: [UInt8] = [0x84, 0x03, code.rawValue, UInt8(value >> 8), UInt8(value & 0xFF)]
        packet.append(packet.reduce(0x6E ^ 0x51, ^))
        // Monitors drop the odd packet; sending twice is what makes the last value stick.
        for _ in 0..<2 {
            _ = write(service, 0x37, 0x51, &packet, UInt32(packet.count))
            usleep(20_000)
        }
    }
}
