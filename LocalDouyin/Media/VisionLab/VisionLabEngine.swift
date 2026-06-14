import AVFoundation
import Combine
import Foundation
import UIKit
import Vision

struct VisionLabSnapshotPacket {
    let mediaItemID: String
    let generation: Int
    let snapshot: VisionLabFrameSnapshot
    let metadata: VideoDisplayMetadata
    let bodyObservations: [VNHumanBodyPoseObservation]
}

typealias VisionLabSnapshotHandler = @Sendable (VisionLabSnapshotPacket) -> Void

// MARK: - Frame Extraction

private enum VisionLabFrameExtractor {
    private static let maxEdge: CGFloat = 720

    private final class GeneratorCache {
        static let shared = GeneratorCache()
        private var generators: [ObjectIdentifier: AVAssetImageGenerator] = [:]
        private let lock = NSLock()

        func generator(for asset: AVAsset) -> AVAssetImageGenerator {
            lock.lock()
            defer { lock.unlock() }
            let key = ObjectIdentifier(asset)
            if let existing = generators[key] {
                return existing
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.12, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.12, preferredTimescale: 600)
            generator.maximumSize = CGSize(width: 720, height: 720)
            generators[key] = generator
            return generator
        }
    }

    static func extractFrame(from asset: AVAsset, at time: TimeInterval) async throws -> CGImage {
        let generator = GeneratorCache.shared.generator(for: asset)
        let cmTime = CMTime(seconds: time, preferredTimescale: 600)
        let (cgImage, _) = try await generator.image(at: cmTime)
        return cgImage
    }
}

// MARK: - Sampling

final class VisionLabSamplingCoordinator {
    private var timer: Timer?
    private weak var player: AVPlayer?
    private var mediaItem: MediaItem?
    private var metadata: VideoDisplayMetadata = .portraitFillDefault
    private var lastSampleBucket: String?
    private var lastFullSampleBucket: String?
    private var inFlightSample = false
    private var activeGeneration = 0
    private var onSnapshot: VisionLabSnapshotHandler?

    func attach(
        player: AVPlayer,
        mediaItem: MediaItem,
        metadata: VideoDisplayMetadata,
        generation: Int,
        onSnapshot: @escaping VisionLabSnapshotHandler
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self, VisionLabPreferences.shouldRun else { return }
            self.detachOnMain()
            self.activeGeneration = generation
            self.player = player
            self.mediaItem = mediaItem
            self.metadata = metadata
            self.onSnapshot = onSnapshot
            self.lastSampleBucket = nil
            self.lastFullSampleBucket = nil
            self.scheduleTimer()
            self.sampleCurrentFrame(forceFull: true)
        }
    }

    func detach() {
        DispatchQueue.main.async { [weak self] in
            self?.detachOnMain()
        }
    }

    func updateMetadata(_ metadata: VideoDisplayMetadata) {
        DispatchQueue.main.async { [weak self] in
            self?.metadata = metadata
        }
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let interval = VisionLabPreferences.effectiveSamplingInterval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.sampleCurrentFrame(forceFull: false)
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func detachOnMain() {
        timer?.invalidate()
        timer = nil
        player = nil
        mediaItem = nil
        lastSampleBucket = nil
        lastFullSampleBucket = nil
        inFlightSample = false
        onSnapshot = nil
    }

    private func sampleCurrentFrame(forceFull: Bool) {
        guard !inFlightSample,
              VisionLabPreferences.shouldRun,
              let player,
              let mediaItem,
              let item = player.currentItem,
              let handler = onSnapshot else { return }

        let seconds = CMTimeGetSeconds(player.currentTime())
        guard seconds.isFinite, seconds >= 0 else { return }

        let interval = VisionLabPreferences.effectiveSamplingInterval
        let bucket = Int(seconds / interval)
        let sampleKey = "\(mediaItem.id)-\(bucket)"
        guard sampleKey != lastSampleBucket || forceFull else { return }
        lastSampleBucket = sampleKey

        let fullInterval = VisionLabPreferences.effectiveSamplingInterval
        let fullBucket = Int(seconds / fullInterval)
        let fullKey = "\(mediaItem.id)-full-\(fullBucket)"
        let needsFullVision = forceFull
            || lastFullSampleBucket != fullKey
            || !VisionLabPreferences.actionClassifierEnabled
            || VisionLabPreferences.needsHumanRectangles
            || VisionLabPreferences.needsHandPose
            || VisionLabPreferences.needsFaceLandmarks

        if needsFullVision {
            lastFullSampleBucket = fullKey
        }

        let capturedMetadata = metadata
        let capturedMediaItemID = mediaItem.id
        let capturedGeneration = activeGeneration
        inFlightSample = true

        Task {
            defer {
                DispatchQueue.main.async { [weak self] in
                    self?.inFlightSample = false
                }
            }
            guard !Task.isCancelled else { return }
            do {
                let cgImage = try await VisionLabFrameExtractor.extractFrame(
                    from: item.asset,
                    at: seconds
                )

                let result: (snapshot: VisionLabFrameSnapshot, bodyObservations: [VNHumanBodyPoseObservation])
                if needsFullVision {
                    result = try VisionLabDetector.detect(in: cgImage, timestamp: seconds)
                } else {
                    result = try VisionLabDetector.detectBodyOnly(in: cgImage, timestamp: seconds)
                }

                let packet = VisionLabSnapshotPacket(
                    mediaItemID: capturedMediaItemID,
                    generation: capturedGeneration,
                    snapshot: result.snapshot,
                    metadata: capturedMetadata,
                    bodyObservations: result.bodyObservations
                )
                DispatchQueue.main.async {
                    handler(packet)
                }
            } catch {
                // 静默跳过，避免打断播放。
            }
        }
    }
}

// MARK: - Engine

final class VisionLabEngine {
    static let shared = VisionLabEngine()

    private let samplingCoordinator = VisionLabSamplingCoordinator()
    private let motionAnalyzer = VisionLabMotionAnalyzer()
    private let actionClassifier = VisionLabActionClassifier()

    private weak var overlay: VisionLabOverlayView?
    private weak var hud: VisionLabHUDView?

    private weak var attachedPlayer: AVPlayer?
    private var attachedMediaItem: MediaItem?
    private var attachedMetadata: VideoDisplayMetadata = .portraitFillDefault
    private var presentationGeneration = 0

    private var latestSnapshot = VisionLabFrameSnapshot.empty
    private var previousSnapshot = VisionLabFrameSnapshot.empty
    private var snapshotReceivedAt: CFTimeInterval = 0

    private var displayLink: CADisplayLink?
    private var beatPulse: Float = 0
    private var cancellables = Set<AnyCancellable>()

    private init() {
        VisionLabPreferences.preferencesDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.handlePreferencesDidChange()
            }
            .store(in: &cancellables)
    }

    func bind(overlay: VisionLabOverlayView, hud: VisionLabHUDView) {
        self.overlay = overlay
        self.hud = hud
    }

    func applyBeatPulse(_ pulse: Float) {
        beatPulse = pulse
    }

    func attachPlayback(
        player: AVPlayer,
        mediaItem: MediaItem,
        metadata: VideoDisplayMetadata
    ) {
        attachedPlayer = player
        attachedMediaItem = mediaItem
        attachedMetadata = metadata

        guard VisionLabPreferences.shouldRun else {
            clearPresentation()
            return
        }

        beginPresentationSession()
        samplingCoordinator.attach(
            player: player,
            mediaItem: mediaItem,
            metadata: metadata,
            generation: presentationGeneration
        ) { [weak self] packet in
            self?.processSnapshot(packet)
        }
    }

    func detachPlayback() {
        invalidatePresentationSession()
        attachedPlayer = nil
        attachedMediaItem = nil
        samplingCoordinator.detach()
        stopDisplayLink()
        motionAnalyzer.reset()
        actionClassifier.reset()
        clearPresentation()
    }

    func updateDisplayMetadata(_ metadata: VideoDisplayMetadata) {
        attachedMetadata = metadata
        samplingCoordinator.updateMetadata(metadata)
        refreshPresentation(force: true)
    }

    private func processSnapshot(_ packet: VisionLabSnapshotPacket) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard packet.generation == self.presentationGeneration,
                  packet.mediaItemID == self.attachedMediaItem?.id else { return }

            let primaryObservation = packet.bodyObservations.first
            let predictions = self.actionClassifier.ingest(observation: primaryObservation)
            let enriched = self.motionAnalyzer.enrich(
                snapshot: packet.snapshot,
                bodyObservations: packet.bodyObservations,
                actionPredictions: predictions
            )

            self.previousSnapshot = self.latestSnapshot.timestamp > 0 ? self.latestSnapshot : enriched
            self.latestSnapshot = enriched
            self.snapshotReceivedAt = CACurrentMediaTime()
            self.attachedMetadata = packet.metadata
            self.refreshPresentation(force: true)
        }
    }

    private func refreshPresentation(force: Bool = false) {
        let display = interpolatedDisplaySnapshot()
        let pulse = VisionLabPreferences.beatSyncEnabled ? beatPulse : 0
        let effectPhase = CGFloat(CACurrentMediaTime().truncatingRemainder(dividingBy: 1))
        overlay?.update(
            display: display,
            metadata: attachedMetadata,
            beatPulse: pulse,
            effectPhase: effectPhase,
            force: force
        )
        hud?.update(
            snapshot: display.to,
            classifierStatus: actionClassifier.status,
            force: force
        )
    }

    private func interpolatedDisplaySnapshot() -> VisionLabDisplaySnapshot {
        guard VisionLabPreferences.interpolationEnabled,
              previousSnapshot.timestamp > 0,
              latestSnapshot.timestamp > previousSnapshot.timestamp else {
            return VisionLabDisplaySnapshot(from: latestSnapshot, to: latestSnapshot, blend: 1)
        }

        let elapsed = CACurrentMediaTime() - snapshotReceivedAt
        let interval = VisionLabPreferences.effectiveSamplingInterval
        let blend = min(1, max(0, elapsed / interval))
        return VisionLabDisplaySnapshot(from: previousSnapshot, to: latestSnapshot, blend: CGFloat(blend))
    }

    private func needsContinuousPresentationUpdates() -> Bool {
        VisionLabPreferences.interpolationEnabled
            || VisionLabPreferences.beatSyncEnabled
            || VisionLabPreferences.faceEffect.needsAnimation
            || VisionLabPreferences.bodyTorsoEffectsNeedAnimation
    }

    private func syncDisplayLink() {
        if needsContinuousPresentationUpdates(), VisionLabPreferences.shouldRun {
            startDisplayLinkIfNeeded()
        } else {
            stopDisplayLink()
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(displayTick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func displayTick() {
        guard VisionLabPreferences.shouldRun, latestSnapshot.timestamp > 0 else { return }
        refreshPresentation()
    }

    private func beginPresentationSession() {
        presentationGeneration += 1
        motionAnalyzer.reset()
        actionClassifier.reset()
        previousSnapshot = .empty
        latestSnapshot = .empty
        syncDisplayLink()
    }

    private func invalidatePresentationSession() {
        presentationGeneration += 1
    }

    private func pausePresentation() {
        invalidatePresentationSession()
        samplingCoordinator.detach()
        stopDisplayLink()
        motionAnalyzer.reset()
        actionClassifier.reset()
        clearPresentation()
    }

    private func clearPresentation() {
        previousSnapshot = .empty
        latestSnapshot = .empty
        overlay?.clear()
        hud?.clear()
    }

    private func handlePreferencesDidChange() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !VisionLabPreferences.shouldRun {
                self.pausePresentation()
                return
            }
            self.overlay?.refreshTheme()
            self.hud?.refreshTheme()
            guard let player = self.attachedPlayer, let mediaItem = self.attachedMediaItem else {
                self.syncDisplayLink()
                return
            }
            self.attachPlayback(player: player, mediaItem: mediaItem, metadata: self.attachedMetadata)
        }
    }
}
