import AVFoundation
import Foundation

enum MediaAnalysisJobKind: Hashable, Sendable {
    case audio
    case safety
    case vision
    case safetyPrewarm
}

/// 统一分析调度：焦点 ±N 优先，inFlight 去重。
@MainActor
final class MediaAnalysisScheduler {
    static let shared = MediaAnalysisScheduler()

    private var inFlight: [String: [MediaAnalysisJobKind: Task<Void, Never>]] = [:]
    private var itemsByID: [String: MediaItem] = [:]

    private init() {}

    func updateCatalog(items: [MediaItem]) {
        itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    }

    func scheduleFocusWindow(items: [MediaItem], focusIndex: Int, radius: Int = 2) {
        updateCatalog(items: items)
        guard !items.isEmpty else { return }

        let validIDs = Set(
            (-radius...radius).compactMap { offset -> String? in
                let index = focusIndex + offset
                guard items.indices.contains(index) else { return nil }
                return items[index].id
            }
        )

        for offset in -radius...radius {
            let index = focusIndex + offset
            guard items.indices.contains(index) else { continue }
            let item = items[index]
            let highPriority = offset == 0
            enqueueAudio(for: item, highPriority: highPriority)
            enqueueSafetyPrewarm(for: item, highPriority: highPriority)
            enqueueVision(for: item, highPriority: highPriority)
        }

        cancelOutside(validIDs: validIDs)
    }

    func scheduleBackground(items: [MediaItem], limit: Int = 20) {
        updateCatalog(items: items)
        guard PlaybackCachePreferences.backgroundAnalysisEnabled else { return }

        let ranked = PlaybackCacheStore.shared.topPriorityItemIDs(limit: limit)
        for itemID in ranked {
            guard let item = itemsByID[itemID] ?? items.first(where: { $0.id == itemID }) else { continue }
            enqueueAudio(for: item, highPriority: false)
            enqueueSafetyPrewarm(for: item, highPriority: false)
            enqueueVision(for: item, highPriority: false)
        }
    }

    func enqueueAudio(for item: MediaItem, highPriority: Bool) {
        guard HighlightExcerptPreferences.isEnabled || AudioAnalysisPreferences.shouldRunAnalysis else { return }
        if let cached = AudioAnalysisCache.shared.load(mediaItemID: item.id, item: item), cached.duration > 0 {
            return
        }
        start(item: item, kind: .audio, highPriority: highPriority) {
            _ = await HighlightExcerptAnalysisPrewarm.shared.profile(for: item, asset: nil, maxWait: nil)
        }
    }

    func enqueueSafetyPrewarm(for item: MediaItem, highPriority: Bool) {
        guard ContentSafetyPreferences.shouldRun else { return }
        if ContentSafetyAnalysisCache.shared.load(mediaItemID: item.id, item: item) != nil {
            return
        }
        start(item: item, kind: .safetyPrewarm, highPriority: highPriority) {
            await ContentSafetyPrewarmService.prewarm(item: item)
        }
    }

    func enqueueVision(for item: MediaItem, highPriority: Bool) {
        guard VisionAnalysisPreferences.isEnabled else { return }
        if VisionAnalysisCache.shared.load(mediaItemID: item.id, item: item) != nil {
            return
        }
        start(item: item, kind: .vision, highPriority: highPriority) {
            do {
                let asset = try await MediaAssetResolver().resolveAsset(for: item)
                let profile = try await VisionAnalysisService.analyze(asset: asset, item: item)
                VisionAnalysisCache.shared.store(profile, item: item)
                await MainActor.run {
                    ThumbnailPipeline.shared.prefetchVisionThumbnail(for: item, profile: profile)
                }
            } catch {
                // 视觉分析失败时静默降级。
            }
        }
    }

    private func start(
        item: MediaItem,
        kind: MediaAnalysisJobKind,
        highPriority: Bool,
        operation: @escaping () async -> Void
    ) {
        if inFlight[item.id]?[kind] != nil { return }

        let task = Task(priority: highPriority ? .userInitiated : .utility) { [weak self] in
            await operation()
            await MainActor.run {
                self?.inFlight[item.id]?[kind] = nil
                if self?.inFlight[item.id]?.isEmpty == true {
                    self?.inFlight.removeValue(forKey: item.id)
                }
            }
        }

        var kinds = inFlight[item.id] ?? [:]
        kinds[kind] = task
        inFlight[item.id] = kinds
    }

    private func cancelOutside(validIDs: Set<String>) {
        for itemID in inFlight.keys where !validIDs.contains(itemID) {
            inFlight[itemID]?.values.forEach { $0.cancel() }
            inFlight.removeValue(forKey: itemID)
        }
    }
}
