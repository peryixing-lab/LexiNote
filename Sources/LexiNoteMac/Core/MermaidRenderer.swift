import Foundation
import SwiftUI
import AppKit

// MARK: - Offline Mermaid Diagram Parser & Renderer (macOS M2)

enum MermaidDiagramModel {
    struct FlowNode: Identifiable {
        let id: String
        var label: String
        var shape: String // rect | rounded | diamond | circle
        var layer: Int = 0
        var x: CGFloat = 0
        var y: CGFloat = 0
        var w: CGFloat = 124
        var h: CGFloat = 42
    }

    struct FlowEdge {
        let from: String
        let to: String
        let label: String
        let dashed: Bool
        let directed: Bool
    }

    struct SeqMessage {
        let from: String
        let to: String
        let label: String
        let dashed: Bool
    }

    struct PieSlice {
        let label: String
        let value: Double
    }

    struct MindItem {
        let depth: Int
        let label: String
        let parentIdx: Int
        var x: CGFloat = 0
        var y: CGFloat = 0
    }

    case flowchart(horizontal: Bool, nodes: [FlowNode], edges: [FlowEdge], width: CGFloat, height: CGFloat)
    case sequence(actors: [String], messages: [SeqMessage], width: CGFloat, height: CGFloat)
    case pie(title: String, slices: [PieSlice], width: CGFloat, height: CGFloat)
    case mindmap(items: [MindItem], width: CGFloat, height: CGFloat)
    case empty(String)
}

enum MermaidRenderer {
    static let paletteHex = ["#7C65B8", "#3FA675", "#E88B4D", "#4A90E2", "#D95B82", "#9B7EDE", "#2CA6A4"]

    static func isMermaidLanguage(_ lang: String) -> Bool {
        lang.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "mermaid"
    }

    static func escapeXml(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func clipLabel(_ raw: String, maxLen: Int = 22) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if trimmed.count <= maxLen { return trimmed }
        return String(trimmed.prefix(maxLen - 1)) + "…"
    }

    static func parse(_ code: String) -> MermaidDiagramModel {
        let lines = code.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("%%") }
        guard let first = lines.first else {
            return .empty("空 Mermaid 图表")
        }
        let lower = first.lowercased()
        if lower.hasPrefix("flowchart") || lower.hasPrefix("graph") {
            return parseFlowchart(lines)
        }
        if lower.hasPrefix("sequencediagram") {
            return parseSequence(Array(lines.dropFirst()))
        }
        if lower.hasPrefix("pie") {
            return parsePie(lines)
        }
        if lower.hasPrefix("mindmap") {
            return parseMindmap(code)
        }
        if lower.hasPrefix("statediagram") {
            return parseStateDiagram(Array(lines.dropFirst()))
        }
        return parseFlowchart(["flowchart TD"] + lines)
    }

    private static func parseFlowNode(_ raw: String, map: inout [String: MermaidDiagramModel.FlowNode], order: inout [String]) -> String {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var id = token
        var label = token
        var shape = "rect"

        let patterns: [(String, String)] = [
            (#"^([A-Za-z0-9_.-]+)\(\((.+)\)\)$"#, "circle"),
            (#"^([A-Za-z0-9_.-]+)\{(.+)\}$"#, "diamond"),
            (#"^([A-Za-z0-9_.-]+)\((.+)\)$"#, "rounded"),
            (#"^([A-Za-z0-9_.-]+)\[(.+)\]$"#, "rect")
        ]
        var matched = false
        for (pat, kind) in patterns {
            if let regex = try? NSRegularExpression(pattern: pat),
               let m = regex.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)),
               let r1 = Range(m.range(at: 1), in: token),
               let r2 = Range(m.range(at: 2), in: token) {
                id = String(token[r1])
                label = String(token[r2])
                shape = kind
                matched = true
                break
            }
        }
        if !matched {
            let clean = token.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." }
            id = clean.isEmpty ? "node_\(order.count)" : clean
            label = id
        }
        if var existing = map[id] {
            if label != id && existing.label == existing.id {
                existing.label = clipLabel(label)
                existing.shape = shape
                map[id] = existing
            }
        } else {
            map[id] = MermaidDiagramModel.FlowNode(id: id, label: clipLabel(label), shape: shape)
            order.append(id)
        }
        return id
    }

    private static func parseFlowchart(_ lines: [String]) -> MermaidDiagramModel {
        let parts = lines[0].split(separator: " ")
        let dir = parts.count > 1 ? String(parts[1]).uppercased() : "TD"
        let horizontal = (dir == "LR" || dir == "RL")
        let reversed = (dir == "RL" || dir == "BT")

        var nodeMap: [String: MermaidDiagramModel.FlowNode] = [:]
        var order: [String] = []
        var edges: [MermaidDiagramModel.FlowEdge] = []
        let opRegex = try? NSRegularExpression(pattern: #"\s*(-->|-\.->|==>|---|--)\s*(?:\|([^|]+)\|\s*)?"#)

        for raw in lines.dropFirst() {
            let line = raw.hasSuffix(";") ? String(raw.dropLast()).trimmingCharacters(in: .whitespaces) : raw
            let lower = line.lowercased()
            if line.isEmpty || lower.hasPrefix("subgraph") || lower == "end" || lower.hasPrefix("style ") || lower.hasPrefix("classdef ") || lower.hasPrefix("class ") {
                continue
            }
            if let regex = opRegex {
                let ns = line as NSString
                let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
                if !matches.isEmpty {
                    var segs: [String] = []
                    var ops: [String] = []
                    var labels: [String] = []
                    var cursor = 0
                    for m in matches {
                        let segRange = NSRange(location: cursor, length: m.range.location - cursor)
                        segs.append(ns.substring(with: segRange).trimmingCharacters(in: .whitespaces))
                        ops.append(ns.substring(with: m.range(at: 1)))
                        if m.range(at: 2).location != NSNotFound {
                            labels.append(clipLabel(ns.substring(with: m.range(at: 2)), maxLen: 18))
                        } else {
                            labels.append("")
                        }
                        cursor = m.range.location + m.range.length
                    }
                    segs.append(ns.substring(from: cursor).trimmingCharacters(in: .whitespaces))
                    for k in 0..<ops.count {
                        guard !segs[k].isEmpty, !segs[k + 1].isEmpty else { continue }
                        let fromID = parseFlowNode(segs[k], map: &nodeMap, order: &order)
                        let toID = parseFlowNode(segs[k + 1], map: &nodeMap, order: &order)
                        edges.append(MermaidDiagramModel.FlowEdge(from: fromID, to: toID, label: labels[k], dashed: ops[k].contains("."), directed: ops[k].contains(">")))
                    }
                    continue
                }
            }
            if line.contains("[") || line.contains("(") || line.contains("{") {
                _ = parseFlowNode(line, map: &nodeMap, order: &order)
            }
        }

        guard !order.isEmpty else { return .empty("未能解析流程图节点") }

        var layerByID: [String: Int] = [:]
        for id in order { layerByID[id] = 0 }
        for _ in 0..<min(order.count, 16) {
            var changed = false
            for edge in edges where edge.from != edge.to {
                let fl = layerByID[edge.from] ?? 0
                let tl = layerByID[edge.to] ?? 0
                if tl <= fl {
                    layerByID[edge.to] = fl + 1
                    changed = true
                }
            }
            if !changed { break }
        }

        var buckets: [Int: [String]] = [:]
        var maxLayer = 0
        for id in order {
            let l = layerByID[id] ?? 0
            maxLayer = max(maxLayer, l)
            buckets[l, default: []].append(id)
        }

        let padX: CGFloat = 34
        let padY: CGFloat = 30
        let gapPrimary: CGFloat = horizontal ? 182 : 90
        let gapCross: CGFloat = horizontal ? 80 : 160
        let maxCross = max(1, buckets.values.map(\.count).max() ?? 1)
        let width: CGFloat = horizontal
            ? max(360, padX * 2 + CGFloat(maxLayer + 1) * gapPrimary)
            : max(360, padX * 2 + CGFloat(maxCross) * gapCross)
        let height: CGFloat = horizontal
            ? max(180, padY * 2 + CGFloat(maxCross) * gapCross)
            : max(180, padY * 2 + CGFloat(maxLayer + 1) * gapPrimary)

        for (layer, ids) in buckets {
            let effLayer = reversed ? (maxLayer - layer) : layer
            for (idx, id) in ids.enumerated() {
                guard var node = nodeMap[id] else { continue }
                node.layer = layer
                node.w = max(106, min(168, CGFloat(node.label.count) * 10 + 34))
                node.h = node.shape == "diamond" ? 52 : 40
                if horizontal {
                    node.x = padX + CGFloat(effLayer) * gapPrimary + 76
                    let span = CGFloat(ids.count) * gapCross
                    node.y = (height - span) / 2 + gapCross / 2 + CGFloat(idx) * gapCross
                } else {
                    let span = CGFloat(ids.count) * gapCross
                    node.x = (width - span) / 2 + gapCross / 2 + CGFloat(idx) * gapCross
                    node.y = padY + CGFloat(effLayer) * gapPrimary + 24
                }
                nodeMap[id] = node
            }
        }
        let nodes = order.compactMap { nodeMap[$0] }
        return .flowchart(horizontal: horizontal, nodes: nodes, edges: edges, width: width, height: height)
    }

    private static func parseSequence(_ lines: [String]) -> MermaidDiagramModel {
        var actors: [String] = []
        var actorSet: Set<String> = []
        var messages: [MermaidDiagramModel.SeqMessage] = []
        func addActor(_ name: String) {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && !actorSet.contains(clean) {
                actorSet.insert(clean)
                actors.append(clean)
            }
        }
        let pRegex = try? NSRegularExpression(pattern: #"^(?:participant|actor)\s+([^\s]+)"#, options: [.caseInsensitive])
        let mRegex = try? NSRegularExpression(pattern: #"^([^->:]+?)\s*(-->>|->>|-->|->)\s*([^:]+?)\s*:\s*(.*)$"#)
        for line in lines {
            if let pRegex,
               let pm = pRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r1 = Range(pm.range(at: 1), in: line) {
                addActor(String(line[r1]))
                continue
            }
            if let mRegex,
               let mm = mRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r1 = Range(mm.range(at: 1), in: line),
               let r2 = Range(mm.range(at: 2), in: line),
               let r3 = Range(mm.range(at: 3), in: line),
               let r4 = Range(mm.range(at: 4), in: line) {
                let from = String(line[r1]).trimmingCharacters(in: .whitespaces)
                let op = String(line[r2])
                let to = String(line[r3]).trimmingCharacters(in: .whitespaces)
                let label = clipLabel(String(line[r4]), maxLen: 30)
                addActor(from)
                addActor(to)
                messages.append(MermaidDiagramModel.SeqMessage(from: from, to: to, label: label, dashed: op.hasPrefix("--")))
            }
        }
        guard !actors.isEmpty else { return .empty("未能解析时序图参与者") }
        let width = max(360, CGFloat(actors.count) * 156 + 40)
        let height = max(160, 96 + CGFloat(messages.count) * 46)
        return .sequence(actors: actors, messages: messages, width: width, height: height)
    }

    private static func parsePie(_ lines: [String]) -> MermaidDiagramModel {
        var title = ""
        var slices: [MermaidDiagramModel.PieSlice] = []
        if let range = lines[0].range(of: "title ", options: [.caseInsensitive]) {
            title = String(lines[0][range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        let sRegex = try? NSRegularExpression(pattern: #"^"([^"]+)"\s*:\s*([0-9]+(?:\.[0-9]+)?)$"#)
        for line in lines.dropFirst() {
            if line.lowercased().hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if let sRegex,
               let m = sRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r1 = Range(m.range(at: 1), in: line),
               let r2 = Range(m.range(at: 2), in: line),
               let val = Double(line[r2]), val > 0 {
                slices.append(MermaidDiagramModel.PieSlice(label: clipLabel(String(line[r1]), maxLen: 18), value: val))
            }
        }
        guard !slices.isEmpty else { return .empty("未能解析饼图数据") }
        return .pie(title: title, slices: slices, width: 440, height: max(210, 60 + CGFloat(slices.count) * 26))
    }

    private static func parseMindmap(_ code: String) -> MermaidDiagramModel {
        let rawLines = code.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var items: [MermaidDiagramModel.MindItem] = []
        var stack: [Int] = []
        for raw in rawLines.dropFirst() {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("%%") { continue }
            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count
            let depth = indent / 2
            let cleaned = trimmed
                .replacingOccurrences(of: #"^(?:root)?\(\(|\)\)$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "[]()"))
            while let last = stack.last, items[last].depth >= depth {
                stack.removeLast()
            }
            let parent = stack.last ?? -1
            let idx = items.count
            items.append(MermaidDiagramModel.MindItem(depth: depth, label: clipLabel(cleaned, maxLen: 20), parentIdx: parent))
            stack.append(idx)
        }
        guard !items.isEmpty else { return .empty("未能解析思维导图节点") }
        var maxDepth = 0
        for i in items.indices {
            maxDepth = max(maxDepth, items[i].depth)
            items[i].x = 40 + CGFloat(items[i].depth) * 145
            items[i].y = 38 + CGFloat(i) * 44
        }
        return .mindmap(items: items, width: max(380, 180 + CGFloat(maxDepth) * 145), height: max(140, 48 + CGFloat(items.count) * 44))
    }

    private static func parseStateDiagram(_ lines: [String]) -> MermaidDiagramModel {
        var converted = ["flowchart LR"]
        let regex = try? NSRegularExpression(pattern: #"^(\[\*\]|[A-Za-z0-9_.-]+)\s*-->\s*(\[\*\]|[A-Za-z0-9_.-]+)(?:\s*:\s*(.+))?$"#)
        for line in lines {
            if let regex,
               let m = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r1 = Range(m.range(at: 1), in: line),
               let r2 = Range(m.range(at: 2), in: line) {
                let rawFrom = String(line[r1])
                let rawTo = String(line[r2])
                let from = rawFrom == "[*]" ? "Start((开始))" : "\(rawFrom)(\(rawFrom))"
                let to = rawTo == "[*]" ? "End((结束))" : "\(rawTo)(\(rawTo))"
                let lbl: String
                if m.range(at: 3).location != NSNotFound, let r3 = Range(m.range(at: 3), in: line) {
                    lbl = "|\(String(line[r3]).trimmingCharacters(in: .whitespaces))|"
                } else {
                    lbl = ""
                }
                converted.append("\(from) --> \(lbl) \(to)")
            }
        }
        return parseFlowchart(converted)
    }

    /// Generates standalone inline SVG for offline vector PDF / HTML export.
    static func renderSvg(_ code: String, dark: Bool = false) -> String {
        let bg = dark ? "#1E1C26" : "#FAF9FC"
        let surface = dark ? "#272432" : "#FFFFFF"
        let border = dark ? "#A78BFA" : "#7C65B8"
        let fill = dark ? "#302B42" : "#F2EEFB"
        let textCol = dark ? "#F1EEF7" : "#26222E"
        let muted = dark ? "#ADA5BC" : "#6E667A"
        let edgeCol = dark ? "#A89EC0" : "#7A6F8C"

        switch parse(code) {
        case .empty(let msg):
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 360 80\" width=\"360\" height=\"80\"><rect width=\"360\" height=\"80\" rx=\"10\" fill=\"\(bg)\" stroke=\"\(border)\" stroke-opacity=\"0.35\"/><text x=\"180\" y=\"45\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"13\" fill=\"\(muted)\">\(escapeXml(msg))</text></svg>"

        case .flowchart(let horizontal, let nodes, let edges, let width, let height):
            let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
            var out: [String] = []
            out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(Int(width)) \(Int(height))\" width=\"\(Int(width))\" height=\"\(Int(height))\">")
            out.append("<defs><marker id=\"lx-arr\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"6\" markerHeight=\"6\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"\(edgeCol)\"/></marker></defs>")
            out.append("<rect width=\"\(Int(width))\" height=\"\(Int(height))\" rx=\"12\" fill=\"\(bg)\"/>")
            for edge in edges {
                guard let a = byID[edge.from], let b = byID[edge.to] else { continue }
                let x1 = horizontal ? (a.x < b.x ? a.x + a.w / 2 : a.x - a.w / 2) : a.x
                let y1 = horizontal ? a.y : (a.y < b.y ? a.y + a.h / 2 : a.y - a.h / 2)
                let x2 = horizontal ? (a.x < b.x ? b.x - b.w / 2 - 4 : b.x + b.w / 2 + 4) : b.x
                let y2 = horizontal ? b.y : (a.y < b.y ? b.y - b.h / 2 - 4 : b.y + b.h / 2 + 4)
                let mx = (x1 + x2) / 2
                let my = (y1 + y2) / 2
                let dash = edge.dashed ? " stroke-dasharray=\"5,4\"" : ""
                let marker = edge.directed ? " marker-end=\"url(#lx-arr)\"" : ""
                let d = horizontal
                    ? "M \(x1) \(y1) C \(mx) \(y1), \(mx) \(y2), \(x2) \(y2)"
                    : "M \(x1) \(y1) C \(x1) \(my), \(x2) \(my), \(x2) \(y2)"
                out.append("<path d=\"\(d)\" fill=\"none\" stroke=\"\(edgeCol)\" stroke-width=\"1.6\"\(dash)\(marker)/>")
                if !edge.label.isEmpty {
                    let lw = CGFloat(edge.label.count) * 9 + 12
                    out.append("<rect x=\"\(mx - lw / 2)\" y=\"\(my - 10)\" width=\"\(lw)\" height=\"18\" rx=\"4\" fill=\"\(surface)\"/>")
                    out.append("<text x=\"\(mx)\" y=\"\(my + 3)\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"11\" fill=\"\(muted)\">\(escapeXml(edge.label))</text>")
                }
            }
            for n in nodes {
                if n.shape == "diamond" {
                    let hw = n.w / 2 + 6
                    let hh = n.h / 2
                    out.append("<polygon points=\"\(n.x),\(n.y - hh) \(n.x + hw),\(n.y) \(n.x),\(n.y + hh) \(n.x - hw),\(n.y)\" fill=\"\(fill)\" stroke=\"\(border)\" stroke-width=\"1.6\"/>")
                } else if n.shape == "circle" {
                    let r = max(24, min(36, n.w / 3))
                    out.append("<circle cx=\"\(n.x)\" cy=\"\(n.y)\" r=\"\(r)\" fill=\"\(fill)\" stroke=\"\(border)\" stroke-width=\"1.6\"/>")
                } else {
                    let rx: CGFloat = n.shape == "rounded" ? 18 : 8
                    out.append("<rect x=\"\(n.x - n.w / 2)\" y=\"\(n.y - n.h / 2)\" width=\"\(n.w)\" height=\"\(n.h)\" rx=\"\(rx)\" fill=\"\(fill)\" stroke=\"\(border)\" stroke-width=\"1.6\"/>")
                }
                out.append("<text x=\"\(n.x)\" y=\"\(n.y + 4.5)\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"12.5\" font-weight=\"500\" fill=\"\(textCol)\">\(escapeXml(n.label))</text>")
            }
            out.append("</svg>")
            return out.joined()

        case .sequence(let actors, let messages, let width, let height):
            var out: [String] = []
            out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(Int(width)) \(Int(height))\" width=\"\(Int(width))\" height=\"\(Int(height))\">")
            out.append("<defs><marker id=\"lx-seq\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"6\" markerHeight=\"6\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"\(border)\"/></marker></defs>")
            out.append("<rect width=\"\(Int(width))\" height=\"\(Int(height))\" rx=\"12\" fill=\"\(bg)\"/>")
            let xOf: (String) -> CGFloat = { name in
                let idx = actors.firstIndex(of: name) ?? 0
                return 20 + 78 + CGFloat(idx) * 156
            }
            for actor in actors {
                let cx = xOf(actor)
                out.append("<line x1=\"\(cx)\" y1=\"54\" x2=\"\(cx)\" y2=\"\(height - 20)\" stroke=\"\(edgeCol)\" stroke-dasharray=\"4,4\" stroke-opacity=\"0.5\"/>")
                out.append("<rect x=\"\(cx - 54)\" y=\"18\" width=\"108\" height=\"34\" rx=\"8\" fill=\"\(fill)\" stroke=\"\(border)\" stroke-width=\"1.5\"/>")
                out.append("<text x=\"\(cx)\" y=\"39\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"12.5\" font-weight=\"600\" fill=\"\(textCol)\">\(escapeXml(clipLabel(actor, maxLen: 14)))</text>")
            }
            for (i, m) in messages.enumerated() {
                let y: CGFloat = 84 + CGFloat(i) * 44
                let x1 = xOf(m.from)
                let x2 = xOf(m.to)
                let dash = m.dashed ? " stroke-dasharray=\"5,4\"" : ""
                out.append("<line x1=\"\(x1)\" y1=\"\(y)\" x2=\"\(x2)\" y2=\"\(y)\" stroke=\"\(border)\" stroke-width=\"1.6\"\(dash) marker-end=\"url(#lx-seq)\"/>")
                out.append("<text x=\"\((x1 + x2) / 2)\" y=\"\(y - 7)\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"11.5\" fill=\"\(textCol)\">\(escapeXml(m.label))</text>")
            }
            out.append("</svg>")
            return out.joined()

        case .pie(let title, let slices, let width, let height):
            let total = slices.reduce(0.0) { $0 + $1.value }
            let cx: CGFloat = 115
            let cy: CGFloat = height / 2 + (title.isEmpty ? 0 : 10)
            let r: CGFloat = 74
            var out: [String] = []
            out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(Int(width)) \(Int(height))\" width=\"\(Int(width))\" height=\"\(Int(height))\">")
            out.append("<rect width=\"\(Int(width))\" height=\"\(Int(height))\" rx=\"12\" fill=\"\(bg)\"/>")
            if !title.isEmpty {
                out.append("<text x=\"\(width / 2)\" y=\"26\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"14\" font-weight=\"600\" fill=\"\(textCol)\">\(escapeXml(title))</text>")
            }
            var angle = -Double.pi / 2
            for (i, s) in slices.enumerated() {
                let frac = s.value / max(0.0001, total)
                let sweep = frac * Double.pi * 2
                let color = paletteHex[i % paletteHex.count]
                if slices.count == 1 {
                    out.append("<circle cx=\"\(cx)\" cy=\"\(cy)\" r=\"\(r)\" fill=\"\(color)\"/>")
                } else {
                    let x1 = cx + r * CGFloat(cos(angle))
                    let y1 = cy + r * CGFloat(sin(angle))
                    let x2 = cx + r * CGFloat(cos(angle + sweep))
                    let y2 = cy + r * CGFloat(sin(angle + sweep))
                    let large = sweep > Double.pi ? 1 : 0
                    out.append("<path d=\"M \(cx) \(cy) L \(String(format: "%.1f", x1)) \(String(format: "%.1f", y1)) A \(r) \(r) 0 \(large) 1 \(String(format: "%.1f", x2)) \(String(format: "%.1f", y2)) Z\" fill=\"\(color)\" stroke=\"\(bg)\" stroke-width=\"1.5\"/>")
                }
                angle += sweep
                let ly = 54 + i * 24
                out.append("<rect x=\"224\" y=\"\(ly - 10)\" width=\"12\" height=\"12\" rx=\"3\" fill=\"\(color)\"/>")
                out.append("<text x=\"242\" y=\"\(ly)\" font-family=\"sans-serif\" font-size=\"12\" fill=\"\(textCol)\">\(escapeXml(s.label)) (\(Int((frac * 100).rounded()))%)</text>")
            }
            out.append("</svg>")
            return out.joined()

        case .mindmap(let items, let width, let height):
            var out: [String] = []
            out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(Int(width)) \(Int(height))\" width=\"\(Int(width))\" height=\"\(Int(height))\">")
            out.append("<rect width=\"\(Int(width))\" height=\"\(Int(height))\" rx=\"12\" fill=\"\(bg)\"/>")
            for it in items where it.parentIdx >= 0 && it.parentIdx < items.count {
                let p = items[it.parentIdx]
                let mx = (p.x + 100 + it.x) / 2
                out.append("<path d=\"M \(p.x + 96) \(p.y) C \(mx) \(p.y), \(mx) \(it.y), \(it.x) \(it.y)\" fill=\"none\" stroke=\"\(edgeCol)\" stroke-width=\"1.5\"/>")
            }
            for it in items {
                let color = paletteHex[it.depth % paletteHex.count]
                out.append("<rect x=\"\(it.x)\" y=\"\(it.y - 16)\" width=\"118\" height=\"32\" rx=\"16\" fill=\"\(fill)\" stroke=\"\(color)\" stroke-width=\"1.6\"/>")
                out.append("<text x=\"\(it.x + 59)\" y=\"\(it.y + 4)\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"12\" fill=\"\(textCol)\">\(escapeXml(it.label))</text>")
            }
            out.append("</svg>")
            return out.joined()
        }
    }
}

// MARK: - Native Retina SwiftUI Mermaid Diagram View

struct MermaidDiagramView: View {
    @Environment(\.lexiPalette) private var palette
    let code: String
    @State private var showSource = false

    private static let sliceColors: [Color] = [
        Color(red: 0.49, green: 0.40, blue: 0.72),
        Color(red: 0.25, green: 0.65, blue: 0.46),
        Color(red: 0.91, green: 0.55, blue: 0.30),
        Color(red: 0.29, green: 0.56, blue: 0.89),
        Color(red: 0.85, green: 0.36, blue: 0.51),
        Color(red: 0.61, green: 0.49, blue: 0.87),
        Color(red: 0.17, green: 0.65, blue: 0.64)
    ]

    var body: some View {
        let model = MermaidRenderer.parse(code)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("MERMAID 图表", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.brand)
                Spacer()
                Button(showSource ? "查看图表" : "查看源码") {
                    showSource.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(palette.textSecondary)

                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(palette.textSecondary)
            }

            if showSource {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(palette.surface))
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    diagramCanvas(model: model)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.softSurface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.workspaceLine, lineWidth: 1))
    }

    @ViewBuilder
    private func diagramCanvas(model: MermaidDiagramModel) -> some View {
        switch model {
        case .empty(let msg):
            Text(msg)
                .font(.system(size: 12.5))
                .foregroundStyle(palette.textSecondary)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)

        case .flowchart(let horizontal, let nodes, let edges, let width, let height):
            let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
            Canvas { ctx, _ in
                for edge in edges {
                    guard let a = byID[edge.from], let b = byID[edge.to] else { continue }
                    let x1 = horizontal ? (a.x < b.x ? a.x + a.w / 2 : a.x - a.w / 2) : a.x
                    let y1 = horizontal ? a.y : (a.y < b.y ? a.y + a.h / 2 : a.y - a.h / 2)
                    let x2 = horizontal ? (a.x < b.x ? b.x - b.w / 2 - 4 : b.x + b.w / 2 + 4) : b.x
                    let y2 = horizontal ? b.y : (a.y < b.y ? b.y - b.h / 2 - 4 : b.y + b.h / 2 + 4)
                    var path = Path()
                    path.move(to: CGPoint(x: x1, y: y1))
                    let mx = (x1 + x2) / 2
                    let my = (y1 + y2) / 2
                    if horizontal {
                        path.addCurve(to: CGPoint(x: x2, y: y2), control1: CGPoint(x: mx, y: y1), control2: CGPoint(x: mx, y: y2))
                    } else {
                        path.addCurve(to: CGPoint(x: x2, y: y2), control1: CGPoint(x: x1, y: my), control2: CGPoint(x: x2, y: my))
                    }
                    let style = edge.dashed ? StrokeStyle(lineWidth: 1.6, dash: [5, 4]) : StrokeStyle(lineWidth: 1.6)
                    ctx.stroke(path, with: .color(palette.textSecondary), style: style)
                    if edge.directed {
                        let angle = horizontal ? (x2 >= x1 ? 0.0 : Double.pi) : (y2 >= y1 ? Double.pi / 2 : -Double.pi / 2)
                        var arrow = Path()
                        arrow.move(to: CGPoint(x: x2, y: y2))
                        arrow.addLine(to: CGPoint(x: x2 - 7 * CGFloat(cos(angle - 0.45)), y: y2 - 7 * CGFloat(sin(angle - 0.45))))
                        arrow.addLine(to: CGPoint(x: x2 - 7 * CGFloat(cos(angle + 0.45)), y: y2 - 7 * CGFloat(sin(angle + 0.45))))
                        arrow.closeSubpath()
                        ctx.fill(arrow, with: .color(palette.textSecondary))
                    }
                    if !edge.label.isEmpty {
                        ctx.draw(Text(edge.label).font(.system(size: 11)).foregroundColor(palette.textSecondary), at: CGPoint(x: mx, y: my - 4))
                    }
                }
                for n in nodes {
                    let rect = CGRect(x: n.x - n.w / 2, y: n.y - n.h / 2, width: n.w, height: n.h)
                    let shapePath: Path
                    if n.shape == "diamond" {
                        var p = Path()
                        p.move(to: CGPoint(x: n.x, y: n.y - n.h / 2))
                        p.addLine(to: CGPoint(x: n.x + n.w / 2 + 5, y: n.y))
                        p.addLine(to: CGPoint(x: n.x, y: n.y + n.h / 2))
                        p.addLine(to: CGPoint(x: n.x - n.w / 2 - 5, y: n.y))
                        p.closeSubpath()
                        shapePath = p
                    } else if n.shape == "circle" {
                        let r = max(24, min(34, n.w / 3))
                        shapePath = Path(ellipseIn: CGRect(x: n.x - r, y: n.y - r, width: r * 2, height: r * 2))
                    } else {
                        shapePath = Path(roundedRect: rect, cornerRadius: n.shape == "rounded" ? 18 : 8)
                    }
                    ctx.fill(shapePath, with: .color(palette.brandSoft))
                    ctx.stroke(shapePath, with: .color(palette.brand), lineWidth: 1.5)
                    ctx.draw(Text(n.label).font(.system(size: 12, weight: .medium)).foregroundColor(palette.textPrimary), at: CGPoint(x: n.x, y: n.y))
                }
            }
            .frame(width: width, height: height)

        case .sequence(let actors, let messages, let width, let height):
            Canvas { ctx, _ in
                let xOf: (String) -> CGFloat = { name in
                    20 + 78 + CGFloat(actors.firstIndex(of: name) ?? 0) * 156
                }
                for actor in actors {
                    let cx = xOf(actor)
                    var line = Path()
                    line.move(to: CGPoint(x: cx, y: 54))
                    line.addLine(to: CGPoint(x: cx, y: height - 18))
                    ctx.stroke(line, with: .color(palette.textSecondary.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    let box = Path(roundedRect: CGRect(x: cx - 54, y: 18, width: 108, height: 34), cornerRadius: 8)
                    ctx.fill(box, with: .color(palette.brandSoft))
                    ctx.stroke(box, with: .color(palette.brand), lineWidth: 1.4)
                    ctx.draw(Text(actor).font(.system(size: 12, weight: .semibold)).foregroundColor(palette.textPrimary), at: CGPoint(x: cx, y: 35))
                }
                for (i, m) in messages.enumerated() {
                    let y: CGFloat = 84 + CGFloat(i) * 44
                    let x1 = xOf(m.from)
                    let x2 = xOf(m.to)
                    var p = Path()
                    p.move(to: CGPoint(x: x1, y: y))
                    p.addLine(to: CGPoint(x: x2, y: y))
                    ctx.stroke(p, with: .color(palette.brand), style: m.dashed ? StrokeStyle(lineWidth: 1.5, dash: [5, 4]) : StrokeStyle(lineWidth: 1.5))
                    ctx.draw(Text(m.label).font(.system(size: 11)).foregroundColor(palette.textPrimary), at: CGPoint(x: (x1 + x2) / 2, y: y - 10))
                }
            }
            .frame(width: width, height: height)

        case .pie(let title, let slices, let width, let height):
            let total = slices.reduce(0.0) { $0 + $1.value }
            Canvas { ctx, _ in
                let cx: CGFloat = 115
                let cy: CGFloat = height / 2 + (title.isEmpty ? 0 : 10)
                let r: CGFloat = 72
                if !title.isEmpty {
                    ctx.draw(Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(palette.textPrimary), at: CGPoint(x: width / 2, y: 20))
                }
                var start = Angle.degrees(-90)
                for (i, s) in slices.enumerated() {
                    let frac = s.value / max(0.0001, total)
                    let end = start + Angle.degrees(frac * 360)
                    let color = Self.sliceColors[i % Self.sliceColors.count]
                    var wedge = Path()
                    wedge.move(to: CGPoint(x: cx, y: cy))
                    wedge.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: start, endAngle: end, clockwise: false)
                    wedge.closeSubpath()
                    ctx.fill(wedge, with: .color(color))
                    start = end
                    let ly = CGFloat(54 + i * 24)
                    ctx.fill(Path(roundedRect: CGRect(x: 220, y: ly - 6, width: 12, height: 12), cornerRadius: 3), with: .color(color))
                    ctx.draw(Text("\(s.label) (\(Int((frac * 100).rounded()))%)").font(.system(size: 12)).foregroundColor(palette.textPrimary), at: CGPoint(x: 240, y: ly), anchor: .leading)
                }
            }
            .frame(width: width, height: height)

        case .mindmap(let items, let width, let height):
            Canvas { ctx, _ in
                for it in items where it.parentIdx >= 0 && it.parentIdx < items.count {
                    let p = items[it.parentIdx]
                    var path = Path()
                    path.move(to: CGPoint(x: p.x + 96, y: p.y))
                    let mx = (p.x + 100 + it.x) / 2
                    path.addCurve(to: CGPoint(x: it.x, y: it.y), control1: CGPoint(x: mx, y: p.y), control2: CGPoint(x: mx, y: it.y))
                    ctx.stroke(path, with: .color(palette.textSecondary), lineWidth: 1.5)
                }
                for it in items {
                    let color = Self.sliceColors[it.depth % Self.sliceColors.count]
                    let box = Path(roundedRect: CGRect(x: it.x, y: it.y - 16, width: 118, height: 32), cornerRadius: 16)
                    ctx.fill(box, with: .color(palette.brandSoft))
                    ctx.stroke(box, with: .color(color), lineWidth: 1.5)
                    ctx.draw(Text(it.label).font(.system(size: 12)).foregroundColor(palette.textPrimary), at: CGPoint(x: it.x + 59, y: it.y))
                }
            }
            .frame(width: width, height: height)
        }
    }
}

// MARK: - WYSIWYG `/` Slash Insert Catalog (macOS M2)

struct SlashCommandItem: Identifiable, Hashable {
    let id: String
    let command: String
    let title: String
    let detail: String
    let symbol: String
    let insertion: String
}

enum SlashCommandCatalog {
    static func detectSlashQuery(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.contains(" "), !trimmed.contains("\n"), trimmed.count <= 24 else {
            return nil
        }
        return String(trimmed.dropFirst())
    }

    static func candidates(for query: String) -> [SlashCommandItem] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())
        let all: [SlashCommandItem] = [
            SlashCommandItem(id: "h1", command: "/h1", title: "一级标题", detail: "# 标题", symbol: "textformat.size.larger", insertion: "# "),
            SlashCommandItem(id: "h2", command: "/h2", title: "二级标题", detail: "## 章节", symbol: "textformat.size", insertion: "## "),
            SlashCommandItem(id: "h3", command: "/h3", title: "三级标题", detail: "### 小节", symbol: "textformat.size.smaller", insertion: "### "),
            SlashCommandItem(id: "todo", command: "/todo", title: "待办清单", detail: "- [ ] 任务项", symbol: "checklist", insertion: "- [ ] "),
            SlashCommandItem(id: "mermaid", command: "/mermaid", title: "Mermaid 流程图", detail: "离线矢量流程图", symbol: "point.3.connected.trianglepath.dotted", insertion: "```mermaid\nflowchart TD\n  A[开始] --> B[处理] --> C[完成]\n```"),
            SlashCommandItem(id: "math", command: "/math", title: "块级数学公式", detail: "$$ LaTeX $$", symbol: "x.squareroot", insertion: "$$\nE = mc^2\n$$"),
            SlashCommandItem(id: "code", command: "/code", title: "代码块", detail: "``` 语法高亮", symbol: "chevron.left.forwardslash.chevron.right", insertion: "```swift\n\n```"),
            SlashCommandItem(id: "table", command: "/table", title: "表格", detail: "2 列表格", symbol: "tablecells", insertion: "| 项目 | 说明 |\n| --- | --- |\n| 内容 | 内容 |"),
            SlashCommandItem(id: "callout", command: "/callout", title: "提示块", detail: "> [!NOTE]", symbol: "lightbulb", insertion: "> [!NOTE] 提示\n> "),
            SlashCommandItem(id: "quote", command: "/quote", title: "引用段落", detail: "> 引用", symbol: "text.quote", insertion: "> "),
            SlashCommandItem(id: "divider", command: "/hr", title: "分隔线", detail: "---", symbol: "minus", insertion: "---"),
            SlashCommandItem(id: "footnote", command: "/footnote", title: "脚注", detail: "[^1] 脚注定义", symbol: "textformat.superscript", insertion: "正文说明[^1]\n\n[^1]: 脚注内容"),
            SlashCommandItem(id: "embed", command: "/embed", title: "嵌入笔记", detail: "![[笔记#标题]]", symbol: "doc.on.doc", insertion: "![[目标笔记]]"),
            SlashCommandItem(id: "date", command: "/date", title: "今日日期", detail: today, symbol: "calendar", insertion: today)
        ]
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(all.prefix(8)) }
        return Array(all.filter {
            $0.command.lowercased().contains(q) || $0.title.lowercased().contains(q) || $0.detail.lowercased().contains(q)
        }.prefix(8))
    }
}
