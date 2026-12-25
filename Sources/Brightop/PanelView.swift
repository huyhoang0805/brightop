import BrightopCore
import ServiceManagement
import SwiftUI

enum Preference {
    static let cpu = "menuBarCPU", memory = "menuBarMemory", claude = "menuBarClaude"
    static let defaults: [String: Any] = [cpu: true, memory: true, claude: true]
}

struct PanelView: View {
    @ObservedObject var displays: DisplayStore
    let system: SystemStore
    let claude: ClaudeStore
    let storage: StorageStore
    @ObservedObject var fan: FanStore
    let openStorage: () -> Void
    /// With several displays and all cards the panel can outgrow a 13-inch screen; then it scrolls.
    var maximumHeight = CGFloat.infinity

    var body: some View {
        ViewThatFits(in: .vertical) {
            cards
            ScrollView { cards }
        }
        .frame(width: 350).frame(maxHeight: maximumHeight)
    }

    private var cards: some View {
        VStack(spacing: 10) {
            ForEach(displays.displays) { DisplayCard(display: $0) }
            SystemCard(system: system, storage: storage, openStorage: openStorage)
            if !fan.fans.isEmpty { FanCard(fan: fan) }
            ClaudeCard(claude: claude)
            FooterBar(displays: displays, claude: claude, fan: fan)
        }
        .padding(12)
    }
}

private struct DisplayCard: View {
    @ObservedObject var display: DisplayItem

    var body: some View {
        Card(title: display.name) {
            if let brightness = display.brightness {
                CapsuleSlider(label: L("Brightness, \(display.name)"), icon: "sun.max.fill", value: brightness,
                              onChange: display.setBrightness)
                if let volume = display.volume {
                    CapsuleSlider(label: L("Volume, \(display.name)"), icon: "speaker.wave.2.fill", value: volume,
                                  onChange: display.setVolume)
                }
            } else if case .unsupported = display.control {
                Text(L("This display does not answer DDC commands. Turn on DDC/CI in the display's own menu, or connect it directly by USB-C."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("Reading brightness…")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SystemCard: View {
    @ObservedObject var system: SystemStore
    @ObservedObject var storage: StorageStore
    let openStorage: () -> Void

    var body: some View {
        let now = system.now
        let memorySeverity: Severity = now.memoryPressure >= 4 ? .critical : now.memoryPressure >= 2 ? .warning : .normal
        let diskSeverity = Severity.of(now.disk, warning: 0.9, critical: 0.95)
        Card(title: L("System")) {
            Grid(horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Tile(label: "CPU", value: Format.percent(now.cpu),
                         detail: L("Apps \(Format.percent(now.cpuUser)) · System \(Format.percent(now.cpuSystem))")) {
                        Sparkline(points: system.cpuHistory, window: SystemStore.historyWindow)
                    }
                    Tile(label: "RAM", value: Format.percent(now.memory),
                         detail: L("\(Format.memory(now.memoryUsed)) · Swap \(Format.memory(now.swapUsed))"),
                         alert: memorySeverity == .normal ? nil : memorySeverity == .warning ? L("High") : L("Critical"),
                         severity: memorySeverity) {
                        Meter(value: now.memory, severity: memorySeverity)
                    }
                }
                GridRow {
                    Tile(label: L("Disk"), value: L("\(Format.disk(now.diskFree)) free"),
                         detail: L("\(Format.percent(now.disk)) of \(Format.disk(now.diskTotal)) used"),
                         alert: diskSeverity == .normal ? nil : L("Almost full"), severity: diskSeverity) {
                        Meter(value: now.disk, severity: diskSeverity)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Network")).font(.system(size: 11)).foregroundStyle(.secondary)
                        rate("arrow.down", L("Download"), now.downloadRate)
                        rate("arrow.up", L("Upload"), now.uploadRate)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Button(action: openStorage) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(.secondary)
                    Text(L("Clean up disk…"))
                    Spacer()
                    if let freed = storage.safelyFreed, freed > 0 {
                        Text(L("\(Format.size(freed)) safe to delete")).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
                .font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func rate(_ icon: String, _ label: String, _ value: Double) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Text(Format.rate(value)).font(.system(size: 14, weight: .medium)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(Format.rate(value))")
    }
}

private struct FanCard: View {
    @ObservedObject var fan: FanStore

    var body: some View {
        Card(title: L("Fan"), trailing: status) {
            if fan.isHelperReady {
                Picker("", selection: Binding(get: { fan.level == nil ? 0 : 1 }, set: { fan.set($0 == 0 ? nil : fan.level ?? current) })) {
                    Text(L("Automatic")).tag(0)
                    Text(L("Manual")).tag(1)
                }
                .pickerStyle(.segmented).labelsHidden()
                if let level = fan.level {
                    CapsuleSlider(label: L("Fan speed"), icon: "fan.fill", value: level) { fan.set($0) }
                    if fan.isBoosted { note(L("The chip is hot, so the fan runs faster than you chose.")) }
                }
            } else {
                note(L("macOS controls the fan. To set the speed yourself, Brightop needs a small helper with administrator rights."))
                Button(L("Turn on fan control…")) { fan.install() }.controlSize(.small)
            }
            if let problem = fan.problem { note(problem) }
        }
    }

    private var status: String {
        let speeds = fan.fans.map { $0.speed < 1 ? L("off") : L("\(Format.number($0.speed, digits: 0)) rpm") }.joined(separator: " / ")
        return ([fan.temperature.map { "\(Int($0.rounded())) °C" }].compactMap { $0 } + [speeds]).joined(separator: " · ")
    }

    /// Switching to manual starts at the speed the fan has now, but not below a third.
    private var current: Double {
        guard let first = fan.fans.first else { return 0.35 }
        return min(1, max(0.35, (first.speed - first.minimum) / (first.maximum - first.minimum)))
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct ClaudeCard: View {
    @ObservedObject var claude: ClaudeStore
    private let visibleSessions = 5

    var body: some View {
        Card(title: "Claude", trailing: claude.processes.count == 0 ? L("Not running")
             : "CPU \(Format.percent(claude.processes.cpu)) · RAM \(Format.memory(claude.processes.memory))") {
            if claude.sessions.isEmpty {
                note(L("No Claude Code session is open."))
            } else {
                VStack(spacing: 6) {
                    ForEach(claude.sessions.prefix(visibleSessions)) { SessionRow(session: $0) }
                    if claude.sessions.count > visibleSessions {
                        note(L("and \(claude.sessions.count - visibleSessions) more"))
                    }
                }
            }
            Divider()
            tokens
            Divider()
            limits
        }
    }

    @ViewBuilder private var tokens: some View {
        if let usage = claude.usage {
            VStack(alignment: .leading, spacing: 5) {
                tokenRow(L("Tokens"), L("In"), L("Out"), isHeader: true)
                ForEach(usage.today, id: \.model) { row in
                    tokenRow(Format.model(row.model), Format.tokens(row.totals.allInput), Format.tokens(row.totals.output))
                }
                if usage.today.count != 1 {
                    tokenRow(L("All today"), Format.tokens(usage.todayTotal.allInput), Format.tokens(usage.todayTotal.output))
                }
                tokenRow(L("7 days"), Format.tokens(usage.weekTotal.allInput), Format.tokens(usage.weekTotal.output))
            }
            .help(L("Claude Code tokens on this Mac. Input includes tokens read back from the cache."))
        } else {
            note(L("Reading token logs…"))
        }
    }

    private func tokenRow(_ name: String, _ input: String, _ output: String, isHeader: Bool = false) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(input).monospacedDigit().frame(width: 70, alignment: .trailing)
            Text(output).monospacedDigit().frame(width: 70, alignment: .trailing)
        }
        .font(.system(size: 11)).foregroundStyle(isHeader ? .secondary : .primary)
    }

    @ViewBuilder private var limits: some View {
        if let limits = claude.limits, !limits.current.isEmpty {
            ForEach(limits.current) { limit in
                HStack(spacing: 8) {
                    Text(limit.label).frame(width: 92, alignment: .leading)
                    Meter(value: limit.percent, severity: .of(limit.percent, warning: 0.75, critical: 0.9))
                    Text(Format.percent(limit.percent)).monospacedDigit().frame(width: 34, alignment: .trailing)
                }
                .font(.system(size: 11))
                .help(L("Resets in \(Format.duration(limit.resetsAt.timeIntervalSinceNow))"))
            }
            note(L("Saved by Claude Code \(Format.duration(-limits.fetchedAt.timeIntervalSinceNow)) ago."))
        } else {
            note(L("Limits: Claude Code has not saved numbers for the current period."))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SessionRow: View {
    let session: ClaudeSession

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: look.icon).font(.system(size: 9)).foregroundStyle(look.color).frame(width: 12)
            Text(session.name).lineLimit(1).truncationMode(.tail)
            Text(session.source).font(.system(size: 10)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(status).foregroundStyle(.secondary).fixedSize()
        }
        .font(.system(size: 11))
        .help(session.name)
        .accessibilityElement(children: .combine)
    }

    private var look: (icon: String, color: Color, text: String) {
        switch session.status {
        case .busy: return ("circle.fill", Color(light: 0x0AAC23, dark: 0x0AAC23), L("Running"))
        case .waiting: return ("exclamationmark.circle.fill", Severity.warning.fill, L("Needs you"))
        case .idle: return ("circle", .secondary, L("Idle"))
        case .other(let raw): return ("circle.dotted", .secondary, raw)
        }
    }

    private var status: String {
        session.since.map { "\(look.text) · \(Format.duration(-$0.timeIntervalSinceNow))" } ?? look.text
    }
}

private struct FooterBar: View {
    let displays: DisplayStore
    let claude: ClaudeStore
    let fan: FanStore
    @AppStorage(Preference.cpu) private var showCPU = true
    @AppStorage(Preference.memory) private var showMemory = true
    @AppStorage(Preference.claude) private var showClaude = true
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        HStack(spacing: 14) {
            Spacer()
            Menu {
                Section(L("Show in the menu bar")) {
                    Toggle("CPU", isOn: $showCPU)
                    Toggle("RAM", isOn: $showMemory)
                    Toggle(L("Running Claude sessions"), isOn: $showClaude)
                }
                Divider()
                Toggle(L("Open at login"), isOn: Binding(get: { opensAtLogin }, set: setLogin))
                if FanStore.isHelperInstalled {
                    Divider()
                    Button(L("Remove the fan helper…")) { fan.uninstall() }
                }
            } label: { Image(systemName: "gearshape") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L("Settings")).accessibilityLabel(L("Settings"))
            Button { displays.rescan(); claude.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .help(L("Rescan displays and refresh")).accessibilityLabel(L("Refresh"))
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .help(L("Quit Brightop")).accessibilityLabel(L("Quit"))
        }
        .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 4)
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSAlert(error: error).runModal()
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
