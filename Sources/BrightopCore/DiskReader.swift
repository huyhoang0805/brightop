import Darwin
import Foundation

/// One file or folder as the file system describes it.
struct DiskEntry {
    enum Kind { case file, folder, link, other }

    var name = ""
    var kind = Kind.other
    var modified: time_t = 0
    var inode: UInt64 = 0
    var links: UInt32 = 1
    var allocated: Int64 = 0
    /// Bytes no other file shares. APFS lets copies ("clones") share their data.
    var own: Int64 = 0
    var cloneID: UInt64 = 0
    var clones: UInt32 = 1
}

/// Reads whole folders with getattrlistbulk, which returns sizes together with names and is the
/// only way to learn how much of a file is shared with clones.
enum DiskReader {
    /// Folders macOS guards with a question to the user, or refuses without Full Disk Access.
    static let guarded: [String] = {
        let home = NSHomeDirectory()
        return ["Library/Containers", "Library/Group Containers", "Library/Daemon Containers", "Library/Mobile Documents",
                "Library/CloudStorage", "Library/Mail", "Library/Messages", "Library/Safari", "Library/Calendars",
                "Library/Application Support/AddressBook", "Library/Application Support/com.apple.TCC",
                "Pictures/Photos Library.photoslibrary", "Music", ".Trash"].map { "\(home)/\($0)" }
    }()

    static let hasFullDiskAccess: Bool = {
        let file = open(NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if file >= 0 { close(file) }
        return file >= 0
    }()

    /// Reading must never download files that only exist in iCloud.
    static func keepCloudFilesInTheCloud() {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    static func canRead(_ path: String) -> Bool { hasFullDiskAccess || !guarded.contains(path) }

    private static let returnedAttributes: UInt32 = 0x8000_0000, errorAttribute: UInt32 = 0x2000_0000
    private static let common: UInt32 = 0x1 | 0x8 | 0x400 | 0x0200_0000   // name, type, modified, file id
    private static let file: UInt32 = 0x1 | 0x4                           // link count, allocated size
    private static let extended: UInt32 = 0x8 | 0x100 | 0x1000            // private size, clone id, clone count
    private static let options = UInt64(FSOPT_NOFOLLOW) | 0x20            // FSOPT_ATTR_CMN_EXTENDED

    private static func request() -> attrlist {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = returnedAttributes | errorAttribute | common
        list.fileattr = file
        list.forkattr = extended
        return list
    }

    /// Calls `body` with each batch of entries. Returns false if the folder could not be read.
    static func list(_ path: String, volume: inout dev_t?, buffer: UnsafeMutableRawBufferPointer,
                     _ body: ([DiskEntry]) -> Void) -> Bool {
        guard canRead(path) else { return false }
        let folder = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { return false }
        defer { close(folder) }
        var info = stat()
        guard fstat(folder, &info) == 0 else { return false }
        if volume == nil { volume = info.st_dev }
        guard volume == info.st_dev else { return true }   // another disk is mounted here

        var attributes = request()
        while true {
            let count = getattrlistbulk(folder, &attributes, buffer.baseAddress!, buffer.count, options)
            if count == 0 { return true }
            if count < 0 { return false }
            var entries: [DiskEntry] = []
            entries.reserveCapacity(Int(count))
            var offset = 0
            for _ in 0..<count {
                let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                if let entry = parse(buffer, at: offset) { entries.append(entry) }
                offset += length
            }
            body(entries)
        }
    }

    static func entry(at path: String) -> DiskEntry? {
        var attributes = request()
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 4096, alignment: 8)
        defer { buffer.deallocate() }
        guard getattrlist(path, &attributes, buffer.baseAddress!, buffer.count, UInt32(options)) == 0 else { return nil }
        return parse(buffer, at: 0)
    }

    private static func parse(_ buffer: UnsafeMutableRawBufferPointer, at start: Int) -> DiskEntry? {
        var cursor = start + 4
        func next<T>(_ type: T.Type) -> T {
            defer { cursor += MemoryLayout<T>.size }
            return buffer.loadUnaligned(fromByteOffset: cursor, as: type)
        }
        let returned = next(attribute_set_t.self)
        if returned.commonattr & errorAttribute != 0, next(UInt32.self) != 0 { return nil }
        var entry = DiskEntry()
        if returned.commonattr & 0x1 != 0 {
            let base = cursor
            let reference = next(attrreference_t.self)
            entry.name = String(cString: buffer.baseAddress!.advanced(by: base + Int(reference.attr_dataoffset))
                .assumingMemoryBound(to: CChar.self))
        }
        if returned.commonattr & 0x8 != 0 {
            switch next(UInt32.self) {   // vnode types from sys/vnode.h
            case 1: entry.kind = .file
            case 2: entry.kind = .folder
            case 5: entry.kind = .link
            default: entry.kind = .other
            }
        }
        if returned.commonattr & 0x400 != 0 { entry.modified = next(timespec.self).tv_sec }
        if returned.commonattr & 0x0200_0000 != 0 { entry.inode = next(UInt64.self) }
        if returned.fileattr & 0x1 != 0 { entry.links = next(UInt32.self) }
        if returned.fileattr & 0x4 != 0 { entry.allocated = next(Int64.self) }
        entry.own = entry.allocated
        if returned.forkattr & 0x8 != 0 { entry.own = min(next(Int64.self), entry.allocated) }
        if returned.forkattr & 0x100 != 0 { entry.cloneID = next(UInt64.self) }
        if returned.forkattr & 0x1000 != 0 { entry.clones = max(1, next(UInt32.self)) }
        return entry
    }
}
