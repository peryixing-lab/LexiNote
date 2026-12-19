import Foundation
import CoreGraphics

/// Dual-platform visual interoperability & vector export engine (M3).
///
/// Supports Obsidian JSON Canvas Spec 1.0 (`.canvas`) import/export plus standalone
/// vector SVG export for `CanvasBoard`, `MindMap`, and `GraphData`.
enum LexiVisualExportService {
    private static func colorHex(_ tag: NoteColorTag) -> String {
        switch tag {
        case .rose: return "#D95B82"
        case .amber: return "#E88B4D"
        case .teal: return "#2CA6A4"
        case .green: return "#38A169"
        case .indigo: return "#4A90E2"
        case .gray: return "#7A8294"
        case .purple: return "#7C65B8"
        }
    }

    private static func toJsonCanvasColor(_ tag: NoteColorTag) -> String {
        switch tag {
        case .rose: return "1"
        case .amber: return "2"
        case .teal, .green: return "4"
        case .indigo: return "5"
        case .gray, .purple: return "6"
        }
    }

    private static func fromJsonCanvasColor(_ raw: String) -> NoteColorTag {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "red", "rose": return .rose
        case "2", "3", "orange", "yellow", "amber": return .amber
        case "4", "green", "teal": return .teal
        case "5", "cyan", "blue", "indigo": return .indigo
        default: return .purple
        }
    }

    /// Exports a `CanvasBoard` to standard Obsidian JSON Canvas Spec 1.0 (`.canvas`).
    static func exportCanvasToJsonCanvas(_ board: CanvasBoard) throws -> String {
        let nodes: [[String: Any]] = board.cards.enumerated().map { idx, card in
            let titleLine = card.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "# \(card.title.trimmingCharacters(in: .whitespacesAndNewlines))"
            let body = card.content.trimmingCharacters(in: .whitespacesAndNewlines)
            let text: String
            if !titleLine.isEmpty && !body.isEmpty {
                text = "\(titleLine)\n\n\(body)"
            } else if !titleLine.isEmpty {
                text = titleLine
            } else {
                text = body
            }
            var obj: [String: Any] = [
                "id": card.id.isEmpty ? "card-\(idx + 1)" : card.id,
                "type": "text",
                "x": Int(card.x.rounded()),
                "y": Int(card.y.rounded()),
                "width": 240,
                "height": 132,
                "color": toJsonCanvasColor(card.colorTag),
                "text": text
            ]
            if let refTitle = card.noteRefTitle, !refTitle.isEmpty { obj["lexiNoteRefTitle"] = refTitle }
            if let refID = card.noteRefID, !refID.isEmpty { obj["lexiNoteRefId"] = refID }
            return obj
        }

        let edges: [[String: Any]] = board.edges.enumerated().map { idx, edge in
            var obj: [String: Any] = [
                "id": edge.id.isEmpty ? "edge-\(idx + 1)" : edge.id,
                "fromNode": edge.fromID,
                "toNode": edge.toID
            ]
            if !edge.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                obj["label"] = edge.label.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return obj
        }

        let root: [String: Any] = ["nodes": nodes, "edges": edges]
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// Imports an Obsidian `.canvas` (JSON Canvas 1.0) document into a LexiNote `CanvasBoard`.
    static func importCanvasFromJsonCanvas(_ rawJson: String, vaultID: String, title: String = "导入白板") throws -> CanvasBoard {
        guard let data = rawJson.data(using: .utf8),
              let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "LexiNote.Canvas", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON Canvas 文件格式无效"])
        }
        let rawNodes = (parsed["nodes"] as? [[String: Any]]) ?? []
        var cards: [CanvasCard] = []
        var seenIDs: Set<String> = []

        for (i, item) in rawNodes.enumerated() {
            let id = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cardID = (id?.isEmpty == false) ? id! : "card-\(i + 1)"
            seenIDs.insert(cardID)
            let x = (item["x"] as? Double) ?? Double((item["x"] as? Int) ?? (80 + (i % 4) * 260))
            let y = (item["y"] as? Double) ?? Double((item["y"] as? Int) ?? (80 + (i / 4) * 160))
            let color = (item["color"] as? String).map(fromJsonCanvasColor) ?? .purple
            let nodeType = (item["type"] as? String ?? "text").lowercased()

            var cardTitle = ""
            var cardContent = ""
            var noteRefTitle: String? = item["lexiNoteRefTitle"] as? String
            let noteRefID: String? = item["lexiNoteRefId"] as? String

            if nodeType == "file" {
                let filePath = (item["file"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let base = URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent
                cardTitle = base.isEmpty ? "引用笔记" : base
                cardContent = filePath.isEmpty ? "" : "[[\(cardTitle)]]"
                if noteRefTitle == nil { noteRefTitle = cardTitle }
            } else if nodeType == "link" {
                cardTitle = "外部链接"
                cardContent = (item["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            } else if nodeType == "group" {
                cardTitle = (item["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "分组"
            } else {
                let rawText = (item["text"] as? String ?? "").replacingOccurrences(of: "\r\n", with: "\n")
                let lines = rawText.components(separatedBy: "\n")
                let first = lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
                if first.hasPrefix("#") {
                    let stripped = first.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                    cardTitle = stripped.isEmpty ? "卡片 \(i + 1)" : stripped
                    cardContent = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    cardTitle = first.isEmpty ? "卡片 \(i + 1)" : String(first.prefix(32))
                    cardContent = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            cards.append(CanvasCard(
                id: cardID,
                title: cardTitle,
                content: cardContent,
                noteRefID: noteRefID,
                noteRefTitle: noteRefTitle,
                x: x,
                y: y,
                colorTag: color
            ))
        }

        let rawEdges = (parsed["edges"] as? [[String: Any]]) ?? []
        var edges: [CanvasEdge] = []
        for (i, item) in rawEdges.enumerated() {
            let fromID = (item["fromNode"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let toID = (item["toNode"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fromID.isEmpty, !toID.isEmpty, seenIDs.contains(fromID), seenIDs.contains(toID) else { continue }
            let rawID = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let edgeID = (rawID?.isEmpty == false) ? rawID! : "edge-\(i + 1)"
            let label = (item["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            edges.append(CanvasEdge(id: edgeID, fromID: fromID, toID: toID, label: label))
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return CanvasBoard(
            id: "canvas-\(UUID().uuidString.lowercased())",
            vaultID: vaultID,
            title: cleanTitle.isEmpty ? "导入白板" : cleanTitle,
            cards: cards,
            edges: edges,
            createdAt: Date(),
            updatedAt: Date()
        )
    }

    /// Exports a `CanvasBoard` to standalone offline vector SVG.
    static func exportCanvasToSvg(_ board: CanvasBoard, dark: Bool = false) -> String {
        let bg = dark ? "#1C1A24" : "#FAF9FC"
        let cardBg = dark ? "#272433" : "#FFFFFF"
        let textCol = dark ? "#F2EFF8" : "#26222E"
        let muted = dark ? "#ACA5BA" : "#6E667A"
        let cardW: Double = 224
        let cardH: Double = 114

        guard !board.cards.isEmpty else {
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 400 120\" width=\"400\" height=\"120\"><rect width=\"400\" height=\"120\" rx=\"12\" fill=\"\(bg)\"/><text x=\"200\" y=\"64\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"14\" fill=\"\(muted)\">\(MermaidRenderer.escapeXml(board.title))</text></svg>"
        }

        let minX = board.cards.map(\.x).min() ?? 0
        let minY = board.cards.map(\.y).min() ?? 0
        let maxX = (board.cards.map { $0.x + cardW }.max() ?? cardW)
        let maxY = (board.cards.map { $0.y + cardH }.max() ?? cardH)
        let pad: Double = 44
        let ox = pad - minX
        let oy = pad - minY
        let width = max(420, Int((maxX - minX + pad * 2).rounded()))
        let height = max(240, Int((maxY - minY + pad * 2).rounded()))
        let byID = Dictionary(uniqueKeysWithValues: board.cards.map { ($0.id, $0) })

        var out: [String] = []
        out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(width) \(height)\" width=\"\(width)\" height=\"\(height)\">")
        out.append("<rect width=\"\(width)\" height=\"\(height)\" rx=\"14\" fill=\"\(bg)\"/>")

        for edge in board.edges {
            guard let a = byID[edge.fromID], let b = byID[edge.toID] else { continue }
            let x1 = a.x + ox + cardW / 2
            let y1 = a.y + oy + cardH / 2
            let x2 = b.x + ox + cardW / 2
            let y2 = b.y + oy + cardH / 2
            let my = (y1 + y2) / 2
            out.append("<path d=\"M \(x1) \(y1) C \(x1) \(my), \(x2) \(my), \(x2) \(y2)\" fill=\"none\" stroke=\"#8C7EAB\" stroke-width=\"1.8\" stroke-dasharray=\"5,4\"/>")
            if !edge.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append("<text x=\"\((x1 + x2) / 2)\" y=\"\(my - 4)\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"11\" fill=\"\(muted)\">\(MermaidRenderer.escapeXml(edge.label))</text>")
            }
        }

        for card in board.cards {
            let x = card.x + ox
            let y = card.y + oy
            let accent = colorHex(card.colorTag)
            let title = card.title.count > 22 ? "\(card.title.prefix(21))…" : (card.title.isEmpty ? "无标题卡片" : card.title)
            let flat = card.content.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            let body = flat.count > 36 ? "\(flat.prefix(35))…" : flat
            out.append("<rect x=\"\(x)\" y=\"\(y)\" width=\"\(cardW)\" height=\"\(cardH)\" rx=\"12\" fill=\"\(cardBg)\" stroke=\"\(accent)\" stroke-width=\"1.6\"/>")
            out.append("<rect x=\"\(x)\" y=\"\(y)\" width=\"\(cardW)\" height=\"6\" rx=\"3\" fill=\"\(accent)\"/>")
            out.append("<text x=\"\(x + 14)\" y=\"\(y + 34)\" font-family=\"sans-serif\" font-size=\"13.5\" font-weight=\"600\" fill=\"\(textCol)\">\(MermaidRenderer.escapeXml(title))</text>")
            if !body.isEmpty {
                out.append("<text x=\"\(x + 14)\" y=\"\(y + 58)\" font-family=\"sans-serif\" font-size=\"11.5\" fill=\"\(muted)\">\(MermaidRenderer.escapeXml(body))</text>")
            }
        }

        out.append("</svg>")
        return out.joined()
    }

    /// Exports a `MindMap` to standalone offline vector SVG.
    static func exportMindMapToSvg(_ map: MindMap, dark: Bool = false) -> String {
        let bg = dark ? "#1C1A24" : "#FAF9FC"
        let fill = dark ? "#2D2840" : "#F2EEFB"
        let textCol = dark ? "#F2EFF8" : "#26222E"
        let edgeCol = dark ? "#A499BE" : "#8C7EAB"

        guard let root = map.nodes.first(where: { $0.id == map.rootNodeID }) ?? map.nodes.first else {
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 360 100\" width=\"360\" height=\"100\"><rect width=\"360\" height=\"100\" rx=\"12\" fill=\"\(bg)\"/><text x=\"180\" y=\"54\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"14\" fill=\"\(textCol)\">\(MermaidRenderer.escapeXml(map.title))</text></svg>"
        }

        struct Pos {
            let node: MindNode
            let depth: Int
            let x: Double
            let y: Double
            let w: Double
            let h: Double
        }

        var placed: [Pos] = []
        var byID: [String: Pos] = [:]
        var visited: Set<String> = []
        var rowCursor = 0

        func layout(_ node: MindNode, depth: Int) -> Double {
            guard !visited.contains(node.id) else { return Double(48 + rowCursor * 56) }
            visited.insert(node.id)
            let kids = map.children(of: node.id)
            let yCenter: Double
            if kids.isEmpty {
                yCenter = Double(48 + rowCursor * 56)
                rowCursor += 1
            } else {
                let ys = kids.map { layout($0, depth: depth + 1) }
                yCenter = ((ys.first ?? 48) + (ys.last ?? 48)) / 2.0
            }
            let w = max(112.0, min(184.0, Double(node.text.count) * 10.0 + 34.0))
            let h = depth == 0 ? 44.0 : 36.0
            let pos = Pos(node: node, depth: depth, x: Double(40 + depth * 210), y: yCenter, w: w, h: h)
            placed.append(pos)
            byID[node.id] = pos
            return yCenter
        }

        _ = layout(root, depth: 0)
        let maxX = max(400, Int((placed.map { $0.x + $0.w + 40 }.max() ?? 400).rounded()))
        let maxY = max(180, Int((placed.map { $0.y + $0.h + 40 }.max() ?? 180).rounded()))

        var out: [String] = []
        out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(maxX) \(maxY)\" width=\"\(maxX)\" height=\"\(maxY)\">")
        out.append("<rect width=\"\(maxX)\" height=\"\(maxY)\" rx=\"14\" fill=\"\(bg)\"/>")

        for p in placed where !p.node.parentID.isEmpty {
            if let parent = byID[p.node.parentID] {
                let x1 = parent.x + parent.w
                let y1 = parent.y
                let x2 = p.x
                let y2 = p.y
                let mx = (x1 + x2) / 2.0
                out.append("<path d=\"M \(x1) \(y1) C \(mx) \(y1), \(mx) \(y2), \(x2) \(y2)\" fill=\"none\" stroke=\"\(edgeCol)\" stroke-width=\"1.6\"/>")
            }
        }
        for p in placed {
            let accent = colorHex(p.node.colorTag)
            let label = p.node.text.count > 20 ? "\(p.node.text.prefix(19))…" : p.node.text
            let rx = p.depth == 0 ? 12 : 16
            let boxFill = p.depth == 0 ? accent : fill
            let boxText = p.depth == 0 ? "#FFFFFF" : textCol
            out.append("<rect x=\"\(p.x)\" y=\"\(p.y - p.h / 2)\" width=\"\(p.w)\" height=\"\(p.h)\" rx=\"\(rx)\" fill=\"\(boxFill)\" stroke=\"\(accent)\" stroke-width=\"1.6\"/>")
            out.append("<text x=\"\(p.x + p.w / 2)\" y=\"\(p.y + 4.5)\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"\(p.depth == 0 ? 13.5 : 12)\" font-weight=\"\(p.depth == 0 ? 600 : 500)\" fill=\"\(boxText)\">\(MermaidRenderer.escapeXml(label))</text>")
        }
        out.append("</svg>")
        return out.joined()
    }

    /// Exports a Knowledge Graph snapshot to standalone offline vector SVG.
    static func exportGraphToSvg(nodes: [GraphNode], edges: [GraphEdge], positions: [String: CGPoint], size: CGSize, dark: Bool = false) -> String {
        let bg = dark ? "#1C1A24" : "#FAF9FC"
        let textCol = dark ? "#F2EFF8" : "#26222E"
        let edgeCol = dark ? "#807696" : "#B4ABC6"
        let width = max(560, Int(size.width.rounded()))
        let height = max(360, Int(size.height.rounded()))

        var out: [String] = []
        out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(width) \(height)\" width=\"\(width)\" height=\"\(height)\">")
        out.append("<rect width=\"\(width)\" height=\"\(height)\" rx=\"14\" fill=\"\(bg)\"/>")
        for edge in edges {
            guard let a = positions[edge.source], let b = positions[edge.target] else { continue }
            out.append("<line x1=\"\(String(format: "%.1f", a.x))\" y1=\"\(String(format: "%.1f", a.y))\" x2=\"\(String(format: "%.1f", b.x))\" y2=\"\(String(format: "%.1f", b.y))\" stroke=\"\(edgeCol)\" stroke-width=\"1.3\"/>")
        }
        for node in nodes {
            guard let pt = positions[node.id] else { continue }
            let r = 7.0 + Double(min(node.degree, 8)) * 1.4
            let accent = colorHex(node.colorTag)
            let label = node.title.count > 14 ? "\(node.title.prefix(13))…" : node.title
            out.append("<circle cx=\"\(String(format: "%.1f", pt.x))\" cy=\"\(String(format: "%.1f", pt.y))\" r=\"\(String(format: "%.1f", r))\" fill=\"\(accent)\"/>")
            out.append("<text x=\"\(String(format: "%.1f", pt.x))\" y=\"\(String(format: "%.1f", pt.y + r + 14))\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"11\" fill=\"\(textCol)\">\(MermaidRenderer.escapeXml(label))</text>")
        }
        out.append("</svg>")
        return out.joined()
    }
}
