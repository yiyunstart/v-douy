import AVFoundation
import Combine
import Foundation
import UIKit

typealias ContentSafetyDetectionHandler = @Sendable (ContentSafetyFrameResult, VideoDisplayMetadata) -> Void

// MARK: - Frame Extraction

private enum ContentSafetyFrameExtractor {
    private static let maxEdge: CGFloat = 640

    private final class GeneratorCache {
        static let shared = GeneratorCache()
        private static let maxEdge: CGFloat = 640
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
            generator.maximumSize = CGSize(width: Self.maxEdge, height: Self.maxEdge)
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

final class ContentSafetySamplingCoordinator {
    private var timer: Timer?
    private weak var player: AVPlayer?
    private var mediaItem: MediaItem?
    private var metadata: VideoDisplayMetadata = .portraitFillDefault
    private var lastSampleBucket: String?
    private var inFlightSample = false
    private var onDetection: ContentSafetyDetectionHandler?

    func attach(
        player: AVPlayer,
        mediaItem: MediaItem,
        metadata: VideoDisplayMetadata,
        onDetection: @escaping ContentSafetyDetectionHandler
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self, ContentSafetyPreferences.shouldRun else { return }
            self.detachOnMain()
            self.player = player
            self.mediaItem = mediaItem
            self.metadata = metadata
            self.onDetection = onDetection
            self.lastSampleBucket = nil
            self.scheduleTimer()
            self.sampleCurrentFrame(force: true)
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
        let interval = ContentSafetyPreferences.samplingInterval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.sampleCurrentFrame(force: false)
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
        inFlightSample = false
        onDetection = nil
    }

    private func sampleCurrentFrame(force: Bool) {
        guard !inFlightSample,
              ContentSafetyPreferences.shouldRun,
              let player,
              let mediaItem,
              let item = player.currentItem,
              let handler = onDetection else { return }

        let seconds = CMTimeGetSeconds(player.currentTime())
        guard seconds.isFinite, seconds >= 0 else { return }

        let interval = ContentSafetyPreferences.samplingInterval
        let bucket = Int(seconds / interval)
        let sampleKey = "\(mediaItem.id)-\(bucket)"
        guard sampleKey != lastSampleBucket || force else { return }
        lastSampleBucket = sampleKey

        let capturedMetadata = metadata
        inFlightSample = true

        Task {
            defer {
                DispatchQueue.main.async { [weak self] in
                    self?.inFlightSample = false
                }
            }
            guard !Task.isCancelled else { return }
            do {
                let cgImage = try await ContentSafetyFrameExtractor.extractFrame(
                    from: item.asset,
                    at: seconds
                )
                let result = await ContentSafetyDetectionRunner.analyze(
                    cgImage: cgImage,
                    timestamp: seconds
                )
                DispatchQueue.main.async {
                    handler(result, capturedMetadata)
                }
            } catch {
                let result = ContentSafetyFrameResult(
                    timestamp: seconds,
                    imageSize: .zero,
                    detections: [],
                    modelReady: NudeNetDetector.shared.isModelReady,
                    statusMessage: NudeNetDetector.shared.statusMessage
                )
                DispatchQueue.main.async {
                    handler(result, capturedMetadata)
                }
            }
        }
    }
}

// MARK: - Detection Runner

private enum ContentSafetyDetectionRunner {
    static func analyze(cgImage: CGImage, timestamp: TimeInterval) async -> ContentSafetyFrameResult {
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)

        do {
            let detections = try NudeNetDetector.shared.detect(in: cgImage)
            return ContentSafetyFrameResult(
                timestamp: timestamp,
                imageSize: imageSize,
                detections: detections.sorted { $0.confidence > $1.confidence },
                modelReady: NudeNetDetector.shared.isModelReady,
                statusMessage: NudeNetDetector.shared.statusMessage
            )
        } catch {
            return ContentSafetyFrameResult(
                timestamp: timestamp,
                imageSize: imageSize,
                detections: [],
                modelReady: NudeNetDetector.shared.isModelReady,
                statusMessage: NudeNetDetector.shared.statusMessage
            )
        }
    }
}

// MARK: - Engine

final class ContentSafetyEngine {
    static let shared = ContentSafetyEngine()

    private let samplingCoordinator = ContentSafetySamplingCoordinator()
    private let detectionTracker = ContentSafetyDetectionTracker()
    private weak var overlay: ContentSafetyOverlayView?

    private weak var attachedPlayer: AVPlayer?
    private var attachedMediaItem: MediaItem?
    private var attachedMetadata: VideoDisplayMetadata = .portraitFillDefault

    private var displayLink: CADisplayLink?
    private var cancellables = Set<AnyCancellable>()

    private init() {
        ContentSafetyPreferences.preferencesDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.handlePreferencesDidChange()
            }
            .store(in: &cancellables)
    }

    func bind(overlay: ContentSafetyOverlayView) {
        self.overlay = overlay
    }

    func attachPlayback(
        player: AVPlayer,
        mediaItem: MediaItem,
        metadata: VideoDisplayMetadata
    ) {
        attachedPlayer = player
        attachedMediaItem = mediaItem
        attachedMetadata = metadata

        guard ContentSafetyPreferences.shouldRun else {
            clearPresentation()
            return
        }

        detectionTracker.reset()
        samplingCoordinator.attach(
            player: player,
            mediaItem: mediaItem,
            metadata: metadata
        ) { [weak self] result, metadata in
            self?.processResult(result, metadata: metadata)
        }
        startDisplayLinkIfNeeded()
    }

    func detachPlayback() {
        attachedPlayer = nil
        attachedMediaItem = nil
        samplingCoordinator.detach()
        stopDisplayLink()
        detectionTracker.reset()
        overlay?.clear()
    }

    func updateDisplayMetadata(_ metadata: VideoDisplayMetadata) {
        attachedMetadata = metadata
        samplingCoordinator.updateMetadata(metadata)
        refreshPresentation()
    }

    private func processResult(_ result: ContentSafetyFrameResult, metadata: VideoDisplayMetadata) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.detectionTracker.ingest(result)
            self.refreshPresentation(metadata: metadata)
            self.startDisplayLinkIfNeeded()
        }
    }

    private func refreshPresentation(metadata: VideoDisplayMetadata? = nil) {
        let metadata = metadata ?? attachedMetadata
        let phase = CGFloat(CACurrentMediaTime().truncatingRemainder(dividingBy: 1))
        overlay?.update(
            presentation: detectionTracker.presentation(),
            metadata: metadata,
            effectPhase: phase
        )
    }

    private func clearPresentation() {
        detectionTracker.reset()
        overlay?.clear()
    }

    private func syncDisplayLink() {
        if ContentSafetyPreferences.shouldRun {
            startDisplayLinkIfNeeded()
        } else {
            stopDisplayLink()
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, ContentSafetyPreferences.shouldRun else { return }
        let link = CADisplayLink(target: self, selector: #selector(displayTick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func displayTick() {
        refreshPresentation()
    }

    private func handlePreferencesDidChange() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !ContentSafetyPreferences.shouldRun {
                self.detachPlayback()
                return
            }
            guard let player = self.attachedPlayer, let mediaItem = self.attachedMediaItem else {
                self.syncDisplayLink()
                return
            }
            self.attachPlayback(player: player, mediaItem: mediaItem, metadata: self.attachedMetadata)
        }
    }
}
