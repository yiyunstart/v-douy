import AVFoundation
import Combine
import Foundation
import UIKit

@MainActor
final class AudioAnalysisEngine: NSObject {
    static let shared = AudioAnalysisEngine()

    private weak var overlay: AudioReactiveOverlayView?
    private weak var rhythmOverlay: RhythmTapOverlayView?
    private weak var attachedPlayer: AVPlayer?

    private var profile: AudioAnalysisProfile?
    private var mediaItem: MediaItem?
    private var timeObserver: Any?
    private var displayLink: CADisplayLink?
    private var beatPulse: Float = 0
    private var rhythmScore = 0
    private var didSkipLeadingSilence = false
    private var didApplyVolume = false
    private var currentVolume: Float = 1
    private var targetVolume: Float = 1
    private var analysisTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    var latestSnapshot: AudioPlaybackSnapshot?
    var onSnapshotUpdated: ((AudioPlaybackSnapshot) -> Void)?

    private override init() {
        super.init()
        AudioAnalysisPreferences.preferencesDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.handlePreferencesDidChange()
            }
            .store(in: &cancellables)
    }

    func bind(overlay: AudioReactiveOverlayView, rhythmOverlay: RhythmTapOverlayView) {
        self.overlay = overlay
        self.rhythmOverlay = rhythmOverlay
    }

    func attachPlayback(player: AVPlayer, mediaItem: MediaItem) {
        detachPlaybackObservers()

        attachedPlayer = player
        self.mediaItem = mediaItem
        profile = AudioAnalysisCache.shared.load(mediaItemID: mediaItem.id, item: mediaItem)
        beatPulse = 0
        rhythmScore = 0
        didSkipLeadingSilence = false
        didApplyVolume = false
        latestSnapshot = nil

        guard AudioAnalysisPreferences.shouldRunAnalysis else {
            overlay?.clear()
            rhythmOverlay?.reset()
            return
        }

        rhythmOverlay?.isActive = AudioAnalysisPreferences.rhythmTapGameEnabled
        rhythmOverlay?.onBeatTap = { [weak self] in
            self?.registerRhythmTap()
        }

        loadProfileIfNeeded(for: mediaItem, player: player)
        installTimeObserver(on: player)
        startDisplayLink()
    }

    func detachPlayback() {
        detachPlaybackObservers()
        attachedPlayer = nil
        mediaItem = nil
        profile = nil
        latestSnapshot = nil
        analysisTask?.cancel()
        analysisTask = nil
        overlay?.clear()
        rhythmOverlay?.reset()
    }

    func isSpeechAtCurrentTime() -> Bool {
        guard let snapshot = latestSnapshot else { return false }
        return snapshot.isSpeech
    }

    func currentEnergyLevel() -> Float {
        latestSnapshot?.energy ?? 0
    }

    func currentBeatPulse() -> Float {
        latestSnapshot?.beatPulse ?? 0
    }

    // MARK: - Private

    private func loadProfileIfNeeded(for mediaItem: MediaItem, player: AVPlayer) {
        if profile != nil {
            applyPracticalEffects(player: player)
            return
        }

        analysisTask?.cancel()
        analysisTask = Task { [weak self] in
            guard let self else { return }
            do {
                let asset: AVAsset
                if let item = player.currentItem {
                    asset = item.asset
                } else {
                    asset = try await MediaAssetResolver().resolveAsset(for: mediaItem)
                }

                let analyzed = try await AudioAnalysisService.analyze(asset: asset, mediaItemID: mediaItem.id)
                guard !Task.isCancelled else { return }
                AudioAnalysisCache.shared.store(analyzed, item: mediaItem)

                await MainActor.run { [weak self] in
                    guard let self,
                          self.mediaItem?.id == mediaItem.id else { return }
                    self.profile = analyzed
                    self.applyPracticalEffects(player: player)
                }
            } catch {
                // 分析失败时静默降级，不影响播放。
            }
        }
    }

    private func applyPracticalEffects(player: AVPlayer) {
        guard let profile else { return }

        if AudioAnalysisPreferences.skipLeadingSilenceEnabled,
           !HighlightExcerptPreferences.isEnabled,
           !didSkipLeadingSilence,
           let silenceEnd = profile.leadingSilenceEnd,
           silenceEnd > 0.05 {
            didSkipLeadingSilence = true
            let time = CMTime(seconds: silenceEnd, preferredTimescale: 600)
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        }

        if AudioAnalysisPreferences.loudnessNormalizationEnabled {
            targetVolume = profile.playbackGain
            if AudioAnalysisPreferences.crossVideoVolumeSmoothingEnabled, didApplyVolume {
                // displayLink 会平滑过渡
            } else {
                currentVolume = targetVolume
                applyVolume(to: player)
            }
            didApplyVolume = true
        } else {
            targetVolume = 1
            currentVolume = 1
            applyVolume(to: player)
        }
    }

    private func applyVolume(to player: AVPlayer) {
        PlaybackVolumeState.shared.setTargetVolume(currentVolume)
        guard !PlaybackVolumeState.shared.isCrossfading else { return }
        player.volume = PlaybackVolumeState.shared.effectiveVolume(
            primaryScale: 1,
            muted: PlaybackPreferences.isMuted
        )
    }

    private func installTimeObserver(on player: AVPlayer) {
        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            self?.tick(player: player)
        }
    }

    private func startDisplayLink() {
        displayLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(displayTick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func displayTick() {
        guard let player = attachedPlayer else { return }

        if AudioAnalysisPreferences.crossVideoVolumeSmoothingEnabled,
           AudioAnalysisPreferences.loudnessNormalizationEnabled,
           abs(currentVolume - targetVolume) > 0.01 {
            currentVolume += (targetVolume - currentVolume) * 0.12
            applyVolume(to: player)
        }

        beatPulse *= 0.86
        renderLatestSnapshot(for: player)
    }

    private func tick(player: AVPlayer) {
        guard AudioAnalysisPreferences.shouldRunAnalysis else { return }

        let seconds = CMTimeGetSeconds(player.currentTime())
        guard seconds.isFinite, seconds >= 0 else { return }

        if let profile, profile.isNearBeat(seconds) {
            beatPulse = 1
        }

        renderLatestSnapshot(for: player)
    }

    private func resolveBreathingLevel(at seconds: TimeInterval, profile: AudioAnalysisProfile?) -> Float {
        guard let profile else { return 0 }

        if profile.beatTimes.count < 2 {
            return profile.energyInterpolated(at: seconds)
        }

        let beatEnvelope = profile.beatBreathingEnvelope(at: seconds)
        let flux = profile.energyFlux(at: seconds)
        let melody = profile.melodicAccent(at: seconds)
        return min(1, beatEnvelope * 0.62 + flux * 0.2 + melody * 0.28 + beatPulse * 0.35)
    }

    private func renderLatestSnapshot(for player: AVPlayer) {
        guard AudioAnalysisPreferences.shouldRunAnalysis else { return }

        let seconds = CMTimeGetSeconds(player.currentTime())
        guard seconds.isFinite, seconds >= 0 else { return }

        let duration = max(
            profile?.duration ?? 0,
            CMTimeGetSeconds(player.currentItem?.duration ?? .zero)
        )

        let bands: [Float]
        let energy: Float
        let isBeat: Bool
        let isBassPeak: Bool
        let isSpeech: Bool
        let bpm: Int?
        let beatRegularityScore: Int
        let markers: [Float]
        let resolvedBreathingLevel: Float

        if let profile {
            bands = profile.bandsInterpolated(at: seconds)
            energy = profile.energyInterpolated(at: seconds)
            isBeat = profile.isNearBeat(seconds)
            isBassPeak = profile.isNearBassPeak(seconds)
            isSpeech = profile.isSpeech(at: seconds)
            bpm = profile.bpm
            beatRegularityScore = profile.beatRegularityScore
            markers = profile.highEnergySegments.map { segment in
                guard duration > 0 else { return 0 }
                return Float((segment.start + segment.end) * 0.5 / duration)
            }
            if profile.beatTimes.isEmpty {
                resolvedBreathingLevel = profile.energyInterpolated(at: seconds)
            } else {
                resolvedBreathingLevel = resolveBreathingLevel(at: seconds, profile: profile)
            }
        } else {
            bands = Array(repeating: 0, count: AudioAnalysisProfile.bandCount)
            energy = 0
            isBeat = false
            isBassPeak = false
            isSpeech = false
            bpm = nil
            beatRegularityScore = 0
            markers = []
            resolvedBreathingLevel = 0
        }

        let snapshot = AudioPlaybackSnapshot(
            time: seconds,
            duration: duration,
            bands: bands,
            energy: energy,
            isBeat: isBeat,
            isBassPeak: isBassPeak,
            isSpeech: isSpeech,
            beatPulse: beatPulse,
            breathingLevel: resolvedBreathingLevel,
            bpm: bpm,
            beatRegularityScore: beatRegularityScore,
            highEnergyMarkers: markers,
            rhythmScore: rhythmScore
        )

        latestSnapshot = snapshot
        onSnapshotUpdated?(snapshot)

        overlay?.apply(snapshot: snapshot)
        rhythmOverlay?.updateScore(rhythmScore)
    }

    private func registerRhythmTap() {
        guard let profile, let snapshot = latestSnapshot else { return }
        if profile.isNearBeat(snapshot.time, tolerance: 0.16) {
            rhythmScore += 1
            beatPulse = 1
            rhythmOverlay?.flashSuccess()
        } else {
            rhythmOverlay?.flashMiss()
        }
    }

    private func detachPlaybackObservers() {
        if let timeObserver, let player = attachedPlayer {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        displayLink?.invalidate()
        displayLink = nil
    }

    private func handlePreferencesDidChange() {
        guard let player = attachedPlayer, let mediaItem else {
            overlay?.clear()
            rhythmOverlay?.reset()
            return
        }

        if !AudioAnalysisPreferences.shouldRunAnalysis {
            detachPlayback()
            return
        }

        rhythmOverlay?.isActive = AudioAnalysisPreferences.rhythmTapGameEnabled
        attachPlayback(player: player, mediaItem: mediaItem)
    }
}
