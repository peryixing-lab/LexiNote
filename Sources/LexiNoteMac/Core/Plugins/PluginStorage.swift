import Foundation
import CryptoKit
import Security

final class PluginStorage {
    private struct CredentialDocument: Codable {
        var version: Int = 1
        var records: [String: String] = [:]
    }

    private struct EncryptedCredentialEnvelope: Codable {
        var version: Int = 2
        var cipher: String = "aes-256-gcm"
        var keySource: String = "local-keyfile"
        var sealed: String = ""
    }

    private(set) var rootURL: URL
    private let ephemeral: Bool
    private let useKeychain: Bool
    private let credentialLock = NSLock()
    private var cachedMasterKey: (key: SymmetricKey, source: String)?
    private var memorySecrets: [String: [String: String]] = [:]
    private var memoryRegistry: [PluginRecord] = []
    private var memoryEnabled: [String: [String]] = [:]
    private var memoryPermissions: [String: [String: PluginPermissionGrant]] = [:]
    private var memoryPluginData: [String: [String: [String: String]]] = [:]
    private var memoryFiles: [String: [String: Data]] = [:]

    init(storageRoot: URL, ephemeral: Bool = false, useKeychain: Bool? = nil) {
        self.rootURL = storageRoot.appendingPathComponent(".plugins", isDirectory: true)
        self.ephemeral = ephemeral
        if let explicit = useKeychain {
            self.useKeychain = explicit
        } else {
            let envDisabled = ProcessInfo.processInfo.environment["LEXINOTE_DISABLE_KEYCHAIN"] == "1"
            let selfTestMode = ProcessInfo.processInfo.arguments.contains("--selftest") ||
                ProcessInfo.processInfo.arguments.contains("--snapshot")
            self.useKeychain = !ephemeral && !envDisabled && !selfTestMode
        }
        if !ephemeral {
            try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        }
    }

    func updateRoot(storageRoot: URL) {
        guard !ephemeral else { return }
        self.rootURL = storageRoot.appendingPathComponent(".plugins", isDirectory: true)
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    static func safeKey(_ value: String) -> String {
        value.map { ch in
            ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "." ? ch : "_"
        }.reduce(into: "") { $0.append($1) }
    }

    private func workspaceDir(_ workspaceID: String) -> URL {
        rootURL.appendingPathComponent("workspaces", isDirectory: true)
            .appendingPathComponent(Self.safeKey(workspaceID), isDirectory: true)
    }

    private var registryURL: URL {
        rootURL.appendingPathComponent("registry.json")
    }

    func pluginFolder(pluginId: String) -> URL {
        rootURL.appendingPathComponent("files", isDirectory: true)
            .appendingPathComponent(Self.safeKey(pluginId), isDirectory: true)
    }

    // MARK: - Registry

    func loadRegistry() -> [PluginRecord] {
        if ephemeral { return memoryRegistry }
        guard let data = try? Data(contentsOf: registryURL),
              let records = try? JSONDecoder().decode([PluginRecord].self, from: data) else {
            return []
        }
        return records.sorted { $0.manifest.name < $1.manifest.name }
    }

    func saveRegistry(_ records: [PluginRecord]) {
        if ephemeral {
            memoryRegistry = records
            return
        }
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(records) {
            try? data.write(to: registryURL, options: .atomic)
        }
    }

    // MARK: - Extracted Bundle Files

    func installFiles(pluginId: String, entries: [ZipExtractedEntry]) throws {
        if ephemeral {
            var map: [String: Data] = [:]
            for entry in entries { map[entry.relativePath] = entry.data }
            memoryFiles[pluginId] = map
            return
        }
        let fm = FileManager.default
        let staging = rootURL.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        let target = pluginFolder(pluginId: pluginId)
        defer { try? fm.removeItem(at: staging) }

        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for entry in entries {
                let dest = staging.appendingPathComponent(entry.relativePath)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try entry.data.write(to: dest, options: .atomic)
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.moveItem(at: staging, to: target)
        } catch {
            throw PluginHostError(PluginErrorCode.io, "写入插件文件失败：\(error.localizedDescription)")
        }
    }

    func removeFiles(pluginId: String) {
        if ephemeral {
            memoryFiles.removeValue(forKey: pluginId)
            return
        }
        try? FileManager.default.removeItem(at: pluginFolder(pluginId: pluginId))
    }

    func readPluginFile(pluginId: String, relativePath: String) -> Data? {
        guard let clean = PluginZip.sanitizeRelativePath(relativePath) else { return nil }
        if ephemeral {
            return memoryFiles[pluginId]?[clean]
        }
        let url = pluginFolder(pluginId: pluginId).appendingPathComponent(clean)
        return try? Data(contentsOf: url)
    }

    // MARK: - Per-Workspace Enablement

    func loadEnabledPlugins(workspaceID: String) -> [String] {
        if ephemeral { return memoryEnabled[workspaceID] ?? [] }
        let url = workspaceDir(workspaceID).appendingPathComponent("enabled.json")
        guard let data = try? Data(contentsOf: url),
              let ids = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return ids
    }

    func saveEnabledPlugins(workspaceID: String, ids: [String]) {
        if ephemeral {
            memoryEnabled[workspaceID] = ids
            return
        }
        let dir = workspaceDir(workspaceID)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Array(Set(ids)).sorted()) {
            try? data.write(to: dir.appendingPathComponent("enabled.json"), options: .atomic)
        }
    }

    // MARK: - Per-Workspace Permissions (Deny-by-default)

    func loadPermissionGrant(workspaceID: String, pluginId: String) -> PluginPermissionGrant {
        if ephemeral {
            return memoryPermissions[workspaceID]?[pluginId] ?? PluginPermissionGrant()
        }
        let url = workspaceDir(workspaceID)
            .appendingPathComponent("permissions", isDirectory: true)
            .appendingPathComponent("\(Self.safeKey(pluginId)).json")
        guard let data = try? Data(contentsOf: url),
              let grant = try? JSONDecoder().decode(PluginPermissionGrant.self, from: data) else {
            return PluginPermissionGrant()
        }
        return grant
    }

    func savePermissionGrant(workspaceID: String, pluginId: String, grant: PluginPermissionGrant) {
        if ephemeral {
            var ws = memoryPermissions[workspaceID] ?? [:]
            ws[pluginId] = grant
            memoryPermissions[workspaceID] = ws
            return
        }
        let dir = workspaceDir(workspaceID).appendingPathComponent("permissions", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(Self.safeKey(pluginId)).json")
        if let data = try? JSONEncoder().encode(grant) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func clearWorkspaceStateForPlugin(pluginId: String) {
        if ephemeral {
            for ws in memoryEnabled.keys {
                memoryEnabled[ws]?.removeAll { $0 == pluginId }
                memoryPermissions[ws]?.removeValue(forKey: pluginId)
                memoryPluginData[ws]?.removeValue(forKey: pluginId)
            }
            return
        }
        let wsRoot = rootURL.appendingPathComponent("workspaces", isDirectory: true)
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: wsRoot, includingPropertiesForKeys: nil) else { return }
        for dir in dirs {
            let wsId = dir.lastPathComponent
            var enabled = loadEnabledPlugins(workspaceID: wsId)
            if enabled.contains(pluginId) {
                enabled.removeAll { $0 == pluginId }
                saveEnabledPlugins(workspaceID: wsId, ids: enabled)
            }
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("permissions").appendingPathComponent("\(Self.safeKey(pluginId)).json"))
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("data").appendingPathComponent("\(Self.safeKey(pluginId)).json"))
        }
    }

    func clearWorkspaceTrustForPlugin(pluginId: String) {
        if ephemeral {
            for ws in Array(memoryEnabled.keys) {
                memoryEnabled[ws]?.removeAll { $0 == pluginId }
            }
            for ws in Array(memoryPermissions.keys) {
                memoryPermissions[ws]?.removeValue(forKey: pluginId)
            }
            return
        }
        let wsRoot = rootURL.appendingPathComponent("workspaces", isDirectory: true)
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: wsRoot, includingPropertiesForKeys: nil) else { return }
        for dir in dirs {
            let wsId = dir.lastPathComponent
            var enabled = loadEnabledPlugins(workspaceID: wsId)
            if enabled.contains(pluginId) {
                enabled.removeAll { $0 == pluginId }
                saveEnabledPlugins(workspaceID: wsId, ids: enabled)
            }
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("permissions").appendingPathComponent("\(Self.safeKey(pluginId)).json"))
        }
    }

    // MARK: - Per-Workspace Isolated Key-Value Data

    func loadPluginDataMap(workspaceID: String, pluginId: String) -> [String: String] {
        if ephemeral {
            return memoryPluginData[workspaceID]?[pluginId] ?? [:]
        }
        let url = workspaceDir(workspaceID)
            .appendingPathComponent("data", isDirectory: true)
            .appendingPathComponent("\(Self.safeKey(pluginId)).json")
        guard let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return map
    }

    func savePluginDataMap(workspaceID: String, pluginId: String, map: [String: String]) throws {
        guard map.count <= PluginLimits.maxStorageKeys else {
            throw PluginHostError(PluginErrorCode.quotaExceeded, "插件存储键数量超过 \(PluginLimits.maxStorageKeys) 上限")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try encoder.encode(map)
        guard encoded.count <= PluginLimits.maxStorageBytes else {
            throw PluginHostError(PluginErrorCode.quotaExceeded, "插件存储空间超过 5 MB 上限")
        }
        if ephemeral {
            var ws = memoryPluginData[workspaceID] ?? [:]
            ws[pluginId] = map
            memoryPluginData[workspaceID] = ws
            return
        }
        let dir = workspaceDir(workspaceID).appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try encoded.write(to: dir.appendingPathComponent("\(Self.safeKey(pluginId)).json"), options: .atomic)
    }

    func loadPluginDataJsonString(workspaceID: String, pluginId: String) -> String {
        let map = loadPluginDataMap(workspaceID: workspaceID, pluginId: pluginId)
        if let encoded = try? JSONEncoder().encode(map),
           let str = String(data: encoded, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    // MARK: - Plugin AI Bindings & Owner-Only Credential Files (DeepSeek-Harness Model)

    private var aiDir: URL {
        rootURL.appendingPathComponent("ai", isDirectory: true)
    }

    func credentialsFileURL(pluginId: String) -> URL {
        aiDir.appendingPathComponent("\(Self.safeKey(pluginId)).credentials.json")
    }

    func bindingFileURL(pluginId: String) -> URL {
        aiDir.appendingPathComponent("\(Self.safeKey(pluginId)).binding.json")
    }

    func loadAiBindingRaw(pluginId: String) -> String? {
        guard !ephemeral else { return nil }
        return try? String(contentsOf: bindingFileURL(pluginId: pluginId), encoding: .utf8)
    }

    func saveAiBindingRaw(pluginId: String, json: String) throws {
        guard !ephemeral else { return }
        try ensurePrivateAiDir()
        try atomicWritePrivateFile(Data(json.utf8), to: bindingFileURL(pluginId: pluginId), mode: 0o600)
    }

    /// Resolves a credential from host private storage (`0600` AES-256-GCM sealed file; Keychain-wrapped master key when enabled).
    func resolveStoredSecret(pluginId: String, profileId: String) throws -> String {
        guard !pluginId.isEmpty, !profileId.isEmpty else { return "" }
        credentialLock.lock()
        defer { credentialLock.unlock() }

        if ephemeral {
            return memorySecrets[pluginId]?[profileId] ?? ""
        }

        let credURL = credentialsFileURL(pluginId: pluginId)
        if FileManager.default.fileExists(atPath: credURL.path) {
            let (doc, needsMigration) = try readCredentialDocumentLocked(url: credURL)
            if needsMigration {
                try? writeEncryptedCredentialDocumentLocked(doc, to: credURL)
            }
            return doc.records[profileId] ?? ""
        }

        // Compatibility: fall back to legacy `.secrets.json` if present
        let legacyURL = aiDir.appendingPathComponent("\(Self.safeKey(pluginId)).secrets.json")
        if FileManager.default.fileExists(atPath: legacyURL.path),
           let data = try? Data(contentsOf: legacyURL),
           let legacyMap = try? JSONDecoder().decode([String: String].self, from: data) {
            return legacyMap[profileId] ?? ""
        }
        return ""
    }

    func loadAiSecret(pluginId: String, profileId: String) -> String {
        (try? resolveStoredSecret(pluginId: pluginId, profileId: profileId)) ?? ""
    }

    func saveAiSecret(pluginId: String, profileId: String, secret: String) throws {
        guard !pluginId.isEmpty, !profileId.isEmpty else { return }
        credentialLock.lock()
        defer { credentialLock.unlock() }

        if ephemeral {
            var map = memorySecrets[pluginId] ?? [:]
            if secret.isEmpty {
                map.removeValue(forKey: profileId)
            } else {
                map[profileId] = secret
            }
            if map.isEmpty {
                memorySecrets.removeValue(forKey: pluginId)
            } else {
                memorySecrets[pluginId] = map
            }
            return
        }

        try ensurePrivateAiDir()
        let credURL = credentialsFileURL(pluginId: pluginId)
        var (doc, _) = try readCredentialDocumentLocked(url: credURL)
        // Absorb legacy flat `.secrets.json` if transitioning from 2.0.1
        let legacyURL = aiDir.appendingPathComponent("\(Self.safeKey(pluginId)).secrets.json")
        if FileManager.default.fileExists(atPath: legacyURL.path),
           let legacyData = try? Data(contentsOf: legacyURL),
           let legacyMap = try? JSONDecoder().decode([String: String].self, from: legacyData) {
            for (k, v) in legacyMap where !v.isEmpty && doc.records[k] == nil {
                doc.records[k] = v
            }
        }

        if secret.isEmpty {
            doc.records.removeValue(forKey: profileId)
        } else {
            doc.records[profileId] = secret
        }
        try writeEncryptedCredentialDocumentLocked(doc, to: credURL)
        if FileManager.default.fileExists(atPath: legacyURL.path) {
            try? FileManager.default.removeItem(at: legacyURL)
        }
    }

    func clearAiConfig(pluginId: String) {
        credentialLock.lock()
        defer { credentialLock.unlock() }
        memorySecrets.removeValue(forKey: pluginId)
        guard !ephemeral else { return }
        try? FileManager.default.removeItem(at: bindingFileURL(pluginId: pluginId))
        try? FileManager.default.removeItem(at: credentialsFileURL(pluginId: pluginId))
        try? FileManager.default.removeItem(at: aiDir.appendingPathComponent("\(Self.safeKey(pluginId)).secrets.json"))
    }

    func clearTestSecrets() {
        credentialLock.lock()
        memorySecrets.removeAll()
        credentialLock.unlock()
    }

    private func ensurePrivateAiDir() throws {
        try FileManager.default.createDirectory(at: aiDir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: aiDir.path)
    }

    private func assertOwnerOnlyPermissions(url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        if let perm = (attrs[.posixPermissions] as? NSNumber)?.uint16Value, (perm & 0o077) != 0 {
            throw PluginHostError(
                PluginErrorCode.io,
                "凭据文件 \(url.lastPathComponent) 权限过于宽松（允许同组或其他用户访问），请执行 chmod 600"
            )
        }
    }

    private var localMasterKeyURL: URL {
        aiDir.appendingPathComponent(".master.key")
    }

    private func keychainAccountIdentifier() -> String {
        let digest = SHA256.hash(data: Data(rootURL.standardizedFileURL.path.utf8))
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "vault-master-v2-\(hex)"
    }

    private func loadKeychainMasterKeyData() -> Data? {
        guard useKeychain else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.lovexjy.lexinote.credential-key",
            kSecAttrAccount as String: keychainAccountIdentifier(),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else {
            return nil
        }
        return data
    }

    private func saveKeychainMasterKeyData(_ keyData: Data) -> Bool {
        guard useKeychain, keyData.count == 32 else { return false }
        let account = keychainAccountIdentifier()
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.lovexjy.lexinote.credential-key",
            kSecAttrAccount as String: account
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: keyData] as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = keyData
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        return addStatus == errSecSuccess
    }

    private func resolveMasterKeyLocked(createIfMissing: Bool) throws -> (key: SymmetricKey, source: String) {
        if let cached = cachedMasterKey {
            return cached
        }
        if let kcData = loadKeychainMasterKeyData() {
            let entry = (SymmetricKey(data: kcData), "keychain")
            cachedMasterKey = entry
            return entry
        }
        if FileManager.default.fileExists(atPath: localMasterKeyURL.path) {
            try assertOwnerOnlyPermissions(url: localMasterKeyURL)
            let rawText = try String(contentsOf: localMasterKeyURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let keyData = Data(base64Encoded: rawText), keyData.count == 32 {
                if saveKeychainMasterKeyData(keyData) {
                    try? FileManager.default.removeItem(at: localMasterKeyURL)
                    let entry = (SymmetricKey(data: keyData), "keychain")
                    cachedMasterKey = entry
                    return entry
                }
                let entry = (SymmetricKey(data: keyData), "local-keyfile")
                cachedMasterKey = entry
                return entry
            }
        }
        guard createIfMissing else {
            throw PluginHostError(PluginErrorCode.io, "无法定位加密主密钥")
        }
        let newKey = SymmetricKey(size: .bits256)
        let keyData = newKey.withUnsafeBytes { Data($0) }
        if saveKeychainMasterKeyData(keyData) {
            let entry = (newKey, "keychain")
            cachedMasterKey = entry
            return entry
        }
        try ensurePrivateAiDir()
        let b64 = Data(keyData.base64EncodedString().utf8)
        try atomicWritePrivateFile(b64, to: localMasterKeyURL, mode: 0o600)
        let entry = (newKey, "local-keyfile")
        cachedMasterKey = entry
        return entry
    }

    private func writeEncryptedCredentialDocumentLocked(_ doc: CredentialDocument, to url: URL) throws {
        let (masterKey, keySource) = try resolveMasterKeyLocked(createIfMissing: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let plaintext = try encoder.encode(doc)
        let sealedBox = try AES.GCM.seal(plaintext, using: masterKey)
        guard let combined = sealedBox.combined else {
            throw PluginHostError(PluginErrorCode.io, "无法封装加密凭据")
        }
        let envelope = EncryptedCredentialEnvelope(
            version: 2,
            cipher: "aes-256-gcm",
            keySource: keySource,
            sealed: combined.base64EncodedString()
        )
        let outEncoder = JSONEncoder()
        outEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let payload = try outEncoder.encode(envelope)
        try atomicWritePrivateFile(payload, to: url, mode: 0o600)
    }

    private func readCredentialDocumentLocked(url: URL) throws -> (doc: CredentialDocument, needsMigration: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (CredentialDocument(), false)
        }
        try assertOwnerOnlyPermissions(url: url)
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { return (CredentialDocument(), false) }
        if let envelope = try? JSONDecoder().decode(EncryptedCredentialEnvelope.self, from: data),
           envelope.version == 2,
           envelope.cipher == "aes-256-gcm",
           !envelope.sealed.isEmpty {
            guard let combined = Data(base64Encoded: envelope.sealed) else {
                throw PluginHostError(PluginErrorCode.io, "加密凭据格式损坏：\(url.lastPathComponent)")
            }
            let (masterKey, _) = try resolveMasterKeyLocked(createIfMissing: false)
            do {
                let box = try AES.GCM.SealedBox(combined: combined)
                let decrypted = try AES.GCM.open(box, using: masterKey)
                let doc = try JSONDecoder().decode(CredentialDocument.self, from: decrypted)
                return (doc, false)
            } catch {
                throw PluginHostError(PluginErrorCode.io, "凭据解密失败：\(url.lastPathComponent)")
            }
        }
        if let doc = try? JSONDecoder().decode(CredentialDocument.self, from: data) {
            return (doc, true)
        }
        throw PluginHostError(PluginErrorCode.io, "凭据文件损坏：\(url.lastPathComponent)")
    }

    private func atomicWritePrivateFile(_ data: Data, to url: URL, mode: mode_t) throws {
        let dir = url.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = open(tempURL.path, O_WRONLY | O_CREAT | O_TRUNC, mode)
        guard fd >= 0 else {
            throw PluginHostError(PluginErrorCode.io, "无法创建凭据临时文件")
        }
        let written: Bool = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var remaining = data.count
            var offset = 0
            while remaining > 0 {
                let n = Darwin.write(fd, base.advanced(by: offset), remaining)
                if n <= 0 { return false }
                offset += n
                remaining -= n
            }
            return true
        }
        _ = fchmod(fd, mode)
        close(fd)
        guard written else {
            try? FileManager.default.removeItem(at: tempURL)
            throw PluginHostError(PluginErrorCode.io, "写入凭据文件失败")
        }
        guard Darwin.rename(tempURL.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: tempURL)
            throw PluginHostError(PluginErrorCode.io, "原子替换凭据文件失败")
        }
    }
}
