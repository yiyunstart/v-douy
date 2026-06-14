import Foundation

/// 全局唯一播放引擎：双 Feed Tab 共享同一套 PlayerPool / PrewarmPipeline。
@MainActor
final class PlaybackEngine {
    static let shared = PlaybackEngine()

    let scheduler: PlaybackScheduler

    private weak var activeDelegate: PlaybackSchedulerDelegate?

    private init() {
        scheduler = PlaybackScheduler()
    }

    func activate(
        delegate: PlaybackSchedulerDelegate,
        items: [MediaItem],
        focusIndex: Int
    ) {
        activeDelegate = delegate
        scheduler.delegate = delegate
        scheduler.setMuted(PlaybackPreferences.isMuted)
        guard !items.isEmpty else {
            scheduler.stop()
            return
        }
        let index = min(max(focusIndex, 0), items.count - 1)
        scheduler.updateItems(items)
        scheduler.focus(on: index)
    }

    func suspend() {
        scheduler.stop()
        activeDelegate = nil
        scheduler.delegate = nil
    }

    var isActive: Bool {
        activeDelegate != nil
    }
}
