// The shared memory: what a person's apps remember, shared by the lanes of
// one color. One markdown file per fact, with a small frontmatter, in
//   ~/Library/Application Support/Lanes/memory/<color>/<id>.md
// so a person can read, edit or delete it with any editor. The lanes-mcp
// server writes and searches it for the apps; the app shows it.
//
// Nothing here crosses colors: a store is one color's folder.

import Foundation

struct Memory: Identifiable, Equatable {
    let id: String          // 20261216-101500-ab12: sorts by creation time
    var created: String     // 2026-12-16T10:15:00
    var from: String        // the lane that saved it, as "Claude · Work"
    var tags: [String]
    var text: String

    // The file's contents: frontmatter, then the fact.
    var markdown: String {
        "---\ncreated: \(created)\nfrom: \(from)\ntags: \(tags.joined(separator: ", "))\n---\n\(text)\n"
    }

    // A file as remember writes it, or as a person left it after editing:
    // without frontmatter, the whole file is the fact.
    static func parse(id: String, markdown: String) -> Memory {
        var meta: [String: String] = [:]
        var body = Substring(markdown)
        if markdown.hasPrefix("---\n"),
           let end = markdown.range(of: "\n---\n", range: markdown.index(markdown.startIndex, offsetBy: 3)..<markdown.endIndex) {
            for line in markdown[markdown.index(markdown.startIndex, offsetBy: 4)..<end.lowerBound].split(separator: "\n") {
                guard let colon = line.firstIndex(of: ":") else { continue }
                meta[line[..<colon].trimmingCharacters(in: .whitespaces)] =
                    line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            body = markdown[end.upperBound...]
        }
        let tags = (meta["tags"] ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Memory(id: id, created: meta["created"] ?? "", from: meta["from"] ?? "",
                      tags: tags, text: body.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func isValidID(_ s: String) -> Bool {
        s.range(of: #"^\d{8}-\d{6}-[0-9a-f]{4}$"#, options: .regularExpression) != nil
    }
}

enum MemoryError: LocalizedError, Equatable {
    case empty, tooLong, badID, notFound, unwritable

    var errorDescription: String? {
        switch self {
        case .empty: return "text is empty"
        case .tooLong: return "keep one memory under \(MemoryStore.maxChars) characters; split it"
        case .badID: return "give the id that recall shows, like 20261216-101500-ab12"
        case .notFound: return "no memory with that id in this color"
        case .unwritable: return "couldn't write the memory folder"
        }
    }
}

struct MemoryStore {
    static let maxChars = 2000
    let dir: URL

    // Lanes' data folder: ~/Library/Application Support/Lanes. Colors are
    // the names in .lanes-color (lowercase letters), never a path.
    init(lanesDir: String, color: String) {
        let safe = color.range(of: "^[a-z]+$", options: .regularExpression) != nil ? color : "orange"
        dir = URL(fileURLWithPath: lanesDir).appendingPathComponent("memory").appendingPathComponent(safe)
    }

    // Newest first.
    func all() -> [Memory] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") }.sorted(by: >).compactMap { name in
            guard let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) else { return nil }
            return Memory.parse(id: String(name.dropLast(3)), markdown: text)
        }
    }

    @discardableResult
    func remember(_ text: String, tags: [String] = [], from: String, now: Date = Date()) throws -> Memory {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw MemoryError.empty }
        guard text.count <= Self.maxChars else { throw MemoryError.tooLong }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let iso = DateFormatter()
        iso.locale = stamp.locale
        iso.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let id = stamp.string(from: now) + "-" + String(format: "%04x", UInt16.random(in: 0...UInt16.max))
        let memory = Memory(id: id, created: iso.string(from: now), from: from,
                            tags: tags.map { $0.trimmingCharacters(in: .whitespaces) }
                                .filter { !$0.isEmpty && !$0.contains(",") && !$0.contains("\n") },
                            text: text)
        try locked {
            // Atomic: a reader never sees half a file.
            try Data(memory.markdown.utf8).write(to: dir.appendingPathComponent(id + ".md"), options: .atomic)
        }
        return memory
    }

    func forget(_ id: String) throws {
        guard Memory.isValidID(id) else { throw MemoryError.badID }
        let file = dir.appendingPathComponent(id + ".md")
        guard FileManager.default.fileExists(atPath: file.path) else { throw MemoryError.notFound }
        try locked { try FileManager.default.removeItem(at: file) }
    }

    // The memories that share words with the query, best first; an empty
    // query gives the newest.
    func recall(_ query: String, limit: Int = 8) -> [Memory] {
        let all = all()
        let q = Self.terms(query)
        guard !q.isEmpty else { return Array(all.prefix(limit)) }
        let scored: [(memory: Memory, score: Double)] = all.map { ($0, Self.score(q, $0)) }.filter { $0.score > 0 }
        let ranked = scored.sorted { a, b in a.score != b.score ? a.score > b.score : a.memory.id > b.memory.id }
        return ranked.prefix(limit).map { $0.memory }
    }

    // ---- search ----

    // Words that say nothing about a fact, in English and Italian, the
    // languages the spike's evals ran in.
    static let stopWords: Set<String> = Set("""
        the a an and or of to in on for with is are was were be what which who how do does did my me i \
        il lo la gli le un una di da con su per tra fra e o che chi come cosa è sono del della dei delle \
        al alla ai mi ho
        """.split(separator: " ").map(String.init))

    static func terms(_ s: String) -> Set<String> {
        var out = Set<String>()
        var word = ""
        func flush() {
            let w = word.lowercased()
            if w.count > 1 && !stopWords.contains(w) { out.insert(w) }
            word = ""
        }
        for ch in s {
            if ch.isLetter || ch.isNumber || ch == "_" || ch == "'" || ch == "-" { word.append(ch) } else { flush() }
        }
        flush()
        return out
    }

    // One point per query word found; 0.6 for a word of five letters or
    // more whose first five match (client/clients, fattura/fatture).
    static func score(_ query: Set<String>, _ m: Memory) -> Double {
        let hay = terms(m.text + " " + m.tags.joined(separator: " "))
        return query.reduce(0) { sum, q in
            if hay.contains(q) { return sum + 1 }
            if q.count >= 5, hay.contains(where: { $0.count >= 5 && $0.prefix(5) == q.prefix(5) }) { return sum + 0.6 }
            return sum
        }
    }

    // ---- writing ----

    // One writer at a time across processes: every lane's server and the
    // app write this folder.
    private func locked(_ body: () throws -> Void) throws {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch { throw MemoryError.unwritable }
        let fd = open(dir.appendingPathComponent(".lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw MemoryError.unwritable }
        defer { close(fd) }
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN) }
        try body()
    }
}
