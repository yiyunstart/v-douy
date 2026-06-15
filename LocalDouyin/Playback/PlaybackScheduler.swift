import AVFoundation
import Foundation

@MainActor
protocol PlaybackSchedulerDelegate: AnyObject {
    func playbackScheduler(_ scheduler: PlaybackScheduler, didFocusOn index: Int)
    func playbackScheduler(_ scheduler: PlaybackScheduler, didBecomeReadyToPlay index: Int, player: AVPlayer)
    func playbackScheduler(_ scheduler: PlaybackScheduler, didChangePlaybackState isPlaying: Bool)
    func playbackScheduler(_ scheduler: PlaybackScheduler, didFail error: Error, at index: Int)
    func playbackScheduler(_ scheduler: PlaybackScheduler, didFinishPlayingAt index: Int)
}

@MainActor
final class PlaybackScheduler {
    weak var delegate: PlaybackSchedulerDelegate?

    private let prewarmPipeline: PrewarmPipeline
    private let pool: PlayerPool
    private let metrics = PlaybackMetrics.shared

    private var items: [MediaItem] = []
    private(set) var currentIndex: Int = 0
    private(set) var isPlaying = false

    init() {
        let pipeline = PrewarmPipeline()
        self.prewarmPipeline = pipeline
        self.pool = PlayerPool(prewarmPipeline: pipeline)
        self.pool.onPlaybackEnded = { [weak self] index in
            Task { @MainActor in
                self?.handlePlaybackEnded(at: index)
            }
        }
    }

    func updateItems(_ items: [MediaItem]) {
        self.items = items
        currentIndex = min(currentIndex, max(items.count - 1, 0))
        prewarmPipeline.clear()
        if !items.isEmpty {
            pool.prepare(for: items, currentIndex: currentIndex)
            prewarmPipeline.schedule(items: items, focusIndex: currentIndex)
            MediaAnalysisScheduler.shared.scheduleFocusWindow(items: items, focusIndex: currentIndex)
        }
    }

    func prewarm(around index: Int) {
        guard items.indices.contains(index) else { return }
        pool.prewarm(around: index)
        prewarmPipeline.schedule(items: items, focusIndex: index)
        MediaAnalysisScheduler.shared.scheduleFocusWindow(items: items, focusIndex: index)
    }

    func focus(on index: Int) {
        guard items.indices.contains(index) else { return }

        let previousIndex = currentIndex
        let indexChanged = previousIndex != index

        if indexChanged {
            metrics.recordFocusCancelled(at: previousIndex)
        }

        currentIndex = index

        if indexChanged {
            metrics.recordFocusStart(at: index)
            pool.prepare(for: items, currentIndex: index)
            prewarmPipeline.schedule(items: items, focusIndex: index)
            MediaAnalysisScheduler.shared.scheduleFocusWindow(items: items, focusIndex: index)
        }

        delegate?.playbackScheduler(self, didFocusOn: index)

        pool.beginFocusedPlayback(at: index, from: previousIndex) { [weak self] result in
            Task { @MainActor in
                guard let self, self.currentIndex == index else { return }
                switch result {
                case .success:
                    self.isPlaying = true
                    self.metrics.recordFirstFrame(at: index)
                    self.markItemPlayed(at: index)
                    if self.items.indices.contains(index) {
                        let item = self.items[index]
                        let metadata = VideoDisplayMetadataProvider().metadata(for: item)
                        PlaybackCacheStore.shared.recordPlay(for: item, displayMetadata: metadata)
                        PlaybackCacheStore.shared.refreshHighlightStart(for: item, displayMetadata: metadata)
                    }
                    guard let player = self.pool.player(for: index) else { return }
                    self.delegate?.playbackScheduler(self, didBecomeReadyToPlay: index, player: player)
                    self.delegate?.playbackScheduler(self, didChangePlaybackState: true)
                case .failure(let error):
                    self.isPlaying = false
                    self.delegate?.playbackScheduler(self, didFail: error, at: index)
                    self.delegate?.playbackScheduler(self, didChangePlaybackState: false)
                }
            }
        }
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func pause() {
        pool.pauseCurrent()
        isPlaying = false
        delegate?.playbackScheduler(self, didChangePlaybackState: false)
    }

    func resume() {
        pool.resumeCurrent()
        isPlaying = true
        delegate?.playbackScheduler(self, didChangePlaybackState: true)
    }

    func handleAppWillResignActive() {
        pause()
    }

    func stop() {
        pool.pauseAll()
        isPlaying = false
        delegate?.playbackScheduler(self, didChangePlaybackState: false)
    }

    func player(for index: Int) -> AVPlayer? {
        pool.player(for: index)
    }

    func isItemReady(at index: Int) -> Bool {
        pool.isItemReady(at: index)
    }

    func setMuted(_ muted: Bool) {
        pool.setMuted(muted)
    }

    private func handlePlaybackEnded(at index: Int) {
        guard PlaybackPreferences.endBehavior == .autoPlayNext,
              index == currentIndex else { return }
        delegate?.playbackScheduler(self, didFinishPlayingAt: index)
    }

    private func markItemPlayed(at index: Int) {
        guard items.indices.contains(index) else { return }
        PlayHistoryStore.shared.markPlayed(items[index])
    }
}
