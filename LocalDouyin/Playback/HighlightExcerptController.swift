import AVFoundation
import Foundation

@MainActor
final class HighlightExcerptController {
    var onExcerptFinished: ((Int) -> Void)?

    private weak var player: AVPlayer?
    private var mediaItem: MediaItem?
    private var mediaItemID: String?
    private var focusedIndex = 0
    private var window: HighlightExcerptWindow?
    private var scoredWindow: ScoredHighlightWindow?
    private var timeObserver: Any?
    private var analysisTask: Task<Void, Never>?
    private var isTrackingDeadline = false
    private var hasFinished = false

    func activate(player: AVPlayer, mediaItem: MediaItem, index: Int) {
        deactivate()
        guard HighlightExcerptPreferences.isEnabled else { return }

        self.player = player
        self.mediaItem = mediaItem
        mediaItemID = mediaItem.id
        focusedIndex = index
        installTimeObserver(on: player)

        if let sessionWindow = HighlightExcerptSessionCache.window(for: mediaItem.id),
           let profile = AudioAnalysisCache.shared.load(mediaItemID: mediaItem.id, item: mediaItem),
           profile.duration > 0 {
            applyWindow(sessionWindow, scored: HighlightExcerptSessionCache.scoredWindow(for: mediaItem.id), player: player, resumePlaybackIfPaused: false)
            return
        }

        loadProfileAndApplyWindow(for: mediaItem, player: player)
    }

    func suspend() {
        removeTimeObserver()
        analysisTask?.cancel()
        analysisTask = nil
        player = nil
    }

    func resume(player: AVPlayer, mediaItem: MediaItem, index: Int) {
        guard HighlightExcerptPreferences.isEnabled else {
            deactivate()
            return
        }

        if mediaItemID == mediaItem.id,
           window != nil,
           isTrackingDeadline,
           !hasFinished {
            self.player = player
            focusedIndex = index
            installTimeObserver(on: player)
            return
        }

        activate(player: player, mediaItem: mediaItem, index: index)
    }

    func deactivate() {
        removeTimeObserver()
        analysisTask?.cancel()
        analysisTask = nil
        player = nil
        mediaItem = nil
        mediaItemID = nil
        window = nil
        scoredWindow = nil
        isTrackingDeadline = false
        hasFinished = false
    }

    func handleManualSeek(to seconds: TimeInterval) {
        guard HighlightExcerptPreferences.isEnabled,
              isTrackingDeadline,
              !hasFinished else { return }

        let itemDuration = CMTimeGetSeconds(player?.currentItem?.duration ?? .zero)
        let duration = itemDuration.isFinite && itemDuration > 0
            ? itemDuration
            : HighlightExcerptPreferences.excerptDuration
        let clampedStart = max(0, min(seconds, duration))
        let end = min(duration, clampedStart + HighlightExcerptPreferences.excerptDuration)
        let manual = HighlightExcerptWindow(start: clampedStart, end: end)
        window = manual
        scoredWindow = ScoredHighlightWindow(
            windowID: ScoredHighlightWindow.windowID(start: clampedStart, end: end),
            start: clampedStart,
            end: end,
            score: 0
        )
        if let mediaItemID {
            HighlightExcerptSessionCache.store(scoredWindow!, for: mediaItemID)
        }
    }

    private func loadProfileAndApplyWindow(for mediaItem: MediaItem, player: AVPlayer) {
        analysisTask = Task { [weak self] in
            guard let self else { return }

            let asset = player.currentItem?.asset
            if let profile = await HighlightExcerptAnalysisPrewarm.shared.profile(for: mediaItem, asset: asset) {
                guard !Task.isCancelled else { return }
                let fallback = profile.bestHighlightWindow()
                let picked = HighlightExcerptPicker.selectScoredWindow(for: mediaItem, profile: profile)
                    ?? ScoredHighlightWindow(
                        windowID: ScoredHighlightWindow.windowID(start: fallback.start, end: fallback.end),
                        start: fallback.start,
                        end: fallback.end,
                        score: 1
                    )
                await MainActor.run { [weak self] in
                    guard let self,
                          self.mediaItemID == mediaItem.id,
                          self.player === player else { return }
                    HighlightExcerptSessionCache.store(picked, for: mediaItem.id)
                    self.applyWindow(picked.highlightWindow, scored: picked, player: player, resumePlaybackIfPaused: true)
                }
                return
            }

            await MainActor.run { [weak self] in
                guard let self,
                      self.mediaItemID == mediaItem.id,
                      self.player === player else { return }
                self.applyFallbackWindow(player: player)
            }
        }
    }

    private func applyWindow(
        _ selected: HighlightExcerptWindow,
        scored: ScoredHighlightWindow?,
        player: AVPlayer,
        resumePlaybackIfPaused: Bool
    ) {
        window = selected
        scoredWindow = scored
        isTrackingDeadline = true

        if !HighlightExcerptPlaybackAlignment.isAligned(player: player, start: selected.start),
           !HighlightExcerptPlaybackAlignment.isWithinWindow(player: player, window: selected) {
            seek(player: player, to: selected.start, resumePlaybackIfPaused: resumePlaybackIfPaused)
        } else if resumePlaybackIfPaused, player.rate == 0 {
            player.play()
        }
    }

    private func applyFallbackWindow(player: AVPlayer) {
        let itemDuration = CMTimeGetSeconds(player.currentItem?.duration ?? .zero)
        let end = itemDuration.isFinite && itemDuration > 0
            ? min(HighlightExcerptPreferences.excerptDuration, itemDuration)
            : HighlightExcerptPreferences.excerptDuration
        let scored = ScoredHighlightWindow(
            windowID: ScoredHighlightWindow.windowID(start: 0, end: end),
            start: 0,
            end: end,
            score: 0
        )
        if let mediaItemID {
            HighlightExcerptSessionCache.store(scored, for: mediaItemID)
        }
        applyWindow(HighlightExcerptWindow(start: 0, end: end), scored: scored, player: player, resumePlaybackIfPaused: true)
    }

    private func seek(player: AVPlayer, to seconds: TimeInterval, resumePlaybackIfPaused: Bool) {
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        if resumePlaybackIfPaused, player.rate == 0 {
            player.play()
        }
    }

    private func installTimeObserver(on player: AVPlayer) {
        removeTimeObserver()
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                self?.checkDeadline(at: CMTimeGetSeconds(time))
            }
        }
    }

    private func removeTimeObserver() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
    }

    private func checkDeadline(at seconds: TimeInterval) {
        guard HighlightExcerptPreferences.isEnabled,
              isTrackingDeadline,
              !hasFinished,
              let window else { return }

        if seconds >= window.end - 0.08 {
            hasFinished = true
            if let mediaItem, let scoredWindow {
                HighlightExcerptSegmentStore.shared.markPlayed(
                    mediaItemID: mediaItem.id,
                    windowID: scoredWindow.windowID,
                    item: mediaItem
                )
            }
            onExcerptFinished?(focusedIndex)
        }
    }
}
