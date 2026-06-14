import AVFoundation
import QuartzCore

/// 切换视频时，在 outgoing / incoming 两个 AVPlayer 之间做音频交叉淡入淡出。
@MainActor
final class SwitchAudioCrossfadeController: NSObject {
    private var displayLink: CADisplayLink?
    private weak var outgoing: AVPlayer?
    private weak var incoming: AVPlayer?
    private var startTime: CFTimeInterval = 0
    private var duration: TimeInterval = 1
    private var completion: (() -> Void)?

    var isActive: Bool { displayLink != nil }

    static var crossfadeDuration: TimeInterval {
        min(2.5, max(0.35, PlaybackPreferences.audioCrossfadeDuration))
    }

    func start(
        outgoing: AVPlayer,
        incoming: AVPlayer,
        completion: @escaping () -> Void
    ) {
        cancel(resetVolumeFor: nil)

        self.outgoing = outgoing
        self.incoming = incoming
        self.completion = completion
        self.duration = Self.crossfadeDuration
        self.startTime = CACurrentMediaTime()

        PlaybackVolumeState.shared.setCrossfading(true)
        apply(progress: 0)
        incoming.play()

        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func cancel(resetVolumeFor players: [AVPlayer?]? = nil) {
        displayLink?.invalidate()
        displayLink = nil

        if PlaybackVolumeState.shared.isCrossfading {
            PlaybackVolumeState.shared.setCrossfading(false)
        }

        let resetTargets = players ?? [outgoing, incoming]
        for player in resetTargets {
            guard let player else { continue }
            player.volume = PlaybackVolumeState.shared.effectiveVolume(
                primaryScale: 1,
                muted: PlaybackPreferences.isMuted
            )
        }

        outgoing = nil
        incoming = nil
        completion = nil
    }

    @objc private func tick() {
        guard let outgoing, let incoming else {
            cancel()
            return
        }

        let elapsed = CACurrentMediaTime() - startTime
        let progress = Float(min(1, elapsed / duration))
        apply(progress: progress)

        guard progress >= 1 else { return }

        outgoing.pause()
        outgoing.volume = PlaybackVolumeState.shared.effectiveVolume(
            primaryScale: 1,
            muted: PlaybackPreferences.isMuted
        )
        incoming.volume = PlaybackVolumeState.shared.effectiveVolume(
            primaryScale: 1,
            muted: PlaybackPreferences.isMuted
        )

        let done = completion
        cancel()
        done?()
    }

    private func apply(progress: Float) {
        let muted = PlaybackPreferences.isMuted
        outgoing?.volume = PlaybackVolumeState.shared.effectiveVolume(
            primaryScale: 1 - progress,
            muted: muted
        )
        incoming?.volume = PlaybackVolumeState.shared.effectiveVolume(
            primaryScale: progress,
            muted: muted
        )
    }
}
