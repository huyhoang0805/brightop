import AppKit
import BrightopCore
import SwiftUI

/// `Brightop --check [folder]` prints every reading and, given a folder, saves pictures of the panel
/// and the disk window. It scans the disk but deletes nothing.
enum Diagnostics {
    static func run(displays: DisplayStore, system: SystemStore, claude: ClaudeStore, storage: StorageStore, folders: FolderStore,
                    fan: FanStore, folder: String?) {
        claude.panelDidOpen()
        system.setPanelOpen(true)
        fan.panelDidOpen()
        storage.startScan()
        if folder != nil { folders.open("/Applications") }
        let start = Date()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            guard Date().timeIntervalSince(start) > 9, storage.phase != .scanning, !folders.isMeasuring else { return }
            timer.invalidate()
            report(displays, system, claude, storage, fan)
            if let folder {
                for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                    func picture<V: View>(_ title: String, _ view: V) {
                        save(view.background(Color(nsColor: .windowBackgroundColor)), appearance: appearance,
                             to: URL(fileURLWithPath: folder).appendingPathComponent("\(title)-\(name).png"))
                    }
                    picture("panel", PanelView(displays: displays, system: system, claude: claude, storage: storage, fan: fan, openStorage: {}))
                    picture("disk", StorageView(storage: storage, folders: folders).frame(width: 760, height: 900))
                    picture("confirm", ConfirmSheet(storage: storage))
                    picture("folders", StorageView(storage: storage, folders: folders, showsFolders: true).frame(width: 760, height: 560))
                }
            }
            NSApp.terminate(nil)
        }
    }

    private static func report(_ displays: DisplayStore, _ system: SystemStore, _ claude: ClaudeStore, _ storage: StorageStore, _ fan: FanStore) {
        for d in displays.displays {
            print("display \(d.name): brightness=\(d.brightness.map(Format.percent) ?? "-") volume=\(d.volume.map(Format.percent) ?? "-")")
        }
        let s = system.now
        print("cpu \(Format.percent(s.cpu)) cores=\(s.cores.map(Format.percent)) load=\(s.loadAverage)")
        print("ram used=\(s.memoryUsed) total=\(s.memoryTotal) swap=\(s.swapUsed) pressure=\(s.memoryPressure)")
        print("disk free=\(s.diskFree) total=\(s.diskTotal)")
        print("network down=\(Int(s.downloadRate)) up=\(Int(s.uploadRate)) B/s")
        print("claude processes=\(claude.processes.count) footprint=\(claude.processes.memory) cpu=\(claude.processes.cpu)")
        for session in claude.sessions { print("session \(session.source) \(session.status) \(session.name)") }
        for row in claude.usage?.today ?? [] { print("today \(row.model) \(row.totals)") }
        print("today \(claude.usage?.todayTotal as Any)\nweek \(claude.usage?.weekTotal as Any)")
        print("limits \(claude.limits as Any)")
        print("fans \(fan.fans) temperature=\(fan.temperature as Any) helper=\(fan.isHelperReady)")
        for item in storage.result.items {
            print("disk \(item.safety) \(Format.size(storage.result.freed(byRemoving: item))) of \(Format.size(item.footprint.allocated)) \(item.title) \(item.usedBy)")
        }
    }

    private static func save<V: View>(_ view: V, appearance: NSAppearance.Name, to url: URL) {
        // Without this, the main button of a window that was never shown is drawn white on white.
        let host = NSHostingView(rootView: view.environment(\.controlActiveState, .inactive))
        host.appearance = NSAppearance(named: appearance)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}
