import Darwin
import Foundation

/// Removes cleanup items. Every path is checked again right before it goes: the list may be
/// minutes old, and a dev server or an app may have started since.
public final class Remover {
    public enum Problem: Error, Equatable {
        case refused(Guardrail.Refusal)
        case inUse([String])
        case failed(String)
    }

    public struct Outcome {
        public let item: CleanupItem
        public var removed: [String] = []
        public var problems: [(path: String, problem: Problem)] = []
        public var isDone: Bool { problems.isEmpty }
    }

    private let guardrail: Guardrail
    private let log: URL?
    private let lock = NSLock()
    private var cancelled = false

    public init(guardrail: Guardrail = Guardrail(), log: URL? = Remover.defaultLog) {
        self.guardrail = guardrail
        self.log = log
    }

    public static let defaultLog = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/Brightop/cleanup.log")

    public func cancel() { lock.withLock { cancelled = true } }
    private var isCancelled: Bool { lock.withLock { cancelled } }

    /// Blocks until done. `progress` gets the number of files deleted so far.
    public func remove(_ items: [CleanupItem], openFiles: () -> OpenFiles = OpenFiles.now,
                       progress: @escaping (Int, CleanupItem) -> Void = { _, _ in }) -> [Outcome] {
        var outcomes: [Outcome] = [], deleted = 0
        for item in items where !isCancelled {
            var outcome = Outcome(item: item)
            progress(deleted, item)
            let open = openFiles()
            let blockers = OpenFiles.names(Set(item.guards.flatMap(open.programs) + (item.project.map(open.tools) ?? [])))
            if !blockers.isEmpty {
                outcome.problems = [(item.paths[0], .inUse(blockers))]
            } else if case .command(let executable, let arguments) = item.removal {
                let result = Tool.run(executable, arguments, timeout: 600)
                if result.status == 0 {
                    outcome.removed = item.paths
                } else {
                    outcome.problems = [(item.paths[0], .failed(String(result.output.suffix(300))))]
                }
            } else {
                for path in item.paths where !isCancelled {
                    do {
                        try remove(path, item: item, open: open) { deleted += 1; if deleted % 500 == 0 { progress(deleted, item) } }
                        outcome.removed.append(path)
                    } catch let problem as Problem {
                        outcome.problems.append((path, problem))
                    } catch {
                        outcome.problems.append((path, .failed(error.localizedDescription)))
                    }
                }
            }
            write(outcome)
            outcomes.append(outcome)
        }
        return outcomes
    }

    private func remove(_ path: String, item: CleanupItem, open: OpenFiles, onFile: () -> Void) throws {
        do {
            try guardrail.check(path)
            if item.project != nil { try guardrail.checkNotTracked(path) }
        } catch Guardrail.Refusal.missing {
            return   // already gone
        } catch let refusal as Guardrail.Refusal {
            throw Problem.refused(refusal)
        }
        let programs = open.programs(using: path)
        if !programs.isEmpty { throw Problem.inUse(programs) }
        if item.removal == .trash {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
        } else {
            try deleteTree(path, onFile: onFile)
        }
    }

    /// Never follows links and never leaves the disk it started on.
    private func deleteTree(_ path: String, onFile: () -> Void) throws {
        guard let name = strdup(path) else { throw Problem.failed(String(cString: strerror(errno))) }
        defer { free(name) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [name, nil]
        guard let tree = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            throw Problem.failed(String(cString: strerror(errno)))
        }
        defer { fts_close(tree) }
        var firstError: Int32 = 0
        while let entry = fts_read(tree) {
            if isCancelled { throw Problem.failed(L("Stopped")) }
            let target = entry.pointee.fts_path!
            switch Int32(entry.pointee.fts_info) {
            case FTS_D:
                // Go marks its module folders read-only, which also blocks deleting what is inside.
                if let info = entry.pointee.fts_statp, info.pointee.st_mode & 0o700 != 0o700 {
                    chmod(target, info.pointee.st_mode & 0o7777 | 0o700)
                }
            case FTS_DP:
                if rmdir(target) != 0, firstError == 0 { firstError = errno }
            case FTS_DNR, FTS_ERR, FTS_NS:
                if firstError == 0 { firstError = entry.pointee.fts_errno }
            default:
                if unlink(target) == 0 { onFile() } else if firstError == 0 { firstError = errno }
            }
        }
        if firstError != 0 { throw Problem.failed(String(cString: strerror(firstError))) }
    }

    /// A record of what was removed and when, for the day something turns out to be missing.
    private func write(_ outcome: Outcome) {
        guard let log else { return }
        let stamp = ISO8601DateFormatter().string(from: Date())
        var text = ""
        for path in outcome.removed {
            text += "\(stamp)\t\(outcome.item.commandLine ?? (outcome.item.removal == .trash ? "trash" : "delete"))\t\(path)\n"
        }
        for (path, problem) in outcome.problems { text += "\(stamp)\tkept: \(problem)\t\(path)\n" }
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let file = FileHandle(forWritingAtPath: log.path) {
            defer { try? file.close() }
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: Data(text.utf8))
        } else {
            try? Data(text.utf8).write(to: log)
        }
    }
}
