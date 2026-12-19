import AppKit
import Foundation
import Darwin
import PDFKit
import SwiftUI

@MainActor
enum SelfTest {
    static func runHistorySafetyOnly(root: URL) -> Bool {
        try? FileManager.default.removeItem(at: root)
        let failures = runVersionHistoryAndSafetyTests(baseRoot: root)
        if failures.isEmpty {
            print("HISTORY_SELFTEST PASS")
            return true
        }
        for failure in failures { print("FAIL \(failure)") }
        return false
    }

    static func runDiscoveryFeaturesOnly(root: URL) -> Bool {
        try? FileManager.default.removeItem(at: root)
        let failures = runDiscoveryFeaturesSelfTests(baseRoot: root)
        if failures.isEmpty {
            print("DISCOVERY_SELFTEST PASS")
            return true
        }
        for failure in failures { print("FAIL \(failure)") }
        return false
    }

    static func run(root: URL) -> Bool {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        try? FileManager.default.removeItem(at: root)
        let suiteName = "com.lexinote.mac.selftest"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)

        let settings = SettingsStore(defaults: defaults)
        settings.showWelcome = false
        settings.useMaterial = false

        let model = AppModel(settings: settings, storageRoot: root, inMemory: false)
        check(model.vaults.count == 1, "全新安装应有 1 个空工作区，实际 \(model.vaults.count)")
        check(model.notes.isEmpty, "全新安装不应包含笔记，实际 \(model.notes.count)")
        check(model.maps.isEmpty, "全新安装不应包含导图，实际 \(model.maps.count)")
        check(model.canvases.isEmpty, "全新安装不应包含白板，实际 \(model.canvases.count)")

        let target = model.createNote(title: "链接目标",
                                      content: "# 链接目标\n\n动态规划的核心状态定义。",
                                      type: .markdown, notebook: "测试")
        check(model.saveNoteNow(target.id), "目标笔记应能保存")

        let note = model.createNote(title: "自动化测试笔记",
                                    content: "# 自动化测试笔记\n\n这是第一版内容，链接到 [[链接目标]]。",
                                    type: .markdown, notebook: "测试", tags: ["测试", "自动化"])
        check(model.saveNoteNow(note.id), "新建笔记应能保存")
        let vaultName = model.vaults.first?.name ?? "我的工作区"
        let fileURL = root.appendingPathComponent("\(vaultName)/测试/自动化测试笔记.md")
        check(FileManager.default.fileExists(atPath: fileURL.path), "Markdown 文件应写入磁盘：\(fileURL.path)")
        if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
            check(text.contains("id: \"\(note.id)\""), "frontmatter 应包含稳定主键")
            check(text.contains("# 自动化测试笔记"), "文件应包含正文")
        } else {
            failures.append("无法读取刚写入的 Markdown 文件")
        }

        model.updateNoteContent(note.id, content: "# 自动化测试笔记\n\n第二版内容，引用 [[链接目标]]。")
        model.saveNoteNow(note.id)
        model.flushAll()

        let reloaded = AppModel(settings: settings, storageRoot: root, inMemory: false)
        guard let restored = reloaded.note(note.id) else {
            print("FAIL 重新载入后找不到测试笔记")
            return false
        }
        check(restored.content.contains("第二版内容"), "重新载入后正文应更新")
        check(restored.tags.contains("自动化"), "重新载入后标签应保留")
        check(restored.notebook == "测试", "重新载入后笔记本应保留")
        check(restored.path == "测试/自动化测试笔记.md", "相对路径应正确，实际 \(restored.path)")

        check(!reloaded.searchHits("动态规划").isEmpty, "搜索「动态规划」应有结果")
        check(!reloaded.searchHits("tag:#测试").isEmpty, "标签搜索应命中测试笔记")
        if let targetNote = reloaded.note(target.id) {
            check(!reloaded.backlinks(for: targetNote).isEmpty, "链接目标应有反向链接")
        } else {
            failures.append("缺少链接目标笔记")
        }
        if let sourceNote = reloaded.note(note.id) {
            check(!reloaded.outgoingLinks(for: sourceNote).isEmpty, "自动化测试笔记应有出链")
        } else {
            failures.append("缺少自动化测试笔记")
        }
        check(!reloaded.graphData().nodes.isEmpty, "图谱应有节点")
        check(!reloaded.graphData().edges.isEmpty, "图谱应有连线")

        reloaded.trashNote(note.id)
        reloaded.flushAll()
        let trashReload = AppModel(settings: settings, storageRoot: root, inMemory: false)
        check(trashReload.note(note.id)?.isTrashed == true, "回收站状态应持久化")
        trashReload.restoreNote(note.id)
        trashReload.flushAll()
        let restoreReload = AppModel(settings: settings, storageRoot: root, inMemory: false)
        check(restoreReload.note(note.id)?.isTrashed == false, "恢复后状态应持久化")

        restoreReload.createMap(title: "自动化测试导图")
        restoreReload.flushAll()
        let mapReload = AppModel(settings: settings, storageRoot: root, inMemory: false)
        check(mapReload.maps.contains(where: { $0.title == "自动化测试导图" }), "导图应持久化")

        // Workspace open-mode prompt, per-workspace settings, and multi-window isolation tests
        let primaryVaultID = mapReload.activeVaultID
        let vault2 = mapReload.createVault(name: "独立测试工作区", openInCurrent: false)
        check(mapReload.vaults.count == 2, "新建工作区后应有 2 个工作区")

        settings.appearance = .dark
        settings.editorFontSize = 20
        settings.defaultPresentation = .reading
        settings.showSidebar = false
        settings.newNoteNotebook = "工作笔记"

        check(settings.workspaceOpenMode == .ask, "初始工作区打开方式应为每次询问")
        mapReload.requestOpenWorkspace(vault2)
        check(mapReload.workspacePromptVault?.id == vault2.id, "点击工作区在每次询问模式下应弹出询问框")

        var newWindowVaults: [String] = []
        mapReload.onOpenNewWindow = { newWindowVaults.append($0) }
        mapReload.confirmOpenWorkspace(vault2, mode: .new, remember: true)
        check(mapReload.workspacePromptVault == nil, "确认打开后应关闭询问框")
        check(newWindowVaults == [vault2.id], "选择新窗口打开应触发打开新窗口")
        check(settings.workspaceOpenMode == .new, "勾选下次不再提示应保存全局打开方式为 .new")

        mapReload.openWorkspaceInCurrentWindow(vault2.id)
        check(mapReload.activeVaultID == vault2.id, "当前窗口切换工作区后 activeVaultID 应更新")
        check(settings.workspaceOpenMode == .new, "「下次不再提示」不应随工作区切换重置")
        check(settings.appearance == .system, "不同工作区应拥有独立外观默认设置")
        check(settings.editorFontSize == 16, "不同工作区应拥有独立字号默认设置")
        check(settings.defaultPresentation == .live, "不同工作区应拥有独立默认视图设置")
        check(settings.showSidebar == true, "不同工作区应拥有独立侧栏显示设置")
        check(settings.newNoteNotebook == "笔记", "不同工作区应拥有独立默认笔记本")

        settings.appearance = .light
        settings.editorFontSize = 14
        settings.defaultPresentation = .source
        settings.newNoteNotebook = "实验笔记"

        // Re-select open mode in Editor settings back to .ask (globally)
        settings.workspaceOpenMode = .ask
        mapReload.openWorkspaceInCurrentWindow(primaryVaultID)
        check(settings.workspaceOpenMode == .ask, "设置编辑器重选的打开方式应对所有工作区全局生效")
        check(settings.appearance == .dark, "切回主工作区后应恢复主工作区的外观设置")
        check(settings.editorFontSize == 20, "切回主工作区后应恢复主工作区的字号设置")
        check(settings.defaultPresentation == .reading, "切回主工作区后应恢复主工作区的默认视图")
        check(settings.showSidebar == false, "切回主工作区后应恢复主工作区的侧栏状态")
        check(settings.newNoteNotebook == "工作笔记", "切回主工作区后应恢复主工作区的默认笔记本")

        mapReload.requestOpenWorkspace(vault2)
        check(mapReload.workspacePromptVault?.id == vault2.id, "重设为每次询问后点击工作区应再次弹出询问框")
        mapReload.confirmOpenWorkspace(vault2, mode: .current, remember: false)
        check(settings.workspaceOpenMode == .ask, "未勾选下次不再提示时应保持 .ask")
        check(mapReload.activeVaultID == vault2.id, "未记住选择时仍应在当前窗口打开所选工作区")

        // Multi-window shared library with independent per-window SettingsStore
        let win1Settings = SettingsStore(defaults: defaults, vaultID: primaryVaultID)
        let win1Model = AppModel(settings: win1Settings, sharedLibrary: mapReload.library,
                                 initialVaultID: primaryVaultID, isPrimaryWindow: true)
        let win2Settings = SettingsStore(defaults: defaults, vaultID: vault2.id)
        let win2Model = AppModel(settings: win2Settings, sharedLibrary: mapReload.library,
                                 initialVaultID: vault2.id, isPrimaryWindow: false)
        check(win1Model.activeVaultID == primaryVaultID && win2Model.activeVaultID == vault2.id,
              "多窗口实例应保持各自独立的工作区绑定")
        check(win1Settings.appearance == .dark && win2Settings.appearance == .light,
              "多窗口应各自加载所绑定工作区的外观设置")
        check(win1Settings.editorFontSize == 20 && win2Settings.editorFontSize == 14,
              "多窗口应各自加载所绑定工作区的编辑器设置")

        let win2Note = win2Model.createNote(title: "工作区 B 笔记", content: "# 工作区 B")
        check(win1Model.notes.contains(where: { $0.id == win2Note.id }), "多窗口应共享知识库数据")
        check(!win1Model.visibleNotes.contains(where: { $0.id == win2Note.id }), "窗口 1 侧栏仅展示其当前工作区笔记")
        check(win2Model.visibleNotes.contains(where: { $0.id == win2Note.id }), "窗口 2 侧栏展示工作区 B 笔记")

        win1Settings.workspaceOpenMode = .new
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        check(win2Settings.workspaceOpenMode == .new, "全局打开方式变更应同步至其他打开中的窗口")

        // Legacy flat-key migration check
        let migSuiteName = "com.lexinote.mac.selftest.migration"
        let migDefaults = UserDefaults(suiteName: migSuiteName) ?? .standard
        migDefaults.removePersistentDomain(forName: migSuiteName)
        migDefaults.set("dark", forKey: "lexi.mac.appearance")
        migDefaults.set(19.0, forKey: "lexi.mac.editorFontSize")
        let migratedPrimary = SettingsStore(defaults: migDefaults, vaultID: "default-vault")
        let freshSecondary = SettingsStore(defaults: migDefaults, vaultID: vault2.id)
        check(migratedPrimary.appearance == .dark, "旧版全局偏好应迁移到初始工作区")
        check(migratedPrimary.editorFontSize == 19.0, "旧版编辑器字号应迁移到初始工作区")
        check(freshSecondary.appearance == .system, "新增工作区不应继承旧版全局外观设置")
        migDefaults.removePersistentDomain(forName: migSuiteName)

        // MindMap .org layout, collapse, reorder & createNoteFromMindNode
        mapReload.openWorkspaceInCurrentWindow(primaryVaultID)
        mapReload.createMap(title: "导图高级测试")
        if let createdMap = mapReload.maps.first(where: { $0.title == "导图高级测试" }),
           let n1 = mapReload.addMindNode(mapID: createdMap.id, parentID: createdMap.rootNodeID, text: "分支一"),
           let n2 = mapReload.addMindNode(mapID: createdMap.id, parentID: createdMap.rootNodeID, text: "分支二"),
           let g1 = mapReload.addMindNode(mapID: createdMap.id, parentID: n1, text: "孙节点") {
            if var updatedMap = mapReload.map(createdMap.id) {
                updatedMap.layout = .org
                mapReload.updateMap(updatedMap)
                let orgLayout = MindMapLayoutEngine.compute(map: updatedMap)
                let rootPos = orgLayout.positions[updatedMap.rootNodeID] ?? .zero
                let n1Pos = orgLayout.positions[n1] ?? .zero
                let n2Pos = orgLayout.positions[n2] ?? .zero
                let g1Pos = orgLayout.positions[g1] ?? .zero
                check(n1Pos.y > rootPos.y && g1Pos.y > n1Pos.y, "组织架构布局应自上而下排布节点")
                check(abs(n1Pos.x - n2Pos.x) > 10, "同级分支节点在组织架构布局下应横向分离")
            }
            mapReload.toggleMindNodeCollapsed(mapID: createdMap.id, nodeID: n1)
            if let collapsedMap = mapReload.map(createdMap.id) {
                let collapsedLayout = MindMapLayoutEngine.compute(map: collapsedMap)
                check(collapsedLayout.visibleNodes.contains(where: { $0.id == n1 }), "折叠后父节点本身应保持可见")
                check(!collapsedLayout.visibleNodes.contains(where: { $0.id == g1 }), "折叠后子节点应从可见列表隐藏")
            }
            mapReload.toggleMindNodeCollapsed(mapID: createdMap.id, nodeID: n1)
            mapReload.moveMindNodeOrder(mapID: createdMap.id, nodeID: n2, delta: -1)
            if let reordered = mapReload.map(createdMap.id) {
                check(reordered.children(of: reordered.rootNodeID).first?.id == n2, "上移同级节点应调整顺序")
            }
            let linked = mapReload.createNoteFromMindNode(mapID: createdMap.id, nodeID: n1)
            check(linked != nil && mapReload.map(createdMap.id)?.nodes.first(where: { $0.id == n1 })?.noteRefID == linked?.id,
                  "从导图节点新建并关联笔记应双向写入 noteRefID")
        } else {
            failures.append("无法创建导图测试节点")
        }

        // New SettingsStore fields & custom hotkey dispatch
        settings.showRibbon = false
        settings.hiddenRibbonCommands = ["reading"]
        settings.interfaceZoom = 120
        settings.editorShowTitle = false
        settings.editorDefaultTier = .pro
        settings.cssSnippets = [CssSnippet(id: "snippet-1", name: "测试样式", css: "p { line-height: 1.8; }", enabled: true)]
        settings.hotkeyOverrides["graph"] = ["Meta+Shift+Y"]
        let reloadedSettings = SettingsStore(defaults: defaults, vaultID: primaryVaultID)
        check(reloadedSettings.showRibbon == false, "showRibbon 应按工作区持久化")
        check(reloadedSettings.hiddenRibbonCommands == ["reading"], "hiddenRibbonCommands 应按工作区持久化")
        check(reloadedSettings.interfaceZoom == 120, "interfaceZoom 应按工作区持久化")
        check(reloadedSettings.editorShowTitle == false, "editorShowTitle 应按工作区持久化")
        check(reloadedSettings.editorDefaultTier == .pro, "editorDefaultTier 应按工作区持久化")
        check(reloadedSettings.cssSnippets.count == 1 && reloadedSettings.cssSnippets.first?.enabled == true,
              "cssSnippets 应按工作区持久化")
        check(reloadedSettings.hotkeyOverrides["graph"] == ["Meta+Shift+Y"], "自定义快捷键覆盖应全局持久化")
        settings.showRibbon = true
        check(CommandRouter.performCustomHotkey(canonical: "Meta+Shift+Y", model: mapReload, settings: reloadedSettings),
              "自定义快捷键路由应命中 graph 命令")
        check(mapReload.selectedTabID == "graph:all", "触发自定义快捷键后应打开关系图谱")

        // Version history, diff, restore auto-backup, retention pruning, disk-full, crash WAL & multi-window conflict tests
        let historyFailures = runVersionHistoryAndSafetyTests(baseRoot: root)
        failures.append(contentsOf: historyFailures)

        // Plugin subsystem E2E tests (LexiNote native Harness ZIP + Obsidian compatibility plugin ZIP)
        let pluginFailures = runPluginSelfTests(root: root)
        failures.append(contentsOf: pluginFailures)

        let pluginSecurityFailures = runPluginSecuritySelfTests(root: root)
        failures.append(contentsOf: pluginSecurityFailures)

        let featureFailures = runMathPdfOpenSaveSelfTests(root: root)
        failures.append(contentsOf: featureFailures)

        let discoveryFailures = runDiscoveryFeaturesSelfTests(baseRoot: root)
        failures.append(contentsOf: discoveryFailures)
        failures.append(contentsOf: runEditorScrollingTests())
        failures.append(contentsOf: runLiveEditorSelfTests())
        failures.append(contentsOf: runWysiwygEditorSelfTests())
        failures.append(contentsOf: runBatch1RegressionTests(baseRoot: root))
        failures.append(contentsOf: runBatch2SecuritySelfTests(baseRoot: root))
        failures.append(contentsOf: runBatch3ParitySelfTests(baseRoot: root))
        failures.append(contentsOf: runM2SelfTests(baseRoot: root))
        failures.append(contentsOf: runM3SelfTests(baseRoot: root))

        defaults.removePersistentDomain(forName: suiteName)

        print("SELFTEST notes=\(mapReload.notes.count) maps=\(mapReload.maps.count) vaults=\(mapReload.vaults.count)")
        if failures.isEmpty {
            print("SELFTEST PASS")
        } else {
            for failure in failures { print("FAIL \(failure)") }
        }
        return failures.isEmpty
    }

    private static func runEditorScrollingTests() -> [String] {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append("编辑器滚动：\(message)") }
        }
        let controller = EditorController()
        let body = (0..<160).map { index in
            "第 \(index) 行 " + String(repeating: "用于验证长笔记换行与光标定位。", count: 5)
        }.joined(separator: "\n") + "\n末尾定位标记"
        let editor = MarkdownTextEditor(text: .constant(body), palette: ThemeEngine.original(dark: false),
                                        fontSize: 16, lineHeight: 1.75, design: .system, spellCheck: false,
                                        controller: controller, onTextChange: { _ in },
                                        documentHeader: AnyView(Text("滚动标题").frame(height: 104)),
                                        contentMaxWidth: 760)
        let hosting = NSHostingView(rootView: editor)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 360),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil }
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        guard let textView = controller.textView,
              let scrollView = textView.enclosingScrollView as? MarkdownEditorScrollView else {
            return ["编辑器滚动：原生文本框应与标题共享同一个滚动容器"]
        }
        scrollView.layoutDocument()
        check(textView.frame.minY >= 104, "标题应位于正文前方的文档区域内")
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 240))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        check(scrollView.documentVisibleRect.minY > textView.frame.minY, "下滚后标题应离开可视区域")

        func selectionIsVisible() -> Bool {
            guard let manager = textView.layoutManager else { return false }
            let glyph = manager.glyphIndexForCharacter(at: textView.selectedRange().location)
            var line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            line.origin.y += textView.textContainerOrigin.y
            let documentLine = textView.convert(line, to: scrollView.editorDocument)
            let visible = scrollView.documentVisibleRect
            return documentLine.minY >= visible.minY - 1 && documentLine.maxY <= visible.maxY + 1
        }
        controller.selectLine(140)
        check(selectionIsVisible(), "目录跳转应将正文中的目标行滚动到可视区域")
        check(controller.findNext("末尾定位标记", fromSelection: false), "正文查找应能找到末尾内容")
        check(selectionIsVisible(), "查找末尾内容后光标应保持可见")
        let oldHeight = scrollView.editorDocument.frame.height
        window.setContentSize(NSSize(width: 480, height: 280))
        hosting.layoutSubtreeIfNeeded()
        scrollView.layoutDocument()
        check(scrollView.editorDocument.frame.height > oldHeight, "缩窄窗口后应重新换行并更新文档高度")
        controller.selectLine(140)
        check(selectionIsVisible(), "窗口缩放后目录定位仍应正确")

        // Cursor stability checks during mid-document edits, IME composition, header title editing, and commands
        let cursorSuiteName = "com.lexinote.mac.selftest.cursor"
        let cursorDefaults = UserDefaults(suiteName: cursorSuiteName) ?? .standard
        cursorDefaults.removePersistentDomain(forName: cursorSuiteName)
        defer { cursorDefaults.removePersistentDomain(forName: cursorSuiteName) }
        let editSettings = SettingsStore(defaults: cursorDefaults)
        editSettings.showWelcome = false
        editSettings.useMaterial = false
        editSettings.defaultPresentation = .source
        editSettings.editorDefaultMode = "source"
        let editModel = AppModel(settings: editSettings, inMemory: true, seedDemo: false)
        let editNote = editModel.createNote(
            title: "测试标题光标",
            content: "第一段内容，在这里输入文字，后面的内容\n第二行正文",
            notebook: "测试"
        )
        let workspaceView = NoteWorkspaceView(model: editModel, settings: editSettings, note: editNote)
            .environment(\.lexiPalette, ThemeEngine.original(dark: false))
        let editHosting = NSHostingView(rootView: workspaceView)
        let editWindow = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 760, height: 520),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        editWindow.isReleasedWhenClosed = false
        editWindow.contentView = editHosting
        editWindow.orderFrontRegardless()
        editWindow.makeKey()
        defer { editWindow.orderOut(nil); editWindow.contentView = nil }
        editHosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))

        func findEditableTextField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews {
                if let found = findEditableTextField(in: sub) { return found }
            }
            return nil
        }

        if let activeController = EditorController.active,
           let activeTV = activeController.textView,
           let docView = activeTV.superview as? MarkdownEditorDocumentView {
            // 0. Pure TextKit 1 initialization and matching base font / paragraph style
            check(activeTV.textStorage != nil && activeTV.textContainer != nil && activeTV.layoutManager != nil,
                  "编辑器应从初始化即使用 TextKit 1 管线")
            check(activeTV.font != nil && abs((activeTV.font?.pointSize ?? 0) - CGFloat(editSettings.editorFontSize)) < 0.1,
                  "编辑器 textView.font 字号应与设置一致")
            check(activeTV.defaultParagraphStyle != nil, "编辑器应设置一致的 defaultParagraphStyle")
            check(activeTV.typingAttributes[.kern] == nil, "编辑器 typingAttributes 不应附带额外 kern 偏移")

            // 1. Mid-document typing + SwiftUI re-render keeps cursor in place
            editWindow.makeFirstResponder(activeTV)
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            activeTV.setSelectedRange(NSRange(location: 11, length: 0))
            activeTV.insertText("X", replacementRange: activeTV.selectedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            editModel.saveState = .saving
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            editModel.saveState = .saved(Date())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            check(activeTV.selectedRange() == NSRange(location: 12, length: 0),
                  "正文中段输入并触发重绘后光标应保持在 12，实际 \(activeTV.selectedRange())")

            // 2. IME marked text survives autosave/SwiftUI updateNSView without jumping cursor
            activeTV.setMarkedText("ceshi",
                                   selectedRange: NSRange(location: 5, length: 0),
                                   replacementRange: activeTV.selectedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            editModel.saveState = .saving
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            editModel.saveState = .saved(Date())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            check(activeTV.hasMarkedText(), "输入法组字期间触发 SwiftUI 更新不应清空 markedText")
            let marked = activeTV.markedRange()
            let markedSlice = marked.location != NSNotFound
                ? (activeTV.string as NSString).substring(with: marked)
                : ""
            check(markedSlice == "ceshi", "输入法候选拼音文本应完整保留，实际「\(markedSlice)」")
            check(activeTV.selectedRange() == NSRange(location: 17, length: 0),
                  "输入法组字期间光标不应向后跳变，实际 \(activeTV.selectedRange())")
            activeTV.insertText("测试", replacementRange: activeTV.markedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            check(!activeTV.hasMarkedText() && activeTV.selectedRange() == NSRange(location: 14, length: 0),
                  "输入法上屏提交后光标应停留在提交词末尾 14，实际 \(activeTV.selectedRange())")

            // 2b. Multi-keystroke Pinyin + saveState churn + unmarkText sync
            for (idx, py) in ["n", "ni", "nih", "niha", "nihao"].enumerated() {
                let replaceRange = idx == 0 ? activeTV.selectedRange() : activeTV.markedRange()
                activeTV.setMarkedText(py,
                                       selectedRange: NSRange(location: (py as NSString).length, length: 0),
                                       replacementRange: replaceRange)
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                editModel.saveState = idx.isMultiple(of: 2) ? .saving : .saved(Date())
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                let curMarked = activeTV.markedRange()
                let curSlice = curMarked.location != NSNotFound
                    ? (activeTV.string as NSString).substring(with: curMarked)
                    : ""
                check(activeTV.hasMarkedText() && curMarked == NSRange(location: 14, length: (py as NSString).length),
                      "连续拼音键入「\(py)」期间 markedRange 应保持完整，实际 \(curMarked)")
                check(curSlice == py, "连续拼音键入「\(py)」期间拼音不应消失，实际「\(curSlice)」")
                check(activeTV.selectedRange() == NSRange(location: 14 + (py as NSString).length, length: 0),
                      "连续拼音键入「\(py)」期间光标不应漂移，实际 \(activeTV.selectedRange())")
            }
            activeTV.unmarkText()
            editModel.saveState = .saving
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            editModel.saveState = .saved(Date())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            check(!activeTV.hasMarkedText() && activeTV.selectedRange() == NSRange(location: 19, length: 0),
                  "unmarkText 上屏原串后光标应停留在 19，实际 \(activeTV.selectedRange())")
            check((activeTV.string as NSString).substring(with: NSRange(location: 14, length: 5)) == "nihao",
                  "unmarkText 后原拼音文本「nihao」不应被清空")
            check(editModel.note(editNote.id)?.content == activeTV.string,
                  "unmarkText 后编辑器内容应同步到模型")

            // 2c. Apple Pinyin partial commit (insertText + setMarkedText in same turn) + commit
            activeTV.setMarkedText("woshizhongguo",
                                   selectedRange: NSRange(location: 13, length: 0),
                                   replacementRange: activeTV.selectedRange())
            activeTV.insertText("我是", replacementRange: activeTV.markedRange())
            activeTV.setMarkedText("zhongguo",
                                   selectedRange: NSRange(location: 8, length: 0),
                                   replacementRange: NSRange(location: 21, length: 0))
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            editModel.saveState = .saving
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            editModel.saveState = .saved(Date())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            check(activeTV.hasMarkedText() && activeTV.markedRange() == NSRange(location: 21, length: 8),
                  "分步上屏「我是」并继续组字「zhongguo」不应丢失剩余拼音，实际 \(activeTV.markedRange())")
            check((activeTV.string as NSString).substring(with: NSRange(location: 19, length: 2)) == "我是",
                  "分步上屏前缀「我是」应保留在 19")
            check(activeTV.selectedRange() == NSRange(location: 29, length: 0),
                  "分步组字期间光标应保持在 29，实际 \(activeTV.selectedRange())")
            activeTV.insertText("中国", replacementRange: activeTV.markedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            check(!activeTV.hasMarkedText() && activeTV.selectedRange() == NSRange(location: 23, length: 0),
                  "完整上屏后光标应停在 23，实际 \(activeTV.selectedRange())")
            check(editModel.note(editNote.id)?.content == activeTV.string,
                  "完整上屏后模型内容应与编辑器一致")

            // 2d. Multi-line mid-document insertion keeps exact caret offset without jumping lines
            activeTV.insertText("\n第二段开始：", replacementRange: activeTV.selectedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            activeTV.insertText("中文输入", replacementRange: activeTV.selectedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            check(activeTV.selectedRange() == NSRange(location: 34, length: 0),
                  "多行中段插入中文后光标应严格留在 34，实际 \(activeTV.selectedRange())")

            // 3. Heading command keeps caret on transformed line before trailing newline
            let line2Start = (activeTV.string as NSString).range(of: "第二行正文").location
            if line2Start != NSNotFound {
                activeTV.setSelectedRange(NSRange(location: line2Start, length: 0))
                activeController.apply(.h1)
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                let expectedEnd = line2Start + ("# 第二行正文" as NSString).length
                check(activeTV.selectedRange() == NSRange(location: expectedEnd, length: 0),
                      "设置标题格式后光标应留在当前行末尾，实际 \(activeTV.selectedRange())，期望 \(expectedEnd)")
            }

            // 4. Header title TextField keeps cursor in place across typing + model update
            if let titleField = findEditableTextField(in: docView) {
                editWindow.makeFirstResponder(titleField)
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                if let fieldEditor = titleField.currentEditor() as? NSTextView {
                    fieldEditor.setSelectedRange(NSRange(location: 2, length: 0))
                    fieldEditor.insertText("中", replacementRange: fieldEditor.selectedRange())
                    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
                    let postSelection = (titleField.currentEditor() as? NSTextView)?.selectedRange()
                    check(titleField.stringValue == "测试中标题光标",
                          "标题编辑后内容应为「测试中标题光标」，实际「\(titleField.stringValue)」")
                    check(postSelection == NSRange(location: 3, length: 0),
                          "标题中间输入文字后光标应保持在 3 而不是跳到末尾，实际 \(String(describing: postSelection))")
                } else {
                    failures.append("编辑器滚动：未能获取标题输入框的 fieldEditor")
                }
            } else {
                failures.append("编辑器滚动：未找到文档头部标题输入框")
            }

            // 5. External content update (e.g. version restore / link insert) still updates textView when not composing
            editWindow.makeFirstResponder(activeTV)
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            activeTV.setSelectedRange(NSRange(location: 4, length: 0))
            let updatedExternal = "外部同步内容：保留光标在合法范围内"
            editModel.updateNoteContent(editNote.id, content: updatedExternal)
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            check(activeTV.string == updatedExternal,
                  "外部更新正文时应同步到编辑器，实际「\(activeTV.string)」")
            check(activeTV.selectedRange() == NSRange(location: 4, length: 0),
                  "外部更新正文后光标应保持在 4，实际 \(activeTV.selectedRange())")
        } else {
            failures.append("编辑器滚动：未能挂载 NoteWorkspaceView 源码编辑器以测试光标稳定性")
        }

        if failures.isEmpty { print("EDITOR_SCROLL_SELFTEST PASS") }
        return failures
    }

    private static func runPluginSelfTests(root: URL) -> [String] {
        final class Recorder {
            var failures: [String] = []
            var finished = false
            func check(_ condition: Bool, _ message: String) {
                if !condition { failures.append(message) }
            }
        }
        let rec = Recorder()
        let suiteName = "com.lexinote.mac.selftest.plugins"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)

        let pluginRoot = root.appendingPathComponent("plugin-sandbox", isDirectory: true)
        let pluginSettings = SettingsStore(defaults: defaults)
        pluginSettings.showWelcome = false
        pluginSettings.useMaterial = false
        let manager = PluginManager(ephemeral: false, storageRoot: pluginRoot)
        defer { manager.clearTestSecrets() }
        let model = AppModel(settings: pluginSettings, storageRoot: pluginRoot, inMemory: false, plugins: manager)
        let vault1ID = model.activeVaultID
        let vault2 = model.createVault(name: "插件隔离工作区", openInCurrent: false)
        _ = model.createNote(title: "插件沙盒笔记", content: "# 插件沙盒笔记\n\n测试内容", notebook: "笔记")

        func pumpUntil(timeout: TimeInterval = 6.0, _ predicate: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            while !predicate() && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            return predicate()
        }

        func asyncWait(_ timeout: TimeInterval = 4.0, _ predicate: () -> Bool) async -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            while !predicate() && Date() < deadline {
                try? await Task.sleep(nanoseconds: 25_000_000)
            }
            return predicate()
        }

        Task { @MainActor in
            defer { rec.finished = true }

            // 1. LexiNote native plugin test using the repository's Harness build.
            let harnessPath = ProcessInfo.processInfo.environment["LEXINOTE_HARNESS_ZIP"]
                ?? "tests/fixtures/harness-lexinote-harness.zip"
            let harnessZip = URL(fileURLWithPath: harnessPath).standardizedFileURL
            if FileManager.default.fileExists(atPath: harnessZip.path) {
                do {
                    let harnessRecord = try await manager.installFromZip(url: harnessZip)
                    rec.check(harnessRecord.id == "lexinote.harness", "Harness 插件 ID 应为 lexinote.harness")
                    rec.check(harnessRecord.manifest.kind == .lexinote, "Harness 应识别为知萤原生插件")
                    rec.check(harnessRecord.state == .installed, "刚安装的插件应处于 installed 待启用状态")
                    rec.check(manager.missingCapabilities(for: "lexinote.harness").count == harnessRecord.manifest.capabilities.count,
                              "默认拒绝原则：新装插件未授权权限数量应等于声明权限总数")

                    do {
                        try manager.requireCapability(pluginId: "lexinote.harness", capability: PluginCapability.vaultRead.rawValue)
                        rec.failures.append("未授权时 requireCapability 应拒绝访问 vault.read")
                    } catch let err as PluginHostError {
                        rec.check(err.code == PluginErrorCode.permissionDenied, "未授权异常码应为 E_PERMISSION_DENIED")
                    } catch {
                        rec.failures.append("未授权应抛出 PluginHostError，实际 \(error)")
                    }

                    manager.grantAllCapabilities(for: "lexinote.harness")
                    rec.check(manager.missingCapabilities(for: "lexinote.harness").isEmpty, "全部授权后应无缺失权限")

                    try await manager.enable(pluginId: "lexinote.harness")
                    rec.check(manager.record(for: "lexinote.harness")?.state == .running,
                              "授权后启用 Harness 应进入 running 状态，实际 \(manager.record(for: "lexinote.harness")?.state.rawValue ?? "nil") (\(manager.record(for: "lexinote.harness")?.lastError ?? ""))")

                    let registered = await asyncWait(5.0) {
                        PluginViewRegistry.shared.views.contains(where: { $0.pluginId == "lexinote.harness" && $0.viewId == "harness" }) &&
                        PluginCommandRegistry.shared.commands.contains(where: { $0.pluginId == "lexinote.harness" })
                    }
                    rec.check(registered, "Harness 应在 WKWebView 启动后向宿主注册 harness 视图与命令")

                    await manager.presentView(pluginId: "lexinote.harness", viewId: "harness")
                    rec.check(manager.record(for: "lexinote.harness")?.state == .running, "渲染 Harness 视图后应保持运行态")

                    // Verify editor snapshot carries both noteId and live selection range
                    if let firstNoteId = model.currentNote?.id ?? model.notes.first?.id {
                        model.openNote(firstNoteId)
                        let snapDict = LexiEditorBridge.shared.snapshotDictionary(model: model)
                        rec.check((snapDict?["noteId"] as? String) == firstNoteId, "snapshotDictionary 应包含 noteId 字段")
                        let selDict = snapDict?["selection"] as? [String: Any]
                        rec.check(selDict?["from"] is Int && selDict?["to"] is Int, "snapshotDictionary 应包含 selection {from,to}")
                    } else {
                        rec.failures.append("插件沙盒工作区应存在至少一篇可选笔记以验证 snapshotDictionary")
                    }

                    // Verify event capability mapping & permission gate on manager
                    rec.check(PluginCapability.requiredCapability(forEvent: "editor.changed") == PluginCapability.editorRead.rawValue,
                              "editor.changed 应映射为 editor.read 能力")
                    rec.check(PluginCapability.requiredCapability(forEvent: "workspace.active-file-changed") == PluginCapability.workspaceViews.rawValue,
                              "workspace.active-file-changed 应映射为 workspace.views 能力")
                    rec.check(PluginCapability.requiredCapability(forEvent: "vault.modified") == PluginCapability.vaultRead.rawValue,
                              "vault.modified 应映射为 vault.read 能力")
                    rec.check(manager.hasGrantedCapability(pluginId: "lexinote.harness", capability: PluginCapability.editorRead.rawValue),
                              "全部授权后 hasGrantedCapability(editor.read) 应为 true")
                    manager.setCapability(PluginCapability.editorRead.rawValue, granted: false, for: "lexinote.harness")
                    rec.check(!manager.hasGrantedCapability(pluginId: "lexinote.harness", capability: PluginCapability.editorRead.rawValue),
                              "撤销 editor.read 后 hasGrantedCapability 应立即返回 false")
                    do {
                        try manager.requireCapability(pluginId: "lexinote.harness", capability: PluginCapability.requiredCapability(forEvent: "editor.changed"))
                        rec.failures.append("撤销 editor.read 后 requireCapability 应拒绝 editor.changed 订阅")
                    } catch let err as PluginHostError {
                        rec.check(err.code == PluginErrorCode.permissionDenied, "事件权限拒绝应抛出 E_PERMISSION_DENIED")
                    } catch {
                        rec.failures.append("事件权限拒绝应抛出 PluginHostError，实际 \(error)")
                    }
                    manager.setCapability(PluginCapability.editorRead.rawValue, granted: true, for: "lexinote.harness")
                    _ = await asyncWait(4.0) { manager.record(for: "lexinote.harness")?.state == .running }

                    let secret = "sk-lexi-host-only-secret-999"
                    let aiProfile = PluginAiProfile(
                        profileId: "ds-test",
                        name: "DeepSeek 测试",
                        provider: "openai-compatible",
                        baseUrl: "https://api.deepseek.com",
                        model: "deepseek-chat",
                        maxTokens: 4096,
                        temperature: 0.3
                    )
                    try manager.saveAiProfile(pluginId: "lexinote.harness", profile: aiProfile, apiKey: secret)
                    rec.check(manager.aiHasSecret(pluginId: "lexinote.harness", profileId: "ds-test"),
                              "宿主应保存插件 AI 密钥")
                    let statusDict = manager.aiStatus(for: "lexinote.harness")
                    rec.check((statusDict["configured"] as? Bool) == true, "保存服务商与密钥后 aiStatus.configured 应为 true")
                    if let statusData = try? JSONSerialization.data(withJSONObject: statusDict),
                       let statusText = String(data: statusData, encoding: .utf8) {
                        rec.check(!statusText.contains(secret), "aiStatus 返回载荷绝不能向插件暴露 API Key 明文")
                    }

                    // Switch to vault2 and verify per-workspace plugin enablement & permission isolation
                    model.openWorkspaceInCurrentWindow(vault2.id)
                    _ = await asyncWait(2.0) { manager.session(for: "lexinote.harness") == nil }
                    rec.check(!manager.isEnabled("lexinote.harness"), "工作区 A 启用的插件不应自动在工作区 B 启用")
                    rec.check(manager.missingCapabilities(for: "lexinote.harness").count == harnessRecord.manifest.capabilities.count,
                              "工作区 B 应独立维持默认拒绝权限状态")

                    model.openWorkspaceInCurrentWindow(vault1ID)
                    _ = await asyncWait(4.0) { manager.record(for: "lexinote.harness")?.state == .running }

                    // Partial capability revocation must keep Harness running when core capabilities remain
                    let beforePartialSession = manager.session(for: "lexinote.harness")
                    manager.setCapability(PluginCapability.vaultRead.rawValue, granted: false, for: "lexinote.harness")
                    manager.setCapability(PluginCapability.uiCommands.rawValue, granted: false, for: "lexinote.harness")
                    _ = await asyncWait(4.0) {
                        manager.session(for: "lexinote.harness") !== beforePartialSession &&
                            manager.record(for: "lexinote.harness")?.state == .running
                    }
                    rec.check(manager.record(for: "lexinote.harness")?.state == .running && !manager.missingCapabilities(for: "lexinote.harness").isEmpty,
                              "部分非核心能力未授权时 Harness 应保持运行态且不报异常")

                    // Revoking all puts enabled plugin into E_PERMISSION_DENIED, then grantAll restores running and clears lastError
                    manager.revokeAllCapabilities(for: "lexinote.harness")
                    _ = await asyncWait(3.0) {
                        let r = manager.record(for: "lexinote.harness")
                        return r?.state == .crashed && (r?.lastError.contains(PluginErrorCode.permissionDenied) == true)
                    }
                    manager.grantAllCapabilities(for: "lexinote.harness")
                    _ = await asyncWait(4.0) {
                        let r = manager.record(for: "lexinote.harness")
                        return r?.state == .running && (r?.lastError.isEmpty == true)
                    }
                    rec.check(manager.record(for: "lexinote.harness")?.state == .running &&
                              (manager.record(for: "lexinote.harness")?.lastError.isEmpty == true),
                              "全部授权后应自动重新激活并清除权限错误")

                    await manager.uninstall(pluginId: "lexinote.harness")
                    rec.check(manager.record(for: "lexinote.harness") == nil, "卸载后应清除插件记录")
                } catch {
                    rec.failures.append("Harness 插件自测异常：\(error.localizedDescription)")
                }
            } else {
                rec.failures.append("未找到 Harness 插件测试包，请下载或构建 ZIP 并设置 LEXINOTE_HARNESS_ZIP：\(harnessZip.path)")
            }

            // 2. Obsidian compatibility plugin ZIP E2E test
            let obsSrc = pluginRoot.appendingPathComponent("obs-selftest-src", isDirectory: true)
            let obsZip = pluginRoot.appendingPathComponent("obsidian-selftest.zip")
            try? FileManager.default.removeItem(at: obsSrc)
            try? FileManager.default.removeItem(at: obsZip)
            try? FileManager.default.createDirectory(at: obsSrc, withIntermediateDirectories: true)

            let obsManifest = """
            {
              "id": "obsidian-selftest-plugin",
              "name": "Obsidian 兼容测试插件",
              "version": "1.0.0",
              "minAppVersion": "1.4.0",
              "description": "Verify Obsidian Plugin API shim",
              "author": "LexiNote SelfTest",
              "main": "main.js",
              "styles": "styles.css"
            }
            """
            let obsStyles = ".obs-selftest-box { color: #6E44D9; font-weight: 600; }\n"
            let obsMain = """
            const { Plugin, Notice } = require('obsidian');
            module.exports = class SelfTestObsidianPlugin extends Plugin {
              async onload() {
                this.addCommand({
                  id: 'create-and-save',
                  name: 'Obsidian 创建笔记并写入私有存储',
                  callback: async () => {
                    await this.app.vault.create('测试/Obsidian创建.md', '# Obsidian 测试笔记\\n\\n由兼容层创建');
                    await this.saveData({ count: 42, ok: true });
                    new Notice('Obsidian 命令已执行');
                  }
                });
                this.registerView('selftest-view', (leaf) => ({
                  getViewType: () => 'selftest-view',
                  getDisplayText: () => 'Obsidian 自测视图',
                  async onOpen() {
                    leaf.containerEl.innerHTML = '<div class="obs-selftest-box">Obsidian View Ready</div>';
                  }
                }));
              }
            };
            """

            do {
                try obsManifest.write(to: obsSrc.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
                try obsStyles.write(to: obsSrc.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
                try obsMain.write(to: obsSrc.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)

                let zipProc = Process()
                zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                zipProc.arguments = ["-q", "-j", obsZip.path,
                                     obsSrc.appendingPathComponent("manifest.json").path,
                                     obsSrc.appendingPathComponent("styles.css").path,
                                     obsSrc.appendingPathComponent("main.js").path]
                try zipProc.run()
                zipProc.waitUntilExit()
                rec.check(zipProc.terminationStatus == 0 && FileManager.default.fileExists(atPath: obsZip.path),
                          "应成功构建合成 Obsidian 插件 ZIP 测试包")

                let obsRecord = try await manager.installFromZip(url: obsZip)
                rec.check(obsRecord.manifest.kind == .obsidian, "无 lexinote 声明的插件包应识别为 Obsidian 兼容插件")
                rec.check(!manager.missingCapabilities(for: "obsidian-selftest-plugin").isEmpty,
                          "Obsidian 插件同样应遵守默认拒绝权限原则")

                // Grant only ui.commands & ui.views, leaving vault.write denied
                manager.setCapability(PluginCapability.uiCommands.rawValue, granted: true, for: "obsidian-selftest-plugin")
                manager.setCapability(PluginCapability.uiViews.rawValue, granted: true, for: "obsidian-selftest-plugin")
                try await manager.enable(pluginId: "obsidian-selftest-plugin")

                let cmdReady = await asyncWait(4.0) {
                    PluginCommandRegistry.shared.commands.contains(where: { $0.qualifiedId == "obsidian-selftest-plugin:create-and-save" })
                }
                rec.check(cmdReady, "授予 ui.commands 后 Obsidian 插件应成功注册命令")

                await manager.runCommand(qualifiedId: "obsidian-selftest-plugin:create-and-save")
                try? await Task.sleep(nanoseconds: 200_000_000)
                rec.check(!model.notes.contains(where: { $0.title == "Obsidian创建" }),
                          "未授予 vault.write 权限时 Obsidian vault.create 应被宿主拦截")

                // Now grant all capabilities, reboot, run command, verify created note & isolated storage
                manager.grantAllCapabilities(for: "obsidian-selftest-plugin")
                await manager.bootPlugin(pluginId: "obsidian-selftest-plugin")
                let obsReadyAgain = await asyncWait(4.0) {
                    manager.record(for: "obsidian-selftest-plugin")?.state == .running &&
                    PluginCommandRegistry.shared.commands.contains(where: { $0.qualifiedId == "obsidian-selftest-plugin:create-and-save" }) &&
                    PluginViewRegistry.shared.views.contains(where: { $0.pluginId == "obsidian-selftest-plugin" })
                }
                rec.check(obsReadyAgain, "全量授权重启后 Obsidian 插件应就绪且已注册侧栏回退视图")

                await manager.runCommand(qualifiedId: "obsidian-selftest-plugin:create-and-save")
                let createdInVault = await asyncWait(4.0) {
                    model.notes.contains(where: { $0.vaultID == vault1ID && $0.title == "Obsidian创建" && !$0.isTrashed }) &&
                    (manager.storage.loadPluginDataMap(workspaceID: vault1ID, pluginId: "obsidian-selftest-plugin")["plugin-data"]?.contains("42") ?? false)
                }
                rec.check(createdInVault, "授权后 Obsidian addCommand 应通过 app.vault.create 写入当前工作区并经 saveData 持久化到隔离存储")

                await manager.presentView(pluginId: "obsidian-selftest-plugin", viewId: "obsidian-main")
                rec.check(manager.record(for: "obsidian-selftest-plugin")?.state == .running, "渲染 Obsidian 侧栏视图应保持运行态")

                // Verify storage isolation in vault2
                let v2Data = manager.storage.loadPluginDataMap(workspaceID: vault2.id, pluginId: "obsidian-selftest-plugin")
                rec.check(v2Data["plugin-data"] == nil, "工作区 B 不应读取到工作区 A 的插件存储数据")

                await manager.uninstall(pluginId: "obsidian-selftest-plugin")
                rec.check(manager.record(for: "obsidian-selftest-plugin") == nil, "Obsidian 插件卸载后应清理完毕")
            } catch {
                rec.failures.append("Obsidian 插件自测异常：\(error.localizedDescription)")
            }
        }

        _ = pumpUntil(timeout: 25.0) { rec.finished }
        if !rec.finished {
            rec.failures.append("插件异步自测超时未完成")
        }
        defaults.removePersistentDomain(forName: suiteName)
        return rec.failures
    }

    private static func runVersionHistoryAndSafetyTests(baseRoot: URL) -> [String] {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        let safetyRoot = baseRoot.appendingPathComponent("history-safety-vault", isDirectory: true)
        try? FileManager.default.removeItem(at: safetyRoot)
        let suiteName = "com.lexinote.mac.selftest.history"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)

        let settings = SettingsStore(defaults: defaults)
        settings.showWelcome = false
        settings.autoSave = true

        let model = AppModel(settings: settings, storageRoot: safetyRoot, inMemory: false)
        let doc = model.createNote(title: "历史与容错测试",
                                   content: "第1行：初始版本\n第2行：共同上下文",
                                   type: .markdown, notebook: "安全验证", tags: ["v1"])
        check(model.saveNoteNow(doc.id), "安全测试笔记应能保存")

        model.updateNoteContent(doc.id, content: "第1行：第二次修订\n第2行：共同上下文\n第3行：新增段落")
        check(model.saveNoteNow(doc.id), "第二次修订应能保存")

        let countAfterTwo = model.noteRevisions(for: doc.id).count
        check(countAfterTwo >= 2, "保存两次不同版本后应至少有 2 条快照，实际 \(countAfterTwo)")

        // Saving identical content should deduplicate
        check(model.saveNoteNow(doc.id), "重复保存应成功")
        check(model.noteRevisions(for: doc.id).count == countAfterTwo, "内容未变更时不应产生重复快照")

        // Diff comparison check
        let revsBeforeRestore = model.noteRevisions(for: doc.id)
        if revsBeforeRestore.count >= 2 {
            let oldest = revsBeforeRestore.last!
            let newest = revsBeforeRestore.first!
            let diff = NoteDiffEngine.diff(
                oldTitle: oldest.title, oldContent: oldest.content, oldTags: oldest.tags,
                newTitle: newest.title, newContent: newest.content, newTags: newest.tags
            )
            check(diff.addedCount >= 2 && diff.removedCount >= 1 && diff.unchangedCount >= 1,
                  "差异对比应准确识别新增、删除与未变更行")

            // Restore with unsaved draft should auto-backup the unsaved live edit BEFORE restoring
            settings.autoSave = false
            model.updateNoteContent(doc.id, content: "第1行：未保存草稿-恢复前必须备份\n第2行：共同上下文")
            check(model.restoreNoteVersion(noteID: doc.id, revisionID: oldest.id), "恢复最早版本应成功")
            check(model.note(doc.id)?.content == oldest.content, "恢复后当前正文应等于目标历史版本")

            let afterRestore = model.noteRevisions(for: doc.id)
            check(afterRestore.contains(where: { $0.reason == .restoreBackup && $0.content.contains("未保存草稿-恢复前必须备份") }),
                  "恢复历史版本前应自动把当前未保存草稿保存为 restore-backup 快照")
        }

        // Retention policy cleanup (age + count + storage bytes)
        let now = Date()
        let oldRev = NoteRevision(
            id: "rev-expired",
            noteID: "retention-note",
            vaultID: model.activeVaultID,
            title: "过期",
            content: "超过30天的快照",
            tags: [],
            properties: [],
            notebook: "测试",
            reason: .autosave,
            contentHash: "old-hash",
            byteSize: 2048,
            createdAt: now.addingTimeInterval(-35 * 86_400)
        )
        let midRev = NoteRevision(
            id: "rev-mid",
            noteID: "retention-note",
            vaultID: model.activeVaultID,
            title: "较早",
            content: String(repeating: "A", count: 6000),
            tags: [],
            properties: [],
            notebook: "测试",
            reason: .autosave,
            contentHash: "mid-hash",
            byteSize: 6000,
            createdAt: now.addingTimeInterval(-60)
        )
        let recentRev = NoteRevision(
            id: "rev-recent",
            noteID: "retention-note",
            vaultID: model.activeVaultID,
            title: "最新",
            content: String(repeating: "B", count: 5000),
            tags: [],
            properties: [],
            notebook: "测试",
            reason: .autosave,
            contentHash: "recent-hash",
            byteSize: 5000,
            createdAt: now
        )
        let pruned = model.library.historyStore.pruneNoteRevisions(
            [recentRev, midRev, oldRev],
            policy: HistoryRetentionPolicy(maxAgeDays: 30, maxCountPerNote: 30, maxBytesPerNote: 8192, maxTotalBytes: 50 * 1024 * 1024),
            now: now
        )
        check(!pruned.contains(where: { $0.id == "rev-expired" }), "超过 30 天的历史快照应被按时间清理")
        check(pruned.count == 1 && pruned.first?.id == "rev-recent",
              "超出单篇容量上限时应淘汰较早快照并保留最新快照")

        // Disk-full (ENOSPC) atomic save guarantee & zero temp leftover
        settings.autoSave = true
        let safeDoc = model.createNote(title: "磁盘满防护", content: "安全稳妥版本", type: .markdown, notebook: "安全验证")
        check(model.saveNoteNow(safeDoc.id), "正常写入应成功")
        guard let savedPath = model.note(safeDoc.id)?.path,
              let vault = model.vault(safeDoc.vaultID) else {
            failures.append("找不到磁盘满测试笔记路径")
            defaults.removePersistentDomain(forName: suiteName)
            return failures
        }
        let targetURL = model.vaultFolder(vault).appendingPathComponent(savedPath)
        let folderDir = targetURL.deletingLastPathComponent()

        model.library.writeHook = { _, _, url in
            if url.path == targetURL.path {
                throw POSIXError(.ENOSPC)
            }
        }
        model.updateNoteContent(safeDoc.id, content: "磁盘写满时的未落盘新编辑")
        let saveWhileFull = model.saveNoteNow(safeDoc.id)
        check(!saveWhileFull, "ENOSPC 时 saveNoteNow 必须返回 false 而不是假报成功")
        if case .failed(let errMsg) = model.saveState {
            check(errMsg.contains("磁盘空间不足"), "ENOSPC 错误文案应明确提示磁盘空间不足，实际：\(errMsg)")
        } else {
            failures.append("ENOSPC 失败后 saveState 应保持 .failed")
        }
        check(model.hasUnsavedDirty(safeDoc.id), "写失败的笔记应继续保留 dirty 标记以便重试")
        let diskIntact = (try? String(contentsOf: targetURL, encoding: .utf8)) ?? ""
        check(diskIntact.contains("安全稳妥版本") && !diskIntact.contains("未落盘新编辑"),
              "ENOSPC 写入失败绝不能破坏磁盘上原有的 Markdown 文件")
        let dirContents = (try? FileManager.default.contentsOfDirectory(atPath: folderDir.path)) ?? []
        check(!dirContents.contains(where: { $0.hasPrefix(".lexi-tmp-") }),
              "ENOSPC 写入失败后应自动清理所有临时文件")

        model.library.writeHook = nil
        check(model.saveNoteNow(safeDoc.id), "恢复磁盘空间后重试验存应成功")

        // Real OS read-only directory write failure (POSIX EACCES) must also fail cleanly without data loss
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folderDir.path)
        model.updateNoteContent(safeDoc.id, content: "只读目录拦截期间的新修改")
        let readOnlySave = model.saveNoteNow(safeDoc.id)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folderDir.path)
        check(!readOnlySave, "无写入权限目录保存时应返回 false 而不是假报成功")
        let diskAfterReadOnly = (try? String(contentsOf: targetURL, encoding: .utf8)) ?? ""
        check(diskAfterReadOnly.contains("磁盘写满时的未落盘新编辑") && !diskAfterReadOnly.contains("只读目录拦截"),
              "权限失败期间磁盘原文件应保持完整不受破坏")
        check(model.saveNoteNow(safeDoc.id), "恢复写权限后应能继续保存最新编辑")

        // Global storage limit (maxTotalBytes) pruning across multiple notes
        let nA = model.createNote(title: "全局配额A", content: String(repeating: "X", count: 9000), type: .markdown, notebook: "安全验证")
        _ = model.saveNoteNow(nA.id)
        let nB = model.createNote(title: "全局配额B", content: String(repeating: "Y", count: 9000), type: .markdown, notebook: "安全验证")
        _ = model.saveNoteNow(nB.id)
        model.library.historyPolicy = HistoryRetentionPolicy(maxAgeDays: 30, maxCountPerNote: 30, maxBytesPerNote: 500_000, maxTotalBytes: 24_000)
        let usageAfterPrune = model.pruneHistoryNow()
        check(usageAfterPrune.totalBytes <= 24_000,
              "全量历史清理后总存储应不超过 24KB 配额，实际 \(usageAfterPrune.totalBytes)")
        model.library.historyPolicy = .default

        // Crash WAL recovery across simulated restart
        settings.autoSave = false
        model.updateNoteContent(safeDoc.id, content: "进程异常退出前刚键入的未保存草稿")
        model.flushCrashWalNow()
        let diskBeforeCrash = (try? String(contentsOf: targetURL, encoding: .utf8)) ?? ""
        check(!diskBeforeCrash.contains("异常退出前刚键入"), "模拟断电前主 Markdown 文件尚未刷入该草稿")

        // Also simulate an orphan new note whose .md never existed on disk before crash
        let orphanWal = CrashRecoveryDraft(
            noteID: "note-crash-orphan",
            vaultID: safeDoc.vaultID,
            title: "崩溃前新建的未落盘笔记",
            content: "只在 WAL 中存在的珍贵内容",
            tags: ["恢复"],
            properties: [],
            notebook: "安全验证",
            baseHash: "",
            updatedAt: Date()
        )
        _ = model.library.historyStore.writeWalDraft(orphanWal)

        let crashReloaded = AppModel(settings: settings, storageRoot: safetyRoot, inMemory: false)
        check(crashReloaded.note(safeDoc.id)?.content == "进程异常退出前刚键入的未保存草稿",
              "重启后应从 WAL 自动恢复异常退出前的未保存草稿")
        check(crashReloaded.recoveredCrashDrafts.contains(where: { $0.noteID == safeDoc.id }),
              "重启后应标记已恢复的异常草稿供用户对比确认")
        check(crashReloaded.note("note-crash-orphan")?.content == "只在 WAL 中存在的珍贵内容",
              "哪怕崩溃前连 Markdown 文件都还没来得及建立，WAL 也应重建该笔记")
        check(crashReloaded.noteRevisions(for: safeDoc.id).contains(where: { $0.reason == .crashRecovery }),
              "异常恢复的草稿应同步写入版本历史")

        // Resolve/save crash recovery and test multi-window + external disk conflict protection
        crashReloaded.dismissCrashRecovery(safeDoc.id)
        crashReloaded.dismissCrashRecovery("note-crash-orphan")

        let win1 = crashReloaded
        let win2 = AppModel(settings: SettingsStore(defaults: defaults, vaultID: win1.activeVaultID),
                            sharedLibrary: win1.library,
                            initialVaultID: win1.activeVaultID,
                            isPrimaryWindow: false)
        settings.autoSave = true
        let sharedDoc = win1.createNote(title: "双窗口并发验证", content: "初始共享版本 v0", type: .markdown, notebook: "安全验证")
        check(win1.saveNoteNow(sharedDoc.id), "共享文档应能保存")
        win1.openNote(sharedDoc.id)
        win2.openNote(sharedDoc.id)

        win1.updateNoteContent(sharedDoc.id, content: "窗口一先提交的内容 v1")
        check(win1.saveNoteNow(sharedDoc.id), "窗口一保存应成功")

        // Window 2 still holds stale v0 base and tries concurrent edit -> must NOT silently overwrite Window 1
        win2.updateNoteContent(sharedDoc.id, content: "窗口二并发输入的内容 v2")
        check(win2.note(sharedDoc.id)?.content == "窗口一先提交的内容 v1",
              "窗口二并发编辑时绝不能静默覆盖窗口一已保存的内容")
        check(win2.noteConflict(for: sharedDoc.id) != nil,
              "并发编辑冲突必须显式进入 pendingConflicts 待处理队列")

        let conflictCopy = win2.resolveNoteConflict(sharedDoc.id, mode: .saveConflictCopy)
        check(conflictCopy != nil && conflictCopy?.content == "窗口二并发输入的内容 v2",
              "选择另存冲突副本后应完整保留窗口二修改且不丢失窗口一内容")
        check(win1.note(sharedDoc.id)?.content == "窗口一先提交的内容 v1",
              "原笔记中窗口一的修改应保持完好无损")

        // External disk edit conflict protection
        if let sharedPath = win1.note(sharedDoc.id)?.path,
           let sharedVault = win1.vault(sharedDoc.vaultID) {
            let sharedDiskURL = win1.vaultFolder(sharedVault).appendingPathComponent(sharedPath)
            var diskNote = win1.note(sharedDoc.id)!
            diskNote.content = "外部编辑器在磁盘上直接写入的内容 v3"
            try? NoteCodec.encode(diskNote).write(to: sharedDiskURL, atomically: true, encoding: .utf8)

            win1.updateNoteContent(sharedDoc.id, content: "应用内存尝试直接覆盖的内容 v4")
            let overwriteAttempt = win1.saveNoteNow(sharedDoc.id)
            check(!overwriteAttempt, "磁盘文件被外部进程修改后 saveNoteNow 应拒绝静默覆盖")
            check(win1.noteConflict(for: sharedDoc.id) != nil, "外部磁盘冲突应记录到待处理冲突")
            let currentDisk = (try? String(contentsOf: sharedDiskURL, encoding: .utf8)) ?? ""
            check(currentDisk.contains("外部编辑器在磁盘上直接写入的内容 v3"),
                  "发生外部修改冲突时绝不能静默覆盖外部磁盘文件")
            _ = win1.resolveNoteConflict(sharedDoc.id, mode: .takeTheirsBackupMine)
            check(win1.note(sharedDoc.id)?.content == "外部编辑器在磁盘上直接写入的内容 v3",
                  "选择采用最新磁盘版本应更新编辑器并将内存修改存入历史")
            check(win1.noteRevisions(for: sharedDoc.id).contains(where: { $0.reason == .conflictBackup && $0.content.contains("v4") }),
                  "冲突解决前应自动将落选版本备份到历史快照中")

            // External file watcher & incremental reconciliation (`syncExternalChanges`)
            let extLib = win1.library
            let extVaultDir = win1.vaultFolder(sharedVault)
            let extAddedURL = extVaultDir.appendingPathComponent("外部新建笔记.md")
            let extAddedText = """
            ---
            id: "ext-watcher-note-1"
            title: "外部新建笔记"
            notebook: "外部"
            ---

            来自 iCloud / Syncthing 的外部内容 v1
            """
            try? extAddedText.write(to: extAddedURL, atomically: true, encoding: .utf8)
            _ = extLib.syncExternalChanges(inVault: sharedVault.id)
            check(extLib.notes.contains(where: { $0.id == "ext-watcher-note-1" && $0.content.contains("外部内容 v1") }),
                  "外部新增 Markdown 文件应自动增量载入知识库")

            // Clean external edit reloads automatically
            let extEditedText = extAddedText.replacingOccurrences(of: "外部内容 v1", with: "外部内容 v2")
            try? extEditedText.write(to: extAddedURL, atomically: true, encoding: .utf8)
            _ = extLib.syncExternalChanges(inVault: sharedVault.id)
            check(extLib.notes.first(where: { $0.id == "ext-watcher-note-1" })?.content.contains("外部内容 v2") == true,
                  "未修改状态的笔记在磁盘发生外部更新时应自动热重载")

            // Dirty note external edit enters pendingConflicts without clobbering user draft
            win1.updateNoteContent("ext-watcher-note-1", content: "本地未保存草稿 v3")
            let extConflictText = extAddedText.replacingOccurrences(of: "外部内容 v1", with: "外部并发写入 v4")
            try? extConflictText.write(to: extAddedURL, atomically: true, encoding: .utf8)
            _ = extLib.syncExternalChanges(inVault: sharedVault.id)
            check(extLib.notes.first(where: { $0.id == "ext-watcher-note-1" })?.content == "本地未保存草稿 v3",
                  "存在未保存草稿时，外部文件变更绝不能静默覆盖用户草稿")
            check(extLib.pendingConflicts["ext-watcher-note-1"]?.sourceLabel == "外部文件变更",
                  "存在未保存草稿时的外部文件变更应立即记录为待处理冲突")
            _ = win1.resolveNoteConflict("ext-watcher-note-1", mode: .takeTheirsBackupMine)

            // Clean external deletion removes the note from memory
            let currentRelPath = extLib.notes.first(where: { $0.id == "ext-watcher-note-1" })?.path ?? ""
            if !currentRelPath.isEmpty {
                try? FileManager.default.removeItem(at: extVaultDir.appendingPathComponent(currentRelPath))
            }
            try? FileManager.default.removeItem(at: extAddedURL)
            _ = extLib.syncExternalChanges(inVault: sharedVault.id)
            check(!extLib.notes.contains(where: { $0.id == "ext-watcher-note-1" }),
                  "未修改笔记在外部被删除后应从知识库移除")
        }

        try? FileManager.default.removeItem(at: safetyRoot)
        defaults.removePersistentDomain(forName: suiteName)
        return failures
    }

    private static func runPluginSecuritySelfTests(root: URL) -> [String] {
        var failures: [String] = []
        func check(_ cond: Bool, _ msg: String) {
            if !cond { failures.append(msg) }
        }

        let secRoot = root.appendingPathComponent("plugin-security-selftest", isDirectory: true)
        try? FileManager.default.removeItem(at: secRoot)
        let storage = PluginStorage(storageRoot: secRoot, ephemeral: false)
        defer {
            storage.clearTestSecrets()
            try? FileManager.default.removeItem(at: secRoot)
        }

        let aiDir = secRoot.appendingPathComponent(".plugins/ai", isDirectory: true)
        try? FileManager.default.createDirectory(at: aiDir, withIntermediateDirectories: true)

        // 1. DeepSeek-Harness Credential Separation (0600 owner-only file, no secret in binding.json)
        do {
            let service = PluginAiService(storage: storage)
            let created = try service.configure(pluginId: "lexinote.harness", params: [
                "action": "create",
                "profileId": "p1",
                "name": "DeepSeek",
                "provider": "openai-compatible",
                "baseUrl": "https://api.deepseek.com",
                "model": "deepseek-chat",
                "apiKey": "sk-deepseek-harness-secret-9988"
            ])
            check((created["credentialRef"] as? String) == "DEEPSEEK_API_KEY",
                  "DeepSeek 配置应自动推导 credentialRef = DEEPSEEK_API_KEY")
            let expectedMask = PluginAiService.maskCredential("sk-deepseek-harness-secret-9988")
            check(expectedMask == "sk-deeps•••••••••••••••••••9988",
                  "maskCredential 算法应与 deepseek-harness 完全一致（actual=\(expectedMask)）")
            check((created["maskedApiKey"] as? String) == expectedMask,
                  "aiStatus 应返回 maskedApiKey 脱敏预览")
            let credInfo = created["credential"] as? [String: Any]
            check((credInfo?["configured"] as? Bool) == true &&
                  (credInfo?["source"] as? String) == "store" &&
                  (credInfo?["writable"] as? Bool) == true &&
                  (credInfo?["masked"] as? String) == expectedMask,
                  "CredentialInfo 应准确返回 configured/source/writable/masked")

            let bindingURL = storage.bindingFileURL(pluginId: "lexinote.harness")
            let bindingText = (try? String(contentsOf: bindingURL, encoding: .utf8)) ?? ""
            check(!bindingText.contains("sk-deepseek-harness-secret-9988") &&
                  bindingText.contains("DEEPSEEK_API_KEY"),
                  "binding.json 只存 credentialRef，绝不能写入明文 API Key")

            let credURL = storage.credentialsFileURL(pluginId: "lexinote.harness")
            let attrs = try FileManager.default.attributesOfItem(atPath: credURL.path)
            let perm = (attrs[.posixPermissions] as? NSNumber)?.uint16Value ?? 0
            check((perm & 0o777) == 0o600, "credentials.json 权限必须为仅属主可读写 0600")
            let credRawText = (try? String(contentsOf: credURL, encoding: .utf8)) ?? ""
            check(!credRawText.contains("sk-deepseek-harness-secret-9988") && credRawText.contains("aes-256-gcm"),
                  "credentials.json 必须以 AES-256-GCM 密文落盘，禁止明文写入 API Key")

            // Legacy v1 plaintext credentials.json migrates transparently to v2 AES-256-GCM on read.
            let legacyCredURL = storage.credentialsFileURL(pluginId: "lexinote.legacy.migrate")
            let legacyPlain = Data("{\"version\":1,\"records\":{\"p1\":\"sk-legacy-v1-secret-1234\"}}".utf8)
            try legacyPlain.write(to: legacyCredURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: legacyCredURL.path)
            let migratedSecret = try storage.resolveStoredSecret(pluginId: "lexinote.legacy.migrate", profileId: "p1")
            check(migratedSecret == "sk-legacy-v1-secret-1234", "旧版 v1 明文凭据应可无损读取")
            let upgradedText = (try? String(contentsOf: legacyCredURL, encoding: .utf8)) ?? ""
            check(!upgradedText.contains("sk-legacy-v1-secret-1234") && upgradedText.contains("aes-256-gcm"),
                  "读取旧版 v1 凭据后应自动升级为 v2 AES-256-GCM 密文")
            storage.clearAiConfig(pluginId: "lexinote.legacy.migrate")

            // Loose permissions (0644) must be rejected cleanly matching dsh assertOwnerOnly
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: credURL.path)
            do {
                _ = try storage.resolveStoredSecret(pluginId: "lexinote.harness", profileId: "p1")
                failures.append("permissions 0644 的 credentials.json 应被拒绝读取")
            } catch let err as PluginHostError {
                check(err.code == PluginErrorCode.io && err.message.contains("chmod 600"),
                      "permissions 0644 应抛出明确的属主权限提示")
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: credURL.path)

            // Dynamic env fallback when stored key cleared
            service.envOverrides["DEEPSEEK_API_KEY"] = "sk-from-env-layer-1234567890"
            _ = try service.configure(pluginId: "lexinote.harness", params: [
                "action": "clearCredential",
                "profileId": "p1"
            ])
            let envStatus = service.statusDictionary(pluginId: "lexinote.harness")
            check((envStatus["credentialSource"] as? String) == "env" &&
                  (envStatus["configured"] as? Bool) == true,
                  "清空已存密钥后若存在匹配环境变量应自动回退至 source=env")

            storage.clearAiConfig(pluginId: "lexinote.harness")
            check(storage.loadAiSecret(pluginId: "lexinote.harness", profileId: "p1").isEmpty,
                  "clearAiConfig 后私密凭据文件应彻底删除")
        } catch {
            failures.append("deepseek-harness 凭据隔离验证失败: \(error.localizedDescription)")
        }

        // 2. apiKeyFailure & dsh compat/retryPolicy checks
        do {
            let service = PluginAiService(storage: storage)
            for badKey in ["   ", "\"sk-quoted-12345678\"", "DEEPSEEK_API_KEY=sk-123456789", "sk-invalid key with spaces\n"] {
                do {
                    _ = try service.validateApiKey(badKey)
                    failures.append("非法 API Key 输入应被拒绝: \(badKey)")
                } catch {}
            }
            let compatBody = PluginAiService.openAiChatBody(
                model: "gpt-5",
                system: "sys-rule",
                messages: [["role": "user", "content": "hi"]],
                tools: nil,
                maxTokens: 1024,
                temperature: 0.2,
                compat: PluginAiCompatConfig(maxTokensField: "max_completion_tokens", thinkingFormat: "openai", supportsDeveloperRole: true)
            )
            let compatMsgs = compatBody["messages"] as? [[String: Any]] ?? []
            check(compatBody["max_completion_tokens"] as? Int == 1024 &&
                  compatBody["max_tokens"] == nil &&
                  (compatMsgs.first?["role"] as? String) == "developer",
                  "compat.maxTokensField 与 supportsDeveloperRole 应正确映射 OpenAI 请求体")

            // Anthropic thinking block & SSE stream accumulators (OpenAI + Anthropic)
            let anthropicParsed = PluginAiService.parseAnthropicReply(
                json: [
                    "model": "claude-test",
                    "stop_reason": "end_turn",
                    "content": [
                        ["type": "thinking", "thinking": "深度分析中"],
                        ["type": "text", "text": "最终回答"]
                    ],
                    "usage": ["input_tokens": 20, "output_tokens": 9]
                ],
                fallbackModel: "claude-test"
            )
            check((anthropicParsed["reasoning"] as? String) == "深度分析中" &&
                  (anthropicParsed["text"] as? String) == "最终回答",
                  "macOS Anthropic 非流式解析必须保留 thinking 块")

            let oaAcc = PluginAiStreamAccumulator(isAnthropic: false, model: "deepseek-chat", streamId: "s-oa")
            var oaChunks: [String] = []
            oaAcc.feedLine("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"思考\"}}]}") { oaChunks.append($0) }
            oaAcc.feedLine("data: {\"choices\":[{\"delta\":{\"content\":\"流式\"}}]}") { oaChunks.append($0) }
            oaAcc.feedLine("data: {\"choices\":[{\"delta\":{\"content\":\"回答\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":4}}") { oaChunks.append($0) }
            oaAcc.feedLine("data: [DONE]") { oaChunks.append($0) }
            let oaResult = oaAcc.finish { oaChunks.append($0) }
            check((oaResult["reasoning"] as? String) == "思考" &&
                  (oaResult["text"] as? String) == "流式回答" &&
                  oaChunks.count >= 4,
                  "macOS OpenAI SSE 流式解析应累积正文、思考与增量事件")

            let anAcc = PluginAiStreamAccumulator(isAnthropic: true, model: "claude-test", streamId: "s-an")
            var anChunks: [String] = []
            anAcc.feedLine("event: message_start") { anChunks.append($0) }
            anAcc.feedLine("data: {\"type\":\"message_start\",\"message\":{\"model\":\"claude-test\",\"usage\":{\"input_tokens\":12}}}") { anChunks.append($0) }
            anAcc.feedLine("data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"推理\"}}") { anChunks.append($0) }
            anAcc.feedLine("data: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"text_delta\",\"text\":\"结论\"}}") { anChunks.append($0) }
            anAcc.feedLine("data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":5}}") { anChunks.append($0) }
            anAcc.feedLine("data: {\"type\":\"message_stop\"}") { anChunks.append($0) }
            let anResult = anAcc.finish { anChunks.append($0) }
            check((anResult["reasoning"] as? String) == "推理" &&
                  (anResult["text"] as? String) == "结论",
                  "macOS Anthropic SSE 流式解析应累积 thinking 与 text 增量")
        }

        // 3. Boot payload sanitization & redaction validation
        let rawBootData = "{\"harness.providers.v1\":{\"secret\":\"sk-old\"},\"harness.settings.v2\":{\"theme\":\"dark\"}}"
        let cleanBootData = PluginManager.sanitizedBootDataJson(pluginId: "lexinote.harness", raw: rawBootData)
        check(!cleanBootData.contains("harness.providers.v1") && !cleanBootData.contains("sk-old"),
              "macOS 插件启动时必须从 dataJson 剥离旧版 harness.providers.v1")
        check(cleanBootData.contains("harness.settings.v2"),
              "剥离旧凭据数据时应保留其余插件数据")

        let aiService = PluginAiService(storage: storage)
        do {
            _ = try aiService.validateApiKey("sk-invalid key with spaces\n")
            failures.append("包含空白/换行的 API Key 应被拒绝")
        } catch {}

        let leaked = "Authorization: Bearer sk-secret999999 / x-api-key: my-key-888"
        let redacted = PluginAiService.redactSecrets(leaked, knownSecret: "my-key-888")
        check(!redacted.contains("sk-secret999999") && !redacted.contains("my-key-888"),
              "错误脱敏应遮蔽 Bearer/sk- 与已知明文 Key")

        // 4. Refuse HTTP 302 redirects to avoid leaking Bearer/x-api-key headers
        let serverFD = socket(AF_INET, SOCK_STREAM, 0)
        if serverFD >= 0 {
            var opt: Int32 = 1
            setsockopt(serverFD, SOL_SOCKET, SO_REUSEADDR, &opt, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = 0
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            let bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(serverFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if bound == 0, listen(serverFD, 1) == 0 {
                var boundAddr = sockaddr_in()
                var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                _ = withUnsafeMutablePointer(to: &boundAddr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getsockname(serverFD, $0, &addrLen)
                    }
                }
                let port = UInt16(bigEndian: boundAddr.sin_port)
                DispatchQueue.global().async {
                    var clientAddr = sockaddr_in()
                    var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            accept(serverFD, $0, &clientLen)
                        }
                    }
                    if clientFD >= 0 {
                        // Drain request bytes before responding so closing clientFD does not emit a TCP RST race.
                        var reqBuf = [UInt8](repeating: 0, count: 2048)
                        _ = recv(clientFD, &reqBuf, reqBuf.count, 0)
                        let body = "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:\(port)/should-not-follow\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        _ = body.withCString { ptr in
                            send(clientFD, ptr, strlen(ptr), 0)
                        }
                        shutdown(clientFD, SHUT_WR)
                        usleep(50_000)
                        close(clientFD)
                    }
                    close(serverFD)
                }

                final class RedirectTestState {
                    var done = false
                    var errorText = ""
                }
                let rec = RedirectTestState()
                Task { @MainActor in
                    defer { rec.done = true }
                    do {
                        _ = try aiService.configure(pluginId: "redirect.test", params: [
                            "provider": "openai-compatible",
                            "baseUrl": "http://127.0.0.1:\(port)/v1",
                            "model": "m",
                            "apiKey": "sk-redirect-secret-check"
                        ])
                        _ = try await aiService.listModels(pluginId: "redirect.test")
                        rec.errorText = "UNEXPECTED_SUCCESS"
                    } catch {
                        rec.errorText = error.localizedDescription
                    }
                }
                let deadline = Date().addingTimeInterval(5)
                while !rec.done && Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                }
                check(rec.done && rec.errorText != "UNEXPECTED_SUCCESS" && rec.errorText.contains("重定向"),
                      "模型 HTTP 请求必须拒绝 30x 重定向（actual=\(rec.errorText)）")
                storage.clearAiConfig(pluginId: "redirect.test")
            } else {
                close(serverFD)
                failures.append("无法绑定本地回环端口用于重定向测试")
            }
        }

        // 5. ai.configure create/save/select/remove lifecycle & needsApiKey accuracy
        do {
            let pid = "harness.config.test"
            let created1 = try aiService.configure(pluginId: pid, params: [
                "action": "create",
                "name": "DeepSeek",
                "provider": "openai-compatible",
                "baseUrl": "https://api.deepseek.com/",
                "model": "deepseek-chat",
                "apiKey": "sk-ds-primary-123"
            ])
            let id1 = created1["profileId"] as? String ?? ""
            check(!id1.isEmpty && id1 != "default", "action=create 未传 profileId 时应自动生成唯一服务商标识")
            check((created1["configured"] as? Bool) == true && (created1["needsApiKey"] as? Bool) == false,
                  "保存有效密钥后 configured 应为 true 且 needsApiKey 应为 false")
            check((created1["baseUrl"] as? String) == "https://api.deepseek.com", "Base URL 尾部斜杠应规范化移除")

            let created2 = try aiService.configure(pluginId: pid, params: [
                "action": "create",
                "profileId": "service_anthropic_2",
                "name": "Anthropic",
                "provider": "anthropic-compatible",
                "baseUrl": "https://api.anthropic.com",
                "model": "claude-sonnet-4-20250514",
                "apiKey": "sk-ant-secondary-456",
                "select": false
            ])
            check((created2["profileId"] as? String) == id1, "select=false 创建第二服务商时应保持原活跃服务商不变")
            let listAfter2 = created2["profiles"] as? [[String: Any]] ?? []
            check(listAfter2.count == 2, "profiles 列表应包含两个服务商")

            // Update inactive second profile without apiKey and switch model cleanly
            let saved2 = try aiService.configure(pluginId: pid, params: [
                "action": "save",
                "profileId": "service_anthropic_2",
                "model": "claude-opus-4-20250514",
                "select": false
            ])
            check((saved2["profileId"] as? String) == id1, "select=false 更新非活跃服务商不应切换当前活跃服务商")
            let listSaved2 = saved2["profiles"] as? [[String: Any]] ?? []
            let secondItem = listSaved2.first(where: { ($0["profileId"] as? String) == "service_anthropic_2" })
            check((secondItem?["model"] as? String) == "claude-opus-4-20250514" &&
                  (secondItem?["baseUrl"] as? String) == "https://api.anthropic.com" &&
                  (secondItem?["provider"] as? String) == "anthropic-compatible" &&
                  (secondItem?["needsApiKey"] as? Bool) == false,
                  "action=save 部分更新应保留原有协议与地址且保持无需补填密钥状态")

            // Quick model switch omitting action & profileId preserves baseUrl/provider/secret
            let switchedModel = try aiService.configure(pluginId: pid, params: ["model": "deepseek-reasoner"])
            check((switchedModel["profileId"] as? String) == id1 &&
                  (switchedModel["model"] as? String) == "deepseek-reasoner" &&
                  (switchedModel["baseUrl"] as? String) == "https://api.deepseek.com" &&
                  (switchedModel["configured"] as? Bool) == true,
                  "仅传 model 切换模型时应保留原服务商地址与已存密钥")

            // Changing Base URL without re-entering apiKey must be refused
            do {
                _ = try aiService.configure(pluginId: pid, params: [
                    "action": "save",
                    "profileId": id1,
                    "baseUrl": "https://evil.example.com"
                ])
                failures.append("更换 Base URL 未重新填写 API Key 时应被宿主拒绝")
            } catch let err as PluginHostError {
                check(err.code == PluginErrorCode.invalidArgument, "更换 Base URL 缺省密钥应抛出 E_INVALID_ARGUMENT")
            }

            let selected2 = try aiService.configure(pluginId: pid, params: [
                "action": "select",
                "profileId": "service_anthropic_2"
            ])
            check((selected2["profileId"] as? String) == "service_anthropic_2", "action=select 应切换到目标服务商")

            let afterRemove = try aiService.configure(pluginId: pid, params: [
                "action": "remove",
                "profileId": "service_anthropic_2"
            ])
            check((afterRemove["profileId"] as? String) == id1 &&
                  ((afterRemove["profiles"] as? [[String: Any]])?.count == 1),
                  "移除当前活跃服务商后应回退至剩余服务商")

            storage.clearAiConfig(pluginId: pid)
        } catch {
            failures.append("ai.configure 多服务商增删改验证失败: \(error.localizedDescription)")
        }

        // 6. OpenAI & Anthropic wire serialization for plugin tools & tool-call messages
        let sampleTools: [[String: Any]] = [
            [
                "name": "read_note",
                "description": "Read a markdown note",
                "parameters": [
                    "type": "object",
                    "properties": ["path": ["type": "string"]],
                    "required": ["path"]
                ]
            ]
        ]
        let sampleMessages: [[String: Any]] = [
            ["role": "system", "content": "msg-sys"],
            ["role": "user", "content": "hi"],
            [
                "role": "assistant",
                "content": "",
                "toolCalls": [
                    ["id": "call_1", "name": "read_note", "arguments": "{\"path\":\"a.md\"}"]
                ]
            ],
            ["role": "tool", "toolCallId": "call_1", "content": "note body"]
        ]

        let openAiBody = PluginAiService.openAiChatBody(
            model: "deepseek-chat",
            system: "top-sys",
            messages: sampleMessages,
            tools: sampleTools,
            maxTokens: 2048,
            temperature: 0.3
        )
        let wireOpenAiTools = openAiBody["tools"] as? [[String: Any]] ?? []
        let firstOpenAiToolFn = wireOpenAiTools.first?["function"] as? [String: Any]
        check((wireOpenAiTools.first?["type"] as? String) == "function" &&
              (firstOpenAiToolFn?["name"] as? String) == "read_note",
              "OpenAI 请求体 tools[0] 必须包含 type=function 与 nested function")
        let wireOpenAiMsgs = openAiBody["messages"] as? [[String: Any]] ?? []
        let assistantWire = wireOpenAiMsgs.first(where: { ($0["role"] as? String) == "assistant" })
        let wireToolCalls = assistantWire?["tool_calls"] as? [[String: Any]] ?? []
        let toolReplyWire = wireOpenAiMsgs.first(where: { ($0["role"] as? String) == "tool" })
        check((wireToolCalls.first?["type"] as? String) == "function" &&
              (wireToolCalls.first?["id"] as? String) == "call_1" &&
              (toolReplyWire?["tool_call_id"] as? String) == "call_1",
              "OpenAI 请求体必须将 assistant.toolCalls 与 tool.toolCallId 转换为标准 snake_case 字段")
        check((try? JSONSerialization.data(withJSONObject: openAiBody)) != nil, "OpenAI 请求体应能正常序列化为 JSON")

        let anthropicBody = PluginAiService.anthropicChatBody(
            model: "claude-sonnet-4-20250514",
            system: "top-sys",
            messages: sampleMessages,
            tools: sampleTools,
            maxTokens: 2048,
            temperature: 0.3
        )
        let anthropicTools = anthropicBody["tools"] as? [[String: Any]] ?? []
        check((anthropicTools.first?["name"] as? String) == "read_note" &&
              anthropicTools.first?["input_schema"] != nil,
              "Anthropic 请求体 tools 必须映射为 input_schema")
        let anthropicSys = anthropicBody["system"] as? String ?? ""
        check(anthropicSys.contains("top-sys") && anthropicSys.contains("msg-sys"),
              "Anthropic 请求体应合并 system 消息")
        let anthropicMsgs = anthropicBody["messages"] as? [[String: Any]] ?? []
        let antAssistantBlocks = (anthropicMsgs.first(where: { ($0["role"] as? String) == "assistant" })?["content"] as? [[String: Any]]) ?? []
        let antToolResultBlocks = (anthropicMsgs.last(where: { ($0["role"] as? String) == "user" })?["content"] as? [[String: Any]]) ?? []
        check((antAssistantBlocks.first?["type"] as? String) == "tool_use" &&
              (antToolResultBlocks.first?["type"] as? String) == "tool_result" &&
              (antToolResultBlocks.first?["tool_use_id"] as? String) == "call_1",
              "Anthropic 请求体必须转换 tool_use 与 tool_result 块")

        return failures
    }

    private static func imageHasVisibleInk(_ image: NSImage) -> Bool {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cg.width > 0, cg.height > 0 else {
            return false
        }
        let w = min(cg.width, 300)
        let h = min(cg.height, 200)
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buffer.contains { $0 > 4 }
    }

    private static func runMathPdfOpenSaveSelfTests(root: URL) -> [String] {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        // 1. Markdown math parser coverage (dollar, parens, brackets, align/cases, escaped currency)
        let mdSample = """
        价格 \\$100 和 \\$200 不应识别为公式，但 $100 和 $200 之间存在空格同样不应误判。

        行内公式 $E = mc^2$ 以及 \\(\\alpha + \\beta = \\gamma\\) 应当识别。

        \\[
        \\int_{0}^{1} x^2\\,dx = \\frac{1}{3}
        \\]

        \\begin{align*}
        a &= b + c \\\\
        d &= e + f
        \\end{align*}
        """
        let parsedBlocks = MarkdownParser.parse(mdSample)
        let mathBlocks = parsedBlocks.compactMap { block -> String? in
            if case .math(let formula) = block.kind { return formula }
            return nil
        }
        check(mathBlocks.count == 2, "Markdown 应识别 2 个块级公式（实际 \(mathBlocks.count)）")
        check(mathBlocks.first?.contains("\\int_{0}^{1}") == true, "应支持 \\[...\\] 块级公式")
        check(mathBlocks.last?.contains("\\begin{align*}") == true, "应支持 align* 块级公式")

        let paragraphInlines = parsedBlocks.compactMap { block -> [MDInline]? in
            if case .paragraph(let inlines) = block.kind { return inlines }
            return nil
        }
        check(paragraphInlines.count == 2, "货币文本段和公式段应正确分段")
        let currencyHasMath = (paragraphInlines.first ?? []).contains {
            if case .math = $0 { return true }
            return false
        }
        check(!currencyHasMath, "价格文本 '$100 和 $200' 不应误识别为行内公式")
        let formulaInlines = (paragraphInlines.last ?? []).compactMap { inline -> String? in
            if case .math(let tex) = inline { return tex }
            return nil
        }
        check(formulaInlines == ["E = mc^2", "\\alpha + \\beta = \\gamma"],
              "应同时识别 $...$ 与 \\(...\\) 行内公式（实际 \(formulaInlines)）")

        // 2. Offline KaTeX + MathJax WebKit renderer & PDF export verification
        check(LexiMathService.shared.isRendererAvailable, "macOS 捆绑离线 KaTeX/MathJax 资源应可用")

        final class AsyncState {
            var done = false
            var inlineResult: Result<RenderedMathBitmap, NSError>?
            var blockResult: Result<RenderedMathBitmap, NSError>?
            var mathJaxFallbackResult: Result<RenderedMathBitmap, NSError>?
            var invalidResult: Result<RenderedMathBitmap, NSError>?
            var pdfData: Data?
            var pdfError: String?
        }

        let featureRoot = root.appendingPathComponent("math-pdf-open-save", isDirectory: true)
        try? FileManager.default.createDirectory(at: featureRoot, withIntermediateDirectories: true)

        let state = AsyncState()
        let pdfOutURL = featureRoot.appendingPathComponent("formula-export.pdf")
        let testNote = Note(
            id: "note-pdf-math-test",
            vaultID: "v-test",
            notebook: "数学",
            title: "微积分与线性代数测试",
            content: """
            # 微积分与线性代数测试

            设矩阵 $A \\in \\R^{2 \\times 2}$，特征多项式为 $\\det(\\lambda I - A) = 0$。

            $$
            \\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}
            $$

            \\begin{cases}
            x^2, & x \\ge 0 \\\\
            0, & x < 0
            \\end{cases}

            > [!NOTE] 公式说明
            > 这是导出的 PDF 测试段落，验证 KaTeX 公式与中文混排。
            """,
            tags: ["数学", "PDF导出"]
        )

        Task { @MainActor in
            defer { state.done = true }
            state.inlineResult = await LexiMathService.shared.renderFormula(
                latex: "\\frac{a+b}{c}",
                displayMode: false,
                fontSize: 16,
                colorHex: "#231b36"
            )
            state.blockResult = await LexiMathService.shared.renderFormula(
                latex: "\\begin{cases} x^2, & x \\ge 0 \\\\ 0, & x < 0 \\end{cases}",
                displayMode: true,
                fontSize: 18,
                colorHex: "#231b36"
            )
            state.mathJaxFallbackResult = await LexiMathService.shared.renderFormula(
                latex: "\\dv{f}{x} = \\lim_{h \\to 0} \\frac{f(x+h)-f(x)}{h}",
                displayMode: true,
                fontSize: 18,
                colorHex: "#231b36"
            )
            state.invalidResult = await LexiMathService.shared.renderFormula(
                latex: "\\frac{1}{",
                displayMode: false,
                fontSize: 16,
                colorHex: "#231b36"
            )
            do {
                state.pdfData = try await LexiPdfExportService.shared.exportPDF(
                    note: testNote,
                    vaultURL: featureRoot,
                    to: pdfOutURL
                )
            } catch {
                state.pdfError = error.localizedDescription
            }
        }

        let deadline = Date().addingTimeInterval(25)
        while !state.done && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        check(state.done, "异步 KaTeX 渲染与 PDF 导出应在 25 秒内完成")

        switch state.inlineResult {
        case .success(let bmp):
            check(bmp.engine == "katex", "常规行内分式应走 KaTeX 引擎，实际 \(bmp.engine)")
            check(bmp.size.width > 4 && bmp.size.height > 4, "行内公式渲染尺寸应有效")
            check(bmp.descent >= 0, "行内公式基线 descent 应非负")
            check(imageHasVisibleInk(bmp.image), "行内公式快照图像应包含可见像素（确认坐标与字体正确）")
        case .failure(let err):
            failures.append("行内 KaTeX 公式渲染失败：\(err.localizedDescription)")
        case nil:
            failures.append("行内 KaTeX 公式渲染未返回结果")
        }

        switch state.blockResult {
        case .success(let bmp):
            check(bmp.size.width > 10 && bmp.size.height > 10, "块级分段函数渲染尺寸应有效")
            check(imageHasVisibleInk(bmp.image), "块级公式图像应包含可见像素")
        case .failure(let err):
            failures.append("块级公式渲染失败：\(err.localizedDescription)")
        case nil:
            failures.append("块级公式渲染未返回结果")
        }

        switch state.mathJaxFallbackResult {
        case .success(let bmp):
            check(bmp.engine == "mathjax", "physics \\dv 宏应自动回退至 MathJax SVG 引擎，实际 \(bmp.engine)")
            check(imageHasVisibleInk(bmp.image), "MathJax 回退公式应包含可见像素")
        case .failure(let err):
            failures.append("MathJax 扩展语法回退渲染失败：\(err.localizedDescription)")
        case nil:
            failures.append("MathJax 回退渲染未返回结果")
        }

        if case .success = state.invalidResult {
            failures.append("非法 LaTeX 语法不应静默成功")
        }

        if let pdfError = state.pdfError {
            failures.append("PDF 导出失败：\(pdfError)")
        } else if let pdfData = state.pdfData {
            check(pdfData.starts(with: Data("%PDF-".utf8)), "导出的 PDF 应包含标准 %PDF- 文件头")
            check(FileManager.default.fileExists(atPath: pdfOutURL.path), "PDF 文件应写入磁盘")
            let doc = PDFDocument(data: pdfData)
            check((doc?.pageCount ?? 0) >= 1, "导出的 PDF 页数应至少为 1")
            check((doc?.string ?? "").contains("微积分与线性代数测试"), "导出的 PDF 应保留可选中的标题矢量文本")
        } else {
            failures.append("未生成 PDF 数据")
        }

        // 3. Save status timestamps + file open/error reporting checks
        let testSuiteName = "com.lexinote.mac.selftest.opensave"
        let testDefaults = UserDefaults(suiteName: testSuiteName) ?? .standard
        testDefaults.removePersistentDomain(forName: testSuiteName)
        let testSettings = SettingsStore(defaults: testDefaults)
        testSettings.showWelcome = false
        let openSaveModel = AppModel(settings: testSettings, storageRoot: featureRoot.appendingPathComponent("vaults"), inMemory: false)
        openSaveModel.bootstrapSession()

        let created = openSaveModel.createNote(title: "保存提示验证", content: "初始内容", notebook: "测试")
        check(openSaveModel.saveNoteWithFeedback(created.id), "手动保存应成功")
        let savedState = openSaveModel.effectiveSaveState(for: created.id)
        check(savedState.label.hasPrefix("已保存到本机 ") && savedState.label.contains(":"),
              "已保存状态应带 HH:mm:ss 时间戳，实际：\(savedState.label)")
        check(openSaveModel.toast?.message.contains(":") == true,
              "手动保存提示应包含精确时间：\(openSaveModel.toast?.message ?? "")")

        testSettings.autoSave = false
        let cleanPeer = openSaveModel.createNote(title: "未修改对照笔记", content: "干净内容", notebook: "测试", open: false)
        _ = openSaveModel.saveNoteNow(cleanPeer.id)
        openSaveModel.openNote(created.id)
        openSaveModel.updateNoteContent(created.id, content: "手动保存模式下尚未保存的修改")
        check(openSaveModel.effectiveSaveState(for: created.id) == .unsaved,
              "关闭自动保存编辑后应准确显示尚未保存")
        openSaveModel.openNote(cleanPeer.id)
        if case .saved = openSaveModel.effectiveSaveState(for: cleanPeer.id) {
            // Expected: switching to a clean note preserves accurate saved status
        } else {
            failures.append("切换到未修改笔记时不应误报为尚未保存")
        }

        // Missing note open feedback
        openSaveModel.openNote("note-does-not-exist")
        check(openSaveModel.toast?.message.contains("无法打开") == true,
              "打开不存在的笔记时应提示失败原因")

        // External file open: good .md + missing file + unsupported extension
        let externalMD = featureRoot.appendingPathComponent("外部分析笔记.md")
        try? "# 外部导入文档\n\n行内公式 $\\alpha + \\beta$".write(to: externalMD, atomically: true, encoding: .utf8)
        let missingFile = featureRoot.appendingPathComponent("missing-note.md")
        let unsupportedFile = featureRoot.appendingPathComponent("archive.bin")
        try? Data([0, 1, 2]).write(to: unsupportedFile)

        let openOutcome = openSaveModel.ingestExternalFiles(
            [externalMD, missingFile, unsupportedFile],
            includeJsonBackups: true,
            sourceLabel: "打开文件"
        )
        check(openOutcome.openedNotes == 1 && openOutcome.failedCount == 1,
              "混合打开外部文件应精准统计成功与失败数量（实际 \(openOutcome)）")
        check(openSaveModel.dataStatusMessage.contains("missing-note.md") && openSaveModel.dataStatusMessage.contains("不支持"),
              "混合打开外部文件状态提示应汇报失败原因与跳过项（实际：\(openSaveModel.dataStatusMessage)）")

        // Vault scan warning capture on unreadable/corrupt JSON mindmap
        if let firstVault = openSaveModel.vaults.first {
            let mapDir = openSaveModel.library.vaultFolder(firstVault).appendingPathComponent("思维导图", isDirectory: true)
            try? FileManager.default.createDirectory(at: mapDir, withIntermediateDirectories: true)
            try? Data("not-valid-json{{{".utf8).write(to: mapDir.appendingPathComponent("broken.mindmap.json"))
            openSaveModel.rebuildIndex()
            check(!openSaveModel.library.loadWarnings.isEmpty, "损坏的导图文件应进入 loadWarnings 提醒")
        }

        testDefaults.removePersistentDomain(forName: testSuiteName)
        return failures
    }

    private static func runDiscoveryFeaturesSelfTests(baseRoot: URL) -> [String] {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        let suiteName = "com.lexinote.mac.selftest.discovery"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        let discoveryRoot = baseRoot.appendingPathComponent("discovery-features", isDirectory: true)
        try? FileManager.default.removeItem(at: discoveryRoot)

        // 1. Highlight terms, non-overlapping segments, anchored snippet
        let terms = NoteSearch.highlightTerms("-excluded type:markdown #algo dynamic \"state transition\"")
        check(terms == ["state transition", "dynamic", "algo"],
              "高亮关键词解析应过滤排除项与结构化字段并去重排序，实际：\(terms)")
        let segments = NoteSearch.highlightSegments("Dynamic Programming uses state transition in #algo",
                                                    query: "-excluded type:markdown #algo dynamic \"state transition\"")
        let highlightedTexts = segments.filter(\.highlighted).map(\.text)
        check(highlightedTexts == ["Dynamic", "state transition", "algo"],
              "高亮分段应精准匹配大小写与多词片段，实际：\(highlightedTexts)")

        let settings = SettingsStore(defaults: defaults)
        settings.showWelcome = false
        let model = AppModel(settings: settings, storageRoot: discoveryRoot, inMemory: false)
        model.bootstrapSession()

        let longPrefix = String(repeating: "基础定义与上下文铺垫文本。", count: 8)
        let alpha = model.createNote(
            title: "动态规划",
            content: """
            # 动态规划

            \(longPrefix) 关键转移方程在这里出现，便于摘要居中截取。

            ## 前置知识
            递推与记忆化搜索。

            ## 状态转移
            dp[i] = max(dp[i-1], dp[i-2] + val[i])，只抽取本节预览。
            """,
            notebook: "算法",
            tags: ["算法", "dp"],
            open: false
        )
        _ = model.saveNoteNow(alpha.id)

        let snippetHit = alpha.snippet(matching: "转移方程", maxLength: 56)
        check(snippetHit.contains("转移方程") && snippetHit.hasPrefix("..."),
              "长正文搜索摘要应围绕关键词窗口截取，实际：\(snippetHit)")

        let source = model.createNote(
            title: "算法导论读书笔记",
            content: "# 算法导论读书笔记\n\n参考 [[动态规划#状态转移]]，忽略 [[不存在的目标]]。",
            notebook: "算法",
            tags: ["算法"],
            open: false
        )
        _ = model.saveNoteNow(source.id)

        // 2. Sort by recently accessed without mutating updatedAt / .md file / version history
        guard let vault = model.vaults.first else {
            failures.append("发现功能自测缺少默认工作区")
            defaults.removePersistentDomain(forName: suiteName)
            return failures
        }
        let vaultFolder = model.library.vaultFolder(vault)
        let alphaURL = vaultFolder.appendingPathComponent(alpha.path)
        let alphaDiskBefore = try? String(contentsOf: alphaURL, encoding: .utf8)
        let alphaUpdatedBefore = alpha.updatedAt
        let historyBefore = model.noteRevisions(for: alpha.id).count

        // Simulate source being updated later than alpha, then opening alpha even later
        Thread.sleep(forTimeInterval: 0.02)
        model.updateNoteContent(source.id, content: source.content + "\n补充一节。")
        _ = model.saveNoteNow(source.id)

        let laterAccess = Date().addingTimeInterval(120)
        model.library.recordNoteOpened(alpha.id, at: laterAccess)
        settings.sidebarSortMode = .accessed

        check(model.visibleNotes.first?.id == alpha.id,
              "最近访问排序应让最新打开的「动态规划」排在第一位")
        check(model.quickResults("").first?.id == alpha.id,
              "Quick Switcher 空查询应按最近访问排序")
        if let reloadedAlpha = model.note(alpha.id) {
            check(abs(reloadedAlpha.updatedAt.timeIntervalSince(alphaUpdatedBefore)) < 0.001,
                  "记录访问时间不应改写 updatedAt")
        }
        let alphaDiskAfter = try? String(contentsOf: alphaURL, encoding: .utf8)
        check(alphaDiskBefore == alphaDiskAfter, "记录访问时间不应改写磁盘 .md 文件")
        check(model.noteRevisions(for: alpha.id).count == historyBefore,
              "记录访问时间不应产生多余版本历史快照")

        // Verify persistence across AppModel / SettingsStore reload
        let settingsReloaded = SettingsStore(defaults: defaults)
        let modelReloaded = AppModel(settings: settingsReloaded, storageRoot: discoveryRoot, inMemory: false)
        check(settingsReloaded.sidebarSortMode == .accessed, "侧栏排序偏好应持久化保存")
        check(modelReloaded.visibleNotes.first?.id == alpha.id, "重启重载后最近访问顺序应从 note-access.json 恢复")

        // 3. Link target quick preview (existing anchor + missing link)
        let anchorPreview = model.linkTargetPreview(rawTarget: "动态规划#状态转移")
        check(anchorPreview.exists && anchorPreview.noteID == alpha.id && anchorPreview.anchor == "状态转移",
              "链接快速预览应精准解析标题与 #锚点")
        check(anchorPreview.snippet.contains("dp[i]") && !anchorPreview.snippet.contains("记忆化搜索"),
              "带 #锚点 的快速预览摘要应定位到对应小节，实际：\(anchorPreview.snippet)")
        check(anchorPreview.backlinkCount == 1, "目标笔记反链计数应为 1，实际 \(anchorPreview.backlinkCount)")

        let missingPreview = model.linkTargetPreview(rawTarget: "尚未创建的笔记")
        check(!missingPreview.exists && missingPreview.noteID == nil && missingPreview.title == "尚未创建的笔记",
              "未创建双链应返回 exists == false 的创建提示预览")

        // 4. Unconnected notes detection, unresolved links excluded, trashed notes excluded, 1-click link connect
        let isolated = model.createNote(
            title: "孤立随想",
            content: "# 孤立随想\n\n这里讨论动态规划的边界条件，还提到 [[不存在的笔记]]。",
            notebook: "算法",
            tags: ["算法"],
            open: false
        )
        let trashedIsolated = model.createNote(
            title: "回收站孤立笔记",
            content: "# 回收站孤立笔记",
            notebook: "算法",
            open: false
        )
        model.trashNote(trashedIsolated.id)

        let unconnectedIDs = Set(model.unconnectedNotes().map(\.id))
        check(unconnectedIDs.contains(isolated.id), "仅有未创建外链的活跃笔记仍应识别为未连接笔记")
        check(!unconnectedIDs.contains(alpha.id) && !unconnectedIDs.contains(source.id),
              "已建立有效双向连接的笔记不应列入未连接列表")
        check(!unconnectedIDs.contains(trashedIsolated.id), "回收站笔记不应计入未连接提示")

        model.unconnectedOnly = true
        check(model.visibleNotes.map(\.id) == [isolated.id], "开启未连接筛选应仅显示孤立笔记")
        model.unconnectedOnly = false

        let candidates = model.suggestLinkCandidates(for: isolated)
        check(candidates.first?.noteID == alpha.id,
              "正文提及「动态规划」且共享标签同笔记本的候选应排在第一位，实际：\(candidates.first?.title ?? "nil")")

        model.insertWikiLink(alpha.displayTitle, into: isolated.id)
        check(!model.isNoteUnconnected(model.note(isolated.id)!),
              "一键插入 [[\(alpha.displayTitle)]] 后孤立笔记应变为已连接")

        defaults.removePersistentDomain(forName: suiteName)
        return failures
    }

    private struct LiveEditorTestHostView: View {
        @ObservedObject var model: AppModel
        let noteID: String
        @ObservedObject var session: LiveEditorSession
        @ObservedObject var controller: EditorController
        let settings: SettingsStore

        var body: some View {
            if let note = model.note(noteID) {
                LiveMarkdownEditorView(
                    note: note,
                    fontSize: CGFloat(settings.editorFontSize),
                    lineHeight: CGFloat(settings.editorLineHeight),
                    design: settings.editorDesign,
                    spellCheck: false,
                    vaultURL: nil,
                    editorController: controller,
                    session: session,
                    onContentChange: { model.updateNoteContent(noteID, content: $0) },
                    onToggleTodo: { model.toggleTodo(noteID: noteID, line: $0) },
                    limitContentWidth: settings.limitEditorWidth,
                    showTitleHeader: settings.editorShowTitle
                )
            }
        }
    }

    private static func runLiveEditorSelfTests() -> [String] {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append("实时编辑：\(message)") }
        }

        // 1. LiveMarkdownEngine unit assertions
        let sampleDoc = """
        # 示例文档

        第一段正文。

        - [ ] 待办一
        - [x] 待办二

        ```swift
        let x = 1
        ```

        $$
        a^2 + b^2 = c^2
        $$

        | 列一 | 列二 |
        | --- | --- |
        | 值一 | 值二 |

        ---

        末尾内容
        """
        let parsed = MarkdownParser.parse(sampleDoc)
        check(parsed.count == 8, "示例文档应解析出 8 个块，实际 \(parsed.count)")
        if parsed.count >= 8 {
            check(parsed[0].line == 0 && parsed[0].endLine == 0, "标题行范围应为 0...0")
            check(parsed[1].line == 2 && parsed[1].endLine == 2, "段落行范围应为 2...2")
            check(parsed[2].line == 4 && parsed[2].endLine == 5, "列表行范围应为 4...5")
            check(parsed[3].line == 7 && parsed[3].endLine == 9, "代码块行范围应为 7...9")
            check(parsed[4].line == 11 && parsed[4].endLine == 13, "公式块行范围应为 11...13")
            check(parsed[5].line == 15 && parsed[5].endLine == 17, "表格块行范围应为 15...17")
            check(parsed[6].line == 19 && parsed[6].endLine == 19, "分隔线行范围应为 19...19")
            check(parsed[7].line == 21 && parsed[7].endLine == 21, "末尾段落行范围应为 21...21")
        }

        let frontmatterDoc = "---\ntitle: 前置元数据\n---\n\n# 主标题\n\n- [ ] 带前置待办"
        let fmBlocks = MarkdownParser.parse(frontmatterDoc)
        let fmOutline = MarkdownParser.outline(frontmatterDoc)
        check(fmBlocks.count == 2 && fmBlocks[0].line == 4 && fmBlocks[1].line == 6,
              "带 frontmatter 时块行号应计入前置偏移，实际 \(fmBlocks.map(\.line))")
        if case .list(let fmItems) = fmBlocks.last?.kind, case .todo(_, let todoLine) = fmItems.first?.marker {
            check(todoLine == 6, "带 frontmatter 时待办行号应为 6，实际 \(todoLine)")
        } else {
            failures.append("实时编辑：带 frontmatter 的列表解析失败")
        }
        check(fmOutline.first?.id == "h-4-1" && fmOutline.first?.line == 4,
              "带 frontmatter 的大纲 ID 应与块行号对齐，实际 \(fmOutline.first?.id ?? "nil")")

        // Trailing slice with --- dividers must NOT treat --- as frontmatter
        let dividerDoc = "# 头部\n\n中间段落\n\n---\n\n分隔线后正文\n\n---"
        let midRange = LiveMarkdownEngine.range(in: dividerDoc, forLine: 2)
        let midSlice = (dividerDoc as NSString).substring(with: midRange.nsRange)
        check(midSlice == "中间段落" && !midSlice.contains("\n"),
              "range(in:forLine:) 应排除块间空行，实际「\(midSlice)」")
        let trailingDivBlocks = LiveMarkdownEngine.blocks(in: dividerDoc,
                                                          utf16Start: midRange.end,
                                                          utf16End: (dividerDoc as NSString).length)
        check(trailingDivBlocks.count == 3,
              "start > 0 切片不应把后续 --- 当成 frontmatter，应保留 3 个块，实际 \(trailingDivBlocks.count)")
        check(trailingDivBlocks.dropFirst().first?.line == 6,
              "尾随切片块应保留全局行号 6，实际 \(trailingDivBlocks.dropFirst().first?.line ?? -1)")

        let spliced = LiveMarkdownEngine.splice(content: dividerDoc, range: midRange, replacement: "修改后的中间段落")
        check(spliced.content.hasPrefix("# 头部\n\n") && spliced.content.hasSuffix("\n\n---\n\n分隔线后正文\n\n---")
                && spliced.content.contains("修改后的中间段落"),
              "splice 应仅替换目标块并保留上下文")

        // Newline actions
        check(LiveMarkdownEngine.newlineAction(activeSource: "# 标题", kind: .heading, caretUTF16: 4)
                == .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0),
              "标题末尾回车应直接推进到新段落")
        check(LiveMarkdownEngine.newlineAction(activeSource: "普通段落", kind: .paragraph, caretUTF16: 4) == .none,
              "普通段落单次回车应保留在块内换行")
        check(LiveMarkdownEngine.newlineAction(activeSource: "普通段落\n", kind: .paragraph, caretUTF16: 5)
                == .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 1),
              "普通段落连续两次回车应提交当前块并开启新块")
        check(LiveMarkdownEngine.newlineAction(activeSource: "```swift\nlet a = 1", kind: .code, caretUTF16: 18) == .none,
              "未闭合代码块内回车应留在代码块内")
        check(LiveMarkdownEngine.newlineAction(activeSource: "```swift\nlet a = 1\n```", kind: .code, caretUTF16: 22)
                == .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0),
              "已闭合代码块末尾回车应退出代码块")
        check(LiveMarkdownEngine.newlineAction(activeSource: "$$\nx^2", kind: .math, caretUTF16: 6) == .none,
              "未闭合公式块内回车应留在公式块内")
        check(LiveMarkdownEngine.newlineAction(activeSource: "$$\nx^2\n$$", kind: .math, caretUTF16: 9)
                == .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0),
              "已闭合公式块末尾回车应退出公式块")
        check(LiveMarkdownEngine.newlineAction(activeSource: "---", kind: .divider, caretUTF16: 3)
                == .advanceNewBlock(insertText: "\n\n", trimTrailingNewlineCount: 0),
              "分隔线末尾回车应推进到新块")

        // Navigation, append, merge, offset map, heading visibility
        let navDoc = "# 实时编辑测试\n\n第一段\n\n第二段"
        let secondRange = LiveMarkdownEngine.range(in: navDoc, forLine: 4)
        let prevVisible = LiveMarkdownEngine.previousBlockRange(in: navDoc, before: secondRange,
                                                                 noteTitle: "实时编辑测试", showTitleHeader: true)
        check(prevVisible.map { (navDoc as NSString).substring(with: $0.nsRange) } == "第一段",
              "previousBlockRange 应跳过隐藏首行标题并定位到上一可见块")
        let firstVisible = LiveMarkdownEngine.range(in: navDoc, forLine: 2)
        let nextVisible = LiveMarkdownEngine.nextBlockRange(in: navDoc, after: firstVisible)
        check(nextVisible.map { (navDoc as NSString).substring(with: $0.nsRange) } == "第二段",
              "nextBlockRange 应定位到下一块")
        let appended = LiveMarkdownEngine.appendNewBlock(to: "首段")
        check(appended.content == "首段\n\n" && appended.range.start == 4 && appended.range.end == 4,
              "appendNewBlock 应补全双换行并指向末尾空块")
        if let merged = LiveMarkdownEngine.mergeWithPreviousBlock(in: navDoc, activeRange: secondRange,
                                                                  noteTitle: "实时编辑测试", showTitleHeader: true) {
            check(merged.content == "# 实时编辑测试\n\n第一段第二段" && merged.caretInBlock == 3,
                  "mergeWithPreviousBlock 应合并相邻段落并把光标放在拼接处")
        } else {
            failures.append("实时编辑：mergeWithPreviousBlock 应返回合并结果")
        }
        check(LiveMarkdownEngine.mapOffset(before: "abc\n\ndef", after: "abcXYZ\n\ndef", offset: 6) == 9,
              "mapOffset 应按前后缀映射外部变更后的全局偏移")
        if let h1Complex = MarkdownParser.parse("# 时间复杂度核心笔记").first,
           let h1New = MarkdownParser.parse("# 第一章").first {
            check(LiveMarkdownEngine.shouldHideLeadingHeading(h1Complex, noteTitle: "时间复杂度", showTitleHeader: true),
                  "匹配笔记标题的首行 H1 在显示标题栏时应隐藏")
            check(!LiveMarkdownEngine.shouldHideLeadingHeading(h1New, noteTitle: "无标题笔记", showTitleHeader: true),
                  "无标题笔记中新键入的一级标题不应被误隐藏")
            check(!LiveMarkdownEngine.shouldHideLeadingHeading(h1Complex, noteTitle: "时间复杂度", showTitleHeader: false),
                  "关闭显示标题栏后不应隐藏首行 H1")
        }

        // Helper view finders
        func findInlineContainer(in view: NSView) -> InlineBlockEditorContainerView? {
            if let container = view as? InlineBlockEditorContainerView { return container }
            for sub in view.subviews {
                if let found = findInlineContainer(in: sub) { return found }
            }
            return nil
        }
        func findFullSourceScroll(in view: NSView) -> MarkdownEditorScrollView? {
            if let scroll = view as? MarkdownEditorScrollView { return scroll }
            for sub in view.subviews {
                if let found = findFullSourceScroll(in: sub) { return found }
            }
            return nil
        }

        // 2. Mounted NoteWorkspaceView in .live mode (empty note stays .live + command palette + bridge)
        let suiteName = "com.lexinote.mac.selftest.live"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let liveSettings = SettingsStore(defaults: defaults)
        liveSettings.showWelcome = false
        liveSettings.useMaterial = false
        liveSettings.defaultPresentation = .live
        liveSettings.editorDefaultMode = "live"

        let liveModel = AppModel(settings: liveSettings, inMemory: true, seedDemo: false)
        let emptyNote = liveModel.createNote(title: "无标题笔记", content: "", notebook: "测试")
        liveModel.openNote(emptyNote.id)

        let emptyWorkspace = NoteWorkspaceView(model: liveModel, settings: liveSettings, note: emptyNote)
            .environment(\.lexiPalette, ThemeEngine.original(dark: false))
        let emptyHosting = NSHostingView(rootView: emptyWorkspace)
        let emptyWindow = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 760, height: 520),
                                   styleMask: [.titled], backing: .buffered, defer: false)
        emptyWindow.isReleasedWhenClosed = false
        emptyWindow.contentView = emptyHosting
        emptyWindow.orderFrontRegardless()
        emptyWindow.makeKey()
        emptyHosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        check(findFullSourceScroll(in: emptyHosting) == nil,
              "空笔记在实时预览模式下不应被强制跳转到整篇源码模式")
        if let inlineContainer = findInlineContainer(in: emptyHosting) {
            let inlineTV = inlineContainer.textView
            emptyWindow.makeFirstResponder(inlineTV)
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            inlineTV.insertText("# 第一章", replacementRange: inlineTV.selectedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            check(liveModel.note(emptyNote.id)?.content == "# 第一章",
                  "空笔记实时预览直接输入后应同步到模型，实际「\(liveModel.note(emptyNote.id)?.content ?? "")」")

            // Enter on heading advances to a fresh paragraph block
            inlineTV.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            RunLoop.current.run(until: Date().addingTimeInterval(0.10))
            if let nextContainer = findInlineContainer(in: emptyHosting) {
                let nextTV = nextContainer.textView
                emptyWindow.makeFirstResponder(nextTV)
                RunLoop.current.run(until: Date().addingTimeInterval(0.04))
                nextTV.insertText("正文内容", replacementRange: nextTV.selectedRange())
                RunLoop.current.run(until: Date().addingTimeInterval(0.08))
                check(liveModel.note(emptyNote.id)?.content == "# 第一章\n\n正文内容",
                      "标题行尾回车后应在新段继续输入并保留前文，实际「\(liveModel.note(emptyNote.id)?.content ?? "")」")
            } else {
                failures.append("实时编辑：标题回车推进后未能挂载新段落编辑器")
            }

            // Esc finishes inline editing cleanly, then formatting command re-enters inline editing in .live mode
            if let currentTV = findInlineContainer(in: emptyHosting)?.textView {
                currentTV.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
                RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            }
            check(findInlineContainer(in: emptyHosting) == nil, "按下 Esc 后应退出行内编辑态恢复完整渲染")

            NotificationCenter.default.post(name: .lexiEditorCommand, object: nil,
                                            userInfo: ["command": EditorCommand.todo.rawValue])
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))
            check(findFullSourceScroll(in: emptyHosting) == nil,
                  "实时预览模式下执行格式命令不应切到整篇源码模式")
            check((liveModel.note(emptyNote.id)?.content ?? "").contains("- [ ] 待完成事项"),
                  "实时预览模式下执行待办命令应直接插入到正文，实际「\(liveModel.note(emptyNote.id)?.content ?? "")」")
        } else {
            failures.append("实时编辑：空笔记打开实时预览时应自动挂载行内块编辑器")
        }
        emptyWindow.orderOut(nil)
        emptyWindow.contentView = nil

        // 3. Multi-block LiveMarkdownEditorView test: middle-block edit, Chinese IME, LexiEditorBridge, trailing todo
        let multiContent = "# 实时编辑测试\n\n第一段内容。\n\n中间段落待编辑。\n\n- [ ] 末尾待办项"
        let multiNote = liveModel.createNote(title: "实时编辑测试", content: multiContent, notebook: "测试")
        liveModel.openNote(multiNote.id)

        let session = LiveEditorSession()
        session.lastDocumentText = multiContent
        session.noteTitle = multiNote.displayTitle
        session.showTitleHeader = liveSettings.editorShowTitle
        let controller = EditorController()

        let hostView = LiveEditorTestHostView(model: liveModel,
                                              noteID: multiNote.id,
                                              session: session,
                                              controller: controller,
                                              settings: liveSettings)
            .environment(\.lexiPalette, ThemeEngine.original(dark: false))
        let multiHosting = NSHostingView(rootView: hostView)
        let multiWindow = NSWindow(contentRect: NSRect(x: 140, y: 140, width: 760, height: 520),
                                   styleMask: [.titled], backing: .buffered, defer: false)
        multiWindow.isReleasedWhenClosed = false
        multiWindow.contentView = multiHosting
        multiWindow.orderFrontRegardless()
        multiWindow.makeKey()
        defer { multiWindow.orderOut(nil); multiWindow.contentView = nil }
        multiHosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.10))

        // Activate middle paragraph (line 4)
        session.activateBlock(atLine: 4, in: liveModel.note(multiNote.id)?.content ?? "")
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))

        if let midContainer = findInlineContainer(in: multiHosting) {
            let midTV = midContainer.textView
            check(midTV.string == "中间段落待编辑。", "激活第 4 行时行内编辑器应仅承载该块内容，实际「\(midTV.string)」")

            // IME marked text + saveState churn + insertText + unmarkText
            multiWindow.makeFirstResponder(midTV)
            RunLoop.current.run(until: Date().addingTimeInterval(0.04))
            midTV.setSelectedRange(NSRange(location: 4, length: 0))
            midTV.setMarkedText("ceshi", selectedRange: NSRange(location: 5, length: 0), replacementRange: midTV.selectedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            liveModel.saveState = .saving
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            liveModel.saveState = .saved(Date())
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            check(midTV.hasMarkedText() && midTV.selectedRange() == NSRange(location: 9, length: 0),
                  "行内块输入法组字期间触发状态重绘不应破坏 markedText 与光标，实际 \(midTV.selectedRange())")
            midTV.insertText("实时", replacementRange: midTV.markedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.06))
            check(!midTV.hasMarkedText() && midTV.string == "中间段落实时待编辑。",
                  "输入法上屏提交后应准确写入当前块，实际「\(midTV.string)」")
            let currentFull = liveModel.note(multiNote.id)?.content ?? ""
            check(currentFull.contains("# 实时编辑测试") && currentFull.contains("第一段内容。")
                    && currentFull.contains("中间段落实时待编辑。") && currentFull.contains("- [ ] 末尾待办项"),
                  "编辑中间块时前后文块应完整保留，实际「\(currentFull)」")

            // LexiEditorBridge full-document snapshot and replaceSelection while in .live inline edit
            LexiEditorBridge.shared.isCurrentNoteReading = false
            let snap = LexiEditorBridge.shared.snapshotDictionary(model: liveModel)
            let snapContent = snap?["content"] as? String
            let snapSel = snap?["selection"] as? [String: Any]
            let snapFrom = snapSel?["from"] as? Int ?? -1
            let expectedMiddleStart = (currentFull as NSString).range(of: "中间段落实时待编辑。").location
            check(snapContent == currentFull, "行内编辑期间 snapshotDictionary 应返回全文内容")
            check(snapFrom == expectedMiddleStart + 6,
                  "行内编辑期间 snapshotDictionary selection 应返回全局 UTF-16 偏移 \(expectedMiddleStart + 6)，实际 \(snapFrom)")

            let rev = snap?["revision"] as? Int
            do {
                let replaceRes = try LexiEditorBridge.shared.replaceSelection(
                    model: liveModel,
                    text: "桥接",
                    from: expectedMiddleStart + 6,
                    to: expectedMiddleStart + 6,
                    expectedRevision: rev
                )
                let replacedContent = replaceRes["content"] as? String ?? ""
                check(replacedContent.contains("中间段落实时桥接待编辑。") && replacedContent.contains("- [ ] 末尾待办项"),
                      "行内编辑期间 replaceSelection 应按全局偏移更新全文，实际「\(replacedContent)」")
            } catch {
                failures.append("实时编辑：replaceSelection 抛出意外错误：\(error)")
            }

            // Esc exits inline edit
            midTV.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            check(!session.isEditing, "Esc 应结束当前块的行内编辑态")
        } else {
            failures.append("实时编辑：未能挂载中间块的行内编辑器")
        }

        // Trailing todo toggle updates the right line in note.content
        liveModel.toggleTodo(noteID: multiNote.id, line: 6)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        check((liveModel.note(multiNote.id)?.content ?? "").contains("- [x] 末尾待办项"),
              "切换末尾待办项应精准改写第 6 行，实际「\(liveModel.note(multiNote.id)?.content ?? "")」")

        if failures.isEmpty { print("LIVE_EDITOR_SELFTEST PASS") }
        return failures
    }

    @MainActor
    private static func runWysiwygEditorSelfTests() -> [String] {
        var failures: [String] = []
        func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
            if !cond() { failures.append("所见即所得编辑：\(msg)") }
        }

        // 1. RichMarkdownCodec round-trip & mutation tests
        let palette = ThemeEngine.original(dark: false)
        let nestedInline = "前缀 **粗体 *嵌套斜体*** ~~删除~~ ==重点== `inline` [文档](https://example.com) [[目标页|展示名]] $E=mc^2$"
        let attr = RichMarkdownCodec.attributedString(fromInlineMarkdown: nestedInline,
                                                      flavor: .paragraph,
                                                      fontSize: 16,
                                                      lineHeight: 1.5,
                                                      design: .system,
                                                      palette: palette)
        let roundTrippedInline = RichMarkdownCodec.inlineMarkdown(from: attr)
        check(!attr.string.contains("**") && !attr.string.contains("~~") && !attr.string.contains("=="),
              "富文本水合不应暴露 Markdown 语法定界符，实际「\(attr.string)」")
        check(attr.string.contains("嵌套斜体") && attr.string.contains("展示名"),
              "富文本水合应完整保留正文与别名")
        check(roundTrippedInline == nestedInline,
              "嵌套行内样式回写应无损还原，实际「\(roundTrippedInline)」")

        let samples: [String] = [
            "## 二级标题",
            "- 第一项\n  - [x] 已完成子项\n3. 有序项",
            "> [!TIP] 小贴士\n> 引用正文",
            "| 名称 | 分值 |\n| :--- | ---: |\n| A | 10 |",
            "```swift\nlet x = 1\n```",
            "$$\nx^2 + y^2 = z^2\n$$",
            "![示例图](assets/demo.png)",
            "---"
        ]
        for sample in samples {
            let draft = RichMarkdownCodec.parseBlock(sample)
            let serialized = RichMarkdownCodec.serializeBlock(draft)
            check(RichMarkdownCodec.parseBlock(serialized) == draft,
                  "块级往返解析与序列化不一致：\(sample) -> \(serialized)")
        }

        let boldSample = "这是 **加粗** 文本"
        let mdOff = RichMarkdownCodec.markdownOffset(forRichOffset: 4, in: boldSample)
        let backRich = RichMarkdownCodec.richOffset(forMarkdownOffset: mdOff, in: boldSample)
        check(mdOff == 6 && backRich == 4,
              "UTF-16 富文本/源码偏移双向映射应精确，mdOff=\(mdOff), backRich=\(backRich)")

        var tHeaders = ["A", "B"]
        var tAligns: [TableColumnAlignment] = [.left, .left]
        var tRows = [["1", "2"]]
        let addedCol = RichMarkdownCodec.mutateTable(headers: tHeaders, alignments: tAligns, rows: tRows, mutation: .addColumn(after: 1))
        tHeaders = addedCol.headers; tAligns = addedCol.alignments; tRows = addedCol.rows
        let aligned = RichMarkdownCodec.mutateTable(headers: tHeaders, alignments: tAligns, rows: tRows, mutation: .align(column: 2, alignment: .right))
        let updated = RichMarkdownCodec.mutateTable(headers: aligned.headers, alignments: aligned.alignments, rows: aligned.rows, mutation: .updateCell(row: 1, column: 2, text: "99"))
        let tableSerialized = RichMarkdownCodec.serializeBlock(.table(headers: updated.headers, alignments: updated.alignments, rows: updated.rows))
        check(tableSerialized.contains("---:") && tableSerialized.contains("99"),
              "表格结构增删与对齐序列化应正确，实际：\n\(tableSerialized)")

        // 2. Mounted WYSIWYG LiveMarkdownEditorView tests
        func findInlineContainer(in view: NSView) -> InlineBlockEditorContainerView? {
            if let container = view as? InlineBlockEditorContainerView { return container }
            for sub in view.subviews {
                if let found = findInlineContainer(in: sub) { return found }
            }
            return nil
        }

        let suiteName = "com.lexinote.mac.selftest.wysiwyg"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsStore(defaults: defaults)
        settings.showWelcome = false
        settings.useMaterial = false
        settings.defaultPresentation = .live
        settings.editorDefaultMode = "live"
        settings.editorShowTitle = false

        let model = AppModel(settings: settings, inMemory: true, seedDemo: false)
        let note = model.createNote(title: "所见即所得测试", content: "## 二级标题\n\n这是 **加粗** 文本\n\n- [ ] 待办任务", notebook: "测试")
        model.openNote(note.id)

        let session = LiveEditorSession()
        session.lastDocumentText = note.content
        session.noteTitle = note.displayTitle
        session.showTitleHeader = false
        let controller = EditorController()

        let host = LiveEditorTestHostView(model: model,
                                          noteID: note.id,
                                          session: session,
                                          controller: controller,
                                          settings: settings)
            .environment(\.lexiPalette, palette)
        let hosting = NSHostingView(rootView: host)
        let window = NSWindow(contentRect: NSRect(x: 160, y: 160, width: 760, height: 520),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        window.makeKey()
        defer { window.orderOut(nil); window.contentView = nil }
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.10))

        // Activate H2 heading -> plain display without `## `
        session.activateBlock(atLine: 0, in: model.note(note.id)?.content ?? "")
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        if let headingContainer = findInlineContainer(in: hosting) {
            let hTV = headingContainer.textView
            check(hTV.string == "二级标题", "标题进入 WYSIWYG 编辑后不应显示 ## 源码前缀，实际「\(hTV.string)」")
            window.makeFirstResponder(hTV)
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            hTV.setSelectedRange(NSRange(location: (hTV.string as NSString).length, length: 0))
            hTV.insertText("扩展", replacementRange: hTV.selectedRange())
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            check((model.note(note.id)?.content ?? "").hasPrefix("## 二级标题扩展"),
                  "标题所见即所得编辑后应回写标准 Markdown 标题，实际「\(model.note(note.id)?.content ?? "")」")
        } else {
            failures.append("所见即所得编辑：未挂载标题编辑器")
        }

        // Activate rich paragraph -> no `**`, bold/italic toggle & raw source fallback
        session.activateBlock(atLine: 2, in: model.note(note.id)?.content ?? "")
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        if let pContainer = findInlineContainer(in: hosting) {
            let pTV = pContainer.textView
            check(pTV.string == "这是 加粗 文本", "段落进入 WYSIWYG 编辑后不应暴露 ** 符号，实际「\(pTV.string)」")
            window.makeFirstResponder(pTV)
            pTV.setSelectedRange(NSRange(location: 3, length: 2))
            controller.apply(.bold)
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            check((model.note(note.id)?.content ?? "").contains("这是 加粗 文本"),
                  "取消加粗后应回写无 ** 语法的 Markdown，实际「\(model.note(note.id)?.content ?? "")」")

            pTV.setSelectedRange(NSRange(location: 3, length: 2))
            controller.apply(.italic)
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            check((model.note(note.id)?.content ?? "").contains("这是 *加粗* 文本"),
                  "应用斜体后应回写 *加粗*，实际「\(model.note(note.id)?.content ?? "")」")

            session.toggleRawSource()
            RunLoop.current.run(until: Date().addingTimeInterval(0.10))
            check(findInlineContainer(in: hosting)?.textView.string == "这是 *加粗* 文本",
                  "切到单块源码后应显示原始 Markdown，实际「\(findInlineContainer(in: hosting)?.textView.string ?? "")」")
            session.toggleRawSource()
            RunLoop.current.run(until: Date().addingTimeInterval(0.10))
            check(findInlineContainer(in: hosting)?.textView.string == "这是 加粗 文本",
                  "切回可视化后应恢复所见即所得文本，实际「\(findInlineContainer(in: hosting)?.textView.string ?? "")」")
        } else {
            failures.append("所见即所得编辑：未挂载段落编辑器")
        }

        // Activate visual todo list -> no `- [ ] ` prefix exposed inside editor
        session.activateBlock(atLine: 4, in: model.note(note.id)?.content ?? "")
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        if let todoContainer = findInlineContainer(in: hosting) {
            check(todoContainer.textView.string == "待办任务",
                  "待办项编辑不应暴露 `- [ ] ` 源码前缀，实际「\(todoContainer.textView.string)」")
        } else {
            failures.append("所见即所得编辑：未挂载列表项编辑器")
        }

        if failures.isEmpty { print("WYSIWYG_EDITOR_SELFTEST PASS") }
        return failures
    }

    @MainActor
    private static func runBatch1RegressionTests(baseRoot: URL) -> [String] {
        var failures: [String] = []
        func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
            if !cond() { failures.append("第一批回归：\(msg)") }
        }

        let batchRoot = baseRoot.appendingPathComponent("batch1-regression", isDirectory: true)
        try? FileManager.default.removeItem(at: batchRoot)
        defer { try? FileManager.default.removeItem(at: batchRoot) }

        let suiteName = "com.lexinote.mac.selftest.batch1"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 1. Empty / traversal path guard in deleteNotePermanently
        let settings = SettingsStore(defaults: defaults)
        settings.showWelcome = false
        settings.useMaterial = false
        let deleteRoot = batchRoot.appendingPathComponent("delete-safety", isDirectory: true)
        let model = AppModel(settings: settings, storageRoot: deleteRoot, inMemory: false)
        let safeNote = model.createNote(title: "保护笔记", content: "不应被误删", type: .markdown, notebook: "保护")
        check(model.saveNoteNow(safeNote.id), "安全笔记应能保存")
        let vaultDir = model.vaultFolder(model.vaults[0])
        let safeFileURL = vaultDir.appendingPathComponent(model.note(safeNote.id)?.path ?? "")
        check(FileManager.default.fileExists(atPath: safeFileURL.path), "安全笔记磁盘文件应存在")

        let emptyPathNote = Note(vaultID: model.activeVaultID, notebook: "保护", title: "空路径待删", content: "空路径", path: "")
        model.notes.append(emptyPathNote)
        model.deleteNotePermanently(emptyPathNote.id)
        check(FileManager.default.fileExists(atPath: vaultDir.path), "永久删除空路径笔记绝不能删除工作区目录")
        check(FileManager.default.fileExists(atPath: safeFileURL.path), "永久删除空路径笔记绝不能波及同工作区文件")

        let traversalNote = Note(vaultID: model.activeVaultID, notebook: "保护", title: "越界路径", content: "越界", path: "..")
        model.notes.append(traversalNote)
        model.deleteNotePermanently(traversalNote.id)
        check(FileManager.default.fileExists(atPath: batchRoot.path), "永久删除 .. 路径绝不能删除父级目录")
        check(FileManager.default.fileExists(atPath: safeFileURL.path), "永久删除 .. 路径后工作区文件应完好")

        // 2. Symlinked storage root relative path computation
        let realStoreDir = batchRoot.appendingPathComponent("real-symlink-target", isDirectory: true)
        let linkStoreDir = batchRoot.appendingPathComponent("symlink-store", isDirectory: true)
        try? FileManager.default.createDirectory(at: realStoreDir, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: linkStoreDir, withDestinationURL: realStoreDir)
        let symSettings = SettingsStore(defaults: defaults)
        symSettings.showWelcome = false
        symSettings.useMaterial = false
        let symModel = AppModel(settings: symSettings, storageRoot: linkStoreDir, inMemory: false)
        let symNote = symModel.createNote(title: "符号链接笔记", content: "# 符号链接\n\n内容正常", type: .markdown, notebook: "符号目录")
        check(symModel.saveNoteNow(symNote.id), "符号链接工作区笔记应能保存")
        symModel.flushAll()
        let symReloaded = AppModel(settings: symSettings, storageRoot: linkStoreDir, inMemory: false)
        let symRestored = symReloaded.note(symNote.id)
        check(symRestored?.path == "符号目录/符号链接笔记.md",
              "符号链接工作区重载后相对路径应干净，实际「\(symRestored?.path ?? "nil")」")

        // 3. Horizontal rule `---` leading note preservation vs genuine YAML frontmatter
        let hrMarkdown = "---\n\n# Section 1\n\nImportant notes\n\n---\n\n# Section 2"
        check(MarkdownParser.stripFrontmatter(hrMarkdown) == hrMarkdown,
              "以 --- 分隔线开头的正文不应被 stripFrontmatter 误剥离")
        let hrOutline = MarkdownParser.outline(hrMarkdown).map(\.title)
        check(hrOutline == ["Section 1", "Section 2"],
              "以 --- 开头的文档应保留全部标题大纲，实际 \(hrOutline)")
        if let decodedRaw = NoteCodec.decode(text: hrMarkdown, relativePath: "hr-raw.md",
                                             vaultID: "v1", fallbackNotebook: "笔记", fileDate: Date()) {
            check(decodedRaw.content == hrMarkdown,
                  "直接解码 --- 开头笔记不应丢失首段内容，实际「\(decodedRaw.content)」")
        } else {
            failures.append("第一批回归：未能解码以 --- 开头的 Markdown")
        }
        let encodedHrNote = Note(id: "note-hr-roundtrip", vaultID: "v1", notebook: "笔记",
                                 title: "分隔线测试", content: hrMarkdown, path: "笔记/分隔线测试.md")
        let encodedHrText = NoteCodec.encode(encodedHrNote)
        if let decodedRoundTrip = NoteCodec.decode(text: encodedHrText, relativePath: "笔记/分隔线测试.md",
                                                   vaultID: "v1", fallbackNotebook: "笔记", fileDate: Date()) {
            check(decodedRoundTrip.id == "note-hr-roundtrip" && decodedRoundTrip.content == hrMarkdown,
                  "--- 开头笔记 encode/decode 往返应完整保留分隔线与正文，实际「\(decodedRoundTrip.content)」")
        } else {
            failures.append("第一批回归：分隔线笔记往返解码失败")
        }

        // 4. Source mode findPrevious / findNext range clamping & wrap-around
        let sourceTV = MarkdownSourceTextView()
        sourceTV.string = "alpha beta alpha"
        let sourceController = EditorController()
        sourceController.textView = sourceTV
        sourceTV.setSelectedRange(NSRange(location: 0, length: 0))
        check(sourceController.findPrevious("alpha"), "选区在开头时 findPrevious 应回绕命中")
        check(sourceTV.selectedRange().location == 11,
              "选区在开头时 findPrevious 应回绕到末尾匹配，实际 \(sourceTV.selectedRange())")
        check(sourceController.findPrevious("alpha"), "第二次 findPrevious 应向前命中第一处")
        check(sourceTV.selectedRange().location == 0,
              "第二次 findPrevious 应选中位置 0，实际 \(sourceTV.selectedRange())")
        sourceTV.setSelectedRange(NSRange(location: 16, length: 0))
        check(!sourceController.findPrevious("missing"), "未命中时 findPrevious 应安全返回 false")
        sourceTV.string = ""
        check(!sourceController.findPrevious("alpha") && !sourceController.findNext("alpha"),
              "空文本上调用 findPrevious/findNext 应安全返回 false")

        if failures.isEmpty { print("BATCH1_REGRESSION_SELFTEST PASS") }
        return failures
    }

    @MainActor
    private static func runBatch2SecuritySelfTests(baseRoot: URL) -> [String] {
        var failures: [String] = []
        func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
            if !cond() { failures.append("第二批安全回归：\(msg)") }
        }

        let secRoot = baseRoot.appendingPathComponent("batch2-security", isDirectory: true)
        try? FileManager.default.removeItem(at: secRoot)
        try? FileManager.default.createDirectory(at: secRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: secRoot) }

        // 1. PluginAiService env var allowlist & SSRF hardening
        let aiStorage = PluginStorage(storageRoot: secRoot.appendingPathComponent("ai-ssrf"), ephemeral: false)
        defer { aiStorage.clearTestSecrets() }
        let ai = PluginAiService(storage: aiStorage)
        ai.envOverrides["AWS_SECRET_ACCESS_KEY"] = "aws-should-never-leak"
        ai.envOverrides["DEEPSEEK_API_KEY"] = "sk-deepseek-allowed-env"

        do {
            _ = try ai.configure(pluginId: "ssrf.test", params: [
                "action": "create",
                "profileId": "badref",
                "provider": "openai-compatible",
                "baseUrl": "https://api.openai.com/v1",
                "model": "gpt-4o-mini",
                "credentialRef": "AWS_SECRET_ACCESS_KEY"
            ])
            failures.append("第二批安全回归：非白名单 credentialRef 应被拒绝")
        } catch {}

        check(!PluginAiService.isAllowedEnvCredentialRef("AWS_SECRET_ACCESS_KEY"),
              "isAllowedEnvCredentialRef 必须拒绝 AWS_SECRET_ACCESS_KEY")
        check(PluginAiService.isAllowedEnvCredentialRef("DEEPSEEK_API_KEY"),
              "isAllowedEnvCredentialRef 应放行 DEEPSEEK_API_KEY")

        for badUrl in [
            "https://169.254.169.254/latest",
            "https://metadata.google.internal/v1",
            "http://192.168.1.10:8080/v1",
            "http://10.0.0.1/v1",
            "http://0.0.0.0:11434/v1"
        ] {
            do {
                _ = try ai.configure(pluginId: "ssrf.test", params: [
                    "action": "create",
                    "provider": "openai-compatible",
                    "baseUrl": badUrl,
                    "model": "m",
                    "apiKey": "sk-test-key-12345"
                ])
                failures.append("第二批安全回归：SSRF/非回环 HTTP URL 应被拒绝：\(badUrl)")
            } catch {}
        }
        do {
            _ = try ai.configure(pluginId: "ssrf.test", params: [
                "action": "create",
                "provider": "openai-compatible",
                "baseUrl": "http://127.0.0.1:11434/v1",
                "model": "llama3"
            ])
        } catch {
            failures.append("第二批安全回归：本地回环 http://127.0.0.1 应保持可用：\(error.localizedDescription)")
        }

        // 2. PluginZip structural & symlink checks
        func buildZipBytes(_ entries: [(name: String, data: Data)]) -> Data {
            var crcTable = [UInt32](repeating: 0, count: 256)
            for i in 0..<256 {
                var c = UInt32(i)
                for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
                crcTable[i] = c
            }
            func crc32(_ d: Data) -> UInt32 {
                var crc: UInt32 = 0xFFFFFFFF
                for b in d { crc = crcTable[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
                return crc ^ 0xFFFFFFFF
            }
            func appendU16(_ out: inout Data, _ v: UInt16) {
                var le = v.littleEndian; withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
            }
            func appendU32(_ out: inout Data, _ v: UInt32) {
                var le = v.littleEndian; withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
            }
            var locals = Data()
            var central = Data()
            for item in entries {
                let offset = UInt32(locals.count)
                let nameData = Data(item.name.utf8)
                let c = crc32(item.data)
                let sz = UInt32(item.data.count)
                let nl = UInt16(nameData.count)
                appendU32(&locals, 0x04034B50)
                appendU16(&locals, 20); appendU16(&locals, 0); appendU16(&locals, 0)
                appendU16(&locals, 0); appendU16(&locals, 0)
                appendU32(&locals, c); appendU32(&locals, sz); appendU32(&locals, sz)
                appendU16(&locals, nl); appendU16(&locals, 0)
                locals.append(nameData)
                locals.append(item.data)

                appendU32(&central, 0x02014B50)
                appendU16(&central, 20); appendU16(&central, 20); appendU16(&central, 0)
                appendU16(&central, 0); appendU16(&central, 0); appendU16(&central, 0)
                appendU32(&central, c); appendU32(&central, sz); appendU32(&central, sz)
                appendU16(&central, nl); appendU16(&central, 0); appendU16(&central, 0)
                appendU16(&central, 0); appendU16(&central, 0); appendU32(&central, 0)
                appendU32(&central, offset)
                central.append(nameData)
            }
            var out = Data()
            out.append(locals)
            let cdOffset = UInt32(out.count)
            let cdSize = UInt32(central.count)
            out.append(central)
            appendU32(&out, 0x06054B50)
            appendU16(&out, 0); appendU16(&out, 0)
            appendU16(&out, UInt16(entries.count)); appendU16(&out, UInt16(entries.count))
            appendU32(&out, cdSize); appendU32(&out, cdOffset); appendU16(&out, 0)
            return out
        }

        let validManifestData = Data(#"{"format":"lexinote-plugin","formatVersion":1,"id":"batch2.zip.test","name":"Zip Test","version":"1.0.0","apiVersion":"1.0","main":"main.js","capabilities":["ui.commands","ui.views","vault.read"]}"#.utf8)
        let goodZip = buildZipBytes([("manifest.json", validManifestData), ("main.js", Data("module.exports={};".utf8))])
        check((try? PluginZip.readEntries(fromArchiveData: goodZip).count) == 2, "合法 ZIP 应能通过校验")

        // LFH vs CD name mismatch
        let baseMismatch = buildZipBytes([("manifest.json", validManifestData), ("subdir/good.js", Data("x".utf8))])
        if let hit = baseMismatch.range(of: Data("subdir/good.js".utf8)) {
            var tampered = baseMismatch
            tampered.replaceSubrange(hit, with: Data("../../evil.js".utf8))
            do {
                _ = try PluginZip.readEntries(fromArchiveData: tampered)
                failures.append("第二批安全回归：LFH 与 CD 文件名不一致的 ZIP 应被拒绝")
            } catch {}
        }

        // Case-insensitive duplicates
        let dupZip = buildZipBytes([("manifest.json", validManifestData), ("Main.js", Data("a".utf8)), ("main.js", Data("b".utf8))])
        do {
            _ = try PluginZip.readEntries(fromArchiveData: dupZip)
            failures.append("第二批安全回归：大小写冲突的重复 ZIP 路径应被拒绝")
        } catch {}

        // Trailing bytes after EOCD
        var trailerZip = goodZip
        trailerZip.append(contentsOf: [0xDE, 0xAD, 0xBE, 0xEF])
        do {
            _ = try PluginZip.readEntries(fromArchiveData: trailerZip)
            failures.append("第二批安全回归：EOCD 末尾附加脏数据的 ZIP 应被拒绝")
        } catch {}

        // Symlink inside directory plugin install
        let dirWithSymlink = secRoot.appendingPathComponent("dir-symlink", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirWithSymlink, withIntermediateDirectories: true)
        try? validManifestData.write(to: dirWithSymlink.appendingPathComponent("manifest.json"))
        let secretOutside = secRoot.appendingPathComponent("outside-secret.txt")
        try? Data("SECRET".utf8).write(to: secretOutside)
        try? FileManager.default.createSymbolicLink(at: dirWithSymlink.appendingPathComponent("leak.js"), withDestinationURL: secretOutside)
        do {
            _ = try PluginZip.readEntries(fromDirectory: dirWithSymlink)
            failures.append("第二批安全回归：readEntries(fromDirectory:) 应拒绝符号链接")
        } catch {}

        // 3. PluginManager overwrite reset + RPC ownership / workspace.snapshot gating
        let suiteName = "com.lexinote.mac.selftest.batch2"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let pSettings = SettingsStore(defaults: defaults)
        pSettings.showWelcome = false; pSettings.useMaterial = false
        let pmRoot = secRoot.appendingPathComponent("pm", isDirectory: true)
        let manager = PluginManager(ephemeral: false, storageRoot: pmRoot)
        defer { manager.clearTestSecrets() }
        let pModel = AppModel(settings: pSettings, storageRoot: pmRoot, inMemory: false, plugins: manager)
        _ = pModel.createNote(title: "工作区隐私", content: "# Secret", notebook: "笔记")

        final class AsyncRec { var done = false; var failures: [String] = [] }
        let rec = AsyncRec()
        Task { @MainActor in
            defer { rec.done = true }
            do {
                let mData = Data(#"{"format":"lexinote-plugin","formatVersion":1,"id":"batch2.reinstall","name":"Reinstall","version":"1.0.0","apiVersion":"1.0","main":"main.js","capabilities":["vault.read","ui.commands","ui.views","workspace.views","ai.inference"]}"#.utf8)
                let z1 = secRoot.appendingPathComponent("r1.zip")
                let z2 = secRoot.appendingPathComponent("r2.zip")
                try buildZipBytes([("manifest.json", mData), ("main.js", Data("module.exports={v:1};".utf8))]).write(to: z1)
                try buildZipBytes([("manifest.json", mData), ("main.js", Data("module.exports={v:2};".utf8))]).write(to: z2)

                _ = try await manager.installFromZip(url: z1)
                manager.setCapability(PluginCapability.workspaceViews.rawValue, granted: true, for: "batch2.reinstall")
                manager.setCapability(PluginCapability.uiCommands.rawValue, granted: true, for: "batch2.reinstall")
                manager.setCapability(PluginCapability.uiViews.rawValue, granted: true, for: "batch2.reinstall")
                try await manager.enable(pluginId: "batch2.reinstall")
                if let session = manager.session(for: "batch2.reinstall") {
                    let rpc = PluginRpcDispatcher(manager: manager, storage: manager.storage, aiService: manager.aiService)
                    let snapRaw = await rpc.handleRaw(
                        #"{"protocol":1,"id":"s1","pluginId":"batch2.reinstall","token":""# + session.token + #"","method":"workspace.snapshot","params":"{}"}"#,
                        sessionPluginId: "batch2.reinstall",
                        expectedToken: session.token
                    )
                    if let snapData = snapRaw.data(using: .utf8),
                       let snapObj = try? JSONSerialization.jsonObject(with: snapData) as? [String: Any],
                       let resultObj = snapObj["result"] as? [String: Any],
                       let files = resultObj["files"] as? [[String: Any]] {
                        if !files.isEmpty {
                            rec.failures.append("无 vault.read 时 workspace.snapshot.files 应为空")
                        }
                    }
                    for crossMethod in ["commands.unregister", "views.unregister", "views.open"] {
                        let crossRaw = await rpc.handleRaw(
                            #"{"protocol":1,"id":"c1","pluginId":"batch2.reinstall","token":""# + session.token + #"","method":""# + crossMethod + #"","params":"{\"id\":\"other.plugin:target\"}"}"#,
                            sessionPluginId: "batch2.reinstall",
                            expectedToken: session.token
                        )
                        if !crossRaw.contains(PluginErrorCode.permissionDenied) {
                            rec.failures.append("\(crossMethod) 跨插件 ID 应返回 E_PERMISSION_DENIED")
                        }
                    }
                } else {
                    rec.failures.append("batch2.reinstall 启用后应生成 session")
                }

                try manager.saveAiProfile(
                    pluginId: "batch2.reinstall",
                    profile: PluginAiProfile(profileId: "p1", name: "DS", provider: "openai-compatible", baseUrl: "https://api.deepseek.com", model: "deepseek-chat", maxTokens: 1024, temperature: 0.3),
                    apiKey: "sk-must-be-wiped-on-overwrite"
                )
                if !manager.aiHasSecret(pluginId: "batch2.reinstall", profileId: "p1") {
                    rec.failures.append("覆盖测试前应已写入 AI 密钥")
                }

                // Overwrite same ID with changed JS bytes
                let overwritten = try await manager.installFromZip(url: z2)
                if overwritten.state != .installed ||
                   !manager.capabilityGrant(for: "batch2.reinstall").granted.isEmpty ||
                   manager.isEnabled("batch2.reinstall") ||
                   manager.aiHasSecret(pluginId: "batch2.reinstall", profileId: "p1") {
                    rec.failures.append("同名不同内容插件覆盖后必须重置权限、启用态和 AI 密钥")
                }
            } catch {
                rec.failures.append("插件权限/覆盖回归异常：\(error.localizedDescription)")
            }
        }
        let pmDeadline = Date().addingTimeInterval(15)
        while !rec.done && Date() < pmDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        check(rec.done, "插件覆写/权限回归应在 15 秒内完成")
        failures.append(contentsOf: rec.failures)

        // 4. LibraryStore & AppModel JSON Backup sanitization
        check(pModel.library.sanitizeFolder("..") == "笔记" && pModel.library.sanitizeFolder(" . ") == "笔记",
              "sanitizeFolder 必须拒绝 .. 与 .")
        check(!LibraryStore.isSafeDocumentID("../evil") && LibraryStore.isSafeDocumentID("map-safe_1"),
              "isSafeDocumentID 应拒绝路径穿越并接受安全 ID")

        let craftedBackup: [String: Any] = [
            "version": 1,
            "vaults": [[
                "id": "../bad-vault",
                "name": "..",
                "detail": "crafted",
                "createdAt": 1700000000,
                "folderPath": "/etc"
            ]],
            "notes": [[
                "id": "../bad-note",
                "vaultID": "../bad-vault",
                "notebook": "..",
                "type": "markdown",
                "level": "study",
                "title": "Poison",
                "content": "hello",
                "tags": [],
                "properties": [],
                "pinned": false,
                "favorite": false,
                "createdAt": 1700000000,
                "updatedAt": 1700000000,
                "path": "../../outside.md"
            ]]
        ]
        let backupURL = secRoot.appendingPathComponent("crafted-backup.json")
        if let bData = try? JSONSerialization.data(withJSONObject: craftedBackup) {
            try? bData.write(to: backupURL)
            _ = pModel.ingestExternalFiles([backupURL], includeJsonBackups: true, sourceLabel: "test")
            check(!pModel.vaults.contains(where: { $0.folderPath == "/etc" }),
                  "JSON 备份导入绝不能采信恶意 folderPath")
            check(pModel.notes.contains(where: {
                $0.title == "Poison" && LibraryStore.isSafeDocumentID($0.id) &&
                !$0.path.contains("..") && !FileManager.default.fileExists(atPath: pmRoot.deletingLastPathComponent().appendingPathComponent("outside.md").path)
            }), "JSON 备份导入应重置恶意 note.id / note.path")
        }

        // 5. MarkdownParser external scheme allowlist & PDF offline CSP/symlink image checks
        check(MarkdownParser.isSafeExternalURL(URL(string: "https://example.com")!) &&
              MarkdownParser.isSafeExternalURL(URL(string: "http://example.com")!) &&
              MarkdownParser.isSafeExternalURL(URL(string: "mailto:hi@example.com")!),
              "http/https/mailto 链接应被放行")
        check(!MarkdownParser.isSafeExternalURL(URL(string: "file:///etc/passwd")!) &&
              !MarkdownParser.isSafeExternalURL(URL(string: "smb://10.0.0.1/share")!) &&
              !MarkdownParser.isSafeExternalURL(URL(string: "javascript:alert(1)")!),
              "file/smb/javascript 等危险链接协议必须拦截")

        let pdfVault = secRoot.appendingPathComponent("pdf-vault", isDirectory: true)
        try? FileManager.default.createDirectory(at: pdfVault, withIntermediateDirectories: true)
        let outsideImg = secRoot.appendingPathComponent("outside.png")
        let validPng = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try? validPng.write(to: outsideImg)
        try? validPng.write(to: pdfVault.appendingPathComponent("inside.png"))
        try? Data("plain-secret".utf8).write(to: pdfVault.appendingPathComponent("notes.txt"))
        try? FileManager.default.createSymbolicLink(at: pdfVault.appendingPathComponent("escape.png"), withDestinationURL: outsideImg)

        let pdfNote = Note(
            id: "pdf-sec",
            vaultID: "v",
            notebook: "笔记",
            title: "PDF 安全验证",
            content: "![remote](https://evil.example/track.png)\n\n![sym](escape.png)\n\n![txt](notes.txt)\n\n![ok](inside.png)"
        )
        let html = LexiPdfExportService.shared.buildExportHtml(note: pdfNote, vaultURL: pdfVault, inlineAssetsForPdf: true)
        check(html.contains("http-equiv=\"Content-Security-Policy\"") && html.contains("default-src 'none'"),
              "离线 PDF 导出 HTML 必须包含严格离线 CSP")
        check(!html.contains("https://evil.example/track.png"),
              "离线 PDF 导出不得发出外网图片请求")
        check(!html.contains("plain-secret") && !html.contains("escape.png") && html.contains("data:image/png;base64,"),
              "PDF 导出不得内联符号链接越界文件或非图片文件，但应正常内联合法本地 PNG")

        if failures.isEmpty { print("BATCH2_SECURITY_SELFTEST PASS") }
        return failures
    }

    @MainActor
    private static func runBatch3ParitySelfTests(baseRoot: URL) -> [String] {
        var failures: [String] = []
        func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
            if !cond() { failures.append("第三批跨平台对齐：\(msg)") }
        }

        let parityRoot = baseRoot.appendingPathComponent("batch3-parity", isDirectory: true)
        try? FileManager.default.removeItem(at: parityRoot)
        try? FileManager.default.createDirectory(at: parityRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parityRoot) }

        let suiteName = "com.lexinote.mac.selftest.batch3"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsStore(defaults: defaults)
        settings.showWelcome = false
        settings.useMaterial = false
        let manager = PluginManager(ephemeral: true, storageRoot: parityRoot.appendingPathComponent("plugin-store", isDirectory: true))
        defer { manager.clearTestSecrets() }
        let model = AppModel(settings: settings, storageRoot: parityRoot, inMemory: false, plugins: manager)
        let srcNote = model.createNote(
            title: "导图源笔记",
            content: "# 第一章\n## 知识点\n- 要点一",
            type: .markdown,
            notebook: "学习"
        )
        _ = model.saveNoteNow(srcNote.id)

        let pluginDir = parityRoot.appendingPathComponent("parity-plugin-src", isDirectory: true)
        let pluginZip = parityRoot.appendingPathComponent("parity-plugin.zip")
        try? FileManager.default.createDirectory(at: pluginDir, withIntermediateDirectories: true)

        let manifestJson = """
        {
          "id": "batch3.parity",
          "name": "Batch3 Parity",
          "version": "1.0.0",
          "minAppVersion": "1.0.0",
          "main": "main.js"
        }
        """
        let mainJs = """
        const { Plugin, Platform } = require('obsidian');
        module.exports = class ParityPlugin extends Plugin {
          async onload() {
            globalThis.__batch3Platform = Platform;
            globalThis.__batch3CheckTrace = [];
            this.addCommand({
              id: 'probe-check',
              name: 'Probe CheckCallback',
              checkCallback(checking) {
                globalThis.__batch3CheckTrace.push(checking);
                return true;
              }
            });
          }
        };
        """

        final class ParityRecorder {
            var done = false
            var failures: [String] = []
        }
        let rec = ParityRecorder()

        Task { @MainActor in
            defer { rec.done = true }
            do {
                try manifestJson.write(to: pluginDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
                try mainJs.write(to: pluginDir.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
                let zipProc = Process()
                zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                zipProc.arguments = [
                    "-q", "-j", pluginZip.path,
                    pluginDir.appendingPathComponent("manifest.json").path,
                    pluginDir.appendingPathComponent("main.js").path
                ]
                try zipProc.run()
                zipProc.waitUntilExit()
                guard zipProc.terminationStatus == 0 else {
                    rec.failures.append("无法打包 Batch3 测试插件 ZIP")
                    return
                }

                _ = try await manager.installFromZip(url: pluginZip)
                manager.setCapability(PluginCapability.uiCommands.rawValue, granted: true, for: "batch3.parity")
                manager.setCapability(PluginCapability.vaultWrite.rawValue, granted: true, for: "batch3.parity")
                try await manager.enable(pluginId: "batch3.parity")

                guard let session = manager.session(for: "batch3.parity") else {
                    rec.failures.append("batch3.parity 启用后缺少 session")
                    return
                }
                let rpc = PluginRpcDispatcher(manager: manager, storage: manager.storage, aiService: manager.aiService)

                func callRpc(_ method: String, params: [String: Any] = [:]) async -> [String: Any] {
                    let paramsData = (try? JSONSerialization.data(withJSONObject: params)) ?? Data("{}".utf8)
                    let paramsStr = String(data: paramsData, encoding: .utf8) ?? "{}"
                    let reqObj: [String: Any] = [
                        "protocol": PluginProtocol.version,
                        "id": "r-\(UUID().uuidString.prefix(8))",
                        "pluginId": "batch3.parity",
                        "token": session.token,
                        "method": method,
                        "params": paramsStr
                    ]
                    guard let reqData = try? JSONSerialization.data(withJSONObject: reqObj),
                          let raw = String(data: reqData, encoding: .utf8) else {
                        return [:]
                    }
                    let respRaw = await rpc.handleRaw(raw, sessionPluginId: "batch3.parity", expectedToken: session.token)
                    guard let respData = respRaw.data(using: .utf8),
                          let respObj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] else {
                        return [:]
                    }
                    return respObj
                }

                func decodeResult(_ resp: [String: Any]) -> Any? {
                    guard (resp["ok"] as? Bool) == true,
                          let resultStr = resp["result"] as? String,
                          let data = resultStr.data(using: .utf8) else {
                        return nil
                    }
                    return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                }

                func errorCode(_ resp: [String: Any]) -> String {
                    (resp["error"] as? [String: Any])?["code"] as? String ?? ""
                }

                // 1. Verify runtime Platform flags + checkCallback execution order
                let platformAny = try? await session.webView.callAsyncJavaScript(
                    "return { isMacOS: Boolean(globalThis.__batch3Platform && globalThis.__batch3Platform.isMacOS), isDesktop: Boolean(globalThis.__batch3Platform && globalThis.__batch3Platform.isDesktop), isHarmonyOS: Boolean(globalThis.__batch3Platform && globalThis.__batch3Platform.isHarmonyOS) };",
                    arguments: [:],
                    in: nil,
                    contentWorld: .page
                )
                if let pDict = platformAny as? [String: Any] {
                    if (pDict["isMacOS"] as? Bool) != true || (pDict["isDesktop"] as? Bool) != true || (pDict["isHarmonyOS"] as? Bool) != false {
                        rec.failures.append("macOS 插件运行时 Platform 标识错误：\(pDict)")
                    }
                } else {
                    rec.failures.append("未能读取 macOS 运行时 Platform")
                }

                _ = await session.runCommand(qualifiedId: "batch3.parity:probe-check")
                let traceAny = try? await session.webView.callAsyncJavaScript(
                    "return globalThis.__batch3CheckTrace || [];",
                    arguments: [:],
                    in: nil,
                    contentWorld: .page
                )
                if let trace = traceAny as? [Bool], trace != [true, false] {
                    rec.failures.append("checkCallback 调用顺序错误，期望 [true, false]，实际 \(trace)")
                }

                // 2. Security gate: mindmap.create(fromNoteId) requires vault.read
                let fromNoteDenied = await callRpc("mindmap.create", params: ["fromNoteId": srcNote.id])
                if errorCode(fromNoteDenied) != PluginErrorCode.permissionDenied {
                    rec.failures.append("无 vault.read 时 mindmap.create(fromNoteId) 应返回 E_PERMISSION_DENIED，实际 \(errorCode(fromNoteDenied))")
                }

                // Grant vault.read & workspace.views & editor.read for parity tests
                manager.setCapability(PluginCapability.vaultRead.rawValue, granted: true, for: "batch3.parity")
                manager.setCapability(PluginCapability.workspaceViews.rawValue, granted: true, for: "batch3.parity")

                // Cross-vault check
                let crossVault = await callRpc("mindmap.list", params: ["vaultId": "other-vault-id"])
                if errorCode(crossVault) != PluginErrorCode.vaultForbidden {
                    rec.failures.append("跨工作区 mindmap.list 应返回 E_VAULT_FORBIDDEN")
                }

                // Unsafe doc ID check
                let unsafeId = await callRpc("mindmap.delete", params: ["id": "../evil"])
                if errorCode(unsafeId) != PluginErrorCode.invalidArgument {
                    rec.failures.append("非法导图 id 应返回 E_INVALID_ARGUMENT")
                }

                // 3. MindMap CRUD + open parity
                let mmFromNote = await callRpc("mindmap.create", params: ["fromNoteId": srcNote.id, "open": false])
                guard let mmObj = decodeResult(mmFromNote) as? [String: Any],
                      let mmId = mmObj["id"] as? String else {
                    rec.failures.append("mindmap.create(fromNoteId) 失败：\(mmFromNote)")
                    return
                }
                let mmNodes = mmObj["nodes"] as? [[String: Any]] ?? []
                if mmNodes.count < 3 {
                    rec.failures.append("mindmap.create(fromNoteId) 应解析标题生成节点，实际 \(mmNodes.count)")
                }

                let mmList = decodeResult(await callRpc("mindmap.list")) as? [[String: Any]] ?? []
                if !mmList.contains(where: { ($0["id"] as? String) == mmId }) {
                    rec.failures.append("mindmap.list 未包含新建导图")
                }
                let mmGot = decodeResult(await callRpc("mindmap.get", params: ["id": mmId])) as? [String: Any]
                if (mmGot?["id"] as? String) != mmId {
                    rec.failures.append("mindmap.get 返回不匹配")
                }
                let mmUpdated = decodeResult(await callRpc("mindmap.update", params: [
                    "id": mmId,
                    "title": "更新后的导图",
                    "layoutKind": "both"
                ])) as? [String: Any]
                if (mmUpdated?["title"] as? String) != "更新后的导图" || (mmUpdated?["layoutKind"] as? String) != "balanced" {
                    rec.failures.append("mindmap.update 未正确更新标题或布局")
                }
                if (decodeResult(await callRpc("mindmap.open", params: ["id": mmId])) as? Bool) != true ||
                   !model.openTabs.contains(where: { $0.kind == .map && $0.refID == mmId }) {
                    rec.failures.append("mindmap.open 应在工作区打开标签页")
                }
                if (decodeResult(await callRpc("mindmap.delete", params: ["id": mmId])) as? Bool) != true ||
                   model.map(mmId) != nil {
                    rec.failures.append("mindmap.delete 应删除导图")
                }

                // 4. Canvas CRUD + open parity
                let cvCreatedResp = await callRpc("canvas.create", params: [
                    "title": "Parity白板",
                    "cards": [
                        ["id": "c1", "title": "卡片A", "body": "内容A"],
                        ["id": "c2", "title": "卡片B", "content": "内容B"]
                    ],
                    "edges": [
                        ["fromCardId": "c1", "toCardId": "c2", "label": "关联"]
                    ],
                    "open": false
                ])
                guard let cvObj = decodeResult(cvCreatedResp) as? [String: Any],
                      let cvId = cvObj["id"] as? String else {
                    rec.failures.append("canvas.create 失败：\(cvCreatedResp)")
                    return
                }
                let cvList = decodeResult(await callRpc("canvas.list")) as? [[String: Any]] ?? []
                if !cvList.contains(where: { ($0["id"] as? String) == cvId }) {
                    rec.failures.append("canvas.list 未包含新建白板")
                }
                let cvGot = decodeResult(await callRpc("canvas.get", params: ["title": "Parity白板"])) as? [String: Any]
                if (cvGot?["id"] as? String) != cvId {
                    rec.failures.append("canvas.get 按 title 查询失败")
                }
                let cvUpdated = decodeResult(await callRpc("canvas.update", params: [
                    "id": cvId,
                    "title": "更新白板",
                    "cards": [["id": "c3", "title": "新卡片", "body": "新正文"]],
                    "edges": []
                ])) as? [String: Any]
                if (cvUpdated?["title"] as? String) != "更新白板" ||
                   ((cvUpdated?["cards"] as? [[String: Any]])?.count ?? 0) != 1 {
                    rec.failures.append("canvas.update 未正确更新白板")
                }
                if (decodeResult(await callRpc("canvas.open", params: ["id": cvId])) as? Bool) != true ||
                   !model.openTabs.contains(where: { $0.kind == .canvas && $0.refID == cvId }) {
                    rec.failures.append("canvas.open 应在工作区打开标签页")
                }
                if (decodeResult(await callRpc("canvas.delete", params: ["id": cvId])) as? Bool) != true ||
                   model.canvas(cvId) != nil {
                    rec.failures.append("canvas.delete 应删除白板")
                }

                // 5. settings.get / settings.set parity
                guard let initialSet = decodeResult(await callRpc("settings.get")) as? [String: Any] else {
                    rec.failures.append("settings.get 应返回对象")
                    return
                }
                if initialSet["theme"] == nil || initialSet["appearance"] == nil || initialSet["editor"] == nil || initialSet["interface"] == nil {
                    rec.failures.append("settings.get 缺少标准字段")
                }
                let updatedSet = decodeResult(await callRpc("settings.set", params: [
                    "theme": "dark",
                    "fontSize": 21,
                    "interfaceZoom": 120,
                    "editorLimitWidth": false,
                    "accent": "青"
                ])) as? [String: Any]
                let upApp = updatedSet?["appearance"] as? [String: Any]
                let upEd = updatedSet?["editor"] as? [String: Any]
                let upIface = updatedSet?["interface"] as? [String: Any]
                if settings.appearance != .dark || Int(settings.editorFontSize.rounded()) != 21 ||
                   Int(settings.interfaceZoom.rounded()) != 120 || settings.limitEditorWidth != false ||
                   (upApp?["fontSize"] as? Int) != 21 || (upEd?["limitWidth"] as? Bool) != false ||
                   (upIface?["zoom"] as? Int) != 120 {
                    rec.failures.append("settings.set 未同步修改 SettingsStore 与返回值")
                }

                // 6. commands.listHost / commands.executeHost parity & capability gates
                let hostCmds = decodeResult(await callRpc("commands.listHost")) as? [[String: Any]] ?? []
                let hostIds = Set(hostCmds.compactMap { $0["id"] as? String })
                if hostIds.isEmpty || hostIds.contains("reveal-file") || hostIds.contains("copy-path") ||
                   hostIds.contains("delete-file") || hostIds.contains("export-pdf") || hostIds.contains("backup") {
                    rec.failures.append("commands.listHost 必须暴露安全宿主命令并过滤敏感命令")
                }
                let blockedCmdResp = await callRpc("commands.executeHost", params: ["id": "reveal-file"])
                if errorCode(blockedCmdResp) != PluginErrorCode.permissionDenied {
                    rec.failures.append("commands.executeHost 调用敏感命令 reveal-file 应返回 E_PERMISSION_DENIED")
                }
                let convertDenied = await callRpc("commands.executeHost", params: ["id": "convert"])
                if errorCode(convertDenied) != PluginErrorCode.permissionDenied {
                    rec.failures.append("缺少 editor.read 时 commands.executeHost(convert) 应返回 E_PERMISSION_DENIED")
                }
                let notesCountBefore = model.notes.count
                manager.setCapability(PluginCapability.vaultWrite.rawValue, granted: false, for: "batch3.parity")
                let mutCmdDenied = await callRpc("commands.executeHost", params: ["id": "new"])
                if errorCode(mutCmdDenied) != PluginErrorCode.permissionDenied || model.notes.count != notesCountBefore {
                    rec.failures.append("缺少 vault.write 时 commands.executeHost(new) 应返回 E_PERMISSION_DENIED")
                }

                let themeCmdOk = decodeResult(await callRpc("commands.executeHost", params: ["id": "light"])) as? [String: Any]
                if (themeCmdOk?["ok"] as? Bool) != true || settings.appearance != .light {
                    rec.failures.append("commands.executeHost(light) 应切换到浅色外观")
                }

                manager.setCapability(PluginCapability.vaultWrite.rawValue, granted: true, for: "batch3.parity")
                let newNoteCmdOk = decodeResult(await callRpc("commands.executeHost", params: ["id": "new", "title": "命令新建笔记"])) as? [String: Any]
                if (newNoteCmdOk?["ok"] as? Bool) != true || !model.notes.contains(where: { $0.title == "命令新建笔记" }) {
                    rec.failures.append("授予 vault.write 后 commands.executeHost(new) 应创建笔记")
                }

                await manager.uninstall(pluginId: "batch3.parity")
            } catch {
                rec.failures.append("Batch3 自测异常：\(error.localizedDescription)")
            }
        }

        let deadline = Date().addingTimeInterval(15)
        while !rec.done && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        check(rec.done, "Batch3 异步回归应在 15 秒内完成")
        failures.append(contentsOf: rec.failures)

        if failures.isEmpty { print("BATCH3_PARITY_SELFTEST PASS") }
        return failures
    }

    // MARK: - 2.1 M2 Self-Tests (Effort/Vision, Cross-Platform E2EE, WebDAV, Search/Semantic, Mermaid/Markdown)

    private final class MockWebDavTransport: WebDavHttpTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var files: [String: String] = [:]
        private let expectedAuth: String

        init(username: String, password: String) {
            self.expectedAuth = "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        }

        func snapshotFiles() -> [String: String] {
            lock.withLock { files }
        }

        func send(url: URL, method: String, headers: [String: String], body: String?) async throws -> WebDavHttpResponse {
            guard headers["Authorization"] == expectedAuth else {
                return WebDavHttpResponse(statusCode: 401, body: "Unauthorized")
            }
            let key = url.absoluteString
            return lock.withLock {
                switch method {
                case "OPTIONS":
                    return WebDavHttpResponse(statusCode: 200, body: "")
                case "GET":
                    if let val = files[key] { return WebDavHttpResponse(statusCode: 200, body: val) }
                    return WebDavHttpResponse(statusCode: 404, body: "Not Found")
                case "PUT":
                    files[key] = body ?? ""
                    return WebDavHttpResponse(statusCode: 201, body: "")
                case "DELETE":
                    files.removeValue(forKey: key)
                    return WebDavHttpResponse(statusCode: 204, body: "")
                default:
                    return WebDavHttpResponse(statusCode: 405, body: "")
                }
            }
        }
    }

    private static func runM2SelfTests(baseRoot: URL) -> [String] {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append("M2: \(message)") }
        }

        // 1. AI Reasoning Effort + Multimodal Vision wire serialization (OpenAI/Qwen + Anthropic)
        let samplePng = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        let qwenBody = PluginAiService.openAiChatBody(
            model: "qwen-vl-max",
            system: nil,
            messages: [[
                "role": "user",
                "content": "分析截图",
                "images": [["mimeType": "image/png", "data": samplePng]]
            ]],
            tools: nil,
            maxTokens: 2048,
            temperature: 0.4,
            compat: nil,
            stream: true,
            reasoningEffort: "high",
            baseUrl: "https://dashscope.aliyuncs.com/compatible-mode/v1"
        )
        check((qwenBody["enable_thinking"] as? Bool) == true, "Qwen auto thinkingFormat 应开启 enable_thinking")
        check((qwenBody["thinking_budget"] as? Int) == 16384, "Qwen high effort 应设置 16384 budget")
        let qwenMsgs = (qwenBody["messages"] as? [[String: Any]]) ?? []
        let qwenParts = (qwenMsgs.first?["content"] as? [[String: Any]]) ?? []
        check(qwenParts.count == 2 && (qwenParts[1]["type"] as? String) == "image_url", "OpenAI 多模态消息应序列化为 image_url")

        let anBody = PluginAiService.anthropicChatBody(
            model: "claude-3-7-sonnet",
            system: "sys",
            messages: [[
                "role": "user",
                "content": "看图",
                "images": [["mimeType": "image/jpeg", "data": "data:image/jpeg;base64,/9j/4AAQSkZJRg=="]]
            ]],
            tools: nil,
            maxTokens: 2048,
            temperature: 0.5,
            stream: false,
            reasoningEffort: "medium"
        )
        let anThinking = anBody["thinking"] as? [String: Any]
        check((anThinking?["type"] as? String) == "enabled" && (anThinking?["budget_tokens"] as? Int) == 6144, "Anthropic medium effort 应配置 6144 budget")
        check(((anBody["max_tokens"] as? Int) ?? 0) > 6144, "Anthropic max_tokens 应自动扩充大于 budget_tokens")
        check(anBody["temperature"] == nil, "Anthropic 开启 extended thinking 时必须省略 temperature")
        let anMsgs = (anBody["messages"] as? [[String: Any]]) ?? []
        let anParts = (anMsgs.first?["content"] as? [[String: Any]]) ?? []
        check((anParts.first?["type"] as? String) == "image", "Anthropic 多模态消息应序列化 image source 块")

        // 2. Cross-Platform E2EE byte-for-byte parity with HarmonyOS LexiWebDavCrypto.ets!
        let harmonyVector = "LXE1:FRYXGBkaGxwdHh8gC3sL4QVI37nTN2IgI7+iYux68lQa/j/fcZRNdU6TuzrV/eFMGdmc5rzqgDd5tZc="
        let fixedSalt = Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16])
        let fixedIv = Data([21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32])
        do {
            let key = try WebDavCrypto.deriveKey(passphrase: "lexinote-vector-pass", salt: fixedSalt, iterations: 10_000)
            let decrypted = try WebDavCrypto.decryptText(harmonyVector, key: key, aad: "lexinote-sync-v1:note:vec")
            check(decrypted == "知萤 WebDAV E2EE 跨端向量", "macOS 必须逐字节解开 HarmonyOS 生成的 E2EE 密文向量")
            let reEncrypted = try WebDavCrypto.encryptText("知萤 WebDAV E2EE 跨端向量", key: key, aad: "lexinote-sync-v1:note:vec", fixedIv: fixedIv)
            check(reEncrypted == harmonyVector, "macOS 加密输出的 E2EE 密文必须与 HarmonyOS 逐字节一致")
            var aadFailed = false
            do { _ = try WebDavCrypto.decryptText(harmonyVector, key: key, aad: "wrong-aad") } catch { aadFailed = true }
            check(aadFailed, "篡改 AAD 必须导致 AES-GCM 认证失败")
        } catch {
            failures.append("M2 E2EE 跨端向量测试异常：\(error.localizedDescription)")
        }

        // 3. WebDAV E2EE 3-way sync & visual conflict integration (mock transport, zero plaintext leak)
        let m2Root = baseRoot.appendingPathComponent("m2-selftest", isDirectory: true)
        try? FileManager.default.createDirectory(at: m2Root, withIntermediateDirectories: true)
        let mockTransport = MockWebDavTransport(username: "alice", password: "app-pass-123")
        let storageA = PluginStorage(storageRoot: m2Root.appendingPathComponent("vaultA"), ephemeral: true, useKeychain: false)
        let storageB = PluginStorage(storageRoot: m2Root.appendingPathComponent("vaultB"), ephemeral: true, useKeychain: false)
        let libA = LibraryStore(storageRoot: m2Root.appendingPathComponent("vaultA"), inMemory: true, seedDemo: false)
        let libB = LibraryStore(storageRoot: m2Root.appendingPathComponent("vaultB"), inMemory: true, seedDemo: false)
        let syncA = WebDavSyncService(storage: storageA, transport: mockTransport, ephemeral: true)
        let syncB = WebDavSyncService(storage: storageB, transport: mockTransport, ephemeral: true)

        final class SyncBox { var done = false; var failures: [String] = [] }
        let sBox = SyncBox()
        Task { @MainActor in
            defer { sBox.done = true }
            do {
                let plainUrl = "https://dav.example.com/Plain/"
                try syncA.saveConfig(url: plainUrl, username: "alice", password: "app-pass-123", e2eeEnabled: false, passphrase: nil)
                libA.notes.append(Note(id: "test", vaultID: libA.defaultVaultID, notebook: "笔记", title: "Demo", content: "test", tags: []))
                let plain = await syncA.syncVault(library: libA, vaultID: libA.defaultVaultID)
                let manifestURL = URL(string: plainUrl + "lexinote-sync-manifest.json")!
                if !plain.ok || mockTransport.snapshotFiles()[manifestURL.absoluteString]?.contains("d10568f8011ecb46c32e844e441e950cb169538b242aac2e7cf6d85f05932d15") != true {
                    sBox.failures.append("WebDAV 跨端笔记摘要不一致")
                }
                _ = try await mockTransport.send(url: manifestURL, method: "PUT",
                    headers: ["Authorization": "Basic " + Data("alice:app-pass-123".utf8).base64EncodedString()], body: "{")
                let broken = await syncA.syncVault(library: libA, vaultID: libA.defaultVaultID)
                if broken.ok || libA.notes.first?.isTrashed != false { sBox.failures.append("清单损坏时应安全停止") }
                libA.notes.removeAll()
                let davUrl = "https://dav.example.com/LexiNote/"
                try syncA.saveConfig(url: davUrl, username: "alice", password: "app-pass-123", e2eeEnabled: true, passphrase: "master-e2ee-pass", enabled: true)
                try syncB.saveConfig(url: davUrl, username: "alice", password: "app-pass-123", e2eeEnabled: true, passphrase: "master-e2ee-pass", enabled: true)

                let noteA = Note(id: "webdav-n1", vaultID: libA.defaultVaultID, notebook: "安全", title: "端到端秘密笔记", content: "绝对机密正文内容", tags: ["e2ee"])
                libA.notes.append(noteA)

                let repA1 = await syncA.syncVault(library: libA, vaultID: libA.defaultVaultID)
                if !repA1.ok || !repA1.e2eeActive || repA1.uploaded != 1 {
                    sBox.failures.append("M2 WebDAV Vault A 首次 E2EE 同步失败：\(repA1.message)")
                }
                for (k, v) in mockTransport.snapshotFiles() {
                    if v.contains("端到端秘密笔记") || v.contains("绝对机密正文内容") {
                        sBox.failures.append("M2 WebDAV 服务端文件 \(k) 存在明文泄露")
                    }
                }

                // Wrong passphrase blocked cleanly
                let badRep = await syncB.syncVault(library: libB, vaultID: libB.defaultVaultID, passphraseOverride: "wrong-pass")
                if badRep.ok { sBox.failures.append("M2 错误 E2EE 口令应阻止同步") }

                // Vault B pulls decrypted note
                let repB1 = await syncB.syncVault(library: libB, vaultID: libB.defaultVaultID)
                if !repB1.ok || repB1.downloaded != 1 || libB.notes.first(where: { $0.title == "端到端秘密笔记" })?.content != "绝对机密正文内容" {
                    sBox.failures.append("M2 WebDAV Vault B 解密下载失败：\(repB1.message)")
                }

                let other = await syncA.testConnection(url: "https://other.example.org/", username: "alice")
                if other.ok { sBox.failures.append("WebDAV 不得跨站复用应用密码") }
                try syncA.saveConfig(url: davUrl, username: "alice", password: nil, e2eeEnabled: false, passphrase: nil)
                let switched = await syncA.syncVault(library: libA, vaultID: libA.defaultVaultID)
                if switched.ok || libA.notes.first?.isTrashed != false { sBox.failures.append("WebDAV 模式切换误删") }
                try syncA.saveConfig(url: davUrl, username: "alice", password: nil, e2eeEnabled: true, passphrase: nil)
                let node = MindNode(id: "root", text: "Root")
                libA.maps.append(MindMap(id: "map-a", vaultID: libA.defaultVaultID, title: "Map", layout: .right,
                    rootNodeID: node.id, nodes: [node], favorite: false, createdAt: Date(), updatedAt: Date()))
                libA.canvases.append(CanvasBoard(id: "board-a", vaultID: libA.defaultVaultID, title: "Canvas",
                    cards: [CanvasCard(id: "card", title: "A", content: "Test", x: 12, y: 20)],
                    edges: [], createdAt: Date(), updatedAt: Date()))
                let visualPush = await syncA.syncVault(library: libA, vaultID: libA.defaultVaultID)
                let visualPull = await syncB.syncVault(library: libB, vaultID: libB.defaultVaultID)
                let repeated = await syncB.syncVault(library: libB, vaultID: libB.defaultVaultID)
                if visualPush.uploaded != 2 || visualPull.downloaded != 2 || !repeated.ok || repeated.uploaded != 0 ||
                   libB.maps.first?.nodes.first?.text != "Root" || libB.canvases.first?.cards.first?.content != "Test" {
                    sBox.failures.append("WebDAV 导图与白板同步失败 \(visualPull.message) \(repeated.message)")
                }

                // Concurrent edits trigger macOS visual conflict queue (`pendingConflicts`)
                if let idxA = libA.notes.firstIndex(where: { $0.id == "webdav-n1" }) {
                    libA.notes[idxA].content = "设备 A 并发改动"
                    libA.notes[idxA].updatedAt = Date().addingTimeInterval(5)
                }
                _ = await syncA.syncVault(library: libA, vaultID: libA.defaultVaultID)

                if let idxB = libB.notes.firstIndex(where: { $0.title == "端到端秘密笔记" }) {
                    let bId = libB.notes[idxB].id
                    libB.notes[idxB].content = "设备 B 本地改动"
                    libB.notes[idxB].updatedAt = Date().addingTimeInterval(10)
                    let repB2 = await syncB.syncVault(library: libB, vaultID: libB.defaultVaultID)
                    if !repB2.ok || repB2.conflictNoteIDs.count != 1 {
                        sBox.failures.append("M2 WebDAV 三方并发冲突未被检测")
                    }
                    if libB.pendingConflicts[bId]?.sourceLabel != "WebDAV 同步冲突" ||
                       libB.notes[idxB].content != "设备 B 本地改动" {
                        sBox.failures.append("M2 WebDAV 冲突必须保留本地编辑并进入 pendingConflicts 可视化冲突队列")
                    }
                    _ = libB.resolveConflict(noteID: bId, mode: .keepMineBackupTheirs,
                                             fallbackNotebook: "安全", windowID: UUID())
                    let resolved = await syncB.syncVault(library: libB, vaultID: libB.defaultVaultID)
                    if !resolved.ok || resolved.uploaded != 1 || !resolved.conflictNoteIDs.isEmpty {
                        sBox.failures.append("WebDAV 保留本地版本后不应重复冲突")
                    }
                }
            } catch {
                sBox.failures.append("M2 WebDAV 同步测试异常：\(error.localizedDescription)")
            }
        }
        let sDeadline = Date().addingTimeInterval(12)
        while !sBox.done && Date() < sDeadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        check(sBox.done, "WebDAV 异步自测应在 12 秒内完成")
        failures.append(contentsOf: sBox.failures)

        // 4. VaultSearchIndex (BM25 + CJK bigrams + Global Find/Replace) & LexiSemanticIndex
        let searchLib = LibraryStore(storageRoot: m2Root.appendingPathComponent("search"), inMemory: true, seedDemo: false)
        for i in 0..<50 {
            let n = Note(
                id: "m2-search-\(i)",
                vaultID: searchLib.defaultVaultID,
                notebook: "知识",
                title: i == 35 ? "端到端零知识同步架构" : (i == 42 ? "BM25 Inverted Search Engine" : "常规笔记 \(i)"),
                content: i == 35 ? "采用 PBKDF2 与 AES-256-GCM 保护多端隐私数据" : (i == 42 ? "Fast CJK bigram tokenization with BM25 ranking" : "记录日常任务 old_token_\(i)"),
                tags: i == 35 ? ["e2ee", "sync"] : ["daily"],
                updatedAt: Date().addingTimeInterval(Double(-i * 60))
            )
            searchLib.notes.append(n)
        }
        let idx = VaultSearchIndex()
        check(idx.syncNotes(searchLib.notes) == 50, "VaultSearchIndex 首次应索引 50 篇笔记")
        check(idx.syncNotes(searchLib.notes) == 0, "VaultSearchIndex 二次增量同步应为 0 篇")
        let cjkHits = idx.search(query: "零知识同步")
        check(cjkHits.first?.noteID == "m2-search-35", "CJK 二元分词应精确命中并置顶第 35 篇笔记")
        let enHits = idx.search(query: "BM25 tokenization")
        check(enHits.first?.noteID == "m2-search-42", "英文 BM25 应置顶第 42 篇笔记")
        do {
            let rep = try VaultSearchIndex.replaceInVault(
                library: searchLib,
                vaultID: searchLib.defaultVaultID,
                pattern: "old_token_(\\d+)",
                replacement: "new_item_$1",
                useRegex: true,
                noteIDs: ["m2-search-0", "m2-search-1"],
                dryRun: false
            )
            check(rep.modifiedNotes == 2 && rep.totalReplacements == 2, "跨笔记正则替换应精确改写 2 篇笔记")
            check(searchLib.notes.first(where: { $0.id == "m2-search-0" })?.content.contains("new_item_0") == true, "正则捕获组替换应生效")
        } catch {
            failures.append("M2 跨笔记查找替换失败：\(error.localizedDescription)")
        }

        let blockedNote = searchLib.notes[0]
        searchLib.registerExternalConflict(noteID: blockedNote.id, sourceLabel: "test", theirsTitle: "external",
                                           theirsContent: "external", theirsTags: [], theirsNotebook: "知识")
        do {
            _ = try VaultSearchIndex.replaceInVault(library: searchLib, vaultID: searchLib.defaultVaultID,
                                                     pattern: "new_item_0", replacement: "unsafe")
            failures.append("存在冲突时应阻止全局替换")
        } catch {
            check(searchLib.notes[0].content == blockedNote.content, "冲突笔记原文应保留")
        }

        let semHits = LexiSemanticIndex.shared.searchVault(
            notes: searchLib.notes,
            query: "多端隐私保护与 AES 加密同步",
            limit: 5,
            vaultID: "selftest-sem"
        )
        check(semHits.first?.fileID == "m2-search-35", "LexiSemanticIndex 应将语义最相关的第 35 篇笔记排第一")

        // 5. Offline Mermaid SVG, Footnotes, Transclusion Cycle Guard, PDF HTML & Slash Catalog
        let flowSvg = MermaidRenderer.renderSvg("flowchart LR\n  A[输入<tag>] -->|校验| B{通过?}\n  B --> C((完成))")
        check(flowSvg.hasPrefix("<svg ") && flowSvg.hasSuffix("</svg>"), "Mermaid 流程图应生成有效 SVG")
        check(flowSvg.contains("输入&lt;tag&gt;") && flowSvg.contains("<polygon") && flowSvg.contains("<circle"), "Mermaid SVG 应安全转义 XML 并渲染菱形与圆形节点")
        check(MermaidRenderer.renderSvg("sequenceDiagram\n  A->>B: ping").contains("ping"), "Mermaid 时序图应渲染消息")
        check(MermaidRenderer.renderSvg("pie title 分布\n  \"A\" : 70\n  \"B\" : 30").contains("70%"), "Mermaid 饼图应渲染百分比")
        check(MermaidRenderer.renderSvg("mindmap\n  root((核心))\n    分支").contains("分支"), "Mermaid 导图应渲染分支")
        check(MermaidRenderer.renderSvg("stateDiagram-v2\n  [*] --> Active").contains("Active"), "Mermaid 状态图应渲染状态")

        let advancedMd = """
        带脚注正文[^1]。

        ![[端到端零知识同步架构]]

        ```mermaid
        flowchart TD
          Start[开始] --> Done[完成]
        ```

        [^1]: 这是脚注定义。
        """
        let advBlocks = MarkdownParser.parse(advancedMd)
        let hasEmbed = advBlocks.contains { if case .embed(let t, _, _) = $0.kind { return t == "端到端零知识同步架构" }; return false }
        let hasFnDef = advBlocks.contains { if case .footnoteDef(let id, _) = $0.kind { return id == "1" }; return false }
        let hasFnRef = MarkdownParser.parseInline("文本[^1]").contains { if case .footnoteRef(let id) = $0 { return id == "1" }; return false }
        check(hasEmbed && hasFnDef && hasFnRef, "MarkdownParser 应正确解析 ![[embed]]、[^1] 行内脚注与 [^1]: 定义块")

        let cycleText = MarkdownParser.resolveTransclusion(target: "端到端零知识同步架构", anchor: nil, in: searchLib.notes, visitedIDs: ["m2-search-35"], depth: 1)
        check(cycleText.contains("循环嵌入"), "Transclusion 必须防御循环引用")

        let advNote = Note(id: "adv-pdf", vaultID: "v", title: "高级语法", content: advancedMd)
        let advPdfHtml = LexiPdfExportService.shared.buildExportHtml(note: advNote, vaultURL: nil, inlineAssetsForPdf: false)
        check(advPdfHtml.contains("class=\"mermaid-block\"") && advPdfHtml.contains("<svg "), "macOS PDF 导出 HTML 应内嵌离线 Mermaid 矢量 SVG")
        check(advPdfHtml.contains("class=\"footnote-ref\"") && advPdfHtml.contains("class=\"footnote-def\""), "macOS PDF 导出 HTML 应包含脚注上标与定义")

        let slashQ = SlashCommandCatalog.detectSlashQuery("/mer")
        check(slashQ == "mer", "SlashCommandCatalog 应检测 /mer")
        check(SlashCommandCatalog.candidates(for: "mer").first?.id == "mermaid", "SlashCommandCatalog 应匹配 Mermaid 模板")

        if failures.isEmpty { print("M2_FEATURES_SELFTEST PASS") }
        return failures
    }

    // MARK: - M3 Feature Self-Tests (JSON Canvas 1.0, SVG, Ego-Hop Graph, Database Table, v2.1.0)

    private static func runM3SelfTests(baseRoot: URL) -> [String] {
        var failures: [String] = []
        func check(_ ok: Bool, _ msg: String) {
            if !ok { failures.append("M3: \(msg)") }
        }

        // 1. JSON Canvas 1.0 export + round-trip import (including external Obsidian file/link/group nodes)
        let card1 = CanvasCard(id: "c1", title: "核心模块", content: "JSON Canvas 1.0 & SVG", noteRefTitle: "架构", x: 100, y: 80, colorTag: .rose)
        let card2 = CanvasCard(id: "c2", title: "表格视图", content: "CSV 导出", x: 420, y: 140, colorTag: .teal)
        let edge1 = CanvasEdge(id: "e1", fromID: "c1", toID: "c2", label: "驱动")
        let board = CanvasBoard(id: "b-m3", vaultID: "v-m3", title: "白板 <M3>", cards: [card1, card2], edges: [edge1], createdAt: Date(), updatedAt: Date())

        do {
            let jsonCanvas = try LexiVisualExportService.exportCanvasToJsonCanvas(board)
            check(jsonCanvas.contains("\"nodes\"") && jsonCanvas.contains("\"edges\""), "JSON Canvas 1.0 导出应包含 nodes 与 edges")
            let imported = try LexiVisualExportService.importCanvasFromJsonCanvas(jsonCanvas, vaultID: "v-m3", title: "回环白板")
            check(imported.cards.count == 2 && imported.edges.count == 1, "JSON Canvas 回环导入应保留 2 张卡片与 1 条连线")
            check(imported.cards.first?.title == "核心模块" && imported.cards.first?.colorTag == NoteColorTag.rose, "回环导入应还原标题与配色")
            check(imported.edges.first?.label == "驱动", "回环导入应还原连线标签")

            let obsJson = """
            {
              "nodes": [
                {"id": "nf", "type": "file", "file": "文档/规范.md", "x": 0, "y": 0, "color": "5"},
                {"id": "nl", "type": "link", "url": "https://jsoncanvas.org", "x": 300, "y": 0, "color": "2"},
                {"id": "ng", "type": "group", "label": "分组 <1>", "x": 0, "y": 220}
              ],
              "edges": [{"id": "oe1", "fromNode": "nf", "toNode": "nl", "label": "引用"}]
            }
            """
            let obsBoard = try LexiVisualExportService.importCanvasFromJsonCanvas(obsJson, vaultID: "v-m3", title: "Obsidian")
            check(obsBoard.cards.count == 3, "应兼容导入 Obsidian file/link/group 节点")
            check(obsBoard.cards[0].title == "规范" && obsBoard.cards[0].colorTag == NoteColorTag.indigo, "file 节点应解析无后缀标题与颜色 5->indigo")
            check(obsBoard.cards[1].content == "https://jsoncanvas.org", "link 节点应保留 URL")
        } catch {
            failures.append("M3 JSON Canvas 导入异常：\(error.localizedDescription)")
        }

        // 2. Standalone SVG exports for Canvas, MindMap & Graph
        let canvasSvg = LexiVisualExportService.exportCanvasToSvg(board, dark: true)
        check(canvasSvg.hasPrefix("<svg ") && canvasSvg.hasSuffix("</svg>") && canvasSvg.contains("JSON Canvas 1.0 &amp; SVG"), "Canvas SVG 应正确转义并输出有效 SVG")

        let rootNode = MindNode(id: "mr", parentID: "", text: "知萤 2.1 <核心>", order: 0, colorTag: .purple)
        let childNode = MindNode(id: "mc", parentID: "mr", text: "矢量导出", order: 1, colorTag: .teal)
        let mindMap = MindMap(id: "mm-m3", vaultID: "v-m3", title: "路线图", layout: .right, rootNodeID: "mr", nodes: [rootNode, childNode], favorite: false, createdAt: Date(), updatedAt: Date())
        let mindSvg = LexiVisualExportService.exportMindMapToSvg(mindMap, dark: false)
        check(mindSvg.hasPrefix("<svg ") && mindSvg.contains("知萤 2.1 &lt;核心&gt;") && mindSvg.contains("矢量导出"), "MindMap SVG 应包含根节点与子节点")

        // 3. GraphFilterEngine 1-hop / 2-hop ego neighborhood & SVG export
        let gNodes = [
            GraphNode(id: "A", title: "中心", notebook: "核心", colorTag: .purple, degree: 1),
            GraphNode(id: "B", title: "一跳", notebook: "核心", colorTag: .indigo, degree: 2),
            GraphNode(id: "C", title: "二跳", notebook: "扩展", colorTag: .teal, degree: 2),
            GraphNode(id: "D", title: "三跳", notebook: "扩展", colorTag: .amber, degree: 1),
            GraphNode(id: "Z", title: "孤立", notebook: "归档", colorTag: .rose, degree: 0)
        ]
        let gEdges = [
            GraphEdge(id: "ab", source: "A", target: "B"),
            GraphEdge(id: "bc", source: "B", target: "C"),
            GraphEdge(id: "cd", source: "C", target: "D")
        ]
        check(GraphFilterEngine.egoNeighborhood(from: "A", edges: gEdges, maxHops: 1) == Set(["A", "B"]), "GraphFilterEngine 1 跳邻域应为 A,B")
        check(GraphFilterEngine.egoNeighborhood(from: "A", edges: gEdges, maxHops: 2) == Set(["A", "B", "C"]), "GraphFilterEngine 2 跳邻域应为 A,B,C")
        let visibleHop1 = GraphFilterEngine.visibleNodeIDs(nodes: gNodes, edges: gEdges, query: "", notebook: "", unconnectedOnly: false, focusID: "A", maxHops: 1)
        check(visibleHop1 == Set(["A", "B"]), "visibleNodeIDs 应应用 1 跳筛选")
        let visibleOrphans = GraphFilterEngine.visibleNodeIDs(nodes: gNodes, edges: gEdges, query: "", notebook: "", unconnectedOnly: true, focusID: nil, maxHops: 0)
        check(visibleOrphans == Set(["Z"]), "visibleNodeIDs 应仅返回孤立节点 Z")

        let gPos: [String: CGPoint] = ["A": CGPoint(x: 120, y: 120), "B": CGPoint(x: 300, y: 180)]
        let graphSvg = LexiVisualExportService.exportGraphToSvg(nodes: Array(gNodes.prefix(2)), edges: [gEdges[0]], positions: gPos, size: CGSize(width: 600, height: 400))
        check(graphSvg.hasPrefix("<svg ") && graphSvg.contains("中心") && graphSvg.contains("<line "), "Graph SVG 应包含节点与连线")

        // 4. VaultDatabaseEngine dynamic columns, filtering, sorting & RFC-4180 CSV export
        let dn1 = Note(
            id: "db-1",
            vaultID: "v-m3",
            notebook: "工程",
            title: "发布清单, \"2.1\"",
            content: "---\nstatus: done\n---\n核心发布任务",
            tags: ["release", "v2.1"],
            properties: [NoteProperty(key: "priority", value: "P0"), NoteProperty(key: "owner", value: "Core")],
            pinned: true,
            updatedAt: Date(timeIntervalSince1970: 1_760_000_000)
        )
        let dn2 = Note(
            id: "db-2",
            vaultID: "v-m3",
            notebook: "研究",
            title: "图谱实验",
            content: "一跳与二跳实验详细分析正文",
            tags: ["graph"],
            properties: [NoteProperty(key: "priority", value: "P1")],
            updatedAt: Date(timeIntervalSince1970: 1_760_000_100)
        )
        let dnTrash = Note(
            id: "db-trash",
            vaultID: "v-m3",
            notebook: "归档",
            title: "已删除",
            properties: [NoteProperty(key: "ghost", value: "1")],
            trashedAt: Date()
        )
        let cols = VaultDatabaseEngine.discoverPropertyColumns(notes: [dn1, dn2, dnTrash])
        check(cols.first == "priority" && cols.contains("status") && !cols.contains("ghost"), "Database 列发现应聚合结构化属性与 Frontmatter 并忽略回收站")
        let sortedRows = VaultDatabaseEngine.queryRows(
            notes: [dn1, dn2, dnTrash],
            query: VaultDatabaseQuery(sortBy: .updatedAt, sortPropertyKey: "priority", ascending: true)
        )
        check(sortedRows.map(\.id) == ["db-1", "db-2"], "Database 应按自定义属性 priority 升序排列")
        let csv = VaultDatabaseEngine.exportCsv(rows: sortedRows, propertyColumns: cols)
        check(csv.hasPrefix("\u{FEFF}") && csv.contains("\"发布清单, \"\"2.1\"\"\"") && csv.contains("P0") && csv.contains("done"), "CSV 导出应带 UTF-8 BOM 并遵循 RFC-4180 转义")

        if failures.isEmpty { print("M3_FEATURES_SELFTEST PASS") }
        return failures
    }
}
