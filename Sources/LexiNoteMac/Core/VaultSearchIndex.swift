import Foundation

struct VaultSearchHit: Identifiable, Hashable {
    let noteID: String
    let title: String
    let score: Double
    let snippet: String
    let matchedTerms: [String]
    var id: String { noteID }
}

struct VaultFindMatchLine: Identifiable, Hashable {
    let lineNumber: Int
    let preview: String
    var id: Int { lineNumber }
}

struct VaultFindNoteResult: Identifiable, Hashable {
    let noteID: String
    let title: String
    let notebook: String
    let matchCount: Int
    let lines: [VaultFindMatchLine]
    var id: String { noteID }
}

struct VaultReplaceReport: Equatable {
    var matchedNotes: Int = 0
    var modifiedNotes: Int = 0
    var totalReplacements: Int = 0
    var results: [VaultFindNoteResult] = []
}

/// Incremental CJK bi-gram + Latin word BM25 inverted index and cross-note global Find & Replace engine.
final class VaultSearchIndex {
    private struct IndexedDoc {
        let noteID: String
        let signature: String
        let title: String
        let content: String
        let length: Int
        let titleTf: [String: Int]
        let bodyTf: [String: Int]
    }

    private var docs: [String: IndexedDoc] = [:]
    private var postings: [String: Set<String>] = [:]
    private var totalLength: Int = 0

    static func tokenize(_ text: String) -> [String] {
        let lower = text.lowercased()
        var tokens: [String] = []
        var latin = ""
        var cjkRun: [Character] = []

        func flushLatin() {
            if latin.count >= 2 { tokens.append(latin) }
            latin.removeAll(keepingCapacity: true)
        }

        func flushCjk() {
            if cjkRun.count == 1 {
                tokens.append(String(cjkRun[0]))
            } else if cjkRun.count > 1 {
                for i in 0..<(cjkRun.count - 1) {
                    tokens.append(String([cjkRun[i], cjkRun[i + 1]]))
                }
            }
            cjkRun.removeAll(keepingCapacity: true)
        }

        for ch in lower {
            let scalar = ch.unicodeScalars.first?.value ?? 0
            if scalar >= 0x4E00 && scalar <= 0x9FFF {
                flushLatin()
                cjkRun.append(ch)
            } else if ch.isLetter || ch.isNumber || ch == "_" {
                flushCjk()
                latin.append(ch)
            } else {
                flushLatin()
                flushCjk()
            }
        }
        flushLatin()
        flushCjk()
        return tokens
    }

    private static func quickHash(_ text: String) -> String {
        var h: UInt32 = 2166136261
        for u in text.utf8.prefix(16_000) {
            h ^= UInt32(u)
            h = h &* 16777619
        }
        return "\(text.utf8.count):\(String(h, radix: 16))"
    }

    private static func signature(for note: Note) -> String {
        "\(Int(note.updatedAt.timeIntervalSince1970 * 1000)):\(quickHash(note.title)):\(quickHash(note.content)):\(note.tags.joined(separator: ","))"
    }

    var count: Int { docs.count }

    func clear() {
        docs.removeAll()
        postings.removeAll()
        totalLength = 0
    }

    func remove(noteID: String) {
        guard let existing = docs.removeValue(forKey: noteID) else { return }
        totalLength = max(0, totalLength - existing.length)
        for term in existing.titleTf.keys {
            postings[term]?.remove(noteID)
            if postings[term]?.isEmpty == true { postings.removeValue(forKey: term) }
        }
        for term in existing.bodyTf.keys {
            postings[term]?.remove(noteID)
            if postings[term]?.isEmpty == true { postings.removeValue(forKey: term) }
        }
    }

    @discardableResult
    func upsert(_ note: Note) -> Bool {
        if note.isTrashed {
            remove(noteID: note.id)
            return false
        }
        let sig = Self.signature(for: note)
        if let existing = docs[note.id], existing.signature == sig {
            return false
        }
        if docs[note.id] != nil {
            remove(noteID: note.id)
        }
        var titleTf: [String: Int] = [:]
        let titleTokens = Self.tokenize("\(note.title) \(note.tags.joined(separator: " "))")
        for t in titleTokens {
            titleTf[t, default: 0] += 1
            postings[t, default: []].insert(note.id)
        }
        var bodyTf: [String: Int] = [:]
        let bodyTokens = Self.tokenize(String(note.content.prefix(32_000)))
        for t in bodyTokens {
            bodyTf[t, default: 0] += 1
            postings[t, default: []].insert(note.id)
        }
        let docLen = max(1, titleTokens.count + bodyTokens.count)
        docs[note.id] = IndexedDoc(
            noteID: note.id,
            signature: sig,
            title: note.displayTitle,
            content: note.content,
            length: docLen,
            titleTf: titleTf,
            bodyTf: bodyTf
        )
        totalLength += docLen
        return true
    }

    /// Incrementally syncs against a vault note list; returns count of re-indexed notes.
    @discardableResult
    func syncNotes(_ notes: [Note]) -> Int {
        var activeIDs: Set<String> = []
        var updated = 0
        for note in notes where !note.isTrashed {
            activeIDs.insert(note.id)
            if upsert(note) { updated += 1 }
        }
        for id in Array(docs.keys) where !activeIDs.contains(id) {
            remove(noteID: id)
        }
        return updated
    }

    func search(query: String, limit: Int = 30) -> [VaultSearchHit] {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !docs.isEmpty else { return [] }
        let qTerms = Array(Set(Self.tokenize(cleaned)))
        let qLower = cleaned.lowercased()

        var candidates: Set<String> = []
        for term in qTerms {
            if let ids = postings[term] {
                candidates.formUnion(ids)
            }
        }
        if candidates.isEmpty {
            for (id, doc) in docs {
                if doc.title.lowercased().contains(qLower) || doc.content.lowercased().contains(qLower) {
                    candidates.insert(id)
                }
            }
        }

        let totalDocs = Double(docs.count)
        let avgLen = max(1.0, Double(totalLength) / totalDocs)
        let k1 = 1.5
        let b = 0.75
        var hits: [VaultSearchHit] = []

        for id in candidates {
            guard let doc = docs[id] else { continue }
            var score = 0.0
            var matched: [String] = []
            for term in qTerms {
                let df = Double(postings[term]?.count ?? 0)
                guard df > 0 else { continue }
                let idf = log(1.0 + (totalDocs - df + 0.5) / (df + 0.5))
                let weightedTf = Double(doc.titleTf[term] ?? 0) * 3.0 + Double(doc.bodyTf[term] ?? 0)
                if weightedTf > 0 {
                    matched.append(term)
                    score += idf * ((weightedTf * (k1 + 1.0)) / (weightedTf + k1 * (1.0 - b + b * (Double(doc.length) / avgLen))))
                }
            }
            if doc.title.lowercased().contains(qLower) {
                score += 6.0
            } else if doc.content.lowercased().contains(qLower) {
                score += 2.5
            }
            guard score > 0 else { continue }
            hits.append(VaultSearchHit(
                noteID: doc.noteID,
                title: doc.title,
                score: (score * 1000.0).rounded() / 1000.0,
                snippet: Self.extractSnippet(doc.content, queryLower: qLower),
                matchedTerms: matched
            ))
        }
        hits.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.noteID < b.noteID
        }
        return Array(hits.prefix(max(1, limit)))
    }

    private static func extractSnippet(_ content: String, queryLower: String) -> String {
        let flat = content.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !flat.isEmpty else { return "" }
        if let range = flat.lowercased().range(of: queryLower) {
            let offset = flat.distance(from: flat.startIndex, to: range.lowerBound)
            let startOffset = max(0, offset - 32)
            let startIdx = flat.index(flat.startIndex, offsetBy: startOffset)
            let slice = String(flat[startIdx...].prefix(140))
            return "\(startOffset > 0 ? "…" : "")\(slice)\(startOffset + 140 < flat.count ? "…" : "")"
        }
        return String(flat.prefix(140))
    }

    // MARK: - Cross-Note Global Find & Replace

    private static func compileRegex(pattern: String, useRegex: Bool, caseSensitive: Bool) throws -> NSRegularExpression {
        guard !pattern.isEmpty else {
            throw NSError(domain: "LexiNote.FindReplace", code: 1, userInfo: [NSLocalizedDescriptionKey: "查找内容不能为空"])
        }
        let expr = useRegex ? pattern : NSRegularExpression.escapedPattern(for: pattern)
        let opts: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
        return try NSRegularExpression(pattern: expr, options: opts)
    }

    static func findInVault(
        notes: [Note],
        pattern: String,
        useRegex: Bool = false,
        caseSensitive: Bool = false,
        noteIDs: Set<String>? = nil
    ) throws -> [VaultFindNoteResult] {
        let regex = try compileRegex(pattern: pattern, useRegex: useRegex, caseSensitive: caseSensitive)
        var results: [VaultFindNoteResult] = []
        for note in notes where !note.isTrashed {
            if let scope = noteIDs, !scope.contains(note.id) { continue }
            let body = note.content as NSString
            let matches = regex.matches(in: note.content, range: NSRange(location: 0, length: body.length))
            let matchCount = matches.count
            var lineHits: [VaultFindMatchLine] = []
            var lastStart = -1
            for match in matches {
                let line = body.lineRange(for: NSRange(location: match.range.location, length: 0))
                guard line.location != lastStart else { continue }
                lastStart = line.location
                let number = body.substring(to: line.location).components(separatedBy: "\n").count
                let preview = body.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
                lineHits.append(VaultFindMatchLine(lineNumber: number, preview: String(preview.prefix(120))))
                if lineHits.count == 6 { break }
            }
            if matchCount > 0 {
                results.append(VaultFindNoteResult(
                    noteID: note.id,
                    title: note.displayTitle,
                    notebook: note.notebook,
                    matchCount: matchCount,
                    lines: lineHits
                ))
            }
        }
        return results
    }

    @MainActor
    static func replaceInVault(
        library: LibraryStore,
        vaultID: String,
        pattern: String,
        replacement: String,
        useRegex: Bool = false,
        caseSensitive: Bool = false,
        noteIDs: Set<String>? = nil,
        dryRun: Bool = false
    ) throws -> VaultReplaceReport {
        let regex = try compileRegex(pattern: pattern, useRegex: useRegex, caseSensitive: caseSensitive)
        let scoped = library.notes.filter { !$0.isTrashed && $0.vaultID == vaultID }
        let preview = try findInVault(notes: scoped, pattern: pattern, useRegex: useRegex, caseSensitive: caseSensitive, noteIDs: noteIDs)
        var report = VaultReplaceReport(matchedNotes: preview.count, modifiedNotes: 0, totalReplacements: 0, results: preview)
        if dryRun {
            report.totalReplacements = preview.reduce(0) { $0 + $1.matchCount }
            return report
        }
        let targetIDs = Set(preview.map(\.noteID))
        let template = useRegex ? replacement : NSRegularExpression.escapedTemplate(for: replacement)
        for idx in library.notes.indices {
            let note = library.notes[idx]
            guard note.vaultID == vaultID, !note.isTrashed, targetIDs.contains(note.id) else { continue }
            let original = note.content
            let nsRange = NSRange(original.startIndex..., in: original)
            let count = regex.numberOfMatches(in: original, options: [], range: nsRange)
            guard count > 0 else { continue }
            let updated = regex.stringByReplacingMatches(in: original, options: [], range: nsRange, withTemplate: template)
            if updated != original {
                let failure = NSError(domain: "LexiNote.FindReplace", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "已保存 \(report.modifiedNotes) 篇。在「\(note.displayTitle)」处停止，请检查冲突、版本快照和写入权限。"
                ])
                guard library.pendingConflicts[note.id] == nil,
                      library.historyStore.recordRevision(for: note, reason: .manual, policy: library.historyPolicy).revision != nil
                else { throw failure }
                library.notes[idx].content = updated
                library.notes[idx].updatedAt = Date()
                guard library.saveNoteNow(note.id, fallbackNotebook: note.notebook) else {
                    library.notes[idx] = note
                    throw failure
                }
                report.modifiedNotes += 1
                report.totalReplacements += count
            }
        }
        return report
    }
}
