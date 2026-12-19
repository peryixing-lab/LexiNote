import Foundation

// MARK: - Live markdown block engine

enum LiveBlockKind: Equatable {
    case heading
    case paragraph
    case list
    case quote
    case code
    case table
    case math
    case image
    case divider

    static func from(_ kind: MDBlock.Kind) -> LiveBlockKind {
        switch kind {
        case .heading: return .heading
        case .paragraph: return .paragraph
        case .list: return .list
        case .quote: return .quote
        case .code: return .code
        case .table: return .table
        case .math: return .math
        case .image: return .image
        case .embed, .footnoteDef: return .paragraph
        case .divider: return .divider
        }
    }

    var label: String {
        switch self {
        case .heading: return "标题"
        case .paragraph: return "段落"
        case .list: return "列表"
        case .quote: return "引用"
        case .code: return "代码块"
        case .table: return "表格"
        case .math: return "数学公式"
        case .image: return "图片"
        case .divider: return "分隔线"
        }
    }
}

struct LiveRange: Equatable {
    var start: Int
    var end: Int
    var kind: LiveBlockKind

    var nsRange: NSRange {
        NSRange(location: start, length: max(0, end - start))
    }
}

enum LiveNewlineAction: Equatable {
    case none
    case advanceNewBlock(insertText: String, trimTrailingNewlineCount: Int)
}

enum LiveMarkdownEngine {
    static func lineOffsets(in content: String) -> [Int] {
        let ns = content as NSString
        let length = ns.length
        var offsets: [Int] = [0]
        offsets.reserveCapacity(64)
        for index in 0..<length {
            if ns.character(at: index) == 10 {
                offsets.append(index + 1)
            }
        }
        return offsets
    }

    static func lineIndex(in content: String, at utf16Offset: Int) -> Int {
        let ns = content as NSString
        let limit = max(0, min(utf16Offset, ns.length))
        var line = 0
        for index in 0..<limit {
            if ns.character(at: index) == 10 {
                line += 1
            }
        }
        return line
    }

    static func utf16Range(in content: String, startLine: Int, endLine: Int) -> NSRange {
        let offsets = lineOffsets(in: content)
        let ns = content as NSString
        guard !offsets.isEmpty else { return NSRange(location: 0, length: 0) }
        let safeStartLine = max(0, min(startLine, offsets.count - 1))
        let safeEndLine = max(safeStartLine, min(endLine, offsets.count - 1))
        let start = offsets[safeStartLine]
        var end = safeEndLine + 1 < offsets.count ? offsets[safeEndLine + 1] : ns.length
        while end > start {
            let ch = ns.character(at: end - 1)
            if ch == 10 || ch == 13 {
                end -= 1
            } else {
                break
            }
        }
        return NSRange(location: start, length: max(0, end - start))
    }

    static func range(in content: String, at utf16Offset: Int) -> LiveRange {
        let ns = content as NSString
        let cursor = max(0, min(utf16Offset, ns.length))
        let blocks = MarkdownParser.parse(content, stripFrontmatter: true)
        for block in blocks {
            let blockRange = utf16Range(in: content, startLine: block.line, endLine: block.endLine)
            if cursor >= blockRange.location && cursor <= NSMaxRange(blockRange) {
                return LiveRange(start: blockRange.location, end: NSMaxRange(blockRange), kind: .from(block.kind))
            }
        }
        let line = lineIndex(in: content, at: cursor)
        let lineRange = utf16Range(in: content, startLine: line, endLine: line)
        return LiveRange(start: lineRange.location, end: NSMaxRange(lineRange), kind: .paragraph)
    }

    static func range(in content: String, forLine line: Int) -> LiveRange {
        let offsets = lineOffsets(in: content)
        guard !offsets.isEmpty else {
            return LiveRange(start: 0, end: 0, kind: .paragraph)
        }
        let safeLine = max(0, min(line, offsets.count - 1))
        return range(in: content, at: offsets[safeLine])
    }

    static func blocks(in content: String, utf16Start: Int, utf16End: Int) -> [MDBlock] {
        let ns = content as NSString
        let start = max(0, min(utf16Start, ns.length))
        let end = max(start, min(utf16End, ns.length))
        guard end > start else { return [] }
        let slice = ns.substring(with: NSRange(location: start, length: end - start))
        let baseLine = lineIndex(in: content, at: start)
        let parsed = MarkdownParser.parse(slice, stripFrontmatter: start == 0)
        return parsed.enumerated().map { idx, block in
            shiftBlock(block, byLineOffset: baseLine, index: idx)
        }
    }

    private static func shiftBlock(_ block: MDBlock, byLineOffset offset: Int, index: Int) -> MDBlock {
        let shiftedLine = block.line + offset
        let shiftedEndLine = block.endLine + offset
        let shiftedKind: MDBlock.Kind
        switch block.kind {
        case .heading(let level, let content, let headingLine):
            shiftedKind = .heading(level: level, content: content, line: headingLine + offset)
        case .list(let items):
            let shiftedItems = items.map { item -> MDListItem in
                if case .todo(let checked, let todoLine) = item.marker {
                    return MDListItem(id: item.id, depth: item.depth, marker: .todo(checked: checked, line: todoLine + offset), content: item.content)
                }
                return item
            }
            shiftedKind = .list(shiftedItems)
        default:
            shiftedKind = block.kind
        }
        return MDBlock(id: "live-\(shiftedLine)-\(index)", kind: shiftedKind, line: shiftedLine, endLine: shiftedEndLine)
    }

    static func shouldHideLeadingHeading(_ first: MDBlock, noteTitle: String, showTitleHeader: Bool) -> Bool {
        guard showTitleHeader else { return false }
        guard case .heading(let level, let content, _) = first.kind, level == 1 else { return false }
        let headingPlain = MarkdownParser.inlinePlain(content).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !headingPlain.isEmpty else { return false }
        let cleanTitle = noteTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, cleanTitle != "无标题笔记" else { return false }
        return headingPlain.caseInsensitiveCompare(cleanTitle) == .orderedSame
            || headingPlain.localizedCaseInsensitiveContains(cleanTitle)
    }

    static func visibleBlocks(_ blocks: [MDBlock],
                              noteTitle: String,
                              showTitleHeader: Bool,
                              isLeadingSlice: Bool) -> [MDBlock] {
        guard isLeadingSlice, let first = blocks.first,
              shouldHideLeadingHeading(first, noteTitle: noteTitle, showTitleHeader: showTitleHeader) else {
            return blocks
        }
        return Array(blocks.dropFirst())
    }

    static func splice(content: String,
                       range: LiveRange,
                       replacement: String) -> (content: String, updatedRange: LiveRange) {
        let ns = content as NSString
        let safeStart = max(0, min(range.start, ns.length))
        let safeLength = max(0, min(range.end - safeStart, ns.length - safeStart))
        let safeRange = NSRange(location: safeStart, length: safeLength)
        let updatedContent = ns.replacingCharacters(in: safeRange, with: replacement)
        let replacementLength = (replacement as NSString).length
        let kind = MarkdownParser.parse(replacement, stripFrontmatter: false).first.map { LiveBlockKind.from($0.kind) } ?? .paragraph
        let updatedRange = LiveRange(start: safeStart, end: safeStart + replacementLength, kind: kind)
        return (updatedContent, updatedRange)
    }

    static func mapOffset(before: String, after: String, offset: Int) -> Int {
        let beforeNS = before as NSString
        let afterNS = after as NSString
        let beforeLen = beforeNS.length
        let afterLen = afterNS.length
        var prefix = 0
        while prefix < beforeLen && prefix < afterLen && beforeNS.character(at: prefix) == afterNS.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < beforeLen - prefix &&
              suffix < afterLen - prefix &&
              beforeNS.character(at: beforeLen - suffix - 1) == afterNS.character(at: afterLen - suffix - 1) {
            suffix += 1
        }
        if offset >= beforeLen - suffix {
            return max(0, min(afterLen, offset + afterLen - beforeLen))
        }
        if offset <= prefix {
            return max(0, min(afterLen, offset))
        }
        return max(0, min(afterLen - suffix, prefix))
    }

    static func previousBlockRange(in content: String,
                                   before activeRange: LiveRange,
                                   noteTitle: String,
                                   showTitleHeader: Bool) -> LiveRange? {
        let parsed = visibleBlocks(MarkdownParser.parse(content, stripFrontmatter: true),
                                   noteTitle: noteTitle,
                                   showTitleHeader: showTitleHeader,
                                   isLeadingSlice: true)
        var candidate: LiveRange?
        for block in parsed {
            let blockRange = utf16Range(in: content, startLine: block.line, endLine: block.endLine)
            if NSMaxRange(blockRange) < activeRange.start {
                candidate = LiveRange(start: blockRange.location, end: NSMaxRange(blockRange), kind: .from(block.kind))
            } else {
                break
            }
        }
        return candidate
    }

    static func nextBlockRange(in content: String, after activeRange: LiveRange) -> LiveRange? {
        let parsed = MarkdownParser.parse(content, stripFrontmatter: true)
        for block in parsed {
            let blockRange = utf16Range(in: content, startLine: block.line, endLine: block.endLine)
            if blockRange.location > activeRange.end {
                return LiveRange(start: blockRange.location, end: NSMaxRange(blockRange), kind: .from(block.kind))
            }
        }
        return nil
    }

    static func appendNewBlock(to content: String) -> (content: String, range: LiveRange) {
        let ns = content as NSString
        if ns.length == 0 {
            return ("", LiveRange(start: 0, end: 0, kind: .paragraph))
        }
        if content.hasSuffix("\n\n") {
            let end = ns.length
            return (content, LiveRange(start: end, end: end, kind: .paragraph))
        }
        let separator = content.hasSuffix("\n") ? "\n" : "\n\n"
        let updated = content + separator
        let end = (updated as NSString).length
        return (updated, LiveRange(start: end, end: end, kind: .paragraph))
    }

    static func mergeWithPreviousBlock(in content: String,
                                       activeRange: LiveRange,
                                       noteTitle: String,
                                       showTitleHeader: Bool) -> (content: String, range: LiveRange, caretInBlock: Int)? {
        guard let prev = previousBlockRange(in: content, before: activeRange, noteTitle: noteTitle, showTitleHeader: showTitleHeader) else {
            return nil
        }
        let ns = content as NSString
        let safePrevStart = max(0, min(prev.start, ns.length))
        let safePrevEnd = max(safePrevStart, min(prev.end, ns.length))
        let safeActiveStart = max(safePrevEnd, min(activeRange.start, ns.length))
        let safeActiveEnd = max(safeActiveStart, min(activeRange.end, ns.length))

        let prevLength = safePrevEnd - safePrevStart
        let currentLength = safeActiveEnd - safeActiveStart

        if currentLength == 0 {
            let removeRange = NSRange(location: safePrevEnd, length: safeActiveStart - safePrevEnd)
            let updated = ns.replacingCharacters(in: removeRange, with: "")
            return (updated, LiveRange(start: safePrevStart, end: safePrevEnd, kind: prev.kind), prevLength)
        }

        switch prev.kind {
        case .paragraph, .heading, .list, .quote:
            let sepRange = NSRange(location: safePrevEnd, length: safeActiveStart - safePrevEnd)
            let updated = ns.replacingCharacters(in: sepRange, with: "")
            let mergedRange = LiveRange(start: safePrevStart, end: safePrevStart + prevLength + currentLength, kind: prev.kind)
            return (updated, mergedRange, prevLength)
        case .code, .math, .table, .image, .divider:
            return (content, LiveRange(start: safePrevStart, end: safePrevEnd, kind: prev.kind), prevLength)
        }
    }

    static func newlineAction(activeSource: String,
                              kind: LiveBlockKind,
                              caretUTF16: Int) -> LiveNewlineAction {
        let normalized = activeSource.replacingOccurrences(of: "\r\n", with: "\n")
        let ns = activeSource as NSString
        guard caretUTF16 == ns.length else { return .none }
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .none }

        switch kind {
        case .heading, .divider:
            return .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0)

        case .code:
            let lines = normalized.components(separatedBy: "\n")
            guard let first = lines.first?.trimmingCharacters(in: .whitespaces),
                  first.hasPrefix("```") || first.hasPrefix("~~~") else {
                return .none
            }
            let markerChar: Character = first.hasPrefix("```") ? "`" : "~"
            let markerCount = first.prefix(while: { $0 == markerChar }).count
            let closingPrefix = String(repeating: markerChar, count: max(3, markerCount))
            if lines.count >= 2,
               lines.dropFirst().contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(closingPrefix) }) {
                return .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0)
            }
            return .none

        case .math:
            let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("$$") {
                if trimmed.hasSuffix("$$") && trimmed.count > 4 {
                    return .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0)
                }
                let lines = normalized.components(separatedBy: "\n")
                if lines.count >= 2,
                   let last = lines.last?.trimmingCharacters(in: .whitespaces),
                   last == "$$" || (last.hasSuffix("$$") && last.count >= 2) {
                    return .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0)
                }
                return .none
            }
            if trimmed.hasPrefix("\\[") {
                if trimmed.hasSuffix("\\]") && trimmed.count > 4 {
                    return .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0)
                }
                let lines = normalized.components(separatedBy: "\n")
                if lines.count >= 2,
                   let last = lines.last?.trimmingCharacters(in: .whitespaces),
                   last == "\\]" || last.hasSuffix("\\]") {
                    return .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0)
                }
                return .none
            }
            if let env = mathEnvironmentName(in: trimmed), trimmed.contains("\\end{\(env)}") {
                return .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0)
            }
            return .none

        case .paragraph, .quote, .table, .list, .image:
            if normalized.hasSuffix("\n") {
                return .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 1)
            }
            return .none
        }
    }

    private static func mathEnvironmentName(in source: String) -> String? {
        guard source.hasPrefix("\\begin{"), let close = source.firstIndex(of: "}") else { return nil }
        let start = source.index(source.startIndex, offsetBy: 7)
        guard start < close else { return nil }
        return String(source[start..<close])
    }
}
