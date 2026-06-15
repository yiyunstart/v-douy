import Foundation

/// 播放相关持久化：Hint、Session、manifest 索引。
final class PlaybackCacheStore {
    static let shared = PlaybackCacheStore()

    private let manifest = PlaybackCacheManifestDatabase.shared
    private let queue = DispatchQueue(label: "com.localdouyin.playback-cache", qos: .utility)
    private var sessionCache = PlaybackSession.empty
    private var sessionLoaded = false
    private var sessionSaveWorkItem: DispatchWorkItem?
    private var lastPersistedAccess: [String: Date] = [:]

    private init() {
        try? FileManager.default.createDirectory(at: PlaybackCachePaths.hintsDirectory(), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: PlaybackCachePaths.proxiesDirectory(), withIntermediateDirectories: true)
    }

    var session: PlaybackSession {
        queue.sync {
            loadSessionIfNeeded()
            return sessionCache
        }
    }

    func restoreSessionAnchorID() -> String? {
        let saved = session
        guard saved.lastFocusItemID != nil else { return nil }
        return saved.lastFocusItemID
    }

    func scheduleSessionSave(focusItemID: String?, scope: String = PlaybackSession.defaultScope) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sessionSaveWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.persistSession(focusItemID: focusItemID, scope: scope)
            }
            self.sessionSaveWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    func hint(for mediaItemID: String) -> PlaybackHint? {
        queue.sync {
            guard let row = manifest.row(mediaItemID: mediaItemID) else { return nil }
            let url = PlaybackCachePaths.hintURL(for: mediaItemID)
            guard let data = try? Data(contentsOf: url),
                  var hint = try? JSONDecoder().decode(PlaybackHint.self, from: data) else {
                return nil
            }
            guard hint.fingerprint == row.fingerprint else { return nil }
            return hint
        }
    }

    func upsertHint(_ hint: PlaybackHint, item: MediaItem) {
        queue.async { [weak self] in
            guard let self,
                  let data = try? JSONEncoder().encode(hint) else { return }
            let url = PlaybackCachePaths.hintURL(for: hint.mediaItemID)
            try? data.write(to: url, options: .atomic)

            let hasAudio = AudioAnalysisCache.shared.load(mediaItemID: item.id, item: item) != nil
            let hasProxy = MediaProxyCache.shared.hasProxy(for: item)
            manifest.upsert(
                PlaybackCacheManifestRow(
                    mediaItemID: hint.mediaItemID,
                    fingerprint: hint.fingerprint,
                    hasThumbnail: ThumbnailDiskCache.shared.hasAnyThumbnail(for: item.id),
                    hasAudioAnalysis: hasAudio,
                    hasProxy: hasProxy,
                    lastAccess: hint.lastAccess,
                    playCount: hint.playCount,
                    priorityScore: hint.priorityScore
                )
            )
        }
    }

    func recordPlay(for item: MediaItem, displayMetadata: VideoDisplayMetadata) {
        let now = Date()
        queue.async { [weak self] in
            guard let self else { return }
            if let last = self.lastPersistedAccess[item.id], now.timeIntervalSince(last) < 30 {
                return
            }
            self.lastPersistedAccess[item.id] = now

            let fingerprint = MediaFingerprint.from(item)
            let existing = self.readHintUnsafe(for: item.id)
            let playCount = (existing?.playCount ?? 0) + 1
            let unplayed = !PlayHistoryStore.shared.hasPlayed(id: item.id)
            let highlightStart = existing?.highlightStart ?? Self.highlightStart(for: item)
            let hint = PlaybackHint(
                mediaItemID: item.id,
                fingerprint: fingerprint,
                displayMetadata: displayMetadata,
                highlightStart: highlightStart,
                highlightStrategy: HighlightExcerptPreferences.selectionStrategy.rawValue,
                lastAccess: now,
                playCount: playCount,
                priorityScore: PlaybackHint.priorityScore(
                    playCount: playCount,
                    unplayed: unplayed,
                    lastAccess: now
                )
            )
            self.writeHintUnsafe(hint, item: item)
        }
    }

    func refreshHighlightStart(for item: MediaItem, displayMetadata: VideoDisplayMetadata) {
        queue.async { [weak self] in
            guard let self else { return }
            let fingerprint = MediaFingerprint.from(item)
            var hint = self.readHintUnsafe(for: item.id) ?? PlaybackHint(
                mediaItemID: item.id,
                fingerprint: fingerprint,
                displayMetadata: displayMetadata,
                highlightStart: nil,
                highlightStrategy: HighlightExcerptPreferences.selectionStrategy.rawValue,
                lastAccess: Date(),
                playCount: 0,
                priorityScore: 0
            )
            hint.displayMetadata = displayMetadata
            hint.highlightStart = Self.highlightStart(for: item)
            hint.highlightStrategy = HighlightExcerptPreferences.selectionStrategy.rawValue
            self.writeHintUnsafe(hint, item: item)
        }
    }

    func reconcile(items: [MediaItem]) {
        let validIDs = Set(items.map(\.id))
        manifest.prune(validIDs: validIDs)

        for item in items {
            let fingerprint = MediaFingerprint.from(item)
            guard let row = manifest.row(mediaItemID: item.id), row.fingerprint != fingerprint else { continue }
            removeArtifacts(for: item.id)
        }

        ThumbnailDiskCache.shared.prune(validMediaItemIDs: validIDs)
        MediaProxyCache.shared.prune(validIDs: validIDs, items: items)
    }

    func remove(mediaItemID: String) {
        queue.async { [weak self] in
            self?.removeArtifacts(for: mediaItemID)
        }
    }

    func topPriorityItemIDs(limit: Int) -> [String] {
        manifest.topPriority(limit: limit)
    }

    func byteSizeSummary() -> (hints: Int64, proxies: Int64) {
        queue.sync {
            (
                hints: directoryByteSize(PlaybackCachePaths.hintsDirectory()),
                proxies: directoryByteSize(PlaybackCachePaths.proxiesDirectory())
            )
        }
    }

    func clear(includeProxies: Bool) {
        queue.async {
            try? FileManager.default.removeItem(at: PlaybackCachePaths.hintsDirectory())
            try? FileManager.default.createDirectory(at: PlaybackCachePaths.hintsDirectory(), withIntermediateDirectories: true)
            if includeProxies {
                MediaProxyCache.shared.clearAll()
            }
            try? FileManager.default.removeItem(at: PlaybackCachePaths.sessionURL())
            PlaybackCacheManifestDatabase.shared.clear()
        }
    }

    // MARK: - Private

    private func loadSessionIfNeeded() {
        guard !sessionLoaded else { return }
        sessionLoaded = true
        let url = PlaybackCachePaths.sessionURL()
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(PlaybackSession.self, from: data) {
            sessionCache = decoded
        }
    }

    private func persistSession(focusItemID: String?, scope: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.sessionCache = PlaybackSession(
                lastFocusItemID: focusItemID,
                scope: scope,
                savedAt: Date()
            )
            self.sessionLoaded = true
            if let data = try? JSONEncoder().encode(self.sessionCache) {
                try? data.write(to: PlaybackCachePaths.sessionURL(), options: .atomic)
            }
        }
    }

    private func readHintUnsafe(for mediaItemID: String) -> PlaybackHint? {
        let url = PlaybackCachePaths.hintURL(for: mediaItemID)
        guard let data = try? Data(contentsOf: url),
              let hint = try? JSONDecoder().decode(PlaybackHint.self, from: data) else {
            return nil
        }
        return hint
    }

    private func writeHintUnsafe(_ hint: PlaybackHint, item: MediaItem) {
        guard let data = try? JSONEncoder().encode(hint) else { return }
        let url = PlaybackCachePaths.hintURL(for: hint.mediaItemID)
        try? data.write(to: url, options: .atomic)

        let hasAudio = AudioAnalysisCache.shared.load(mediaItemID: item.id, item: item) != nil
        manifest.upsert(
            PlaybackCacheManifestRow(
                mediaItemID: hint.mediaItemID,
                fingerprint: hint.fingerprint,
                hasThumbnail: ThumbnailDiskCache.shared.hasAnyThumbnail(for: item.id),
                hasAudioAnalysis: hasAudio,
                hasProxy: MediaProxyCache.shared.hasProxy(for: item),
                lastAccess: hint.lastAccess,
                playCount: hint.playCount,
                priorityScore: hint.priorityScore
            )
        )
    }

    private func removeArtifacts(for mediaItemID: String) {
        try? FileManager.default.removeItem(at: PlaybackCachePaths.hintURL(for: mediaItemID))
        manifest.remove(mediaItemID: mediaItemID)
        MediaProxyCache.shared.remove(mediaItemID: mediaItemID)
    }

    private static func highlightStart(for item: MediaItem) -> TimeInterval? {
        guard HighlightExcerptPreferences.isEnabled,
              let profile = AudioAnalysisCache.shared.load(mediaItemID: item.id, item: item),
              profile.duration > 0 else { return nil }
        if let session = HighlightExcerptSessionCache.window(for: item.id) {
            return session.start
        }
        return HighlightExcerptPicker.selectWindow(for: item, profile: profile).start
    }

    private func directoryByteSize(_ directory: URL) -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        return files.reduce(0) { partial, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return partial + Int64(size)
        }
    }
}
