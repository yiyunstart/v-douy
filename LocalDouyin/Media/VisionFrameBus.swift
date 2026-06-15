import AVFoundation
import CoreGraphics
import Foundation

/// 共享抽帧总线：同一视频多分析器复用解码帧（短 LRU）。
actor VisionFrameBus {
    static let shared = VisionFrameBus()

    private struct CacheEntry {
        let image: CGImage
        var lastAccess: Date
    }

    private var cache: [String: CacheEntry] = [:]
    private var generators: [ObjectIdentifier: AVAssetImageGenerator] = [:]
    private let maxEntries = 32
    private let maxEdge: CGFloat = 640

    func frame(for mediaItemID: String, asset: AVAsset, at time: TimeInterval) async throws -> CGImage {
        let key = cacheKey(mediaItemID: mediaItemID, time: time)
        if let cached = cache[key] {
            cache[key] = CacheEntry(image: cached.image, lastAccess: Date())
            return cached.image
        }

        let generator = imageGenerator(for: asset)
        let cmTime = CMTime(seconds: max(0, time), preferredTimescale: 600)
        let (cgImage, _) = try await generator.image(at: cmTime)
        store(key: key, image: cgImage)
        return cgImage
    }

    func invalidate(mediaItemID: String) {
        cache.keys.filter { $0.hasPrefix(mediaItemID + "|") }.forEach { cache.removeValue(forKey: $0) }
    }

    func clear() {
        cache.removeAll()
        generators.removeAll()
    }

    private func cacheKey(mediaItemID: String, time: TimeInterval) -> String {
        "\(mediaItemID)|\(Int((time * 1_000).rounded()))"
    }

    private func imageGenerator(for asset: AVAsset) -> AVAssetImageGenerator {
        let key = ObjectIdentifier(asset)
        if let existing = generators[key] { return existing }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.12, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.12, preferredTimescale: 600)
        generator.maximumSize = CGSize(width: maxEdge, height: maxEdge)
        generators[key] = generator
        return generator
    }

    private func store(key: String, image: CGImage) {
        cache[key] = CacheEntry(image: image, lastAccess: Date())
        guard cache.count > maxEntries else { return }
        let sorted = cache.sorted { $0.value.lastAccess < $1.value.lastAccess }
        for entry in sorted.prefix(cache.count - maxEntries) {
            cache.removeValue(forKey: entry.key)
        }
    }
}
