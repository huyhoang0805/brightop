import Foundation

/// Walks the user's own folders for build output, installed dependencies and large files.
final class ProjectFinder {
    enum Finding {
        case output(path: String, project: String, section: CleanupSection)
        case largeFile(path: String, entry: DiskEntry)
        case unreadable(path: String)
    }

    static let largeFile: Int64 = 100_000_000
    private static let maximumDepth = 12

    /// Folder name -> the file beside it that proves what it is and can bring it back.
    /// `dist`, `build` and `out` are left out: they can be the only copy of something shipped.
    private static let outputs: [String: (section: CleanupSection, manifests: [String])] = [
        "node_modules": (.dependencies, ["package.json"]),
        ".venv": (.dependencies, ["pyproject.toml", "requirements.txt", "uv.lock", "Pipfile", "setup.py"]),
        "venv": (.dependencies, ["pyproject.toml", "requirements.txt", "uv.lock", "Pipfile", "setup.py"]),
        "Pods": (.dependencies, ["Podfile"]),
        ".next": (.builds, ["package.json"]), ".nuxt": (.builds, ["package.json"]), ".output": (.builds, ["package.json"]),
        ".turbo": (.builds, ["package.json"]), ".svelte-kit": (.builds, ["package.json"]),
        ".parcel-cache": (.builds, ["package.json"]), ".angular": (.builds, ["package.json"]), ".vite": (.builds, ["package.json"]),
        "target": (.builds, ["Cargo.toml"]), ".build": (.builds, ["Package.swift"]),
        ".gradle": (.builds, ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]),
        ".dart_tool": (.builds, ["pubspec.yaml"]),
    ]
    private static let projectFiles: Set<String> = ["package.json", "Cargo.toml", "pyproject.toml", "Package.swift", "go.mod",
                                                    "build.gradle", "build.gradle.kts", "pubspec.yaml", "requirements.txt"]
    private static let packages = [".app", ".photoslibrary", ".bundle", ".framework", ".xcarchive", ".fcpbundle", ".imovielibrary"]
    private static let skippedAtHome: Set<String> = ["Library", "Applications", "Music", "Movies", "Pictures", "Public"]

    private let pool: WorkPool
    private let isCancelled: () -> Bool
    private let report: (Finding) -> Void

    init(pool: WorkPool, isCancelled: @escaping () -> Bool, report: @escaping (Finding) -> Void) {
        self.pool = pool
        self.isCancelled = isCancelled
        self.report = report
    }

    static func roots(home: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []
        return names.filter { !$0.hasPrefix(".") && !skippedAtHome.contains($0) }.sorted().map { "\(home)/\($0)" }.filter {
            DiskReader.entry(at: $0)?.kind == .folder
        }
    }

    func search(_ folder: String, project: String? = nil, depth: Int = 0) {
        guard !isCancelled() else { return }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 64 << 10, alignment: 8)
        defer { buffer.deallocate() }
        var entries: [DiskEntry] = [], volume: dev_t?
        // Desktop, Documents and Downloads need the user's permission; macOS asks on the first try.
        guard DiskReader.list(folder, volume: &volume, buffer: buffer, { entries += $0 }) else {
            if depth == 0 { report(.unreadable(path: folder)) }
            return
        }
        let names = Set(entries.map(\.name))

        // A repository is a project; without one, the outermost folder with a manifest is.
        var project = project
        if names.contains(".git") {
            project = folder
        } else if project == nil, !names.isDisjoint(with: Self.projectFiles) {
            project = folder
        }

        for entry in entries {
            let path = "\(folder)/\(entry.name)"
            if entry.kind == .file, entry.allocated >= Self.largeFile { report(.largeFile(path: path, entry: entry)) }
            guard entry.kind == .folder, entry.name != ".git" else { continue }
            if let output = Self.outputs[entry.name] {
                let isPython = entry.name.hasSuffix("venv")
                if output.manifests.contains(where: names.contains), !isPython || access("\(path)/pyvenv.cfg", F_OK) == 0 {
                    report(.output(path: path, project: project ?? folder, section: output.section))
                }
                continue
            }
            // Of the hidden folders, only the ones that hold git worktrees are worth entering.
            if entry.name.hasPrefix("."), ![".worktrees", ".claude"].contains(entry.name) { continue }
            guard depth < Self.maximumDepth, !Self.packages.contains(where: entry.name.hasSuffix) else { continue }
            pool.add { [self, project] in search(path, project: project, depth: depth + 1) }
        }
    }

    /// When git or the project folder last changed, a fair sign of whether the project is still in use.
    static func lastUsed(_ project: String) -> Date? {
        var git = "\(project)/.git"
        // In a worktree .git is a file: "gitdir: /path/to/repository/.git/worktrees/name"
        if let link = try? String(contentsOfFile: git, encoding: .utf8), link.hasPrefix("gitdir: ") {
            git = link.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return [project, "\(git)/index", "\(git)/logs/HEAD", "\(project)/package.json"].compactMap { path in
            var info = stat()
            return stat(path, &info) == 0 ? Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)) : nil
        }.max()
    }
}

/// A few threads working through tasks that may add more tasks.
final class WorkPool {
    private let condition = NSCondition()
    private var tasks: [() -> Void] = []
    private var running = 0

    func add(_ task: @escaping () -> Void) {
        condition.lock()
        tasks.append(task)
        condition.signal()
        condition.unlock()
    }

    /// Returns when every task, including those added meanwhile, is done.
    func run(threads: Int) {
        DispatchQueue.concurrentPerform(iterations: threads) { _ in
            while true {
                condition.lock()
                while tasks.isEmpty, running > 0 { condition.wait() }
                guard let task = tasks.popLast() else {
                    condition.broadcast()
                    condition.unlock()
                    return
                }
                running += 1
                condition.unlock()
                autoreleasepool { task() }
                condition.lock()
                running -= 1
                if running == 0, tasks.isEmpty { condition.broadcast() }
                condition.unlock()
            }
        }
    }
}
