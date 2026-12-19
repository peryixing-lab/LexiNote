import SwiftUI
import AppKit

// MARK: - Live editor session

@MainActor
final class LiveEditorSession: ObservableObject {
    @Published private(set) var activeRange: LiveRange? = nil
    @Published var activeSourceText: String = ""
    @Published private(set) var pendingSelection: NSRange = NSRange(location: 0, length: 0)
    @Published private(set) var focusToken: UUID = UUID()
    @Published private(set) var editorSessionID: UUID = UUID()
    @Published var showRawSource: Bool = false
    @Published var toolbarSelectionState: RichToolbarSelectionState = RichToolbarSelectionState()
    @Published var activeListItemIndex: Int = 0

    var isEditing: Bool { activeRange != nil }
    var isRichTextActiveRange: Bool {
        guard !showRawSource, let activeRange else { return false }
        switch activeRange.kind {
        case .paragraph, .heading, .quote:
            return true
        default:
            return false
        }
    }
    var lastDocumentText: String = ""
    var lastGlobalSelection: NSRange = NSRange(location: 0, length: 0)
    var noteTitle: String = ""
    var showTitleHeader: Bool = true
    var pendingCommand: EditorCommand? = nil
    var pendingInsertText: String? = nil
    weak var controller: EditorController?
    private var isSwitchingBlocks = false

    func bind(controller: EditorController, onContentChange: @escaping (String) -> Void) {
        self.controller = controller
        controller.fullTextProvider = { [weak self] in
            self?.lastDocumentText ?? ""
        }
        controller.globalSelectionProvider = { [weak self] in
            self?.currentGlobalSelection() ?? NSRange(location: 0, length: 0)
        }
        controller.replaceGlobalRangeHandler = { [weak self] range, text in
            self?.replaceGlobalRange(range, with: text, onContentChange: onContentChange)
        }
        controller.replaceAllHandler = { [weak self] text in
            self?.replaceAll(text, onContentChange: onContentChange) ?? false
        }
        EditorController.active = controller
    }

    func currentGlobalSelection() -> NSRange {
        guard let activeRange else { return lastGlobalSelection }
        if let tv = controller?.textView {
            let local = tv.selectedRange()
            if isRichTextActiveRange && controller?.richFormatHandler != nil {
                let richLen = (tv.string as NSString).length
                let safeLoc = max(0, min(local.location, richLen))
                let safeEnd = max(safeLoc, min(NSMaxRange(local), richLen))
                let mdStart = RichMarkdownCodec.markdownOffset(forRichOffset: safeLoc, in: activeSourceText)
                let mdEnd = RichMarkdownCodec.markdownOffset(forRichOffset: safeEnd, in: activeSourceText)
                return NSRange(location: activeRange.start + mdStart, length: max(0, mdEnd - mdStart))
            }
            let maxLen = (activeSourceText as NSString).length
            let loc = max(0, min(local.location, maxLen))
            let len = max(0, min(local.length, maxLen - loc))
            return NSRange(location: activeRange.start + loc, length: len)
        }
        return lastGlobalSelection
    }

    func activateBlock(atLine line: Int, in content: String, caretAtEnd: Bool = true) {
        prepareDocumentForActivation(fallbackContent: content)
        let doc = lastDocumentText
        let resolved = LiveMarkdownEngine.range(in: doc, forLine: line)
        let length = max(0, resolved.end - resolved.start)
        let localSel = NSRange(location: caretAtEnd ? length : 0, length: 0)
        activateResolved(resolved, in: doc, localSelection: localSel)
    }

    func activate(utf16Range: NSRange, in content: String) {
        prepareDocumentForActivation(fallbackContent: content)
        let doc = lastDocumentText
        let ns = doc as NSString
        let safeLoc = max(0, min(utf16Range.location, ns.length))
        let safeEnd = max(safeLoc, min(NSMaxRange(utf16Range), ns.length))
        var resolved = LiveMarkdownEngine.range(in: doc, at: safeLoc)
        if safeEnd > resolved.end {
            let tail = LiveMarkdownEngine.range(in: doc, at: safeEnd)
            resolved.end = max(resolved.end, tail.end)
        }
        let maxLocal = max(0, resolved.end - resolved.start)
        let localLoc = max(0, min(safeLoc - resolved.start, maxLocal))
        let localLen = max(0, min(safeEnd - safeLoc, maxLocal - localLoc))
        activateResolved(resolved, in: doc, localSelection: NSRange(location: localLoc, length: localLen))
    }

    func activateNewParagraphAtEnd(in content: String, onContentChange: @escaping (String) -> Void) {
        prepareDocumentForActivation(fallbackContent: content)
        let doc = lastDocumentText
        if doc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let ns = doc as NSString
            let range = LiveRange(start: 0, end: ns.length, kind: .paragraph)
            activateResolved(range, in: doc, localSelection: NSRange(location: ns.length, length: 0))
            return
        }
        let appended = LiveMarkdownEngine.appendNewBlock(to: doc)
        if appended.content != doc {
            lastDocumentText = appended.content
            onContentChange(appended.content)
        }
        activateResolved(appended.range, in: appended.content, localSelection: NSRange(location: 0, length: 0))
    }

    func beginEditingEmptyIfNeeded(content: String) {
        guard !isEditing,
              content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        lastDocumentText = content
        let length = (content as NSString).length
        let range = LiveRange(start: 0, end: length, kind: .paragraph)
        activateResolved(range, in: content, localSelection: NSRange(location: length, length: 0))
    }

    func updateActiveBlockText(_ newBlockText: String, onContentChange: @escaping (String) -> Void) {
        guard let current = activeRange else { return }
        let spliced = LiveMarkdownEngine.splice(content: lastDocumentText, range: current, replacement: newBlockText)
        lastDocumentText = spliced.content
        activeRange = spliced.updatedRange
        activeSourceText = newBlockText
        if let tv = controller?.textView {
            let local = tv.selectedRange()
            updateLocalSelection(local, isRichOffset: !showRawSource && controller?.richFormatHandler != nil)
        }
        onContentChange(spliced.content)
    }

    func updateLocalSelection(_ local: NSRange, isRichOffset: Bool = false) {
        guard let activeRange else { return }
        let maxLen = max(0, activeRange.end - activeRange.start)
        if isRichOffset && isRichTextActiveRange {
            let mdStart = max(0, min(RichMarkdownCodec.markdownOffset(forRichOffset: local.location, in: activeSourceText), maxLen))
            let mdEnd = max(mdStart, min(RichMarkdownCodec.markdownOffset(forRichOffset: NSMaxRange(local), in: activeSourceText), maxLen))
            lastGlobalSelection = NSRange(location: activeRange.start + mdStart, length: mdEnd - mdStart)
            return
        }
        let safeLoc = max(0, min(local.location, maxLen))
        let safeLen = max(0, min(local.length, maxLen - safeLoc))
        lastGlobalSelection = NSRange(location: activeRange.start + safeLoc, length: safeLen)
    }

    func advanceToNewBlock(insertText: String,
                           trimTrailingNewlineCount: Int,
                           onContentChange: @escaping (String) -> Void) {
        guard let current = activeRange else { return }
        isSwitchingBlocks = true
        defer { isSwitchingBlocks = false }

        var committed = activeSourceText
        if trimTrailingNewlineCount > 0 {
            for _ in 0..<trimTrailingNewlineCount {
                if committed.hasSuffix("\n") {
                    committed.removeLast()
                    if committed.hasSuffix("\r") {
                        committed.removeLast()
                    }
                }
            }
        }
        let spliced = LiveMarkdownEngine.splice(content: lastDocumentText, range: current, replacement: committed)
        let insertLocation = spliced.updatedRange.end
        let ns = spliced.content as NSString
        let updated = ns.replacingCharacters(in: NSRange(location: insertLocation, length: 0), with: insertText)
        let newStart = insertLocation + (insertText as NSString).length
        let nextRange = LiveRange(start: newStart, end: newStart, kind: .paragraph)

        lastDocumentText = updated
        activeRange = nextRange
        activeSourceText = ""
        pendingSelection = NSRange(location: 0, length: 0)
        lastGlobalSelection = NSRange(location: newStart, length: 0)
        editorSessionID = UUID()
        focusToken = UUID()
        onContentChange(updated)
    }

    func insertNewBlockBelow(_ markdownBlock: String, onContentChange: @escaping (String) -> Void) {
        guard let current = activeRange else { return }
        isSwitchingBlocks = true
        defer { isSwitchingBlocks = false }

        let spliced = LiveMarkdownEngine.splice(content: lastDocumentText, range: current, replacement: activeSourceText)
        let insertLocation = spliced.updatedRange.end
        let sep = spliced.updatedRange.end > spliced.updatedRange.start ? "\n\n" : ""
        let addition = sep + markdownBlock
        let ns = spliced.content as NSString
        let updated = ns.replacingCharacters(in: NSRange(location: insertLocation, length: 0), with: addition)
        let newStart = insertLocation + (sep as NSString).length
        let blockNSLen = (markdownBlock as NSString).length
        let parsedKind = MarkdownParser.parse(markdownBlock, stripFrontmatter: false).first.map { LiveBlockKind.from($0.kind) } ?? .paragraph

        lastDocumentText = updated
        activeRange = LiveRange(start: newStart, end: newStart + blockNSLen, kind: parsedKind)
        activeSourceText = markdownBlock
        pendingSelection = NSRange(location: 0, length: 0)
        lastGlobalSelection = NSRange(location: newStart + blockNSLen, length: 0)
        showRawSource = false
        activeListItemIndex = 0
        toolbarSelectionState = RichToolbarSelectionState()
        editorSessionID = UUID()
        focusToken = UUID()
        onContentChange(updated)
    }

    @discardableResult
    func navigateToPreviousBlock() -> Bool {
        controller?.flushPendingEdits()
        guard let current = activeRange,
              let prev = LiveMarkdownEngine.previousBlockRange(in: lastDocumentText,
                                                               before: current,
                                                               noteTitle: noteTitle,
                                                               showTitleHeader: showTitleHeader) else {
            return false
        }
        let len = max(0, prev.end - prev.start)
        activateResolved(prev, in: lastDocumentText, localSelection: NSRange(location: len, length: 0))
        return true
    }

    @discardableResult
    func navigateToNextBlock() -> Bool {
        controller?.flushPendingEdits()
        guard let current = activeRange,
              let next = LiveMarkdownEngine.nextBlockRange(in: lastDocumentText, after: current) else {
            return false
        }
        activateResolved(next, in: lastDocumentText, localSelection: NSRange(location: 0, length: 0))
        return true
    }

    @discardableResult
    func mergeWithPrevious(onContentChange: @escaping (String) -> Void) -> Bool {
        controller?.flushPendingEdits()
        guard let current = activeRange,
              let merged = LiveMarkdownEngine.mergeWithPreviousBlock(in: lastDocumentText,
                                                                     activeRange: current,
                                                                     noteTitle: noteTitle,
                                                                     showTitleHeader: showTitleHeader) else {
            return false
        }
        let changed = merged.content != lastDocumentText
        lastDocumentText = merged.content
        if changed {
            onContentChange(merged.content)
        }
        activateResolved(merged.range,
                         in: merged.content,
                         localSelection: NSRange(location: merged.caretInBlock, length: 0))
        return true
    }

    func syncExternalContent(_ content: String, isComposingIME: Bool) {
        guard content != lastDocumentText else { return }
        guard !isComposingIME else { return }
        let before = lastDocumentText
        lastDocumentText = content
        let ns = content as NSString

        let mappedGlobalStart = LiveMarkdownEngine.mapOffset(before: before, after: content, offset: lastGlobalSelection.location)
        let mappedGlobalEnd = max(mappedGlobalStart, LiveMarkdownEngine.mapOffset(before: before, after: content, offset: NSMaxRange(lastGlobalSelection)))
        lastGlobalSelection = NSRange(location: mappedGlobalStart, length: max(0, mappedGlobalEnd - mappedGlobalStart))

        guard let current = activeRange else { return }
        let newStart = max(0, min(LiveMarkdownEngine.mapOffset(before: before, after: content, offset: current.start), ns.length))
        let newEnd = max(newStart, min(LiveMarkdownEngine.mapOffset(before: before, after: content, offset: current.end), ns.length))
        let slice = ns.substring(with: NSRange(location: newStart, length: newEnd - newStart))
        let updatedKind = MarkdownParser.parse(slice, stripFrontmatter: false).first.map { LiveBlockKind.from($0.kind) } ?? current.kind
        activeRange = LiveRange(start: newStart, end: newEnd, kind: updatedKind)
        activeSourceText = slice
        let maxLocal = newEnd - newStart
        let localLoc = max(0, min(mappedGlobalStart - newStart, maxLocal))
        let localLen = max(0, min(mappedGlobalEnd - mappedGlobalStart, maxLocal - localLoc))
        if isRichTextActiveRange {
            let rStart = RichMarkdownCodec.richOffset(forMarkdownOffset: localLoc, in: slice)
            let rEnd = RichMarkdownCodec.richOffset(forMarkdownOffset: localLoc + localLen, in: slice)
            pendingSelection = NSRange(location: rStart, length: max(0, rEnd - rStart))
        } else {
            pendingSelection = NSRange(location: localLoc, length: localLen)
        }
    }

    func finishEditing() {
        guard isEditing else {
            pendingCommand = nil
            pendingInsertText = nil
            return
        }
        isSwitchingBlocks = true
        defer { isSwitchingBlocks = false }
        controller?.flushPendingEdits()
        activeRange = nil
        activeSourceText = ""
        pendingCommand = nil
        pendingInsertText = nil
        showRawSource = false
        toolbarSelectionState = RichToolbarSelectionState()
        activeListItemIndex = 0
    }

    func setRichFocusCaret(location: Int) {
        pendingSelection = NSRange(location: max(0, location), length: 0)
        focusToken = UUID()
    }

    func transformActiveBlock(to draft: RichBlockDraft,
                              richSelection: NSRange? = nil,
                              focusListItem: Int? = nil,
                              onContentChange: @escaping (String) -> Void) {
        let serialized = RichMarkdownCodec.serializeBlock(draft)
        updateActiveBlockText(serialized, onContentChange: onContentChange)
        if let focusListItem {
            activeListItemIndex = focusListItem
        }
        if let richSelection {
            pendingSelection = richSelection
        } else {
            pendingSelection = NSRange(location: 0, length: 0)
        }
        focusToken = UUID()
    }

    func toggleRawSource() {
        guard isEditing else { return }
        controller?.flushPendingEdits()
        let mdLocal: NSRange
        if let activeRange {
            let maxLen = (activeSourceText as NSString).length
            let global = currentGlobalSelection()
            let loc = max(0, min(global.location - activeRange.start, maxLen))
            let len = max(0, min(global.length, maxLen - loc))
            mdLocal = NSRange(location: loc, length: len)
        } else {
            mdLocal = NSRange(location: 0, length: 0)
        }
        showRawSource.toggle()
        if isRichTextActiveRange {
            let rStart = RichMarkdownCodec.richOffset(forMarkdownOffset: mdLocal.location, in: activeSourceText)
            let rEnd = RichMarkdownCodec.richOffset(forMarkdownOffset: NSMaxRange(mdLocal), in: activeSourceText)
            pendingSelection = NSRange(location: rStart, length: max(0, rEnd - rStart))
        } else {
            pendingSelection = mdLocal
        }
        editorSessionID = UUID()
        focusToken = UUID()
    }

    func finishEditingIfActive(sessionID: UUID) {
        guard !isSwitchingBlocks, editorSessionID == sessionID, isEditing else { return }
        finishEditing()
    }

    func applyOrQueue(_ command: EditorCommand,
                      in content: String,
                      controller: EditorController,
                      onContentChange: @escaping (String) -> Void) {
        if isEditing, controller.textView != nil {
            controller.focus()
            controller.apply(command)
            return
        }
        prepareDocumentForActivation(fallbackContent: content)
        let doc = lastDocumentText
        pendingCommand = command
        if doc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let length = (doc as NSString).length
            activateResolved(LiveRange(start: 0, end: length, kind: .paragraph),
                             in: doc,
                             localSelection: NSRange(location: length, length: 0))
            return
        }
        let ns = doc as NSString
        if lastGlobalSelection.location > 0 && lastGlobalSelection.location <= ns.length {
            activate(utf16Range: lastGlobalSelection, in: doc)
            return
        }
        if Self.isInsertionCommand(command) {
            activateNewParagraphAtEnd(in: doc, onContentChange: onContentChange)
            return
        }
        let blocks = LiveMarkdownEngine.visibleBlocks(MarkdownParser.parse(doc, stripFrontmatter: true),
                                                      noteTitle: noteTitle,
                                                      showTitleHeader: showTitleHeader,
                                                      isLeadingSlice: true)
        if let first = blocks.first {
            activateBlock(atLine: first.line, in: doc, caretAtEnd: false)
        } else {
            activateNewParagraphAtEnd(in: doc, onContentChange: onContentChange)
        }
    }

    func insertOrQueue(_ text: String,
                       in content: String,
                       controller: EditorController,
                       onContentChange: @escaping (String) -> Void) {
        if isEditing, controller.textView != nil {
            controller.focus()
            controller.insert(text)
            return
        }
        prepareDocumentForActivation(fallbackContent: content)
        let doc = lastDocumentText
        pendingInsertText = text
        let ns = doc as NSString
        if lastGlobalSelection.location > 0 && lastGlobalSelection.location <= ns.length {
            activate(utf16Range: lastGlobalSelection, in: doc)
        } else {
            activateNewParagraphAtEnd(in: doc, onContentChange: onContentChange)
        }
    }

    func consumePendingActions() -> (command: EditorCommand?, insertText: String?) {
        let result = (pendingCommand, pendingInsertText)
        pendingCommand = nil
        pendingInsertText = nil
        return result
    }

    func replaceGlobalRange(_ range: NSRange,
                            with text: String,
                            onContentChange: @escaping (String) -> Void) -> String? {
        if isEditing {
            controller?.flushPendingEdits()
        }
        let before = lastDocumentText
        let ns = before as NSString
        let safeLoc = max(0, min(range.location, ns.length))
        let safeLen = max(0, min(range.length, ns.length - safeLoc))
        let safeRange = NSRange(location: safeLoc, length: safeLen)
        let updated = ns.replacingCharacters(in: safeRange, with: text)
        let insertedLen = (text as NSString).length
        let newCaret = safeLoc + insertedLen
        lastDocumentText = updated
        lastGlobalSelection = NSRange(location: newCaret, length: 0)

        if var current = activeRange {
            if safeLoc >= current.start && NSMaxRange(safeRange) <= current.end {
                current.end += insertedLen - safeLen
                let updatedNS = updated as NSString
                let clampedStart = max(0, min(current.start, updatedNS.length))
                let clampedEnd = max(clampedStart, min(current.end, updatedNS.length))
                let slice = updatedNS.substring(with: NSRange(location: clampedStart, length: clampedEnd - clampedStart))
                current.kind = MarkdownParser.parse(slice, stripFrontmatter: false).first.map { LiveBlockKind.from($0.kind) } ?? .paragraph
                activeRange = current
                activeSourceText = slice
                let localLoc = max(0, newCaret - clampedStart)
                if isRichTextActiveRange {
                    pendingSelection = NSRange(location: RichMarkdownCodec.richOffset(forMarkdownOffset: localLoc, in: slice), length: 0)
                } else {
                    pendingSelection = NSRange(location: localLoc, length: 0)
                }
            } else {
                let updatedNS = updated as NSString
                let mappedStart = max(0, min(LiveMarkdownEngine.mapOffset(before: before, after: updated, offset: current.start), updatedNS.length))
                let mappedEnd = max(mappedStart, min(LiveMarkdownEngine.mapOffset(before: before, after: updated, offset: current.end), updatedNS.length))
                let slice = updatedNS.substring(with: NSRange(location: mappedStart, length: mappedEnd - mappedStart))
                let kind = MarkdownParser.parse(slice, stripFrontmatter: false).first.map { LiveBlockKind.from($0.kind) } ?? current.kind
                activeRange = LiveRange(start: mappedStart, end: mappedEnd, kind: kind)
                activeSourceText = slice
                let maxLocal = mappedEnd - mappedStart
                let localLoc = max(0, min(newCaret - mappedStart, maxLocal))
                if isRichTextActiveRange {
                    pendingSelection = NSRange(location: RichMarkdownCodec.richOffset(forMarkdownOffset: localLoc, in: slice), length: 0)
                } else {
                    pendingSelection = NSRange(location: localLoc, length: 0)
                }
            }
        }
        onContentChange(updated)
        return updated
    }

    func replaceAll(_ content: String, onContentChange: @escaping (String) -> Void) -> Bool {
        if isEditing {
            controller?.flushPendingEdits()
        }
        lastDocumentText = content
        let length = (content as NSString).length
        lastGlobalSelection = NSRange(location: min(lastGlobalSelection.location, length), length: 0)
        if activeRange != nil {
            activeRange = LiveRange(start: 0, end: length, kind: .paragraph)
            activeSourceText = content
            pendingSelection = NSRange(location: min(pendingSelection.location, length), length: 0)
        }
        onContentChange(content)
        return true
    }

    private func prepareDocumentForActivation(fallbackContent: String) {
        if isEditing {
            controller?.flushPendingEdits()
        } else {
            lastDocumentText = fallbackContent
        }
    }

    private func activateResolved(_ resolved: LiveRange, in document: String, localSelection: NSRange) {
        let ns = document as NSString
        let safeStart = max(0, min(resolved.start, ns.length))
        let safeEnd = max(safeStart, min(resolved.end, ns.length))
        let slice = ns.substring(with: NSRange(location: safeStart, length: safeEnd - safeStart))
        let maxLocal = (slice as NSString).length
        let clampedLoc = max(0, min(localSelection.location, maxLocal))
        let clampedLen = max(0, min(localSelection.length, maxLocal - clampedLoc))
        let clampedSel = NSRange(location: clampedLoc, length: clampedLen)

        let sameBlock = activeRange.map { $0.start == safeStart && $0.end == safeEnd } ?? false
        if !sameBlock {
            isSwitchingBlocks = true
        }
        defer { isSwitchingBlocks = false }

        activeRange = LiveRange(start: safeStart, end: safeEnd, kind: resolved.kind)
        activeSourceText = slice
        lastGlobalSelection = NSRange(location: safeStart + clampedLoc, length: clampedLen)
        if !sameBlock {
            showRawSource = false
            activeListItemIndex = 0
            toolbarSelectionState = RichToolbarSelectionState()
            editorSessionID = UUID()
        }
        if !showRawSource && (resolved.kind == .paragraph || resolved.kind == .heading || resolved.kind == .quote) {
            let rStart = RichMarkdownCodec.richOffset(forMarkdownOffset: clampedLoc, in: slice)
            let rEnd = RichMarkdownCodec.richOffset(forMarkdownOffset: clampedLoc + clampedLen, in: slice)
            pendingSelection = NSRange(location: rStart, length: max(0, rEnd - rStart))
        } else {
            pendingSelection = clampedSel
        }
        focusToken = UUID()
    }

    private static func isInsertionCommand(_ command: EditorCommand) -> Bool {
        switch command {
        case .todo, .table, .code, .formula, .callout, .link, .embed, .footnote, .date, .time:
            return true
        default:
            return false
        }
    }
}

// MARK: - Inline AppKit block editor

final class InlineBlockEditorContainerView: NSView {
    let textView = MarkdownSourceTextView()
    var minHeight: CGFloat = 28
    var onPreferredHeightChange: ((CGFloat) -> Void)?
    var onMovedToWindow: (() -> Void)?
    private var lastLayoutWidth: CGFloat = 600

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: measuredHeight(forWidth: lastLayoutWidth, minHeight: minHeight))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            onMovedToWindow?()
        }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1 else { return }
        let widthChanged = abs(lastLayoutWidth - bounds.width) > 0.5
        lastLayoutWidth = bounds.width
        if let container = textView.textContainer, abs(container.containerSize.width - bounds.width) > 0.5 {
            container.containerSize = NSSize(width: bounds.width, height: .greatestFiniteMagnitude)
        }
        let targetFrame = NSRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, minHeight))
        if abs(textView.frame.origin.x - targetFrame.origin.x) > 0.5
            || abs(textView.frame.origin.y - targetFrame.origin.y) > 0.5
            || abs(textView.frame.width - targetFrame.width) > 0.5
            || abs(textView.frame.height - targetFrame.height) > 0.5 {
            textView.frame = targetFrame
        }
        if widthChanged {
            invalidateIntrinsicContentSize()
            onPreferredHeightChange?(measuredHeight(forWidth: bounds.width, minHeight: minHeight))
        }
    }

    func measuredHeight(forWidth width: CGFloat, minHeight: CGFloat) -> CGFloat {
        let safeWidth = max(1, width)
        guard let manager = textView.layoutManager, let container = textView.textContainer else {
            return minHeight
        }
        if abs(container.containerSize.width - safeWidth) > 0.5 {
            container.containerSize = NSSize(width: safeWidth, height: .greatestFiniteMagnitude)
        }
        manager.ensureLayout(for: container)
        let contentMaxY = max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY)
        return max(minHeight, ceil(contentMaxY + textView.textContainerInset.height * 2))
    }

    func notifyHeightChanged() {
        let width = bounds.width > 1 ? bounds.width : lastLayoutWidth
        let height = measuredHeight(forWidth: width, minHeight: minHeight)
        invalidateIntrinsicContentSize()
        onPreferredHeightChange?(height)
    }
}

struct InlineMarkdownBlockEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    let sessionID: UUID
    let activeKind: LiveBlockKind
    let focusToken: UUID
    let pendingSelection: NSRange
    let palette: ThemePalette
    let fontSize: CGFloat
    let lineHeight: CGFloat
    let design: EditorFontDesign
    let spellCheck: Bool
    let controller: EditorController
    let session: LiveEditorSession
    let onContentChange: (String) -> Void
    let onAdvanceNewBlock: (String, Int) -> Void
    let onMoveUp: () -> Bool
    let onMoveDown: () -> Bool
    let onMergeWithPrevious: () -> Bool
    let onFinishEditing: () -> Void
    let onBlurFinish: (UUID) -> Void
    var richFlavor: RichTextBlockFlavor = .rawSource
    var bindAsPrimaryController: Bool = true
    var suppressBlurFinish: Bool = false
    var onFocusRow: (() -> Void)? = nil
    var onCommitInline: ((String) -> Void)? = nil
    var onRichBlockTransform: ((RichBlockDraft, Int) -> Void)? = nil
    var onInsertNewlineOverride: ((NSTextView) -> Bool)? = nil
    var onTabOverride: ((Bool) -> Bool)? = nil
    var onBackspaceAtStartOverride: (() -> Bool)? = nil
    var onSelectionFlagsChange: ((RichToolbarSelectionState) -> Void)? = nil

    struct StyleKey: Equatable {
        let fontSize: CGFloat
        let lineHeight: CGFloat
        let design: EditorFontDesign
        let spellCheck: Bool
        let palette: ThemePalette
    }

    private var minEditorHeight: CGFloat {
        max(28, ceil(fontSize * lineHeight))
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> InlineBlockEditorContainerView {
        let containerView = InlineBlockEditorContainerView(frame: .zero)
        containerView.minHeight = minEditorHeight

        let textView = containerView.textView
        textView.isRichText = richFlavor.isRich
        textView.isPlainTextPasteOnly = richFlavor.isRich
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = NSSize(width: 0, height: minEditorHeight)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.autoresizingMask = []
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = spellCheck
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false

        textView.delegate = context.coordinator
        textView.onUnmarkText = { [weak coordinator = context.coordinator] in
            coordinator?.handleUnmarkText()
        }
        textView.onCommitShortcut = { [weak coordinator = context.coordinator] in
            guard let coordinator else { return false }
            coordinator.flushPendingEditsImmediately()
            coordinator.parent.onFinishEditing()
            return true
        }

        context.coordinator.highlighting = true
        if richFlavor.isRich {
            let attr = RichMarkdownCodec.attributedString(fromInlineMarkdown: text,
                                                          flavor: richFlavor,
                                                          fontSize: fontSize,
                                                          lineHeight: lineHeight,
                                                          design: design,
                                                          palette: palette)
            textView.textStorage?.setAttributedString(attr)
            let base = RichMarkdownCodec.baseAttributes(flavor: richFlavor,
                                                        fontSize: fontSize,
                                                        lineHeight: lineHeight,
                                                        design: design,
                                                        palette: palette)
            textView.typingAttributes = base
            textView.insertionPointColor = NSColor(palette.brandInk)
        } else {
            MarkdownEditorStyling.applyBaseProperties(to: textView,
                                                      fontSize: fontSize,
                                                      lineHeight: lineHeight,
                                                      design: design,
                                                      palette: palette)
            let attrs = MarkdownEditorStyling.baseAttributes(fontSize: fontSize,
                                                             lineHeight: lineHeight,
                                                             design: design,
                                                             palette: palette)
            textView.string = text
            if let storage = textView.textStorage, storage.length > 0 {
                storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
            }
        }
        context.coordinator.highlighting = false
        let clampedSel = clampedRange(pendingSelection, in: textView.string)
        textView.setSelectedRange(clampedSel)
        if richFlavor.isRich {
            RichMarkdownCodec.sanitizeTypingAttributesAtCaret(in: textView,
                                                              flavor: richFlavor,
                                                              fontSize: fontSize,
                                                              lineHeight: lineHeight,
                                                              design: design,
                                                              palette: palette)
        }

        containerView.onPreferredHeightChange = { [weak coordinator = context.coordinator] height in
            coordinator?.reportHeight(height)
        }
        containerView.onMovedToWindow = { [weak coordinator = context.coordinator] in
            coordinator?.applyPendingFocusAndActions()
        }

        context.coordinator.containerView = containerView
        context.coordinator.textView = textView
        context.coordinator.parent = self
        context.coordinator.lastModelText = text
        context.coordinator.lastFlavor = richFlavor
        context.coordinator.lastStyleKey = currentStyleKey()
        if bindAsPrimaryController {
            bindController(textView: textView, coordinator: context.coordinator)
        }
        if !richFlavor.isRich {
            context.coordinator.applyStyling()
        }
        containerView.notifyHeightChanged()

        DispatchQueue.main.async { [weak coordinator = context.coordinator] in
            coordinator?.applyPendingFocusAndActions()
        }
        return containerView
    }

    func updateNSView(_ containerView: InlineBlockEditorContainerView, context: Context) {
        let textView = containerView.textView
        containerView.minHeight = minEditorHeight
        context.coordinator.parent = self
        if bindAsPrimaryController {
            bindController(textView: textView, coordinator: context.coordinator)
        }

        if textView.isComposingIME {
            return
        }

        let styleKey = currentStyleKey()
        let modelChangedExternally = text != context.coordinator.lastModelText
        let flavorChanged = richFlavor != context.coordinator.lastFlavor
        let styleChanged = styleKey != context.coordinator.lastStyleKey

        if richFlavor.isRich {
            textView.isRichText = true
            textView.isPlainTextPasteOnly = true
            if modelChangedExternally || flavorChanged || styleChanged {
                context.coordinator.cancelPendingWork()
                let selection = textView.selectedRange()
                context.coordinator.highlighting = true
                let attr = RichMarkdownCodec.attributedString(fromInlineMarkdown: text,
                                                              flavor: richFlavor,
                                                              fontSize: fontSize,
                                                              lineHeight: lineHeight,
                                                              design: design,
                                                              palette: palette)
                textView.textStorage?.setAttributedString(attr)
                textView.typingAttributes = RichMarkdownCodec.baseAttributes(flavor: richFlavor,
                                                                           fontSize: fontSize,
                                                                           lineHeight: lineHeight,
                                                                           design: design,
                                                                           palette: palette)
                textView.insertionPointColor = NSColor(palette.brandInk)
                textView.isContinuousSpellCheckingEnabled = spellCheck
                textView.setSelectedRange(clampedRange(selection, in: textView.string))
                RichMarkdownCodec.sanitizeTypingAttributesAtCaret(in: textView,
                                                                  flavor: richFlavor,
                                                                  fontSize: fontSize,
                                                                  lineHeight: lineHeight,
                                                                  design: design,
                                                                  palette: palette)
                context.coordinator.highlighting = false
                context.coordinator.lastModelText = text
                context.coordinator.lastFlavor = richFlavor
                context.coordinator.lastStyleKey = styleKey
                context.coordinator.hasPendingLocalSync = false
                containerView.notifyHeightChanged()
            }
            if bindAsPrimaryController && context.coordinator.lastAppliedFocusToken != focusToken {
                DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                    coordinator?.applyPendingFocusAndActions()
                }
            }
            return
        }

        textView.isRichText = false
        textView.isPlainTextPasteOnly = false
        var textReplaced = false
        if (textView.string != text && modelChangedExternally) || flavorChanged {
            context.coordinator.cancelPendingWork()
            let selection = textView.selectedRange()
            context.coordinator.highlighting = true
            textView.string = text
            MarkdownEditorStyling.applyBaseProperties(to: textView,
                                                      fontSize: fontSize,
                                                      lineHeight: lineHeight,
                                                      design: design,
                                                      palette: palette)
            let attrs = MarkdownEditorStyling.baseAttributes(fontSize: fontSize,
                                                             lineHeight: lineHeight,
                                                             design: design,
                                                             palette: palette)
            if let storage = textView.textStorage, storage.length > 0 {
                storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
            }
            textView.setSelectedRange(clampedRange(selection, in: textView.string))
            context.coordinator.highlighting = false
            context.coordinator.lastModelText = text
            context.coordinator.lastFlavor = richFlavor
            context.coordinator.hasPendingLocalSync = false
            textReplaced = true
        } else if text == textView.string {
            context.coordinator.lastModelText = text
            context.coordinator.lastFlavor = richFlavor
            context.coordinator.hasPendingLocalSync = false
        }

        if styleChanged {
            let attrs = MarkdownEditorStyling.baseAttributes(fontSize: fontSize,
                                                             lineHeight: lineHeight,
                                                             design: design,
                                                             palette: palette)
            textView.isContinuousSpellCheckingEnabled = spellCheck
            MarkdownEditorStyling.applyBaseProperties(to: textView,
                                                      fontSize: fontSize,
                                                      lineHeight: lineHeight,
                                                      design: design,
                                                      palette: palette)
            if let storage = textView.textStorage, storage.length > 0 {
                let selection = textView.selectedRange()
                context.coordinator.highlighting = true
                storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
                textView.setSelectedRange(selection)
                context.coordinator.highlighting = false
            }
            context.coordinator.lastStyleKey = styleKey
        }

        if textReplaced || styleChanged {
            context.coordinator.applyStyling()
            containerView.notifyHeightChanged()
        }

        if bindAsPrimaryController && context.coordinator.lastAppliedFocusToken != focusToken {
            DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                coordinator?.applyPendingFocusAndActions()
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize,
                      nsView containerView: InlineBlockEditorContainerView,
                      context: Context) -> CGSize? {
        let proposedWidth = proposal.width ?? 0
        let width = proposedWidth > 1 ? proposedWidth : (containerView.bounds.width > 1 ? containerView.bounds.width : 600)
        let height = containerView.measuredHeight(forWidth: width, minHeight: minEditorHeight)
        return CGSize(width: width, height: height)
    }

    private func bindController(textView: NSTextView, coordinator: Coordinator) {
        controller.textView = textView
        controller.onChange = { [weak coordinator] updatedBlockText in
            coordinator?.handleControllerReplace(updatedBlockText)
        }
        controller.onFlushPendingEdits = { [weak coordinator] in
            coordinator?.flushPendingEditsImmediately()
        }
        if richFlavor.isRich {
            controller.richFormatHandler = { [weak coordinator] command in
                coordinator?.handleRichCommand(command) ?? false
            }
            controller.richInsertHandler = { [weak coordinator] inserted in
                coordinator?.handleRichInsert(inserted) ?? false
            }
        } else {
            controller.richFormatHandler = nil
            controller.richInsertHandler = nil
        }
        session.bind(controller: controller, onContentChange: onContentChange)
    }

    private func currentStyleKey() -> StyleKey {
        StyleKey(fontSize: fontSize,
                 lineHeight: lineHeight,
                 design: design,
                 spellCheck: spellCheck,
                 palette: palette)
    }

    private func clampedRange(_ range: NSRange, in text: String) -> NSRange {
        let length = (text as NSString).length
        let safeLoc = max(0, min(range.location, length))
        let safeLen = max(0, min(range.length, length - safeLoc))
        return NSRange(location: safeLoc, length: safeLen)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineMarkdownBlockEditor
        weak var containerView: InlineBlockEditorContainerView?
        weak var textView: NSTextView?
        var lastModelText: String = ""
        var lastFlavor: RichTextBlockFlavor = .rawSource
        var hasPendingLocalSync = false
        var lastStyleKey: StyleKey?
        var highlighting = false
        var lastAppliedFocusToken: UUID?
        private var lastReportedHeight: CGFloat = 0
        private var pendingSyncWorkItem: DispatchWorkItem?

        init(_ parent: InlineMarkdownBlockEditor) {
            self.parent = parent
        }

        deinit {
            pendingSyncWorkItem?.cancel()
        }

        func cancelPendingWork() {
            pendingSyncWorkItem?.cancel()
            pendingSyncWorkItem = nil
        }

        func reportHeight(_ height: CGFloat) {
            guard abs(height - lastReportedHeight) > 0.5 else { return }
            lastReportedHeight = height
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if abs(self.parent.measuredHeight - height) > 0.5 {
                    self.parent.measuredHeight = height
                }
            }
        }

        @MainActor
        func applyPendingFocusAndActions() {
            guard parent.bindAsPrimaryController, let textView, let window = textView.window else { return }
            let token = parent.focusToken
            guard lastAppliedFocusToken != token else { return }
            lastAppliedFocusToken = token

            if window.firstResponder !== textView {
                window.makeFirstResponder(textView)
            }
            let clamped = parent.clampedRange(parent.pendingSelection, in: textView.string)
            textView.setSelectedRange(clamped)
            if parent.richFlavor.isRich {
                RichMarkdownCodec.sanitizeTypingAttributesAtCaret(in: textView,
                                                                  flavor: parent.richFlavor,
                                                                  fontSize: parent.fontSize,
                                                                  lineHeight: parent.lineHeight,
                                                                  design: parent.design,
                                                                  palette: parent.palette)
                parent.onSelectionFlagsChange?(RichMarkdownCodec.selectionState(in: textView))
                parent.session.updateLocalSelection(clamped, isRichOffset: true)
            } else {
                parent.session.updateLocalSelection(clamped)
            }

            let pending = parent.session.consumePendingActions()
            if let command = pending.command {
                parent.controller.apply(command)
            }
            if let insertText = pending.insertText {
                parent.controller.insert(insertText)
            }
        }

        func handleControllerReplace(_ updatedBlockText: String) {
            cancelPendingWork()
            lastModelText = updatedBlockText
            hasPendingLocalSync = false
            MainActor.assumeIsolated {
                parent.session.updateActiveBlockText(updatedBlockText, onContentChange: parent.onContentChange)
            }
            applyStyling()
            containerView?.notifyHeightChanged()
        }

        private func scheduleCoalescedSync() {
            hasPendingLocalSync = true
            pendingSyncWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.flushPendingEditsImmediately()
            }
            pendingSyncWorkItem = item
            DispatchQueue.main.async(execute: item)
        }

        func handleUnmarkText() {
            guard let textView, !highlighting else { return }
            if !textView.isComposingIME {
                scheduleCoalescedSync()
            }
        }

        func handleRichCommand(_ command: EditorCommand) -> Bool {
            guard parent.richFlavor.isRich, let textView, let storage = textView.textStorage else { return false }
            textView.window?.makeFirstResponder(textView)

            if RichMarkdownCodec.applyInlineCommand(command,
                                                    to: textView,
                                                    flavor: parent.richFlavor,
                                                    fontSize: parent.fontSize,
                                                    lineHeight: parent.lineHeight,
                                                    design: parent.design,
                                                    palette: parent.palette) {
                flushPendingEditsImmediately()
                MainActor.assumeIsolated {
                    parent.onSelectionFlagsChange?(RichMarkdownCodec.selectionState(in: textView))
                }
                return true
            }

            if command == .inlineMath {
                let sel = textView.selectedRange()
                let safeLoc = max(0, min(sel.location, storage.length))
                let safeLen = max(0, min(sel.length, storage.length - safeLoc))
                let safeRange = NSRange(location: safeLoc, length: safeLen)
                let inner = safeLen > 0 ? (storage.string as NSString).substring(with: safeRange) : "x^2"
                let wrapped = (inner.hasPrefix("$") && inner.hasSuffix("$") && inner.count >= 2) ? inner : "$\(inner)$"
                var flags = RichInlineFlags()
                flags.inlineMath = true
                let attr = NSAttributedString(string: wrapped,
                                              attributes: RichMarkdownCodec.attributes(for: flags,
                                                                                       flavor: parent.richFlavor,
                                                                                       fontSize: parent.fontSize,
                                                                                       lineHeight: parent.lineHeight,
                                                                                       design: parent.design,
                                                                                       palette: parent.palette))
                if textView.shouldChangeText(in: safeRange, replacementString: wrapped) {
                    storage.replaceCharacters(in: safeRange, with: attr)
                    textView.didChangeText()
                    textView.setSelectedRange(NSRange(location: safeLoc, length: (wrapped as NSString).length))
                    flushPendingEditsImmediately()
                }
                return true
            }

            if command == .indent || command == .outdent {
                if let handled = parent.onTabOverride?(command == .outdent), handled {
                    return true
                }
            }

            if command == .date || command == .time || command == .footnote {
                let insertValue: String
                switch command {
                case .date:
                    insertValue = LexiDate.dayKey()
                case .time:
                    let formatter = DateFormatter()
                    formatter.dateFormat = "HH:mm"
                    insertValue = formatter.string(from: Date())
                default:
                    let sel = textView.selectedRange()
                    let label = sel.length > 0 ? (textView.string as NSString).substring(with: sel) : "1"
                    insertValue = "[^\(label)]"
                }
                return handleRichInsert(insertValue)
            }

            if command == .deleteParagraph {
                let fullRange = NSRange(location: 0, length: storage.length)
                if textView.shouldChangeText(in: fullRange, replacementString: "") {
                    storage.replaceCharacters(in: fullRange, with: "")
                    textView.didChangeText()
                    flushPendingEditsImmediately()
                }
                return true
            }

            let currentInline = RichMarkdownCodec.inlineMarkdown(from: textView.attributedString())
            let isInlineEmpty = currentInline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let caretLoc = textView.selectedRange().location
            let nonEmptyInline: (String) -> String = { fallback in
                isInlineEmpty ? fallback : currentInline
            }

            if !isInlineEmpty {
                let insertedBelowMarkdown: String?
                switch command {
                case .todo:
                    insertedBelowMarkdown = "- [ ] 待完成事项"
                case .callout:
                    insertedBelowMarkdown = "> [!NOTE] 知识要点\n> 在此记录要点"
                case .table:
                    insertedBelowMarkdown = "| 项目 | 内容 |\n| :--- | :--- |\n|  |  |"
                case .code:
                    insertedBelowMarkdown = "```\n\n```"
                case .formula:
                    insertedBelowMarkdown = "$$\nf(n) = O(n \\log n)\n$$"
                default:
                    insertedBelowMarkdown = nil
                }
                if let insertedBelowMarkdown {
                    MainActor.assumeIsolated {
                        parent.session.insertNewBlockBelow(insertedBelowMarkdown, onContentChange: parent.onContentChange)
                    }
                    return true
                }
            }

            var targetDraft: RichBlockDraft?
            switch command {
            case .h1: targetDraft = .heading(level: 1, markdown: currentInline)
            case .h2: targetDraft = .heading(level: 2, markdown: currentInline)
            case .h3: targetDraft = .heading(level: 3, markdown: currentInline)
            case .h4: targetDraft = .heading(level: 4, markdown: currentInline)
            case .h5: targetDraft = .heading(level: 5, markdown: currentInline)
            case .h6: targetDraft = .heading(level: 6, markdown: currentInline)
            case .headingClear: targetDraft = .paragraph(markdown: currentInline)
            case .bullet: targetDraft = .list(items: [RichListItemDraft(depth: 0, marker: .bullet, markdown: currentInline)])
            case .ordered: targetDraft = .list(items: [RichListItemDraft(depth: 0, marker: .ordered(1), markdown: currentInline)])
            case .todo: targetDraft = .list(items: [RichListItemDraft(depth: 0, marker: .todo(checked: false), markdown: "待完成事项")])
            case .quote:
                if case .quote = parent.richFlavor {
                    targetDraft = .paragraph(markdown: currentInline)
                } else {
                    targetDraft = .quote(callout: nil, bodyMarkdown: currentInline)
                }
            case .callout:
                targetDraft = .quote(callout: Callout(kind: .note, title: "知识要点"), bodyMarkdown: nonEmptyInline("在此记录要点"))
            case .table:
                targetDraft = .table(headers: ["项目", "内容"], alignments: [.left, .left], rows: [[currentInline, ""]])
            case .code:
                targetDraft = .code(CodeFenceDraft(marker: "```", language: "", extra: "", body: currentInline, closed: true, newline: "\n"))
            case .formula:
                targetDraft = .math(MathFenceDraft(opener: "$$", closer: "$$", body: nonEmptyInline("f(n) = O(n \\log n)"), multiline: true, newline: "\n"))
            default:
                break
            }

            if let targetDraft {
                MainActor.assumeIsolated {
                    parent.onRichBlockTransform?(targetDraft, caretLoc)
                }
                return true
            }
            return false
        }

        func handleRichInsert(_ inserted: String) -> Bool {
            guard parent.richFlavor.isRich, let textView, let storage = textView.textStorage else { return false }
            textView.window?.makeFirstResponder(textView)
            let sel = textView.selectedRange()
            let safeLoc = max(0, min(sel.location, storage.length))
            let safeLen = max(0, min(sel.length, storage.length - safeLoc))
            let safeRange = NSRange(location: safeLoc, length: safeLen)
            let base = RichMarkdownCodec.baseAttributes(flavor: parent.richFlavor,
                                                        fontSize: parent.fontSize,
                                                        lineHeight: parent.lineHeight,
                                                        design: parent.design,
                                                        palette: parent.palette)
            let attrs = textView.typingAttributes.isEmpty ? base : textView.typingAttributes
            let attr = NSAttributedString(string: inserted, attributes: attrs)
            if textView.shouldChangeText(in: safeRange, replacementString: inserted) {
                storage.replaceCharacters(in: safeRange, with: attr)
                textView.didChangeText()
                textView.setSelectedRange(NSRange(location: safeLoc + (inserted as NSString).length, length: 0))
                flushPendingEditsImmediately()
                return true
            }
            return false
        }

        func flushPendingEditsImmediately() {
            cancelPendingWork()
            guard let textView, !highlighting, !textView.isComposingIME else { return }
            hasPendingLocalSync = false

            if parent.richFlavor.isRich {
                if lastFlavor == .paragraph,
                   let shorthand = RichMarkdownCodec.detectBlockShorthand(in: textView.string) {
                    if case .heading(let lvl, let md) = shorthand {
                        highlighting = true
                        let attr = RichMarkdownCodec.attributedString(fromInlineMarkdown: md,
                                                                      flavor: .heading(level: lvl),
                                                                      fontSize: parent.fontSize,
                                                                      lineHeight: parent.lineHeight,
                                                                      design: parent.design,
                                                                      palette: parent.palette)
                        textView.textStorage?.setAttributedString(attr)
                        textView.typingAttributes = RichMarkdownCodec.baseAttributes(flavor: .heading(level: lvl),
                                                                                     fontSize: parent.fontSize,
                                                                                     lineHeight: parent.lineHeight,
                                                                                     design: parent.design,
                                                                                     palette: parent.palette)
                        let endCaret = (textView.string as NSString).length
                        textView.setSelectedRange(NSRange(location: endCaret, length: 0))
                        highlighting = false
                        lastFlavor = .heading(level: lvl)
                        lastModelText = md
                        containerView?.notifyHeightChanged()
                        MainActor.assumeIsolated {
                            parent.onRichBlockTransform?(.heading(level: lvl, markdown: md), endCaret)
                            parent.onSelectionFlagsChange?(RichMarkdownCodec.selectionState(in: textView))
                        }
                        return
                    }
                    MainActor.assumeIsolated {
                        parent.onRichBlockTransform?(shorthand, 0)
                    }
                    return
                }

                let didShorthand = RichMarkdownCodec.applyInlineShorthandIfMatched(
                    in: textView,
                    flavor: parent.richFlavor,
                    fontSize: parent.fontSize,
                    lineHeight: parent.lineHeight,
                    design: parent.design,
                    palette: parent.palette
                )

                let serialized = RichMarkdownCodec.inlineMarkdown(from: textView.attributedString())
                if serialized != lastModelText || didShorthand {
                    lastModelText = serialized
                    MainActor.assumeIsolated {
                        if let onCommitInline = parent.onCommitInline {
                            onCommitInline(serialized)
                        } else {
                            parent.session.updateActiveBlockText(serialized, onContentChange: parent.onContentChange)
                        }
                        parent.onSelectionFlagsChange?(RichMarkdownCodec.selectionState(in: textView))
                    }
                    containerView?.notifyHeightChanged()
                }
                return
            }

            let current = textView.string
            let changed = current != lastModelText
            if changed {
                lastModelText = current
                MainActor.assumeIsolated {
                    if let onCommitInline = parent.onCommitInline {
                        onCommitInline(current)
                    } else {
                        parent.session.updateActiveBlockText(current, onContentChange: parent.onContentChange)
                    }
                }
            }
            applyStyling()
            if changed {
                containerView?.notifyHeightChanged()
            }
        }

        func textDidBeginEditing(_ notification: Notification) {
            guard let textView else { return }
            MainActor.assumeIsolated {
                parent.onFocusRow?()
                parent.bindController(textView: textView, coordinator: self)
                if parent.richFlavor.isRich {
                    parent.onSelectionFlagsChange?(RichMarkdownCodec.selectionState(in: textView))
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, !highlighting else { return }
            containerView?.notifyHeightChanged()
            if textView.isComposingIME {
                cancelPendingWork()
                return
            }
            scheduleCoalescedSync()
        }

        func textDidEndEditing(_ notification: Notification) {
            flushPendingEditsImmediately()
            guard !parent.suppressBlurFinish else { return }
            let capturedSession = parent.sessionID
            if textView?.window?.isKeyWindow == true {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if self.textView?.window?.isKeyWindow == true {
                        self.parent.onBlurFinish(capturedSession)
                    }
                }
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView else { return }
            let sel = textView.selectedRange()
            MainActor.assumeIsolated {
                if parent.richFlavor.isRich && !highlighting {
                    RichMarkdownCodec.sanitizeTypingAttributesAtCaret(in: textView,
                                                                      flavor: parent.richFlavor,
                                                                      fontSize: parent.fontSize,
                                                                      lineHeight: parent.lineHeight,
                                                                      design: parent.design,
                                                                      palette: parent.palette)
                    parent.onSelectionFlagsChange?(RichMarkdownCodec.selectionState(in: textView))
                    parent.session.updateLocalSelection(sel, isRichOffset: true)
                } else {
                    parent.session.updateLocalSelection(sel)
                }
            }
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() {
                return false
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                flushPendingEditsImmediately()
                parent.onFinishEditing()
                return true
            }
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                if let handled = parent.onTabOverride?(false), handled {
                    return true
                }
                textView.insertText("  ", replacementRange: textView.selectedRange())
                return true
            }
            if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                if let handled = parent.onTabOverride?(true), handled {
                    return true
                }
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if let handled = parent.onInsertNewlineOverride?(textView), handled {
                    return true
                }
                if parent.richFlavor.isRich {
                    flushPendingEditsImmediately()
                    let sel = textView.selectedRange()
                    let plainLen = (textView.string as NSString).length
                    let fullBlock = parent.session.activeSourceText
                    let caretForNewline: Int
                    if sel.length == 0 && sel.location >= plainLen {
                        caretForNewline = (fullBlock as NSString).length
                    } else {
                        caretForNewline = RichMarkdownCodec.markdownOffset(forRichOffset: sel.location, in: fullBlock)
                    }
                    let effectiveKind = parent.session.activeRange?.kind ?? parent.activeKind
                    let action = LiveMarkdownEngine.newlineAction(activeSource: fullBlock,
                                                                  kind: effectiveKind,
                                                                  caretUTF16: caretForNewline)
                    if case .advanceNewBlock(let insertText, let trimCount) = action {
                        parent.onAdvanceNewBlock(insertText, trimCount)
                        return true
                    }
                    return false
                }

                let listResult = MarkdownEditorStyling.continueMarkdownList(in: textView) { range, replacement in
                    parent.controller.replace(range: range, with: replacement)
                }
                switch listResult {
                case .continued:
                    return true
                case .clearedEmptyItem:
                    flushPendingEditsImmediately()
                    let ns = textView.string as NSString
                    if textView.selectedRange().location == ns.length && !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        parent.onAdvanceNewBlock("\n\n", 1)
                    }
                    return true
                case .notHandled:
                    break
                }

                flushPendingEditsImmediately()
                let caret = textView.selectedRange().location
                let action = LiveMarkdownEngine.newlineAction(activeSource: textView.string,
                                                              kind: parent.activeKind,
                                                              caretUTF16: caret)
                if case .advanceNewBlock(let insertText, let trimCount) = action {
                    parent.onAdvanceNewBlock(insertText, trimCount)
                    return true
                }
                return false
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                if textView.selectedRange().length == 0 && isOnFirstVisualLine(textView) {
                    flushPendingEditsImmediately()
                    if parent.onMoveUp() {
                        return true
                    }
                }
                return false
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                if textView.selectedRange().length == 0 && isOnLastVisualLine(textView) {
                    flushPendingEditsImmediately()
                    if parent.onMoveDown() {
                        return true
                    }
                }
                return false
            }
            if commandSelector == #selector(NSResponder.deleteBackward(_:)) {
                if textView.selectedRange() == NSRange(location: 0, length: 0) {
                    flushPendingEditsImmediately()
                    if let handled = parent.onBackspaceAtStartOverride?(), handled {
                        return true
                    }
                    if parent.onMergeWithPrevious() {
                        return true
                    }
                }
                return false
            }
            return false
        }

        private func isOnFirstVisualLine(_ textView: NSTextView) -> Bool {
            let ns = textView.string as NSString
            let loc = textView.selectedRange().location
            if ns.length == 0 || loc == 0 { return true }
            guard let layoutManager = textView.layoutManager, let container = textView.textContainer else {
                return false
            }
            layoutManager.ensureLayout(for: container)
            let firstMinY = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).minY
            if loc >= ns.length {
                if ns.character(at: ns.length - 1) == 10 {
                    return false
                }
                let lastGlyph = layoutManager.glyphIndexForCharacter(at: ns.length - 1)
                let caretMinY = layoutManager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil).minY
                return abs(caretMinY - firstMinY) <= 1.0
            }
            let caretGlyph = layoutManager.glyphIndexForCharacter(at: loc)
            let caretMinY = layoutManager.lineFragmentRect(forGlyphAt: caretGlyph, effectiveRange: nil).minY
            return abs(caretMinY - firstMinY) <= 1.0
        }

        private func isOnLastVisualLine(_ textView: NSTextView) -> Bool {
            let ns = textView.string as NSString
            let loc = textView.selectedRange().location
            if ns.length == 0 || loc >= ns.length { return true }
            guard let layoutManager = textView.layoutManager, let container = textView.textContainer else {
                return false
            }
            layoutManager.ensureLayout(for: container)
            let hasExtraLine = layoutManager.extraLineFragmentRect.height > 0
            let lastLineMinY: CGFloat
            if hasExtraLine {
                lastLineMinY = layoutManager.extraLineFragmentRect.minY
            } else {
                let lastGlyph = layoutManager.glyphIndexForCharacter(at: ns.length - 1)
                lastLineMinY = layoutManager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil).minY
            }
            let caretGlyph = layoutManager.glyphIndexForCharacter(at: loc)
            let caretMinY = layoutManager.lineFragmentRect(forGlyphAt: caretGlyph, effectiveRange: nil).minY
            return abs(caretMinY - lastLineMinY) <= 1.0
        }

        func applyStyling() {
            guard let textView, !textView.isComposingIME else { return }
            highlighting = true
            defer { highlighting = false }
            MarkdownEditorStyling.applySyntaxHighlight(to: textView, palette: parent.palette)
        }
    }
}

// MARK: - Live markdown editor view

struct LiveMarkdownEditorView: View {
    @Environment(\.lexiPalette) private var palette
    let note: Note
    let fontSize: CGFloat
    let lineHeight: CGFloat
    let design: EditorFontDesign
    let spellCheck: Bool
    let vaultURL: URL?
    var jumpTarget: String? = nil
    let editorController: EditorController
    @ObservedObject var session: LiveEditorSession
    let onContentChange: (String) -> Void
    var onOpenTarget: (String) -> Void = { _ in }
    var onToggleTodo: (Int) -> Void = { _ in }
    var onOpenExternal: (URL) -> Void = { url in
        if MarkdownParser.isSafeExternalURL(url) {
            NSWorkspace.shared.open(url)
        }
    }
    var previewProvider: ((String, String?) -> LinkTargetPreview)? = nil
    var documentHeader: AnyView? = nil
    var limitContentWidth: Bool = true
    var showTitleHeader: Bool = true

    @State private var copiedBlock: String?
    @State private var inlinePreviewTarget: LinkTargetPreview?
    @State private var lastInteractiveHandledAt: Date = .distantPast
    @State private var activeEditorHeight: CGFloat = 32

    private var renderDocument: String {
        if session.isEditing {
            return session.lastDocumentText
        }
        return note.content
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    if let documentHeader {
                        documentHeader
                    }
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if let activeRange = session.activeRange {
                            let doc = renderDocument
                            let nsLen = (doc as NSString).length
                            let leading = LiveMarkdownEngine.visibleBlocks(
                                LiveMarkdownEngine.blocks(in: doc, utf16Start: 0, utf16End: activeRange.start),
                                noteTitle: note.displayTitle,
                                showTitleHeader: showTitleHeader,
                                isLeadingSlice: true
                            )
                            let trailing = LiveMarkdownEngine.blocks(
                                in: doc,
                                utf16Start: activeRange.end,
                                utf16End: nsLen
                            )

                            ForEach(leading) { block in
                                editableBlock(block, in: doc)
                                    .id(blockAnchor(block))
                            }

                            activeEditorCard(activeRange: activeRange)
                                .id("live-active-editor")

                            ForEach(trailing) { block in
                                editableBlock(block, in: doc)
                                    .id(blockAnchor(block))
                            }
                        } else {
                            let doc = renderDocument
                            let whole = LiveMarkdownEngine.visibleBlocks(
                                LiveMarkdownEngine.blocks(in: doc, utf16Start: 0, utf16End: (doc as NSString).length),
                                noteTitle: note.displayTitle,
                                showTitleHeader: showTitleHeader,
                                isLeadingSlice: true
                            )
                            if whole.isEmpty {
                                emptyPromptCard(in: doc)
                            } else {
                                ForEach(whole) { block in
                                    editableBlock(block, in: doc)
                                        .id(blockAnchor(block))
                                }
                            }
                        }

                        if let previewProvider, !note.wikiLinks.isEmpty {
                            MarkdownWikiLinksQuickBar(links: note.wikiLinks,
                                                      previewProvider: previewProvider,
                                                      onOpenTarget: onOpenTarget)
                                .padding(.top, 8)
                        }

                        bottomTapArea
                    }
                    .padding(.horizontal, 56)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                    .frame(maxWidth: limitContentWidth ? Metrics.contentMaxWidth + 112 : .infinity, alignment: .center)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .scrollIndicators(.automatic)
            .background(palette.workspacePage)
            .onAppear {
                session.noteTitle = note.displayTitle
                session.showTitleHeader = showTitleHeader
                session.bind(controller: editorController, onContentChange: onContentChange)
            }
            .onChange(of: note.displayTitle) { _, updatedTitle in
                session.noteTitle = updatedTitle
            }
            .onChange(of: showTitleHeader) { _, updatedShowTitle in
                session.showTitleHeader = updatedShowTitle
            }
            .onChange(of: jumpTarget) { _, target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(target, anchor: .top)
                }
            }
            .onChange(of: session.focusToken) { _, _ in
                if session.isEditing {
                    DispatchQueue.main.async {
                        proxy.scrollTo("live-active-editor", anchor: .center)
                    }
                }
            }
            .popover(item: $inlinePreviewTarget, arrowEdge: .bottom) { preview in
                LinkPreviewCard(preview: preview, onOpen: {
                    inlinePreviewTarget = nil
                    let full = preview.anchor.isEmpty ? preview.targetName : "\(preview.targetName)#\(preview.anchor)"
                    onOpenTarget(full)
                }, onDismiss: {
                    inlinePreviewTarget = nil
                })
            }
            .environment(\.openURL, OpenURLAction { url in
                lastInteractiveHandledAt = Date()
                if url.scheme == "lexi" {
                    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    if let target = components?.queryItems?.first(where: { $0.name == "target" })?.value {
                        let anchor = components?.queryItems?.first(where: { $0.name == "anchor" })?.value
                        if NSEvent.modifierFlags.contains(.option), let previewProvider {
                            inlinePreviewTarget = previewProvider(target, anchor)
                        } else {
                            let full = (anchor?.isEmpty == false) ? "\(target)#\(anchor!)" : target
                            onOpenTarget(full)
                        }
                    }
                    return .handled
                }
                guard MarkdownParser.isSafeExternalURL(url) else {
                    return .handled
                }
                onOpenExternal(url)
                return .handled
            })
        }
    }

    @ViewBuilder
    private func editableBlock(_ block: MDBlock, in doc: String) -> some View {
        LiveEditableBlockWrapper(
            palette: palette,
            onTapEdit: {
                guard Date().timeIntervalSince(lastInteractiveHandledAt) > 0.2 else { return }
                session.activateBlock(atLine: block.line, in: doc)
            },
            onEditButton: {
                session.activateBlock(atLine: block.line, in: doc)
            }
        ) {
            BlockView(block: block,
                      note: note,
                      fontSize: fontSize,
                      vaultURL: vaultURL,
                      copiedBlock: $copiedBlock,
                      onOpenTarget: onOpenTarget,
                      onToggleTodo: { line in
                          lastInteractiveHandledAt = Date()
                          onToggleTodo(line)
                      },
                      allowTextSelection: false)
        }
    }

    @ViewBuilder
    private func activeEditorCard(activeRange: LiveRange) -> some View {
        let content: AnyView = {
            if session.showRawSource {
                return AnyView(rawSourceEditorCard(activeRange: activeRange))
            }
            let draft = RichMarkdownCodec.parseBlock(session.activeSourceText)
            switch draft {
            case .paragraph, .heading:
                return AnyView(richParagraphOrHeadingCard(activeRange: activeRange, draft: draft))
            case .list:
                return AnyView(
                    RichListBlockEditorView(
                        rawSource: session.activeSourceText,
                        fontSize: fontSize,
                        lineHeight: lineHeight,
                        design: design,
                        spellCheck: spellCheck,
                        controller: editorController,
                        session: session,
                        onContentChange: onContentChange,
                        onToggleRawSource: { session.toggleRawSource() },
                        onFinish: { session.finishEditing() }
                    )
                    .id(session.editorSessionID)
                )
            case .quote:
                return AnyView(
                    RichQuoteBlockEditorView(
                        rawSource: session.activeSourceText,
                        fontSize: fontSize,
                        lineHeight: lineHeight,
                        design: design,
                        spellCheck: spellCheck,
                        controller: editorController,
                        session: session,
                        onContentChange: onContentChange,
                        onToggleRawSource: { session.toggleRawSource() },
                        onFinish: { session.finishEditing() }
                    )
                    .id(session.editorSessionID)
                )
            case .table:
                return AnyView(
                    RichTableBlockEditorView(
                        rawSource: session.activeSourceText,
                        fontSize: fontSize,
                        session: session,
                        onContentChange: onContentChange,
                        onToggleRawSource: { session.toggleRawSource() },
                        onFinish: { session.finishEditing() }
                    )
                    .id(session.editorSessionID)
                )
            case .code:
                return AnyView(
                    RichCodeBlockEditorView(
                        rawSource: session.activeSourceText,
                        fontSize: fontSize,
                        lineHeight: lineHeight,
                        spellCheck: spellCheck,
                        controller: editorController,
                        session: session,
                        onContentChange: onContentChange,
                        onToggleRawSource: { session.toggleRawSource() },
                        onFinish: { session.finishEditing() }
                    )
                    .id(session.editorSessionID)
                )
            case .math:
                return AnyView(
                    RichMathBlockEditorView(
                        rawSource: session.activeSourceText,
                        fontSize: fontSize,
                        lineHeight: lineHeight,
                        controller: editorController,
                        session: session,
                        copiedBlock: $copiedBlock,
                        onContentChange: onContentChange,
                        onToggleRawSource: { session.toggleRawSource() },
                        onFinish: { session.finishEditing() }
                    )
                    .id(session.editorSessionID)
                )
            case .image:
                return AnyView(
                    RichImageBlockEditorView(
                        rawSource: session.activeSourceText,
                        vaultURL: vaultURL,
                        session: session,
                        onContentChange: onContentChange,
                        onToggleRawSource: { session.toggleRawSource() },
                        onFinish: { session.finishEditing() }
                    )
                    .id(session.editorSessionID)
                )
            case .divider:
                return AnyView(
                    RichDividerBlockEditorView(
                        session: session,
                        onContentChange: onContentChange,
                        onToggleRawSource: { session.toggleRawSource() },
                        onFinish: { session.finishEditing() }
                    )
                    .id(session.editorSessionID)
                )
            }
        }()

        let slashQuery = SlashCommandCatalog.detectSlashQuery(session.activeSourceText)
        let slashItems = slashQuery.map { SlashCommandCatalog.candidates(for: $0) } ?? []

        VStack(alignment: .leading, spacing: 8) {
            content
            if !slashItems.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("斜杠快捷插入（点击插入块）")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .padding(.horizontal, 6)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 6)], spacing: 6) {
                        ForEach(slashItems) { item in
                            Button {
                                session.updateActiveBlockText(item.insertion, onContentChange: onContentChange)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: item.symbol)
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.brand)
                                        .frame(width: 16)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(palette.textPrimary)
                                            .lineLimit(1)
                                        Text(item.command)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(palette.textSecondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.surface))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(palette.workspaceLine, lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.softSurface.opacity(palette.isDark ? 0.42 : 0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(palette.brand.opacity(0.35), lineWidth: 0.75)
            )
    }

    private func rawSourceEditorCard(activeRange: LiveRange) -> some View {
        let liveMathFormula = liveMathPreviewFormula(for: activeRange)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(activeRange.kind.label) · 源码")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                Spacer()
                Button("可视化编辑") {
                    session.toggleRawSource()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(palette.workspacePage))
                .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))

                Button("完成") {
                    session.finishEditing()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.brandInk)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(palette.workspaceSelection))
            }

            InlineMarkdownBlockEditor(
                text: $session.activeSourceText,
                measuredHeight: $activeEditorHeight,
                sessionID: session.editorSessionID,
                activeKind: activeRange.kind,
                focusToken: session.focusToken,
                pendingSelection: session.pendingSelection,
                palette: palette,
                fontSize: fontSize,
                lineHeight: lineHeight,
                design: design,
                spellCheck: spellCheck,
                controller: editorController,
                session: session,
                onContentChange: onContentChange,
                onAdvanceNewBlock: { insertText, trimCount in
                    session.advanceToNewBlock(insertText: insertText,
                                              trimTrailingNewlineCount: trimCount,
                                              onContentChange: onContentChange)
                },
                onMoveUp: { session.navigateToPreviousBlock() },
                onMoveDown: { session.navigateToNextBlock() },
                onMergeWithPrevious: { session.mergeWithPrevious(onContentChange: onContentChange) },
                onFinishEditing: { session.finishEditing() },
                onBlurFinish: { endedSessionID in
                    session.finishEditingIfActive(sessionID: endedSessionID)
                }
            )
            .id(session.editorSessionID)
            .frame(height: max(28, activeEditorHeight))

            if let formula = liveMathFormula {
                MathBlock(formula: formula,
                          blockID: "live-math-preview",
                          fontSize: max(16, fontSize * 1.12),
                          copiedBlock: $copiedBlock,
                          allowTextSelection: false)
            }
        }
    }

    private func richParagraphOrHeadingCard(activeRange: LiveRange, draft: RichBlockDraft) -> some View {
        let flavor: RichTextBlockFlavor
        let blockTitle: String
        switch draft {
        case .heading(let level, _):
            flavor = .heading(level: level)
            blockTitle = "H\(level)"
        default:
            flavor = .paragraph
            blockTitle = "正文"
        }

        let inlineBinding = Binding<String>(
            get: {
                switch RichMarkdownCodec.parseBlock(session.activeSourceText) {
                case .paragraph(let md): return md
                case .heading(_, let md): return md
                default: return session.activeSourceText
                }
            },
            set: { updatedInline in
                let nextDraft: RichBlockDraft
                if case .heading(let lvl, _) = RichMarkdownCodec.parseBlock(session.activeSourceText) {
                    nextDraft = .heading(level: lvl, markdown: updatedInline)
                } else {
                    nextDraft = .paragraph(markdown: updatedInline)
                }
                let serialized = RichMarkdownCodec.serializeBlock(nextDraft)
                session.updateActiveBlockText(serialized, onContentChange: onContentChange)
            }
        )

        return VStack(alignment: .leading, spacing: 8) {
            RichBlockToolbar(
                blockTitle: blockTitle,
                selectionState: session.toolbarSelectionState,
                onInlineCommand: { command in
                    editorController.apply(command)
                },
                onBlockCommand: { command in
                    editorController.apply(command)
                },
                onToggleRawSource: {
                    session.toggleRawSource()
                },
                onFinish: {
                    session.finishEditing()
                }
            )

            InlineMarkdownBlockEditor(
                text: inlineBinding,
                measuredHeight: $activeEditorHeight,
                sessionID: session.editorSessionID,
                activeKind: activeRange.kind,
                focusToken: session.focusToken,
                pendingSelection: session.pendingSelection,
                palette: palette,
                fontSize: fontSize,
                lineHeight: lineHeight,
                design: design,
                spellCheck: spellCheck,
                controller: editorController,
                session: session,
                onContentChange: onContentChange,
                onAdvanceNewBlock: { insertText, trimCount in
                    session.advanceToNewBlock(insertText: insertText,
                                              trimTrailingNewlineCount: trimCount,
                                              onContentChange: onContentChange)
                },
                onMoveUp: { session.navigateToPreviousBlock() },
                onMoveDown: { session.navigateToNextBlock() },
                onMergeWithPrevious: { session.mergeWithPrevious(onContentChange: onContentChange) },
                onFinishEditing: { session.finishEditing() },
                onBlurFinish: { endedSessionID in
                    session.finishEditingIfActive(sessionID: endedSessionID)
                },
                richFlavor: flavor,
                onCommitInline: { updatedInline in
                    inlineBinding.wrappedValue = updatedInline
                },
                onRichBlockTransform: { nextDraft, caretOffset in
                    session.transformActiveBlock(to: nextDraft,
                                                 richSelection: NSRange(location: caretOffset, length: 0),
                                                 onContentChange: onContentChange)
                },
                onBackspaceAtStartOverride: {
                    guard case .heading(_, let md) = RichMarkdownCodec.parseBlock(session.activeSourceText) else {
                        return false
                    }
                    session.transformActiveBlock(to: .paragraph(markdown: md),
                                                 richSelection: NSRange(location: 0, length: 0),
                                                 onContentChange: onContentChange)
                    return true
                },
                onSelectionFlagsChange: { flags in
                    session.toolbarSelectionState = flags
                }
            )
            .id(session.editorSessionID)
            .frame(height: max(28, activeEditorHeight))
        }
    }

    private func emptyPromptCard(in doc: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("从一个想法开始。")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(palette.textPrimary)
            Text("点击此处直接开始写作；支持 Markdown、`#标签` 与 [[双向链接]]，用 $公式$ 或 $$块级公式$$ 记录推导。")
                .font(.system(size: 13))
                .foregroundStyle(palette.textSecondary)
                .lineSpacing(4)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.softSurface.opacity(palette.isDark ? 0.55 : 0.7))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            session.activateNewParagraphAtEnd(in: doc, onContentChange: onContentChange)
        }
    }

    private var bottomTapArea: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: 180)
            .contentShape(Rectangle())
            .onTapGesture {
                if session.isEditing {
                    session.finishEditing()
                } else {
                    session.activateNewParagraphAtEnd(in: renderDocument, onContentChange: onContentChange)
                }
            }
    }

    private func liveMathPreviewFormula(for activeRange: LiveRange) -> String? {
        let trimmed = session.activeSourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let looksLikeMath = activeRange.kind == .math
            || trimmed.hasPrefix("$$")
            || trimmed.hasPrefix("\\[")
            || trimmed.hasPrefix("\\begin{")
        guard looksLikeMath else { return nil }
        if let parsed = MarkdownParser.parse(trimmed, stripFrontmatter: false).first,
           case .math(let formula) = parsed.kind {
            let clean = formula.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
        return nil
    }

    private func blockAnchor(_ block: MDBlock) -> String {
        if case .heading(let level, _, let line) = block.kind {
            return "h-\(line)-\(level)"
        }
        return block.id
    }
}

private struct LiveEditableBlockWrapper<Content: View>: View {
    let palette: ThemePalette
    let onTapEdit: () -> Void
    let onEditButton: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                onTapEdit()
            }
            .overlay(alignment: .topTrailing) {
                if hovering {
                    Button(action: onEditButton) {
                        HStack(spacing: 3) {
                            Image(systemName: "pencil")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text("编辑")
                                .font(.system(size: 9.5, weight: .medium))
                        }
                        .foregroundStyle(palette.brandInk)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .background(Capsule().fill(palette.workspacePage.opacity(0.94)))
                        .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help("编辑此段 (或直接点击正文)")
                    .padding(.top, -2)
                    .transition(.opacity)
                }
            }
            .onHover { hovering = $0 }
    }
}
