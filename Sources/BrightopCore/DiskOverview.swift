import Darwin
import Foundation

/// Where the disk went, by APFS volume. System Settings lumps most of this together as "System Data".
public struct DiskOverview {
    public var total: Int64 = 0, free: Int64 = 0
    /// Free right now, without what macOS could still clear. Changes at once when files are deleted.
    public var unused: Int64 = 0
    /// The read-only macOS volume, its updates and the recovery system.
    public var system: Int64 = 0
    /// Memory macOS moved to disk. A restart empties it.
    public var swap: Int64 = 0
    /// Everything else: apps, the user's files, caches.
    public var data: Int64 { max(0, total - free - system - swap) }

    public static func now() -> DiskOverview {
        var overview = DiskOverview(), info = statfs()
        guard statfs("/System/Volumes/Data", &info) == 0 else { return overview }
        overview.total = Int64(info.f_blocks) * Int64(info.f_bsize)
        overview.unused = Int64(info.f_bavail) * Int64(info.f_bsize)
        // Finder also counts what macOS would clear by itself, so this is the number people compare with.
        let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        overview.free = max(overview.unused, values?.volumeAvailableCapacityForImportantUsage ?? 0)
        overview.system = used("/") + used("/System/Volumes/Preboot") + used("/System/Volumes/Update")
        overview.swap = used("/System/Volumes/VM")
        return overview
    }

    private static func used(_ volume: String) -> Int64 {
        var attributes = attrlist()
        attributes.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        attributes.volattr = 0x8000_0000 | 0x0080_0000   // ATTR_VOL_INFO, ATTR_VOL_SPACEUSED
        var answer: (length: UInt32, low: UInt32, high: UInt32) = (0, 0, 0)
        guard getattrlist(volume, &attributes, &answer, MemoryLayout.size(ofValue: answer), 0) == 0,
              answer.length >= 12 else { return 0 }
        return Int64(answer.high) << 32 | Int64(answer.low)
    }
}

/// The contents of one folder with their sizes, for finding out what fills the disk.
public struct FolderEntry: Identifiable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let isFolder: Bool
    public let footprint: Footprint
    /// macOS keeps this folder from apps without Full Disk Access.
    public let isGuarded: Bool
}

public enum FolderSizes {
    /// Blocks until done; `onEntry` is called from several threads.
    public static func measure(_ folder: String, isCancelled: @escaping () -> Bool, onEntry: @escaping (FolderEntry) -> Void) {
        DiskReader.keepCloudFilesInTheCloud()
        let pool = WorkPool()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
            let path = folder == "/" ? "/\(name)" : "\(folder)/\(name)"
            guard let entry = DiskReader.entry(at: path), entry.kind == .file || entry.kind == .folder else { continue }
            pool.add {
                guard !isCancelled() else { return }
                let isGuarded = !DiskReader.canRead(path)
                let footprint = isGuarded ? Footprint() : DiskMeter.measure(path, isCancelled: isCancelled)
                if !isCancelled() {
                    onEntry(FolderEntry(path: path, name: name, isFolder: entry.kind == .folder, footprint: footprint, isGuarded: isGuarded))
                }
            }
        }
        pool.run(threads: 4)
    }

    /// Whether the explorer may offer to move this to the Trash: the user's own files, not app data.
    public static func canTrash(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        guard path.hasPrefix(home + "/"), !path.dropFirst(home.count + 1).hasPrefix("Library"),
              !path.dropFirst(home.count + 1).hasPrefix(".") else { return false }
        return (try? Guardrail(home: home).check(path)) != nil
    }
}

public enum StorageAccess { public static var hasFullDiskAccess: Bool { DiskReader.hasFullDiskAccess } }
