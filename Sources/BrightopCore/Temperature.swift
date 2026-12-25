import Foundation

/// Chip temperature from the sensors behind Apple's own thermal control. There is no public API.
public final class Thermometer {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias SetMatching = @convention(c) (CFTypeRef, CFDictionary) -> Int32
    private typealias CopyServices = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyProperty = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEvent = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias GetValue = @convention(c) (CFTypeRef, Int32) -> Double

    private let client: CFTypeRef
    private let sensors: [CFTypeRef]
    private let copyEvent: CopyEvent
    private let getValue: GetValue

    public init?() {
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }   // RTLD_DEFAULT
        }
        guard let create = symbol("IOHIDEventSystemClientCreate", Create.self),
              let setMatching = symbol("IOHIDEventSystemClientSetMatching", SetMatching.self),
              let copyServices = symbol("IOHIDEventSystemClientCopyServices", CopyServices.self),
              let copyProperty = symbol("IOHIDServiceClientCopyProperty", CopyProperty.self),
              let copyEvent = symbol("IOHIDServiceClientCopyEvent", CopyEvent.self),
              let getValue = symbol("IOHIDEventGetFloatValue", GetValue.self),
              let client = create(nil)?.takeRetainedValue() else { return nil }
        _ = setMatching(client, ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5] as CFDictionary)
        let services = copyServices(client)?.takeRetainedValue() as? [CFTypeRef] ?? []
        let named = services.map { ($0, copyProperty($0, "Product" as CFString)?.takeRetainedValue() as? String ?? "") }
        // M1 names its CPU cores; later chips only report numbered die sensors.
        let cores = named.filter { $0.1.hasPrefix("pACC MTR Temp") || $0.1.hasPrefix("eACC MTR Temp") }
        let die = named.filter { $0.1.hasPrefix("PMU tdie") }
        sensors = (cores.isEmpty ? die : cores).map(\.0)
        guard !sensors.isEmpty else { return nil }
        (self.client, self.copyEvent, self.getValue) = (client, copyEvent, getValue)
    }

    /// The hottest CPU sensor in °C.
    public func read() -> Double? {
        let temperatureEvent: Int64 = 15
        return sensors.compactMap { copyEvent($0, temperatureEvent, 0, 0)?.takeRetainedValue() }
            .map { getValue($0, Int32(temperatureEvent << 16)) }.filter { $0 > 0 && $0 < 130 }.max()
    }
}
