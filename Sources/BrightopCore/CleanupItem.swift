import Foundation

public enum CleanupSection: Int, CaseIterable {
    case packages, apps, builds, dependencies, system, largeFiles

    public var title: String {
        switch self {
        case .packages: return L("Package managers and dev tools")
        case .apps: return L("App caches")
        case .builds: return L("Project build output")
        case .dependencies: return L("Project dependencies")
        case .system: return L("macOS and temporary files")
        case .largeFiles: return L("Large files")
        }
    }
}

public enum Safety {
    case cache      // made again by itself, nothing to do afterwards
    case rebuild    // nothing is lost, but it takes a download, an install or a build to get back
    case review     // may hold something only the user can judge

    public var title: String {
        switch self {
        case .cache: return L("Safe")
        case .rebuild: return L("Needs rebuild")
        case .review: return L("Check first")
        }
    }
}

public enum Removal: Equatable {
    case delete
    case trash
    /// Tools that say their cache must not be deleted by hand get to clean it themselves.
    case command(executable: String, arguments: [String])
}

/// Something a rule suggests removing, before it is measured.
struct Candidate {
    var section: CleanupSection
    var title: String
    var detail: String
    var paths: [String]
    var safety: Safety
    var removal = Removal.delete
    /// Nothing is removed while a program has files open in these folders.
    var guards: [String] = []
    /// Nor while a developer tool runs in this folder.
    var project: String?
    var lastUsed: Date?
    /// Items smaller than this are left out of the list.
    var minimum: Int64 = 1_000_000
}

public struct CleanupItem: Identifiable {
    public let id: Int32
    public let section: CleanupSection
    public let title: String
    public let detail: String
    public internal(set) var paths: [String]
    public let safety: Safety
    public let removal: Removal
    public let lastUsed: Date?
    public internal(set) var footprint: Footprint
    /// Programs that have to be closed first.
    public internal(set) var usedBy: [String]
    let guards: [String]
    let project: String?

    public var isBusy: Bool { !usedBy.isEmpty }

    /// What will be run or removed, in the words a developer would type.
    public var commandLine: String? {
        guard case .command(let executable, let arguments) = removal else { return nil }
        return ([(executable as NSString).lastPathComponent] + arguments).joined(separator: " ")
    }
}
