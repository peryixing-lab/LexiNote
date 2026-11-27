import SwiftUI
import AppKit

// MARK: - Editor controller


final class EditorController: ObservableObject {
    @MainActor static weak var active: EditorController?
    weak var textView: NSTextView?
    var onChange: ((String) -> Void)?
    var onFlushPendingEdits: (() -> Void)?
    var fullTextProvider: (() -> String)?
    var globalSelectionProvider: (() -> NSRange)?
    var replaceGlobalRangeHandler: ((NSRange, String) -> String?)?
    var replaceAllHandler: ((String) -> Bool)?
    var richFormatHandler: ((EditorCommand) -> Bool)?
    var richInsertHandler: ((String) -> Bool)?

    @MainActor
    func bindActive() {
        EditorController.active = self
    }

    func flushPendingEdits() {
        onFlushPendingEdits?()
    }

    func currentDocumentText(fallback: String) -> String {
        if let fullTextProvider {
            return fullTextProvider()
        }
        return textView?.string ?? fallback
    }

    func globalSelectedRange() -> NSRange {
        if let globalSelectionProvider {
            return globalSelectionProvider()
        }
        return selectedRange()
    }

    func focus() {
        guard let textView, let window = textView.window else { return }
        window.makeFirstResponder(textView)
    }

    var isFocused: Bool {
        guard let textView else { return false }
        return textView.window?.firstResponder === textView
    }

    func selectedRange() -> NSRange {
        textView?.selectedRange() ?? NSRange(location: 0, length: 0)
    }

    func selectedText() -> String {
        guard let textView else { return "" }
        let range = textView.selectedRange()
        guard range.length > 0, let swiftRange = Range(range, in: textView.string) else { return "" }
        return String(textView.string[swiftRange])
    }

    func setSelection(_ range: NSRange) {
        guard let textView else { return }
        let safeLocation = min(range.location, (textView.string as NSString).length)
        let safeLength = min(range.length, (textView.string as NSString).length - safeLocation)
        textView.setSelectedRange(NSRange(location: safeLocation, length: safeLength))
        textView.scrollRangeToVisible(NSRange(location: safeLocation, length: 0))
    }

    func replace(range: NSRange, with text: String, caretLocation: Int? = nil) {
        guard let textView else { return }
        let currentLength = (textView.string as NSString).length
        let safeLoc = min(max(0, range.location), currentLength)
        let safeLen = min(max(0, range.length), currentLength - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)
        guard textView.shouldChangeText(in: safeRange, replacementString: text) else { return }
        textView.textStorage?.replaceCharacters(in: safeRange, with: text)
        textView.didChangeText()
        let updatedLength = (textView.string as NSString).length
        let targetLocation = caretLocation ?? (safeRange.location + (text as NSString).length)
        let clampedLocation = min(max(0, targetLocation), updatedLength)
        textView.setSelectedRange(NSRange(location: clampedLocation, length: 0))
        textView.scrollRangeToVisible(NSRange(location: clampedLocation, length: 0))
        if let onFlushPendingEdits {
            onFlushPendingEdits()
        } else {
            onChange?(textView.string)
        }
    }

    func insert(_ text: String) {
        if let richInsertHandler, richInsertHandler(text) {
            return
        }
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        let range = textView.selectedRange()
        replace(range: range, with: text)
    }

    func wrap(prefix: String, suffix: String, placeholder: String) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        let range = textView.selectedRange()
        let ns = textView.string as NSString
        let selected = range.length > 0 ? ns.substring(with: range) : placeholder
        // Toggle off when the selection is already wrapped.
        if range.length > 0,
           range.location >= (prefix as NSString).length,
           NSMaxRange(range) + (suffix as NSString).length <= ns.length {
            let before = ns.substring(with: NSRange(location: range.location - (prefix as NSString).length,
                                                    length: (prefix as NSString).length))
            let after = ns.substring(with: NSRange(location: NSMaxRange(range), length: (suffix as NSString).length))
            if before == prefix && after == suffix {
                let full = NSRange(location: range.location - (prefix as NSString).length,
                                   length: range.length + (prefix as NSString).length + (suffix as NSString).length)
                replace(range: full, with: selected)
                textView.setSelectedRange(NSRange(location: range.location - (prefix as NSString).length,
                                                  length: (selected as NSString).length))
                return
            }
        }
        let replacement = prefix + selected + suffix
        replace(range: range, with: replacement)
        if range.length == 0 {
            textView.setSelectedRange(NSRange(location: range.location + (prefix as NSString).length,
                                              length: (selected as NSString).length))
        }
    }

    func apply(_ command: EditorCommand) {
        if let richFormatHandler, richFormatHandler(command) {
            return
        }
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        let selection = textView.selectedRange()
        let ns = textView.string as NSString

        func lineRange(at location: Int) -> NSRange {
            let safe = min(max(0, location), ns.length)
            return ns.lineRange(for: NSRange(location: safe, length: 0))
        }

        func transformLine(_ transform: (String) -> String) {
            let range = lineRange(at: selection.location)
            let current = ns.substring(with: range)
            let replacement = transform(current)
            let caretOffset = replacement.hasSuffix("\n")
                ? max(0, (replacement as NSString).length - 1)
                : (replacement as NSString).length
            replace(range: range, with: replacement, caretLocation: range.location + caretOffset)
        }

        switch command {
        case .bold:
            wrap(prefix: "**", suffix: "**", placeholder: "粗体内容")
        case .italic:
            wrap(prefix: "*", suffix: "*", placeholder: "强调内容")
        case .strike:
            wrap(prefix: "~~", suffix: "~~", placeholder: "待修订内容")
        case .highlight:
            wrap(prefix: "==", suffix: "==", placeholder: "重点内容")
        case .h1:
            transformLine { line in
                let body = line.trimmingCharacters(in: .whitespacesAndNewlines)
                let stripped = body.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
                return "# \(stripped)\n"
            }
        case .h2:
            transformLine { line in
                let body = line.trimmingCharacters(in: .whitespacesAndNewlines)
                let stripped = body.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
                return "## \(stripped)\n"
            }
        case .h3:
            transformLine { line in
                let body = line.trimmingCharacters(in: .whitespacesAndNewlines)
                let stripped = body.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
                return "### \(stripped)\n"
            }
        case .h4:
            transformLine { line in
                let body = line.trimmingCharacters(in: .whitespacesAndNewlines)
                let stripped = body.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
                return "#### \(stripped)\n"
            }
        case .h5:
            transformLine { line in
                let body = line.trimmingCharacters(in: .whitespacesAndNewlines)
                let stripped = body.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
                return "##### \(stripped)\n"
            }
        case .h6:
            transformLine { line in
                let body = line.trimmingCharacters(in: .whitespacesAndNewlines)
                let stripped = body.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
                return "###### \(stripped)\n"
            }
        case .headingClear:
            transformLine { line in
                let body = line.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
                return body
            }
        case .bullet:
            transformLine { line in
                let trimmed = line.replacingOccurrences(of: "\n", with: "")
                if trimmed.hasPrefix("- ") { return trimmed + "\n" }
                return "- \(trimmed)\n"
            }
        case .ordered:
            transformLine { line in
                let trimmed = line.replacingOccurrences(of: "\n", with: "")
                if trimmed.hasPrefix("1. ") { return trimmed + "\n" }
                return "1. \(trimmed)\n"
            }
        case .indent:
            transformLine { "  " + $0 }
        case .outdent:
            transformLine { $0.replacingOccurrences(of: "^(  |\\t)", with: "", options: .regularExpression) }
        case .quote:
            transformLine { line in
                let trimmed = line.replacingOccurrences(of: "\n", with: "")
                return trimmed.hasPrefix("> ") ? String(trimmed.dropFirst(2)) + "\n" : "> \(trimmed)\n"
            }
        case .todo:
            insert("- [ ] 待完成事项")
        case .table:
            insert("\n| 项目 | 内容 |\n| --- | --- |\n|  |  |\n")
        case .code:
            let selected = selection.length > 0 ? ns.substring(with: selection) : ""
            if selection.length == 0 {
                replace(range: selection, with: "\n```\n\n```\n", caretLocation: selection.location + 5)
            } else {
                insert("\n```\n\(selected)\n```\n")
            }
        case .inlineCode:
            wrap(prefix: "`", suffix: "`", placeholder: "code")
        case .formula:
            if selection.length == 0 {
                let placeholder = "f(n) = O(n \\log n)"
                replace(range: selection, with: "\n$$\n\(placeholder)\n$$\n")
                textView.setSelectedRange(NSRange(location: selection.location + 4,
                                                  length: (placeholder as NSString).length))
            } else {
                let selected = ns.substring(with: selection)
                insert("\n$$\n\(selected)\n$$\n")
            }
        case .inlineMath:
            wrap(prefix: "$", suffix: "$", placeholder: "x^2")
        case .callout:
            insert("\n> [!NOTE] 知识要点\n> 在此记录要点\n")
        case .link:
            let selected = selection.length > 0 ? ns.substring(with: selection) : "笔记标题"
            insert("[[\(selected)]]")
        case .embed:
            let selected = selection.length > 0 ? ns.substring(with: selection) : "笔记标题"
            insert("![[\(selected)]]")
        case .footnote:
            let selected = selection.length > 0 ? ns.substring(with: selection) : "1"
            insert("[^\(selected)]")
        case .comment:
            wrap(prefix: "%%", suffix: "%%", placeholder: "注释")
        case .clearFormat:
            if selection.length > 0 {
                var selected = ns.substring(with: selection)
                selected = selected
                    .replacingOccurrences(of: "\\*\\*(.*?)\\*\\*", with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: "~~(.*?)~~", with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: "==(.*?)==", with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: "`(.*?)`", with: "$1", options: .regularExpression)
                replace(range: selection, with: selected)
            }
        case .lineUp:
            let current = lineRange(at: selection.location)
            guard current.location > 0 else { return }
            let prev = lineRange(at: current.location - 1)
            let prevStr = ns.substring(with: prev)
            let currStr = ns.substring(with: current)
            let needNL = !currStr.hasSuffix("\n") && prevStr.hasSuffix("\n")
            let swapped = (needNL ? currStr + "\n" : currStr) + (needNL ? String(prevStr.dropLast()) : prevStr)
            let combined = NSRange(location: prev.location, length: prev.length + current.length)
            replace(range: combined, with: swapped)
            setSelection(NSRange(location: prev.location, length: 0))
        case .lineDown:
            let current = lineRange(at: selection.location)
            let nextStart = NSMaxRange(current)
            guard nextStart < ns.length else { return }
            let next = lineRange(at: nextStart)
            let currStr = ns.substring(with: current)
            let nextStr = ns.substring(with: next)
            let needNL = !nextStr.hasSuffix("\n") && currStr.hasSuffix("\n")
            let swapped = (needNL ? nextStr + "\n" : nextStr) + (needNL ? String(currStr.dropLast()) : currStr)
            let combined = NSRange(location: current.location, length: current.length + next.length)
            replace(range: combined, with: swapped)
            setSelection(NSRange(location: current.location + (nextStr as NSString).length, length: 0))
        case .deleteParagraph:
            let current = lineRange(at: selection.location)
            replace(range: current, with: "")
        case .date:
            insert(LexiDate.dayKey())
        case .time:
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            insert(formatter.string(from: Date()))
        case .reading, .source, .split, .fold, .unfold, .find, .focus:
            break
        }
    }

    @discardableResult
    func findNext(_ query: String, fromSelection: Bool = true) -> Bool {
        guard let textView, !query.isEmpty else { return false }
        let ns = textView.string as NSString
        guard ns.length > 0 else { return false }
        let selection = textView.selectedRange()
        let rawEnd = selection.location == NSNotFound ? 0 : NSMaxRange(selection)
        let start = fromSelection ? min(max(0, rawEnd), ns.length) : 0
        var found = ns.range(of: query, options: [.caseInsensitive], range: NSRange(location: start, length: ns.length - start))
        if found.location == NSNotFound && start > 0 {
            found = ns.range(of: query, options: [.caseInsensitive], range: NSRange(location: 0, length: ns.length))
        }
        guard found.location != NSNotFound else { return false }
        textView.setSelectedRange(found)
        textView.scrollRangeToVisible(found)
        textView.window?.makeFirstResponder(textView)
        return true
    }

    @discardableResult
    func findPrevious(_ query: String) -> Bool {
        guard let textView, !query.isEmpty else { return false }
        let ns = textView.string as NSString
        guard ns.length > 0 else { return false }
        let selection = textView.selectedRange()
        let start = selection.location == NSNotFound ? ns.length : min(max(0, selection.location), ns.length)
        var found = NSRange(location: NSNotFound, length: 0)
        if start > 0 {
            found = ns.range(of: query, options: [.caseInsensitive, .backwards],
                             range: NSRange(location: 0, length: start))
        }
        if found.location == NSNotFound {
            found = ns.range(of: query, options: [.caseInsensitive, .backwards],
                             range: NSRange(location: 0, length: ns.length))
        }
        guard found.location != NSNotFound else { return false }
        textView.setSelectedRange(found)
        textView.scrollRangeToVisible(found)
        textView.window?.makeFirstResponder(textView)
        return true
    }

    func selectLine(_ line: Int) {
        guard let textView else { return }
        let ns = textView.string as NSString
        var currentLine = 0
        var location = 0
        while location < ns.length && currentLine < line {
            let range = ns.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(range)
            currentLine += 1
        }
        let target = ns.lineRange(for: NSRange(location: min(location, ns.length), length: 0))
        textView.setSelectedRange(NSRange(location: target.location, length: 0))
        textView.scrollRangeToVisible(target)
        textView.window?.makeFirstResponder(textView)
    }
}

// MARK: - SwiftUI wrapper

/// A single AppKit document holds the title and source editor. Keeping the native
/// text view inside this scroll view preserves caret, find and heading navigation.
final class MarkdownEditorScrollView: NSScrollView {
    let editorDocument = MarkdownEditorDocumentView()
    private var layingOutDocument = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        documentView = editorDocument
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func tile() {
        super.tile()
        if !editorDocument.textView.hasMarkedText() || editorDocument.needsViewportResize(contentSize.width) {
            layoutDocument()
        }
    }

    override func layout() {
        super.layout()
        if !editorDocument.textView.hasMarkedText() || editorDocument.needsViewportResize(contentSize.width) {
            layoutDocument()
        }
    }

    func layoutDocument() {
        guard !layingOutDocument, contentSize.width > 0, contentSize.height > 0 else { return }
        layingOutDocument = true
        defer { layingOutDocument = false }
        let beforeSize = editorDocument.frame.size
        editorDocument.layoutDocument(viewport: contentSize)
        if abs(beforeSize.width - editorDocument.frame.size.width) > 0.5 ||
           abs(beforeSize.height - editorDocument.frame.size.height) > 0.5 {
            reflectScrolledClipView(contentView)
        }
    }
}

final class MarkdownSourceTextView: NSTextView {
    var onUnmarkText: (() -> Void)?
    var onCommitShortcut: (() -> Bool)?
    var isPlainTextPasteOnly: Bool = false
    var onBackspaceAtStart: (() -> Bool)?

    convenience init() {
        // Explicit TextKit 1 stack avoids runtime TextKit 2 fallback when reading layoutManager.
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        self.init(frame: .zero, textContainer: container)
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func unmarkText() {
        let hadMarked = hasMarkedText()
        super.unmarkText()
        if hadMarked {
            onUnmarkText?()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !hasMarkedText(),
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.keyCode == 36 || event.keyCode == 76,
           onCommitShortcut?() == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any?) {
        if isPlainTextPasteOnly {
            pasteAsPlainText(sender)
            return
        }
        super.paste(sender)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            (superview as? MarkdownEditorDocumentView)?.flushPendingHeaderIfNeeded()
        }
        return accepted
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        (superview as? MarkdownEditorDocumentView)?.expandHeightForTextViewIfNeeded()
    }
}

@MainActor
private final class DocumentHeaderState: ObservableObject {
    @Published var content: AnyView = AnyView(EmptyView())
    @Published var width: CGFloat = 0
}

private struct DocumentHeaderHostView: View {
    @ObservedObject var state: DocumentHeaderState

    var body: some View {
        state.content
            .frame(width: state.width > 0 ? state.width : nil)
            .fixedSize(horizontal: false, vertical: true)
    }
}

final class MarkdownEditorDocumentView: NSView {
    let textView: NSTextView = MarkdownSourceTextView()
    private let headerState: DocumentHeaderState
    private let headerView: NSHostingView<DocumentHeaderHostView>
    private let placeholder = MarkdownEditorPlaceholderField(labelWithString:
        "从一个想法开始。支持 Markdown、#标签 与 [[双向链接]]。")
    private var header: AnyView = AnyView(EmptyView())
    private var headerNeedsUpdate = true
    private var hasInstalledHeader = false
    private var lastHeaderKey: AnyHashable?
    private var pendingHeaderKey: AnyHashable?
    private var lastHeaderWidth: CGFloat = -1
    private var lastViewportWidth: CGFloat = -1
    private var contentMaxWidth: CGFloat?
    private var horizontalPadding: CGFloat = 56
    private var needsContentWidthLayout = false
    private var isLayingOut = false

    override var isFlipped: Bool { true }

    var isHeaderEditing: Bool {
        guard let responder = window?.firstResponder else { return false }
        if let responderView = responder as? NSView, responderView.isDescendant(of: headerView) {
            return true
        }
        if let editor = responder as? NSTextView,
           let delegateView = editor.delegate as? NSView,
           delegateView.isDescendant(of: headerView) {
            return true
        }
        return false
    }

    override init(frame frameRect: NSRect) {
        let state = DocumentHeaderState()
        self.headerState = state
        self.headerView = NSHostingView(rootView: DocumentHeaderHostView(state: state))
        super.init(frame: frameRect)
        addSubview(headerView)
        addSubview(textView)
        addSubview(placeholder)
        placeholder.maximumNumberOfLines = 0
        placeholder.lineBreakMode = .byWordWrapping
    }

    convenience init() { self.init(frame: .zero) }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(header: AnyView?,
                headerKey: AnyHashable?,
                contentMaxWidth: CGFloat?,
                horizontalPadding: CGFloat,
                placeholderFont: NSFont,
                placeholderColor: NSColor) {
        if self.contentMaxWidth != contentMaxWidth || abs(self.horizontalPadding - horizontalPadding) > 0.5 {
            needsContentWidthLayout = true
        }
        self.contentMaxWidth = contentMaxWidth
        self.horizontalPadding = horizontalPadding

        let keyChanged = (headerKey != nil && headerKey != lastHeaderKey)
        if !hasInstalledHeader || keyChanged {
            self.header = header ?? AnyView(EmptyView())
            self.pendingHeaderKey = headerKey
            headerNeedsUpdate = true
        }
        if placeholder.font != placeholderFont {
            placeholder.font = placeholderFont
        }
        if placeholder.textColor != placeholderColor {
            placeholder.textColor = placeholderColor
        }
    }

    func needsViewportResize(_ viewportWidth: CGFloat) -> Bool {
        abs(lastViewportWidth - viewportWidth) > 0.5
    }

    func needsLayoutUpdate(contentMaxWidth: CGFloat?,
                           horizontalPadding: CGFloat,
                           headerKey: AnyHashable?) -> Bool {
        if headerNeedsUpdate || needsContentWidthLayout || !hasInstalledHeader {
            return true
        }
        if headerKey != nil && headerKey != lastHeaderKey {
            return true
        }
        if self.contentMaxWidth != contentMaxWidth || abs(self.horizontalPadding - horizontalPadding) > 0.5 {
            return true
        }
        if let width = enclosingScrollView?.contentSize.width, width > 0, needsViewportResize(width) {
            return true
        }
        return false
    }

    func updatePlaceholderVisibility() {
        let shouldHidePlaceholder = !textView.string.isEmpty
        if placeholder.isHidden != shouldHidePlaceholder {
            placeholder.isHidden = shouldHidePlaceholder
        }
    }

    func flushPendingHeaderIfNeeded() {
        guard headerNeedsUpdate, !isHeaderEditing, !textView.hasMarkedText(),
              let scrollView = enclosingScrollView as? MarkdownEditorScrollView else { return }
        scrollView.layoutDocument()
    }

    func expandHeightForTextViewIfNeeded() {
        guard !isLayingOut else { return }
        let requiredHeight = textView.frame.maxY + 20
        if frame.size.height < requiredHeight {
            setFrameSize(NSSize(width: frame.size.width, height: requiredHeight))
        }
    }

    private func framesNearlyEqual(_ a: NSRect, _ b: NSRect) -> Bool {
        abs(a.origin.x - b.origin.x) <= 0.5
            && abs(a.origin.y - b.origin.y) <= 0.5
            && abs(a.size.width - b.size.width) <= 0.5
            && abs(a.size.height - b.size.height) <= 0.5
    }

    func layoutDocument(viewport: NSSize) {
        isLayingOut = true
        defer { isLayingOut = false }

        let width = viewport.width
        let widthChanged = abs(lastViewportWidth - width) > 0.5
        if textView.hasMarkedText() && !widthChanged {
            updatePlaceholderVisibility()
            let requiredHeight = max(viewport.height, textView.frame.maxY + 20)
            if frame.size.height < requiredHeight - 0.5 {
                setFrameSize(NSSize(width: frame.size.width, height: requiredHeight))
            }
            return
        }

        let editingHeader = isHeaderEditing
        var headerLayoutUpdated = false
        if headerNeedsUpdate && !editingHeader {
            headerState.content = header
            headerNeedsUpdate = false
            hasInstalledHeader = true
            lastHeaderKey = pendingHeaderKey
            headerLayoutUpdated = true
        }
        if abs(lastHeaderWidth - width) > 0.5 {
            headerState.width = width
            lastHeaderWidth = width
            headerLayoutUpdated = true
        }
        if headerLayoutUpdated {
            if abs(headerView.frame.width - width) > 0.5 {
                headerView.frame = NSRect(x: 0, y: 0, width: width, height: headerView.frame.height)
            }
            headerView.layoutSubtreeIfNeeded()
        }

        let headerHeight = ceil(headerView.fittingSize.height)
        let textWidth = max(1, min(contentMaxWidth ?? .greatestFiniteMagnitude, width - horizontalPadding * 2))
        let textX = (width - textWidth) / 2
        let textY = headerHeight + 2
        let minimumTextHeight = max(40, viewport.height - textY - 20)
        let minSize = NSSize(width: 0, height: minimumTextHeight)
        if textView.minSize != minSize {
            textView.minSize = minSize
        }
        if abs(textView.frame.width - textWidth) > 0.5 {
            textView.setFrameSize(NSSize(width: textWidth, height: max(minimumTextHeight, textView.frame.height)))
        }
        if let container = textView.textContainer,
           abs(container.containerSize.width - textWidth) > 0.5 {
            container.containerSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
        }
        var textHeight = minimumTextHeight
        if let manager = textView.layoutManager, let container = textView.textContainer {
            manager.ensureLayout(for: container)
            textHeight = max(minimumTextHeight, ceil(max(manager.usedRect(for: container).maxY,
                                                       manager.extraLineFragmentRect.maxY)
                                                  + textView.textContainerInset.height * 2))
        }
        let headerFrame = NSRect(x: 0, y: 0, width: width, height: headerHeight)
        if !framesNearlyEqual(headerView.frame, headerFrame) {
            headerView.frame = headerFrame
        }
        let textFrame = NSRect(x: textX, y: textY, width: textWidth, height: textHeight)
        if !framesNearlyEqual(textView.frame, textFrame) {
            textView.frame = textFrame
        }
        let documentSize = NSSize(width: width, height: max(viewport.height, textFrame.maxY + 20))
        if abs(frame.size.width - documentSize.width) > 0.5 || abs(frame.size.height - documentSize.height) > 0.5 {
            setFrameSize(documentSize)
        }
        updatePlaceholderVisibility()
        let placeholderFrame = NSRect(x: textX, y: textY + 12, width: textWidth, height: 54)
        if !framesNearlyEqual(placeholder.frame, placeholderFrame) {
            placeholder.frame = placeholderFrame
        }
        lastViewportWidth = width
        needsContentWidthLayout = false
    }
}

extension NSTextView {
    var isComposingIME: Bool {
        guard hasMarkedText() else { return false }
        let range = markedRange()
        return range.location != NSNotFound && range.length > 0
    }
}

enum ListContinueResult {
    case notHandled
    case continued
    case clearedEmptyItem(lineRange: NSRange)
}

enum MarkdownEditorStyling {
    static func font(size: CGFloat, design: EditorFontDesign) -> NSFont {
        switch design {
        case .system:
            return NSFont.systemFont(ofSize: size, weight: .regular)
        case .serif:
            if let descriptor = NSFont.systemFont(ofSize: size, weight: .regular).fontDescriptor.withDesign(.serif),
               let font = NSFont(descriptor: descriptor, size: size) {
                return font
            }
            return NSFont.systemFont(ofSize: size)
        case .mono:
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }

    static func baseAttributes(fontSize: CGFloat,
                               lineHeight: CGFloat,
                               design: EditorFontDesign,
                               palette: ThemePalette) -> [NSAttributedString.Key: Any] {
        let resolvedFont = font(size: fontSize, design: design)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = max(3, fontSize * (lineHeight - 1.25))
        style.paragraphSpacing = fontSize * 0.42
        style.lineBreakMode = .byWordWrapping
        return [
            .font: resolvedFont,
            .foregroundColor: NSColor(palette.textPrimary),
            .paragraphStyle: style
        ]
    }

    static func applyBaseProperties(to textView: NSTextView,
                                    fontSize: CGFloat,
                                    lineHeight: CGFloat,
                                    design: EditorFontDesign,
                                    palette: ThemePalette) {
        let attrs = baseAttributes(fontSize: fontSize, lineHeight: lineHeight, design: design, palette: palette)
        textView.font = attrs[.font] as? NSFont
        textView.textColor = NSColor(palette.textPrimary)
        textView.defaultParagraphStyle = attrs[.paragraphStyle] as? NSParagraphStyle
        textView.typingAttributes = attrs
        textView.insertionPointColor = NSColor(palette.brand)
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(palette.brand).withAlphaComponent(0.22),
            .foregroundColor: NSColor(palette.textPrimary)
        ]
    }

    static func applySyntaxHighlight(to textView: NSTextView, palette: ThemePalette) {
        guard !textView.isComposingIME,
              let storage = textView.textStorage,
              let layout = textView.layoutManager else { return }
        let full = NSRange(location: 0, length: storage.length)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
        layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: full)
        layout.removeTemporaryAttribute(.underlineColor, forCharacterRange: full)

        let text = storage.string as NSString
        let secondary = NSColor(palette.textSecondary)
        let brand = NSColor(palette.brand)
        let brandInk = NSColor(palette.brandInk)
        let accentBackground = NSColor(palette.softSurface)

        let lineRegex = try? NSRegularExpression(pattern: "(?m)^(#{1,3})\\s.*$")
        lineRegex?.enumerateMatches(in: text as String, range: full) { match, _, _ in
            guard let match else { return }
            layout.addTemporaryAttribute(.foregroundColor, value: NSColor(palette.textPrimary), forCharacterRange: match.range)
        }

        // Fenced code blocks.
        let fenceRegex = try? NSRegularExpression(pattern: "(?ms)^```[^\\n]*\\n.*?^```[ \\t]*$")
        fenceRegex?.enumerateMatches(in: text as String, range: full) { match, _, _ in
            guard let match else { return }
            layout.addTemporaryAttribute(.foregroundColor, value: secondary, forCharacterRange: match.range)
            layout.addTemporaryAttribute(.backgroundColor, value: accentBackground.withAlphaComponent(0.55), forCharacterRange: match.range)
        }

        let inlineCode = try? NSRegularExpression(pattern: "`[^`\\n]+`")
        inlineCode?.enumerateMatches(in: text as String, range: full) { match, _, _ in
            guard let match else { return }
            layout.addTemporaryAttribute(.backgroundColor, value: accentBackground, forCharacterRange: match.range)
        }

        let wikilink = try? NSRegularExpression(pattern: "\\[\\[[^\\]\\n]+\\]\\]")
        wikilink?.enumerateMatches(in: text as String, range: full) { match, _, _ in
            guard let match else { return }
            layout.addTemporaryAttribute(.foregroundColor, value: brandInk, forCharacterRange: match.range)
            layout.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: match.range)
            layout.addTemporaryAttribute(.underlineColor, value: brand.withAlphaComponent(0.35), forCharacterRange: match.range)
        }

        let tagRegex = try? NSRegularExpression(pattern: "(?:^|\\s)#[\\p{L}\\p{N}_/-]{2,}")
        tagRegex?.enumerateMatches(in: text as String, range: full) { match, _, _ in
            guard let match else { return }
            layout.addTemporaryAttribute(.foregroundColor, value: brand, forCharacterRange: match.range)
        }

        let markers = try? NSRegularExpression(pattern: "(?m)^(\\s*(?:#{1,6}|>|[-*+]|\\d+\\.|\\[[ xX]\\])\\s?)")
        markers?.enumerateMatches(in: text as String, range: full) { match, _, _ in
            guard let match else { return }
            layout.addTemporaryAttribute(.foregroundColor, value: brand.withAlphaComponent(0.7), forCharacterRange: match.range)
        }

        let emphasis = try? NSRegularExpression(pattern: "(\\*\\*|__|~~|==|\\$\\$?)")
        emphasis?.enumerateMatches(in: text as String, range: full) { match, _, _ in
            guard let match else { return }
            layout.addTemporaryAttribute(.foregroundColor, value: secondary.withAlphaComponent(0.6), forCharacterRange: match.range)
        }
    }

    static func continueMarkdownList(in textView: NSTextView,
                                     replace: (NSRange, String) -> Void) -> ListContinueResult {
        let ns = textView.string as NSString
        let selection = textView.selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        var line = ns.substring(with: lineRange)
        if line.hasSuffix("\n") { line.removeLast() }
        let patterns = ["^(\\s*)- \\[ \\] ", "^(\\s*)- \\[x\\] ", "^(\\s*)[-*+] ", "^(\\s*)\\d+\\. ", "^(\\s*)> "]
        for (index, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { continue }
            let prefixRange = match.range
            let prefix = (line as NSString).substring(with: prefixRange)
            let content = (line as NSString).substring(from: NSMaxRange(prefixRange))
            if content.trimmingCharacters(in: .whitespaces).isEmpty {
                // Empty item: clear the marker instead of creating a new one.
                let fullRange = NSRange(location: lineRange.location, length: (line as NSString).length)
                replace(fullRange, "")
                return .clearedEmptyItem(lineRange: fullRange)
            }
            var nextPrefix = prefix
            if index == 3, let number = Int(String(prefix.trimmingCharacters(in: .whitespaces).dropLast())) {
                nextPrefix = prefix.replacingOccurrences(of: "\(number).", with: "\(number + 1).")
            }
            if index == 1 { nextPrefix = prefix.replacingOccurrences(of: "[x]", with: "[ ]") }
            textView.insertText("\n" + nextPrefix, replacementRange: selection)
            return .continued
        }
        return .notHandled
    }
}

private final class MarkdownEditorPlaceholderField: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct MarkdownTextEditor: NSViewRepresentable {
    @Binding var text: String
    let palette: ThemePalette
    let fontSize: CGFloat
    let lineHeight: CGFloat
    let design: EditorFontDesign
    let spellCheck: Bool
    let controller: EditorController
    let onTextChange: (String) -> Void
    var onSelectionChange: ((NSRange) -> Void)? = nil
    var documentHeader: AnyView? = nil
    var headerKey: AnyHashable? = nil
    var contentMaxWidth: CGFloat? = nil
    var horizontalPadding: CGFloat = 56

    struct StyleKey: Equatable {
        let fontSize: CGFloat
        let lineHeight: CGFloat
        let design: EditorFontDesign
        let spellCheck: Bool
        let palette: ThemePalette
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> MarkdownEditorScrollView {
        let scrollView = MarkdownEditorScrollView(frame: .zero)
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.contentView.drawsBackground = false

        let textView = scrollView.editorDocument.textView
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = []
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = spellCheck
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true

        applyBaseStyleProperties(to: textView)
        let attrs = baseAttributes()
        textView.delegate = context.coordinator
        if let sourceTextView = textView as? MarkdownSourceTextView {
            sourceTextView.onUnmarkText = { [weak coordinator = context.coordinator] in
                coordinator?.handleUnmarkText()
            }
            sourceTextView.onCommitShortcut = nil
        }
        textView.string = text
        if let storage = textView.textStorage, storage.length > 0 {
            storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
        }
        textView.setSelectedRange(NSRange(location: 0, length: 0))

        scrollView.editorDocument.update(header: documentHeader,
                                         headerKey: headerKey,
                                         contentMaxWidth: contentMaxWidth,
                                         horizontalPadding: horizontalPadding,
                                         placeholderFont: editorFont(size: fontSize),
                                         placeholderColor: NSColor(palette.textSecondary).withAlphaComponent(0.65))

        context.coordinator.textView = textView
        context.coordinator.scrollView = scrollView
        context.coordinator.parent = self
        context.coordinator.lastModelText = text
        context.coordinator.lastStyleKey = currentStyleKey()
        bindController(textView: textView, coordinator: context.coordinator)
        context.coordinator.applyStyling()
        scrollView.layoutDocument()
        return scrollView
    }

    func updateNSView(_ scrollView: MarkdownEditorScrollView, context: Context) {
        let textView = scrollView.editorDocument.textView
        context.coordinator.parent = self
        bindController(textView: textView, coordinator: context.coordinator)

        if textView.isComposingIME {
            return
        }

        var textReplaced = false
        let modelChangedExternally = text != context.coordinator.lastModelText
        if textView.string != text && modelChangedExternally {
            context.coordinator.cancelPendingWork()
            let selection = textView.selectedRange()
            context.coordinator.highlighting = true
            textView.string = text
            applyBaseStyleProperties(to: textView)
            let attrs = baseAttributes()
            if let storage = textView.textStorage, storage.length > 0 {
                storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
            }
            let ns = textView.string as NSString
            let safeLocation = min(max(0, selection.location), ns.length)
            let safeLength = min(max(0, selection.length), ns.length - safeLocation)
            textView.setSelectedRange(NSRange(location: safeLocation, length: safeLength))
            context.coordinator.highlighting = false
            context.coordinator.lastModelText = text
            context.coordinator.hasPendingLocalSync = false
            textReplaced = true
        } else if text == textView.string {
            context.coordinator.lastModelText = text
            context.coordinator.hasPendingLocalSync = false
        }

        let styleKey = currentStyleKey()
        let styleChanged = styleKey != context.coordinator.lastStyleKey
        if styleChanged {
            let attrs = baseAttributes()
            textView.isContinuousSpellCheckingEnabled = spellCheck
            applyBaseStyleProperties(to: textView)
            if let storage = textView.textStorage, storage.length > 0 {
                let selection = textView.selectedRange()
                context.coordinator.highlighting = true
                storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
                textView.setSelectedRange(selection)
                context.coordinator.highlighting = false
            }
            context.coordinator.lastStyleKey = styleKey
        }

        scrollView.editorDocument.update(header: documentHeader,
                                         headerKey: headerKey,
                                         contentMaxWidth: contentMaxWidth,
                                         horizontalPadding: horizontalPadding,
                                         placeholderFont: editorFont(size: fontSize),
                                         placeholderColor: NSColor(palette.textSecondary).withAlphaComponent(0.65))
        if textReplaced || styleChanged {
            context.coordinator.applyStyling()
        }
        if textReplaced || styleChanged || scrollView.editorDocument.needsLayoutUpdate(
            contentMaxWidth: contentMaxWidth,
            horizontalPadding: horizontalPadding,
            headerKey: headerKey
        ) {
            scrollView.layoutDocument()
        }
    }

    private func bindController(textView: NSTextView, coordinator: Coordinator) {
        controller.textView = textView
        controller.onChange = onTextChange
        controller.onFlushPendingEdits = { [weak coordinator] in
            coordinator?.flushPendingEditsImmediately()
        }
        controller.fullTextProvider = nil
        controller.globalSelectionProvider = nil
        controller.replaceGlobalRangeHandler = nil
        controller.replaceAllHandler = nil
        controller.richFormatHandler = nil
        controller.richInsertHandler = nil
        EditorController.active = controller
    }

    private func currentStyleKey() -> StyleKey {
        StyleKey(fontSize: fontSize,
                 lineHeight: lineHeight,
                 design: design,
                 spellCheck: spellCheck,
                 palette: palette)
    }

    private func applyBaseStyleProperties(to textView: NSTextView) {
        MarkdownEditorStyling.applyBaseProperties(to: textView,
                                                  fontSize: fontSize,
                                                  lineHeight: lineHeight,
                                                  design: design,
                                                  palette: palette)
    }

    private func baseAttributes() -> [NSAttributedString.Key: Any] {
        MarkdownEditorStyling.baseAttributes(fontSize: fontSize,
                                             lineHeight: lineHeight,
                                             design: design,
                                             palette: palette)
    }

    private func editorFont(size: CGFloat) -> NSFont {
        MarkdownEditorStyling.font(size: size, design: design)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownTextEditor
        weak var textView: NSTextView?
        weak var scrollView: MarkdownEditorScrollView?
        var lastModelText: String = ""
        var hasPendingLocalSync = false
        var lastStyleKey: StyleKey?
        var highlighting = false
        private var pendingSyncWorkItem: DispatchWorkItem?

        init(_ parent: MarkdownTextEditor) {
            self.parent = parent
        }

        deinit {
            pendingSyncWorkItem?.cancel()
        }

        func cancelPendingWork() {
            pendingSyncWorkItem?.cancel()
            pendingSyncWorkItem = nil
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

        func flushPendingEditsImmediately() {
            cancelPendingWork()
            guard let textView, !highlighting, !textView.isComposingIME else { return }
            let current = textView.string
            hasPendingLocalSync = false
            let changed = current != lastModelText
            if changed {
                lastModelText = current
                parent.onTextChange(current)
            }
            applyStyling()
            scrollView?.editorDocument.updatePlaceholderVisibility()
            if changed {
                scrollView?.layoutDocument()
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, !highlighting else { return }
            scrollView?.editorDocument.updatePlaceholderVisibility()
            if textView.isComposingIME {
                cancelPendingWork()
                return
            }
            scheduleCoalescedSync()
        }

        func textDidEndEditing(_ notification: Notification) {
            flushPendingEditsImmediately()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView else { return }
            parent.onSelectionChange?(textView.selectedRange())
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() {
                return false
            }
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                textView.insertText("  ", replacementRange: textView.selectedRange())
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let result = MarkdownEditorStyling.continueMarkdownList(in: textView) { range, replacement in
                    parent.controller.replace(range: range, with: replacement)
                }
                switch result {
                case .continued, .clearedEmptyItem:
                    return true
                case .notHandled:
                    return false
                }
            }
            return false
        }

        func applyStyling() {
            guard let textView, !textView.isComposingIME else { return }
            highlighting = true
            defer { highlighting = false }
            MarkdownEditorStyling.applySyntaxHighlight(to: textView, palette: parent.palette)
        }
    }
}
