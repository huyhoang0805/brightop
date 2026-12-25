import Darwin
import Foundation

public struct Footprint {
    public var files = 0
    /// What Finder and `du` show.
    public var allocated: Int64 = 0
    /// Freed for certain by deleting these files: data shared with nothing else.
    public var own: Int64 = 0
    /// Allocated size with shared data split evenly among its copies, so folders add up to the disk.
    public var share: Int64 = 0
    public var modified: time_t = 0
    public var unreadableFolders = 0
}

/// Works out what deleting a set of items really gives back.
///
/// APFS clones and hard links share data, and shared data is only freed once every copy is gone.
/// A copied project shows the same gigabytes twice in Finder, yet deleting one copy frees nothing.
public final class SharedData {
    private struct Key: Hashable { let id: UInt64; let isLink: Bool }
    private struct Group { var copies: UInt32; var seen: UInt32; var bytes: Int64; var owners: Int32 }
    private struct Step: Hashable { let owners: Int32; let item: Int32 }

    private let lock = NSLock()
    private var groups: [Key: Group] = [:]
    // Most groups have the same few owners, so each distinct set of owners is stored once.
    private var ownerSets: [[Int32]] = [[]]
    private var steps: [Step: Int32] = [:]
    private var complete: [(owners: Set<Int32>, bytes: Int64)] = []

    public init() {}

    func add(_ entries: [DiskEntry], owner: Int32) {
        lock.lock()
        defer { lock.unlock() }
        for entry in entries {
            let isLink = entry.links > 1
            let key = Key(id: isLink ? entry.inode : entry.cloneID, isLink: isLink)
            let bytes = isLink ? entry.own : entry.allocated - entry.own
            var group = groups[key] ?? Group(copies: isLink ? entry.links : entry.clones, seen: 0, bytes: bytes, owners: 0)
            group.seen += 1
            group.owners = adding(owner, to: group.owners)
            groups[key] = group
        }
    }

    private func adding(_ item: Int32, to owners: Int32) -> Int32 {
        if ownerSets[Int(owners)].contains(item) { return owners }
        let step = Step(owners: owners, item: item)
        if let known = steps[step] { return known }
        let set = (ownerSets[Int(owners)] + [item]).sorted()
        let index = ownerSets.firstIndex(of: set) ?? ownerSets.count
        if index == ownerSets.count { ownerSets.append(set) }
        steps[step] = Int32(index)
        return Int32(index)
    }

    /// Keeps only data whose every copy was seen, summed per set of owners, and drops the rest.
    public func finish() {
        lock.lock()
        defer { lock.unlock() }
        var sums: [Int32: Int64] = [:]
        for group in groups.values where group.seen >= group.copies { sums[group.owners, default: 0] += group.bytes }
        complete = sums.map { (Set(ownerSets[Int($0.key)]), $0.value) }
        groups = [:]
        steps = [:]
        ownerSets = [[]]
    }

    /// Shared bytes that go away when all of `items` do. Add each item's `own` for the total.
    public func freed(byDeleting items: Set<Int32>) -> Int64 {
        complete.reduce(0) { $1.owners.isSubset(of: items) ? $0 + $1.bytes : $0 }
    }

    /// The items that hold the other copies of this item's data, the largest overlap first.
    public func partners(of item: Int32) -> [Int32] {
        var overlap: [Int32: Int64] = [:]
        for group in complete where group.owners.contains(item) {
            for other in group.owners where other != item { overlap[other, default: 0] += group.bytes }
        }
        return overlap.sorted { $0.value > $1.value }.map(\.key)
    }
}

public enum DiskMeter {
    /// Adds up everything below `path`. Give `shared` to also learn which data is shared with other items.
    public static func measure(_ path: String, owner: Int32 = 0, shared: SharedData? = nil,
                               isCancelled: () -> Bool = { false }) -> Footprint {
        var total = Footprint()
        guard let root = DiskReader.entry(at: path) else { return total }
        guard root.kind == .folder else {
            add([root], to: &total, owner: owner, shared: shared)
            return total
        }
        total.modified = root.modified
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 256 << 10, alignment: 8)
        defer { buffer.deallocate() }
        var folders = [path], volume: dev_t?
        while let folder = folders.popLast() {
            if isCancelled() { break }
            let isReadable = DiskReader.list(folder, volume: &volume, buffer: buffer) { entries in
                for entry in entries where entry.kind == .folder { folders.append(folder + "/" + entry.name) }
                add(entries, to: &total, owner: owner, shared: shared)
            }
            if !isReadable { total.unreadableFolders += 1 }
        }
        return total
    }

    private static func add(_ entries: [DiskEntry], to total: inout Footprint, owner: Int32, shared: SharedData?) {
        var sharing: [DiskEntry] = []
        for entry in entries {
            total.modified = max(total.modified, entry.modified)
            guard entry.kind != .folder else { continue }
            total.files += 1
            total.allocated += entry.allocated
            if entry.links > 1 {
                total.share += entry.allocated / Int64(entry.links)
                sharing.append(entry)
            } else {
                total.own += entry.own
                total.share += entry.own + (entry.allocated - entry.own) / Int64(entry.clones)
                if entry.clones > 1 { sharing.append(entry) }
            }
        }
        if !sharing.isEmpty { shared?.add(sharing, owner: owner) }
    }
}
