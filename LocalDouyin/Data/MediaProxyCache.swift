import AVFoundation
import Foundation

/// 相册热视频本地代理（Phase 3），默认关闭。
final class MediaProxyCache {
    static let shared = MediaProxyCache()

    private let queue = DispatchQueue(label: "com.localdouyin.media-proxy", qos: .utility)
    private var inFlight: Set<String> = []
    private var proxyIndex: [String: String] = [:] // mediaItemID -> fingerprintHash

    private init() {
        try? FileManager.default.createDirectory(at: PlaybackCachePaths.proxiesDirectory(), withIntermediateDirectories: true)
        loadIndex()
    }

    func proxyPlayerItem(for item: MediaItem) -> AVPlayerItem? {
        guard PlaybackCachePreferences.mediaProxyEnabled,
              let url = proxyURL(for: item) else { return nil }
        return AVPlayerItem(url: url)
    }

    func proxyURL(for item: MediaItem) -> URL? {
        queue.sync {
            guard let hash = proxyIndex[item.id] else { return nil }
            let url = PlaybackCachePaths.proxyURL(fingerprintHash: hash)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    func hasProxy(for item: MediaItem) -> Bool {
        proxyURL(for: item) != nil
    }

    func scheduleExportIfNeeded(for item: MediaItem, asset: AVAsset) {
        guard PlaybackCachePreferences.mediaProxyEnabled,
              item.source == .photoLibrary,
              proxyURL(for: item) == nil else { return }

        queue.async { [weak self] in
            guard let self, !self.inFlight.contains(item.id) else { return }
            self.inFlight.insert(item.id)
            Task {
                defer {
                    self.queue.async { self.inFlight.remove(item.id) }
                }
                await self.export(item: item, asset: asset)
            }
        }
    }

    func remove(mediaItemID: String) {
        queue.async { [weak self] in
            guard let self, let hash = self.proxyIndex.removeValue(forKey: mediaItemID) else { return }
            let url = PlaybackCachePaths.proxyURL(fingerprintHash: hash)
            try? FileManager.default.removeItem(at: url)
            self.persistIndex()
        }
    }

    func prune(validIDs: Set<String>, items: [MediaItem]) {
        queue.async { [weak self] in
            guard let self else { return }
            let stale = Set(self.proxyIndex.keys).subtracting(validIDs)
            for id in stale { self.remove(mediaItemID: id) }

            let validFingerprints = Set(items.filter { validIDs.contains($0.id) }.map {
                Self.fingerprintHash(for: $0)
            })
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: PlaybackCachePaths.proxiesDirectory(),
                includingPropertiesForKeys: nil
            ) else { return }
            for url in files where url.pathExtension == "mp4" {
                let hash = url.deletingPathExtension().lastPathComponent
                if !validFingerprints.contains(hash) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            self.enforceSizeLimit()
        }
    }

    func clearAll() {
        queue.async { [weak self] in
            try? FileManager.default.removeItem(at: PlaybackCachePaths.proxiesDirectory())
            try? FileManager.default.createDirectory(at: PlaybackCachePaths.proxiesDirectory(), withIntermediateDirectories: true)
            self?.proxyIndex.removeAll()
            self?.persistIndex()
        }
    }

    func byteSize() -> Int64 {
        queue.sync {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: PlaybackCachePaths.proxiesDirectory(),
                includingPropertiesForKeys: [.fileSizeKey]
            ) else { return 0 }
            return files.reduce(0) { partial, url in
                partial + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
    }

    // MARK: - Private

    private func export(item: MediaItem, asset: AVAsset) async {
        let hash = Self.fingerprintHash(for: item)
        let outputURL = PlaybackCachePaths.proxyURL(fingerprintHash: hash)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            registerProxy(itemID: item.id, hash: hash)
            return
        }

        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else {
            return
        }
        exportSession.outputURL = outputURL
        exportSession.outputFileType = .mp4
        exportSession.shouldOptimizeForNetworkUse = true

        await withCheckedContinuation { continuation in
            exportSession.exportAsynchronously {
                continuation.resume()
            }
        }

        guard exportSession.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            return
        }

        queue.async { [weak self] in
            self?.registerProxy(itemID: item.id, hash: hash)
            self?.enforceSizeLimit()
        }
    }

    private func registerProxy(itemID: String, hash: String) {
        proxyIndex[itemID] = hash
        persistIndex()
    }

    private func enforceSizeLimit() {
        let maxBytes = PlaybackCachePreferences.mediaProxyMaxBytes
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: PlaybackCachePaths.proxiesDirectory(),
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else { return }

        var total: Int64 = 0
        var entries: [(url: URL, size: Int64, date: Date)] = []
        for url in files where url.pathExtension == "mp4" {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            total += size
            entries.append((url, size, values?.contentModificationDate ?? .distantPast))
        }

        guard total > maxBytes else { return }
        entries.sort { $0.date < $1.date }
        var trimmed = total
        for entry in entries where trimmed > maxBytes {
            try? FileManager.default.removeItem(at: entry.url)
            trimmed -= entry.size
            proxyIndex = proxyIndex.filter { $0.value != entry.url.deletingPathExtension().lastPathComponent }
        }
        persistIndex()
    }

    private static func fingerprintHash(for item: MediaItem) -> String {
        MediaAnalysisBlobPath.hashedFileName(for: MediaFingerprint.from(item).revisionToken)
    }

    private var indexURL: URL {
        PlaybackCachePaths.rootURL().appendingPathComponent("proxy_index.json")
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        proxyIndex = decoded
    }

    private func persistIndex() {
        guard let data = try? JSONEncoder().encode(proxyIndex) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
