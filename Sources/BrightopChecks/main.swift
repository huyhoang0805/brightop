@testable import BrightopCore
import Foundation

// `swift run BrightopChecks` runs the checks in a throwaway folder.
// `swift run BrightopChecks scan` lists what a scan of this Mac finds. Neither deletes anything of yours.

var failures = 0, checks = 0
func expect(_ condition: Bool, _ text: String, line: Int = #line) {
    checks += 1
    if !condition { failures += 1; print("FAILED line \(line): \(text)") }
}
func mb(_ bytes: Int64) -> String { String(format: "%.0f MB", Double(bytes) / 1e6) }

if CommandLine.arguments.dropFirst().first == "scan" {
    let start = Date()
    guard let result = StorageScan().run() else { exit(1) }
    print(String(format: "scanned in %.1f s, full disk access: %@", Date().timeIntervalSince(start), "\(StorageAccess.hasFullDiskAccess)"))
    for section in CleanupSection.allCases {
        let items = result.items.filter { $0.section == section }
        print("\n== \(section.title): \(items.count), frees \(mb(result.freed(byRemoving: Set(items.map(\.id)))))")
        for item in items.prefix(14) {
            print("  \(mb(result.freed(byRemoving: item))) of \(mb(item.footprint.allocated))  [\(item.safety.title)] \(item.title)"
                + (item.isBusy ? "  IN USE: \(item.usedBy.joined(separator: ", "))" : "")
                + "  \(item.commandLine ?? "\(item.paths.count) path(s)")")
        }
    }
    let disk = DiskOverview.now()
    print("\ntotal \(mb(disk.total)) free \(mb(disk.free)) system \(mb(disk.system)) swap \(mb(disk.swap)) data \(mb(disk.data))")
    exit(0)
}

let files = FileManager.default
let sandbox = URL(fileURLWithPath: String(cString: realpath(NSTemporaryDirectory(), nil))).appendingPathComponent("brightop-checks-\(getpid())")
let home = sandbox.appendingPathComponent("home").path
defer { try? files.removeItem(at: sandbox) }

func make(_ path: String, bytes: Int = 1_100_000, daysOld: Double = 0) {
    let url = URL(fileURLWithPath: path)
    try! files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var data = Data(count: bytes)
    data.withUnsafeMutableBytes { if bytes > 0 { arc4random_buf($0.baseAddress!, bytes) } }
    try! data.write(to: url)
    if daysOld > 0 { age(path, daysOld) }
}
func age(_ path: String, _ days: Double) {
    try! files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -days * 86400)], ofItemAtPath: path)
}
func exists(_ path: String) -> Bool { access(path, F_OK) == 0 }
let nobody = OpenFiles(paths: [])

// MARK: Sizes with shared data

do {
    let a = "\(home)/sizes/a", b = "\(home)/sizes/b", c = "\(home)/sizes/c"
    make("\(a)/file", bytes: 8 << 20)
    make("\(a)/linked", bytes: 4 << 20)
    try! files.createDirectory(atPath: b, withIntermediateDirectories: true)
    try! files.createDirectory(atPath: c, withIntermediateDirectories: true)
    expect(clonefile("\(a)/file", "\(b)/file", 0) == 0, "clone")
    expect(link("\(a)/linked", "\(c)/linked") == 0, "hard link")
    let shared = SharedData()
    let sizes = [a, b, c].enumerated().map { DiskMeter.measure($1, owner: Int32($0), shared: shared) }
    shared.finish()
    func freed(_ ids: Set<Int32>) -> Int64 { ids.reduce(0) { $0 + sizes[Int($1)].own } + shared.freed(byDeleting: ids) }
    expect(sizes[0].allocated == 12 << 20, "allocated is the full size, got \(sizes[0].allocated)")
    expect(freed([0]) == 0, "one of two clones frees nothing, got \(freed([0]))")
    expect(freed([0, 1]) == 8 << 20, "both clones free the data once, got \(freed([0, 1]))")
    expect(freed([0, 2]) == 4 << 20, "both links free the data once, got \(freed([0, 2]))")
    expect(freed([0, 1, 2]) == 12 << 20, "everything, got \(freed([0, 1, 2]))")
    expect(Set(shared.partners(of: 0)) == [1, 2] && shared.partners(of: 1) == [0], "partners")
    expect(sizes.reduce(0) { $0 + $1.share } == 12 << 20, "shares add up to the disk, got \(sizes.map(\.share))")
}

// MARK: Finding open files

do {
    let open = OpenFiles(paths: [("/a/b/file", "App"), ("/a/b-c/file", "Other"), ("/a/z", "Z")], workingFolders: [("/p/web", "node")])
    expect(open.programs(using: "/a/b") == ["App"], "only what is inside, got \(open.programs(using: "/a/b"))")
    expect(open.programs(using: "/a/b/file") == ["App"] && open.programs(using: "/a/b/fil").isEmpty, "exact file")
    expect(open.tools(runningIn: "/p") == ["node"] && open.tools(runningIn: "/p/we").isEmpty, "working folder")

    expect(OpenFiles.names(["claude", "Claude", "uv"]) == ["Claude", "uv"], "one name per app")

    let held = "\(home)/held/file"
    make(held)
    let reader = Process()
    reader.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
    reader.arguments = ["-f", "/dev/null"]
    reader.standardInput = FileHandle(forReadingAtPath: held)
    try! reader.run()
    usleep(300_000)
    expect(OpenFiles.now().programs(using: "\(home)/held") == ["tail"], "a real open file")
    reader.terminate()
    reader.waitUntilExit()
    expect(OpenFiles.now().programs(using: "\(home)/held").isEmpty, "gone after the program ends")
}

// MARK: Guardrail

do {
    let guardrail = Guardrail(home: home, temporaryFolders: ["\(sandbox.path)/T"])
    func refusal(_ path: String) -> Guardrail.Refusal? {
        do { try guardrail.check(path); return nil } catch { return error as? Guardrail.Refusal }
    }
    for folder in ["Library/Caches/pip", "Library/Application Support/Code/Cache", ".ssh/keys", "Desktop/site/.git/objects",
                   "Desktop/repo/.git", ".npm/_cacache", "Library/Keychains/x", "Desktop/site/.next"] {
        make("\(home)/\(folder)/file", bytes: 10)
    }
    make("\(sandbox.path)/T/old/file", bytes: 10)
    make("\(sandbox.path)/elsewhere/file", bytes: 10)
    symlink("\(home)/Desktop", "\(home)/Library/Caches/link")
    for path in ["\(home)/Library/Caches/pip", "\(home)/.npm/_cacache", "\(home)/Desktop/site/.next", "\(sandbox.path)/T/old"] {
        expect(refusal(path) == nil, "allowed: \(path)")
    }
    for path in ["\(home)", "\(home)/Desktop", "\(home)/.npm", "\(home)/Library", "\(home)/Library/Caches", "\(home)/.ssh/keys",
                 "\(home)/Library/Application Support", "\(home)/Library/Keychains/x"] {
        expect(refusal(path) == .protected || refusal(path) == .outsideAllowedFolders, "protected: \(path), got \(String(describing: refusal(path)))")
    }
    expect(refusal("\(home)/Desktop/repo") == .holdsRepository, "a repository")
    expect(refusal("\(home)/Desktop/site/.git/objects") == .holdsRepository, "inside .git")
    expect(refusal("\(home)/Library/Caches/link") == .isLink, "a link")
    expect(refusal("\(home)/Library/Caches/link/site") == .isLink, "through a link")
    expect(refusal("\(home)/Library/Caches/../Caches/pip") == .isLink, "a detour")
    expect(refusal("\(home)/nothing/here") == .missing, "missing")
    for path in ["/", "/usr/bin", "\(sandbox.path)/elsewhere", "\(sandbox.path)/T"] {
        expect(refusal(path) == .outsideAllowedFolders, "outside: \(path)")
    }
}

// MARK: Rules, on a made-up home folder

let web = "\(home)/Desktop/web", copy = "\(home)/Desktop/web copy"
do {
    for path in ["package.json", "node_modules/react/index.js", ".next/cache/x", "apps/shop/package.json", "apps/shop/.next/x",
                 "apps/shop/node_modules/y", "dist/app.js", "src/index.ts", ".worktrees/fix/package.json", ".worktrees/fix/.next/x"] {
        make("\(web)/\(path)")
    }
    make("\(web)/.git/HEAD", bytes: 10)
    make("\(web)/.worktrees/fix/.git", bytes: 0)
    for _ in 0..<4 { make("\(web)/.next/chunk-\(UUID())") }
    expect(clonefile(web, copy, 0) == 0, "copy of a project")
    make("\(home)/Desktop/notes/node_modules/x")                // no package.json: cannot be reinstalled
    make("\(home)/Desktop/py/requirements.txt"); make("\(home)/Desktop/py/venv/pyvenv.cfg", bytes: 6_000_000)
    make("\(home)/Desktop/py2/requirements.txt"); make("\(home)/Desktop/py2/venv/thesis.txt", bytes: 6_000_000)
    make("\(home)/Downloads/big.dmg", bytes: 210_000_000)
    let code = "\(home)/Library/Application Support/Code"
    for path in ["Cache/x", "GPUCache/x", "User/settings.json", "Local Storage/x", "WebStorage/x", "Partitions/a/Code Cache/x", "Partitions/a/Cookies"] {
        make("\(code)/\(path)", bytes: 11_000_000)
    }
    make("\(home)/.npm/_npx/one/x"); make("\(home)/.npm/_npx/two/x")
    make("\(home)/Library/Logs/old/x", daysOld: 30); age("\(home)/Library/Logs/old", 30)
    make("\(home)/Library/Logs/mixed/new"); age("\(home)/Library/Logs/mixed", 30)
    make("\(home)/.nvm/versions/node/v18.1.0/x"); make("\(home)/.nvm/versions/node/v22.2.0/x"); make("\(home)/.nvm/versions/node/v24.0.0/x")
    make("\(home)/.nvm/alias/default", bytes: 0); try! "22\n".write(toFile: "\(home)/.nvm/alias/default", atomically: true, encoding: .utf8)

    let running = OpenFiles(paths: [("\(home)/.npm/_npx/two/x", "node")])
    let candidates = CleanupRules(home: home, temporaryFolders: [], openFiles: running).candidates()
    let vscode = candidates.first { $0.title == "VS Code" }
    expect(vscode?.paths.sorted() == ["\(code)/Cache", "\(code)/GPUCache", "\(code)/Partitions/a/Code Cache"],
           "only caches of an Electron app, got \(vscode?.paths ?? [])")
    expect(vscode?.guards == [code], "blocked while the app runs")
    expect(candidates.first { $0.section == .system }?.paths == ["\(home)/Library/Logs/old"], "only old logs")
    expect(candidates.filter { $0.title.hasPrefix("Node v") }.map(\.title).sorted() == ["Node v18.1.0", "Node v24.0.0"], "default Node is kept")
    expect(candidates.filter { $0.title.hasPrefix("Node v") }.allSatisfy { $0.removal == .trash && $0.safety == .review }, "Node goes to the Trash")

    make("\(home)/Closed/secret"); chmod("\(home)/Closed", 0)
    guard let result = StorageScan(home: home, temporaryFolders: []).run() else { fatalError("cancelled") }
    chmod("\(home)/Closed", 0o755)
    expect(result.unreadable == ["~/Closed"], "says what it could not read, got \(result.unreadable)")
    func item(_ title: String, _ section: CleanupSection) -> CleanupItem? { result.items.first { $0.title == title && $0.section == section } }
    let builds = item("~/Desktop/web", .builds), builds2 = item("~/Desktop/web copy", .builds)
    expect(builds?.paths.sorted() == ["\(web)/.next", "\(web)/apps/shop/.next"], "builds of one project, got \(builds?.paths ?? [])")
    expect(result.items.allSatisfy { !$0.paths.contains { $0.contains("/dist") || $0.contains("notes") || $0.contains("py2") } }, "nothing unproven")
    expect(item("~/Desktop/py", .dependencies)?.paths == ["\(home)/Desktop/py/venv"], "Python environment")
    expect(item("big.dmg", .largeFiles)?.removal == .trash, "large files go to the Trash")
    if let builds, let builds2 {
        expect(result.freed(byRemoving: builds) < 100_000, "a copied project frees nothing alone, got \(result.freed(byRemoving: builds))")
        expect(result.freed(byRemoving: [builds.id, builds2.id]) >= 6_600_000, "both copies free it")
        expect(result.partners(of: builds).map(\.id) == [builds2.id], "and each names the other")
    } else { expect(false, "both projects found") }
}

// MARK: Removing

do {
    let log = sandbox.appendingPathComponent("log/cleanup.log")
    let remover = Remover(guardrail: Guardrail(home: home, temporaryFolders: []), log: log)
    func item(_ paths: [String], guards: [String] = [], project: String? = nil) -> CleanupItem {
        CleanupItem(id: 1, section: .builds, title: "", detail: "", paths: paths, safety: .cache, removal: .delete, lastUsed: nil,
                    footprint: Footprint(), usedBy: [], guards: guards, project: project)
    }
    let next = "\(web)/.next"
    symlink("\(web)/src", "\(next)/link")
    make("\(next)/readonly/file")
    chmod("\(next)/readonly", 0o555)
    var outcome = remover.remove([item([next])], openFiles: { OpenFiles(paths: [("\(next)/x", "node")]) })[0]
    expect(outcome.problems.first?.problem == .inUse(["node"]) && exists(next), "kept while in use")
    outcome = remover.remove([item([next], project: web)], openFiles: { OpenFiles(paths: [], workingFolders: [("\(web)/apps", "node")]) })[0]
    expect(outcome.problems.first?.problem == .inUse(["node"]) && exists(next), "kept while a dev server runs")
    outcome = remover.remove([item([next])], openFiles: { nobody })[0]
    expect(outcome.isDone && !exists(next), "removed, read-only folder included: \(outcome.problems)")
    expect(exists("\(web)/src/index.ts") && exists("\(web)/dist/app.js") && exists("\(web)/package.json"), "links are not followed")
    expect(remover.remove([item([next])], openFiles: { nobody })[0].isDone, "already gone is fine")
    outcome = remover.remove([item(["\(home)/Desktop/repo", "\(home)/Library/Caches/pip"])], openFiles: { nobody })[0]
    expect(outcome.problems.count == 1 && exists("\(home)/Desktop/repo") && !exists("\(home)/Library/Caches/pip"), "one refusal does not stop the rest")

    let tracked = "\(home)/Desktop/tracked"
    make("\(tracked)/.next/x")
    for command in [["init", "-q"], ["add", "-f", ".next"]] { _ = Tool.run("/usr/bin/git", ["-C", tracked] + command, timeout: 20) }
    outcome = remover.remove([item(["\(tracked)/.next"], project: tracked)], openFiles: { nobody })[0]
    expect(outcome.problems.first?.problem == .refused(.tracked) && exists("\(tracked)/.next/x"), "committed files are kept")
    let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    expect(text.contains("delete\t\(next)") && text.contains("kept: "), "the log says what happened")
}

// MARK: Fans

do {
    expect(FanPolicy.share(requested: nil, temperature: 99) == nil, "automatic stays automatic")
    expect(FanPolicy.share(requested: 0.4, temperature: nil) == nil, "no temperature, no manual speed")
    expect(FanPolicy.share(requested: 0.4, temperature: 50) == 0.4, "cool chip: as asked")
    expect(FanPolicy.share(requested: 0, temperature: 85) == 0.5, "warm chip: more than asked")
    expect(FanPolicy.share(requested: 0, temperature: 95) == 1 && FanPolicy.share(requested: 0.2, temperature: 120) == 1, "hot chip: full speed")
    expect(FanPolicy.share(requested: 7, temperature: 40) == 1 && FanPolicy.share(requested: -3, temperature: 40) == 0, "stays in range")
    expect(FanPolicy.share(requested: .nan, temperature: 40) == nil, "not a number")

    // The install script, run without root into a folder with an awkward name.
    let root = sandbox.appendingPathComponent("it's root").path, source = "\(sandbox.path)/a 'helper'"
    make(source, bytes: 5000)
    let sum = String(Tool.run("/usr/bin/shasum", ["-a", "256", source], timeout: 20).output.prefix(64)), hash = String(repeating: "ab", count: 20)
    let good = Tool.run("/bin/sh", ["-c", FanHelper.installScript(source: source, checksum: sum, client: hash, root: root)], timeout: 20)
    expect(good.status == 0 && files.contentsEqual(atPath: source, andPath: root + FanHelper.program), "installs: \(good.output)")
    let job = NSDictionary(contentsOfFile: root + FanHelper.plist)
    expect((job?["ProgramArguments"] as? [String]) == [FanHelper.program, hash], "launchd job is valid")
    let bad = Tool.run("/bin/sh", ["-c", FanHelper.installScript(source: source, checksum: String(repeating: "0", count: 64), client: hash, root: root)], timeout: 20)
    expect(bad.status != 0 && !exists(root + FanHelper.program) && !exists(root + FanHelper.plist), "a swapped helper is not installed")

    if let smc = SMC(), let fan = smc.fans.first {
        print("fan \(Int(fan.speed)) rpm (\(Int(fan.minimum))-\(Int(fan.maximum))) manual=\(fan.isManual), chip \(Thermometer()?.read().map { "\(Int($0)) °C" } ?? "-")")
    } else { print("no fan on this Mac") }
}

print(failures == 0 ? "all \(checks) checks passed" : "\(failures) of \(checks) checks failed")
try? files.removeItem(at: sandbox)
exit(failures == 0 ? 0 : 1)
