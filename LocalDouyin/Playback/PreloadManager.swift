import AVFoundation
import Foundation

final class PreloadManager {
    private var cachedAssets: [String: AVURLAsset] = [:]

    func preloadMetadata(for items: [MediaItem], around index: Int, radius: Int = 1) {
        let indices = neighborIndices(around: index, count: items.count, radius: radius)
        for i in indices {
            let item = items[i]
            guard cachedAssets[item.id] == nil else { continue }

            switch item.source {
            case .fileSystem:
                guard let url = item.fileURL else { continue }
                let asset = AVURLAsset(url: url)
                cachedAssets[item.id] = asset
                asset.loadValuesAsynchronously(forKeys: ["duration", "playable"]) { }
            case .photoLibrary:
                break
            }
        }
    }

    func asset(for item: MediaItem) -> AVURLAsset? {
        cachedAssets[item.id]
    }

    func clear() {
        cachedAssets.removeAll()
    }

    private func neighborIndices(around center: Int, count: Int, radius: Int) -> [Int] {
        guard count > 0 else { return [] }
        return (-radius...radius).compactMap { offset in
            let index = center + offset
            return (0..<count).contains(index) ? index : nil
        }
    }
}
