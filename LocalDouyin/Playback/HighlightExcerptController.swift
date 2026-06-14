import AVFoundation
import Foundation

@MainActor
final class HighlightExcerptController {
    var onExcerptFinished: ((Int) -> Void)?

    private weak var player: AVPlayer?
    private var mediaItemID: String?
    private var focusedIndex = 0
    private var window: HighlightExcerptWindow?
    private var timeObserver: Any?
    private var analysisTask: Task<Void, Never>?
    private var isTrackingDeadline = false
    private var hasFinished = false

    /// 新视频或用户主动重开节选。
    func activate(player: AVPlayer, mediaItem: MediaItem, index: Int) {
        deactivate()
        guard HighlightExcerptPreferences.isEnabled else { return }

        self.player = player
        mediaItemID = mediaItem.id
        focusedIndex = index
        installTimeObserver(on: player)

        if let cachedWindow = HighlightExcerptAnalysisPrewarm.shared.window(for: mediaItem.id) {
            applyWindow(cachedWindow, player: player, resumePlaybackIfPaused: false)
            return
        }

        loadProfileAndApplyWindow(for: mediaItem, player: player)
    }

    /// 离开 Feed / 切 Tab：保留窗口与进度，仅移除计时观察。
    func suspend() {
        removeTimeObserver()
        analysisTask?.cancel()
        analysisTask = nil
        player = nil
    }

    /// 回到 Feed：同一视频且节选未完成时，从当前进度继续计时。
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
        mediaItemID = nil
        window = nil
        isTrackingDeadline = false
        hasFinished = false
    }

    /// 用户拖动高能标记 seek 后，从当前位置重新计 10 秒。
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
        window = HighlightExcerptWindow(start: clampedStart, end: end)
    }

    // MARK: - Private

    private func loadProfileAndApplyWindow(for mediaItem: MediaItem, player: AVPlayer) {
        analysisTask = Task { [weak self] in
            guard let self else { return }

            let asset = player.currentItem?.asset
            if let profile = await HighlightExcerptAnalysisPrewarm.shared.profile(for: mediaItem, asset: asset) {
                guard !Task.isCancelled else { return }
                let selected = profile.bestHighlightWindow(strategy: HighlightExcerptPreferences.selectionStrategy)
                await MainActor.run { [weak self] in
                    guard let self,
                          self.mediaItemID == mediaItem.id,
                          self.player === player else { return }
                    self.applyWindow(selected, player: player, resumePlaybackIfPaused: true)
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
        player: AVPlayer,
        resumePlaybackIfPaused: Bool
    ) {
        window = selected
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
        applyWindow(
            HighlightExcerptWindow(start: 0, end: end),
            player: player,
            resumePlaybackIfPaused: true
        )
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
            onExcerptFinished?(focusedIndex)
        }
    }
}
