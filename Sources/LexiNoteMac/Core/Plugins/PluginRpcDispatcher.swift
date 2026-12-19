import Foundation
import AppKit

@MainActor
final class PluginRpcDispatcher {
    private unowned let manager: PluginManager
    private let storage: PluginStorage
    private let aiService: PluginAiService

    init(manager: PluginManager, storage: PluginStorage, aiService: PluginAiService) {
        self.manager = manager
        self.storage = storage
        self.aiService = aiService
    }

    func handleRaw(_ raw: String, sessionPluginId: String, expectedToken: String) async -> String {
        let reqId: String
        let request: PluginRpcRequest
        do {
            request = try PluginRpcRequest.parse(raw: raw)
            reqId = request.id
        } catch let err as PluginHostError {
            return PluginRpcResponse.failure(id: "", code: err.code, message: err.message)
        } catch {
            return PluginRpcResponse.failure(id: "", code: PluginErrorCode.protocolError, message: error.localizedDescription)
        }

        do {
            guard request.protocolVersion == PluginProtocol.version else {
                throw PluginHostError(PluginErrorCode.protocolError, "不兼容的插件协议版本：\(request.protocolVersion)")
            }
            guard !request.id.isEmpty, request.pluginId == sessionPluginId else {
                throw PluginHostError(PluginErrorCode.protocolError, "插件身份校验失败")
            }
            guard request.token == expectedToken else {
                throw PluginHostError(PluginErrorCode.permissionDenied, "插件运行时令牌无效")
            }
            guard let model = manager.boundModel else {
                throw PluginHostError(PluginErrorCode.runtimeUnavailable, "工作区未就绪")
            }

            let requiredCap = PluginCapability.requiredCapability(for: request.method)
            if !requiredCap.isEmpty {
                try manager.requireCapability(pluginId: sessionPluginId, capability: requiredCap)
            }

            let params = try request.paramsDictionary()
            let result = try await dispatch(method: request.method, params: params, pluginId: sessionPluginId, model: model)
            return PluginRpcResponse.success(id: reqId, resultObject: result)
        } catch let err as PluginHostError {
            return PluginRpcResponse.failure(id: reqId, code: err.code, message: err.message)
        } catch {
            return PluginRpcResponse.failure(id: reqId, code: PluginErrorCode.unknown, message: error.localizedDescription)
        }
    }

    private func dispatch(method: String, params: [String: Any], pluginId: String, model: AppModel) async throws -> Any {
        let record = manager.record(for: pluginId)
        let pluginName = record?.manifest.name ?? pluginId

        switch method {
        case "plugin.ping":
            return ["ok": true, "runtimeVersion": PluginProtocol.runtimeVersion, "vaultId": model.activeVaultID]

        // MARK: Vault
        case "vault.listMarkdown":
            return try LexiVaultBridge.listMarkdown(vaultId: params["vaultId"] as? String, model: model)

        case "vault.getByPath":
            let path = params["path"] as? String ?? ""
            return try LexiVaultBridge.getByPath(vaultId: params["vaultId"] as? String, path: path, model: model) ?? NSNull()

        case "vault.getById":
            let fileId = params["fileId"] as? String ?? ""
            return try LexiVaultBridge.getById(vaultId: params["vaultId"] as? String, fileId: fileId, model: model) ?? NSNull()

        case "vault.readText":
            let fileId = params["fileId"] as? String ?? ""
            return try LexiVaultBridge.readText(vaultId: params["vaultId"] as? String, fileId: fileId, model: model)

        case "vault.createText":
            let path = params["path"] as? String ?? ""
            let content = params["content"] as? String ?? ""
            return try LexiVaultBridge.createText(vaultId: params["vaultId"] as? String, path: path, content: content, model: model)

        case "vault.writeText":
            let fileId = params["fileId"] as? String ?? ""
            let content = params["content"] as? String ?? ""
            let expected = (params["expectedUpdatedAt"] as? Int64)
                ?? Int64((params["expectedUpdatedAt"] as? Double) ?? 0)
            return try LexiVaultBridge.writeText(vaultId: params["vaultId"] as? String, fileId: fileId, content: content, expectedUpdatedAt: expected, model: model)

        case "vault.renameText":
            let fileId = params["fileId"] as? String ?? ""
            let newPath = (params["newPath"] as? String) ?? (params["path"] as? String) ?? ""
            return try LexiVaultBridge.renameText(vaultId: params["vaultId"] as? String, fileId: fileId, newPath: newPath, model: model)

        case "vault.deleteText":
            let fileId = params["fileId"] as? String ?? ""
            return try LexiVaultBridge.deleteText(vaultId: params["vaultId"] as? String, fileId: fileId, model: model)

        case "vault.semanticSearch":
            let scopeVaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
            let query = (params["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawLimit = (params["limit"] as? Int) ?? Int((params["limit"] as? Double) ?? 8)
            let limit = max(1, min(20, rawLimit))
            guard !query.isEmpty else { return [[String: Any]]() }
            let scoped = model.notes.filter { !$0.isTrashed && $0.vaultID == scopeVaultId }
            let hits = LexiSemanticIndex.shared.searchVault(
                notes: scoped,
                query: query,
                limit: limit,
                storageRoot: model.library.storageRoot,
                vaultID: scopeVaultId
            )
            return hits.map { $0.toRpcDictionary() }

        // MARK: Metadata
        case "metadata.get":
            let fileId = params["fileId"] as? String ?? ""
            guard let note = model.note(fileId), !note.isTrashed, note.vaultID == model.activeVaultID else {
                throw PluginHostError(PluginErrorCode.notFound, "找不到指定笔记：\(fileId)")
            }
            return LexiMetadataBridge.metadataDictionary(for: note)

        // MARK: Editor
        case "editor.active":
            return LexiEditorBridge.shared.snapshotDictionary(model: model) ?? NSNull()

        case "editor.replaceSelection":
            let text = params["text"] as? String ?? ""
            let from = params["from"] as? Int
            let to = params["to"] as? Int
            let rev = (params["expectedVersion"] as? Int) ?? (params["expectedRevision"] as? Int)
            return try LexiEditorBridge.shared.replaceSelection(model: model, text: text, from: from, to: to, expectedRevision: rev)

        case "editor.replaceAll":
            let content = (params["text"] as? String) ?? (params["content"] as? String) ?? ""
            let rev = (params["expectedVersion"] as? Int) ?? (params["expectedRevision"] as? Int)
            return try LexiEditorBridge.shared.replaceAll(model: model, content: content, expectedRevision: rev)

        // MARK: Workspace
        case "workspace.activeFile":
            guard let note = model.currentNote, note.vaultID == model.activeVaultID else { return NSNull() }
            return LexiPathValidator.fileRefDictionary(for: note)

        case "workspace.openFile":
            return try LexiVaultBridge.openFile(
                vaultId: params["vaultId"] as? String,
                fileId: params["fileId"] as? String,
                path: params["path"] as? String,
                model: model
            )

        case "workspace.snapshot":
            let files: [[String: Any]]
            if manager.hasGrantedCapability(pluginId: pluginId, capability: PluginCapability.vaultRead.rawValue) {
                files = try LexiVaultBridge.listMarkdown(vaultId: nil, model: model)
            } else {
                files = []
            }
            let active: Any = model.currentNote.map { LexiPathValidator.fileRefDictionary(for: $0) as Any } ?? NSNull()
            return [
                "vaultId": model.activeVaultID,
                "vaultName": model.activeVault?.name ?? "我的工作区",
                "files": files,
                "activeFile": active
            ]

        // MARK: Commands
        case "commands.register":
            let cid = (params["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = ((params["title"] as? String) ?? (params["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cid.isEmpty, !name.isEmpty else {
                throw PluginHostError(PluginErrorCode.invalidArgument, "注册命令需要 id 与 name")
            }
            let hotkeys = (params["hotkeys"] as? [String]) ?? []
            PluginCommandRegistry.shared.register(pluginId: pluginId, pluginName: pluginName, commandId: cid, name: name, hotkeys: hotkeys)
            return ["qualifiedId": "\(pluginId):\(cid)"]

        case "commands.unregister":
            let cid = (params["id"] as? String ?? "")
            let qualified = try resolveOwnedQualifiedId(pluginId: pluginId, rawId: cid)
            PluginCommandRegistry.shared.unregister(qualifiedId: qualified)
            return true

        case "commands.listHost":
            return Self.hostCommandListPayload()

        case "commands.executeHost":
            return try executeHostCommand(params: params, pluginId: pluginId, model: model)

        // MARK: Events
        case "events.on":
            let eventName = (params["event"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !eventName.isEmpty else {
                throw PluginHostError(PluginErrorCode.invalidArgument, "事件名称不能为空")
            }
            let required = PluginCapability.requiredCapability(forEvent: eventName)
            if !required.isEmpty {
                try manager.requireCapability(pluginId: pluginId, capability: required)
            }
            manager.subscribe(pluginId: pluginId, eventName: eventName)
            return true

        case "events.off":
            let eventName = (params["event"] as? String ?? "")
            manager.unsubscribe(pluginId: pluginId, eventName: eventName)
            return true

        // MARK: Views & Ribbon
        case "views.register":
            let kind = (params["kind"] as? String ?? "view").lowercased()
            let vid = (params["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (params["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let icon = params["icon"] as? String
            let location = params["location"] as? String
            if kind == "ribbon" || location == "ribbon" {
                PluginViewRegistry.shared.registerRibbon(
                    pluginId: pluginId,
                    pluginName: pluginName,
                    actionId: vid.isEmpty ? "ribbon" : vid,
                    title: title,
                    icon: icon
                )
            } else {
                guard !vid.isEmpty else {
                    throw PluginHostError(PluginErrorCode.invalidArgument, "注册视图需要 id")
                }
                PluginViewRegistry.shared.register(
                    pluginId: pluginId,
                    pluginName: pluginName,
                    viewId: vid,
                    title: title,
                    icon: icon,
                    location: location,
                    entry: nil
                )
            }
            return ["qualifiedId": "\(pluginId):\(vid)"]

        case "views.unregister":
            let vid = (params["id"] as? String ?? "")
            let qualified = try resolveOwnedQualifiedId(pluginId: pluginId, rawId: vid)
            PluginViewRegistry.shared.unregister(qualifiedId: qualified)
            return true

        case "views.open":
            let vid = (params["id"] as? String ?? "")
            let qualified = try resolveOwnedQualifiedId(pluginId: pluginId, rawId: vid)
            model.settings.showInspector = true
            model.settings.inspectorMode = "plugin:\(qualified)"
            return true

        // MARK: UI Notice & Modal
        case "ui.notice":
            let message = (params["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard message.utf8.count <= PluginLimits.maxNoticeBytes else {
                throw PluginHostError(PluginErrorCode.invalidArgument, "通知内容过长")
            }
            if !message.isEmpty {
                model.showToast(message, symbol: "puzzlepiece.extension")
            }
            return true

        case "ui.confirm":
            let title = (params["title"] as? String) ?? pluginName
            let message = (params["body"] as? String) ?? (params["message"] as? String) ?? "是否允许继续执行此操作？"
            if let handler = manager.confirmHandlerOverride {
                return handler(title, message)
            }
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            alert.addButton(withTitle: (params["confirmLabel"] as? String) ?? "确定")
            alert.addButton(withTitle: (params["cancelLabel"] as? String) ?? "取消")
            return alert.runModal() == .alertFirstButtonReturn

        // MARK: Isolated Per-Workspace Plugin Storage
        case "storage.get":
            let key = params["key"] as? String ?? ""
            guard !key.isEmpty else { throw PluginHostError(PluginErrorCode.invalidArgument, "缺少 key") }
            let map = storage.loadPluginDataMap(workspaceID: model.activeVaultID, pluginId: pluginId)
            return map[key] ?? NSNull()

        case "storage.set":
            let key = params["key"] as? String ?? ""
            guard !key.isEmpty else { throw PluginHostError(PluginErrorCode.invalidArgument, "缺少 key") }
            let valueStr: String
            if let s = params["value"] as? String {
                valueStr = s
            } else if let obj = params["value"], JSONSerialization.isValidJSONObject(obj),
                      let data = try? JSONSerialization.data(withJSONObject: obj),
                      let encoded = String(data: data, encoding: .utf8) {
                valueStr = encoded
            } else if let b = params["value"] as? Bool {
                valueStr = b ? "true" : "false"
            } else if let obj = params["value"] {
                valueStr = "\(obj)"
            } else {
                valueStr = ""
            }
            var map = storage.loadPluginDataMap(workspaceID: model.activeVaultID, pluginId: pluginId)
            map[key] = valueStr
            try storage.savePluginDataMap(workspaceID: model.activeVaultID, pluginId: pluginId, map: map)
            return true

        case "storage.remove":
            let key = params["key"] as? String ?? ""
            guard !key.isEmpty else { throw PluginHostError(PluginErrorCode.invalidArgument, "缺少 key") }
            var map = storage.loadPluginDataMap(workspaceID: model.activeVaultID, pluginId: pluginId)
            map.removeValue(forKey: key)
            try storage.savePluginDataMap(workspaceID: model.activeVaultID, pluginId: pluginId, map: map)
            return true

        // MARK: AI Host Proxy
        case "ai.status":
            return aiService.statusDictionary(pluginId: pluginId)

        case "ai.configure":
            return try aiService.configure(pluginId: pluginId, params: params)

        case "ai.chat":
            return try await aiService.chat(pluginId: pluginId, params: params)

        case "ai.chatStream":
            return try await aiService.chatStream(pluginId: pluginId, params: params) { [weak manager] chunkJson in
                Task { @MainActor in
                    manager?.emitDirectEvent(to: pluginId, event: "ai.stream", payloadJson: chunkJson)
                }
            }

        case "ai.cancel":
            let streamId = (params["streamId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let cancelled = aiService.cancelStream(pluginId: pluginId, streamId: streamId)
            return ["cancelled": cancelled, "streamId": streamId]

        case "ai.models":
            return try await aiService.listModels(pluginId: pluginId)

        case "ai.balance":
            return try await aiService.checkBalance(pluginId: pluginId)

        // MARK: MindMap
        case "mindmap.list":
            let scopeVaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
            return model.maps
                .filter { $0.vaultID == scopeVaultId && $0.trashedAt == nil }
                .map { Self.mindMapDictionary($0) }

        case "mindmap.get":
            let scopeVaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
            let targetId = (params["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !targetId.isEmpty && !LibraryStore.isSafeDocumentID(targetId) {
                throw PluginHostError(PluginErrorCode.invalidArgument, "无效的思维导图 id：\(targetId)")
            }
            let targetTitle = (params["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !targetId.isEmpty || !targetTitle.isEmpty else {
                throw PluginHostError(PluginErrorCode.invalidArgument, "缺少思维导图 id 或 title")
            }
            let found = model.maps.first { doc in
                guard doc.vaultID == scopeVaultId && doc.trashedAt == nil else { return false }
                if !targetId.isEmpty && doc.id == targetId { return true }
                if !targetTitle.isEmpty && doc.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(targetTitle) == .orderedSame {
                    return true
                }
                return false
            }
            return found.map { Self.mindMapDictionary($0) } ?? NSNull()

        case "mindmap.create":
            return try createMindMap(params: params, pluginId: pluginId, model: model)

        case "mindmap.update":
            return try updateMindMap(params: params, model: model)

        case "mindmap.delete":
            let scopeVaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
            let targetId = try requireSafeDocumentId(params["id"] as? String, label: "思维导图 id")
            guard let existing = model.maps.first(where: { $0.id == targetId && $0.vaultID == scopeVaultId }) else {
                throw PluginHostError(PluginErrorCode.notFound, "思维导图不存在：\(targetId)")
            }
            model.deleteMap(existing.id)
            return true

        case "mindmap.open":
            let scopeVaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
            let targetId = try requireSafeDocumentId(params["id"] as? String, label: "思维导图 id")
            guard let existing = model.maps.first(where: { $0.id == targetId && $0.vaultID == scopeVaultId && $0.trashedAt == nil }) else {
                throw PluginHostError(PluginErrorCode.notFound, "思维导图不存在：\(targetId)")
            }
            model.openMap(existing.id)
            return true

        // MARK: Canvas
        case "canvas.list":
            let scopeVaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
            return model.canvases
                .filter { $0.vaultID == scopeVaultId }
                .map { Self.canvasDictionary($0) }

        case "canvas.get":
            let scopeVaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
            let targetId = (params["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !targetId.isEmpty && !LibraryStore.isSafeDocumentID(targetId) {
                throw PluginHostError(PluginErrorCode.invalidArgument, "无效的白板 id：\(targetId)")
            }
            let targetTitle = (params["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !targetId.isEmpty || !targetTitle.isEmpty else {
                throw PluginHostError(PluginErrorCode.invalidArgument, "缺少白板 id 或 title")
            }
            let found = model.canvases.first { board in
                guard board.vaultID == scopeVaultId else { return false }
                if !targetId.isEmpty && board.id == targetId { return true }
                if !targetTitle.isEmpty && board.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(targetTitle) == .orderedSame {
                    return true
                }
                return false
            }
            return found.map { Self.canvasDictionary($0) } ?? NSNull()

        case "canvas.create":
            return try createCanvas(params: params, model: model)

        case "canvas.update":
            return try updateCanvas(params: params, model: model)

        case "canvas.delete":
            let scopeVaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
            let targetId = try requireSafeDocumentId(params["id"] as? String, label: "白板 id")
            guard let existing = model.canvases.first(where: { $0.id == targetId && $0.vaultID == scopeVaultId }) else {
                throw PluginHostError(PluginErrorCode.notFound, "白板不存在：\(targetId)")
            }
            model.deleteCanvas(existing.id)
            return true

        case "canvas.open":
            let scopeVaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
            let targetId = try requireSafeDocumentId(params["id"] as? String, label: "白板 id")
            guard let existing = model.canvases.first(where: { $0.id == targetId && $0.vaultID == scopeVaultId }) else {
                throw PluginHostError(PluginErrorCode.notFound, "白板不存在：\(targetId)")
            }
            model.openCanvas(existing.id)
            return true

        // MARK: App Settings
        case "settings.get":
            return Self.settingsDictionary(model.settings)

        case "settings.set":
            try applySettingsPatch(params, to: model.settings)
            return Self.settingsDictionary(model.settings)

        default:
            throw PluginHostError(PluginErrorCode.unsupportedApi, "不支持的插件方法：\(method)")
        }
    }

    private func resolveOwnedQualifiedId(pluginId: String, rawId: String) throws -> String {
        let trimmed = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PluginHostError(PluginErrorCode.invalidArgument, "缺少标识符")
        }
        if trimmed.contains(":") {
            guard trimmed.hasPrefix("\(pluginId):") else {
                throw PluginHostError(PluginErrorCode.permissionDenied, "无权操作其他插件注册的资源：\(trimmed)")
            }
            return trimmed
        }
        return "\(pluginId):\(trimmed)"
    }

    private func resolveActiveVault(_ requestedVaultId: String?, model: AppModel) throws -> String {
        let trimmed = (requestedVaultId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != model.activeVaultID {
            throw PluginHostError(PluginErrorCode.vaultForbidden, "禁止访问当前活动工作区之外的数据：\(trimmed)")
        }
        return model.activeVaultID
    }

    private func requireSafeDocumentId(_ raw: String?, label: String) throws -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PluginHostError(PluginErrorCode.invalidArgument, "缺少\(label)")
        }
        guard LibraryStore.isSafeDocumentID(trimmed) else {
            throw PluginHostError(PluginErrorCode.invalidArgument, "无效的\(label)：\(trimmed)")
        }
        return trimmed
    }

    // MARK: - MindMap Helpers

    private static func parseMindMapLayout(_ raw: String?, fallback: MindMapLayout = .right) -> MindMapLayout {
        let clean = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if clean == "balanced" || clean == "both" || clean == "center" { return .balanced }
        if clean == "org" || clean == "down" || clean == "tree" || clean == "vertical" { return .org }
        if clean == "right" { return .right }
        return fallback
    }

    private static func parseColorTag(_ raw: String?, fallback: NoteColorTag) -> NoteColorTag {
        let clean = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return NoteColorTag(rawValue: clean) ?? fallback
    }

    private static func parseMindMapNodes(_ rawNodes: [[String: Any]], fallbackTitle: String) -> [MindNode] {
        let palette: [NoteColorTag] = [.purple, .indigo, .teal, .amber, .rose]
        var result: [MindNode] = []
        var counter = 0

        func addTree(_ item: [String: Any], parentID: String) {
            counter += 1
            let rawId = (item["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let nodeId = !rawId.isEmpty ? rawId : (parentID.isEmpty ? "root" : "node-\(counter)")
            let rawText = ((item["text"] as? String) ?? (item["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackText = parentID.isEmpty ? (fallbackTitle.isEmpty ? "核心主题" : fallbackTitle) : "节点 \(counter)"
            let rawNote = (item["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let color = parseColorTag(item["colorTag"] as? String, fallback: palette[(counter - 1) % palette.count])
            let order = (item["order"] as? Int) ?? (item["order"] as? Double).map { Int($0) } ?? result.count
            let collapsed = (item["collapsed"] as? Bool) ?? false
            let noteRefId = (item["noteRefId"] as? String) ?? (item["noteRefID"] as? String)
            let noteRefTitle = item["noteRefTitle"] as? String
            result.append(MindNode(
                id: nodeId,
                parentID: parentID,
                text: rawText.isEmpty ? fallbackText : rawText,
                order: order,
                colorTag: color,
                noteRefID: noteRefId,
                noteRefTitle: noteRefTitle,
                note: (rawNote?.isEmpty == false) ? rawNote : nil,
                collapsed: collapsed
            ))
            if let children = item["children"] as? [[String: Any]] {
                for child in children {
                    addTree(child, parentID: nodeId)
                }
            }
        }

        let hasNested = rawNodes.contains { $0["children"] is [[String: Any]] }
        if hasNested {
            if rawNodes.count == 1, let first = rawNodes.first {
                addTree(first, parentID: "")
            } else {
                result.append(MindNode(
                    id: "root",
                    parentID: "",
                    text: fallbackTitle.isEmpty ? "核心主题" : fallbackTitle,
                    order: 0,
                    colorTag: .purple
                ))
                for item in rawNodes {
                    addTree(item, parentID: "root")
                }
            }
            return result
        }

        for (index, item) in rawNodes.enumerated() {
            let rawId = (item["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawParent = ((item["parentId"] as? String) ?? (item["parentID"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isRoot = index == 0 && rawParent.isEmpty
            let nodeId: String
            let parentID: String
            if isRoot {
                nodeId = rawId.isEmpty ? "root" : rawId
                parentID = ""
            } else {
                counter += 1
                nodeId = rawId.isEmpty ? "node-\(counter)" : rawId
                parentID = rawParent.isEmpty ? "root" : rawParent
            }
            let rawText = ((item["text"] as? String) ?? (item["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackText = parentID.isEmpty ? (fallbackTitle.isEmpty ? "核心主题" : fallbackTitle) : "节点 \(max(1, counter))"
            let rawNote = (item["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let color = parseColorTag(item["colorTag"] as? String, fallback: palette[index % palette.count])
            let order = (item["order"] as? Int) ?? (item["order"] as? Double).map { Int($0) } ?? index
            let collapsed = (item["collapsed"] as? Bool) ?? false
            let noteRefId = (item["noteRefId"] as? String) ?? (item["noteRefID"] as? String)
            let noteRefTitle = item["noteRefTitle"] as? String
            result.append(MindNode(
                id: nodeId,
                parentID: parentID,
                text: rawText.isEmpty ? fallbackText : rawText,
                order: order,
                colorTag: color,
                noteRefID: noteRefId,
                noteRefTitle: noteRefTitle,
                note: (rawNote?.isEmpty == false) ? rawNote : nil,
                collapsed: collapsed
            ))
        }

        if !result.isEmpty && !result.contains(where: { $0.parentID.isEmpty }) {
            result.insert(MindNode(
                id: "root",
                parentID: "",
                text: fallbackTitle.isEmpty ? "核心主题" : fallbackTitle,
                order: 0,
                colorTag: .purple
            ), at: 0)
        }
        return result
    }

    private static func markdownToMindMapNodes(title: String, markdown: String, noteId: String = "", noteTitle: String = "") -> [MindNode] {
        let palette: [NoteColorTag] = [.purple, .indigo, .teal, .amber, .rose]
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let rootText = cleanTitle.isEmpty ? "核心主题" : cleanTitle
        var nodes: [MindNode] = [
            MindNode(
                id: "root",
                parentID: "",
                text: rootText,
                order: 0,
                colorTag: .purple,
                noteRefID: noteId.isEmpty ? nil : noteId,
                noteRefTitle: noteTitle.isEmpty ? nil : noteTitle
            )
        ]

        var lastH1Id = "root"
        var lastH2Id = "root"
        var lastH3Id = "root"
        var orderCounter = 1
        let lines = markdown.components(separatedBy: .newlines)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("```") { continue }
            if trimmed.hasPrefix("# ") {
                let text = String(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces).prefix(32))
                guard !text.isEmpty else { continue }
                let node = MindNode(
                    id: "node-\(orderCounter)",
                    parentID: "root",
                    text: text,
                    order: orderCounter,
                    colorTag: palette[orderCounter % palette.count]
                )
                nodes.append(node)
                lastH1Id = node.id
                lastH2Id = node.id
                lastH3Id = node.id
                orderCounter += 1
            } else if trimmed.hasPrefix("## ") {
                let text = String(String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces).prefix(32))
                guard !text.isEmpty else { continue }
                let node = MindNode(
                    id: "node-\(orderCounter)",
                    parentID: lastH1Id,
                    text: text,
                    order: orderCounter,
                    colorTag: palette[orderCounter % palette.count]
                )
                nodes.append(node)
                lastH2Id = node.id
                lastH3Id = node.id
                orderCounter += 1
            } else if trimmed.hasPrefix("### ") {
                let text = String(String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces).prefix(32))
                guard !text.isEmpty && nodes.count < 48 else { continue }
                let node = MindNode(
                    id: "node-\(orderCounter)",
                    parentID: lastH2Id,
                    text: text,
                    order: orderCounter,
                    colorTag: palette[orderCounter % palette.count]
                )
                nodes.append(node)
                lastH3Id = node.id
                orderCounter += 1
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                var itemText = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if itemText.hasPrefix("[ ] ") || itemText.hasPrefix("[x] ") || itemText.hasPrefix("[X] ") {
                    itemText = String(itemText.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                }
                let finalText = String(itemText.prefix(32))
                guard !finalText.isEmpty && nodes.count < 48 else { continue }
                let node = MindNode(
                    id: "node-\(orderCounter)",
                    parentID: lastH3Id,
                    text: finalText,
                    order: orderCounter,
                    colorTag: palette[orderCounter % palette.count]
                )
                nodes.append(node)
                orderCounter += 1
            }
        }

        if nodes.count == 1 {
            let branches = ["核心要点", "关联知识", "行动清单"]
            for (idx, branch) in branches.enumerated() {
                nodes.append(MindNode(
                    id: "node-\(idx + 1)",
                    parentID: "root",
                    text: branch,
                    order: idx + 1,
                    colorTag: palette[idx % palette.count]
                ))
            }
        }
        return nodes
    }

    private func createMindMap(params: [String: Any], pluginId: String, model: AppModel) throws -> [String: Any] {
        let vaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
        let rawTitle = (params["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var title = rawTitle.isEmpty ? "新建思维导图" : rawTitle
        let layout = Self.parseMindMapLayout((params["layoutKind"] as? String) ?? (params["layout"] as? String), fallback: .right)
        let fromNoteId = (params["fromNoteId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let markdown = params["markdown"] as? String ?? ""
        let rawNodes = params["nodes"] as? [[String: Any]] ?? []

        let nodes: [MindNode]
        if !rawNodes.isEmpty {
            nodes = Self.parseMindMapNodes(rawNodes, fallbackTitle: title)
        } else if !fromNoteId.isEmpty {
            try manager.requireCapability(pluginId: pluginId, capability: PluginCapability.vaultRead.rawValue)
            guard let srcNote = model.note(fromNoteId), srcNote.vaultID == vaultId, !srcNote.isTrashed else {
                throw PluginHostError(PluginErrorCode.notFound, "来源笔记不存在：\(fromNoteId)")
            }
            if rawTitle.isEmpty {
                title = "\(srcNote.displayTitle) · 导图"
            }
            nodes = Self.markdownToMindMapNodes(
                title: rawTitle.isEmpty ? srcNote.displayTitle : rawTitle,
                markdown: srcNote.content,
                noteId: srcNote.id,
                noteTitle: srcNote.displayTitle
            )
        } else if !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            nodes = Self.markdownToMindMapNodes(title: title, markdown: markdown)
        } else {
            nodes = [MindNode(id: "root", parentID: "", text: title, order: 0, colorTag: .purple)]
        }

        let rootID = nodes.first(where: { $0.parentID.isEmpty })?.id ?? nodes.first?.id ?? "root"
        let now = Date()
        let doc = MindMap(
            id: "map-\(UUID().uuidString.lowercased())",
            vaultID: vaultId,
            title: title,
            layout: layout,
            rootNodeID: rootID,
            nodes: nodes,
            favorite: false,
            createdAt: now,
            updatedAt: now,
            trashedAt: nil
        )
        model.maps.insert(doc, at: 0)
        model.saveMap(doc)
        if (params["open"] as? Bool) != false {
            model.openMap(doc.id)
        }
        return Self.mindMapDictionary(doc)
    }

    private func updateMindMap(params: [String: Any], model: AppModel) throws -> [String: Any] {
        let vaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
        let targetId = try requireSafeDocumentId(params["id"] as? String, label: "思维导图 id")
        guard var doc = model.maps.first(where: { $0.id == targetId && $0.vaultID == vaultId && $0.trashedAt == nil }) else {
            throw PluginHostError(PluginErrorCode.notFound, "思维导图不存在：\(targetId)")
        }
        let nextTitle = (params["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !nextTitle.isEmpty {
            doc.title = nextTitle
        }
        let layoutRaw = (params["layoutKind"] as? String) ?? (params["layout"] as? String)
        if let layoutRaw, !layoutRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            doc.layout = Self.parseMindMapLayout(layoutRaw, fallback: doc.layout)
        }
        if let rawNodes = params["nodes"] as? [[String: Any]], !rawNodes.isEmpty {
            doc.nodes = Self.parseMindMapNodes(rawNodes, fallbackTitle: doc.title)
        } else if let md = params["markdown"] as? String, !md.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            doc.nodes = Self.markdownToMindMapNodes(title: doc.title, markdown: md)
        }
        if let rootNode = doc.nodes.first(where: { $0.parentID.isEmpty }) ?? doc.nodes.first {
            doc.rootNodeID = rootNode.id
        }
        doc.updatedAt = Date()
        model.updateMap(doc)
        if (params["open"] as? Bool) == true {
            model.openMap(doc.id)
        }
        return Self.mindMapDictionary(doc)
    }

    private static func mindMapDictionary(_ doc: MindMap) -> [String: Any] {
        let nodeDicts: [[String: Any]] = doc.nodes.map { node in
            var dict: [String: Any] = [
                "id": node.id,
                "parentId": node.parentID,
                "text": node.text,
                "order": node.order,
                "colorTag": node.colorTag.rawValue,
                "collapsed": node.collapsed
            ]
            if let note = node.note { dict["note"] = note }
            if let refId = node.noteRefID { dict["noteRefId"] = refId }
            if let refTitle = node.noteRefTitle { dict["noteRefTitle"] = refTitle }
            return dict
        }
        return [
            "id": doc.id,
            "vaultId": doc.vaultID,
            "title": doc.title,
            "layoutKind": doc.layout.rawValue,
            "rootNodeId": doc.rootNodeID,
            "nodes": nodeDicts,
            "favorite": doc.favorite,
            "createdAt": Int64(doc.createdAt.timeIntervalSince1970 * 1000),
            "updatedAt": Int64(doc.updatedAt.timeIntervalSince1970 * 1000),
            "trashedAt": doc.trashedAt.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
        ]
    }

    // MARK: - Canvas Helpers

    private static func parseCanvasCards(_ rawCards: [[String: Any]]) -> [CanvasCard] {
        let palette: [NoteColorTag] = [.purple, .indigo, .teal, .amber, .rose]
        var cards: [CanvasCard] = []
        for (i, item) in rawCards.enumerated() {
            let rawId = (item["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let cardId = rawId.isEmpty ? "card-\(i + 1)" : rawId
            let title = (item["title"] as? String) ?? "卡片 \(i + 1)"
            let content = (item["content"] as? String) ?? (item["body"] as? String) ?? ""
            let color = parseColorTag(item["colorTag"] as? String, fallback: palette[i % palette.count])
            let x = (item["x"] as? Double) ?? (item["x"] as? Int).map { Double($0) } ?? Double(60 + (i % 3) * 260)
            let y = (item["y"] as? Double) ?? (item["y"] as? Int).map { Double($0) } ?? Double(80 + (i / 3) * 180)
            let noteRefId = (item["noteRefId"] as? String) ?? (item["noteRefID"] as? String)
            let noteRefTitle = item["noteRefTitle"] as? String
            cards.append(CanvasCard(
                id: cardId,
                title: title,
                content: content,
                noteRefID: noteRefId,
                noteRefTitle: noteRefTitle,
                x: x,
                y: y,
                colorTag: color
            ))
        }
        return cards
    }

    private static func parseCanvasEdges(_ rawEdges: [[String: Any]]) -> [CanvasEdge] {
        var edges: [CanvasEdge] = []
        for (i, item) in rawEdges.enumerated() {
            let fromId = ((item["fromId"] as? String)
                ?? (item["fromCardId"] as? String)
                ?? (item["fromID"] as? String)
                ?? (item["from"] as? String)
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let toId = ((item["toId"] as? String)
                ?? (item["toCardId"] as? String)
                ?? (item["toID"] as? String)
                ?? (item["to"] as? String)
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fromId.isEmpty && !toId.isEmpty else { continue }
            let rawId = (item["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let edgeId = rawId.isEmpty ? "edge-\(i + 1)" : rawId
            let label = item["label"] as? String ?? ""
            edges.append(CanvasEdge(id: edgeId, fromID: fromId, toID: toId, label: label))
        }
        return edges
    }

    private func createCanvas(params: [String: Any], model: AppModel) throws -> [String: Any] {
        let vaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
        let rawTitle = (params["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? "新建自由白板" : rawTitle
        let rawCards = params["cards"] as? [[String: Any]] ?? []
        let rawEdges = params["edges"] as? [[String: Any]] ?? []
        let now = Date()
        let board = CanvasBoard(
            id: "canvas-\(UUID().uuidString.lowercased())",
            vaultID: vaultId,
            title: title,
            cards: Self.parseCanvasCards(rawCards),
            edges: Self.parseCanvasEdges(rawEdges),
            createdAt: now,
            updatedAt: now
        )
        model.canvases.insert(board, at: 0)
        model.saveCanvas(board)
        if (params["open"] as? Bool) != false {
            model.openCanvas(board.id)
        }
        return Self.canvasDictionary(board)
    }

    private func updateCanvas(params: [String: Any], model: AppModel) throws -> [String: Any] {
        let vaultId = try resolveActiveVault(params["vaultId"] as? String, model: model)
        let targetId = try requireSafeDocumentId(params["id"] as? String, label: "白板 id")
        guard var board = model.canvases.first(where: { $0.id == targetId && $0.vaultID == vaultId }) else {
            throw PluginHostError(PluginErrorCode.notFound, "白板不存在：\(targetId)")
        }
        let nextTitle = (params["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !nextTitle.isEmpty {
            board.title = nextTitle
        }
        if let rawCards = params["cards"] as? [[String: Any]] {
            board.cards = Self.parseCanvasCards(rawCards)
        }
        if let rawEdges = params["edges"] as? [[String: Any]] {
            board.edges = Self.parseCanvasEdges(rawEdges)
        }
        board.updatedAt = Date()
        model.updateCanvas(board)
        if (params["open"] as? Bool) == true {
            model.openCanvas(board.id)
        }
        return Self.canvasDictionary(board)
    }

    private static func canvasDictionary(_ board: CanvasBoard) -> [String: Any] {
        let cardDicts: [[String: Any]] = board.cards.map { card in
            var dict: [String: Any] = [
                "id": card.id,
                "title": card.title,
                "content": card.content,
                "x": card.x,
                "y": card.y,
                "colorTag": card.colorTag.rawValue
            ]
            if let refId = card.noteRefID { dict["noteRefId"] = refId }
            if let refTitle = card.noteRefTitle { dict["noteRefTitle"] = refTitle }
            return dict
        }
        let edgeDicts: [[String: Any]] = board.edges.map { edge in
            [
                "id": edge.id,
                "fromId": edge.fromID,
                "toId": edge.toID,
                "label": edge.label
            ]
        }
        return [
            "id": board.id,
            "vaultId": board.vaultID,
            "title": board.title,
            "cards": cardDicts,
            "edges": edgeDicts,
            "createdAt": Int64(board.createdAt.timeIntervalSince1970 * 1000),
            "updatedAt": Int64(board.updatedAt.timeIntervalSince1970 * 1000)
        ]
    }

    // MARK: - Settings Helpers

    private static func settingsDictionary(_ settings: SettingsStore) -> [String: Any] {
        let openModeWire: String
        switch settings.workspaceOpenMode {
        case .ask: openModeWire = "ask"
        case .current: openModeWire = "replace"
        case .new: openModeWire = "split"
        }
        return [
            "theme": settings.appearance.rawValue,
            "language": settings.interfaceLanguage,
            "defaultTier": settings.editorDefaultTier.rawValue,
            "vaultViewMode": "list",
            "graphShowTags": false,
            "workspaceOpenMode": openModeWire,
            "appearance": [
                "accent": settings.accentHex,
                "fontSize": Int(settings.editorFontSize.rounded()),
                "quickZoom": settings.quickZoom
            ],
            "editor": [
                "defaultView": settings.editorDefaultView,
                "defaultMode": settings.editorDefaultMode,
                "showTitle": settings.editorShowTitle,
                "limitWidth": settings.limitEditorWidth,
                "viewStatus": settings.editorViewStatus,
                "spellcheck": settings.spellCheck
            ],
            "interface": [
                "tabHeaders": settings.showTabStrip,
                "showRibbon": settings.showRibbon,
                "zoom": Int(settings.interfaceZoom.rounded()),
                "sidebarWidth": Int(settings.sidebarWidth.rounded()),
                "rightSidebarWidth": Int(settings.inspectorWidth.rounded())
            ]
        ]
    }

    private static func resolveAccentHex(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil {
            return trimmed.uppercased()
        }
        let lower = trimmed.lowercased()
        if lower == "purple" || lower.contains("紫") { return "#6C5CE7" }
        if lower == "indigo" || lower.contains("靛") { return "#4F46E5" }
        if lower == "blue" || lower.contains("蓝") { return "#2563EB" }
        if lower == "teal" || lower.contains("青") { return "#0D9488" }
        if lower == "green" || lower.contains("绿") { return "#16A34A" }
        if lower == "amber" || lower == "orange" || lower.contains("橙") || lower.contains("黄") || lower.contains("琥珀") { return "#D97706" }
        if lower == "rose" || lower == "red" || lower == "pink" || lower.contains("红") || lower.contains("粉") || lower.contains("玫瑰") { return "#E11D48" }
        return nil
    }

    private func applySettingsPatch(_ patch: [String: Any], to settings: SettingsStore) throws {
        if let themeRaw = patch["theme"] as? String {
            let trimmed = themeRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let mode = AppearanceMode(rawValue: trimmed) {
                settings.appearance = mode
            }
        }
        if let langRaw = patch["language"] as? String {
            let trimmed = langRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "zh-Hans" || trimmed == "en" {
                settings.interfaceLanguage = trimmed
            }
        }
        if let tierRaw = patch["defaultTier"] as? String {
            let trimmed = tierRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let tier = EditorLevel(rawValue: trimmed) {
                settings.editorDefaultTier = tier
            }
        }
        if let openRaw = patch["workspaceOpenMode"] as? String {
            let trimmed = openRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch trimmed {
            case "ask": settings.workspaceOpenMode = .ask
            case "replace", "current": settings.workspaceOpenMode = .current
            case "split", "new": settings.workspaceOpenMode = .new
            default: break
            }
        }
        if (patch["resetColors"] as? Bool) == true {
            settings.resetAppearance()
        }
        if let accentRaw = patch["accent"] as? String, let hex = Self.resolveAccentHex(accentRaw) {
            settings.accentHex = hex
            if settings.themeMode == .original { settings.themeMode = .preset }
        }
        if let fs = (patch["fontSize"] as? Double) ?? (patch["fontSize"] as? Int).map({ Double($0) }), fs.isFinite {
            settings.editorFontSize = max(10, min(32, fs.rounded()))
        }
        if let qz = patch["quickZoom"] as? Bool {
            settings.quickZoom = qz
        }
        if let viewRaw = patch["editorDefaultView"] as? String {
            let lower = viewRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            settings.editorDefaultView = (lower == "preview" || lower == "read" || lower == "reading") ? "preview" : "edit"
        }
        if let modeRaw = patch["editorDefaultMode"] as? String {
            let lower = modeRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            settings.editorDefaultMode = lower == "source" ? "source" : "live"
        }
        if let showTitle = patch["editorShowTitle"] as? Bool {
            settings.editorShowTitle = showTitle
        }
        if let limitWidth = patch["editorLimitWidth"] as? Bool {
            settings.limitEditorWidth = limitWidth
        }
        if let viewStatus = patch["editorViewStatus"] as? Bool {
            settings.editorViewStatus = viewStatus
        }
        if let spell = patch["editorSpellcheck"] as? Bool {
            settings.spellCheck = spell
        }
        if let tabs = patch["interfaceTabHeaders"] as? Bool {
            settings.showTabStrip = tabs
        }
        if let ribbon = patch["interfaceRibbon"] as? Bool {
            settings.showRibbon = ribbon
        }
        if let zoom = (patch["interfaceZoom"] as? Double) ?? (patch["interfaceZoom"] as? Int).map({ Double($0) }), zoom.isFinite {
            settings.interfaceZoom = max(75, min(150, zoom.rounded()))
        }
        if let sw = (patch["interfaceSidebarWidth"] as? Double) ?? (patch["interfaceSidebarWidth"] as? Int).map({ Double($0) }), sw.isFinite {
            settings.sidebarWidth = max(200, min(480, sw.rounded()))
        }
        if let rw = (patch["interfaceRightSidebarWidth"] as? Double) ?? (patch["interfaceRightSidebarWidth"] as? Int).map({ Double($0) }), rw.isFinite {
            settings.inspectorWidth = max(232, min(560, rw.rounded()))
        }
    }

    // MARK: - Host Command Helpers

    private static let blockedHostCommandIds: Set<String> = [
        "reveal-file",
        "copy-path",
        "export-pdf",
        "export-md",
        "export-md-bundle",
        "backup",
        "import",
        "delete-file"
    ]

    private static let vaultMutatingHostCommandIds: Set<String> = [
        "daily",
        "new",
        "quick",
        "study",
        "map",
        "canvas",
        "convert",
        "duplicate",
        "save",
        "bookmark-file",
        "bookmark-remove"
    ]

    private static func isBlockedHostCommand(_ cmd: LexiCommand) -> Bool {
        if blockedHostCommandIds.contains(cmd.id) { return true }
        if case .plugin(_) = cmd.action { return true }
        return false
    }

    private static func hostCommandListPayload() -> [[String: Any]] {
        CommandCatalog.all
            .filter { !isBlockedHostCommand($0) }
            .map { cmd in
                [
                    "id": cmd.id,
                    "title": cmd.title,
                    "hint": cmd.shortcut,
                    "group": cmd.group
                ]
            }
    }

    private func executeHostCommand(params: [String: Any], pluginId: String, model: AppModel) throws -> [String: Any] {
        let rawId = (params["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawId.isEmpty else {
            throw PluginHostError(PluginErrorCode.invalidArgument, "缺少命令 id")
        }
        guard let matched = CommandCatalog.all.first(where: { $0.id == rawId || $0.title == rawId }) else {
            throw PluginHostError(PluginErrorCode.notFound, "未知宿主命令：\(rawId)")
        }
        guard !Self.isBlockedHostCommand(matched) else {
            throw PluginHostError(PluginErrorCode.permissionDenied, "不允许插件直接调用系统敏感命令：\(matched.id)")
        }
        if Self.vaultMutatingHostCommandIds.contains(matched.id) {
            try manager.requireCapability(pluginId: pluginId, capability: PluginCapability.vaultWrite.rawValue)
        }
        if matched.id == "convert" || matched.id == "duplicate" {
            try manager.requireCapability(pluginId: pluginId, capability: PluginCapability.vaultRead.rawValue)
            try manager.requireCapability(pluginId: pluginId, capability: PluginCapability.editorRead.rawValue)
        }
        if case .editor(let ed) = matched.action {
            let nonMutatingEditor: Set<EditorCommand> = [.reading, .source, .split, .find, .focus, .fold, .unfold]
            if !nonMutatingEditor.contains(ed) {
                try manager.requireCapability(pluginId: pluginId, capability: PluginCapability.editorWrite.rawValue)
            }
        }
        let customTitle = (params["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if matched.id == "new", !customTitle.isEmpty {
            model.createNote(title: customTitle, type: .markdown)
        } else if matched.id == "map", !customTitle.isEmpty {
            model.createMap(title: customTitle)
        } else if matched.id == "canvas", !customTitle.isEmpty {
            model.createCanvas(title: customTitle)
        } else {
            CommandRouter.perform(matched, model: model)
        }
        return ["ok": true, "id": matched.id, "title": matched.title]
    }
}
