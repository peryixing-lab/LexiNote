import SwiftUI
import AppKit

struct NoteWorkspaceView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: SettingsStore
    let note: Note

    @Environment(\.lexiPalette) private var palette
    @Environment(\.lexiSnapshot) private var snapshotMode

    @StateObject private var editorController = EditorController()
    @StateObject private var liveSession = LiveEditorSession()
    @State private var mode: EditorPresentation
    @State private var findVisible = false
    @State private var findText = ""
    @State private var findMessage = ""
    @State private var jumpTarget: String?
    @State private var tagPopover = false
    @State private var newTag = ""
    @State private var showCapture = false
    @State private var prompt: PromptRequest?
    @FocusState private var findFocused: Bool

    private var currentNote: Note { model.note(note.id) ?? note }

    init(model: AppModel, settings: SettingsStore, note: Note) {
        self.model = model
        self.settings = settings
        self.note = note
        _mode = State(initialValue: model.presentationOverride ?? settings.preferredPresentation)
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                toolbar(paneWidth: geometry.size.width)
                safetyBanners
                if findVisible {
                    findBar
                }
                content(paneWidth: geometry.size.width)
                if settings.showStatusBar {
                    statusBar(paneWidth: geometry.size.width)
                }
            }
        }
        .background(palette.workspacePage)
        .onReceive(NotificationCenter.default.publisher(for: .lexiEditorCommand)) { notification in
            guard let command = notification.userInfo?["command"] as? String,
                  model.currentNote?.id == note.id else { return }
            handle(command: command)
        }
        .onReceive(NotificationCenter.default.publisher(for: .lexiFindInNote)) { _ in
            guard model.currentNote?.id == note.id else { return }
            openFind()
        }
        .onChange(of: model.pendingJump) { _, jump in
            guard let jump, jump.noteID == note.id else { return }
            if mode == .live {
                liveSession.finishEditing()
            }
            jumpTarget = jump.headingID
            if mode == .source {
                editorController.selectLine(jump.line)
            }
            model.pendingJump = nil
        }
        .sheet(isPresented: $showCapture) {
            QuickCaptureSheet(palette: palette) { text in
                insertCapture(text)
            }
        }
        .sheet(item: $prompt) { request in
            TextPromptSheet(request: request)
        }
        .popover(isPresented: $tagPopover, arrowEdge: .bottom) {
            tagEditor
        }
        .onAppear {
            LexiEditorBridge.shared.isCurrentNoteReading = (mode == .reading)
            liveSession.lastDocumentText = currentNote.content
            liveSession.noteTitle = currentNote.displayTitle
            liveSession.showTitleHeader = settings.editorShowTitle
            if mode == .live {
                liveSession.bind(controller: editorController) { updated in
                    model.updateNoteContent(note.id, content: updated)
                }
                if !snapshotMode && currentNote.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    liveSession.beginEditingEmptyIfNeeded(content: currentNote.content)
                }
            }
        }
        .onDisappear {
            editorController.flushPendingEdits()
            liveSession.finishEditing()
        }
        .onChange(of: mode) { oldMode, newMode in
            if oldMode == .live {
                liveSession.finishEditing()
            } else {
                editorController.flushPendingEdits()
            }
            LexiEditorBridge.shared.isCurrentNoteReading = (newMode == .reading)
            if newMode == .live {
                liveSession.lastDocumentText = currentNote.content
                liveSession.noteTitle = currentNote.displayTitle
                liveSession.showTitleHeader = settings.editorShowTitle
                liveSession.bind(controller: editorController) { updated in
                    model.updateNoteContent(note.id, content: updated)
                }
                if !snapshotMode && currentNote.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    liveSession.beginEditingEmptyIfNeeded(content: currentNote.content)
                }
            }
            model.plugins.notifyActiveLeafChanged()
        }
        .onChange(of: note.id) { _, _ in
            LexiEditorBridge.shared.isCurrentNoteReading = (mode == .reading)
            liveSession.finishEditing()
            liveSession.lastDocumentText = currentNote.content
            liveSession.noteTitle = currentNote.displayTitle
            liveSession.showTitleHeader = settings.editorShowTitle
        }
        .onChange(of: currentNote.content) { _, updatedContent in
            if mode == .live {
                liveSession.syncExternalContent(updatedContent, isComposingIME: editorController.textView?.hasMarkedText() == true)
            }
            let tv = editorController.textView
            let activelyEditingHere = (tv?.window?.isKeyWindow == true) || (tv?.hasMarkedText() == true)
            if !activelyEditingHere && model.noteConflict(for: note.id) == nil {
                model.acknowledgeExternalEdit(for: note.id)
            }
        }
    }

    // MARK: Toolbar

    private func toolbar(paneWidth: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .font(.system(size: 12))
                .foregroundStyle(palette.textSecondary)
            Text(currentNote.notebook.isEmpty ? "知识库" : currentNote.notebook)
                .font(.system(size: 12))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
            Text("/")
                .font(.system(size: 12))
                .foregroundStyle(palette.textSecondary.opacity(0.8))
            Text(currentNote.displayTitle)
                .font(.system(size: 12))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 12)

            LexiToolButton(title: "版本历史", active: false, compact: true) {
                model.openVersionHistory(for: note.id)
            }

            LexiToolButton(title: mode == .source ? "实时预览" : "源码",
                           active: mode == .source, compact: true) {
                editorController.flushPendingEdits()
                if mode == .live { liveSession.finishEditing() }
                LexiMotion.perform(settings, LexiMotion.fast(settings)) {
                    mode = mode == .source ? .live : .source
                }
            }

            Menu {
                toolMenuItems
            } label: {
                Text("工具")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.brandInk)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(palette.workspaceSelection)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Menu {
                Button(mode == .reading ? "退出阅读视图" : "阅读视图") {
                    editorController.flushPendingEdits()
                    if mode == .live { liveSession.finishEditing() }
                    LexiMotion.perform(settings, LexiMotion.fast(settings)) {
                        mode = mode == .reading ? .live : .reading
                    }
                }
                Button("查找…") { openFind() }
                Divider()
                Button("版本历史与差异对比…") { model.openVersionHistory(for: note.id) }
                Button("生成思维导图") { model.convertNoteToMap(currentNote) }
                Button("导出 PDF…") { model.exportCurrentPDF() }
                Button("导出 Markdown…") { model.exportCurrentMarkdown() }
                Button("复制文件路径") { model.copyNotePath(note.id) }
                Button("在 Finder 中显示") { model.revealNoteInFinder(note.id) }
                Divider()
                Button("重命名…") {
                    prompt = PromptRequest(title: "重命名笔记", placeholder: "笔记标题",
                                           initial: currentNote.title, confirmTitle: "重命名") { value in
                        model.updateNoteTitle(note.id, title: value)
                        _ = model.saveNoteNow(note.id)
                    }
                }
                Button("移到回收站", role: .destructive) { model.trashNote(note.id) }
            } label: {
                Text("更多")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 9)
                    .frame(height: 30)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.leading, 28)
        .padding(.trailing, 16)
        .frame(height: Metrics.editorToolbarHeight)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.workspaceLine).frame(height: 0.5)
        }
    }

    private var toolMenuItems: some View {
        Group {
            Button("加粗") { apply(.bold) }
            Button("倾斜") { apply(.italic) }
            Button("删除线") { apply(.strike) }
            Button("高亮") { apply(.highlight) }
            Divider()
            Button("小标题 1") { apply(.h1) }
            Button("小标题 2") { apply(.h2) }
            Button("待办事项") { apply(.todo) }
            Button("表格") { apply(.table) }
            Divider()
            Button("代码块") { apply(.code) }
            Button("数学公式") { apply(.formula) }
            Button("标注") { apply(.callout) }
            Button("双向链接") { apply(.link) }
            Divider()
            Button("插入日期") { apply(.date) }
            Button("插入时间") { apply(.time) }
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(paneWidth: CGFloat) -> some View {
        switch mode {
        case .source:
            editorPane(horizontalPadding: 56)
        case .live:
            LiveMarkdownEditorView(
                note: currentNote,
                fontSize: CGFloat(settings.editorFontSize),
                lineHeight: CGFloat(settings.editorLineHeight),
                design: settings.editorDesign,
                spellCheck: settings.spellCheck,
                vaultURL: model.activeVault.map { model.vaultFolder($0) },
                jumpTarget: jumpTarget,
                editorController: editorController,
                session: liveSession,
                onContentChange: { model.updateNoteContent(note.id, content: $0) },
                onOpenTarget: { model.openWikiLink($0) },
                onToggleTodo: { model.toggleTodo(noteID: note.id, line: $0) },
                previewProvider: { target, anchor in
                    model.linkTargetPreview(rawTarget: target, anchor: anchor, preferredVaultID: note.vaultID)
                },
                documentHeader: AnyView(documentHeader(
                    maxWidth: settings.limitEditorWidth ? Metrics.contentMaxWidth : nil)),
                limitContentWidth: settings.limitEditorWidth,
                showTitleHeader: settings.editorShowTitle
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.workspacePage)
        case .reading:
            MarkdownPreview(blocks: displayBlocks,
                            note: currentNote, fontSize: CGFloat(settings.editorFontSize),
                            vaultURL: model.activeVault.map { model.vaultFolder($0) },
                            jumpTarget: jumpTarget,
                            onOpenTarget: { model.openWikiLink($0) },
                            onToggleTodo: { model.toggleTodo(noteID: note.id, line: $0) },
                            liveEditing: false,
                            onEditBlock: nil,
                            previewProvider: { target, anchor in
                                model.linkTargetPreview(rawTarget: target, anchor: anchor, preferredVaultID: note.vaultID)
                            },
                            documentHeader: AnyView(documentHeader(
                                maxWidth: settings.limitEditorWidth ? Metrics.contentMaxWidth : nil)),
                            limitContentWidth: settings.limitEditorWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.workspacePage)
        }
    }

    private var displayBlocks: [MDBlock] {
        let blocks = MarkdownParser.parse(currentNote.content)
        return LiveMarkdownEngine.visibleBlocks(
            blocks,
            noteTitle: currentNote.displayTitle,
            showTitleHeader: settings.editorShowTitle,
            isLeadingSlice: true
        )
    }

    private func documentHeader(maxWidth: CGFloat?, horizontalPadding: CGFloat = 56) -> some View {
        NoteDocumentHeaderView(model: model,
                               settings: settings,
                               noteID: note.id,
                               fallbackNote: note,
                               palette: palette,
                               maxWidth: maxWidth,
                               horizontalPadding: horizontalPadding,
                               tagPopover: $tagPopover)
    }

    private struct NoteEditorHeaderKey: Hashable {
        let noteID: String
        let maxWidth: CGFloat?
        let horizontalPadding: CGFloat
        let showTitle: Bool
        let isDark: Bool
        let backgroundHex: String
        let surfaceHex: String
        let brandHex: String
        let brandInkHex: String
        let textPrimaryHex: String
        let textSecondaryHex: String
        let workspacePageHex: String
        let workspaceInspectorHex: String
        let workspaceLineHex: String

        init(noteID: String, palette: ThemePalette, maxWidth: CGFloat?, horizontalPadding: CGFloat, showTitle: Bool) {
            self.noteID = noteID
            self.maxWidth = maxWidth
            self.horizontalPadding = horizontalPadding
            self.showTitle = showTitle
            self.isDark = palette.isDark
            self.backgroundHex = palette.backgroundHex
            self.surfaceHex = palette.surfaceHex
            self.brandHex = palette.brandHex
            self.brandInkHex = palette.brandInkHex
            self.textPrimaryHex = palette.textPrimaryHex
            self.textSecondaryHex = palette.textSecondaryHex
            self.workspacePageHex = palette.workspacePageHex
            self.workspaceInspectorHex = palette.workspaceInspectorHex
            self.workspaceLineHex = palette.workspaceLineHex
        }
    }

    private func editorPane(horizontalPadding: CGFloat) -> some View {
        let maxWidth = settings.limitEditorWidth ? Metrics.contentMaxWidth : nil
        return MarkdownTextEditor(text: contentBinding,
                                  palette: palette,
                                  fontSize: CGFloat(settings.editorFontSize),
                                  lineHeight: CGFloat(settings.editorLineHeight),
                                  design: settings.editorDesign,
                                  spellCheck: settings.spellCheck,
                                  controller: editorController,
                                  onTextChange: { model.updateNoteContent(note.id, content: $0) },
                                  documentHeader: AnyView(documentHeader(
                                    maxWidth: maxWidth,
                                    horizontalPadding: horizontalPadding)),
                                  headerKey: AnyHashable(NoteEditorHeaderKey(
                                    noteID: note.id,
                                    palette: palette,
                                    maxWidth: maxWidth,
                                    horizontalPadding: horizontalPadding,
                                    showTitle: settings.editorShowTitle)),
                                  contentMaxWidth: maxWidth,
                                  horizontalPadding: horizontalPadding)
    }

    // MARK: Status bar

    private func statusBar(paneWidth: CGFloat) -> some View {
        HStack(spacing: paneWidth >= 600 ? 16 : 8) {
            Button {
                showCapture = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("语音记录")
                        .font(.system(size: 12))
                }
                .foregroundStyle(palette.brandInk)
                .frame(width: 104, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: LexiTokens.radiusSM, style: .continuous)
                        .fill(palette.softSurface)
                )
            }
            .buttonStyle(LexiPressButtonStyle())
            .help("打开语音速记面板")

            if settings.editorViewStatus {
                Button {
                    editorController.flushPendingEdits()
                    if mode == .live { liveSession.finishEditing() }
                    LexiMotion.perform(settings, LexiMotion.fast(settings)) {
                        mode = mode == .reading ? .live : .reading
                    }
                } label: {
                    Text(modeLabel)
                        .font(.system(size: LexiTokens.typeMicro))
                        .foregroundStyle(palette.textSecondary)
                        .frame(height: 28)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LexiPressButtonStyle())
                .help(mode == .reading ? "回到实时预览" : "进入阅读视图")
            }

            if paneWidth >= 720 {
                Text("\(model.backlinks(for: currentNote).count) 个反向链接")
                    .font(.system(size: LexiTokens.typeMicro))
                    .monospacedDigit()
                    .foregroundStyle(palette.textSecondary)
            }
            if paneWidth >= 520 {
                Text("\(currentNote.characterCount) 字符")
                    .font(.system(size: LexiTokens.typeMicro))
                    .monospacedDigit()
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer(minLength: 8)
            let currentSaveState = model.effectiveSaveState(for: note.id)
            Button {
                _ = model.saveNoteWithFeedback(note.id)
            } label: {
                HStack(spacing: 5) {
                    switch currentSaveState {
                    case .saving:
                        ProgressView().controlSize(.mini).scaleEffect(0.6)
                    case .unsaved:
                        Image(systemName: "pencil.circle")
                            .font(.system(size: 9))
                            .foregroundStyle(palette.warning)
                    case .failed:
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(palette.error)
                    case .saved:
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(palette.success.opacity(0.85))
                    }
                    Text(currentSaveState.label)
                        .font(.system(size: LexiTokens.typeMicro))
                        .foregroundStyle({
                            switch currentSaveState {
                            case .failed: return palette.error
                            case .unsaved: return palette.warning
                            default: return palette.textSecondary
                            }
                        }())
                        .lineLimit(1)
                }
            }
            .buttonStyle(LexiPressButtonStyle())
            .help({
                if case .failed(let message) = currentSaveState {
                    return "保存失败：\(message)（点击立即重试）"
                }
                return "点击立即保存到本机"
            }())
        }
        .padding(.leading, paneWidth >= 600 ? 24 : 12)
        .padding(.trailing, paneWidth >= 600 ? 20 : 12)
        .frame(height: Metrics.editorStatusHeight)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.workspaceLine).frame(height: 0.5)
        }
    }

    @ViewBuilder
    private var safetyBanners: some View {
        if let conflict = model.noteConflict(for: note.id) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.warning)
                Text("检测到\(conflict.sourceLabel)冲突，已备份双方内容")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Button("查看差异并处理") { model.openVersionHistory(for: note.id) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.brandInk)
                Button("保留我的") { model.resolveNoteConflict(note.id, mode: .keepMineBackupTheirs) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.inverseText)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(palette.brand))
                Button("另存副本") { model.resolveNoteConflict(note.id, mode: .saveConflictCopy) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.warning)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(palette.warning.opacity(0.11))
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.workspaceLine).frame(height: 0.5)
            }
        }
        if let crash = model.crashRecoveryDraft(for: note.id) {
            let _ = crash
            HStack(spacing: 8) {
                Image(systemName: "arrow.clockwise.heart")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.brandInk)
                Text("已恢复异常退出前未保存的内容，旧版本已备份在历史中")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Button("对比版本") { model.openVersionHistory(for: note.id) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.brandInk)
                Button("保留草稿") { model.dismissCrashRecovery(note.id) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.inverseText)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(palette.brand))
                Button("还原旧版") { model.revertCrashRecovery(note.id) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textSecondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(palette.brandSoft.opacity(0.55))
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.workspaceLine).frame(height: 0.5)
            }
        }
        if case .failed(let message) = model.saveState, model.noteConflict(for: note.id) == nil {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.error)
                Text(message)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.error)
                    .lineLimit(1)
                Spacer()
                Button("重试保存") {
                    _ = model.saveNoteWithFeedback(note.id)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.inverseText)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(palette.error))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(palette.error.opacity(0.10))
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.workspaceLine).frame(height: 0.5)
            }
        }
        if currentNote.isTrashed {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.warning)
                Text("当前笔记位于回收站中，可恢复到原笔记本后继续整理")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Spacer()
                Button("恢复笔记") {
                    model.restoreNote(note.id)
                    model.showToast("已恢复「\(currentNote.displayTitle)」", symbol: "arrow.uturn.backward")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.inverseText)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(palette.brand))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(palette.warning.opacity(0.10))
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.workspaceLine).frame(height: 0.5)
            }
        }
        if !model.library.loadWarnings.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "doc.badge.exclamationmark")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.warning)
                Text(model.library.loadWarnings.first ?? "工作区存在异常文件")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                if model.library.loadWarnings.count > 1 {
                    Text("等 \(model.library.loadWarnings.count) 项")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer()
                Button("忽略") {
                    model.library.clearLoadWarnings()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(palette.textSecondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(palette.warning.opacity(0.08))
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.workspaceLine).frame(height: 0.5)
            }
        }
    }

    private var modeLabel: String {
        switch mode {
        case .source: return "Markdown 源码"
        case .live: return "实时预览"
        case .reading: return "阅读视图"
        }
    }

    // MARK: Find bar

    private var findBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(palette.textSecondary)
            TextField("查找内容", text: $findText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(palette.textPrimary)
                .focused($findFocused)
                .onSubmit { findNext() }
            if !findMessage.isEmpty {
                Text(findMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.error)
            }
            Button("上一个") { findPrevious() }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(palette.brandInk)
            Button("下一个") { findNext() }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(palette.brandInk)
            Button {
                findVisible = false
                findMessage = ""
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .frame(height: 38)
        .background(palette.softSurface.opacity(palette.isDark ? 0.4 : 0.55))
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.workspaceLine).frame(height: 0.5)
        }
    }

    // MARK: Tags popover

    private var tagEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("添加标签")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            TextField("例如 学习/算法", text: $newTag)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .frame(width: 200)
                .onSubmit { commitTag() }
            HStack {
                Spacer()
                Button("添加") { commitTag() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(14)
        .background(palette.surface)
    }

    private func commitTag() {
        let tag = newTag.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard !tag.isEmpty else { return }
        var tags = currentNote.tags
        if !tags.contains(tag) { tags.append(tag) }
        model.updateNoteTags(note.id, tags: tags)
        newTag = ""
        tagPopover = false
    }

    // MARK: Actions

    private var contentBinding: Binding<String> {
        Binding(get: { model.note(note.id)?.content ?? note.content },
                set: { model.updateNoteContent(note.id, content: $0) })
    }

    private func apply(_ command: EditorCommand) {
        if mode == .reading { mode = .live }
        if mode == .live {
            liveSession.applyOrQueue(command,
                                     in: currentNote.content,
                                     controller: editorController,
                                     onContentChange: { model.updateNoteContent(note.id, content: $0) })
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            editorController.focus()
            editorController.apply(command)
        }
    }

    private func openFind() {
        findVisible = true
        if mode == .reading { mode = .live }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            findFocused = true
        }
    }

    private func findNext() {
        guard !findText.isEmpty else { return }
        if mode == .live {
            let content = liveSession.isEditing ? liveSession.lastDocumentText : currentNote.content
            let ns = content as NSString
            let start = min(NSMaxRange(liveSession.currentGlobalSelection()), ns.length)
            var found = ns.range(of: findText, options: [.caseInsensitive], range: NSRange(location: start, length: ns.length - start))
            if found.location == NSNotFound && start > 0 {
                found = ns.range(of: findText, options: [.caseInsensitive], range: NSRange(location: 0, length: ns.length))
            }
            if found.location != NSNotFound {
                liveSession.activate(utf16Range: found, in: content)
                findMessage = ""
            } else {
                findMessage = "没有匹配内容"
            }
            return
        }
        let found = editorController.findNext(findText)
        findMessage = found ? "" : "没有匹配内容"
    }

    private func findPrevious() {
        guard !findText.isEmpty else { return }
        if mode == .live {
            let content = liveSession.isEditing ? liveSession.lastDocumentText : currentNote.content
            let ns = content as NSString
            let selLoc = liveSession.currentGlobalSelection().location
            let start = selLoc == NSNotFound ? ns.length : min(max(0, selLoc), ns.length)
            var found = NSRange(location: NSNotFound, length: 0)
            if start > 0 {
                found = ns.range(of: findText, options: [.caseInsensitive, .backwards],
                                 range: NSRange(location: 0, length: start))
            }
            if found.location == NSNotFound && ns.length > 0 {
                found = ns.range(of: findText, options: [.caseInsensitive, .backwards],
                                 range: NSRange(location: 0, length: ns.length))
            }
            if found.location != NSNotFound {
                liveSession.activate(utf16Range: found, in: content)
                findMessage = ""
            } else {
                findMessage = "没有匹配内容"
            }
            return
        }
        let found = editorController.findPrevious(findText)
        findMessage = found ? "" : "没有匹配内容"
    }

    private func insertCapture(_ text: String) {
        guard !text.isEmpty else { return }
        if mode == .reading { mode = .live }
        if mode == .live {
            liveSession.insertOrQueue("\n" + text + "\n",
                                      in: currentNote.content,
                                      controller: editorController,
                                      onContentChange: { model.updateNoteContent(note.id, content: $0) })
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            editorController.focus()
            editorController.insert("\n" + text + "\n")
        }
    }

    private func handle(command: String) {
        guard let editorCommand = EditorCommand(rawValue: command) else { return }
        switch editorCommand {
        case .reading:
            editorController.flushPendingEdits()
            if mode == .live { liveSession.finishEditing() }
            mode = mode == .reading ? .live : .reading
        case .source:
            editorController.flushPendingEdits()
            if mode == .live { liveSession.finishEditing() }
            mode = .source
        case .split:
            editorController.flushPendingEdits()
            mode = .live
        case .find:
            openFind()
        case .focus:
            if mode == .live && !liveSession.isEditing {
                liveSession.activateNewParagraphAtEnd(in: currentNote.content,
                                                      onContentChange: { model.updateNoteContent(note.id, content: $0) })
            } else {
                editorController.focus()
            }
        default:
            apply(editorCommand)
        }
    }
}

// MARK: - Quick capture

struct QuickCaptureSheet: View {
    @Environment(\.dismiss) private var dismiss
    let palette: ThemePalette
    let onInsert: (String) -> Void

    @State private var text = ""
    @State private var focus: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("语音记录")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                    Text("macOS 版通过系统听写输入（键盘设置中启用听写），也可以直接写下要插入的内容。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textSecondary)
            }

            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(height: 150)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.softSurface.opacity(palette.isDark ? 0.45 : 0.65))
                )
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("写下一句话…")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textSecondary.opacity(0.6))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 18)
                            .allowsHitTesting(false)
                    }
                }

            HStack(spacing: 8) {
                quickChip("日期") {
                    text += LexiDate.dayKey()
                }
                quickChip("时间") {
                    let formatter = DateFormatter()
                    formatter.dateFormat = "HH:mm"
                    text += formatter.string(from: Date())
                }
                quickChip("待办") {
                    text += text.isEmpty ? "- [ ] " : "\n- [ ] "
                }
                quickChip("引用") {
                    text += text.isEmpty ? "> " : "\n> "
                }
                Spacer()
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                Button {
                    onInsert(text.trimmingCharacters(in: .whitespacesAndNewlines))
                    dismiss()
                } label: {
                    Text("插入到笔记")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.inverseText)
                        .padding(.horizontal, 16)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(palette.brand.opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1))
                        )
                }
                .buttonStyle(.plain)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 520)
        .background(palette.workspacePage)
        .tint(palette.brand)
    }

    private func quickChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(palette.brandInk)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(palette.brandSoft))
        }
        .buttonStyle(.plain)
    }
}

private struct NoteDocumentHeaderView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: SettingsStore
    let noteID: String
    let fallbackNote: Note
    let palette: ThemePalette
    let maxWidth: CGFloat?
    let horizontalPadding: CGFloat
    @Binding var tagPopover: Bool

    @State private var draftTitle: String
    @State private var titleDirty = false
    @State private var metaHovering = false
    @FocusState private var titleFocused: Bool

    init(model: AppModel,
         settings: SettingsStore,
         noteID: String,
         fallbackNote: Note,
         palette: ThemePalette,
         maxWidth: CGFloat?,
         horizontalPadding: CGFloat,
         tagPopover: Binding<Bool>) {
        self.model = model
        self.settings = settings
        self.noteID = noteID
        self.fallbackNote = fallbackNote
        self.palette = palette
        self.maxWidth = maxWidth
        self.horizontalPadding = horizontalPadding
        _tagPopover = tagPopover
        _draftTitle = State(initialValue: model.note(noteID)?.title ?? fallbackNote.title)
    }

    var body: some View {
        let activeNote = model.note(noteID) ?? fallbackNote
        VStack(alignment: .leading, spacing: 9) {
            if settings.editorShowTitle {
                TextField("无标题笔记", text: $draftTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .padding(.top, 2)
                    .focused($titleFocused)
                    .onChange(of: draftTitle) { _, newValue in
                        let clean = newValue.replacingOccurrences(of: "\n", with: " ")
                        if clean != newValue {
                            draftTitle = clean
                        }
                        if clean != activeNote.title {
                            titleDirty = true
                            model.updateNoteTitle(noteID, title: clean, saveImmediately: false)
                        }
                    }
                    .onSubmit {
                        if titleDirty {
                            titleDirty = false
                            _ = model.saveNoteNow(noteID)
                        }
                    }
                    .onChange(of: titleFocused) { _, focused in
                        if !focused && titleDirty {
                            titleDirty = false
                            _ = model.saveNoteNow(noteID)
                        }
                    }
                    .onChange(of: noteID) { _, _ in
                        titleDirty = false
                        draftTitle = model.note(noteID)?.title ?? fallbackNote.title
                    }
                    .onChange(of: activeNote.title) { _, updatedTitle in
                        if !titleFocused && draftTitle != updatedTitle {
                            titleDirty = false
                            draftTitle = updatedTitle
                        }
                    }
            }

            HStack(spacing: 8) {
                Text(activeNote.type.label)
                    .font(.system(size: LexiTokens.typeCaption))
                    .foregroundStyle(palette.brandInk)
                Text("·")
                    .font(.system(size: LexiTokens.typeCaption))
                    .foregroundStyle(palette.textSecondary)
                Text("\(activeNote.characterCount) 字符")
                    .font(.system(size: LexiTokens.typeCaption))
                    .monospacedDigit()
                    .foregroundStyle(palette.textSecondary)
                ForEach(activeNote.tags.prefix(3), id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.system(size: LexiTokens.typeCaption))
                        .foregroundStyle(palette.brandInk)
                        .help("标签 \(tag)")
                }
                if metaHovering {
                    Button {
                        tagPopover = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(palette.controlFill))
                    }
                    .buttonStyle(.plain)
                    .help("添加标签")
                    .transition(.opacity)
                }
                Spacer()
            }
            .onHover { metaHovering = $0 }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, horizontalPadding)
        .padding(.top, LexiTokens.space9)
        .padding(.bottom, LexiTokens.space5)
        .frame(maxWidth: maxWidth.map { $0 + horizontalPadding * 2 } ?? .infinity, alignment: .center)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}
