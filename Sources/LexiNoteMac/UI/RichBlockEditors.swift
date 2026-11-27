import SwiftUI
import AppKit

// MARK: - Rich block inline & block toolbar

struct RichBlockToolbar: View {
    @Environment(\.lexiPalette) private var palette
    let blockTitle: String
    let selectionState: RichToolbarSelectionState
    let onInlineCommand: (EditorCommand) -> Void
    let onBlockCommand: (EditorCommand) -> Void
    let onToggleRawSource: () -> Void
    let onFinish: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Button("正文段落") { onBlockCommand(.headingClear) }
                Divider()
                Button("一级标题 H1") { onBlockCommand(.h1) }
                Button("二级标题 H2") { onBlockCommand(.h2) }
                Button("三级标题 H3") { onBlockCommand(.h3) }
                Divider()
                Button("无序列表") { onBlockCommand(.bullet) }
                Button("有序列表") { onBlockCommand(.ordered) }
                Button("待办清单") { onBlockCommand(.todo) }
                Divider()
                Button("引用块") { onBlockCommand(.quote) }
                Button("提示框") { onBlockCommand(.callout) }
                Button("表格") { onBlockCommand(.table) }
                Button("代码块") { onBlockCommand(.code) }
                Button("数学公式") { onBlockCommand(.formula) }
            } label: {
                HStack(spacing: 4) {
                    Text(blockTitle)
                        .font(.system(size: 10.5, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(palette.brandInk)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(palette.workspaceSelection))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Divider()
                .frame(height: 12)

            HStack(spacing: 3) {
                formatButton(label: "B", bold: true, active: selectionState.bold) {
                    onInlineCommand(.bold)
                }
                formatButton(label: "I", italic: true, active: selectionState.italic) {
                    onInlineCommand(.italic)
                }
                formatButton(label: "S", strike: true, active: selectionState.strike) {
                    onInlineCommand(.strike)
                }
                formatButton(label: "高亮", active: selectionState.highlight) {
                    onInlineCommand(.highlight)
                }
                formatButton(label: "代码", mono: true, active: selectionState.inlineCode) {
                    onInlineCommand(.inlineCode)
                }
                formatButton(label: "清除", active: false) {
                    onInlineCommand(.clearFormat)
                }
            }

            Spacer(minLength: 8)

            Button(action: onToggleRawSource) {
                Text("源码")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(palette.workspacePage))
                    .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))
            }
            .buttonStyle(.plain)

            Button(action: onFinish) {
                Text("完成")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(Capsule().fill(palette.workspaceSelection))
            }
            .buttonStyle(.plain)
        }
    }

    private func formatButton(label: String,
                              bold: Bool = false,
                              italic: Bool = false,
                              strike: Bool = false,
                              mono: Bool = false,
                              active: Bool,
                              action: @escaping () -> Void) -> some View {
        let baseFont: Font = mono
            ? .system(size: 10.5, weight: .medium, design: .monospaced)
            : .system(size: 11, weight: bold ? .bold : .medium)
        return Button(action: action) {
            Text(label)
                .font(baseFont)
                .italic(italic)
                .strikethrough(strike)
                .foregroundStyle(active ? palette.brandInk : palette.textSecondary)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(active ? palette.workspaceSelection : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Visual List Editor (Bullet / Ordered / Todo)

struct RichListBlockEditorView: View {
    @Environment(\.lexiPalette) private var palette
    let rawSource: String
    let fontSize: CGFloat
    let lineHeight: CGFloat
    let design: EditorFontDesign
    let spellCheck: Bool
    let controller: EditorController
    @ObservedObject var session: LiveEditorSession
    let onContentChange: (String) -> Void
    let onToggleRawSource: () -> Void
    let onFinish: () -> Void

    @State private var items: [RichListItemDraft] = []
    @State private var lastSerialized: String = ""
    @State private var rowHeights: [UUID: CGFloat] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("列表")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)

                modeChip("无序") { switchListMode(.bullet) }
                modeChip("有序") { switchListMode(.ordered(1)) }
                modeChip("待办") { switchListMode(.todo(checked: false)) }

                Spacer(minLength: 8)

                Button {
                    appendNewItem()
                } label: {
                    Text("+ 项")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.brandInk)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Capsule().fill(palette.workspaceSelection))
                }
                .buttonStyle(.plain)

                Button("源码", action: onToggleRawSource)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspacePage))
                    .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))

                Button("完成", action: onFinish)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspaceSelection))
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    listRow(index: index, item: item)
                }
            }
        }
        .onAppear {
            syncFromSourceIfNeeded(rawSource, force: true)
        }
        .onChange(of: rawSource) { _, next in
            syncFromSourceIfNeeded(next, force: false)
        }
    }

    @ViewBuilder
    private func listRow(index: Int, item: RichListItemDraft) -> some View {
        let isFocusedRow = min(max(0, session.activeListItemIndex), max(0, items.count - 1)) == index
        let isTodoChecked: Bool = {
            if case .todo(let checked) = item.marker { return checked }
            return false
        }()
        let rowHeightBinding = Binding<CGFloat>(
            get: { max(26, rowHeights[item.id] ?? 28) },
            set: { newValue in
                if abs((rowHeights[item.id] ?? 0) - newValue) > 0.5 {
                    rowHeights[item.id] = newValue
                }
            }
        )
        let itemTextBinding = Binding<String>(
            get: {
                guard index < items.count else { return item.markdown }
                return items[index].markdown
            },
            set: { updatedMarkdown in
                commitItemMarkdown(at: index, markdown: updatedMarkdown)
            }
        )

        HStack(alignment: .top, spacing: 8) {
            leadingMarker(at: index, item: item)
                .padding(.top, 3)

            InlineMarkdownBlockEditor(
                text: itemTextBinding,
                measuredHeight: rowHeightBinding,
                sessionID: session.editorSessionID,
                activeKind: .list,
                focusToken: isFocusedRow ? session.focusToken : item.id,
                pendingSelection: isFocusedRow ? session.pendingSelection : NSRange(location: (item.markdown as NSString).length, length: 0),
                palette: palette,
                fontSize: fontSize,
                lineHeight: lineHeight,
                design: design,
                spellCheck: spellCheck,
                controller: controller,
                session: session,
                onContentChange: onContentChange,
                onAdvanceNewBlock: { _, _ in
                    exitListToNewParagraph()
                },
                onMoveUp: {
                    if index > 0 {
                        focusRow(index - 1, caretAtEnd: true)
                        return true
                    }
                    return session.navigateToPreviousBlock()
                },
                onMoveDown: {
                    if index + 1 < items.count {
                        focusRow(index + 1, caretAtEnd: true)
                        return true
                    }
                    return session.navigateToNextBlock()
                },
                onMergeWithPrevious: {
                    mergeOrOutdentRow(at: index)
                },
                onFinishEditing: onFinish,
                onBlurFinish: { _ in },
                richFlavor: .listItem(struck: isTodoChecked),
                bindAsPrimaryController: isFocusedRow,
                suppressBlurFinish: true,
                onFocusRow: {
                    if session.activeListItemIndex != index {
                        session.activeListItemIndex = index
                    }
                },
                onCommitInline: { updatedMarkdown in
                    commitItemMarkdown(at: index, markdown: updatedMarkdown)
                },
                onRichBlockTransform: { draft, caretOffset in
                    session.transformActiveBlock(to: draft,
                                                 richSelection: NSRange(location: caretOffset, length: 0),
                                                 onContentChange: onContentChange)
                },
                onInsertNewlineOverride: { textView in
                    handleEnterInRow(at: index, textView: textView)
                },
                onTabOverride: { isBacktab in
                    adjustIndent(at: index, delta: isBacktab ? -1 : 1)
                    return true
                },
                onBackspaceAtStartOverride: {
                    mergeOrOutdentRow(at: index)
                },
                onSelectionFlagsChange: { flags in
                    session.toolbarSelectionState = flags
                }
            )
            .frame(height: rowHeightBinding.wrappedValue)
        }
        .padding(.leading, CGFloat(item.depth) * 18)
    }

    @ViewBuilder
    private func leadingMarker(at index: Int, item: RichListItemDraft) -> some View {
        switch item.marker {
        case .bullet:
            Text("•")
                .font(.system(size: fontSize, weight: .bold))
                .foregroundStyle(palette.brand)
                .frame(width: 18, alignment: .center)
        case .ordered(let n):
            Text("\(n).")
                .font(.system(size: max(12, fontSize - 1), weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.textSecondary)
                .frame(minWidth: 22, alignment: .trailing)
        case .todo(let checked):
            Button {
                guard index < items.count else { return }
                var next = items
                next[index].marker = .todo(checked: !checked)
                commitItems(next)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(checked ? palette.brand : Color.clear)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(checked ? palette.brand : palette.textSecondary.opacity(0.6), lineWidth: 1.2)
                        )
                        .frame(width: 15, height: 15)
                    if checked {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(palette.inverseText)
                    }
                }
                .frame(width: 18, height: 20)
            }
            .buttonStyle(.plain)
        }
    }

    private func modeChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(palette.textSecondary)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.workspacePage))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(palette.workspaceLine, lineWidth: 0.6))
    }

    private func syncFromSourceIfNeeded(_ source: String, force: Bool) {
        if !force && source == lastSerialized { return }
        if case .list(let parsed) = RichMarkdownCodec.parseBlock(source), !parsed.isEmpty {
            items = parsed
            lastSerialized = RichMarkdownCodec.serializeBlock(.list(items: parsed))
        } else if force {
            items = [RichListItemDraft(depth: 0, marker: .bullet, markdown: source)]
            lastSerialized = RichMarkdownCodec.serializeBlock(.list(items: items))
        }
    }

    private func commitItems(_ nextItems: [RichListItemDraft]) {
        items = nextItems
        let serialized = RichMarkdownCodec.serializeBlock(.list(items: nextItems))
        lastSerialized = serialized
        session.updateActiveBlockText(serialized, onContentChange: onContentChange)
    }

    private func commitItemMarkdown(at index: Int, markdown: String) {
        guard index >= 0 && index < items.count else { return }
        var next = items
        var item = next[index]
        if case .bullet = item.marker {
            if markdown.hasPrefix("[ ] ") {
                item.marker = .todo(checked: false)
                item.markdown = String(markdown.dropFirst(4))
            } else if markdown.hasPrefix("[x] ") || markdown.hasPrefix("[X] ") {
                item.marker = .todo(checked: true)
                item.markdown = String(markdown.dropFirst(4))
            } else {
                item.markdown = markdown
            }
        } else {
            item.markdown = markdown
        }
        next[index] = item
        commitItems(next)
    }

    private func switchListMode(_ target: RichListMarkerKind) {
        var next = items
        var counter = 1
        for i in next.indices {
            switch target {
            case .bullet:
                next[i].marker = .bullet
            case .ordered:
                next[i].marker = .ordered(counter)
                counter += 1
            case .todo(let checked):
                if case .todo(let existingChecked) = next[i].marker {
                    next[i].marker = .todo(checked: existingChecked)
                } else {
                    next[i].marker = .todo(checked: checked)
                }
            }
        }
        commitItems(next)
    }

    private func appendNewItem() {
        var next = items
        let template = next.last ?? RichListItemDraft(depth: 0, marker: .bullet, markdown: "")
        let marker = nextSiblingMarker(after: template.marker)
        next.append(RichListItemDraft(depth: template.depth, marker: marker, markdown: ""))
        commitItems(next)
        focusRow(next.count - 1, caretAtEnd: false)
    }

    private func nextSiblingMarker(after marker: RichListMarkerKind) -> RichListMarkerKind {
        switch marker {
        case .bullet: return .bullet
        case .ordered(let n): return .ordered(n + 1)
        case .todo: return .todo(checked: false)
        }
    }

    private func handleEnterInRow(at index: Int, textView: NSTextView) -> Bool {
        guard index >= 0 && index < items.count else { return false }
        let current = items[index]
        let storage = textView.attributedString()
        let plainNS = storage.string as NSString

        if plainNS.length == 0 {
            if current.depth > 0 {
                adjustIndent(at: index, delta: -1)
                return true
            }
            if items.count == 1 {
                session.transformActiveBlock(to: .paragraph(markdown: ""),
                                             richSelection: NSRange(location: 0, length: 0),
                                             onContentChange: onContentChange)
                return true
            }
            if index == items.count - 1 {
                var trimmed = items
                trimmed.removeLast()
                commitItems(trimmed)
                exitListToNewParagraph()
                return true
            }
            var next = items
            next.remove(at: index)
            commitItems(next)
            focusRow(min(index, next.count - 1), caretAtEnd: true)
            return true
        }

        let sel = textView.selectedRange()
        let splitLoc = max(0, min(sel.location, plainNS.length))
        let headAttr = storage.attributedSubstring(from: NSRange(location: 0, length: splitLoc))
        let tailAttr = storage.attributedSubstring(from: NSRange(location: splitLoc, length: plainNS.length - splitLoc))
        let headMarkdown = RichMarkdownCodec.inlineMarkdown(from: headAttr)
        let tailMarkdown = RichMarkdownCodec.inlineMarkdown(from: tailAttr)

        var next = items
        next[index].markdown = headMarkdown
        let newItem = RichListItemDraft(depth: current.depth,
                                        marker: nextSiblingMarker(after: current.marker),
                                        markdown: tailMarkdown)
        next.insert(newItem, at: index + 1)
        commitItems(next)
        focusRow(index + 1, caretAtEnd: false)
        return true
    }

    private func adjustIndent(at index: Int, delta: Int) {
        guard index >= 0 && index < items.count else { return }
        let updatedDepth = max(0, min(4, items[index].depth + delta))
        guard updatedDepth != items[index].depth else { return }
        var next = items
        next[index].depth = updatedDepth
        commitItems(next)
    }

    private func mergeOrOutdentRow(at index: Int) -> Bool {
        guard index >= 0 && index < items.count else { return false }
        if items[index].depth > 0 {
            adjustIndent(at: index, delta: -1)
            return true
        }
        if index == 0 {
            if items.count == 1 {
                let md = items[0].markdown
                let plainLen = (RichMarkdownCodec.parseInlineRuns(md).map(\.text).joined() as NSString).length
                session.transformActiveBlock(to: .paragraph(markdown: md),
                                             richSelection: NSRange(location: 0, length: 0),
                                             onContentChange: onContentChange)
                _ = plainLen
                return true
            }
            return session.mergeWithPrevious(onContentChange: onContentChange)
        }
        var next = items
        let prevPlainLen = (RichMarkdownCodec.parseInlineRuns(next[index - 1].markdown).map(\.text).joined() as NSString).length
        next[index - 1].markdown += next[index].markdown
        next.remove(at: index)
        commitItems(next)
        session.activeListItemIndex = index - 1
        session.setRichFocusCaret(location: prevPlainLen)
        return true
    }

    private func focusRow(_ index: Int, caretAtEnd: Bool) {
        guard !items.isEmpty else { return }
        let clamped = max(0, min(index, items.count - 1))
        let plainLen = (RichMarkdownCodec.parseInlineRuns(items[clamped].markdown).map(\.text).joined() as NSString).length
        session.activeListItemIndex = clamped
        session.setRichFocusCaret(location: caretAtEnd ? plainLen : 0)
    }

    private func exitListToNewParagraph() {
        session.advanceToNewBlock(insertText: "\n\n",
                                  trimTrailingNewlineCount: 0,
                                  onContentChange: onContentChange)
    }
}

// MARK: - Visual Quote / Callout Editor

struct RichQuoteBlockEditorView: View {
    @Environment(\.lexiPalette) private var palette
    let rawSource: String
    let fontSize: CGFloat
    let lineHeight: CGFloat
    let design: EditorFontDesign
    let spellCheck: Bool
    let controller: EditorController
    @ObservedObject var session: LiveEditorSession
    let onContentChange: (String) -> Void
    let onToggleRawSource: () -> Void
    let onFinish: () -> Void

    @State private var editorHeight: CGFloat = 34
    @State private var calloutTitleText: String = ""
    @State private var lastCalloutSynced: String = ""

    private static let allKinds: [Callout.Kind] = [
        .note, .tip, .warning, .important, .caution, .question, .quote, .example
    ]

    private var parsed: (callout: Callout?, body: String) {
        if case .quote(let callout, let body) = RichMarkdownCodec.parseBlock(rawSource) {
            return (callout, body)
        }
        return (nil, rawSource)
    }

    var body: some View {
        let info = parsed
        let accent = calloutTint(info.callout?.kind)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let callout = info.callout {
                    Menu {
                        ForEach(Self.allKinds, id: \.self) { kind in
                            Button(kindLabel(kind)) {
                                let updated = Callout(kind: kind, title: calloutTitleText)
                                session.transformActiveBlock(to: .quote(callout: updated, bodyMarkdown: info.body),
                                                             onContentChange: onContentChange)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("✦ \(kindLabel(callout.kind))")
                                .font(.system(size: 10.5, weight: .semibold))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Capsule().fill(accent.opacity(palette.isDark ? 0.2 : 0.12)))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    TextField("提示框标题", text: $calloutTitleText)
                        .textFieldStyle(.plain)
                        .font(.system(size: max(12.5, fontSize - 1), weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .onChange(of: calloutTitleText) { _, newTitle in
                            guard let current = parsed.callout, newTitle != lastCalloutSynced else { return }
                            lastCalloutSynced = newTitle
                            let updated = Callout(kind: current.kind, title: newTitle)
                            let serialized = RichMarkdownCodec.serializeBlock(.quote(callout: updated, bodyMarkdown: parsed.body))
                            session.updateActiveBlockText(serialized, onContentChange: onContentChange)
                        }
                } else {
                    Text("引用块")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.brandInk)
                }

                Spacer(minLength: 8)

                Button {
                    if let callout = info.callout {
                        let _ = callout
                        session.transformActiveBlock(to: .quote(callout: nil, bodyMarkdown: info.body),
                                                     onContentChange: onContentChange)
                    } else {
                        let created = Callout(kind: .note, title: "要点")
                        calloutTitleText = created.title
                        lastCalloutSynced = created.title
                        session.transformActiveBlock(to: .quote(callout: created, bodyMarkdown: info.body),
                                                     onContentChange: onContentChange)
                    }
                } label: {
                    Text(info.callout == nil ? "转为提示框" : "转为普通引用")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(Capsule().fill(palette.workspacePage))
                        .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))
                }
                .buttonStyle(.plain)

                Button("源码", action: onToggleRawSource)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspacePage))
                    .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))

                Button("完成", action: onFinish)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspaceSelection))
            }

            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(accent.opacity(0.7))
                    .frame(width: 3)

                let bodyBinding = Binding<String>(
                    get: { parsed.body },
                    set: { newBody in
                        let serialized = RichMarkdownCodec.serializeBlock(.quote(callout: parsed.callout, bodyMarkdown: newBody))
                        session.updateActiveBlockText(serialized, onContentChange: onContentChange)
                    }
                )

                InlineMarkdownBlockEditor(
                    text: bodyBinding,
                    measuredHeight: $editorHeight,
                    sessionID: session.editorSessionID,
                    activeKind: .quote,
                    focusToken: session.focusToken,
                    pendingSelection: session.pendingSelection,
                    palette: palette,
                    fontSize: fontSize,
                    lineHeight: lineHeight,
                    design: design,
                    spellCheck: spellCheck,
                    controller: controller,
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
                    onFinishEditing: onFinish,
                    onBlurFinish: { _ in },
                    richFlavor: .quote,
                    suppressBlurFinish: true,
                    onCommitInline: { newBody in
                        let serialized = RichMarkdownCodec.serializeBlock(.quote(callout: parsed.callout, bodyMarkdown: newBody))
                        session.updateActiveBlockText(serialized, onContentChange: onContentChange)
                    },
                    onRichBlockTransform: { draft, caret in
                        session.transformActiveBlock(to: draft,
                                                     richSelection: NSRange(location: caret, length: 0),
                                                     onContentChange: onContentChange)
                    },
                    onBackspaceAtStartOverride: {
                        guard parsed.callout == nil else { return false }
                        session.transformActiveBlock(to: .paragraph(markdown: parsed.body),
                                                     richSelection: NSRange(location: 0, length: 0),
                                                     onContentChange: onContentChange)
                        return true
                    },
                    onSelectionFlagsChange: { flags in
                        session.toolbarSelectionState = flags
                    }
                )
                .frame(height: max(30, editorHeight))
            }
        }
        .onAppear {
            let title = info.callout?.title ?? ""
            calloutTitleText = title
            lastCalloutSynced = title
        }
        .onChange(of: rawSource) { _, _ in
            let title = parsed.callout?.title ?? ""
            if title != lastCalloutSynced {
                calloutTitleText = title
                lastCalloutSynced = title
            }
        }
    }

    private func calloutTint(_ kind: Callout.Kind?) -> Color {
        guard let kind else { return palette.brand }
        switch kind {
        case .tip: return palette.success
        case .warning, .caution: return palette.warning
        case .important, .note, .example: return palette.brand
        case .question: return palette.brandInk
        case .quote: return palette.textSecondary
        }
    }

    private func kindLabel(_ kind: Callout.Kind) -> String {
        kind.rawValue.uppercased()
    }
}

// MARK: - Visual Table Editor

struct RichTableBlockEditorView: View {
    @Environment(\.lexiPalette) private var palette
    let rawSource: String
    let fontSize: CGFloat
    @ObservedObject var session: LiveEditorSession
    let onContentChange: (String) -> Void
    let onToggleRawSource: () -> Void
    let onFinish: () -> Void

    @State private var headers: [String] = ["列 1", "列 2"]
    @State private var alignments: [TableColumnAlignment] = [.left, .left]
    @State private var rows: [[String]] = [["", ""]]
    @State private var lastSerialized: String = ""
    @State private var selectedRow: Int = 0
    @State private var selectedCol: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text("表格")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)

                tableAction("+ 行") {
                    let bodyAfter = max(0, selectedRow)
                    applyMutation(.addRow(after: bodyAfter))
                }
                tableAction("删行") {
                    if selectedRow > 0 && rows.count > 0 {
                        applyMutation(.deleteRow(at: selectedRow))
                        selectedRow = min(selectedRow, rows.count)
                    }
                }
                tableAction("+ 列") {
                    applyMutation(.addColumn(after: selectedCol))
                }
                tableAction("删列") {
                    if headers.count > 1 {
                        applyMutation(.deleteColumn(at: selectedCol))
                        selectedCol = max(0, min(selectedCol, headers.count - 1))
                    }
                }

                Divider().frame(height: 12)

                alignChip("左", align: .left)
                alignChip("中", align: .center)
                alignChip("右", align: .right)

                Spacer(minLength: 8)

                Button("源码", action: onToggleRawSource)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspacePage))
                    .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))

                Button("完成", action: onFinish)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspaceSelection))
            }

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(spacing: 0) {
                    // Header row
                    HStack(spacing: 0) {
                        ForEach(headers.indices, id: \.self) { col in
                            tableCell(row: 0, col: col, text: headers[col], isHeader: true)
                        }
                    }

                    // Body rows
                    ForEach(rows.indices, id: \.self) { rowIdx in
                        HStack(spacing: 0) {
                            ForEach(headers.indices, id: \.self) { col in
                                let val = col < rows[rowIdx].count ? rows[rowIdx][col] : ""
                                tableCell(row: rowIdx + 1, col: col, text: val, isHeader: false)
                            }
                        }
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(palette.divider, lineWidth: 0.8)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .onAppear { syncFromSource(rawSource, force: true) }
        .onChange(of: rawSource) { _, next in syncFromSource(next, force: false) }
    }

    private func tableCell(row: Int, col: Int, text: String, isHeader: Bool) -> some View {
        let align = col < alignments.count ? alignments[col] : .left
        let textAlignment: TextAlignment = align == .center ? .center : (align == .right ? .trailing : .leading)
        let selected = selectedRow == row && selectedCol == col
        let binding = Binding<String>(
            get: {
                if row == 0 {
                    return col < headers.count ? headers[col] : ""
                }
                let r = row - 1
                guard r >= 0 && r < rows.count && col < rows[r].count else { return "" }
                return rows[r][col]
            },
            set: { updated in
                applyMutation(.updateCell(row: row, column: col, text: updated))
            }
        )

        return TextField(isHeader ? "表头" : "单元格", text: binding)
            .textFieldStyle(.plain)
            .multilineTextAlignment(textAlignment)
            .font(.system(size: max(12.5, fontSize - 1), weight: isHeader ? .semibold : .regular))
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(width: 148, alignment: align == .center ? .center : (align == .right ? .trailing : .leading))
            .background(
                isHeader
                    ? palette.brandSoft.opacity(palette.isDark ? 0.5 : 0.9)
                    : (row % 2 == 0 ? palette.softSurface.opacity(palette.isDark ? 0.25 : 0.35) : palette.surface)
            )
            .overlay(
                Rectangle()
                    .stroke(selected ? palette.brand : palette.divider.opacity(0.65), lineWidth: selected ? 1.2 : 0.6)
            )
            .onTapGesture {
                selectedRow = row
                selectedCol = col
            }
    }

    private func tableAction(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(palette.textSecondary)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.workspacePage))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(palette.workspaceLine, lineWidth: 0.6))
    }

    private func alignChip(_ label: String, align: TableColumnAlignment) -> some View {
        let active = selectedCol < alignments.count && alignments[selectedCol] == align
        return Button(label) {
            applyMutation(.align(column: selectedCol, alignment: align))
        }
        .buttonStyle(.plain)
        .font(.system(size: 10.5, weight: active ? .bold : .medium))
        .foregroundStyle(active ? palette.brandInk : palette.textSecondary)
        .padding(.horizontal, 6)
        .frame(height: 20)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(active ? palette.workspaceSelection : palette.workspacePage))
    }

    private func syncFromSource(_ source: String, force: Bool) {
        if !force && source == lastSerialized { return }
        if case .table(let h, let a, let r) = RichMarkdownCodec.parseBlock(source) {
            headers = h
            alignments = a
            rows = r
            lastSerialized = RichMarkdownCodec.serializeBlock(.table(headers: h, alignments: a, rows: r))
        }
    }

    private func applyMutation(_ mutation: RichMarkdownCodec.TableMutation) {
        let res = RichMarkdownCodec.mutateTable(headers: headers, alignments: alignments, rows: rows, mutation: mutation)
        headers = res.headers
        alignments = res.alignments
        rows = res.rows
        let serialized = RichMarkdownCodec.serializeBlock(.table(headers: headers, alignments: alignments, rows: rows))
        lastSerialized = serialized
        session.updateActiveBlockText(serialized, onContentChange: onContentChange)
    }
}

// MARK: - Fence-Free Code Block Editor

struct RichCodeBlockEditorView: View {
    @Environment(\.lexiPalette) private var palette
    let rawSource: String
    let fontSize: CGFloat
    let lineHeight: CGFloat
    let spellCheck: Bool
    let controller: EditorController
    @ObservedObject var session: LiveEditorSession
    let onContentChange: (String) -> Void
    let onToggleRawSource: () -> Void
    let onFinish: () -> Void

    @State private var editorHeight: CGFloat = 68
    @State private var languageText: String = ""
    @State private var lastLanguageSynced: String = ""

    private static let presets = [
        "plain", "swift", "typescript", "javascript", "python",
        "rust", "go", "json", "bash", "sql", "html", "css", "markdown", "yaml"
    ]

    private var parsedFence: CodeFenceDraft {
        if case .code(let fence) = RichMarkdownCodec.parseBlock(rawSource) {
            return fence
        }
        return CodeFenceDraft(marker: "```", language: "", extra: "", body: rawSource, closed: true, newline: "\n")
    }

    var body: some View {
        let fence = parsedFence

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("代码块")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)

                Menu {
                    ForEach(Self.presets, id: \.self) { lang in
                        Button(lang == "plain" ? "纯文本 (plain)" : lang) {
                            var next = fence
                            next.language = lang == "plain" ? "" : lang
                            languageText = next.language
                            lastLanguageSynced = next.language
                            let serialized = RichMarkdownCodec.serializeBlock(.code(next))
                            session.updateActiveBlockText(serialized, onContentChange: onContentChange)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(fence.language.isEmpty ? "plain" : fence.language)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspacePage))
                    .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                TextField("语言标识", text: $languageText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 90)
                    .onChange(of: languageText) { _, nextLang in
                        guard nextLang != lastLanguageSynced else { return }
                        lastLanguageSynced = nextLang
                        var next = parsedFence
                        next.language = nextLang.trimmingCharacters(in: .whitespacesAndNewlines)
                        let serialized = RichMarkdownCodec.serializeBlock(.code(next))
                        session.updateActiveBlockText(serialized, onContentChange: onContentChange)
                    }

                Spacer(minLength: 8)

                Button("源码", action: onToggleRawSource)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspacePage))
                    .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))

                Button("完成", action: onFinish)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspaceSelection))
            }

            let bodyBinding = Binding<String>(
                get: { parsedFence.body },
                set: { updatedBody in
                    var next = parsedFence
                    next.body = updatedBody
                    next.closed = true
                    let serialized = RichMarkdownCodec.serializeBlock(.code(next))
                    session.updateActiveBlockText(serialized, onContentChange: onContentChange)
                }
            )

            InlineMarkdownBlockEditor(
                text: bodyBinding,
                measuredHeight: $editorHeight,
                sessionID: session.editorSessionID,
                activeKind: .code,
                focusToken: session.focusToken,
                pendingSelection: session.pendingSelection,
                palette: palette,
                fontSize: max(12.5, fontSize - 1.5),
                lineHeight: max(1.35, lineHeight - 0.1),
                design: .mono,
                spellCheck: false,
                controller: controller,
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
                onFinishEditing: onFinish,
                onBlurFinish: { _ in },
                richFlavor: .rawSource,
                suppressBlurFinish: true,
                onCommitInline: { updatedBody in
                    var next = parsedFence
                    next.body = updatedBody
                    next.closed = true
                    let serialized = RichMarkdownCodec.serializeBlock(.code(next))
                    session.updateActiveBlockText(serialized, onContentChange: onContentChange)
                }
            )
            .frame(height: max(56, editorHeight))
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.surface))
        }
        .onAppear {
            languageText = fence.language
            lastLanguageSynced = fence.language
        }
        .onChange(of: rawSource) { _, _ in
            let lang = parsedFence.language
            if lang != lastLanguageSynced {
                languageText = lang
                lastLanguageSynced = lang
            }
        }
    }
}

// MARK: - Delimiter-Free Math Formula Editor with Live Preview

struct RichMathBlockEditorView: View {
    @Environment(\.lexiPalette) private var palette
    let rawSource: String
    let fontSize: CGFloat
    let lineHeight: CGFloat
    let controller: EditorController
    @ObservedObject var session: LiveEditorSession
    @Binding var copiedBlock: String?
    let onContentChange: (String) -> Void
    let onToggleRawSource: () -> Void
    let onFinish: () -> Void

    @State private var editorHeight: CGFloat = 48

    private var parsedMath: MathFenceDraft {
        if case .math(let math) = RichMarkdownCodec.parseBlock(rawSource) {
            return math
        }
        return MathFenceDraft(opener: "$$", closer: "$$", body: rawSource, multiline: true, newline: "\n")
    }

    var body: some View {
        let math = parsedMath

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("数学公式 (LaTeX)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                Spacer(minLength: 8)
                Button("源码", action: onToggleRawSource)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspacePage))
                    .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))
                Button("完成", action: onFinish)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspaceSelection))
            }

            if !math.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MathBlock(
                    formula: math.body,
                    blockID: "live-math-preview",
                    fontSize: max(16, fontSize * 1.12),
                    copiedBlock: $copiedBlock,
                    allowTextSelection: false
                )
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.surface.opacity(0.65)))
            }

            let bodyBinding = Binding<String>(
                get: { parsedMath.body },
                set: { updatedBody in
                    var next = parsedMath
                    next.body = updatedBody
                    next.multiline = true
                    let serialized = RichMarkdownCodec.serializeBlock(.math(next))
                    session.updateActiveBlockText(serialized, onContentChange: onContentChange)
                }
            )

            InlineMarkdownBlockEditor(
                text: bodyBinding,
                measuredHeight: $editorHeight,
                sessionID: session.editorSessionID,
                activeKind: .math,
                focusToken: session.focusToken,
                pendingSelection: session.pendingSelection,
                palette: palette,
                fontSize: max(12.5, fontSize - 1),
                lineHeight: lineHeight,
                design: .mono,
                spellCheck: false,
                controller: controller,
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
                onFinishEditing: onFinish,
                onBlurFinish: { _ in },
                richFlavor: .rawSource,
                suppressBlurFinish: true,
                onCommitInline: { updatedBody in
                    var next = parsedMath
                    next.body = updatedBody
                    next.multiline = true
                    let serialized = RichMarkdownCodec.serializeBlock(.math(next))
                    session.updateActiveBlockText(serialized, onContentChange: onContentChange)
                }
            )
            .frame(height: max(44, editorHeight))
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.surface))
        }
    }
}

// MARK: - Visual Image & Divider Block Editors

struct RichImageBlockEditorView: View {
    @Environment(\.lexiPalette) private var palette
    let rawSource: String
    let vaultURL: URL?
    @ObservedObject var session: LiveEditorSession
    let onContentChange: (String) -> Void
    let onToggleRawSource: () -> Void
    let onFinish: () -> Void

    @State private var altText: String = ""
    @State private var sourceText: String = ""
    @State private var lastSerialized: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("图片")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                Spacer(minLength: 8)
                Button("源码", action: onToggleRawSource)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspacePage))
                    .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))
                Button("完成", action: onFinish)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspaceSelection))
            }

            previewContent

            VStack(alignment: .leading, spacing: 6) {
                TextField("图片说明 (Alt)", text: $altText)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: altText) { _, _ in commitIfChanged() }
                TextField("图片地址或相对路径", text: $sourceText)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: sourceText) { _, _ in commitIfChanged() }
            }
        }
        .onAppear { syncFromSource(rawSource, force: true) }
        .onChange(of: rawSource) { _, next in syncFromSource(next, force: false) }
    }

    @ViewBuilder
    private var previewContent: some View {
        if let url = URL(string: sourceText), let scheme = url.scheme, scheme.hasPrefix("http") {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit().frame(maxHeight: 280).clipShape(RoundedRectangle(cornerRadius: 8))
                default:
                    placeholder
                }
            }
        } else if let resolved = resolveLocalURL(), let image = NSImage(contentsOf: resolved) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo")
                .foregroundStyle(palette.textSecondary)
            Text(sourceText.isEmpty ? "填写图片地址或附件路径以预览" : sourceText)
                .font(.system(size: 12))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.surface))
    }

    private func resolveLocalURL() -> URL? {
        guard let vaultURL else { return nil }
        let root = vaultURL.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let clean = sourceText.removingPercentEncoding ?? sourceText
        let direct = vaultURL.appendingPathComponent(clean).resolvingSymlinksInPath().standardizedFileURL
        var isDir: ObjCBool = false
        if direct.path.hasPrefix(rootPrefix),
           FileManager.default.fileExists(atPath: direct.path, isDirectory: &isDir),
           !isDir.boolValue {
            return direct
        }
        let stripped = clean.replacingOccurrences(of: "^(\\.\\./)+", with: "", options: .regularExpression)
        let nested = vaultURL.appendingPathComponent(stripped).resolvingSymlinksInPath().standardizedFileURL
        isDir = false
        if nested.path.hasPrefix(rootPrefix),
           FileManager.default.fileExists(atPath: nested.path, isDirectory: &isDir),
           !isDir.boolValue {
            return nested
        }
        return nil
    }

    private func syncFromSource(_ source: String, force: Bool) {
        if !force && source == lastSerialized { return }
        if case .image(let alt, let src) = RichMarkdownCodec.parseBlock(source) {
            altText = alt
            sourceText = src
            lastSerialized = RichMarkdownCodec.serializeBlock(.image(alt: alt, source: src))
        }
    }

    private func commitIfChanged() {
        let serialized = RichMarkdownCodec.serializeBlock(.image(alt: altText, source: sourceText))
        guard serialized != lastSerialized else { return }
        lastSerialized = serialized
        session.updateActiveBlockText(serialized, onContentChange: onContentChange)
    }
}

struct RichDividerBlockEditorView: View {
    @Environment(\.lexiPalette) private var palette
    @ObservedObject var session: LiveEditorSession
    let onContentChange: (String) -> Void
    let onToggleRawSource: () -> Void
    let onFinish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("分隔线")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                Spacer(minLength: 8)
                Button("下方新建段落") {
                    session.advanceToNewBlock(insertText: "\n\n",
                                              trimTrailingNewlineCount: 0,
                                              onContentChange: onContentChange)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.brandInk)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(palette.workspaceSelection))

                Button("删除") {
                    session.transformActiveBlock(to: .paragraph(markdown: ""),
                                                 richSelection: NSRange(location: 0, length: 0),
                                                 onContentChange: onContentChange)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.error)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(palette.error.opacity(0.12)))

                Button("源码", action: onToggleRawSource)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspacePage))
                    .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))

                Button("完成", action: onFinish)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.brandInk)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(palette.workspaceSelection))
            }

            Rectangle()
                .fill(palette.divider)
                .frame(height: 1.5)
                .padding(.vertical, 6)
        }
    }
}
