import AppKit
import BrightopCore
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let displays = DisplayStore()
    private let system = SystemStore()
    private let claude = ClaudeStore()
    private let storage = StorageStore()
    private let folders = FolderStore()
    private let fan = FanStore()
    private let popover = NSPopover()
    private var storageWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private var openTimer: Timer?
    private var subscriptions: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: Preference.defaults)
        system.start()
        claude.start()

        if let index = CommandLine.arguments.firstIndex(of: "--check") {
            Diagnostics.run(displays: displays, system: system, claude: claude, storage: storage, folders: folders, fan: fan,
                            folder: CommandLine.arguments.dropFirst(index + 1).first)
            return
        }

        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "Brightop"
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "gauge.medium", accessibilityDescription: "Brightop")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            button.target = self
            button.action = #selector(togglePanel)
        }
        Publishers.Merge3(system.$now.map { _ in }, claude.$sessions.map { _ in },
                          NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in })
            .receive(on: DispatchQueue.main)   // @Published fires before the new value is stored
            .sink { [weak self] in self?.updateTitle() }
            .store(in: &subscriptions)
    }

    private func updateTitle() {
        let preferences = UserDefaults.standard
        var parts: [String] = []
        if preferences.bool(forKey: Preference.cpu) { parts.append("CPU \(Format.percent(system.now.cpu))") }
        if preferences.bool(forKey: Preference.memory) { parts.append("RAM \(Format.percent(system.now.memory))") }
        let busy = claude.sessions.filter { $0.status == .busy }.count
        let waiting = claude.sessions.filter { $0.status == .waiting }.count
        if preferences.bool(forKey: Preference.claude), busy + waiting > 0 {
            parts.append(waiting > 0 ? L("✳︎ \(busy) · \(waiting) waiting") : "✳︎ \(busy)")
        }
        let title = parts.isEmpty ? "" : " " + parts.joined(separator: "  ")
        if statusItem.button?.title != title { statusItem.button?.title = title }
    }

    @objc private func togglePanel() {
        guard let button = statusItem.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        displays.refresh(includeDDC: true)
        claude.panelDidOpen()
        system.setPanelOpen(true)
        fan.panelDidOpen()
        // Built per opening: a kept SwiftUI view goes on updating while the panel is closed.
        let host = NSHostingController(rootView: PanelView(displays: displays, system: system, claude: claude, storage: storage,
                                                           fan: fan, openStorage: { [weak self] in self?.openStorage() },
                                                           maximumHeight: (button.window?.screen?.visibleFrame.height ?? 800) - 20))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize   // otherwise the first opening starts at a default size
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Follow the brightness keys while the panel is visible.
        openTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.displays.refresh(includeDDC: false)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        openTimer?.invalidate()
        openTimer = nil
        claude.panelDidClose()
        system.setPanelOpen(false)
        fan.panelDidClose()
        popover.contentViewController = nil
    }

    /// Opening Brightop again from Finder or Spotlight, for when the menu bar is too full to show it.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openStorage()
        return false
    }

    private func openStorage() {
        popover.performClose(nil)
        if storageWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 680),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = L("Brightop Disk")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("BrightopStorage")
            if !window.setFrameUsingName("BrightopStorage") { window.center() }
            storageWindow = window
        }
        // Built per opening, like the panel. The scan itself lives in the store and goes on without the window.
        if storageWindow?.contentViewController == nil {
            let size = storageWindow?.contentLayoutRect.size
            storageWindow?.contentViewController = NSHostingController(rootView: StorageView(storage: storage, folders: folders))
            if let size { storageWindow?.setContentSize(size) }
        }
        NSApp.activate(ignoringOtherApps: true)
        storageWindow?.makeKeyAndOrderFront(nil)
        if storage.phase == .idle { storage.startScan() }
    }

    func windowWillClose(_ notification: Notification) { storageWindow?.contentViewController = nil }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
