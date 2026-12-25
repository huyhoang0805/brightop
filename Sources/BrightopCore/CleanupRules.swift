import Foundation

/// The fixed places worth cleaning. Each rule names exact folders; nothing is guessed from a name
/// alone. Build output inside projects is found by `ProjectFinder`.
struct CleanupRules {
    let home: String
    let temporaryFolders: [String]
    let openFiles: OpenFiles
    var now = Date()

    private var support: String { "\(home)/Library/Application Support" }
    private var caches: String { "\(home)/Library/Caches" }

    func candidates() -> [Candidate] {
        let known = packageManagers() + apps() + system()
        return known + otherCaches(besides: known)
    }

    // MARK: Package managers

    private func packageManagers() -> [Candidate] {
        var found: [Candidate] = []
        func add(_ title: String, _ detail: String, _ paths: [String], _ safety: Safety = .cache) {
            let paths = paths.filter(exists)
            if !paths.isEmpty {
                found.append(Candidate(section: .packages, title: title, detail: detail, paths: paths, safety: safety))
            }
        }

        found += pnpm()
        add(L("pnpm download cache"), L("Package details pnpm saves to answer faster. It fetches them again."),
            ["\(caches)/pnpm", "\(home)/.cache/pnpm"])
        add(L("npm cache"), L("Packages npm already downloaded, and its logs. npm downloads them again when needed."),
            ["\(home)/.npm/_cacache", "\(home)/.npm/_logs", "\(home)/.npm/_prebuilds", "\(home)/.npm/_libvips"])
        add(L("npx packages"), L("Tools once started with npx. The next npx downloads them again. Tools running now are kept."),
            children(of: "\(home)/.npm/_npx"))
        add(L("Yarn cache"), L("Projects that use Yarn Plug'n'Play need \"yarn install\" before they run again."),
            ["\(home)/.yarn/berry/cache", "\(caches)/Yarn"], .rebuild)
        add(L("Bun cache"), L("Packages Bun already downloaded."), ["\(home)/.bun/install/cache"])
        add(L("nvm downloads"), L("Installers of Node versions that are already installed."), ["\(home)/.nvm/.cache"])
        found += oldNodeVersions()
        add(L("pip cache"), L("Python packages pip already downloaded."), ["\(caches)/pip"])
        add(L("Poetry cache"), L("Python packages Poetry already downloaded. Its virtual environments are kept."),
            ["\(caches)/pypoetry/cache", "\(caches)/pypoetry/artifacts"])
        if exists("\(home)/.cache/uv"), let uv = Tool.find("uv", home: home) {
            found.append(Candidate(section: .packages, title: L("uv cache"),
                                   detail: L("uv removes the entries nothing uses. The size is the most it can free."),
                                   paths: ["\(home)/.cache/uv"], safety: .cache,
                                   removal: .command(executable: uv, arguments: ["cache", "prune"])))
        }
        add(L("Homebrew downloads"), L("Installers of apps and tools that are already installed."), ["\(caches)/Homebrew/downloads"])
        add(L("Compiler caches"), L("Files node-gyp, Next.js, TypeScript and Go keep to build faster."),
            ["\(caches)/node-gyp", "\(caches)/next-swc", "\(caches)/typescript", "\(caches)/go-build", "\(caches)/turbo",
             "\(caches)/electron", "\(caches)/electron-builder"])
        add(L("Test browsers"), L("Browsers for Playwright, Puppeteer and Cypress. Get them back with \"npx playwright install\" or a new install."),
            ["\(caches)/ms-playwright", "\(caches)/ms-playwright-go", "\(home)/.cache/puppeteer", "\(caches)/Cypress"], .rebuild)
        add(L("Go modules"), L("Go downloads them again on the next build."), ["\(home)/go/pkg/mod"], .rebuild)
        add(L("Cargo registry"), L("Cargo downloads the crates again on the next build."),
            ["\(home)/.cargo/registry/cache", "\(home)/.cargo/registry/src"], .rebuild)
        add(L("Gradle cache"), L("Gradle downloads it again on the next build."), ["\(home)/.gradle/caches"], .rebuild)
        add(L("CocoaPods cache"), L("Pods CocoaPods already downloaded."), ["\(caches)/CocoaPods"])
        add(L("Hugging Face models"), L("AI models downloaded by Python programs. They can take long to download again."),
            ["\(home)/.cache/huggingface/hub"], .rebuild)
        let xcode = "\(home)/Library/Developer/Xcode"
        add(L("Xcode build output"), L("DerivedData. The next build of each app takes longer."), children(of: "\(xcode)/DerivedData"), .rebuild)
        add(L("Xcode device files"), L("Debugging files per iOS version. Xcode copies them again when a device is connected."),
            children(of: "\(xcode)/iOS DeviceSupport"), .rebuild)
        add(L("Simulator caches"), L("Files the iOS Simulator makes again."), ["\(home)/Library/Developer/CoreSimulator/Caches"])
        return found
    }

    /// `pnpm store prune` only cleans the store of the installed pnpm. Each older major version
    /// left its own store behind, which nothing cleans.
    private func pnpm() -> [Candidate] {
        guard let pnpm = Tool.find("pnpm", home: home) else { return [] }
        let answer = Tool.run(pnpm, ["store", "path"], timeout: 15)
        guard answer.status == 0,
              let current = answer.output.split(separator: "\n").map(String.init).last(where: { $0.hasPrefix(home + "/") }),
              exists(current) else { return [] }
        var found = [Candidate(section: .packages, title: L("pnpm store"),
                               detail: L("pnpm removes the packages no project uses. The size is the most it can free."),
                               paths: [current], safety: .cache,
                               removal: .command(executable: pnpm, arguments: ["store", "prune"]))]
        let folder = (current as NSString).deletingLastPathComponent
        let old = children(of: folder).filter { path in
            let name = (path as NSString).lastPathComponent
            // With "links" inside, projects may point into the store instead of having their own copy.
            return path != current && name.hasPrefix("v") && Int(name.dropFirst()) != nil && children(of: "\(path)/links").isEmpty
        }
        if !old.isEmpty {
            let names = old.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            found.append(Candidate(section: .packages, title: L("Old pnpm store (\(names))"),
                                   detail: L("Left by an older pnpm. Installed projects keep working; a project pinned to that pnpm downloads again."),
                                   paths: old, safety: .rebuild))
        }
        return found
    }

    private func oldNodeVersions() -> [Candidate] {
        let folder = "\(home)/.nvm/versions/node"
        let versions = children(of: folder).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        guard versions.count > 1 else { return [] }
        let alias = (try? String(contentsOfFile: "\(home)/.nvm/alias/default", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let wanted = alias.hasPrefix("v") ? alias : "v" + alias
        let standard = versions.first {
            let name = ($0 as NSString).lastPathComponent
            return name == wanted || name.hasPrefix(wanted + ".")
        } ?? versions[0]
        return versions.filter { $0 != standard }.map { path in
            Candidate(section: .packages, title: "Node \((path as NSString).lastPathComponent)",
                      detail: L("Not your default Node version. A project may still ask for it, and tools installed globally in it go too."),
                      paths: [path], safety: .review, removal: .trash)
        }
    }

    // MARK: Apps

    /// Folders every Electron and Chromium app fills by itself. Settings, sign-ins and local
    /// databases live next to them under other names.
    static let electronCaches = ["Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache",
                                 "GraphiteDawnCache", "GrShaderCache", "ShaderCache", "CachedData", "CachedExtensionVSIXs",
                                 "blob_storage", "logs"]

    /// Any of these names gives such an app away; "Cache" or "logs" alone could be anything.
    private static let electronSigns = ["GPUCache", "Code Cache", "DawnGraphiteCache", "DawnWebGPUCache", "CachedData", "CachedExtensionVSIXs"]

    private func apps() -> [Candidate] {
        var found: [Candidate] = []
        for folder in children(of: support) {
            guard Self.electronSigns.contains(where: { exists("\(folder)/\($0)") }) else { continue }
            let roots = [folder] + children(of: "\(folder)/Partitions")
            let paths = roots.flatMap { root in Self.electronCaches.map { "\(root)/\($0)" } }.filter(exists)
            let name = (folder as NSString).lastPathComponent
            found.append(Candidate(section: .apps, title: ["Code": "VS Code", "ZaloData": "Zalo"][name] ?? name,
                                   detail: L("Caches and logs. Settings, sign-ins and messages are kept."),
                                   paths: paths, safety: .cache, guards: [folder], minimum: 20_000_000))
        }

        for (name, cache, profile) in [("Chrome", "Google/Chrome", "Google/Chrome"), ("Edge", "Microsoft Edge", "Microsoft Edge"),
                                       ("Brave", "BraveSoftware/Brave-Browser", "BraveSoftware/Brave-Browser"),
                                       ("Arc", "Arc", "Arc"), ("Firefox", "Firefox", "Firefox")] where exists("\(caches)/\(cache)") {
            found.append(Candidate(section: .apps, title: name,
                                   detail: L("Saved copies of web pages. Sign-ins, history and passwords are kept."),
                                   paths: ["\(caches)/\(cache)"], safety: .cache, guards: ["\(support)/\(profile)"]))
        }
        let chrome = "\(support)/Google/Chrome"
        if exists("\(chrome)/OptGuideOnDeviceModel") {
            found.append(Candidate(section: .apps, title: L("Chrome AI model"),
                                   detail: L("Gemini Nano. Chrome downloads it again unless you turn off on-device AI in Chrome's settings first."),
                                   paths: ["\(chrome)/OptGuideOnDeviceModel"], safety: .rebuild, guards: [chrome]))
        }
        let clones = temporaryFolders.filter { $0.hasSuffix("/X") }.flatMap { children(of: "\($0)/com.google.Chrome.code_sign_clone") }
        if !clones.isEmpty {
            found.append(Candidate(section: .apps, title: L("Copies of Chrome"),
                                   detail: L("Left behind when Chrome closes unexpectedly. Finder counts them in full, but they mostly share data with Chrome."),
                                   paths: clones, safety: .cache, guards: [chrome]))
        }
        let updater = "\(support)/Google/GoogleUpdater"
        if exists("\(updater)/crx_cache") {
            found.append(Candidate(section: .apps, title: L("Google update files"),
                                   detail: L("Installers of updates that are already installed."),
                                   paths: ["\(updater)/crx_cache"], safety: .cache, guards: [updater]))
        }
        let machine = "\(support)/Claude/vm_bundles/claudevm.bundle"
        let images = ["\(machine)/rootfs.img", "\(machine)/rootfs.img.zst"].filter(exists)
        if !images.isEmpty {
            found.append(Candidate(section: .apps, title: L("Claude Cowork system disk"),
                                   detail: L("Claude downloads it again, over 1 GB, the next time you use Cowork. Your Cowork sessions are kept. Quit Claude first."),
                                   paths: images, safety: .rebuild, guards: ["\(support)/Claude"]))
        }
        if exists("\(support)/ZaloData/media") {
            found.append(Candidate(section: .apps, title: L("Zalo photos and files"),
                                   detail: L("Media from your chats. Zalo may no longer have the old ones on its servers."),
                                   paths: ["\(support)/ZaloData/media"], safety: .review, removal: .trash,
                                   guards: ["\(support)/ZaloData"]))
        }
        return found
    }

    /// Apple's own folders without the usual "com.apple." in front, and one that holds certificates.
    private static let keptCaches: Set<String> = ["CloudKit", "GeoServices", "FamilyCircle", "PassKit", "GameKit", "familycircled", "mkcert"]

    /// Whatever else is big in ~/Library/Caches, which macOS reserves for files apps can make again.
    private func otherCaches(besides known: [Candidate]) -> [Candidate] {
        let covered = known.flatMap(\.paths)
        let folders = children(of: caches).filter { path in
            let name = (path as NSString).lastPathComponent
            return !name.hasPrefix("com.apple.") && !Self.keptCaches.contains(name)
                && !covered.contains { $0 == path || $0.hasPrefix(path + "/") }
        }
        let updates = folders.filter { $0.hasSuffix(".ShipIt") || $0.hasSuffix("-updater") }
        var found = folders.filter { !updates.contains($0) }.map { path in
            Candidate(section: .apps, title: (path as NSString).lastPathComponent,
                      detail: L("A cache folder of this app. The app fills it again."), paths: [path], safety: .rebuild, minimum: 50_000_000)
        }
        if !updates.isEmpty {
            found.append(Candidate(section: .apps, title: L("App update files"), detail: L("Installers of updates that are already installed."),
                                   paths: updates, safety: .cache))
        }
        return found
    }

    // MARK: macOS

    private func system() -> [Candidate] {
        var found: [Candidate] = []
        let logs = old(children(of: "\(home)/Library/Logs"), days: 7)
        if !logs.isEmpty {
            found.append(Candidate(section: .system, title: L("Logs older than 7 days"),
                                   detail: L("Only needed to investigate a problem from back then."), paths: logs, safety: .cache))
        }
        let temporary = temporaryFolders.filter { $0.hasSuffix("/T") }.flatMap(children).filter {
            let name = ($0 as NSString).lastPathComponent
            return !name.hasPrefix(".") && !name.hasPrefix("com.apple.") && name != "TemporaryItems"
        }
        let oldTemporary = old(temporary, days: 1)
        if !oldTemporary.isEmpty {
            found.append(Candidate(section: .system, title: L("Temporary files older than 1 day"),
                                   detail: L("macOS deletes these itself after about 3 days. Files in use are kept."),
                                   paths: oldTemporary, safety: .rebuild))
        }
        if DiskReader.hasFullDiskAccess {
            let photos = "\(home)/Library/Containers/com.apple.mediaanalysisd/Data/Library/Caches"
            let analysis = children(of: photos)
            if !analysis.isEmpty {
                found.append(Candidate(section: .system, title: L("Photo analysis cache"),
                                       detail: L("macOS 15.1 can let this grow to tens of gigabytes. macOS makes what it needs again."),
                                       paths: analysis, safety: .cache))
            }
        }
        return found
    }

    /// Entries where nothing inside changed for `days` and no program has a file open.
    private func old(_ paths: [String], days: Double) -> [String] {
        let limit = time_t(now.timeIntervalSince1970 - days * 86400)
        return paths.filter { path in
            guard let entry = DiskReader.entry(at: path), entry.kind == .file || entry.kind == .folder,
                  entry.modified < limit else { return false }
            return DiskMeter.measure(path).modified < limit && openFiles.programs(using: path).isEmpty
        }
    }

    private func exists(_ path: String) -> Bool { access(path, F_OK) == 0 }

    private func children(of folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0 != ".DS_Store" }.sorted().map { "\(folder)/\($0)" }
    }
}
