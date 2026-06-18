import AVFoundation
import Combine
import Foundation
import UIKit

typealias ContentSafetyDetectionHandler = @Sendable (ContentSafetyFrameResult, VideoDisplayMetadata) -> Void

// MARK: - Sampling

final class ContentSafetySamplingCoordinator {
    private weak var player: AVPlayer?
    private var mediaItem: MediaItem?
    private var metadata: VideoDisplayMetadata = .portraitFillDefault
    private var lastPresentedBucket: Int?
    private var lastRealtimeBucketKey: String?
    private var inFlightSample = false
    private var resampleWhenIdle = false
    private var onDetection: ContentSafetyDetectionHandler?
    private var timeline: ContentSafetyTimeline?
    private var timelineDirty = false
    private let frameCapture = PlaybackVideoFrameCapture()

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
            self.lastPresentedBucket = nil
            self.lastRealtimeBucketKey = nil
            self.timeline = ContentSafetyAnalysisCache.shared.load(mediaItemID: mediaItem.id, item: mediaItem)
            self.timelineDirty = false
            self.frameCapture.attach(to: player)
            self.tickPlayback(force: true)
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

    /// 由 `CADisplayLink` 驱动：有缓存则按桶读缓存，无缓存则按设置采样间隔实时检测。
    func tickPlayback(force: Bool = false) {
        guard ContentSafetyPreferences.shouldRun,
              let player,
              let mediaItem,
              let item = player.currentItem,
              let handler = onDetection else { return }

        let seconds = CMTimeGetSeconds(player.currentTime())
        guard seconds.isFinite, seconds >= 0 else { return }

        if let timeline, let cachedBucket = timeline.bucket(containing: seconds) {
            let cacheInterval = timeline.bucketInterval
            guard cacheInterval > 0 else { return }
            let bucketIndex = Int(floor(seconds / cacheInterval))
            if force || lastPresentedBucket != bucketIndex {
                lastPresentedBucket = bucketIndex
                handler(Self.frameResult(from: cachedBucket, timestamp: seconds), metadata)
            }
            return
        }

        let interval = ContentSafetyPreferences.samplingInterval
        guard interval > 0 else { return }

        let bucketIndex = Int(floor(seconds / interval))

        let sampleKey = "\(mediaItem.id)-\(bucketIndex)"
        guard force || sampleKey != lastRealtimeBucketKey else { return }

        if inFlightSample {
            resampleWhenIdle = true
            return
        }

        lastRealtimeBucketKey = sampleKey
        lastPresentedBucket = bucketIndex

        let capturedMetadata = metadata
        let capturedPlayer = player
        let capturedItem = mediaItem
        let capturedSeconds = seconds

        inFlightSample = true

        Task {
            defer {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.inFlightSample = false
                    if self.resampleWhenIdle {
                        self.resampleWhenIdle = false
                        self.lastRealtimeBucketKey = nil
                        self.tickPlayback(force: false)
                    }
                }
            }
            guard !Task.isCancelled else { return }
            do {
                let cgImage = try await Self.extractPlaybackFrame(
                    player: capturedPlayer,
                    mediaItem: capturedItem,
                    playerItem: item,
                    at: capturedSeconds,
                    frameCapture: frameCapture
                )
                let result = await ContentSafetyDetectionRunner.analyze(
                    cgImage: cgImage,
                    timestamp: capturedSeconds
                )
                await MainActor.run { [weak self] in
                    self?.recordDetection(result, mediaItem: capturedItem)
                }
                DispatchQueue.main.async {
                    handler(result, capturedMetadata)
                }
            } catch {
                let result = ContentSafetyFrameResult(
                    timestamp: capturedSeconds,
                    imageSize: .zero,
                    detections: [],
                    modelReady: NudeNetDetector.shared.isModelReady,
                    statusMessage: NudeNetDetector.shared.statusMessage
                )
                await MainActor.run { [weak self] in
                    self?.recordDetection(result, mediaItem: capturedItem)
                }
                DispatchQueue.main.async {
                    handler(result, capturedMetadata)
                }
            }
        }
    }

    private func detachOnMain() {
        flushTimelineIfNeeded()
        frameCapture.detach()
        player = nil
        mediaItem = nil
        timeline = nil
        timelineDirty = false
        lastPresentedBucket = nil
        lastRealtimeBucketKey = nil
        inFlightSample = false
        resampleWhenIdle = false
        onDetection = nil
    }

    private static func extractPlaybackFrame(
        player: AVPlayer,
        mediaItem: MediaItem,
        playerItem: AVPlayerItem,
        at seconds: TimeInterval,
        frameCapture: PlaybackVideoFrameCapture
    ) async throws -> CGImage {
        let cmTime = CMTime(seconds: seconds, preferredTimescale: 600)
        if let image = frameCapture.copyFrame(at: cmTime) {
            return image
        }
        return try await VisionFrameBus.shared.frame(for: mediaItem.id, asset: playerItem.asset, at: seconds)
    }

    private func recordDetection(_ result: ContentSafetyFrameResult, mediaItem: MediaItem) {
        let interval = ContentSafetyPreferences.samplingInterval
        guard interval > 0 else { return }

        let bucketIndex = Int(floor(result.timestamp / interval))
        let bucketTime = TimeInterval(bucketIndex) * interval
        let bucket = ContentSafetyBucket(
            time: bucketTime,
            imageWidth: Int(result.imageSize.width),
            imageHeight: Int(result.imageSize.height),
            detections: result.detections.map(CachedNsfwDetection.init)
        )

        if timeline == nil {
            let duration = CMTimeGetSeconds(player?.currentItem?.duration ?? .zero)
            timeline = ContentSafetyTimeline(
                mediaItemID: mediaItem.id,
                duration: duration.isFinite && duration > 0 ? duration : 0,
                bucketInterval: interval,
                cacheSchemaVersion: ContentSafetyTimeline.cacheSchemaVersion,
                modelVersion: ContentSafetyModelVersion.current,
                preferencesHash: ContentSafetyPreferences.analysisCacheHash,
                buckets: []
            )
        }

        if var current = timeline {
            current.upsertBucket(bucket)
            timeline = current
        }
        timelineDirty = true
        flushTimelineIfNeeded()
    }

    private func flushTimelineIfNeeded() {
        guard timelineDirty, let timeline, let mediaItem else { return }
        ContentSafetyAnalysisCache.shared.store(timeline, item: mediaItem)
        timelineDirty = false
    }

    private static func frameResult(from bucket: ContentSafetyBucket, timestamp: TimeInterval) -> ContentSafetyFrameResult {
        ContentSafetyFrameResult(
            timestamp: timestamp,
            imageSize: CGSize(width: bucket.imageWidth, height: bucket.imageHeight),
            detections: bucket.detections.map(\.nsfwDetection),
            modelReady: NudeNetDetector.shared.isModelReady,
            statusMessage: NudeNetDetector.shared.statusMessage
        )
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
        samplingCoordinator.tickPlayback()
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
