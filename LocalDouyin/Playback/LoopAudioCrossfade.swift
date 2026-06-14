import AVFoundation
import Foundation

struct LoopCrossfadeSlotState {
    var helper: AVPlayer?
    var timeObserver: Any?
    weak var primaryPlayer: AVPlayer?
    var isCrossfading = false
}

/// 重复播放时，在结尾与开头之间做双播放器音频交叉淡入淡出。
@MainActor
enum LoopAudioCrossfade {
    static var crossfadeDuration: TimeInterval {
        min(2.5, max(0.35, PlaybackPreferences.audioCrossfadeDuration))
    }

    static func shouldCrossfade(duration: TimeInterval) -> Bool {
        PlaybackPreferences.endBehavior == .repeatCurrent
            && PlaybackPreferences.loopAudioCrossfadeEnabled
            && duration.isFinite
            && duration > crossfadeDuration * 2
    }

    static func helperPlayer(for state: inout LoopCrossfadeSlotState) -> AVPlayer {
        if let helper = state.helper {
            return helper
        }
        let helper = AVPlayer()
        helper.actionAtItemEnd = .pause
        helper.automaticallyWaitsToMinimizeStalling = false
        helper.isMuted = PlaybackPreferences.isMuted
        state.helper = helper
        return helper
    }

    static func begin(
        state: inout LoopCrossfadeSlotState,
        primary: AVPlayer,
        item: AVPlayerItem
    ) {
        guard !state.isCrossfading else { return }

        let helper = helperPlayer(for: &state)
        if helper.currentItem?.asset !== item.asset {
            helper.replaceCurrentItem(with: AVPlayerItem(asset: item.asset))
        }

        helper.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        helper.play()
        state.isCrossfading = true
        PlaybackVolumeState.shared.setCrossfading(true)
        applyProgress(0, state: &state, primary: primary, helper: helper)
    }

    static func applyProgress(
        _ progress: Float,
        state: inout LoopCrossfadeSlotState,
        primary: AVPlayer,
        helper: AVPlayer
    ) {
        let clamped = min(1, max(0, progress))
        let muted = PlaybackPreferences.isMuted
        primary.volume = PlaybackVolumeState.shared.effectiveVolume(primaryScale: 1 - clamped, muted: muted)
        helper.volume = PlaybackVolumeState.shared.effectiveVolume(primaryScale: clamped, muted: muted)
        _ = state
    }

    static func finish(
        state: inout LoopCrossfadeSlotState,
        primary: AVPlayer?
    ) {
        state.isCrossfading = false
        PlaybackVolumeState.shared.setCrossfading(false)

        if let helper = state.helper {
            helper.pause()
            helper.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            helper.volume = 0
        }

        guard let primary else { return }
        primary.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        primary.volume = PlaybackVolumeState.shared.effectiveVolume(primaryScale: 1, muted: PlaybackPreferences.isMuted)
        primary.play()
    }

    static func cancel(state: inout LoopCrossfadeSlotState, primary: AVPlayer?) {
        guard state.isCrossfading else { return }
        finish(state: &state, primary: primary)
    }

    static func teardown(state: inout LoopCrossfadeSlotState) {
        if state.isCrossfading {
            PlaybackVolumeState.shared.setCrossfading(false)
        }
        if let observer = state.timeObserver, let primary = state.primaryPlayer {
            primary.removeTimeObserver(observer)
        }
        state.timeObserver = nil
        state.primaryPlayer = nil
        state.isCrossfading = false
        state.helper?.pause()
        state.helper?.replaceCurrentItem(with: nil)
        state.helper = nil
    }
}
