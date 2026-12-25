import Foundation

public struct ScanResult {
    public var items: [CleanupItem] = []
    public var shared = SharedData()
    /// Folders macOS did not let Brightop look into.
    public var unreadable: [String] = []

    public init(items: [CleanupItem] = [], shared: SharedData = SharedData()) {
        (self.items, self.shared) = (items, shared)
    }

    /// What deleting these items gives back, counting shared data only when its last copy goes.
    public func freed(byRemoving ids: Set<Int32>) -> Int64 {
        items.reduce(0) { ids.contains($1.id) ? $0 + $1.footprint.own : $0 } + shared.freed(byDeleting: ids)
    }

    public func freed(byRemoving item: CleanupItem) -> Int64 { freed(byRemoving: [item.id]) }

    /// Items holding the other copies of data that this item alone cannot free.
    public func partners(of item: CleanupItem) -> [CleanupItem] {
        shared.partners(of: item.id).compactMap { id in items.first { $0.id == id } }
    }
}

public final class StorageScan {
    private let home: String
    private let temporaryFolders: [String]
    private let lock = NSLock()
    private var cancelled = false
    private var nextID: Int32 = 0

    public init(home: String = NSHomeDirectory(), temporaryFolders: [String] = Guardrail.userTemporaryFolders) {
        self.home = home
        self.temporaryFolders = temporaryFolders
    }

    public func cancel() { lock.withLock { cancelled = true } }
    private var isCancelled: Bool { lock.withLock { cancelled } }

    /// Blocks until done. `onItem` is called from several threads as items are measured; their
    /// sizes are only final in the returned result. Returns nil when cancelled.
    public func run(onItem: @escaping (CleanupItem) -> Void = { _ in }) -> ScanResult? {
        DiskReader.keepCloudFilesInTheCloud()
        let openFiles = OpenFiles.now(), shared = SharedData(), pool = WorkPool()
        var items: [CleanupItem] = []
        let stopped: () -> Bool = { [weak self] in self?.isCancelled ?? true }

        func measure(_ candidate: Candidate) {
            guard let item = self.item(from: candidate, openFiles: openFiles, shared: shared, isCancelled: stopped) else { return }
            lock.withLock { items.append(item) }
            onItem(item)
        }

        pool.add { [home, temporaryFolders] in
            let rules = CleanupRules(home: home, temporaryFolders: temporaryFolders, openFiles: openFiles)
            for candidate in rules.candidates() { pool.add { measure(candidate) } }
        }

        var unreadable: [String] = []
        var outputs: [String: Candidate] = [:]   // one item per project and section
        let finder = ProjectFinder(pool: pool, isCancelled: stopped) { [self] finding in
            switch finding {
            case .output(let path, let project, let section):
                lock.withLock {
                    let key = "\(section.rawValue) \(project)"
                    outputs[key, default: outputCandidate(project, section)].paths.append(path)
                }
            case .unreadable(let path): lock.withLock { unreadable.append(shortened(path)) }
            case .largeFile(let path, let entry):
                pool.add {
                    measure(Candidate(section: .largeFiles, title: (path as NSString).lastPathComponent,
                                      detail: self.shortened((path as NSString).deletingLastPathComponent), paths: [path],
                                      safety: .review, removal: .trash,
                                      lastUsed: Date(timeIntervalSince1970: Double(entry.modified))))
                }
            }
        }
        for root in ProjectFinder.roots(home: home) { pool.add { finder.search(root) } }
        pool.run(threads: 4)
        guard !isCancelled else { return nil }

        for candidate in outputs.values { pool.add { measure(candidate) } }
        pool.run(threads: 4)
        guard !isCancelled else { return nil }
        shared.finish()
        items.sort { $0.footprint.allocated > $1.footprint.allocated }
        var result = ScanResult(items: items, shared: shared)
        result.unreadable = unreadable.sorted()
        return result
    }

    private func outputCandidate(_ project: String, _ section: CleanupSection) -> Candidate {
        Candidate(section: section, title: shortened(project), detail: "", paths: [], safety: .rebuild,
                  project: project, lastUsed: ProjectFinder.lastUsed(project), minimum: 5_000_000)
    }

    private func shortened(_ path: String) -> String {
        path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private func item(from candidate: Candidate, openFiles: OpenFiles, shared: SharedData,
                      isCancelled: () -> Bool) -> CleanupItem? {
        var usedBy = Set(candidate.guards.flatMap(openFiles.programs))
        if let project = candidate.project { usedBy.formUnion(openFiles.tools(runningIn: project)) }
        var paths = candidate.paths.sorted()
        if candidate.removal == .delete || candidate.removal == .trash {
            // Of several folders, keep the ones in use and offer the others.
            let free = paths.filter { openFiles.programs(using: $0).isEmpty }
            if free.isEmpty { usedBy.formUnion(paths.flatMap(openFiles.programs)) } else { paths = free }
        }
        let id = lock.withLock { () -> Int32 in nextID += 1; return nextID }
        var footprint = Footprint()
        for path in paths where !isCancelled() {
            let part = DiskMeter.measure(path, owner: id, shared: shared, isCancelled: isCancelled)
            footprint.files += part.files
            footprint.allocated += part.allocated
            footprint.own += part.own
            footprint.share += part.share
            footprint.modified = max(footprint.modified, part.modified)
            footprint.unreadableFolders += part.unreadableFolders
        }
        guard footprint.allocated >= candidate.minimum else { return nil }
        let detail = candidate.detail.isEmpty ? Self.names(of: paths) : candidate.detail
        return CleanupItem(id: id, section: candidate.section, title: candidate.title, detail: detail, paths: paths,
                           safety: candidate.safety, removal: candidate.removal, lastUsed: candidate.lastUsed,
                           footprint: footprint, usedBy: OpenFiles.names(usedBy), guards: candidate.guards, project: candidate.project)
    }

    /// ".next × 4, .turbo × 12"
    private static func names(of paths: [String]) -> String {
        Dictionary(grouping: paths) { ($0 as NSString).lastPathComponent }
            .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
            .map { $0.value.count > 1 ? "\($0.key) × \($0.value.count)" : $0.key }.joined(separator: ", ")
    }
}
