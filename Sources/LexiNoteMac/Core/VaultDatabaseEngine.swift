import Foundation

struct VaultDatabaseRow: Identifiable, Hashable {
    let id: String
    let title: String
    let notebook: String
    let typeLabel: String
    let tags: [String]
    let properties: [String: String]
    let wordCount: Int
    let updatedAt: Date
    let pinned: Bool
    let favorite: Bool
}

enum VaultDatabaseSortKey: String, CaseIterable, Identifiable {
    case updatedAt
    case title
    case notebook
    case wordCount

    var id: String { rawValue }
    var label: String {
        switch self {
        case .updatedAt: return "更新时间"
        case .title: return "标题"
        case .notebook: return "笔记本"
        case .wordCount: return "字数"
        }
    }
}

struct VaultDatabaseQuery {
    var search: String = ""
    var notebook: String = ""
    var tag: String = ""
    var propertyKey: String = ""
    var propertyValue: String = ""
    var sortBy: VaultDatabaseSortKey = .updatedAt
    var sortPropertyKey: String = ""
    var ascending: Bool = false
}

/// Structured Frontmatter/Properties & Tags database table engine for macOS vaults.
/// Mirrors HarmonyOS `LexiDatabaseTable.ets` with dynamic column discovery and RFC-4180 CSV export.
enum VaultDatabaseEngine {
    static func extractProperties(for note: Note) -> [String: String] {
        var result: [String: String] = [:]
        // Fallback inline YAML frontmatter parsing
        let normalized = note.content.replacingOccurrences(of: "\r\n", with: "\n")
        if normalized.hasPrefix("---\n") {
            let lines = normalized.components(separatedBy: "\n")
            if let endIdx = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }),
               endIdx > 1 {
                for line in lines[1..<endIdx] {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                    var val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    if val.count >= 2,
                       ((val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'"))) {
                        val = String(val.dropFirst().dropLast())
                    }
                    if !key.isEmpty && key != "id" && key != "title" && key != "tags" && !val.isEmpty {
                        result[key] = val
                    }
                }
            }
        }
        // Structured properties override fallback frontmatter
        for prop in note.properties {
            let key = prop.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            result[key] = prop.value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    static func discoverPropertyColumns(notes: [Note], maxColumns: Int = 12) -> [String] {
        var counts: [String: Int] = [:]
        for note in notes where note.trashedAt == nil {
            for key in extractProperties(for: note).keys {
                counts[key, default: 0] += 1
            }
        }
        let sorted = counts.keys.sorted { a, b in
            let ca = counts[a] ?? 0
            let cb = counts[b] ?? 0
            if ca != cb { return ca > cb }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        return Array(sorted.prefix(max(1, maxColumns)))
    }

    static func queryRows(notes: [Note], query: VaultDatabaseQuery) -> [VaultDatabaseRow] {
        let search = query.search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let notebook = query.notebook.trimmingCharacters(in: .whitespacesAndNewlines)
        let tag = query.tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let propKey = query.propertyKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let propVal = query.propertyValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var rows: [VaultDatabaseRow] = []
        for note in notes where note.trashedAt == nil {
            if !notebook.isEmpty && note.notebook != notebook { continue }
            let props = extractProperties(for: note)
            if !tag.isEmpty && !note.tags.contains(where: { $0.lowercased() == tag }) { continue }
            if !propKey.isEmpty {
                guard let actual = props[propKey], !actual.isEmpty else { continue }
                if !propVal.isEmpty && !actual.lowercased().contains(propVal) { continue }
            }

            let title = note.displayTitle
            if !search.isEmpty {
                let titleHit = title.lowercased().contains(search)
                let nbHit = note.notebook.lowercased().contains(search)
                let tagHit = note.tags.contains(where: { $0.lowercased().contains(search) })
                let propHit = props.contains(where: { $0.key.lowercased().contains(search) || $0.value.lowercased().contains(search) })
                if !(titleHit || nbHit || tagHit || propHit) { continue }
            }

            let compactCount = note.content.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
            rows.append(VaultDatabaseRow(
                id: note.id,
                title: title,
                notebook: note.notebook,
                typeLabel: note.type.label,
                tags: note.tags,
                properties: props,
                wordCount: compactCount,
                updatedAt: note.updatedAt,
                pinned: note.pinned,
                favorite: note.favorite
            ))
        }

        let ascending = query.ascending
        let sortProp = query.sortPropertyKey.trimmingCharacters(in: .whitespacesAndNewlines)
        rows.sort { a, b in
            let ordered: Bool
            if !sortProp.isEmpty {
                let va = a.properties[sortProp] ?? ""
                let vb = b.properties[sortProp] ?? ""
                ordered = va.localizedStandardCompare(vb) == .orderedAscending
            } else {
                switch query.sortBy {
                case .title:
                    ordered = a.title.localizedStandardCompare(b.title) == .orderedAscending
                case .notebook:
                    if a.notebook != b.notebook {
                        ordered = a.notebook.localizedStandardCompare(b.notebook) == .orderedAscending
                    } else {
                        ordered = a.title.localizedStandardCompare(b.title) == .orderedAscending
                    }
                case .wordCount:
                    ordered = a.wordCount < b.wordCount
                case .updatedAt:
                    ordered = a.updatedAt < b.updatedAt
                }
            }
            return ascending ? ordered : !ordered
        }
        return rows
    }

    static func escapeCsvCell(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
    }

    static func exportCsv(rows: [VaultDatabaseRow], propertyColumns: [String]) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withSpaceBetweenDateAndTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)

        var header = ["标题", "笔记本", "类型", "标签", "字数", "置顶", "收藏", "更新时间"]
        header.append(contentsOf: propertyColumns)
        var lines: [String] = [header.map(escapeCsvCell).joined(separator: ",")]

        for row in rows {
            var cells: [String] = [
                row.title,
                row.notebook,
                row.typeLabel,
                row.tags.joined(separator: "; "),
                String(row.wordCount),
                row.pinned ? "是" : "否",
                row.favorite ? "是" : "否",
                formatter.string(from: row.updatedAt) + "Z"
            ]
            for col in propertyColumns {
                cells.append(row.properties[col] ?? "")
            }
            lines.append(cells.map(escapeCsvCell).joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}
