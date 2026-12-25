import AppKit
import BrightopCore
import Combine

final class DisplayItem: ObservableObject, Identifiable {
    enum Control {
        case native              // built-in panel and Apple displays
        case ddc(DDCChannel)     // third-party monitors
        case unsupported
    }

    let id: CGDirectDisplayID
    let name: String
    let isBuiltin: Bool
    @Published private(set) var control: Control
    @Published private(set) var brightness: Double?
    @Published private(set) var volume: Double?

    private var brightnessMax = 100
    private var volumeMax = 100
    private var lastUserChange = Date.distantPast

    init(id: CGDirectDisplayID, name: String, isBuiltin: Bool, control: Control) {
        self.id = id
        self.name = name
        self.isBuiltin = isBuiltin
        self.control = control
    }

    func setBrightness(_ value: Double) {
        lastUserChange = Date()
        brightness = value
        switch control {
        case .native: _ = PrivateAPI.setBrightness?(id, Float(value))
        case .ddc(let channel): channel.set(.brightness, to: Int((value * Double(brightnessMax)).rounded()))
        case .unsupported: break
        }
    }

    func setVolume(_ value: Double) {
        guard case .ddc(let channel) = control else { return }
        lastUserChange = Date()
        volume = value
        channel.set(.volume, to: Int((value * Double(volumeMax)).rounded()))
    }

    /// `includeDDC` is false for the frequent poll: DDC is slow, and only the keyboard keys
    /// and auto-brightness change values behind our back, both on native displays.
    func refresh(includeDDC: Bool) {
        let started = Date()
        switch control {
        case .native:
            guard started.timeIntervalSince(lastUserChange) > 1 else { return }
            if let value = Self.nativeBrightness(id), value != brightness { brightness = value }
        case .ddc(let channel) where includeDDC:
            channel.read(.brightness) { [weak self] reading in
                guard let self, self.lastUserChange < started else { return }
                if let reading, reading.max > 0 {
                    self.brightnessMax = reading.max
                    self.brightness = min(1, Double(reading.current) / Double(reading.max))
                } else if self.brightness == nil {
                    self.control = .unsupported
                }
            }
            channel.read(.volume) { [weak self] reading in
                guard let self, self.lastUserChange < started, let reading, reading.max > 0 else { return }
                self.volumeMax = reading.max
                self.volume = min(1, Double(reading.current) / Double(reading.max))
            }
        default: break
        }
    }

    static func nativeBrightness(_ id: CGDirectDisplayID) -> Double? {
        var value: Float = -1
        guard let get = PrivateAPI.getBrightness, get(id, &value) == 0, value >= 0 else { return nil }
        return Double(value)
    }
}

final class DisplayStore: ObservableObject {
    @Published private(set) var displays: [DisplayItem] = []
    private var pendingRescan: DispatchWorkItem?
    private var observers: [Any] = []

    init() {
        rescan()
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.scheduleRescan() })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.scheduleRescan() })
    }

    /// A monitor needs a moment after plugging in or waking before it answers DDC.
    private func scheduleRescan() {
        pendingRescan?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rescan() }
        pendingRescan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    func rescan() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count)
        var channels = DDCChannel.discover()

        // Exact EDID matches first, so a leftover channel can only go to a display nothing matched.
        let online = Array(ids.prefix(Int(count)))
        var assigned: [CGDirectDisplayID: DDCChannel] = [:]
        let external = online.filter { DisplayItem.nativeBrightness($0) == nil }
        for id in external {
            let identity = DDCChannel.Identity(vendor: CGDisplayVendorNumber(id),
                                               product: CGDisplayModelNumber(id),
                                               serial: CGDisplaySerialNumber(id))
            if let index = channels.firstIndex(where: { $0.identity == identity }) {
                assigned[id] = channels.remove(at: index)
            }
        }
        let unmatched = external.filter { assigned[$0] == nil }
        if unmatched.count == 1, channels.count == 1 { assigned[unmatched[0]] = channels[0] }

        displays = online.map { id in
            let builtin = CGDisplayIsBuiltin(id) != 0
            let control: DisplayItem.Control =
                DisplayItem.nativeBrightness(id) != nil ? .native : assigned[id].map { .ddc($0) } ?? .unsupported
            return DisplayItem(id: id, name: Self.name(of: id, builtin: builtin), isBuiltin: builtin, control: control)
        }
        refresh(includeDDC: true)
    }

    func refresh(includeDDC: Bool) {
        displays.forEach { $0.refresh(includeDDC: includeDDC) }
    }

    private static func name(of id: CGDirectDisplayID, builtin: Bool) -> String {
        if builtin { return L("Built-in display") }
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = NSScreen.screens.first { ($0.deviceDescription[key] as? CGDirectDisplayID) == id }
        return screen?.localizedName ?? L("Display \(Int(id))")
    }
}
