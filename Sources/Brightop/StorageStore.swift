import AppKit
import BrightopCore

final class StorageStore: ObservableObject {
    enum Phase: Equatable { case idle, scanning, ready, cleaning }

    struct Report {
        var freed: Int64 = 0
        var trashed: Int64 = 0
        var problems: [(title: String, reason: String)] = []
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var result = ScanResult()
    @Published private(set) var foundSoFar: (count: Int, bytes: Int64) = (0, 0)
    @Published var selection: Set<Int32> = []
    @Published private(set) var current = ""
    @Published private(set) var report: Report?
    @Published private(set) var overview = DiskOverview.now()

    private let queue = DispatchQueue(label: "brightop.storage", qos: .userInitiated)
    private var scan: StorageScan?
    private var remover: Remover?

    var selectedItems: [CleanupItem] { result.items.filter { selection.contains($0.id) } }

    /// What the caches that are safe to delete would free, for the panel.
    var safelyFreed: Int64? {
        guard phase == .ready else { return nil }
        return result.freed(byRemoving: Self.suggested(result))
    }

    func items(in section: CleanupSection) -> [CleanupItem] {
        result.items.filter { $0.section == section }
            .map { ($0, result.freed(byRemoving: $0)) }
            .sorted { ($0.1, $0.0.footprint.allocated) > ($1.1, $1.0.footprint.allocated) }.map { $0.0 }
    }

    private static func suggested(_ result: ScanResult) -> Set<Int32> {
        Set(result.items.filter { $0.safety == .cache && !$0.isBusy && result.freed(byRemoving: $0) >= 1_000_000 }.map(\.id))
    }

    func startScan(keepReport: Bool = false) {
        guard phase == .idle || phase == .ready else { return }
        phase = .scanning
        foundSoFar = (0, 0)
        if !keepReport { report = nil }
        overview = .now()
        let scan = StorageScan()
        self.scan = scan
        queue.async { [weak self] in
            let result = scan.run { item in
                DispatchQueue.main.async { self?.foundSoFar.count += 1; self?.foundSoFar.bytes += item.footprint.own }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if let result {
                    self.result = result
                    self.selection = Self.suggested(result)
                }
                self.overview = .now()
                self.phase = self.result.items.isEmpty ? .idle : .ready
            }
        }
    }

    func stop() {
        scan?.cancel()
        remover?.cancel()
    }

    func removeSelected() {
        guard phase == .ready, !selection.isEmpty else { return }
        let items = selectedItems, before = DiskOverview.now().unused
        let remover = Remover()
        self.remover = remover
        phase = .cleaning
        queue.async { [weak self] in
            let outcomes = remover.remove(items, progress: { files, item in
                DispatchQueue.main.async { self?.current = files > 0 ? L("\(item.title) · \(files) files deleted") : item.title }
            })
            usleep(1_500_000)   // APFS hands the space back a moment later
            let after = DiskOverview.now().unused
            DispatchQueue.main.async {
                guard let self else { return }
                var report = Report(freed: max(0, after - before))
                for outcome in outcomes {
                    if outcome.item.removal == .trash, !outcome.removed.isEmpty { report.trashed += outcome.item.footprint.own }
                    if let first = outcome.problems.first { report.problems.append((outcome.item.title, Self.text(first.problem))) }
                }
                self.report = report
                self.current = ""
                self.phase = .ready
                self.startScan(keepReport: true)   // sizes of what is left can change: shared data may now have one owner
            }
        }
    }

    private static func text(_ problem: Remover.Problem) -> String {
        switch problem {
        case .inUse(let programs): return L("In use by \(programs.prefix(3).joined(separator: ", "))")
        case .refused(.tracked): return L("Committed to git, so it was kept")
        case .refused: return L("Outside the folders Brightop may delete from")
        case .failed(let reason): return reason.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func reveal(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.prefix(20).map { URL(fileURLWithPath: $0) })
    }

    static func openPrivacySettings(_ page: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!)
    }
}

/// Sizes of the folders inside one folder, one level at a time.
final class FolderStore: ObservableObject {
    @Published private(set) var folder = NSHomeDirectory()
    @Published private(set) var entries: [FolderEntry] = []
    @Published private(set) var isMeasuring = false

    private var known: [String: [FolderEntry]] = [:]
    private var generation = 0
    private let lock = NSLock()

    func open(_ path: String, fresh: Bool = false) {
        let own = lock.withLock { generation += 1; return generation }
        folder = path
        if !fresh, let known = known[path] {
            (entries, isMeasuring) = (known, false)
            return
        }
        (entries, isMeasuring) = ([], true)
        let isStale: () -> Bool = { [weak self] in
            guard let self else { return true }
            return self.lock.withLock { self.generation != own }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            FolderSizes.measure(path, isCancelled: isStale) { entry in
                DispatchQueue.main.async {
                    guard let self, !isStale() else { return }
                    let index = self.entries.firstIndex { $0.footprint.share < entry.footprint.share } ?? self.entries.count
                    self.entries.insert(entry, at: index)
                }
            }
            DispatchQueue.main.async {
                guard let self, !isStale() else { return }
                self.isMeasuring = false
                self.known[path] = self.entries
            }
        }
    }

    func close() { lock.withLock { generation += 1 } }

    func trash(_ entry: FolderEntry) {
        guard FolderSizes.canTrash(entry.path) else { return }
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: entry.path), resultingItemURL: nil)
            entries.removeAll { $0.path == entry.path }
            known = [folder: entries]   // the folders above are smaller now
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
