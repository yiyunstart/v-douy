import AVFoundation
import Foundation

/// 高能节选：预分析音轨并在播放前解析 seek 起点。
@MainActor
final class HighlightExcerptAnalysisPrewarm {
    static let shared = HighlightExcerptAnalysisPrewarm()

    private var inFlight: [String: Task<AudioAnalysisProfile?, Never>] = [:]

    private init() {}

    func schedule(items: [MediaItem], focusIndex: Int, radius: Int = 2) {
        guard HighlightExcerptPreferences.isEnabled, !items.isEmpty else { return }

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
            enqueueAnalysis(for: items[index], highPriority: offset == 0)
        }

        inFlight.keys.filter { !validIDs.contains($0) }.forEach { itemID in
            inFlight[itemID]?.cancel()
            inFlight.removeValue(forKey: itemID)
        }
    }

    func startTime(for mediaItemID: String, item: MediaItem? = nil) -> TimeInterval? {
        guard HighlightExcerptPreferences.isEnabled,
              let profile = AudioAnalysisCache.shared.load(mediaItemID: mediaItemID, item: item),
              profile.duration > 0 else { return nil }
        if let session = HighlightExcerptSessionCache.window(for: mediaItemID) {
            return session.start
        }
        return HighlightExcerptPicker.selectWindow(for: item ?? MediaItem(
            id: mediaItemID,
            source: .photoLibrary,
            fileURL: nil,
            duration: profile.duration,
            creationDate: nil,
            displayName: nil
        ), profile: profile).start
    }

    func window(for mediaItemID: String, item: MediaItem? = nil) -> HighlightExcerptWindow? {
        guard HighlightExcerptPreferences.isEnabled,
              let profile = AudioAnalysisCache.shared.load(mediaItemID: mediaItemID, item: item),
              profile.duration > 0 else { return nil }
        if let session = HighlightExcerptSessionCache.window(for: mediaItemID) {
            return session
        }
        if let item {
            return HighlightExcerptPicker.selectWindow(for: item, profile: profile)
        }
        return profile.bestHighlightWindow(
            duration: HighlightExcerptPreferences.excerptDuration,
            strategy: HighlightExcerptPreferences.selectionStrategy
        )
    }

    /// 等待预分析完成；`maxWait` 为 nil 时只读缓存。
    func profile(
        for item: MediaItem,
        asset: AVAsset? = nil,
        maxWait: Duration? = .seconds(12)
    ) async -> AudioAnalysisProfile? {
        if let cached = AudioAnalysisCache.shared.load(mediaItemID: item.id, item: item), cached.duration > 0 {
            return cached
        }

        let task = analysisTask(for: item, asset: asset)

        guard let maxWait else {
            return await task.value
        }

        return await withTaskGroup(of: AudioAnalysisProfile?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(for: maxWait)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? AudioAnalysisCache.shared.load(mediaItemID: item.id, item: item)
        }
    }

    func enqueueAnalysis(for item: MediaItem, highPriority: Bool) {
        guard HighlightExcerptPreferences.isEnabled else { return }
        if let cached = AudioAnalysisCache.shared.load(mediaItemID: item.id, item: item), cached.duration > 0 {
            return
        }
        _ = analysisTask(for: item, asset: nil, highPriority: highPriority)
    }

    private func analysisTask(
        for item: MediaItem,
        asset: AVAsset?,
        highPriority: Bool = true
    ) -> Task<AudioAnalysisProfile?, Never> {
        if let existing = inFlight[item.id] {
            return existing
        }

        let task = Task(priority: highPriority ? .userInitiated : .utility) { [weak self] () -> AudioAnalysisProfile? in
            if let cached = AudioAnalysisCache.shared.load(mediaItemID: item.id, item: item), cached.duration > 0 {
                return cached
            }

            do {
                let resolvedAsset: AVAsset
                if let asset {
                    resolvedAsset = asset
                } else {
                    resolvedAsset = try await MediaAssetResolver().resolveAsset(for: item)
                }

                let profile = try await AudioAnalysisService.analyze(asset: resolvedAsset, mediaItemID: item.id)
                guard !Task.isCancelled else { return nil }
                AudioAnalysisCache.shared.store(profile, item: item)
                return profile
            } catch {
                return nil
            }
        }

        inFlight[item.id] = task
        Task { [weak self] in
            _ = await task.value
            await MainActor.run {
                guard self?.inFlight[item.id] != nil else { return }
                self?.inFlight.removeValue(forKey: item.id)
            }
        }
        return task
    }
}

enum HighlightExcerptAlignmentPolicy {
    /// 仅使用已缓存结果（邻居预加载），不阻塞播放。
    case cacheOnly
    /// 切换视频交叉淡入：短暂等待分析，避免卡住滑动。
    case briefWait
    /// 聚焦开播：可等待预分析完成后再 seek + 播放。
    case waitForAnalysis

    fileprivate var maxWait: Duration? {
        switch self {
        case .cacheOnly: return nil
        case .briefWait: return .milliseconds(450)
        case .waitForAnalysis: return .seconds(12)
        }
    }
}

enum HighlightExcerptPlaybackAlignment {
    static func isAligned(player: AVPlayer, start: TimeInterval) -> Bool {
        let current = CMTimeGetSeconds(player.currentTime())
        guard current.isFinite else { return false }
        return abs(current - start) <= 0.2
    }

    static func seek(player: AVPlayer, to seconds: TimeInterval) async {
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        await withCheckedContinuation { continuation in
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                continuation.resume()
            }
        }
    }

    @MainActor
    static func alignPlayerIfNeeded(
        for item: MediaItem,
        player: AVPlayer,
        policy: HighlightExcerptAlignmentPolicy
    ) async {
        guard HighlightExcerptPreferences.isEnabled else { return }

        if let window = HighlightExcerptSessionCache.window(for: item.id) {
            if isWithinWindow(player: player, window: window) {
                return
            }
            if !isAligned(player: player, start: window.start) {
                await seek(player: player, to: window.start)
            }
            return
        }

        if let window = HighlightExcerptAnalysisPrewarm.shared.window(for: item.id, item: item) {
            if isWithinWindow(player: player, window: window) {
                return
            }
            if !isAligned(player: player, start: window.start) {
                await seek(player: player, to: window.start)
            }
            return
        }

        guard policy != .cacheOnly else { return }

        let asset = player.currentItem?.asset
        if let profile = await HighlightExcerptAnalysisPrewarm.shared.profile(
            for: item,
            asset: asset,
            maxWait: policy.maxWait
        ) {
            let window = HighlightExcerptPicker.selectWindow(for: item, profile: profile)
            if isWithinWindow(player: player, window: window) {
                return
            }
            if !isAligned(player: player, start: window.start) {
                await seek(player: player, to: window.start)
            }
        }
    }

    static func isWithinWindow(player: AVPlayer, window: HighlightExcerptWindow) -> Bool {
        let current = CMTimeGetSeconds(player.currentTime())
        guard current.isFinite else { return false }
        return current >= window.start - 0.15 && current < window.end
    }
}
