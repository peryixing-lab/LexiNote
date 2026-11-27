import Foundation
import SwiftUI
import AppKit

// MARK: - Rich semantic attribute keys

extension NSAttributedString.Key {
    static let lexiBold = NSAttributedString.Key("lexi.rich.bold")
    static let lexiItalic = NSAttributedString.Key("lexi.rich.italic")
    static let lexiStrike = NSAttributedString.Key("lexi.rich.strike")
    static let lexiHighlight = NSAttributedString.Key("lexi.rich.highlight")
    static let lexiHighlightColor = NSAttributedString.Key("lexi.rich.highlightColor")
    static let lexiInlineCode = NSAttributedString.Key("lexi.rich.inlineCode")
    static let lexiLinkURL = NSAttributedString.Key("lexi.rich.linkURL")
    static let lexiWikiTarget = NSAttributedString.Key("lexi.rich.wikiTarget")
    static let lexiWikiExplicitAlias = NSAttributedString.Key("lexi.rich.wikiExplicitAlias")
    static let lexiInlineMath = NSAttributedString.Key("lexi.rich.inlineMath")
}

// MARK: - Block draft models

enum RichTextBlockFlavor: Equatable {
    case rawSource
    case paragraph
    case heading(level: Int)
    case quote
    case listItem(struck: Bool)

    var isRich: Bool {
        if case .rawSource = self { return false }
        return true
    }
}

enum TableColumnAlignment: String, Equatable {
    case left, center, right
}

enum RichListMarkerKind: Equatable {
    case bullet
    case ordered(Int)
    case todo(checked: Bool)
}

struct RichListItemDraft: Identifiable, Equatable {
    let id: UUID
    var depth: Int
    var marker: RichListMarkerKind
    var markdown: String

    init(id: UUID = UUID(), depth: Int = 0, marker: RichListMarkerKind = .bullet, markdown: String = "") {
        self.id = id
        self.depth = depth
        self.marker = marker
        self.markdown = markdown
    }

    static func == (lhs: RichListItemDraft, rhs: RichListItemDraft) -> Bool {
        lhs.depth == rhs.depth && lhs.marker == rhs.marker && lhs.markdown == rhs.markdown
    }
}

struct CodeFenceDraft: Equatable {
    var marker: String
    var language: String
    var extra: String
    var body: String
    var closed: Bool
    var newline: String
}

struct MathFenceDraft: Equatable {
    var opener: String
    var closer: String
    var body: String
    var multiline: Bool
    var newline: String
}

enum RichBlockDraft: Equatable {
    case paragraph(markdown: String)
    case heading(level: Int, markdown: String)
    case list(items: [RichListItemDraft])
    case quote(callout: Callout?, bodyMarkdown: String)
    case table(headers: [String], alignments: [TableColumnAlignment], rows: [[String]])
    case code(CodeFenceDraft)
    case math(MathFenceDraft)
    case image(alt: String, source: String)
    case divider
}

struct RichInlineFlags: Equatable {
    var bold: Bool = false
    var italic: Bool = false
    var strike: Bool = false
    var highlight: Bool = false
    var highlightColor: String = ""
    var inlineCode: Bool = false
    var linkURL: String = ""
    var wikiTarget: String = ""
    var wikiExplicitAlias: Bool = false
    var inlineMath: Bool = false

    static func from(attributes: [NSAttributedString.Key: Any]) -> RichInlineFlags {
        var flags = RichInlineFlags()
        flags.bold = (attributes[.lexiBold] as? Bool) ?? false
        flags.italic = (attributes[.lexiItalic] as? Bool) ?? false
        flags.strike = (attributes[.lexiStrike] as? Bool) ?? false
        flags.highlight = (attributes[.lexiHighlight] as? Bool) ?? false
        flags.highlightColor = (attributes[.lexiHighlightColor] as? String) ?? ""
        flags.inlineCode = (attributes[.lexiInlineCode] as? Bool) ?? false
        flags.linkURL = (attributes[.lexiLinkURL] as? String) ?? ""
        flags.wikiTarget = (attributes[.lexiWikiTarget] as? String) ?? ""
        flags.wikiExplicitAlias = (attributes[.lexiWikiExplicitAlias] as? Bool) ?? false
        flags.inlineMath = (attributes[.lexiInlineMath] as? Bool) ?? false
        return flags
    }
}

struct RichInlineRun: Equatable {
    var text: String
    var flags: RichInlineFlags
}

struct RichToolbarSelectionState: Equatable {
    var bold: Bool = false
    var italic: Bool = false
    var strike: Bool = false
    var highlight: Bool = false
    var inlineCode: Bool = false
}

// MARK: - WYSIWYG Markdown Codec

enum RichMarkdownCodec {
    private static let blockMathEnvironments: Set<String> = [
        "equation", "equation*", "align", "align*", "aligned", "gather", "gather*", "gathered",
        "multline", "multline*", "flalign", "flalign*", "alignat", "alignat*", "split",
        "cases", "dcases", "rcases", "subnumcases", "numcases",
        "matrix", "pmatrix", "bmatrix", "Bmatrix", "vmatrix", "Vmatrix", "smallmatrix", "array"
    ]

    // MARK: Block parse / serialize

    static func parseBlock(_ raw: String) -> RichBlockDraft {
        let newline = raw.contains("\r\n") ? "\r\n" : "\n"
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let firstTrimmed = (lines.first ?? "").trimmingCharacters(in: .whitespaces)

        if firstTrimmed.hasPrefix("```") || firstTrimmed.hasPrefix("~~~") {
            let fence = parseCodeFence(raw)
            let langLower = fence.language.lowercased()
            if langLower == "math" || langLower == "katex" {
                var inner = fence.body.trimmingCharacters(in: .whitespacesAndNewlines)
                if inner.hasPrefix("$$"), inner.hasSuffix("$$"), inner.count > 4 {
                    inner = String(inner.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if inner.hasPrefix("\\["), inner.hasSuffix("\\]"), inner.count > 4 {
                    inner = String(inner.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return .math(MathFenceDraft(opener: fence.marker + fence.language,
                                            closer: fence.closed ? fence.marker : "",
                                            body: inner,
                                            multiline: true,
                                            newline: newline))
            }
            return .code(fence)
        }

        if let math = parseMathFence(raw, lines: lines, newline: newline) {
            return .math(math)
        }

        if lines.count >= 2 && firstTrimmed.contains("|") && isTableDividerLine(lines[1]) {
            let headers = splitTableRow(lines[0])
            let sep = splitTableRow(lines[1])
            if headers.count == sep.count && !headers.isEmpty {
                let alignments: [TableColumnAlignment] = sep.map { cell in
                    let t = cell.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(":") && t.hasSuffix(":") { return .center }
                    if t.hasSuffix(":") { return .right }
                    return .left
                }
                var rows: [[String]] = []
                for line in lines.dropFirst(2) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || !trimmed.contains("|") { continue }
                    var cells = splitTableRow(line)
                    while cells.count < headers.count { cells.append("") }
                    rows.append(Array(cells.prefix(headers.count)))
                }
                return .table(headers: headers, alignments: alignments, rows: rows)
            }
        }

        if lines.count == 1 {
            if let heading = matchHeading(lines[0]) {
                return .heading(level: heading.level, markdown: heading.text)
            }
            if isDividerLine(firstTrimmed) {
                return .divider
            }
            if let image = matchImageLine(firstTrimmed) {
                return .image(alt: image.alt, source: image.source)
            }
        }

        if !lines.isEmpty && lines.allSatisfy({ isListLine($0) }) {
            let items = parseListItems(lines)
            if !items.isEmpty {
                return .list(items: items)
            }
        }

        if !lines.isEmpty && lines.allSatisfy({
            let t = $0.trimmingCharacters(in: .whitespaces)
            return t == ">" || t.hasPrefix(">")
        }) {
            var quoteLines = lines.map { rawLine -> String in
                var trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix(">") {
                    trimmed.removeFirst()
                    if trimmed.hasPrefix(" ") { trimmed.removeFirst() }
                }
                return trimmed
            }
            var callout: Callout?
            if let first = quoteLines.first,
               let regex = try? NSRegularExpression(pattern: "^\\[!(\\w+)\\]\\s*(.*)$", options: [.caseInsensitive]) {
                let ns = first as NSString
                if let match = regex.firstMatch(in: first, range: NSRange(location: 0, length: ns.length)) {
                    let rawKind = ns.substring(with: match.range(at: 1)).lowercased()
                    let title = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                    let kind = Callout.Kind(rawValue: rawKind) ?? .note
                    callout = Callout(kind: kind, title: title)
                    quoteLines.removeFirst()
                }
            }
            return .quote(callout: callout, bodyMarkdown: quoteLines.joined(separator: "\n"))
        }

        return .paragraph(markdown: normalized)
    }

    static func serializeBlock(_ draft: RichBlockDraft) -> String {
        switch draft {
        case .paragraph(let markdown):
            return markdown
        case .heading(let level, let markdown):
            let clamped = max(1, min(6, level))
            return String(repeating: "#", count: clamped) + " " + markdown
        case .list(let items):
            var orderedCounter = 0
            return items.map { item in
                let indent = String(repeating: "  ", count: max(0, min(4, item.depth)))
                switch item.marker {
                case .bullet:
                    orderedCounter = 0
                    return "\(indent)- \(item.markdown)"
                case .ordered(let number):
                    let n = max(1, number)
                    orderedCounter = n
                    return "\(indent)\(orderedCounter). \(item.markdown)"
                case .todo(let checked):
                    orderedCounter = 0
                    return "\(indent)- [\(checked ? "x" : " ")] \(item.markdown)"
                }
            }.joined(separator: "\n")
        case .quote(let callout, let bodyMarkdown):
            var lines: [String] = []
            if let callout {
                let tag = callout.kind.rawValue.uppercased()
                let title = callout.title.trimmingCharacters(in: .whitespaces)
                lines.append(title.isEmpty ? "> [!\(tag)]" : "> [!\(tag)] \(title)")
            }
            let bodyLines = bodyMarkdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            for line in bodyLines {
                lines.append(line.isEmpty ? ">" : "> \(line)")
            }
            return lines.joined(separator: "\n")
        case .table(let headers, let alignments, let rows):
            let colCount = max(1, headers.count)
            var safeHeaders: [String] = []
            var sepCells: [String] = []
            for col in 0..<colCount {
                safeHeaders.append(escapeTableCell(col < headers.count ? headers[col] : ""))
                let align = col < alignments.count ? alignments[col] : .left
                switch align {
                case .left: sepCells.append(":---")
                case .center: sepCells.append(":---:")
                case .right: sepCells.append("---:")
                }
            }
            var lines: [String] = [
                "| " + safeHeaders.joined(separator: " | ") + " |",
                "| " + sepCells.joined(separator: " | ") + " |"
            ]
            for row in rows {
                var cells: [String] = []
                for col in 0..<colCount {
                    cells.append(escapeTableCell(col < row.count ? row[col] : ""))
                }
                lines.append("| " + cells.joined(separator: " | ") + " |")
            }
            return lines.joined(separator: "\n")
        case .code(let fence):
            return serializeCodeFence(fence)
        case .math(let math):
            let nl = math.newline
            let trimmed = math.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if math.opener == "env" {
                return trimmed.replacingOccurrences(of: "\n", with: nl)
            }
            if math.opener.hasPrefix("```") || math.opener.hasPrefix("~~~") {
                let close = math.closer.isEmpty ? String(math.opener.prefix(3)) : math.closer
                return "\(math.opener)\(nl)\(trimmed)\(nl)\(close)"
            }
            if math.opener == "\\[" {
                return math.multiline ? "\\[\(nl)\(trimmed)\(nl)\\]" : "\\[\(trimmed)\\]"
            }
            return math.multiline ? "$$\(nl)\(trimmed)\(nl)$$" : "$$\(trimmed)$$"
        case .image(let alt, let source):
            return "![\(alt)](\(source))"
        case .divider:
            return "---"
        }
    }

    static func blockPrefixLengthUTF16(for raw: String) -> Int {
        switch parseBlock(raw) {
        case .heading(let level, _):
            return max(1, min(6, level)) + 1
        case .quote(let callout, _):
            if let callout {
                let tag = callout.kind.rawValue.uppercased()
                let title = callout.title.trimmingCharacters(in: .whitespaces)
                let header = title.isEmpty ? "> [!\(tag)]\n> " : "> [!\(tag)] \(title)\n> "
                return (header as NSString).length
            }
            return 2
        default:
            return 0
        }
    }

    // MARK: Inline parsing & attributed hydration

    static func parseInlineRuns(_ markdown: String) -> [RichInlineRun] {
        var runs: [RichInlineRun] = []
        appendInlineSegment(markdown, flags: RichInlineFlags(), into: &runs)
        return normalizeRuns(runs)
    }

    private static func appendInlineSegment(_ text: String, flags: RichInlineFlags, into runs: inout [RichInlineRun]) {
        guard !text.isEmpty else { return }
        let chars = Array(text)
        let count = chars.count
        var idx = 0
        var buffer = ""

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            runs.append(RichInlineRun(text: buffer, flags: flags))
            buffer = ""
        }

        func find(_ needle: String, from start: Int, allowNewline: Bool = false) -> Int? {
            let nChars = Array(needle)
            guard !nChars.isEmpty, start + nChars.count <= count else { return nil }
            var pos = start
            while pos <= count - nChars.count {
                if !allowNewline && (chars[pos] == "\n" || chars[pos] == "\r") { return nil }
                if Array(chars[pos..<(pos + nChars.count)]) == nChars { return pos }
                pos += 1
            }
            return nil
        }

        func findDoubleClose(_ ch: Character, from start: Int) -> Int? {
            var hasSingle = false
            var pos = start
            while pos <= count - 2 {
                if chars[pos] == "\n" || chars[pos] == "\r" { return nil }
                if chars[pos] == ch {
                    if chars[pos + 1] == ch {
                        if pos + 2 < count && chars[pos + 2] == ch && hasSingle {
                            return pos + 1
                        }
                        return pos
                    }
                    hasSingle = true
                }
                pos += 1
            }
            return nil
        }

        func findSingleClose(_ ch: Character, from start: Int) -> Int? {
            var pos = start
            while pos < count {
                if chars[pos] == "\n" || chars[pos] == "\r" { return nil }
                if chars[pos] == ch {
                    if pos + 1 < count && chars[pos + 1] == ch {
                        if pos + 2 < count && chars[pos + 2] == ch {
                            return pos
                        }
                        pos += 2
                        continue
                    }
                    return pos
                }
                pos += 1
            }
            return nil
        }

        while idx < count {
            let ch = chars[idx]

            // Inline math $...$ or \(...\)
            if ch == "\\" && idx + 1 < count && chars[idx + 1] == "(" {
                var pos = idx + 2
                var foundClose: Int? = nil
                while pos + 1 < count {
                    if chars[pos] == "\n" { break }
                    if chars[pos] == "\\" && chars[pos + 1] == "\\" {
                        pos += 2
                        continue
                    }
                    if chars[pos] == "\\" && chars[pos + 1] == ")" {
                        foundClose = pos
                        break
                    }
                    pos += 1
                }
                if let close = foundClose, close > idx + 2 {
                    flushBuffer()
                    var nextFlags = flags
                    nextFlags.inlineMath = true
                    runs.append(RichInlineRun(text: String(chars[idx..<(close + 2)]), flags: nextFlags))
                    idx = close + 2
                    continue
                }
            }

            if ch == "$" && !(idx > 0 && chars[idx - 1] == "\\") {
                if idx + 1 < count && chars[idx + 1] != "$" && !chars[idx + 1].isWhitespace {
                    var pos = idx + 1
                    var close: Int? = nil
                    while pos < count {
                        if chars[pos] == "\n" || chars[pos] == "\r" { break }
                        if chars[pos] == "\\" { pos += 2; continue }
                        if chars[pos] == "$" {
                            close = pos
                            break
                        }
                        pos += 1
                    }
                    if let c = close, c > idx + 1, !chars[c - 1].isWhitespace,
                       !(c + 1 < count && chars[c + 1].isNumber) {
                        flushBuffer()
                        var nextFlags = flags
                        nextFlags.inlineMath = true
                        runs.append(RichInlineRun(text: String(chars[idx...c]), flags: nextFlags))
                        idx = c + 1
                        continue
                    }
                }
            }

            // Inline code `...`
            if ch == "`" {
                var runLen = 1
                while idx + runLen < count && chars[idx + runLen] == "`" { runLen += 1 }
                let fence = String(repeating: "`", count: runLen)
                var close = find(fence, from: idx + runLen)
                while let c = close,
                      ((c > 0 && chars[c - 1] == "`") || (c + runLen < count && chars[c + runLen] == "`")) {
                    close = find(fence, from: c + runLen)
                }
                if let close, close > idx + runLen {
                    flushBuffer()
                    var codeStr = String(chars[(idx + runLen)..<close])
                    if runLen > 1 && codeStr.hasPrefix(" ") && codeStr.hasSuffix(" ") && !codeStr.trimmingCharacters(in: .whitespaces).isEmpty {
                        codeStr = String(codeStr.dropFirst().dropLast())
                    }
                    var nextFlags = flags
                    nextFlags.inlineCode = true
                    runs.append(RichInlineRun(text: codeStr, flags: nextFlags))
                    idx = close + runLen
                    continue
                }
            }

            // Wiki-link [[...]]
            if ch == "[", idx + 1 < count, chars[idx + 1] == "[" {
                if let close = find("]]", from: idx + 2), close > idx + 2 {
                    flushBuffer()
                    let inner = String(chars[(idx + 2)..<close])
                    let parts = inner.components(separatedBy: "|")
                    let target = (parts.first ?? inner).trimmingCharacters(in: .whitespaces)
                    let explicitAlias = parts.count > 1
                    let display = explicitAlias
                        ? parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespaces)
                        : target
                    var nextFlags = flags
                    nextFlags.wikiTarget = target
                    nextFlags.wikiExplicitAlias = explicitAlias
                    runs.append(RichInlineRun(text: display, flags: nextFlags))
                    idx = close + 2
                    continue
                }
            }

            // Markdown link [label](url)
            if ch == "[", !(idx + 1 < count && chars[idx + 1] == "[") {
                if let sep = find("](", from: idx + 1), sep > idx + 1,
                   let close = find(")", from: sep + 2), close > sep + 2 {
                    let urlPart = String(chars[(sep + 2)..<close]).trimmingCharacters(in: .whitespaces)
                    if !urlPart.isEmpty && !urlPart.contains(where: \.isWhitespace) {
                        flushBuffer()
                        let label = String(chars[(idx + 1)..<sep])
                        var nextFlags = flags
                        nextFlags.linkURL = urlPart
                        runs.append(RichInlineRun(text: label, flags: nextFlags))
                        idx = close + 1
                        continue
                    }
                }
            }

            // Triple emphasis *** / ___
            if (ch == "*" || ch == "_"), idx + 2 < count, chars[idx + 1] == ch, chars[idx + 2] == ch {
                let triple = String(repeating: String(ch), count: 3)
                if let close = find(triple, from: idx + 3), close > idx + 3 {
                    flushBuffer()
                    var nextFlags = flags
                    nextFlags.bold = true
                    nextFlags.italic = true
                    appendInlineSegment(String(chars[(idx + 3)..<close]), flags: nextFlags, into: &runs)
                    idx = close + 3
                    continue
                }
            }

            // Double emphasis ** / __
            if (ch == "*" || ch == "_"), idx + 1 < count, chars[idx + 1] == ch {
                if let close = findDoubleClose(ch, from: idx + 2), close > idx + 2 {
                    flushBuffer()
                    var nextFlags = flags
                    nextFlags.bold = true
                    appendInlineSegment(String(chars[(idx + 2)..<close]), flags: nextFlags, into: &runs)
                    idx = close + 2
                    continue
                }
            }

            // Highlight ==
            if ch == "=", idx + 1 < count, chars[idx + 1] == "=" {
                if let close = find("==", from: idx + 2), close > idx + 2 {
                    flushBuffer()
                    var nextFlags = flags
                    nextFlags.highlight = true
                    appendInlineSegment(String(chars[(idx + 2)..<close]), flags: nextFlags, into: &runs)
                    idx = close + 2
                    continue
                }
            }

            // Strike ~~
            if ch == "~", idx + 1 < count, chars[idx + 1] == "~" {
                if let close = find("~~", from: idx + 2), close > idx + 2 {
                    flushBuffer()
                    var nextFlags = flags
                    nextFlags.strike = true
                    appendInlineSegment(String(chars[(idx + 2)..<close]), flags: nextFlags, into: &runs)
                    idx = close + 2
                    continue
                }
            }

            // Single emphasis * / _
            if (ch == "*" || ch == "_"), !(idx + 1 < count && chars[idx + 1] == ch) {
                let snakeStart = ch == "_" && idx > 0 && (chars[idx - 1].isLetter || chars[idx - 1].isNumber)
                if !snakeStart, let close = findSingleClose(ch, from: idx + 1), close > idx + 1 {
                    let snakeEnd = ch == "_" && close + 1 < count && (chars[close + 1].isLetter || chars[close + 1].isNumber)
                    if !snakeEnd {
                        flushBuffer()
                        var nextFlags = flags
                        nextFlags.italic = true
                        appendInlineSegment(String(chars[(idx + 1)..<close]), flags: nextFlags, into: &runs)
                        idx = close + 1
                        continue
                    }
                }
            }

            buffer.append(ch)
            idx += 1
        }
        flushBuffer()
    }

    static func normalizeRuns(_ runs: [RichInlineRun]) -> [RichInlineRun] {
        var merged: [RichInlineRun] = []
        for run in runs {
            if run.text.isEmpty { continue }
            if var last = merged.last,
               last.flags == run.flags,
               !last.flags.inlineMath,
               last.flags.wikiTarget.isEmpty,
               last.flags.linkURL.isEmpty {
                last.text += run.text
                merged[merged.count - 1] = last
            } else {
                merged.append(run)
            }
        }
        return merged
    }

    static func attributedString(fromInlineMarkdown markdown: String,
                                 flavor: RichTextBlockFlavor,
                                 fontSize: CGFloat,
                                 lineHeight: CGFloat,
                                 design: EditorFontDesign,
                                 palette: ThemePalette) -> NSAttributedString {
        let runs = parseInlineRuns(markdown)
        let result = NSMutableAttributedString()
        for run in runs {
            let attrs = attributes(for: run.flags, flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette)
            result.append(NSAttributedString(string: run.text, attributes: attrs))
        }
        return result
    }

    static func baseAttributes(flavor: RichTextBlockFlavor,
                               fontSize: CGFloat,
                               lineHeight: CGFloat,
                               design: EditorFontDesign,
                               palette: ThemePalette) -> [NSAttributedString.Key: Any] {
        attributes(for: RichInlineFlags(), flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette)
    }

    static func attributes(for flags: RichInlineFlags,
                           flavor: RichTextBlockFlavor,
                           fontSize: CGFloat,
                           lineHeight: CGFloat,
                           design: EditorFontDesign,
                           palette: ThemePalette) -> [NSAttributedString.Key: Any] {
        let resolvedSize: CGFloat
        let baseBold: Bool
        let isMuted: Bool
        let isTodoStruck: Bool

        switch flavor {
        case .heading(let level):
            let sizes: [CGFloat] = [30, 23, 18.5, 16, 15, 14]
            let scale = fontSize / 16.0
            resolvedSize = sizes[min(max(level - 1, 0), sizes.count - 1)] * max(0.8, scale)
            baseBold = true
            isMuted = false
            isTodoStruck = false
        case .quote:
            resolvedSize = max(13, fontSize - 2)
            baseBold = false
            isMuted = true
            isTodoStruck = false
        case .listItem(let struck):
            resolvedSize = fontSize
            baseBold = false
            isMuted = struck
            isTodoStruck = struck
        case .paragraph, .rawSource:
            resolvedSize = fontSize
            baseBold = false
            isMuted = false
            isTodoStruck = false
        }

        let effectiveBold = baseBold || flags.bold
        var font: NSFont
        if flags.inlineCode {
            font = NSFont.monospacedSystemFont(ofSize: max(11, resolvedSize - 1.5), weight: effectiveBold ? .semibold : .regular)
        } else if flags.inlineMath {
            if let desc = NSFont.systemFont(ofSize: resolvedSize + 0.5).fontDescriptor.withDesign(.serif),
               let serif = NSFont(descriptor: desc, size: resolvedSize + 0.5) {
                font = serif
            } else {
                font = MarkdownEditorStyling.font(size: resolvedSize, design: design)
            }
        } else {
            font = MarkdownEditorStyling.font(size: resolvedSize, design: design)
            if effectiveBold {
                font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            }
        }
        if flags.italic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }

        let style = NSMutableParagraphStyle()
        style.lineSpacing = max(3, resolvedSize * (lineHeight - 1.25))
        style.paragraphSpacing = resolvedSize * 0.35
        style.lineBreakMode = .byWordWrapping

        let isLink = !flags.linkURL.isEmpty || !flags.wikiTarget.isEmpty
        let fgColor: NSColor
        if isLink || flags.inlineMath {
            fgColor = NSColor(palette.brandInk)
        } else if isMuted {
            fgColor = NSColor(palette.textSecondary)
        } else {
            fgColor = NSColor(palette.textPrimary)
        }

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fgColor,
            .paragraphStyle: style,
            .lexiBold: flags.bold,
            .lexiItalic: flags.italic,
            .lexiStrike: flags.strike,
            .lexiHighlight: flags.highlight,
            .lexiInlineCode: flags.inlineCode,
            .lexiInlineMath: flags.inlineMath
        ]

        if !flags.highlightColor.isEmpty {
            attrs[.lexiHighlightColor] = flags.highlightColor
        }
        if !flags.linkURL.isEmpty {
            attrs[.lexiLinkURL] = flags.linkURL
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attrs[.underlineColor] = NSColor(palette.brand).withAlphaComponent(0.45)
        }
        if !flags.wikiTarget.isEmpty {
            attrs[.lexiWikiTarget] = flags.wikiTarget
            attrs[.lexiWikiExplicitAlias] = flags.wikiExplicitAlias
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attrs[.underlineColor] = NSColor(palette.brand).withAlphaComponent(0.35)
        }
        if flags.strike || isTodoStruck {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if flags.highlight {
            attrs[.backgroundColor] = NSColor(palette.brandSoft)
        } else if flags.inlineCode {
            attrs[.backgroundColor] = NSColor(palette.softSurface)
        } else if flags.inlineMath {
            attrs[.backgroundColor] = NSColor(palette.brandSoft).withAlphaComponent(0.55)
        }
        return attrs
    }

    // MARK: Attributed -> Markdown serialization

    static func inlineMarkdown(from attributed: NSAttributedString) -> String {
        let runs = runsFromAttributed(attributed)
        return serializeInlineRuns(runs)
    }

    static func runsFromAttributed(_ attributed: NSAttributedString) -> [RichInlineRun] {
        let length = attributed.length
        guard length > 0 else { return [] }
        let ns = attributed.string as NSString
        var runs: [RichInlineRun] = []
        var location = 0
        while location < length {
            var effectiveRange = NSRange(location: 0, length: 0)
            let attrs = attributed.attributes(at: location, effectiveRange: &effectiveRange)
            let clampedLoc = max(location, effectiveRange.location)
            let clampedEnd = min(length, NSMaxRange(effectiveRange))
            let slice = ns.substring(with: NSRange(location: clampedLoc, length: max(0, clampedEnd - clampedLoc)))
            if !slice.isEmpty {
                runs.append(RichInlineRun(text: slice, flags: RichInlineFlags.from(attributes: attrs)))
            }
            location = max(location + 1, clampedEnd)
        }
        return normalizeRuns(runs)
    }

    static func serializeInlineRuns(_ runs: [RichInlineRun]) -> String {
        let normalized = normalizeRuns(runs)
        guard !normalized.isEmpty else { return "" }
        var out = ""
        var openStrike = false
        var openHighlight = false
        var openHighlightColor = ""
        var openBold = false
        var openItalic = false

        func closeAll() {
            if openItalic { out += "*"; openItalic = false }
            if openBold { out += "**"; openBold = false }
            if openHighlight {
                out += openHighlightColor.isEmpty ? "==" : "</mark>"
                openHighlight = false
                openHighlightColor = ""
            }
            if openStrike { out += "~~"; openStrike = false }
        }

        for run in normalized {
            let f = run.flags
            if f.inlineMath {
                closeAll()
                out += run.text
                continue
            }

            let wantStrike = f.strike
            let wantHighlight = f.highlight
            let wantHighlightColor = wantHighlight ? f.highlightColor : ""
            let wantBold = f.bold
            let wantItalic = f.italic

            if wantStrike != openStrike && openStrike {
                closeAll()
            } else if (wantHighlight != openHighlight || (wantHighlight && wantHighlightColor != openHighlightColor)) && openHighlight {
                if openItalic { out += "*"; openItalic = false }
                if openBold { out += "**"; openBold = false }
                out += openHighlightColor.isEmpty ? "==" : "</mark>"
                openHighlight = false
                openHighlightColor = ""
            } else if wantBold != openBold && openBold {
                if openItalic { out += "*"; openItalic = false }
                out += "**"
                openBold = false
            } else if wantItalic != openItalic && openItalic {
                out += "*"
                openItalic = false
            }

            if wantStrike && !openStrike { out += "~~"; openStrike = true }
            if wantHighlight && !openHighlight {
                out += wantHighlightColor.isEmpty ? "==" : "<mark data-color=\"\(wantHighlightColor)\">"
                openHighlight = true
                openHighlightColor = wantHighlightColor
            }
            if wantBold && !openBold { out += "**"; openBold = true }
            if wantItalic && !openItalic { out += "*"; openItalic = true }

            if !f.wikiTarget.isEmpty {
                if !f.wikiExplicitAlias || run.text == f.wikiTarget {
                    out += "[[\(run.text)]]"
                } else {
                    out += "[[\(f.wikiTarget)|\(run.text)]]"
                }
            } else if !f.linkURL.isEmpty {
                out += "[\(run.text)](\(f.linkURL))"
            } else if f.inlineCode {
                let tickCount = run.text.contains("`") ? 2 : 1
                let ticks = String(repeating: "`", count: tickCount)
                let pad = tickCount > 1 && (run.text.hasPrefix("`") || run.text.hasSuffix("`")) ? " " : ""
                out += "\(ticks)\(pad)\(run.text)\(pad)\(ticks)"
            } else {
                out += run.text
            }
        }
        closeAll()
        return out
    }

    // MARK: Rich formatting mutations on NSTextView

    static func selectionState(in textView: NSTextView) -> RichToolbarSelectionState {
        guard let storage = textView.textStorage else { return RichToolbarSelectionState() }
        let sel = textView.selectedRange()
        if sel.length > 0 && sel.location < storage.length {
            let safeLen = min(sel.length, storage.length - sel.location)
            let slice = storage.attributedSubstring(from: NSRange(location: sel.location, length: safeLen))
            let runs = runsFromAttributed(slice)
            guard !runs.isEmpty else { return RichToolbarSelectionState() }
            return RichToolbarSelectionState(
                bold: runs.allSatisfy { $0.flags.bold },
                italic: runs.allSatisfy { $0.flags.italic },
                strike: runs.allSatisfy { $0.flags.strike },
                highlight: runs.allSatisfy { $0.flags.highlight },
                inlineCode: runs.allSatisfy { $0.flags.inlineCode }
            )
        }
        let attrs: [NSAttributedString.Key: Any]
        if sel.location > 0 && sel.location <= storage.length && textView.typingAttributes.isEmpty {
            attrs = storage.attributes(at: sel.location - 1, effectiveRange: nil)
        } else {
            attrs = textView.typingAttributes
        }
        let f = RichInlineFlags.from(attributes: attrs)
        return RichToolbarSelectionState(bold: f.bold, italic: f.italic, strike: f.strike, highlight: f.highlight, inlineCode: f.inlineCode)
    }

    static func sanitizeTypingAttributesAtCaret(in textView: NSTextView,
                                                flavor: RichTextBlockFlavor,
                                                fontSize: CGFloat,
                                                lineHeight: CGFloat,
                                                design: EditorFontDesign,
                                                palette: ThemePalette) {
        guard let storage = textView.textStorage else { return }
        let sel = textView.selectedRange()
        guard sel.length == 0 else { return }
        if storage.length == 0 || sel.location == 0 {
            textView.typingAttributes = baseAttributes(flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette)
            return
        }
        let prevLoc = min(sel.location - 1, storage.length - 1)
        var flags = RichInlineFlags.from(attributes: storage.attributes(at: prevLoc, effectiveRange: nil))
        let atEndOfLinkOrCode: Bool = {
            let hasBoundaryFormat = flags.inlineCode || flags.inlineMath || !flags.linkURL.isEmpty || !flags.wikiTarget.isEmpty
            guard hasBoundaryFormat else { return false }
            if sel.location >= storage.length { return true }
            let nextFlags = RichInlineFlags.from(attributes: storage.attributes(at: sel.location, effectiveRange: nil))
            return nextFlags.linkURL != flags.linkURL ||
                nextFlags.wikiTarget != flags.wikiTarget ||
                nextFlags.inlineCode != flags.inlineCode ||
                nextFlags.inlineMath != flags.inlineMath
        }()
        if atEndOfLinkOrCode {
            flags.inlineCode = false
            flags.inlineMath = false
            flags.linkURL = ""
            flags.wikiTarget = ""
            flags.wikiExplicitAlias = false
        }
        textView.typingAttributes = attributes(for: flags, flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette)
    }

    @discardableResult
    static func applyInlineCommand(_ command: EditorCommand,
                                   to textView: NSTextView,
                                   flavor: RichTextBlockFlavor,
                                   fontSize: CGFloat,
                                   lineHeight: CGFloat,
                                   design: EditorFontDesign,
                                   palette: ThemePalette) -> Bool {
        guard let storage = textView.textStorage else { return false }
        let sel = textView.selectedRange()
        let length = storage.length

        if command == .link || command == .embed {
            let safeLoc = max(0, min(sel.location, length))
            let safeLen = max(0, min(sel.length, length - safeLoc))
            let safeRange = NSRange(location: safeLoc, length: safeLen)
            let title = safeLen > 0 ? (storage.string as NSString).substring(with: safeRange) : "笔记标题"
            var flags = RichInlineFlags()
            flags.wikiTarget = title
            flags.wikiExplicitAlias = false
            let attr = NSAttributedString(string: title,
                                          attributes: attributes(for: flags, flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette))
            if textView.shouldChangeText(in: safeRange, replacementString: title) {
                storage.replaceCharacters(in: safeRange, with: attr)
                textView.didChangeText()
                textView.setSelectedRange(NSRange(location: safeLoc, length: (title as NSString).length))
                return true
            }
            return false
        }

        let supported: Set<EditorCommand> = [.bold, .italic, .strike, .highlight, .inlineCode, .clearFormat]
        guard supported.contains(command) else { return false }

        if sel.length == 0 {
            let placeholder: String
            switch command {
            case .bold: placeholder = "粗体内容"
            case .italic: placeholder = "强调内容"
            case .strike: placeholder = "待修订内容"
            case .highlight: placeholder = "重点内容"
            case .inlineCode: placeholder = "code"
            case .clearFormat:
                textView.typingAttributes = baseAttributes(flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette)
                return true
            default:
                return false
            }
            var flags = RichInlineFlags.from(attributes: textView.typingAttributes)
            switch command {
            case .bold: flags.bold = true
            case .italic: flags.italic = true
            case .strike: flags.strike = true
            case .highlight: flags.highlight = true
            case .inlineCode: flags.inlineCode = true
            default: break
            }
            let safeLoc = max(0, min(sel.location, length))
            let insertRange = NSRange(location: safeLoc, length: 0)
            let attr = NSAttributedString(string: placeholder,
                                          attributes: attributes(for: flags, flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette))
            if textView.shouldChangeText(in: insertRange, replacementString: placeholder) {
                storage.replaceCharacters(in: insertRange, with: attr)
                textView.didChangeText()
                textView.setSelectedRange(NSRange(location: safeLoc, length: (placeholder as NSString).length))
                return true
            }
            return false
        }

        let safeLoc = max(0, min(sel.location, length))
        let safeLen = max(0, min(sel.length, length - safeLoc))
        let safeRange = NSRange(location: safeLoc, length: safeLen)
        let slice = storage.attributedSubstring(from: safeRange)
        let runs = runsFromAttributed(slice)

        let toggledValue: Bool = {
            switch command {
            case .bold: return !runs.allSatisfy { $0.flags.bold }
            case .italic: return !runs.allSatisfy { $0.flags.italic }
            case .strike: return !runs.allSatisfy { $0.flags.strike }
            case .highlight: return !runs.allSatisfy { $0.flags.highlight }
            case .inlineCode: return !runs.allSatisfy { $0.flags.inlineCode }
            case .clearFormat: return false
            default: return false
            }
        }()

        let updatedAttr = NSMutableAttributedString()
        for run in runs {
            var nextFlags = run.flags
            switch command {
            case .bold: nextFlags.bold = toggledValue
            case .italic: nextFlags.italic = toggledValue
            case .strike: nextFlags.strike = toggledValue
            case .highlight: nextFlags.highlight = toggledValue; nextFlags.highlightColor = ""
            case .inlineCode: nextFlags.inlineCode = toggledValue
            case .clearFormat:
                nextFlags.bold = false
                nextFlags.italic = false
                nextFlags.strike = false
                nextFlags.highlight = false
                nextFlags.highlightColor = ""
                nextFlags.inlineCode = false
            default: break
            }
            let attrs = attributes(for: nextFlags, flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette)
            updatedAttr.append(NSAttributedString(string: run.text, attributes: attrs))
        }

        if textView.shouldChangeText(in: safeRange, replacementString: updatedAttr.string) {
            storage.replaceCharacters(in: safeRange, with: updatedAttr)
            textView.didChangeText()
            textView.setSelectedRange(safeRange)
            return true
        }
        return false
    }

    // MARK: Live shorthand detection

    static func detectBlockShorthand(in rawPlain: String) -> RichBlockDraft? {
        if let heading = matchHeading(rawPlain) {
            return .heading(level: heading.level, markdown: heading.text)
        }
        let ns = rawPlain as NSString
        if let regex = try? NSRegularExpression(pattern: "^(\\s*)([-*+]) \\[([ xX])\\] ([\\s\\S]*)$"),
           let match = regex.firstMatch(in: rawPlain, range: NSRange(location: 0, length: ns.length)) {
            let indent = ns.substring(with: match.range(at: 1))
            let checked = ns.substring(with: match.range(at: 3)).lowercased() == "x"
            let body = ns.substring(with: match.range(at: 4))
            return .list(items: [RichListItemDraft(depth: min(4, indent.count / 2), marker: .todo(checked: checked), markdown: body)])
        }
        if let regex = try? NSRegularExpression(pattern: "^(\\s*)(\\d{1,9})[.)] ([\\s\\S]*)$"),
           let match = regex.firstMatch(in: rawPlain, range: NSRange(location: 0, length: ns.length)) {
            let indent = ns.substring(with: match.range(at: 1))
            let num = Int(ns.substring(with: match.range(at: 2))) ?? 1
            let body = ns.substring(with: match.range(at: 3))
            return .list(items: [RichListItemDraft(depth: min(4, indent.count / 2), marker: .ordered(num), markdown: body)])
        }
        if let regex = try? NSRegularExpression(pattern: "^(\\s*)([-*+]) ([\\s\\S]*)$"),
           let match = regex.firstMatch(in: rawPlain, range: NSRange(location: 0, length: ns.length)) {
            let indent = ns.substring(with: match.range(at: 1))
            let body = ns.substring(with: match.range(at: 3))
            return .list(items: [RichListItemDraft(depth: min(4, indent.count / 2), marker: .bullet, markdown: body)])
        }
        if rawPlain.hasPrefix("> ") {
            return .quote(callout: nil, bodyMarkdown: String(rawPlain.dropFirst(2)))
        }
        return nil
    }

    @discardableResult
    static func applyInlineShorthandIfMatched(in textView: NSTextView,
                                              flavor: RichTextBlockFlavor,
                                              fontSize: CGFloat,
                                              lineHeight: CGFloat,
                                              design: EditorFontDesign,
                                              palette: ThemePalette) -> Bool {
        guard !textView.isComposingIME, let storage = textView.textStorage else { return false }
        let sel = textView.selectedRange()
        guard sel.length == 0, sel.location > 2, sel.location <= storage.length else { return false }

        let ns = storage.string as NSString
        let prefix = ns.substring(to: sel.location)
        let patterns: [(String, (inout RichInlineFlags) -> Void)] = [
            ("\\*\\*([^*\n]+)\\*\\*$", { $0.bold = true }),
            ("~~([^~\n]+)~~$", { $0.strike = true }),
            ("==([^=\n]+)==$", { $0.highlight = true }),
            ("`([^`\n]+)`$", { $0.inlineCode = true }),
            ("(?:^|[^*])(\\*([^*\n]+)\\*)$", { $0.italic = true })
        ]

        for (index, (pattern, applyFlag)) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)) else {
                continue
            }
            let fullRange = index == 4 ? match.range(at: 1) : match.range(at: 0)
            let innerRange = index == 4 ? match.range(at: 2) : match.range(at: 1)
            guard fullRange.location != NSNotFound, innerRange.location != NSNotFound else { continue }

            // Ignore if inside an existing inline code / math / link span.
            let existingFlags = RichInlineFlags.from(attributes: storage.attributes(at: fullRange.location, effectiveRange: nil))
            if existingFlags.inlineCode || existingFlags.inlineMath || !existingFlags.linkURL.isEmpty || !existingFlags.wikiTarget.isEmpty {
                continue
            }

            let innerText = (prefix as NSString).substring(with: innerRange)
            var nextFlags = existingFlags
            applyFlag(&nextFlags)
            let replacement = NSAttributedString(
                string: innerText,
                attributes: attributes(for: nextFlags, flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette)
            )
            if textView.shouldChangeText(in: fullRange, replacementString: innerText) {
                storage.replaceCharacters(in: fullRange, with: replacement)
                textView.didChangeText()
                let newCaret = fullRange.location + (innerText as NSString).length
                textView.setSelectedRange(NSRange(location: newCaret, length: 0))
                textView.typingAttributes = baseAttributes(flavor: flavor, fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette)
                return true
            }
        }
        return false
    }

    // MARK: UTF-16 Offset Mapping

    static func plainToMarkdownOffsetMap(rawBlock: String) -> [Int] {
        let draft = parseBlock(rawBlock)
        let prefixLen = blockPrefixLengthUTF16(for: rawBlock)
        switch draft {
        case .paragraph(let markdown), .heading(_, let markdown), .quote(_, let markdown):
            let isQuote = {
                if case .quote = draft { return true }
                return false
            }()
            let runs = parseInlineRuns(markdown)
            var map: [Int] = []
            var mdOffset = prefixLen
            var openStrike = false
            var openHighlight = false
            var openHighlightColor = ""
            var openBold = false
            var openItalic = false

            func advanceCloseAll() {
                if openItalic { mdOffset += 1; openItalic = false }
                if openBold { mdOffset += 2; openBold = false }
                if openHighlight {
                    mdOffset += openHighlightColor.isEmpty ? 2 : 7
                    openHighlight = false
                    openHighlightColor = ""
                }
                if openStrike { mdOffset += 2; openStrike = false }
            }

            let fullPlain = runs.map(\.text).joined() as NSString

            for run in runs {
                let f = run.flags
                let u16 = run.text as NSString
                if f.inlineMath {
                    advanceCloseAll()
                    for i in 0..<u16.length {
                        map.append(mdOffset + i)
                    }
                    mdOffset += u16.length
                    continue
                }

                let wantStrike = f.strike
                let wantHighlight = f.highlight
                let wantHighlightColor = wantHighlight ? f.highlightColor : ""
                let wantBold = f.bold
                let wantItalic = f.italic

                if wantStrike != openStrike && openStrike {
                    advanceCloseAll()
                } else if (wantHighlight != openHighlight || (wantHighlight && wantHighlightColor != openHighlightColor)) && openHighlight {
                    if openItalic { mdOffset += 1; openItalic = false }
                    if openBold { mdOffset += 2; openBold = false }
                    mdOffset += openHighlightColor.isEmpty ? 2 : 7
                    openHighlight = false
                    openHighlightColor = ""
                } else if wantBold != openBold && openBold {
                    if openItalic { mdOffset += 1; openItalic = false }
                    mdOffset += 2
                    openBold = false
                } else if wantItalic != openItalic && openItalic {
                    mdOffset += 1
                    openItalic = false
                }

                if wantStrike && !openStrike { mdOffset += 2; openStrike = true }
                if wantHighlight && !openHighlight {
                    mdOffset += wantHighlightColor.isEmpty ? 2 : ("<mark data-color=\"\(wantHighlightColor)\">" as NSString).length
                    openHighlight = true
                    openHighlightColor = wantHighlightColor
                }
                if wantBold && !openBold { mdOffset += 2; openBold = true }
                if wantItalic && !openItalic { mdOffset += 1; openItalic = true }

                if !f.wikiTarget.isEmpty {
                    mdOffset += 2
                    if f.wikiExplicitAlias && run.text != f.wikiTarget {
                        mdOffset += (f.wikiTarget as NSString).length + 1
                    }
                    for i in 0..<u16.length { map.append(mdOffset + i) }
                    mdOffset += u16.length + 2
                } else if !f.linkURL.isEmpty {
                    mdOffset += 1
                    for i in 0..<u16.length { map.append(mdOffset + i) }
                    mdOffset += u16.length + 2 + (f.linkURL as NSString).length + 1
                } else if f.inlineCode {
                    let tickCount = run.text.contains("`") ? 2 : 1
                    let pad = tickCount > 1 && (run.text.hasPrefix("`") || run.text.hasSuffix("`")) ? 1 : 0
                    mdOffset += tickCount + pad
                    for i in 0..<u16.length { map.append(mdOffset + i) }
                    mdOffset += u16.length + pad + tickCount
                } else {
                    for i in 0..<u16.length {
                        let globalIdx = map.count
                        map.append(mdOffset)
                        if isQuote && u16.character(at: i) == 10 {
                            let nextIsNewline = globalIdx + 1 < fullPlain.length && fullPlain.character(at: globalIdx + 1) == 10
                            mdOffset += 2 + (nextIsNewline || globalIdx + 1 >= fullPlain.length ? 0 : 1)
                        } else {
                            mdOffset += 1
                        }
                    }
                }
            }
            advanceCloseAll()
            map.append(mdOffset)
            return map
        default:
            return [0]
        }
    }

    static func markdownOffset(forRichOffset richOffset: Int, in rawBlock: String) -> Int {
        let map = plainToMarkdownOffsetMap(rawBlock: rawBlock)
        guard !map.isEmpty else { return 0 }
        let idx = max(0, min(map.count - 1, richOffset))
        return map[idx]
    }

    static func richOffset(forMarkdownOffset mdOffset: Int, in rawBlock: String) -> Int {
        let map = plainToMarkdownOffsetMap(rawBlock: rawBlock)
        guard !map.isEmpty else { return 0 }
        let target = max(0, mdOffset)
        for (idx, val) in map.enumerated() where val >= target {
            return idx
        }
        return map.count - 1
    }

    // MARK: Table mutations

    enum TableMutation {
        case updateCell(row: Int, column: Int, text: String)
        case addRow(after: Int)
        case deleteRow(at: Int)
        case addColumn(after: Int)
        case deleteColumn(at: Int)
        case align(column: Int, alignment: TableColumnAlignment)
    }

    static func mutateTable(headers: [String],
                            alignments: [TableColumnAlignment],
                            rows: [[String]],
                            mutation: TableMutation) -> (headers: [String], alignments: [TableColumnAlignment], rows: [[String]]) {
        var nextHeaders = headers.isEmpty ? ["列 1", "列 2"] : headers
        let colCount = nextHeaders.count
        var nextAligns = alignments
        while nextAligns.count < colCount { nextAligns.append(.left) }
        nextAligns = Array(nextAligns.prefix(colCount))
        var nextRows = rows.map { row -> [String] in
            var copy = row
            while copy.count < colCount { copy.append("") }
            return Array(copy.prefix(colCount))
        }

        switch mutation {
        case .updateCell(let row, let col, let text):
            guard col >= 0 && col < colCount else { break }
            if row == 0 {
                nextHeaders[col] = text
            } else if row - 1 >= 0 && row - 1 < nextRows.count {
                nextRows[row - 1][col] = text
            }
        case .addRow(let after):
            let emptyRow = [String](repeating: "", count: colCount)
            let bodyIndex = max(0, min(nextRows.count, after))
            nextRows.insert(emptyRow, at: bodyIndex)
        case .deleteRow(let at):
            let bodyIndex = at - 1
            if bodyIndex >= 0 && bodyIndex < nextRows.count {
                nextRows.remove(at: bodyIndex)
            }
        case .addColumn(let after):
            let insertCol = max(0, min(colCount, after + 1))
            nextHeaders.insert("列 \(colCount + 1)", at: insertCol)
            nextAligns.insert(.left, at: insertCol)
            for idx in nextRows.indices {
                nextRows[idx].insert("", at: insertCol)
            }
        case .deleteColumn(let at):
            guard colCount > 1, at >= 0, at < colCount else { break }
            nextHeaders.remove(at: at)
            nextAligns.remove(at: at)
            for idx in nextRows.indices {
                nextRows[idx].remove(at: at)
            }
        case .align(let col, let alignment):
            if col >= 0 && col < colCount {
                nextAligns[col] = alignment
            }
        }
        return (nextHeaders, nextAligns, nextRows)
    }

    // MARK: Private helpers

    private static func matchHeading(_ line: String) -> (level: Int, text: String)? {
        let trimmedLeading = line.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmedLeading.hasPrefix("#") else { return nil }
        var level = 0
        for ch in trimmedLeading {
            if ch == "#" { level += 1 } else { break }
        }
        guard level >= 1, level <= 6 else { return nil }
        let rest = trimmedLeading.dropFirst(level)
        guard rest.hasPrefix(" ") || rest.hasPrefix("\t") else { return nil }
        return (level, String(rest.dropFirst()))
    }

    private static func isDividerLine(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" } || stripped.allSatisfy { $0 == "*" } || stripped.allSatisfy { $0 == "_" }
    }

    private static func isTableDividerLine(_ line: String) -> Bool {
        let cells = splitTableRow(line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let t = cell.trimmingCharacters(in: .whitespaces)
            guard t.contains("-") else { return false }
            let core = t.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return core.count >= 3 && core.allSatisfy { $0 == "-" }
        }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var raw = line.trimmingCharacters(in: .whitespaces)
        if raw.hasPrefix("|") { raw.removeFirst() }
        if raw.hasSuffix("|") && !raw.hasSuffix("\\|") { raw.removeLast() }
        let chars = Array(raw)
        var cells: [String] = []
        var cell = ""
        var inCode = false
        var idx = 0
        while idx < chars.count {
            let ch = chars[idx]
            if ch == "\\" && idx + 1 < chars.count && chars[idx + 1] == "|" {
                cell.append("|")
                idx += 2
                continue
            }
            if ch == "`" {
                inCode.toggle()
                cell.append(ch)
            } else if ch == "|" && !inCode {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(ch)
            }
            idx += 1
        }
        cells.append(cell.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func escapeTableCell(_ text: String) -> String {
        let chars = Array(text)
        var out = ""
        var inCode = false
        var idx = 0
        while idx < chars.count {
            let ch = chars[idx]
            if ch == "\\" && idx + 1 < chars.count && chars[idx + 1] == "|" {
                out.append("\\|")
                idx += 2
                continue
            }
            if ch == "`" {
                inCode.toggle()
                out.append(ch)
            } else if ch == "|" && !inCode {
                out.append("\\|")
            } else if ch == "\n" || ch == "\r" {
                out.append(" ")
            } else {
                out.append(ch)
            }
            idx += 1
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static func matchImageLine(_ trimmed: String) -> (alt: String, source: String)? {
        guard trimmed.hasPrefix("!["), let close = trimmed.range(of: "]("), trimmed.hasSuffix(")") else { return nil }
        let alt = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<close.lowerBound])
        let source = String(trimmed[close.upperBound..<trimmed.index(before: trimmed.endIndex)])
        return (alt, source)
    }

    private static func isListLine(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if let first = trimmed.first, ["-", "*", "+"].contains(first) {
            return trimmed.dropFirst().hasPrefix(" ")
        }
        if let dot = trimmed.firstIndex(of: ".") {
            let prefix = trimmed[..<dot]
            return !prefix.isEmpty && prefix.allSatisfy(\.isNumber) && trimmed[trimmed.index(after: dot)...].hasPrefix(" ")
        }
        return false
    }

    private static func parseListItems(_ lines: [String]) -> [RichListItemDraft] {
        var items: [RichListItemDraft] = []
        for raw in lines {
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.count
            let depth = min(4, indent / 2)
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") || trimmed.hasPrefix("+ [ ] ") {
                items.append(RichListItemDraft(depth: depth, marker: .todo(checked: false), markdown: String(trimmed.dropFirst(6))))
            } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") ||
                        trimmed.hasPrefix("* [x] ") || trimmed.hasPrefix("* [X] ") ||
                        trimmed.hasPrefix("+ [x] ") || trimmed.hasPrefix("+ [X] ") {
                items.append(RichListItemDraft(depth: depth, marker: .todo(checked: true), markdown: String(trimmed.dropFirst(6))))
            } else if let dot = trimmed.firstIndex(of: "."), trimmed[..<dot].allSatisfy(\.isNumber),
                      let num = Int(trimmed[..<dot]) {
                let body = String(trimmed[trimmed.index(after: dot)...].drop(while: { $0 == " " }))
                items.append(RichListItemDraft(depth: depth, marker: .ordered(num), markdown: body))
            } else if let first = trimmed.first, ["-", "*", "+"].contains(first) {
                let body = String(trimmed.dropFirst().drop(while: { $0 == " " }))
                items.append(RichListItemDraft(depth: depth, marker: .bullet, markdown: body))
            }
        }
        return items
    }

    private static func parseCodeFence(_ raw: String) -> CodeFenceDraft {
        let newline = raw.contains("\r\n") ? "\r\n" : "\n"
        let lines = raw.components(separatedBy: newline)
        let header = lines.first ?? "```"
        let leading = String(header.prefix(while: { $0 == " " || $0 == "\t" }))
        let afterLeading = String(header.dropFirst(leading.count))
        let markerChar: Character = afterLeading.first == "~" ? "~" : "`"
        let markerCount = max(3, afterLeading.prefix(while: { $0 == markerChar }).count)
        let marker = String(repeating: markerChar, count: markerCount)
        let info = String(afterLeading.dropFirst(markerCount)).trimmingCharacters(in: .whitespaces)
        var language = info
        var extra = ""
        if let spaceIdx = info.firstIndex(where: \.isWhitespace) {
            language = String(info[..<spaceIdx])
            extra = String(info[spaceIdx...])
        }
        let lastLine = lines.count > 1 ? lines.last ?? "" : ""
        let trimmedLast = lastLine.trimmingCharacters(in: .whitespaces)
        let closed = lines.count > 1 && trimmedLast.count >= markerCount && trimmedLast.allSatisfy { $0 == markerChar }
        let bodyLines = Array(lines.dropFirst().dropLast(closed ? 1 : 0))
        return CodeFenceDraft(marker: leading + marker,
                              language: language,
                              extra: extra,
                              body: bodyLines.joined(separator: newline),
                              closed: closed,
                              newline: newline)
    }

    private static func serializeCodeFence(_ fence: CodeFenceDraft) -> String {
        let nl = fence.newline
        let markerChar: Character = fence.marker.contains("~") ? "~" : "`"
        let leading = String(fence.marker.prefix(while: { $0 == " " || $0 == "\t" }))
        var minLen = max(3, fence.marker.trimmingCharacters(in: .whitespaces).count)
        for line in fence.body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.allSatisfy({ $0 == markerChar }) && trimmed.count >= minLen {
                minLen = trimmed.count + 1
            }
        }
        let marker = String(repeating: markerChar, count: minLen)
        let header = "\(leading)\(marker)\(fence.language)\(fence.extra)"
        if !fence.closed {
            return "\(header)\(nl)\(fence.body)"
        }
        return "\(header)\(nl)\(fence.body)\(nl)\(marker)"
    }

    private static func parseMathFence(_ raw: String, lines: [String], newline: String) -> MathFenceDraft? {
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces) else { return nil }
        if first.hasPrefix("$$") {
            if lines.count == 1 && first.hasSuffix("$$") && first.count > 4 {
                let inner = String(first.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                return MathFenceDraft(opener: "$$", closer: "$$", body: inner, multiline: false, newline: newline)
            }
            if lines.count >= 2, let last = lines.last?.trimmingCharacters(in: .whitespaces), last.hasSuffix("$$") {
                var bodyLines: [String] = []
                let head = String(first.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !head.isEmpty { bodyLines.append(head) }
                if lines.count > 2 {
                    bodyLines.append(contentsOf: lines[1..<(lines.count - 1)])
                }
                let tail = String(last.dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !tail.isEmpty { bodyLines.append(tail) }
                return MathFenceDraft(opener: "$$", closer: "$$", body: bodyLines.joined(separator: newline), multiline: true, newline: newline)
            }
        }
        if first.hasPrefix("\\[") {
            if lines.count == 1 && first.hasSuffix("\\]") && first.count > 4 {
                let inner = String(first.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                return MathFenceDraft(opener: "\\[", closer: "\\]", body: inner, multiline: false, newline: newline)
            }
            if lines.count >= 2, let last = lines.last?.trimmingCharacters(in: .whitespaces), last.hasSuffix("\\]") {
                var bodyLines: [String] = []
                let head = String(first.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !head.isEmpty { bodyLines.append(head) }
                if lines.count > 2 {
                    bodyLines.append(contentsOf: lines[1..<(lines.count - 1)])
                }
                let tail = String(last.dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !tail.isEmpty { bodyLines.append(tail) }
                return MathFenceDraft(opener: "\\[", closer: "\\]", body: bodyLines.joined(separator: newline), multiline: true, newline: newline)
            }
        }
        if first.hasPrefix("\\begin{"), let close = first.firstIndex(of: "}") {
            let start = first.index(first.startIndex, offsetBy: 7)
            if start < close {
                let env = String(first[start..<close])
                if blockMathEnvironments.contains(env), raw.contains("\\end{\(env)}") {
                    return MathFenceDraft(opener: "env", closer: "", body: raw, multiline: true, newline: newline)
                }
            }
        }
        return nil
    }
}
