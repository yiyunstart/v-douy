import AVFoundation
import Foundation

enum PrewarmStage: Int, Comparable {
    case metadata = 0
    case prepare = 1
    case play = 2

    static func < (lhs: PrewarmStage, rhs: PrewarmStage) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// 三阶段预加载：metadata → prepare → play。prepare 产出的 AVPlayerItem 由 PlayerPool 消费。
final class PrewarmPipeline {
    private let resolver = MediaAssetResolver()
    private var preparedItems: [String: AVPlayerItem] = [:]
    private var scopedItems: [String: MediaItem] = [:]
    private var metadataCache: [String: AVURLAsset] = [:]
    private var inFlightPrepare: Set<String> = []
    private var inFlightMetadata: Set<String> = []
    private let queue = DispatchQueue(label: "com.localdouyin.prewarm", qos: .userInitiated)

    func stage(forDistance distance: Int) -> PrewarmStage {
        switch distance {
        case 0: return .play
        case 1: return .prepare
        default: return .metadata
        }
    }

    func schedule(items: [MediaItem], focusIndex: Int, radius: Int = FeedScrollTuning.prewarmRadius) {
        guard !items.isEmpty else { return }

        for offset in -radius...radius {
            let index = focusIndex + offset
            guard items.indices.contains(index) else { continue }
            let item = items[index]
            let distance = abs(index - focusIndex)
            enqueue(item: item, stage: stage(forDistance: distance))
        }

        trimCache(
            keeping: windowIndices(focusIndex: focusIndex, count: items.count, radius: radius + 1),
            in: items
        )
    }

    /// Pool 消费已预热的 Item，避免重复 resolve。
    func consumePreparedItem(for item: MediaItem) -> AVPlayerItem? {
        guard let playerItem = preparedItems.removeValue(forKey: item.id) else { return nil }
        scopedItems.removeValue(forKey: item.id)
        inFlightPrepare.remove(item.id)
        return playerItem
    }

    func clear() {
        for item in scopedItems.values {
            resolver.releaseScope(for: item)
        }
        preparedItems.removeAll()
        scopedItems.removeAll()
        inFlightPrepare.removeAll()
        inFlightMetadata.removeAll()
        metadataCache.removeAll()
        Task { await PhotoLibraryAssetCache.shared.clear() }
    }

    private func enqueue(item: MediaItem, stage: PrewarmStage) {
        switch stage {
        case .metadata:
            prefetchMetadata(for: item)
        case .prepare, .play:
            prefetchMetadata(for: item)
            prepareItem(for: item)
        }
    }

    private func prefetchMetadata(for item: MediaItem) {
        if let hint = PlaybackCacheStore.shared.hint(for: item.id) {
            _ = VideoAspectCache.shared.store(id: item.id, metadata: hint.displayMetadata, probed: true)
            inFlightMetadata.remove(item.id)
            return
        }

        guard VideoAspectCache.shared.needsProbe(for: item.id),
              !inFlightMetadata.contains(item.id) else { return }
        inFlightMetadata.insert(item.id)

        switch item.source {
        case .photoLibrary:
            VideoMetadataProbe.storeEstimatedMetadata(for: item)
            inFlightMetadata.remove(item.id)
        case .fileSystem:
            guard metadataCache[item.id] == nil, let url = item.fileURL else {
                inFlightMetadata.remove(item.id)
                return
            }

            queue.async { [weak self] in
                guard let self else { return }

                let load = {
                    let asset = AVURLAsset(url: url)
                    asset.loadValuesAsynchronously(forKeys: ["playable", "duration"]) { }
                    Task { @MainActor in
                        self.metadataCache[item.id] = asset
                    }
                    Task {
                        if VideoAspectCache.shared.needsProbe(for: item.id),
                           let metadata = await VideoMetadataProbe.probe(for: item) {
                            VideoAspectCache.shared.store(id: item.id, metadata: metadata, probed: true)
                        }
                        await MainActor.run {
                            self.inFlightMetadata.remove(item.id)
                        }
                    }
                }

                if let scopeURL = item.accessScopeURL {
                    BookmarkAccessManager.shared.withAccess(scopeURL, perform: load)
                } else {
                    load()
                }
            }
        }
    }

    private func prepareItem(for item: MediaItem) {
        guard preparedItems[item.id] == nil, !inFlightPrepare.contains(item.id) else { return }
        inFlightPrepare.insert(item.id)

        Task {
            do {
                let playerItem = try await resolver.resolvePlayerItem(for: item)
                await MainActor.run {
                    self.inFlightPrepare.remove(item.id)
                    self.preparedItems[item.id] = playerItem
                    if item.source == .fileSystem {
                        self.scopedItems[item.id] = item
                    }
                }
            } catch {
                await MainActor.run {
                    self.inFlightPrepare.remove(item.id)
                }
            }
        }
    }

    private func trimCache(keeping indices: Set<Int>, in items: [MediaItem]) {
        let validIDs = Set(indices.compactMap { idx -> String? in
            guard items.indices.contains(idx) else { return nil }
            return items[idx].id
        })

        let staleIDs = Set(preparedItems.keys).subtracting(validIDs)
        for itemID in staleIDs {
            preparedItems.removeValue(forKey: itemID)
            inFlightPrepare.remove(itemID)
            if let item = scopedItems.removeValue(forKey: itemID) {
                resolver.releaseScope(for: item)
            }
        }

        metadataCache.keys.filter { !validIDs.contains($0) }.forEach { metadataCache.removeValue(forKey: $0) }
        inFlightMetadata = inFlightMetadata.intersection(validIDs)
        Task { await PhotoLibraryAssetCache.shared.prune(keeping: validIDs) }
    }

    private func windowIndices(focusIndex: Int, count: Int, radius: Int) -> Set<Int> {
        guard count > 0 else { return [] }
        return Set((-radius...radius).compactMap { offset in
            let index = focusIndex + offset
            return (0..<count).contains(index) ? index : nil
        })
    }
}
