import AppKit
import SwiftUI

/// `Brightop --check [folder]` prints every reading and, given a folder, saves pictures of the panel.
enum Diagnostics {
    static func run(displays: DisplayStore, system: SystemStore, claude: ClaudeStore, folder: String?) {
        claude.panelDidOpen()
        system.setPanelOpen(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
            report(displays, system, claude)
            if let folder {
                for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                    let view = PanelView(displays: displays, system: system, claude: claude)
                        .background(Color(nsColor: .windowBackgroundColor))
                    let url = URL(fileURLWithPath: folder).appendingPathComponent("panel-\(name).png")
                    save(view, appearance: appearance, to: url)
                }
            }
            NSApp.terminate(nil)
        }
    }

    private static func report(_ displays: DisplayStore, _ system: SystemStore, _ claude: ClaudeStore) {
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
    }

    private static func save<V: View>(_ view: V, appearance: NSAppearance.Name, to url: URL) {
        let host = NSHostingView(rootView: view)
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
