import Foundation

struct TokenTotals {
    var input = 0, cacheWrite = 0, cacheRead = 0, output = 0
    var allInput: Int { input + cacheWrite + cacheRead }

    static func + (a: TokenTotals, b: TokenTotals) -> TokenTotals {
        TokenTotals(input: a.input + b.input, cacheWrite: a.cacheWrite + b.cacheWrite,
                    cacheRead: a.cacheRead + b.cacheRead, output: a.output + b.output)
    }
}

struct TokenUsage {
    var today: [(model: String, totals: TokenTotals)] = []
    var todayTotal = TokenTotals()
    var weekTotal = TokenTotals()
}

/// Sums token usage from Claude Code's local transcripts (`~/.claude/projects/**/*.jsonl`).
/// Transcripts only grow, so after the first scan just the newly appended bytes are read.
final class TokenScanner {
    private struct Entry { let at: Date; let model: String; let totals: TokenTotals }

    private let root: URL
    private var offsets: [String: UInt64] = [:]
    private var entries: [String: Entry] = [:]
    private let isoFormatter = ISO8601DateFormatter()

    init(root: URL) { self.root = root }

    func scan(now: Date = Date()) -> TokenUsage {
        let today = Calendar.current.startOfDay(for: now)
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: today) ?? today
        entries = entries.filter { $0.value.at >= weekStart }

        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "jsonl",
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  let modified = values.contentModificationDate, modified >= weekStart,
                  let size = values.fileSize else { continue }
            readNewLines(of: url, size: UInt64(size), since: weekStart)
        }

        var usage = TokenUsage(), models: [String: TokenTotals] = [:]
        for entry in entries.values {
            usage.weekTotal = usage.weekTotal + entry.totals
            guard entry.at >= today else { continue }
            usage.todayTotal = usage.todayTotal + entry.totals
            models[entry.model] = (models[entry.model] ?? TokenTotals()) + entry.totals
        }
        usage.today = models.map { ($0.key, $0.value) }.sorted { $0.1.output > $1.1.output }
        return usage
    }

    private func readNewLines(of url: URL, size: UInt64, since: Date) {
        var offset = offsets[url.path] ?? 0
        if size < offset { offset = 0 }   // rewritten; entries are keyed, so rereading is harmless
        guard size > offset, let file = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: offset)) != nil else { return }

        var carry = Data()
        while true {
            let isDone: Bool = autoreleasepool {
                guard let chunk = try? file.read(upToCount: 4 << 20), !chunk.isEmpty else { return true }
                carry.append(chunk)
                guard let lastNewline = carry.lastIndex(of: 0x0A) else { return false }
                let complete = carry[carry.startIndex...lastNewline]
                parse(complete, since: since)
                offset += UInt64(complete.count)
                carry = Data(carry[(lastNewline + 1)...])
                return false
            }
            if isDone { break }
        }
        offsets[url.path] = offset   // an unfinished last line is read again next time
    }

    private static let marker = Data(#""type":"assistant""#.utf8)

    private func parse(_ data: Data, since: Date) {
        var searchStart = data.startIndex
        while let hit = data.range(of: Self.marker, in: searchStart..<data.endIndex) {
            let lineStart = data[searchStart..<hit.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? searchStart
            let lineEnd = data[hit.upperBound...].firstIndex(of: 0x0A) ?? data.endIndex
            record(data[lineStart..<lineEnd], since: since)
            searchStart = min(lineEnd + 1, data.endIndex)
        }
    }

    private func record(_ line: Data, since: Date) {
        guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              row["type"] as? String == "assistant",
              let message = row["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let model = message["model"] as? String, model != "<synthetic>",
              let stamp = row["timestamp"] as? String,
              let at = date(stamp), at >= since
        else { return }

        func count(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        let totals = TokenTotals(input: count("input_tokens"), cacheWrite: count("cache_creation_input_tokens"),
                                 cacheRead: count("cache_read_input_tokens"), output: count("output_tokens"))
        // One reply is logged once per content block; keep its most complete row, not the sum.
        let key = "\(message["id"] as? String ?? "")|\(row["requestId"] as? String ?? row["uuid"] as? String ?? "")"
        if let known = entries[key], known.totals.output > totals.output { return }
        entries[key] = Entry(at: at, model: model, totals: totals)
    }

    /// Transcripts write "2026-12-24T06:23:00.000Z". Reading that by hand saves nearly half of the
    /// scan compared with ISO8601DateFormatter, which stays as the fallback for anything else.
    private func date(_ stamp: String) -> Date? {
        let text = Array(stamp.utf8)
        guard text.count >= 20, text.last == UInt8(ascii: "Z"), text[10] == UInt8(ascii: "T") else {
            return isoFormatter.date(from: stamp)
        }
        func number(_ range: Range<Int>) -> Int32 { text[range].reduce(0) { $0 * 10 + Int32($1) - 48 } }
        var parts = tm()
        parts.tm_year = number(0..<4) - 1900
        parts.tm_mon = number(5..<7) - 1
        parts.tm_mday = number(8..<10)
        parts.tm_hour = number(11..<13)
        parts.tm_min = number(14..<16)
        parts.tm_sec = number(17..<19)
        return Date(timeIntervalSince1970: Double(timegm(&parts)))
    }
}
