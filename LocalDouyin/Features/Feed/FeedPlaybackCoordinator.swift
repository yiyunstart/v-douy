import AVFoundation
import Combine
import UIKit

@MainActor
protocol FeedPlaybackCoordinatorDelegate: AnyObject {
    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, mountPlayerHostAt index: Int)
    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, applyDisplayLayoutAt index: Int, reloadCover: Bool)
    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, showCoverAt index: Int)
    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, crossfadeCoverOutAt index: Int)
    func playbackCoordinatorThumbnailSize(_ coordinator: FeedPlaybackCoordinator) -> CGSize
    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, advanceToNextFrom index: Int)
}

@MainActor
final class FeedPlaybackCoordinator: PlaybackSchedulerDelegate {
    weak var delegate: FeedPlaybackCoordinatorDelegate?

    let playerHost: FullscreenPlayerHostView
    private let engine: PlaybackEngine
    private let metadataProvider: VideoDisplayMetadataProviding
    private let thumbnailPipeline: ThumbnailPipeline
    private let highlightExcerptController = HighlightExcerptController()
    private var cancellables = Set<AnyCancellable>()

    private(set) var items: [MediaItem] = []
    private(set) var focusedIndex: Int = 0
    var isFeedVisible = false

    init(
        playerHost: FullscreenPlayerHostView,
        engine: PlaybackEngine = .shared,
        metadataProvider: VideoDisplayMetadataProviding = VideoDisplayMetadataProvider(),
        aspectCache: VideoAspectCache = .shared
    ) {
        self.playerHost = playerHost
        self.engine = engine
        self.metadataProvider = metadataProvider
        self.thumbnailPipeline = ThumbnailPipeline.shared

        aspectCache.metadataDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshDisplayLayout(reloadCover: true)
            }
            .store(in: &cancellables)

        PlaybackPreferences.preferencesDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.engine.scheduler.setMuted(PlaybackPreferences.isMuted)
            }
            .store(in: &cancellables)

        highlightExcerptController.onExcerptFinished = { [weak self] index in
            guard let self,
                  self.isFeedVisible,
                  index == self.focusedIndex else { return }

            if index + 1 < self.items.count {
                self.delegate?.playbackCoordinator(self, advanceToNextFrom: index)
            } else {
                self.engine.scheduler.pause()
            }
        }
    }

    func updateItems(_ items: [MediaItem]) {
        self.items = items
        focusedIndex = min(focusedIndex, max(items.count - 1, 0))
    }

    func metadata(for item: MediaItem) -> VideoDisplayMetadata {
        metadataProvider.metadata(for: item)
    }

    func activate(focusIndex: Int) {
        focusedIndex = focusIndex
        guard isFeedVisible, !items.isEmpty else { return }
        engine.activate(delegate: self, items: items, focusIndex: focusIndex)
        prefetchThumbnails(around: focusIndex)
    }

    func suspend(showCoverAt index: Int?) {
        highlightExcerptController.suspend()
        PersonLibraryEngine.shared.detachPlayback()
        VisionLabEngine.shared.detachPlayback()
        ContentSafetyEngine.shared.detachPlayback()
        AudioAnalysisEngine.shared.detachPlayback()
        if engine.scheduler.delegate === self {
            engine.suspend()
        }
        playerHost.detach(clearCover: true)
        if let index {
            delegate?.playbackCoordinator(self, showCoverAt: index)
        }
    }

    func resume(focusIndex: Int) {
        activate(focusIndex: focusIndex)
    }

    func handleAppWillResignActive() {
        engine.scheduler.handleAppWillResignActive()
    }

    func togglePlayPause() {
        engine.scheduler.togglePlayPause()
    }

    func seekCurrentVideo(to seconds: TimeInterval) {
        guard items.indices.contains(focusedIndex),
              let player = engine.scheduler.player(for: focusedIndex) else { return }
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        highlightExcerptController.handleManualSeek(to: seconds)
    }

    func focus(on index: Int) {
        highlightExcerptController.deactivate()
        PersonLibraryEngine.shared.detachPlayback()
        VisionLabEngine.shared.detachPlayback()
        ContentSafetyEngine.shared.detachPlayback()
        AudioAnalysisEngine.shared.detachPlayback()
        guard items.indices.contains(index) else { return }

        delegate?.playbackCoordinator(self, mountPlayerHostAt: index)

        let item = items[index]
        let metadata = metadata(for: item)
        focusedIndex = index

        if let size = delegate?.playbackCoordinatorThumbnailSize(self), size.width > 0 {
            if let cached = thumbnailPipeline.cachedThumbnail(for: item, displayMetadata: metadata) {
                playerHost.setTransitionCover(cached, metadata: metadata)
            } else {
                Task { [weak self] in
                    guard let self else { return }
                    let image = await self.thumbnailPipeline.loadThumbnail(
                        for: item,
                        size: size,
                        displayMetadata: metadata
                    )
                    await MainActor.run {
                        guard self.focusedIndex == index, let image else { return }
                        self.delegate?.playbackCoordinator(self, mountPlayerHostAt: index)
                        self.playerHost.setTransitionCover(image, metadata: metadata)
                    }
                }
            }
        }

        playerHost.applyDisplayMetadata(metadata)
        delegate?.playbackCoordinator(self, showCoverAt: index)
        guard isFeedVisible else { return }
        engine.scheduler.focus(on: index)
    }

    func refreshDisplayLayout(reloadCover: Bool) {
        guard items.indices.contains(focusedIndex) else { return }
        let metadata = metadata(for: items[focusedIndex])
        playerHost.applyDisplayMetadata(metadata)
        delegate?.playbackCoordinator(self, applyDisplayLayoutAt: focusedIndex, reloadCover: reloadCover)
    }

    private func prefetchThumbnails(around index: Int) {
        let size = delegate?.playbackCoordinatorThumbnailSize(self) ?? .zero
        guard size.width > 0, size.height > 0 else { return }
        thumbnailPipeline.prefetch(
            items: items,
            around: index,
            size: size,
            metadataProvider: metadataProvider
        )
    }

    private func presentPlayback(at index: Int, player: AVPlayer) async {
        guard isFeedVisible, items.indices.contains(index), index == focusedIndex else { return }
        delegate?.playbackCoordinator(self, mountPlayerHostAt: index)

        let item = items[index]
        var metadata = metadata(for: item)

        player.isMuted = PlaybackPreferences.isMuted
        playerHost.attach(player: player, displayMetadata: metadata) { [weak self] in
            guard let self else { return }
            self.delegate?.playbackCoordinator(self, crossfadeCoverOutAt: index)
        }

        if VideoAspectCache.shared.needsProbe(for: item.id),
           let playerItem = player.currentItem,
           let probed = await VideoMetadataProbe.probe(playerItem: playerItem) {
            VideoAspectCache.shared.store(id: item.id, metadata: probed, probed: true)
            metadata = self.metadata(for: item)
            playerHost.applyDisplayMetadata(metadata)
        }

        PersonLibraryEngine.shared.attachPlayback(player: player, mediaItem: item)
        VisionLabEngine.shared.attachPlayback(player: player, mediaItem: item, metadata: metadata)
        ContentSafetyEngine.shared.attachPlayback(player: player, mediaItem: item, metadata: metadata)
        AudioAnalysisEngine.shared.attachPlayback(player: player, mediaItem: item)
        highlightExcerptController.resume(player: player, mediaItem: item, index: index)
    }

    func restartHighlightExcerptIfNeeded() {
        guard isFeedVisible,
              HighlightExcerptPreferences.isEnabled,
              items.indices.contains(focusedIndex),
              let player = engine.scheduler.player(for: focusedIndex) else { return }
        let item = items[focusedIndex]
        HighlightExcerptAnalysisPrewarm.shared.enqueueAnalysis(for: item, highPriority: true)
        highlightExcerptController.activate(
            player: player,
            mediaItem: item,
            index: focusedIndex
        )
    }

    func stopHighlightExcerpt() {
        highlightExcerptController.deactivate()
    }

    func playbackScheduler(_ scheduler: PlaybackScheduler, didFocusOn index: Int) {
        prefetchThumbnails(around: index)
        guard items.indices.contains(index) else { return }
        PlaybackCacheStore.shared.scheduleSessionSave(focusItemID: items[index].id)
    }

    func playbackScheduler(_ scheduler: PlaybackScheduler, didBecomeReadyToPlay index: Int, player: AVPlayer) {
        guard isFeedVisible else { return }
        Task { await presentPlayback(at: index, player: player) }
    }

    func playbackScheduler(_ scheduler: PlaybackScheduler, didChangePlaybackState isPlaying: Bool) {}

    func playbackScheduler(_ scheduler: PlaybackScheduler, didFail error: Error, at index: Int) {
        guard index == focusedIndex else { return }
        highlightExcerptController.deactivate()
        playerHost.detach(clearCover: true)
        delegate?.playbackCoordinator(self, showCoverAt: index)
    }

    func playbackScheduler(_ scheduler: PlaybackScheduler, didFinishPlayingAt index: Int) {
        guard isFeedVisible, index == focusedIndex else { return }
        guard !HighlightExcerptPreferences.isEnabled else { return }
        delegate?.playbackCoordinator(self, advanceToNextFrom: index)
    }
}
