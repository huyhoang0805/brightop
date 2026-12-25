import Darwin
import Foundation

/// Which files and folders this user's running programs are using right now: open files, working
/// folders, the programs themselves, and paths on their command lines. The last one matters for
/// tools run from a cache, such as `npx`, that load more files later without keeping any open.
public struct OpenFiles {
    private struct Use { let path: String; let program: String }

    private let uses: [Use]          // sorted by path
    private let folders: [Use]       // working folders of developer tools

    private static let tools: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby", "java", "cargo", "rustc",
                                             "go", "swift-build", "esbuild", "turbo", "next-server", "gradle", "pnpm", "npm", "yarn", "uv"]

    /// Spotlight looks into every file and does not mind when one disappears; neither does another Brightop.
    private static let readers = ["mdworker", "mds", "Brightop"]

    init(paths: [(path: String, program: String)], workingFolders: [(path: String, program: String)] = []) {
        uses = paths.map { Use(path: $0.path, program: $0.program) }.sorted { $0.path < $1.path }
        folders = workingFolders.map { Use(path: $0.path, program: $0.program) }
    }

    /// The names to show for a list of programs: "Claude" stands for its helper "claude" as well.
    static func names(_ programs: Set<String>) -> [String] {
        var seen: Set<String> = []
        return programs.sorted().filter { seen.insert($0.lowercased()).inserted }   // capitals sort first
    }

    /// Programs using `path` or anything inside it.
    public func programs(using path: String) -> [String] {
        var low = 0, high = uses.count
        while low < high {
            let middle = (low + high) / 2
            if uses[middle].path < path { low = middle + 1 } else { high = middle }
        }
        var found: Set<String> = []
        // "/a/b-c" sorts between "/a/b" and "/a/b/c", so skip what only shares the prefix.
        while low < uses.count, uses[low].path.hasPrefix(path) {
            if uses[low].path == path || uses[low].path.hasPrefix(path + "/") { found.insert(uses[low].program) }
            low += 1
        }
        return found.sorted()
    }

    /// Developer tools, such as a dev server, that were started somewhere inside `folder`.
    public func tools(runningIn folder: String) -> [String] {
        Set(folders.filter { $0.path == folder || $0.path.hasPrefix(folder + "/") }.map(\.program)).sorted()
    }

    public static func now() -> OpenFiles {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var paths: [(path: String, program: String)] = [], working: [(path: String, program: String)] = []
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(max(0, count))) where pid > 0 && pid != getpid() {
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let executable = String(cString: buffer)
            let program = name(of: executable)
            if readers.contains(where: program.hasPrefix) { continue }
            paths.append((executable, program))

            var vnodes = proc_vnodepathinfo()
            let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodes, size) == size {
                let folder = string(&vnodes.pvi_cdir.vip_path)
                if folder.count > 1 {
                    let file = (executable as NSString).lastPathComponent
                    if tools.contains(file) || file.hasPrefix("python") { working.append((folder, program)) }
                }
            }
            for file in openFiles(of: pid) { paths.append((file, program)) }
            for argument in arguments(of: pid) { paths.append((argument, program)) }
        }
        return OpenFiles(paths: paths, workingFolders: working)
    }

    /// "/Applications/Foo.app/Contents/…/Foo Helper" -> "Foo"
    private static func name(of executable: String) -> String {
        let parts = executable.split(separator: "/")
        let app = parts.first { $0.hasSuffix(".app") }?.dropLast(4)
        return String(app ?? parts.last ?? "")
    }

    private static func string<T>(_ tuple: inout T) -> String {
        withUnsafeBytes(of: &tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static func openFiles(of pid: pid_t) -> [String] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        return files.prefix(Int(max(0, used)) / stride).compactMap { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            let path = string(&info.pvip.vip_path)
            return path.isEmpty ? nil : path
        }
    }

    /// Absolute paths on the command line. The environment that follows it is not looked at.
    private static func arguments(of pid: pid_t) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        let texts = buffer[4..<size].split(separator: 0, omittingEmptySubsequences: true)
        return texts.dropFirst().prefix(Int(max(0, count))).compactMap { bytes in
            let text = String(decoding: bytes, as: UTF8.self)
            guard let slash = text.firstIndex(of: "/") else { return nil }
            return text.hasPrefix("/") ? text : text.hasPrefix("--") ? String(text[slash...]) : nil
        }
    }
}
