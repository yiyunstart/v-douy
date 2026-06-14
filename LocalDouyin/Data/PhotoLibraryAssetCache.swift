import AVFoundation
import Foundation

/// 相册 AVAsset 缓存：合并并发 `requestAVAsset`，避免 Player / 节选 / 音频分析重复向 Photos 取 4K 资源。
actor PhotoLibraryAssetCache {
    static let shared = PhotoLibraryAssetCache()

    private var cachedAssets: [String: AVAsset] = [:]
    private var inFlight: [String: Task<AVAsset, Error>] = [:]

    func asset(for itemID: String, load: @Sendable @escaping () async throws -> AVAsset) async throws -> AVAsset {
        if let asset = cachedAssets[itemID] {
            return asset
        }
        if let task = inFlight[itemID] {
            return try await task.value
        }

        let task = Task<AVAsset, Error> {
            try await load()
        }
        inFlight[itemID] = task
        defer { inFlight.removeValue(forKey: itemID) }

        let asset = try await task.value
        cachedAssets[itemID] = asset
        return asset
    }

    func prune(keeping validIDs: Set<String>) {
        cachedAssets = cachedAssets.filter { validIDs.contains($0.key) }
    }

    func clear() {
        cachedAssets.removeAll()
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
    }
}
