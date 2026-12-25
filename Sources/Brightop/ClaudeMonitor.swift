import BrightopCore
import Darwin
import Foundation

struct ClaudeSession: Identifiable, Equatable {
    enum Status: Equatable { case busy, idle, waiting, other(String) }
    let id: String
    let name: String
    let source: String
    let status: Status
    let since: Date?
}

struct ClaudeLimit: Identifiable {
    let id: String
    let label: String
    let percent: Double
    let resetsAt: Date
}

struct ClaudeLimits {
    let current: [ClaudeLimit]   // windows that have not reset since the numbers were saved
    let fetchedAt: Date
}

struct ClaudeProcesses {
    var count = 0
    var memory: UInt64 = 0
    var cpu = 0.0   // share of the whole machine, comparable with the CPU tile
}

/// Reads only local files Claude Code already writes. No sign-in, token or network use.
enum ClaudeFiles {
    static let home = URL(fileURLWithPath: NSHomeDirectory())
    static let projects = home.appendingPathComponent(".claude/projects")
    static let sessionsFolder = home.appendingPathComponent(".claude/sessions")

    struct SessionFile { let pid: pid_t; let started: Date; let session: ClaudeSession }

    static func readSession(_ url: URL) -> SessionFile? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = (json["pid"] as? NSNumber)?.int32Value,
              let started = date(json["startedAt"]) else { return nil }
        let folder = (json["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        let status: ClaudeSession.Status
        switch json["status"] as? String {
        case "busy": status = .busy
        case "idle", nil: status = .idle
        case "waiting": status = .waiting
        case let other?: status = .other(other)
        }
        let source: String
        switch json["entrypoint"] as? String {
        case "claude-desktop": source = "Desktop"
        case "claude-vscode": source = "IDE"
        case "cli": source = "Terminal"
        default: source = json["entrypoint"] as? String ?? "Claude"
        }
        let session = ClaudeSession(id: json["sessionId"] as? String ?? url.lastPathComponent,
                                    name: json["name"] as? String ?? folder ?? L("Session \(Int(pid))"),
                                    source: source, status: status,
                                    since: date(json["statusUpdatedAt"]) ?? date(json["updatedAt"]))
        return SessionFile(pid: pid, started: started, session: session)
    }

    /// Plan limits as last saved by Claude Code, which can be hours old.
    static func limits(now: Date = Date()) -> ClaudeLimits? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent(".claude.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = json["cachedUsageUtilization"] as? [String: Any],
              let fetchedAt = date(cache["fetchedAtMs"]),
              let windows = cache["utilization"] as? [String: Any] else { return nil }
        let current = [("five_hour", L("5-hour limit")), ("seven_day", L("Weekly limit"))].compactMap { key, label -> ClaudeLimit? in
            guard let window = windows[key] as? [String: Any],
                  let percent = (window["utilization"] as? NSNumber)?.doubleValue,
                  let stamp = window["resets_at"] as? String,
                  let resetsAt = ISO8601DateFormatter().date(from: stamp), resetsAt > now else { return nil }
            return ClaudeLimit(id: key, label: label, percent: percent / 100, resetsAt: resetsAt)
        }
        return ClaudeLimits(current: current, fetchedAt: fetchedAt)
    }

    private static func date(_ milliseconds: Any?) -> Date? {
        (milliseconds as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    }
}

/// Rereads a session file only when it changed.
final class SessionReader {
    private var cache: [String: (modified: timespec, size: off_t, file: ClaudeFiles.SessionFile?)] = [:]

    func sessions() -> [ClaudeSession] {
        let folder = ClaudeFiles.sessionsFolder
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }
        cache = cache.filter { names.contains($0.key) }
        return names.compactMap { name -> ClaudeSession? in
            let url = folder.appendingPathComponent(name)
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            let modified = info.st_mtimespec
            if let known = cache[name], known.size == info.st_size,
               known.modified.tv_sec == modified.tv_sec, known.modified.tv_nsec == modified.tv_nsec {
                // unchanged
            } else {
                cache[name] = (modified, info.st_size, ClaudeFiles.readSession(url))
            }
            guard let file = cache[name]?.file, isAlive(file.pid, startedBy: file.started) else { return nil }
            return file.session
        }.sorted {
            let (a, b) = (rank($0.status), rank($1.status))
            return a != b ? a < b : ($0.since ?? .distantPast) > ($1.since ?? .distantPast)
        }
    }

    private func rank(_ status: ClaudeSession.Status) -> Int {
        switch status {
        case .waiting: return 0
        case .busy: return 1
        case .other: return 2
        case .idle: return 3
        }
    }

    /// A crashed session leaves its file behind and macOS may hand its pid to another program;
    /// a process that began after the session did cannot be that session.
    private func isAlive(_ pid: pid_t, startedBy sessionStart: Date) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return Double(info.pbi_start_tvsec) <= sessionStart.timeIntervalSince1970 + 5
    }
}

final class ClaudeProcessSampler {
    private var lastCPU: [pid_t: UInt64] = [:]
    private var lastAt: TimeInterval = 0

    /// Forget the last sample, so CPU is not averaged over the time nobody was looking.
    func reset() { lastCPU = [:]; lastAt = 0 }

    private let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    func sample() -> ClaudeProcesses {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let now = ProcessInfo.processInfo.systemUptime
        var result = ClaudeProcesses(), cpuTimes: [pid_t: UInt64] = [:], used: UInt64 = 0

        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(max(0, found))) where pid > 0 {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0, Self.isClaude(String(cString: path)) else { continue }
            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard status == 0 else { continue }
            result.count += 1
            result.memory += usage.ri_phys_footprint
            let total = usage.ri_user_time + usage.ri_system_time
            cpuTimes[pid] = total
            if let before = lastCPU[pid], total > before { used += total - before }
        }
        if lastAt > 0, now > lastAt {
            let seconds = Double(used) * timebase / 1e9
            result.cpu = seconds / (now - lastAt) / Double(ProcessInfo.processInfo.activeProcessorCount)
        }
        lastCPU = cpuTimes
        lastAt = now
        return result
    }

    static func isClaude(_ path: String) -> Bool {
        path.contains("/Claude.app/") || path.hasSuffix("/claude")
    }
}

final class ClaudeStore: ObservableObject {
    @Published private(set) var sessions: [ClaudeSession] = []
    @Published private(set) var processes = ClaudeProcesses()
    @Published private(set) var limits: ClaudeLimits?
    @Published private(set) var usage: TokenUsage?   // nil until the first scan finishes

    private let queue = DispatchQueue(label: "brightop.claude", qos: .utility)
    private let scanQueue = DispatchQueue(label: "brightop.tokens", qos: .utility)
    private let sampler = ClaudeProcessSampler()
    private let scanner = TokenScanner(root: ClaudeFiles.projects)
    private let reader = SessionReader()
    private var sessionTimer: DispatchSourceTimer?
    private var panelTimers: [DispatchSourceTimer] = []

    /// Sessions feed the menu bar, so they are always read. The rest only shows in the panel,
    /// including the first token scan, which reads a week of transcripts.
    func start() {
        sessionTimer = repeating(5, on: queue) { [weak self] in
            guard let self else { return }
            let sessions = self.reader.sessions()
            DispatchQueue.main.async { if self.sessions != sessions { self.sessions = sessions } }
        }
    }

    func panelDidOpen() {
        queue.async { [sampler] in sampler.reset(); _ = sampler.sample() }
        panelTimers = [
            repeating(3, after: 1, on: queue) { [weak self] in
                guard let processes = self?.sampler.sample() else { return }
                DispatchQueue.main.async { self?.processes = processes }
            },
            repeating(15, on: scanQueue) { [weak self] in self?.scan() },
        ]
    }

    func panelDidClose() {
        panelTimers.forEach { $0.cancel() }
        panelTimers = []
    }

    func refresh() { scanQueue.async { [weak self] in self?.scan() } }

    private func scan() {
        let usage = scanner.scan(), limits = ClaudeFiles.limits()
        DispatchQueue.main.async { self.usage = usage; self.limits = limits }
    }

    private func repeating(_ seconds: Double, after delay: Double = 0, on queue: DispatchQueue,
                           _ work: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + delay, repeating: seconds, leeway: .seconds(1))
        timer.setEventHandler(handler: work)
        timer.resume()
        return timer
    }
}
