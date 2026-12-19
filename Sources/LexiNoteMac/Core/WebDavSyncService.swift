import Foundation
import CryptoKit
import CommonCrypto

// MARK: - Cross-Platform LexiSyncProtocol v1 Wire Cryptography

struct WebDavE2eeMeta: Codable, Equatable {
    var version: Int = 1
    var kdf: String = "PBKDF2-HMAC-SHA256"
    var iterations: Int = 100_000
    var salt: String = ""
    var verifier: String = ""
}

enum WebDavSyncError: LocalizedError {
    case syncFailure(String)
    case invalidUrl(String)
    case insecureHttp
    case missingPassphrase
    case invalidCiphertext(String)
    case wrongPassphrase
    case httpFailure(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidUrl(let msg), .syncFailure(let msg): return msg
        case .insecureHttp: return "公网 WebDAV 地址必须使用 HTTPS 协议（仅本机或局域网允许 HTTP）"
        case .missingPassphrase: return "已开启端到端加密（E2EE），请先设置加密口令"
        case .invalidCiphertext(let msg): return msg
        case .wrongPassphrase: return "端到端加密口令不正确，无法解密远端知识库"
        case .httpFailure(let code, let msg): return "\(msg)（HTTP \(code)）"
        }
    }
}

/// Byte-identical cross-platform E2EE crypto matching HarmonyOS `LexiWebDavCrypto.ets`.
/// Format: PBKDF2-HMAC-SHA256 (100k iterations, 16-byte salt -> 32-byte key) + AES-256-GCM
/// Wire envelope: `LXE1:` + Base64(iv12 || ciphertext || tag16).
enum WebDavCrypto {
    static let envelopePrefix = "LXE1:"
    static let verifierPlaintext = "LEXINOTE-E2EE-V1-OK"
    static let verifierAad = "lexinote-sync-verifier-v1"
    static let manifestAad = "lexinote-sync-manifest-v1"
    static let defaultIterations = 100_000

    static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    static func deriveKey(passphrase: String, salt: Data, iterations: Int = defaultIterations) throws -> SymmetricKey {
        guard !passphrase.isEmpty else { throw WebDavSyncError.missingPassphrase }
        guard salt.count >= 8 else { throw WebDavSyncError.invalidCiphertext("E2EE salt 长度非法") }
        let passwordData = Data(passphrase.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let iter = UInt32(max(10_000, iterations))
        let status: Int32 = passwordData.withUnsafeBytes { pwdPtr in
            salt.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pwdPtr.bindMemory(to: Int8.self).baseAddress,
                    passwordData.count,
                    saltPtr.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    iter,
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw WebDavSyncError.invalidCiphertext("PBKDF2 密钥派生失败")
        }
        return SymmetricKey(data: Data(derived))
    }

    static func encryptText(
        _ plaintext: String,
        key: SymmetricKey,
        aad: String,
        fixedIv: Data? = nil
    ) throws -> String {
        let nonce: AES.GCM.Nonce
        if let fixedIv {
            nonce = try AES.GCM.Nonce(data: fixedIv)
        } else {
            nonce = AES.GCM.Nonce()
        }
        let sealed = try AES.GCM.seal(
            Data(plaintext.utf8),
            using: key,
            nonce: nonce,
            authenticating: Data(aad.utf8)
        )
        guard let combined = sealed.combined else {
            throw WebDavSyncError.invalidCiphertext("AES-GCM 密封输出为空")
        }
        return envelopePrefix + combined.base64EncodedString()
    }

    static func decryptText(_ envelope: String, key: SymmetricKey, aad: String) throws -> String {
        let trimmed = envelope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(envelopePrefix) else {
            throw WebDavSyncError.invalidCiphertext("数据不是合法的 LexiNote E2EE 密文格式")
        }
        let b64 = String(trimmed.dropFirst(envelopePrefix.count))
        guard let combined = Data(base64Encoded: b64), combined.count >= 28 else {
            throw WebDavSyncError.invalidCiphertext("E2EE 密文长度损坏")
        }
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            let plainData = try AES.GCM.open(box, using: key, authenticating: Data(aad.utf8))
            return String(data: plainData, encoding: .utf8) ?? ""
        } catch {
            throw WebDavSyncError.invalidCiphertext("AES-GCM 认证解密失败（口令错误或密文被篡改）")
        }
    }

    static func createE2eeMetadata(passphrase: String) throws -> WebDavE2eeMeta {
        let salt = randomBytes(count: 16)
        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: defaultIterations)
        let verifier = try encryptText(verifierPlaintext, key: key, aad: verifierAad)
        return WebDavE2eeMeta(
            version: 1,
            kdf: "PBKDF2-HMAC-SHA256",
            iterations: defaultIterations,
            salt: salt.base64EncodedString(),
            verifier: verifier
        )
    }

    static func verifyAndDeriveKey(passphrase: String, meta: WebDavE2eeMeta) throws -> SymmetricKey {
        guard meta.version == 1,
              let salt = Data(base64Encoded: meta.salt),
              !meta.verifier.isEmpty else {
            throw WebDavSyncError.invalidCiphertext("远端 E2EE 元数据损坏或版本不受支持")
        }
        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: meta.iterations > 0 ? meta.iterations : defaultIterations)
        do {
            let decrypted = try decryptText(meta.verifier, key: key, aad: verifierAad)
            guard decrypted == verifierPlaintext else { throw WebDavSyncError.wrongPassphrase }
            return key
        } catch {
            throw WebDavSyncError.wrongPassphrase
        }
    }
}

// MARK: - WebDAV HTTP Transport Abstraction

struct WebDavHttpResponse: Sendable {
    let statusCode: Int
    let body: String
}

protocol WebDavHttpTransport: Sendable {
    func send(url: URL, method: String, headers: [String: String], body: String?) async throws -> WebDavHttpResponse
}

final class URLSessionWebDavTransport: NSObject, WebDavHttpTransport, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = URLSessionWebDavTransport()

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Never forward Basic Auth credentials across redirects.
        completionHandler(nil)
    }

    func send(url: URL, method: String, headers: [String: String], body: String?) async throws -> WebDavHttpResponse {
        var req = URLRequest(url: url, timeoutInterval: 40)
        req.httpMethod = method
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let body {
            req.httpBody = Data(body.utf8)
        }
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? ""
        return WebDavHttpResponse(statusCode: code, body: text)
    }
}

// MARK: - Sync Config & Reports

struct WebDavSyncConfig: Codable, Equatable {
    var url: String = ""
    var username: String = ""
    var enabled: Bool = false
    var e2eeEnabled: Bool = false
    var lastSyncAt: Double = 0
    var lastStatus: String = ""
}

struct WebDavTestResult: Equatable {
    var ok: Bool
    var statusCode: Int
    var message: String
}

struct WebDavSyncReport: Equatable {
    var ok: Bool = false
    var uploaded: Int = 0
    var downloaded: Int = 0
    var deletedLocal: Int = 0
    var deletedRemote: Int = 0
    var conflictNoteIDs: [String] = []
    var e2eeActive: Bool = false
    var message: String = ""
    var syncedAt: Date = Date()
}

// MARK: - WebDAV 3-Way Sync Service

@MainActor
final class WebDavSyncService: ObservableObject {
    private static let secretNamespace = "lexinote.webdav"
    private static let passwordSlot = "password"
    private static let passphraseSlot = "e2eePassphrase"
    private static let remoteE2eeFile = "lexinote-sync-e2ee.json"
    private static let remoteManifestPlain = "lexinote-sync-manifest.json"
    private static let remoteManifestEnc = "lexinote-sync-manifest.enc"

    private struct ManifestEntry: Codable {
        var kind: String
        var id: String
        var title: String
        var folder: String
        var blobName: String
        var sha256: String
        var updatedAt: Double
        var deleted: Bool
    }

    private struct SyncManifest: Codable {
        var version: Int = 1
        var updatedAt: Double = 0
        var device: String = "macos"
        var entries: [String: ManifestEntry] = [:]
    }

    private struct BaselineEntry: Codable {
        var sha256: String
        var updatedAt: Double
        var deleted: Bool
        var localId: String = ""
    }

    private struct LocalSnapshot {
        var syncKey: String
        var kind: String
        var id: String
        var title: String
        var folder: String
        var blobName: String
        var payloadJson: String
        var sha256: String
        var updatedAtMs: Double
    }

    @Published var config: WebDavSyncConfig = WebDavSyncConfig()
    @Published var isSyncing: Bool = false
    @Published var lastReport: WebDavSyncReport?

    private let storage: PluginStorage
    private let transport: WebDavHttpTransport
    private let ephemeral: Bool
    private var memoryBaselines: [String: [String: BaselineEntry]] = [:]

    init(storage: PluginStorage, transport: WebDavHttpTransport = URLSessionWebDavTransport.shared, ephemeral: Bool = false) {
        self.storage = storage
        self.transport = transport
        self.ephemeral = ephemeral
        self.config = loadConfigFromDisk()
    }

    var hasPassword: Bool {
        !storage.loadAiSecret(pluginId: Self.secretNamespace, profileId: Self.passwordSlot).isEmpty
    }

    var hasPassphrase: Bool {
        !storage.loadAiSecret(pluginId: Self.secretNamespace, profileId: Self.passphraseSlot).isEmpty
    }

    static func isPrivateOrLoopbackHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h == "127.0.0.1" || h == "::1" || h == "[::1]" { return true }
        let parts = h.components(separatedBy: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0).map(String.init) == $0 }),
              let second = Int(parts[1]) else { return false }
        return parts[0] == "10" || (parts[0] == "192" && second == 168)
            || (parts[0] == "172" && (16...31).contains(second))
    }

    static func normalizeUrl(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WebDavSyncError.invalidUrl("请填写 WebDAV 目录地址")
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              let host = url.host, !host.isEmpty else {
            throw WebDavSyncError.invalidUrl("WebDAV 地址格式无效，请使用完整的 https:// 或局域网 http:// URL")
        }
        if scheme == "http" && !isPrivateOrLoopbackHost(host) {
            throw WebDavSyncError.insecureHttp
        }
        return trimmed.hasSuffix("/") ? trimmed : "\(trimmed)/"
    }

    private var configFileURL: URL {
        storage.rootURL.appendingPathComponent("webdav-sync-config.json")
    }

    private func baselineFileURL(vaultID: String, baseUrl: String) -> URL {
        let key = "\(PluginStorage.safeKey(vaultID))-\(WebDavCrypto.sha256Hex(baseUrl).prefix(16))"
        return storage.rootURL.appendingPathComponent("webdav-baseline-\(key).json")
    }

    private func loadConfigFromDisk() -> WebDavSyncConfig {
        guard !ephemeral,
              let data = try? Data(contentsOf: configFileURL),
              let decoded = try? JSONDecoder().decode(WebDavSyncConfig.self, from: data) else {
            return WebDavSyncConfig()
        }
        return decoded
    }

    private func persistConfig(_ next: WebDavSyncConfig) {
        self.config = next
        guard !ephemeral else { return }
        try? FileManager.default.createDirectory(at: storage.rootURL, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(next) {
            try? data.write(to: configFileURL, options: .atomic)
        }
    }

    func saveConfig(
        url: String,
        username: String,
        password: String?,
        e2eeEnabled: Bool,
        passphrase: String?,
        enabled: Bool = true
    ) throws {
        let cleanUrl = url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : try Self.normalizeUrl(url)
        var next = self.config
        next.url = cleanUrl
        next.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        next.enabled = enabled && !cleanUrl.isEmpty
        next.e2eeEnabled = e2eeEnabled
        let changedAccount = next.url != config.url || next.username != config.username
        if changedAccount && !cleanUrl.isEmpty && hasPassword && password == nil {
            throw WebDavSyncError.syncFailure("WebDAV 地址或用户名已更改，请重新输入应用密码")
        }
        if changedAccount || password != nil {
            try storage.saveAiSecret(pluginId: Self.secretNamespace, profileId: Self.passwordSlot, secret: password ?? "")
        }
        if changedAccount || passphrase != nil {
            try storage.saveAiSecret(pluginId: Self.secretNamespace, profileId: Self.passphraseSlot, secret: passphrase ?? "")
        }
        persistConfig(next)
    }

    private func authHeaders(username: String, password: String, contentType: String? = nil) -> [String: String] {
        var headers: [String: String] = ["User-Agent": "LexiNote-macOS/2.1"]
        if !username.isEmpty || !password.isEmpty {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            headers["Authorization"] = "Basic \(token)"
        }
        if let contentType {
            headers["Content-Type"] = contentType
        }
        return headers
    }

    func testConnection(url rawUrl: String, username: String, passwordOverride: String? = nil) async -> WebDavTestResult {
        do {
            let baseUrl = try Self.normalizeUrl(rawUrl)
            guard let target = URL(string: baseUrl) else {
                return WebDavTestResult(ok: false, statusCode: 0, message: "无效的 WebDAV 地址")
            }
            if passwordOverride?.isEmpty != false && hasPassword &&
                (baseUrl != config.url || username.trimmingCharacters(in: .whitespacesAndNewlines) != config.username) {
                throw WebDavSyncError.syncFailure("WebDAV 地址或用户名已更改，请重新输入应用密码")
            }
            let pwd = (passwordOverride?.isEmpty == false)
                ? passwordOverride!
                : storage.loadAiSecret(pluginId: Self.secretNamespace, profileId: Self.passwordSlot)
            let headers = authHeaders(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: pwd)
            var resp = try await transport.send(url: target, method: "OPTIONS", headers: headers, body: nil)
            if resp.statusCode == 405 || resp.statusCode == 501,
               let fallbackUrl = URL(string: "\(baseUrl)\(Self.remoteManifestPlain)") {
                resp = try await transport.send(url: fallbackUrl, method: "GET", headers: headers, body: nil)
            }
            if (200..<300).contains(resp.statusCode) || resp.statusCode == 404 {
                return WebDavTestResult(ok: true, statusCode: resp.statusCode, message: "连接成功（HTTP \(resp.statusCode)）")
            }
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return WebDavTestResult(ok: false, statusCode: resp.statusCode, message: "认证失败（HTTP \(resp.statusCode)），请检查账号或应用密码")
            }
            return WebDavTestResult(ok: false, statusCode: resp.statusCode, message: "服务器返回 HTTP \(resp.statusCode)")
        } catch {
            return WebDavTestResult(ok: false, statusCode: 0, message: error.localizedDescription)
        }
    }

    private func loadBaseline(vaultID: String, baseUrl: String) -> [String: BaselineEntry] {
        let memKey = "\(vaultID)::\(baseUrl)"
        if ephemeral { return memoryBaselines[memKey] ?? [:] }
        let url = baselineFileURL(vaultID: vaultID, baseUrl: baseUrl)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: BaselineEntry].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveBaseline(_ map: [String: BaselineEntry], vaultID: String, baseUrl: String) {
        let memKey = "\(vaultID)::\(baseUrl)"
        if ephemeral {
            memoryBaselines[memKey] = map
            return
        }
        let url = baselineFileURL(vaultID: vaultID, baseUrl: baseUrl)
        try? FileManager.default.createDirectory(at: storage.rootURL, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func safeBlobName(_ syncKey: String) -> String {
        let safe = syncKey.map { ch -> Character in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "_" || ch == "-") ? ch : "_"
        }
        return "lexinote-blob-\(String(safe.prefix(80))).dat"
    }

    private static func itemAad(_ syncKey: String) -> String {
        "lexinote-sync-v1:\(syncKey)"
    }

    private static func canonicalJson(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private func collectLocalSnapshots(library: LibraryStore, vaultID: String, baseline: [String: BaselineEntry]) -> [String: LocalSnapshot] {
        var map: [String: LocalSnapshot] = [:]
        var keyByLocalId: [String: String] = [:]
        for (k, entry) in baseline where !entry.localId.isEmpty {
            keyByLocalId[String(k.prefix(while: { $0 != ":" })) + ":" + entry.localId] = k
        }
        for note in library.notes where note.vaultID == vaultID && !note.isTrashed {
            let syncKey = keyByLocalId["note:" + note.id] ?? "note:\(note.id)"
            let remoteId = syncKey.hasPrefix("note:") ? String(syncKey.dropFirst(5)) : note.id
            let folder = note.notebook == "笔记" ? "" : note.notebook
            let updatedMs = floor(note.updatedAt.timeIntervalSince1970 * 1000.0)
            let payloadDict: [String: Any] = [
                "kind": "note",
                "id": remoteId,
                "title": note.title,
                "folder": folder,
                "tags": note.tags,
                "content": note.content,
                "updatedAt": updatedMs
            ]
            let hashable: [String: Any] = [
                "kind": "note",
                "title": note.title,
                "folder": folder,
                "tags": note.tags.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) },
                "content": note.content
            ]
            map[syncKey] = LocalSnapshot(
                syncKey: syncKey,
                kind: "note",
                id: note.id,
                title: note.title,
                folder: folder,
                blobName: Self.safeBlobName(syncKey),
                payloadJson: Self.canonicalJson(payloadDict),
                sha256: WebDavCrypto.sha256Hex(Self.canonicalJson(hashable)),
                updatedAtMs: updatedMs
            )
        }
        for doc in library.maps where doc.vaultID == vaultID && doc.trashedAt == nil {
            let syncKey = keyByLocalId["mindmap:" + doc.id] ?? "mindmap:\(doc.id)"
            let remoteId = syncKey.hasPrefix("mindmap:") ? String(syncKey.dropFirst(8)) : doc.id
            let updatedMs = floor(doc.updatedAt.timeIntervalSince1970 * 1000.0)
            let rawNodes: [[String: Any]] = doc.nodes.map { n in
                var d: [String: Any] = [
                    "id": n.id,
                    "parentId": n.parentID,
                    "text": n.text,
                    "order": n.order,
                    "colorTag": n.colorTag.rawValue,
                    "collapsed": n.collapsed
                ]
                if let noteText = n.note { d["note"] = noteText }
                if let ref = n.noteRefID { d["noteRefId"] = ref }
                if let refTitle = n.noteRefTitle { d["noteRefTitle"] = refTitle }
                return d
            }
            let payloadDict: [String: Any] = [
                "kind": "mindmap",
                "id": remoteId,
                "title": doc.title,
                "folder": "",
                "layoutKind": doc.layout.rawValue,
                "rootNodeId": doc.rootNodeID,
                "nodes": rawNodes,
                "updatedAt": updatedMs
            ]
            let hashable: [String: Any] = [
                "kind": "mindmap",
                "title": doc.title,
                "layoutKind": doc.layout.rawValue,
                "nodes": rawNodes
            ]
            map[syncKey] = LocalSnapshot(
                syncKey: syncKey,
                kind: "mindmap",
                id: doc.id,
                title: doc.title,
                folder: "",
                blobName: Self.safeBlobName(syncKey),
                payloadJson: Self.canonicalJson(payloadDict),
                sha256: WebDavCrypto.sha256Hex(Self.canonicalJson(hashable)),
                updatedAtMs: updatedMs
            )
        }
        for board in library.canvases where board.vaultID == vaultID {
            let syncKey = keyByLocalId["canvas:" + board.id] ?? "canvas:\(board.id)"
            let remoteId = syncKey.hasPrefix("canvas:") ? String(syncKey.dropFirst(7)) : board.id
            let updatedMs = floor(board.updatedAt.timeIntervalSince1970 * 1000.0)
            let rawCards: [[String: Any]] = board.cards.map { c in
                var d: [String: Any] = [
                    "id": c.id, "title": c.title, "content": c.content,
                    "x": c.x, "y": c.y, "colorTag": c.colorTag.rawValue
                ]
                if let ref = c.noteRefID { d["noteRefId"] = ref }
                if let refTitle = c.noteRefTitle { d["noteRefTitle"] = refTitle }
                return d
            }
            let rawEdges: [[String: Any]] = board.edges.map { e in
                ["id": e.id, "fromId": e.fromID, "toId": e.toID, "label": e.label]
            }
            let payloadDict: [String: Any] = [
                "kind": "canvas",
                "id": remoteId,
                "title": board.title,
                "folder": "",
                "cards": rawCards,
                "edges": rawEdges,
                "updatedAt": updatedMs
            ]
            let hashable: [String: Any] = [
                "kind": "canvas",
                "title": board.title,
                "cards": rawCards,
                "edges": rawEdges
            ]
            map[syncKey] = LocalSnapshot(
                syncKey: syncKey,
                kind: "canvas",
                id: board.id,
                title: board.title,
                folder: "",
                blobName: Self.safeBlobName(syncKey),
                payloadJson: Self.canonicalJson(payloadDict),
                sha256: WebDavCrypto.sha256Hex(Self.canonicalJson(hashable)),
                updatedAtMs: updatedMs
            )
        }
        return map
    }

    @discardableResult
    private func applyRemoteNotePayload(
        library: LibraryStore,
        vaultID: String,
        obj: [String: Any],
        asConflictForLocalID: String?,
        preferredLocalId: String
    ) throws -> String {
        let remoteId = (obj["id"] as? String) ?? ""
        let title = (obj["title"] as? String) ?? "未命名"
        let rawFolder = (obj["folder"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let notebook = rawFolder.isEmpty ? "笔记" : rawFolder
        let content = (obj["content"] as? String) ?? ""
        let tags = (obj["tags"] as? [String]) ?? []
        let updatedMs = (obj["updatedAt"] as? Double) ?? (Date().timeIntervalSince1970 * 1000.0)
        let updatedAt = Date(timeIntervalSince1970: updatedMs > 1e11 ? updatedMs / 1000.0 : updatedMs)

        if let localConflictID = asConflictForLocalID,
           let localNote = library.notes.first(where: { $0.id == localConflictID && $0.vaultID == vaultID }) {
            // Surface directly in macOS visual conflict resolution UI!
            library.registerExternalConflict(
                noteID: localNote.id,
                sourceLabel: "WebDAV 同步冲突",
                theirsTitle: title,
                theirsContent: content,
                theirsTags: tags,
                theirsNotebook: notebook
            )
            return localNote.id
        }

        let targetId = !preferredLocalId.isEmpty ? preferredLocalId : remoteId
        if let idx = library.notes.firstIndex(where: { $0.id == targetId && $0.vaultID == vaultID }) {
            var updated = library.notes[idx]
            updated.title = title
            updated.content = content
            updated.tags = tags
            updated.notebook = notebook
            updated.trashedAt = nil
            updated.updatedAt = updatedAt
            guard library.pendingConflicts[targetId] == nil,
                  case .saved(let saved) = library.persistWithOutcome(updated, fallbackNotebook: notebook) else {
                throw WebDavSyncError.syncFailure("无法安全保存「\(title)」，请检查冲突和写入权限")
            }
            library.notes[idx] = saved
            return library.notes[idx].id
        }

        let idOccupiedElsewhere = library.notes.contains(where: { $0.id == remoteId && $0.vaultID != vaultID })
        let finalId = (!remoteId.isEmpty && !idOccupiedElsewhere) ? remoteId : "note-\(UUID().uuidString.lowercased())"
        let created = Note(
            id: finalId,
            vaultID: vaultID,
            notebook: notebook,
            title: title,
            content: content,
            tags: tags,
            createdAt: updatedAt,
            updatedAt: updatedAt
        )
        guard case .saved(let saved) = library.persistWithOutcome(created, fallbackNotebook: notebook) else {
            throw WebDavSyncError.syncFailure("无法保存「\(title)」")
        }
        library.notes.append(saved)
        return created.id
    }

    private func applyVisualPayload(_ obj: [String: Any], kind: String, remoteID: String,
                                    preferredID: String?, vaultID: String, library: LibraryStore) throws -> String {
        let invalid = WebDavSyncError.syncFailure("导图或白板格式无效，已停止同步")
        let data = try JSONSerialization.data(withJSONObject: obj)
        let target = preferredID.flatMap { $0.isEmpty ? nil : $0 } ?? remoteID
        if kind == "mindmap" {
            var doc = try JSONDecoder().decode(MindMap.self, from: data)
            guard let nodes = obj["nodes"] as? [[String: Any]], nodes.count == doc.nodes.count,
                  doc.nodes.contains(where: { $0.id == doc.rootNodeID }),
                  Set(doc.nodes.map(\.id)).count == nodes.count else { throw invalid }
            let old = library.maps.first { $0.id == target }
            doc.id = old != nil && old?.vaultID != vaultID ? "map-\(UUID().uuidString)" : target
            doc.vaultID = vaultID
            doc.trashedAt = nil
            if let old, old.vaultID == vaultID { doc.favorite = old.favorite; doc.createdAt = old.createdAt }
            guard library.saveMap(doc) else { throw WebDavSyncError.syncFailure("导图保存失败") }
            if let i = library.maps.firstIndex(where: { $0.id == doc.id }) { library.maps[i] = doc }
            else { library.maps.append(doc) }
            return doc.id
        }
        var board = try JSONDecoder().decode(CanvasBoard.self, from: data)
        guard kind == "canvas", let cards = obj["cards"] as? [[String: Any]],
              let edges = obj["edges"] as? [[String: Any]], cards.count == board.cards.count,
              edges.count == board.edges.count, Set(board.cards.map(\.id)).count == cards.count,
              Set(board.edges.map(\.id)).count == edges.count else { throw invalid }
        let old = library.canvases.first { $0.id == target }
        board.id = old != nil && old?.vaultID != vaultID ? "canvas-\(UUID().uuidString)" : target
        board.vaultID = vaultID
        if let old, old.vaultID == vaultID { board.createdAt = old.createdAt }
        guard library.saveCanvas(board) else { throw WebDavSyncError.syncFailure("白板保存失败") }
        if let i = library.canvases.firstIndex(where: { $0.id == board.id }) { library.canvases[i] = board }
        else { library.canvases.append(board) }
        return board.id
    }

    private static func payload(_ raw: String, key: String, kind: String) throws -> [String: Any] {
        guard let obj = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              obj["kind"] as? String == kind, let id = obj["id"] as? String, key == "\(kind):\(id)",
              obj["title"] is String, kind != "note" || (obj["content"] is String && obj["tags"] is [String])
        else { throw WebDavSyncError.syncFailure("远端内容与清单不符，已停止同步") }
        return obj
    }

    func syncVault(
        library: LibraryStore,
        vaultID: String,
        passwordOverride: String? = nil,
        passphraseOverride: String? = nil
    ) async -> WebDavSyncReport {
        guard !isSyncing else { return WebDavSyncReport(message: "同步正在进行") }
        isSyncing = true
        defer { isSyncing = false }

        var report = WebDavSyncReport()
        let now = Date()
        let nowMs = floor(now.timeIntervalSince1970 * 1000.0)

        do {
            let baseUrl = try Self.normalizeUrl(config.url)
            let password = (passwordOverride?.isEmpty == false)
                ? passwordOverride!
                : storage.loadAiSecret(pluginId: Self.secretNamespace, profileId: Self.passwordSlot)
            let auth = authHeaders(username: config.username, password: password)
            let authJson = authHeaders(username: config.username, password: password, contentType: "application/json; charset=utf-8")
            let authCipher = authHeaders(username: config.username, password: password, contentType: "text/plain; charset=utf-8")

            let scope = "\(baseUrl)\n\(config.username)\n\(config.e2eeEnabled)"
            let baseline = loadBaseline(vaultID: vaultID, baseUrl: scope)
            // Blobs share a directory. Refuse mixed modes even on a device without a baseline.
            let other = config.e2eeEnabled ? Self.remoteManifestPlain : Self.remoteManifestEnc
            guard let otherURL = URL(string: baseUrl + other) else { throw WebDavSyncError.invalidUrl("清单地址无效") }
            let alternate = try await transport.send(url: otherURL, method: "GET", headers: auth, body: nil)
            guard alternate.statusCode == 404 else {
                throw WebDavSyncError.httpFailure(alternate.statusCode, "无法确认同步目录的加密模式，请使用原模式或新的空目录")
            }
            // 1. E2EE initialization & passphrase verification.
            var e2eeKey: SymmetricKey? = nil
            if config.e2eeEnabled {
                let passphrase = (passphraseOverride?.isEmpty == false)
                    ? passphraseOverride!
                    : storage.loadAiSecret(pluginId: Self.secretNamespace, profileId: Self.passphraseSlot)
                guard !passphrase.isEmpty else { throw WebDavSyncError.missingPassphrase }
                guard let metaUrl = URL(string: "\(baseUrl)\(Self.remoteE2eeFile)") else {
                    throw WebDavSyncError.invalidUrl("无效的 E2EE 元数据地址")
                }
                let metaRes = try await transport.send(url: metaUrl, method: "GET", headers: auth, body: nil)
                if metaRes.statusCode == 404 {
                    guard baseline.isEmpty, let encryptedURL = URL(string: baseUrl + Self.remoteManifestEnc),
                          try await transport.send(url: encryptedURL, method: "GET", headers: auth, body: nil).statusCode == 404
                    else { throw WebDavSyncError.syncFailure("远端加密元数据缺失，已停止同步") }
                    let freshMeta = try WebDavCrypto.createE2eeMetadata(passphrase: passphrase)
                    let encoded = try JSONEncoder().encode(freshMeta)
                    let bodyStr = String(data: encoded, encoding: .utf8) ?? "{}"
                    let putMeta = try await transport.send(url: metaUrl, method: "PUT", headers: authJson, body: bodyStr)
                    guard (200..<300).contains(putMeta.statusCode) else {
                        throw WebDavSyncError.httpFailure(putMeta.statusCode, "上传 E2EE 元数据失败")
                    }
                    e2eeKey = try WebDavCrypto.verifyAndDeriveKey(passphrase: passphrase, meta: freshMeta)
                } else if (200..<300).contains(metaRes.statusCode) {
                    let parsed = try JSONDecoder().decode(WebDavE2eeMeta.self, from: Data(metaRes.body.utf8))
                    e2eeKey = try WebDavCrypto.verifyAndDeriveKey(passphrase: passphrase, meta: parsed)
                } else {
                    throw WebDavSyncError.httpFailure(metaRes.statusCode, "读取远端 E2EE 元数据失败")
                }
                report.e2eeActive = true
            }

            // 2. Fetch remote manifest.
            let manifestFile = e2eeKey != nil ? Self.remoteManifestEnc : Self.remoteManifestPlain
            guard let manifestUrl = URL(string: "\(baseUrl)\(manifestFile)") else {
                throw WebDavSyncError.invalidUrl("无效的清单地址")
            }
            let manifestRes = try await transport.send(url: manifestUrl, method: "GET", headers: auth, body: nil)
            var remoteManifest = SyncManifest()
            if (200..<300).contains(manifestRes.statusCode), !manifestRes.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let rawJson: String
                if let key = e2eeKey {
                    rawJson = try WebDavCrypto.decryptText(manifestRes.body, key: key, aad: WebDavCrypto.manifestAad)
                } else {
                    rawJson = manifestRes.body
                }
                remoteManifest = try JSONDecoder().decode(SyncManifest.self, from: Data(rawJson.utf8))
                guard remoteManifest.version == 1 else { throw WebDavSyncError.syncFailure("不支持的清单版本") }
                for (key, entry) in remoteManifest.entries {
                    let id = String(key.dropFirst(entry.kind.count + 1))
                    guard ["note", "canvas", "mindmap"].contains(entry.kind), key.hasPrefix(entry.kind + ":"),
                          !id.isEmpty, !id.contains("/"), !id.contains("\\"),
                          entry.blobName == Self.safeBlobName(key),
                          entry.deleted ? entry.sha256.isEmpty : entry.sha256.count == 64
                    else { throw WebDavSyncError.syncFailure("远端清单条目无效，已停止同步") }
                }
            } else if manifestRes.statusCode != 404 {
                throw WebDavSyncError.httpFailure(manifestRes.statusCode, "读取远端同步清单失败")
            }

            // 3. 3-way reconciliation.
            guard !baseline.contains(where: { !$0.value.deleted && remoteManifest.entries[$0.key] == nil }) else {
                throw WebDavSyncError.syncFailure("远端清单缺失或不完整，已保留本地数据")
            }
            let localMap = collectLocalSnapshots(library: library, vaultID: vaultID, baseline: baseline)
            let allKeys = Set(localMap.keys).union(remoteManifest.entries.keys).union(baseline.keys).sorted()

            var nextBaseline: [String: BaselineEntry] = [:]
            var remoteDirty = false
            var resolvedIDs: [String] = []

            for syncKey in allKeys {
                let local = localMap[syncKey]
                let remote = remoteManifest.entries[syncKey]
                let base = baseline[syncKey]

                let localHash = local?.sha256 ?? ""
                let remoteHash = (remote != nil && remote!.deleted == false) ? remote!.sha256 : ""
                let baseHash = (base != nil && base!.deleted == false) ? base!.sha256 : ""

                let revision = WebDavCrypto.sha256Hex("\(scope)\n\(vaultID)\n\(syncKey)\n\(remoteHash)")
                let keepMine = local.map { library.resolvedExternalRevisions[$0.id] == revision } ?? false
                if let local, keepMine { resolvedIDs.append(local.id) }
                let localChanged = localHash != baseHash || keepMine
                let remoteChanged = remoteHash != baseHash && !keepMine

                if !localChanged && !remoteChanged {
                    if let base { nextBaseline[syncKey] = base }
                    continue
                }

                if localHash == remoteHash {
                    nextBaseline[syncKey] = BaselineEntry(
                        sha256: localHash,
                        updatedAt: nowMs,
                        deleted: localHash.isEmpty,
                        localId: local?.id ?? base?.localId ?? ""
                    )
                    continue
                }

                // Case A: Local changed only -> push
                if localChanged && !remoteChanged {
                    if let local {
                        let wireBody: String
                        if let key = e2eeKey {
                            wireBody = try WebDavCrypto.encryptText(local.payloadJson, key: key, aad: Self.itemAad(syncKey))
                        } else {
                            wireBody = local.payloadJson
                        }
                        guard let blobUrl = URL(string: "\(baseUrl)\(local.blobName)") else { continue }
                        let putRes = try await transport.send(
                            url: blobUrl,
                            method: "PUT",
                            headers: e2eeKey != nil ? authCipher : authJson,
                            body: wireBody
                        )
                        guard (200..<300).contains(putRes.statusCode) else {
                            throw WebDavSyncError.httpFailure(putRes.statusCode, "上传「\(local.title)」失败")
                        }
                        remoteManifest.entries[syncKey] = ManifestEntry(
                            kind: local.kind,
                            id: String(syncKey.dropFirst(local.kind.count + 1)),
                            title: local.title,
                            folder: local.folder,
                            blobName: local.blobName,
                            sha256: local.sha256,
                            updatedAt: local.updatedAtMs,
                            deleted: false
                        )
                        remoteDirty = true
                        report.uploaded += 1
                        nextBaseline[syncKey] = BaselineEntry(sha256: local.sha256, updatedAt: nowMs, deleted: false, localId: local.id)
                    } else if var existingRemote = remote, !existingRemote.deleted {
                        if let blobUrl = URL(string: "\(baseUrl)\(existingRemote.blobName)") {
                            let deletion = try await transport.send(url: blobUrl, method: "DELETE", headers: auth, body: nil)
                            guard (200..<300).contains(deletion.statusCode) || deletion.statusCode == 404 else {
                                throw WebDavSyncError.httpFailure(deletion.statusCode, "远端删除失败")
                            }
                        }
                        existingRemote.deleted = true
                        existingRemote.sha256 = ""
                        existingRemote.updatedAt = nowMs
                        remoteManifest.entries[syncKey] = existingRemote
                        remoteDirty = true
                        report.deletedRemote += 1
                        nextBaseline[syncKey] = BaselineEntry(sha256: "", updatedAt: nowMs, deleted: true, localId: "")
                    }
                    continue
                }

                // Case B: Remote changed only -> pull
                if !localChanged && remoteChanged {
                    if let remote, !remote.deleted {
                        let blobName = remote.blobName.isEmpty ? Self.safeBlobName(syncKey) : remote.blobName
                        guard let blobUrl = URL(string: "\(baseUrl)\(blobName)") else { continue }
                        let getRes = try await transport.send(url: blobUrl, method: "GET", headers: auth, body: nil)
                        guard (200..<300).contains(getRes.statusCode) else {
                            throw WebDavSyncError.httpFailure(getRes.statusCode, "下载「\(remote.title)」失败")
                        }
                        let plainJson: String
                        if let key = e2eeKey {
                            plainJson = try WebDavCrypto.decryptText(getRes.body, key: key, aad: Self.itemAad(syncKey))
                        } else {
                            plainJson = getRes.body
                        }
                        let obj = try Self.payload(plainJson, key: syncKey, kind: remote.kind)
                        let appliedId: String
                        if remote.kind == "note" {
                            if let local {
                                guard let current = library.notes.first(where: { $0.id == local.id && $0.vaultID == vaultID }),
                                      !current.isTrashed, !library.hasDirtyNote(local.id),
                                      floor(current.updatedAt.timeIntervalSince1970 * 1000) == local.updatedAtMs else {
                                    throw WebDavSyncError.syncFailure("下载期间笔记发生变化，请重新同步")
                                }
                            }
                            appliedId = try applyRemoteNotePayload(library: library, vaultID: vaultID, obj: obj,
                                                                  asConflictForLocalID: nil, preferredLocalId: base?.localId ?? "")
                        } else {
                            appliedId = try applyVisualPayload(obj, kind: remote.kind,
                                remoteID: String(syncKey.dropFirst(remote.kind.count + 1)),
                                preferredID: base?.localId, vaultID: vaultID, library: library)
                        }
                        report.downloaded += 1
                        nextBaseline[syncKey] = BaselineEntry(sha256: remote.sha256, updatedAt: nowMs, deleted: false, localId: appliedId)
                    } else if remote?.deleted == true, let local {
                        if local.kind == "note", let idx = library.notes.firstIndex(where: { $0.id == local.id && $0.vaultID == vaultID }) {
                            var item = library.notes[idx]
                            item.trashedAt = now
                            guard floor(item.updatedAt.timeIntervalSince1970 * 1000) == local.updatedAtMs,
                                  !library.hasDirtyNote(item.id), library.pendingConflicts[item.id] == nil,
                                  case .saved(let saved) = library.persistWithOutcome(item, fallbackNotebook: item.notebook) else {
                                throw WebDavSyncError.syncFailure("无法安全移入回收站")
                            }
                            library.notes[idx] = saved
                        } else if local.kind == "mindmap", let idx = library.maps.firstIndex(where: { $0.id == local.id && $0.vaultID == vaultID }) {
                            var item = library.maps[idx]
                            item.trashedAt = now
                            guard library.saveMap(item) else { throw WebDavSyncError.syncFailure("导图移入回收站失败") }
                            library.maps[idx] = item
                        } else {
                            throw WebDavSyncError.syncFailure("远端已删除「\(local.title)」，已保留本地副本，请手动确认")
                        }
                        report.deletedLocal += 1
                        nextBaseline[syncKey] = BaselineEntry(sha256: "", updatedAt: nowMs, deleted: true, localId: local.id)
                    }
                    continue
                }

                // Case C: Both local and remote changed -> push to macOS visual conflict queue!
                if let remote, !remote.deleted, let local, local.kind == "note" {
                    let blobName = remote.blobName.isEmpty ? Self.safeBlobName(syncKey) : remote.blobName
                    if let blobUrl = URL(string: "\(baseUrl)\(blobName)") {
                        let getRes = try await transport.send(url: blobUrl, method: "GET", headers: auth, body: nil)
                        if (200..<300).contains(getRes.statusCode) {
                            let plainJson = try e2eeKey.map {
                                try WebDavCrypto.decryptText(getRes.body, key: $0, aad: Self.itemAad(syncKey))
                            } ?? getRes.body
                            let obj = try Self.payload(plainJson, key: syncKey, kind: remote.kind)
                            if let pending = library.pendingConflicts[local.id], pending.externalRevision == nil {
                                throw WebDavSyncError.syncFailure("请先处理已有的本地编辑冲突")
                            }
                            if library.pendingConflicts[local.id]?.externalRevision != revision {
                                _ = try applyRemoteNotePayload(
                                    library: library,
                                    vaultID: vaultID,
                                    obj: obj,
                                    asConflictForLocalID: local.id,
                                    preferredLocalId: local.id
                                )
                                library.pendingConflicts[local.id]?.externalRevision = revision
                            }
                            report.conflictNoteIDs.append(local.id)
                        } else {
                            throw WebDavSyncError.httpFailure(getRes.statusCode, "读取冲突版本失败")
                        }
                    }
                } else {
                    throw WebDavSyncError.syncFailure("本地与远端修改冲突，已保留双方版本，请手动确认")
                }
                if let base { nextBaseline[syncKey] = base }
            }

            // 4. Upload manifest if modified.
            if remoteDirty || manifestRes.statusCode == 404 {
                remoteManifest.updatedAt = nowMs
                remoteManifest.device = "macos"
                let encoded = try JSONEncoder().encode(remoteManifest)
                let plainManifest = String(data: encoded, encoding: .utf8) ?? "{}"
                let wireManifest: String
                if let key = e2eeKey {
                    wireManifest = try WebDavCrypto.encryptText(plainManifest, key: key, aad: WebDavCrypto.manifestAad)
                } else {
                    wireManifest = plainManifest
                }
                let putManifest = try await transport.send(
                    url: manifestUrl,
                    method: "PUT",
                    headers: e2eeKey != nil ? authCipher : authJson,
                    body: wireManifest
                )
                guard (200..<300).contains(putManifest.statusCode) else {
                    throw WebDavSyncError.httpFailure(putManifest.statusCode, "保存远端同步清单失败")
                }
            }

            saveBaseline(nextBaseline, vaultID: vaultID, baseUrl: scope)
            for id in resolvedIDs { library.resolvedExternalRevisions.removeValue(forKey: id) }
            report.ok = true
            report.syncedAt = now
            var parts = ["上传 \(report.uploaded)", "下载 \(report.downloaded)"]
            if report.deletedLocal + report.deletedRemote > 0 {
                parts.append("删除 \(report.deletedLocal + report.deletedRemote)")
            }
            if !report.conflictNoteIDs.isEmpty {
                parts.append("待处理冲突 \(report.conflictNoteIDs.count)")
            }
            report.message = "\(report.e2eeActive ? "E2EE 加密" : "明文")同步完成：\(parts.joined(separator: " · "))"
            var updatedCfg = config
            updatedCfg.lastSyncAt = nowMs
            updatedCfg.lastStatus = report.message
            persistConfig(updatedCfg)
            lastReport = report
            return report
        } catch {
            report.ok = false
            report.syncedAt = now
            report.message = error.localizedDescription
            var updatedCfg = config
            updatedCfg.lastSyncAt = nowMs
            updatedCfg.lastStatus = "失败：\(report.message)"
            persistConfig(updatedCfg)
            lastReport = report
            return report
        }
    }
}
