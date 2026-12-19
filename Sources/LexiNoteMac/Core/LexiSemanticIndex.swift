import Foundation
import NaturalLanguage

struct SemanticSearchHit: Identifiable, Hashable {
    let fileID: String
    let path: String
    let title: String
    let score: Double
    let snippet: String
    let tags: [String]
    let engine: String

    var id: String { fileID }

    func toRpcDictionary() -> [String: Any] {
        [
            "fileId": fileID,
            "path": path,
            "title": title,
            "score": score,
            "snippet": snippet,
            "tags": tags,
            "engine": engine
        ]
    }
}

/// Persistent local semantic vector index for macOS (NaturalLanguage NLEmbedding + CJK bi-gram TF-IDF hybrid).
///
/// Persists normalized content-hash embeddings per vault in `<storageRoot>/.semantic-index-<vaultId>.json`,
/// incrementally updating only modified notes and falling back cleanly to CJK bi-gram TF-IDF when on-device
/// NLEmbedding assets are absent.
final class LexiSemanticIndex {
    static let shared = LexiSemanticIndex()

    private struct CachedVector: Codable {
        var hash: String
        var vector: [Double]
        var updatedAt: Double
    }

    private let lock = NSLock()
    private var cacheByVault: [String: [String: CachedVector]] = [:]
    private let maxIndexedNotes = 600

    private lazy var zhSentenceEmbedding: NLEmbedding? = NLEmbedding.sentenceEmbedding(for: .simplifiedChinese)
    private lazy var enSentenceEmbedding: NLEmbedding? = NLEmbedding.sentenceEmbedding(for: .english)

    private func cacheFileURL(storageRoot: URL?, vaultID: String) -> URL? {
        guard let root = storageRoot else { return nil }
        let safeVault = PluginStorage.safeKey(vaultID)
        return root.appendingPathComponent(".semantic-index-\(safeVault).json")
    }

    private func loadCache(vaultID: String, storageRoot: URL?) -> [String: CachedVector] {
        lock.withLock {
            if let existing = cacheByVault[vaultID] {
                return existing
            }
            if let url = cacheFileURL(storageRoot: storageRoot, vaultID: vaultID),
               let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode([String: CachedVector].self, from: data) {
                cacheByVault[vaultID] = decoded
                return decoded
            }
            return [:]
        }
    }

    private func saveCache(_ cache: [String: CachedVector], vaultID: String, storageRoot: URL?) {
        lock.withLock {
            cacheByVault[vaultID] = cache
        }
        guard let url = cacheFileURL(storageRoot: storageRoot, vaultID: vaultID) else { return }
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func contentHash(for note: Note) -> String {
        let prefix = String(note.content.prefix(12_000))
        return WebDavCrypto.sha256Hex("\(note.title)\n\(note.tags.joined(separator: ","))\n\(prefix)").prefix(24).description
    }

    private static func plainExcerpt(for note: Note) -> String {
        let clean = note.plainText
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String("\(note.displayTitle) \(clean)".prefix(512))
    }

    private func sentenceVector(for text: String) -> [Double]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let hasCjk = trimmed.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        let primary = hasCjk ? zhSentenceEmbedding : enSentenceEmbedding
        let fallback = hasCjk ? enSentenceEmbedding : zhSentenceEmbedding
        let raw = primary?.vector(for: trimmed) ?? fallback?.vector(for: trimmed)
        guard let raw, !raw.isEmpty else { return nil }
        var normSq = 0.0
        for v in raw {
            guard v.isFinite else { return nil }
            normSq += v * v
        }
        guard normSq > 0 else { return nil }
        let inv = 1.0 / sqrt(normSq)
        return raw.map { (($0 * inv) * 10_000.0).rounded() / 10_000.0 }
    }

    private static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 0 }
        var dot = 0.0
        for i in 0..<a.count { dot += a[i] * b[i] }
        return min(1.0, max(-1.0, dot))
    }

    func searchVault(
        notes: [Note],
        query: String,
        limit: Int = 8,
        excludeNoteID: String = "",
        storageRoot: URL? = nil,
        vaultID: String = "default"
    ) -> [SemanticSearchHit] {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        let active = notes
            .filter { !$0.isTrashed && $0.id != excludeNoteID }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(maxIndexedNotes)
        let activeNotes = Array(active)
        guard !activeNotes.isEmpty else { return [] }

        // Optional on-device NaturalLanguage sentence embeddings with content-hash caching.
        let queryVec = sentenceVector(for: String(cleaned.prefix(512)))
        var docVectors: [String: [Double]] = [:]
        if let qVec = queryVec {
            var cache = loadCache(vaultID: vaultID, storageRoot: storageRoot)
            var dirty = false
            let activeIDs = Set(activeNotes.map(\.id))
            for k in Array(cache.keys) where !activeIDs.contains(k) {
                cache.removeValue(forKey: k)
                dirty = true
            }
            var newlyComputed = 0
            for note in activeNotes {
                let h = Self.contentHash(for: note)
                if let cached = cache[note.id], cached.hash == h, cached.vector.count == qVec.count {
                    docVectors[note.id] = cached.vector
                } else if newlyComputed < 96, let vec = sentenceVector(for: Self.plainExcerpt(for: note)), vec.count == qVec.count {
                    cache[note.id] = CachedVector(hash: h, vector: vec, updatedAt: Date().timeIntervalSince1970)
                    docVectors[note.id] = vec
                    newlyComputed += 1
                    dirty = true
                }
            }
            if dirty {
                saveCache(cache, vaultID: vaultID, storageRoot: storageRoot)
            }
        }

        // CJK bi-gram + word TF-IDF across all active notes.
        let qSet = Set(VaultSearchIndex.tokenize(cleaned))
        var df: [String: Int] = [:]
        var docFreqs: [[String: Int]] = []
        docFreqs.reserveCapacity(activeNotes.count)
        for note in activeNotes {
            let text = "\(note.title) \(note.tags.joined(separator: " ")) \(String(note.content.prefix(8000)))"
            var tf: [String: Int] = [:]
            for tok in VaultSearchIndex.tokenize(text) {
                tf[tok, default: 0] += 1
            }
            docFreqs.append(tf)
            for term in tf.keys where qSet.contains(term) {
                df[term, default: 0] += 1
            }
        }

        let totalDocs = Double(activeNotes.count)
        let qLower = cleaned.lowercased()
        let engineName = (queryVec != nil && !docVectors.isEmpty) ? "nl-hybrid" : "tfidf-bigram"
        var hits: [SemanticSearchHit] = []

        for (idx, note) in activeNotes.enumerated() {
            let tf = docFreqs[idx]
            var lexRaw = 0.0
            for term in qSet {
                if let freq = tf[term], freq > 0 {
                    let idf = log((totalDocs + 1.0) / (Double(df[term] ?? 0) + 1.0)) + 1.0
                    lexRaw += (1.0 + log(Double(freq))) * idf
                }
            }
            if note.title.lowercased().contains(qLower) {
                lexRaw += 4.5
            } else if note.content.lowercased().contains(qLower) {
                lexRaw += 2.0
            }
            let lexScore = lexRaw > 0 ? lexRaw / (lexRaw + 4.5) : 0.0

            var vecScore = 0.0
            if let qVec = queryVec, let dVec = docVectors[note.id] {
                vecScore = max(0.0, Self.cosine(qVec, dVec))
            }

            let combined = (queryVec != nil && !docVectors.isEmpty)
                ? (vecScore * 0.62 + lexScore * 0.38)
                : lexScore
            let threshold = (queryVec != nil && !docVectors.isEmpty) ? 0.32 : 0.12
            guard combined >= threshold else { continue }

            let path = LexiPathValidator.fileRefDictionary(for: note)["path"] as? String ?? "\(note.displayTitle).md"
            let flat = note.content.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let snippet: String
            if let range = flat.lowercased().range(of: qLower) {
                let offset = flat.distance(from: flat.startIndex, to: range.lowerBound)
                let startOffset = max(0, offset - 36)
                let startIdx = flat.index(flat.startIndex, offsetBy: startOffset)
                snippet = String(flat[startIdx...].prefix(140))
            } else {
                snippet = String(flat.prefix(140))
            }

            hits.append(SemanticSearchHit(
                fileID: note.id,
                path: path,
                title: note.displayTitle,
                score: min(0.99, (combined * 1000.0).rounded() / 1000.0),
                snippet: snippet,
                tags: Array(note.tags.prefix(12)),
                engine: engineName
            ))
        }

        hits.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.fileID < b.fileID
        }
        return Array(hits.prefix(max(1, min(20, limit))))
    }
}
