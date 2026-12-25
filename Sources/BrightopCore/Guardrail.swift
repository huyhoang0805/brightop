import Darwin
import Foundation

/// The last check before anything is deleted, independent of the rules that proposed it.
public struct Guardrail {
    public enum Refusal: Error, Equatable {
        case missing, isLink, outsideAllowedFolders, protected, holdsRepository, tracked
    }

    let home: String
    let temporaryFolders: [String]

    public init(home: String = NSHomeDirectory(), temporaryFolders: [String] = Guardrail.userTemporaryFolders) {
        self.home = home
        self.temporaryFolders = temporaryFolders
    }

    /// The T, C and X folders macOS gives each user under /private/var/folders.
    public static let userTemporaryFolders: [String] = {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0,
              let real = realpath(buffer, nil) else { return [] }
        defer { free(real) }
        let base = (String(cString: real) as NSString).deletingLastPathComponent
        guard base.hasPrefix("/private/var/folders/") else { return [] }
        return ["T", "C", "X"].map { "\(base)/\($0)" }
    }()

    /// Never deleted, and neither is any folder that contains one of them.
    private static let kept = [
        "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications",
        "Library/Application Support", "Library/Caches", "Library/Containers", "Library/Group Containers",
        "Library/Developer/Xcode", "Library/Logs", "Library/Preferences",
    ]
    /// Never touched at all, whatever a rule says.
    private static let untouchable = [
        ".ssh", ".gnupg", ".aws", ".kube", ".config", "Library/Keychains", "Library/Mail", "Library/Messages",
        "Library/Mobile Documents", "Library/CloudStorage", "Library/Preferences", "Library/Accounts",
        "Library/Application Support/AddressBook", "Library/Application Support/MobileSync",
    ]

    /// Throws unless `path` is a real file or folder in a place this app may delete from.
    public func check(_ path: String) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw Refusal.missing }
        guard info.st_mode & S_IFMT != S_IFLNK else { throw Refusal.isLink }
        // The spelled-out path must be the real one: no "..", no links in any parent folder.
        guard let real = realpath(path, nil) else { throw Refusal.missing }
        defer { free(real) }
        guard String(cString: real) == path else { throw Refusal.isLink }

        if temporaryFolders.contains(where: { path.hasPrefix($0 + "/") }) { return }
        guard path.hasPrefix(home + "/") else { throw Refusal.outsideAllowedFolders }
        let relative = String(path.dropFirst(home.count + 1))
        guard relative.contains("/") else { throw Refusal.protected }   // nothing directly in the home folder
        for folder in Self.kept where folder == relative || folder.hasPrefix(relative + "/") { throw Refusal.protected }
        for folder in Self.untouchable
        where folder == relative || relative.hasPrefix(folder + "/") || folder.hasPrefix(relative + "/") {
            throw Refusal.protected
        }
        let parts = relative.split(separator: "/")
        if parts.contains(".git") { throw Refusal.holdsRepository }
        if access(path + "/.git", F_OK) == 0 { throw Refusal.holdsRepository }
    }

    /// Refuses build folders that someone committed: git would then report them as deleted.
    public func checkNotTracked(_ path: String) throws {
        let folder = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
        let result = Tool.run("/usr/bin/git", ["-C", folder, "ls-files", "-z", "--", name], timeout: 20)
        if result.status == 0, !result.output.isEmpty { throw Refusal.tracked }
    }
}
