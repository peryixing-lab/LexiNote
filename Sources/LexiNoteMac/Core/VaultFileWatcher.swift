import Foundation
import CoreServices

/// Recursive macOS FSEvents directory watcher for local and external vault folders.
///
/// Uses `kFSEventStreamCreateFlagIgnoreSelf` plus a short per-path self-write suppression
/// window so LexiNote's own atomic saves never trigger reload loops, while edits from
/// iCloud Drive, Syncthing, Git, or other Markdown editors surface within ~300ms.
final class VaultFileWatcher {
    private let queue = DispatchQueue(label: "com.lovexjy.lexinote.vault-watcher", qos: .utility)
    private var streamRef: FSEventStreamRef?
    private var watchedFolders: [(vaultID: String, pathPrefix: String)] = []
    private var suppressedUntil: [String: Date] = [:]
    private var pendingVaultIDs: Set<String> = []
    private var debounceWorkItem: DispatchWorkItem?
    private let debounceInterval: TimeInterval
    private let ignoreSelf: Bool
    private let onVaultChanged: (String) -> Void

    init(debounceInterval: TimeInterval = 0.30,
         ignoreSelf: Bool = true,
         onVaultChanged: @escaping (String) -> Void) {
        self.debounceInterval = debounceInterval
        self.ignoreSelf = ignoreSelf
        self.onVaultChanged = onVaultChanged
    }

    deinit {
        stop()
    }

    func suppress(url: URL, duration: TimeInterval = 1.25) {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        let expiry = Date().addingTimeInterval(duration)
        queue.async { [weak self] in
            self?.suppressedUntil[resolved] = expiry
        }
    }

    func watch(vaultFolders: [String: URL]) {
        let normalized: [(vaultID: String, pathPrefix: String)] = vaultFolders.compactMap { vaultID, url in
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            guard FileManager.default.fileExists(atPath: resolved.path) else { return nil }
            let prefix = resolved.path.hasSuffix("/") ? resolved.path : resolved.path + "/"
            return (vaultID, prefix)
        }.sorted { $0.pathPrefix.count > $1.pathPrefix.count }

        queue.async { [weak self] in
            self?.restartStreamLocked(folders: normalized)
        }
    }

    func stop() {
        queue.sync {
            stopStreamLocked()
        }
    }

    private func stopStreamLocked() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        pendingVaultIDs.removeAll()
        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
    }

    private func restartStreamLocked(folders: [(vaultID: String, pathPrefix: String)]) {
        stopStreamLocked()
        watchedFolders = folders
        let rawPaths = Array(Set(folders.map { String($0.pathPrefix.dropLast()) })).sorted()
        guard !rawPaths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        var flags: FSEventStreamCreateFlags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer
        )
        if ignoreSelf {
            flags |= FSEventStreamCreateFlags(kFSEventStreamCreateFlagIgnoreSelf)
        }

        let callback: FSEventStreamCallback = { _, clientInfo, numEvents, eventPathsPointer, _, _ in
            guard let clientInfo else { return }
            let watcher = Unmanaged<VaultFileWatcher>.fromOpaque(clientInfo).takeUnretainedValue()
            guard let cfPaths = unsafeBitCast(eventPathsPointer, to: NSArray.self) as? [String],
                  numEvents > 0 else { return }
            watcher.handleEventsLocked(paths: cfPaths)
        }

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            rawPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.20,
            flags
        ) else {
            return
        }
        streamRef = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    private func handleEventsLocked(paths: [String]) {
        let now = Date()
        suppressedUntil = suppressedUntil.filter { $0.value > now }

        var matchedVaults: Set<String> = []
        for rawPath in paths {
            let stdPath = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL.path
            if let expiry = suppressedUntil[stdPath], expiry > now {
                continue
            }
            guard isRelevantPath(stdPath) else { continue }
            for entry in watchedFolders {
                if stdPath.hasPrefix(entry.pathPrefix) || (stdPath + "/") == entry.pathPrefix {
                    matchedVaults.insert(entry.vaultID)
                    break
                }
            }
        }
        guard !matchedVaults.isEmpty else { return }
        pendingVaultIDs.formUnion(matchedVaults)
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let ids = Array(self.pendingVaultIDs)
            self.pendingVaultIDs.removeAll()
            for id in ids {
                DispatchQueue.main.async { [weak self] in
                    self?.onVaultChanged(id)
                }
            }
        }
        debounceWorkItem = work
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }

    private func isRelevantPath(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        for comp in components {
            if comp.hasPrefix(".") {
                return false
            }
        }
        let lower = path.lowercased()
        if lower.hasSuffix(".md") || lower.hasSuffix(".mindmap.json") || lower.hasSuffix(".canvas.json") {
            return true
        }
        // Directory create/rename/remove events carry no extension.
        let last = URL(fileURLWithPath: path).lastPathComponent
        return !last.contains(".")
    }
}
