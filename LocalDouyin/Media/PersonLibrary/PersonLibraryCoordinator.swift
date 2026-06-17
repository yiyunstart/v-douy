import AVFoundation
import Combine
import Foundation
import os
import UIKit

// MARK: - Logger

enum PersonLibraryLog {
    static let logger = Logger(subsystem: "com.qitengfei.LocalDouyin", category: "PersonLibrary")
}

// MARK: - Indexing Queue

actor PersonLibraryIndexingQueue {
    enum Priority: Int, Comparable {
        case background = 0
        case playback = 1

        static func < (lhs: Priority, rhs: Priority) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    struct Job: Identifiable {
        enum WorkKind: Sendable {
            /// 抽帧：阶段一缓存 / 阶段二联扫
            case frameScan
            /// 阶段二：仅对已缓存头像做人脸识别
            case recognitionFromCache
        }

        let id = UUID()
        let mediaItem: MediaItem
        let timestamps: [TimeInterval]
        let priority: Priority
        var workKind: WorkKind = .frameScan
        /// 播放采样已抽好的帧，避免与后台任务并行争用 ML。
        var prefetchedFrame: CGImage? = nil
    }

    private var pending: [Job] = []
    private var isProcessing = false
    private var isDraining = false
    private var playbackActive = false

    func enqueue(_ job: Job) {
        pending.removeAll { $0.mediaItem.id == job.mediaItem.id && $0.priority < job.priority }
        if let index = pending.firstIndex(where: { $0.mediaItem.id == job.mediaItem.id }) {
            if job.priority > pending[index].priority {
                pending[index] = job
            }
        } else {
            pending.append(job)
        }
        pending.sort { $0.priority > $1.priority }
    }

    func dequeue() -> Job? {
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst()
    }

    func clearBackgroundJobs() {
        pending.removeAll { $0.priority == .background }
    }

    func setPlaybackActive(_ active: Bool) {
        playbackActive = active
    }

    func setProcessing(_ value: Bool) {
        isProcessing = value
    }

    var hasWork: Bool {
        !pending.isEmpty
    }

    func pendingCount() -> Int {
        pending.count
    }

    func runDrainLoop(processJob: (Job) async -> Void) async {
        guard !isDraining else { return }
        isDraining = true
        defer {
            isDraining = false
            Task { @MainActor in
                PersonLibraryEngine.shared.notifyIndexingProgressDidChange()
            }
        }

        while let job = dequeueRunnable() {
            guard PersonLibraryPreferences.isEnabled else { break }

            setProcessing(true)
            await processJob(job)
            setProcessing(false)
        }
    }

    private func dequeueRunnable() -> Job? {
        guard !pending.isEmpty else { return nil }

        if let playbackIndex = pending.firstIndex(where: { $0.priority == .playback }) {
            return pending.remove(at: playbackIndex)
        }

        guard PersonLibraryPreferences.backgroundIndexingEnabled, !playbackActive else {
            return nil
        }

        guard let backgroundIndex = pending.firstIndex(where: { $0.priority == .background }) else {
            return nil
        }
        return pending.remove(at: backgroundIndex)
    }
}

// MARK: - Pipeline

final class FaceIndexingPipeline {
    private let store: PersonLibraryStore
    private let photoRepository = PhotoLibraryRepository()
    private let accessManager = BookmarkAccessManager.shared
    private let bookmarkStorage = BookmarkStorage()

    private var sessions: [String: VideoFaceSession] = [:]
    private var portraitSessions: [String: PortraitCacheSession] = [:]
    private let sessionLock = NSLock()

    init(store: PersonLibraryStore = .shared) {
        self.store = store
    }

    private func sessionKey(mediaItemID: String, path: PersonLibraryIndexingPath) -> String {
        "\(mediaItemID)|\(path.rawValue)"
    }

    private func session(for mediaItem: MediaItem, path: PersonLibraryIndexingPath) -> VideoFaceSession {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        let key = sessionKey(mediaItemID: mediaItem.id, path: path)
        if let existing = sessions[key] {
            return existing
        }
        let created = VideoFaceSession(
            mediaItemID: mediaItem.id,
            path: path,
            samplingInterval: PersonLibraryPreferences.faceSamplingInterval
        )
        sessions[key] = created
        return created
    }

    private func portraitSession(for mediaItem: MediaItem, path: PersonLibraryIndexingPath) -> PortraitCacheSession {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        let key = sessionKey(mediaItemID: mediaItem.id, path: path)
        if let existing = portraitSessions[key] {
            return existing
        }
        let created = PortraitCacheSession(mediaItemID: mediaItem.id)
        portraitSessions[key] = created
        return created
    }

    func finalizeSession(
        for mediaItem: MediaItem,
        path: PersonLibraryIndexingPath,
        sampledFrameCount: Int
    ) throws {
        sessionLock.lock()
        let key = sessionKey(mediaItemID: mediaItem.id, path: path)
        let recognitionSession = sessions.removeValue(forKey: key)
        let portraitSession = portraitSessions.removeValue(forKey: key)
        sessionLock.unlock()

        if PersonLibraryPreferences.portraitCachingEnabled,
           !store.isPortraitCached(mediaItem.id) {
            let faceSlots = portraitSession?.allSlots() ?? []
            let fallbackFrame = faceSlots.isEmpty ? portraitSession?.bestFallbackFrame() : nil
            if faceSlots.isEmpty, fallbackFrame == nil {
                try store.markPortraitCacheAttemptComplete(mediaItem.id, frameCount: sampledFrameCount)
            } else {
                try store.finalizePortraitCache(
                    for: mediaItem,
                    faceSlots: faceSlots,
                    fallbackFrame: fallbackFrame,
                    sampledFrameCount: sampledFrameCount,
                    path: path
                )
            }
        }

        if PersonLibraryPreferences.faceRecognitionEnabled,
           !store.isMediaIndexed(mediaItem.id) {
            if let recognitionSession {
                let audioProfile = AudioAnalysisCache.shared.load(mediaItemID: mediaItem.id)
                let representatives = recognitionSession.finalize(
                    mode: VideoIndexingPolicy.indexingMode,
                    audioProfile: audioProfile
                )
                try store.finalizeVideoIdentity(
                    for: mediaItem,
                    representatives: representatives,
                    sampledFrameCount: sampledFrameCount,
                    path: path
                )
                logRecognitionFinalize(
                    mediaItem: mediaItem,
                    path: path,
                    sampledFrameCount: sampledFrameCount,
                    ingestedFaceCount: recognitionSession.ingestedFaceCount,
                    representativeCount: representatives.count
                )
            } else if store.isPortraitCached(mediaItem.id) {
                try store.recognizeFromPortraitCache(for: mediaItem)
            }
        }
    }

    private func logRecognitionFinalize(
        mediaItem: MediaItem,
        path: PersonLibraryIndexingPath,
        sampledFrameCount: Int,
        ingestedFaceCount: Int,
        representativeCount: Int
    ) {
        if representativeCount == 0, ingestedFaceCount > 0 {
            let message =
                "扫 \(sampledFrameCount) 帧，入库 \(ingestedFaceCount) 张脸，但无稳定 track（\(path.rawValue)）"
            PersonLibraryDiagnostics.recordFailure(
                mediaItem: mediaItem,
                stage: .faceAnalysis,
                message: message
            )
            PersonLibraryLog.logger.warning(
                "\(mediaItem.id, privacy: .public): \(message, privacy: .public)"
            )
        } else if representativeCount > 0 {
            PersonLibraryLog.logger.info(
                "Indexed \(mediaItem.id, privacy: .public) with \(representativeCount) person(s) via \(path.rawValue, privacy: .public)"
            )
        }
    }

    /// 仅阶段二：已有头像缓存时做人脸识别。
    func processRecognitionFromCache(mediaItem: MediaItem) async {
        guard PersonLibraryPreferences.faceRecognitionEnabled,
              store.isPortraitCached(mediaItem.id),
              !store.isMediaIndexed(mediaItem.id) else { return }

        do {
            try store.recognizeFromPortraitCache(for: mediaItem)
        } catch {
            PersonLibraryDiagnostics.recordFailure(
                mediaItem: mediaItem,
                stage: .faceAnalysis,
                error: error
            )
        }
    }

    func process(mediaItem: MediaItem, timestamps: [TimeInterval], workKind: PersonLibraryIndexingQueue.Job.WorkKind = .frameScan) async {
        guard PersonLibraryPreferences.isEnabled else { return }
        guard !store.isMediaProcessingComplete(mediaItem.id) else { return }

        if workKind == .recognitionFromCache {
            await processRecognitionFromCache(mediaItem: mediaItem)
            return
        }

        if PersonLibraryPreferences.faceRecognitionEnabled,
           PersonLibraryPreferences.portraitCachingEnabled,
           store.isPortraitCached(mediaItem.id),
           !store.isMediaIndexed(mediaItem.id) {
            await processRecognitionFromCache(mediaItem: mediaItem)
            return
        }

        let needsFrameScan =
            (PersonLibraryPreferences.portraitCachingEnabled && !store.isPortraitCached(mediaItem.id))
            || (PersonLibraryPreferences.faceRecognitionEnabled
                && !store.isMediaIndexed(mediaItem.id)
                && !store.isPortraitCached(mediaItem.id))

        guard needsFrameScan else {
            if PersonLibraryPreferences.faceRecognitionEnabled,
               store.isPortraitCached(mediaItem.id),
               !store.isMediaIndexed(mediaItem.id) {
                await processRecognitionFromCache(mediaItem: mediaItem)
            }
            return
        }

        var sampledFrameCount = 0
        store.beginBatchIngest()
        defer {
            store.endBatchIngest()
            try? finalizeSession(
                for: mediaItem,
                path: .background,
                sampledFrameCount: sampledFrameCount
            )
            if PersonLibraryPreferences.faceRecognitionEnabled,
               store.isPortraitCached(mediaItem.id),
               !store.isMediaIndexed(mediaItem.id) {
                Task { await self.processRecognitionFromCache(mediaItem: mediaItem) }
            }
        }

        var activeFilesystemScope: URL?

        do {
            let asset = try await resolveAVAsset(for: mediaItem, activeScope: &activeFilesystemScope)
            let sampleTimestamps = await resolvedTimestamps(
                for: mediaItem,
                asset: asset,
                proposed: timestamps
            )

            do {
                let frames = try await VideoFaceFrameExtractor.extractFrames(from: asset, at: sampleTimestamps)
                sampledFrameCount = frames.count

                for (time, cgImage) in frames {
                    if Task.isCancelled { break }
                    if store.isMediaProcessingComplete(mediaItem.id) { break }

                    do {
                        _ = try await processVideoFrame(
                            cgImage: cgImage,
                            mediaItem: mediaItem,
                            timestamp: time,
                            path: .background
                        )
                    } catch {
                        PersonLibraryDiagnostics.recordFailure(
                            mediaItem: mediaItem,
                            stage: .faceAnalysis,
                            error: error
                        )
                        PersonLibraryLog.logger.error(
                            "Face analysis failed for \(mediaItem.id, privacy: .public) @ \(time): \(error.localizedDescription, privacy: .public)"
                        )
                    }
                }
            } catch {
                PersonLibraryDiagnostics.recordFailure(
                    mediaItem: mediaItem,
                    stage: .extractFrames,
                    error: error
                )
                PersonLibraryLog.logger.error(
                    "Frame extraction failed for \(mediaItem.id, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
        } catch {
            PersonLibraryDiagnostics.recordFailure(
                mediaItem: mediaItem,
                stage: .loadVideo,
                error: error
            )
            PersonLibraryLog.logger.error(
                "Indexing failed for \(mediaItem.id, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }

        if let activeFilesystemScope {
            accessManager.endAccess(activeFilesystemScope)
        }
    }

    func completeIndexingAttemptIfNeeded(mediaItem: MediaItem, sampledFrameCount: Int) {
        guard !store.isMediaProcessingComplete(mediaItem.id) else { return }
        for path in [PersonLibraryIndexingPath.playback, .background] {
            sessionLock.lock()
            let key = sessionKey(mediaItemID: mediaItem.id, path: path)
            let hasSession = sessions[key] != nil || portraitSessions[key] != nil
            sessionLock.unlock()
            if hasSession {
                try? finalizeSession(for: mediaItem, path: path, sampledFrameCount: sampledFrameCount)
            }
        }
        guard !store.isMediaProcessingComplete(mediaItem.id) else { return }
        if PersonLibraryPreferences.portraitCachingEnabled, !store.isPortraitCached(mediaItem.id) {
            try? store.markPortraitCacheAttemptComplete(mediaItem.id, frameCount: sampledFrameCount)
        }
        if PersonLibraryPreferences.faceRecognitionEnabled, !store.isMediaIndexed(mediaItem.id) {
            do {
                try store.markMediaIndexingAttemptComplete(mediaItem.id, frameCount: sampledFrameCount)
            } catch {
                PersonLibraryLog.logger.error(
                    "Failed to mark indexing attempt for \(mediaItem.id, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }

    func clearSessionTracking(for mediaItemID: String) {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        sessions.removeValue(forKey: sessionKey(mediaItemID: mediaItemID, path: .playback))
        sessions.removeValue(forKey: sessionKey(mediaItemID: mediaItemID, path: .background))
        portraitSessions.removeValue(forKey: sessionKey(mediaItemID: mediaItemID, path: .playback))
        portraitSessions.removeValue(forKey: sessionKey(mediaItemID: mediaItemID, path: .background))
    }

    /// 处理单帧：阶段一仅裁切缓存；阶段二不在抽帧路径联跑（走缓存后单次识别）。
    @discardableResult
    func processVideoFrame(
        cgImage: CGImage,
        mediaItem: MediaItem,
        timestamp: TimeInterval,
        path: PersonLibraryIndexingPath = .playback
    ) async throws -> Bool {
        if Task.isCancelled { return store.isMediaProcessingComplete(mediaItem.id) }
        if store.isMediaProcessingComplete(mediaItem.id) { return true }

        let portraitStageActive =
            PersonLibraryPreferences.portraitCachingEnabled
            && !store.isPortraitCached(mediaItem.id)
        // 开启头像缓存后，识别只在 finalize / recognizeFromPortraitCache 跑，不在每帧联扫。
        let runInlineRecognition =
            PersonLibraryPreferences.faceRecognitionEnabled
            && !store.isMediaIndexed(mediaItem.id)
            && !PersonLibraryPreferences.portraitCachingEnabled

        let detector: FaceDetectorProtocol = portraitStageActive
            ? VisionFaceDetector()
            : FaceDetectorFactory.makeDetector()
        let detections = try detector.detectFaces(in: cgImage)
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        let ranked = FaceQualityGate.rankDetections(detections, imageSize: imageSize)

        let bucket = FaceQualityGate.samplingBucket(
            for: timestamp,
            interval: PersonLibraryPreferences.faceSamplingInterval
        )

        if ranked.isEmpty {
            if portraitStageActive,
               let fallback = PortraitCachingPipeline.makeFallbackFrame(
                   cgImage: cgImage,
                   timestamp: timestamp,
                   bucketIndex: bucket
               ) {
                let result = portraitSession(for: mediaItem, path: path).ingestFallback(fallback)
                if result.shouldPublish {
                    store.publishPortraitDraft(
                        mediaItemID: mediaItem.id,
                        slotID: result.slotID,
                        candidate: fallback,
                        eligibleForRecognition: false
                    )
                }
                return true
            }
            return false
        }

        var portraitIngested = 0
        var recognitionIngested = 0
        let faceLimit = portraitStageActive || runInlineRecognition
            ? VideoIndexingPolicy.maxFacesPerFrame
            : ranked.count

        for scored in ranked.prefix(faceLimit) {
            var portraitCandidate: PortraitCachingPipeline.Candidate?

            if PersonLibraryPreferences.portraitCachingEnabled,
               !store.isPortraitCached(mediaItem.id) {
                if let candidate = PortraitCachingPipeline.processFace(
                    cgImage: cgImage,
                    scored: scored,
                    timestamp: timestamp,
                    bucketIndex: bucket
                ) {
                    let result = portraitSession(for: mediaItem, path: path).ingest(candidate)
                    if result.shouldPublish {
                        store.publishPortraitDraft(
                            mediaItemID: mediaItem.id,
                            slotID: result.slotID,
                            candidate: candidate
                        )
                    }
                    portraitCandidate = candidate
                    portraitIngested += 1
                }
            }

            if runInlineRecognition {
                do {
                    let observation: IndexedFaceObservation
                    if let candidate = portraitCandidate {
                        observation = try FaceEmbeddingPipeline.processPortraitCrop(
                            portraitCGImage: candidate.portraitCGImage,
                            originalBoundingBox: candidate.boundingBox,
                            timestamp: timestamp,
                            qualityMetrics: scored.metrics,
                            bucketIndex: bucket
                        )
                    } else if let candidate = PortraitCachingPipeline.processFace(
                        cgImage: cgImage,
                        scored: scored,
                        timestamp: timestamp,
                        bucketIndex: bucket
                    ) {
                        observation = try FaceEmbeddingPipeline.processPortraitCrop(
                            portraitCGImage: candidate.portraitCGImage,
                            originalBoundingBox: candidate.boundingBox,
                            timestamp: timestamp,
                            qualityMetrics: scored.metrics,
                            bucketIndex: bucket
                        )
                    } else {
                        continue
                    }
                    session(for: mediaItem, path: path).ingest(observation, faceCountInFrame: ranked.count)
                    recognitionIngested += 1
                } catch FaceEmbeddingPipeline.PipelineError.qualityRejected {
                    continue
                } catch FaceEmbeddingPipeline.PipelineError.alignmentFailed,
                        FaceEmbeddingPipeline.PipelineError.noFaceInPortraitCrop {
                    continue
                } catch {
                    PersonLibraryLog.logger.debug(
                        "Face embedding skipped @ \(timestamp): \(error.localizedDescription, privacy: .public)"
                    )
                    continue
                }
            }
        }

        if portraitIngested > 0 {
            store.removePortraitFallbackDraft(for: mediaItem.id)
        }

        if portraitIngested == 0, recognitionIngested == 0, !ranked.isEmpty {
            PersonLibraryLog.logger.debug(
                "Frame @ \(timestamp): detected \(ranked.count), no portrait/recognition ingested"
            )
        }

        return (portraitIngested + recognitionIngested) > 0
    }

    private func resolveAVAsset(
        for item: MediaItem,
        activeScope: inout URL?
    ) async throws -> AVAsset {
        switch item.source {
        case .photoLibrary:
            return try await photoRepository.resolveAVAsset(for: item)
        case .fileSystem:
            guard let fileURL = item.fileURL else {
                throw MediaAssetResolverError.missingURL
            }
            if let scopeURL = item.accessScopeURL {
                guard let openedScope = beginFilesystemAccess(scopeURL) else {
                    throw MediaAssetResolverError.scopeAccessDenied
                }
                activeScope = openedScope
            }
            return AVURLAsset(url: fileURL)
        }
    }

    private func beginFilesystemAccess(_ scopeURL: URL) -> URL? {
        if accessManager.beginAccess(scopeURL) {
            return scopeURL
        }

        let refreshedScope = bookmarkStorage.loadBookmarks().first {
            $0.standardizedFileURL.path == scopeURL.standardizedFileURL.path
        }
        guard let refreshedScope, accessManager.beginAccess(refreshedScope) else {
            return nil
        }
        return refreshedScope
    }

    private func resolvedTimestamps(
        for item: MediaItem,
        asset: AVAsset,
        proposed: [TimeInterval]
    ) async -> [TimeInterval] {
        let duration: TimeInterval
        if item.duration > 0 {
            duration = item.duration
        } else if let loaded = try? await asset.load(.duration).seconds, loaded.isFinite, loaded > 0 {
            duration = loaded
        } else {
            duration = 1
        }

        guard !proposed.isEmpty else {
            return VideoFaceFrameExtractor.uniformTimestamps(
                duration: duration,
                count: VideoFaceFrameExtractor.backgroundSampleCount
            )
        }

        if item.duration > 0 {
            return proposed
        }

        return VideoFaceFrameExtractor.uniformTimestamps(duration: duration, count: proposed.count)
    }
}

// MARK: - Playback Sampling

private func playbackSampleFailureMessage(_ error: Error, mediaItem: MediaItem) -> String {
    let description = error.localizedDescription
    guard mediaItem.source == .photoLibrary else { return description }
    if description.localizedCaseInsensitiveContains("cannot open") {
        return "相册视频暂无法抽帧（可能仍在 iCloud 下载或未完全就绪），稍后会自动重试。"
    }
    return description
}

final class FaceSamplingCoordinator {
    private let pipeline: FaceIndexingPipeline
    private var timer: Timer?
    private weak var player: AVPlayer?
    private var mediaItem: MediaItem?
    private var lastSampleBucket: String?
    private var inFlightSample = false
    private let frameCapture = PlaybackVideoFrameCapture()

    init(pipeline: FaceIndexingPipeline) {
        self.pipeline = pipeline
    }

    func attach(player: AVPlayer, mediaItem: MediaItem) {
        DispatchQueue.main.async { [weak self] in
            guard let self, PersonLibraryPreferences.isEnabled else { return }

            self.detachOnMain()
            self.player = player
            self.mediaItem = mediaItem
            self.lastSampleBucket = nil
            self.frameCapture.attach(to: player)

            let interval = PersonLibraryPreferences.faceSamplingInterval
            self.timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                self?.sampleCurrentFrame()
            }
            if let timer = self.timer {
                RunLoop.main.add(timer, forMode: .common)
            }

            self.sampleCurrentFrame()
        }
    }

    func detach() {
        DispatchQueue.main.async { [weak self] in
            self?.detachOnMain()
        }
    }

    private func detachOnMain() {
        frameCapture.detach()
        if let mediaItem {
            try? pipeline.finalizeSession(
                for: mediaItem,
                path: .playback,
                sampledFrameCount: 0
            )
            PersonLibraryEngine.shared.completeIndexingAttemptIfNeeded(
                mediaItem: mediaItem,
                sampledFrameCount: 0
            )
        }
        timer?.invalidate()
        timer = nil
        player = nil
        mediaItem = nil
        lastSampleBucket = nil
        inFlightSample = false
    }

    private static func shouldSkipPlaybackSampling(for mediaItemID: String) -> Bool {
        guard PersonLibraryPreferences.portraitCachingEnabled else { return false }
        guard PersonLibraryStore.shared.isPortraitCached(mediaItemID) else { return false }
        if !PersonLibraryPreferences.faceRecognitionEnabled { return true }
        return !PersonLibraryStore.shared.isMediaIndexed(mediaItemID)
    }

    private func sampleCurrentFrame() {
        guard !inFlightSample,
              let player,
              let mediaItem,
              let item = player.currentItem else { return }
        if PersonLibraryStore.shared.isMediaProcessingComplete(mediaItem.id) { return }
        if Self.shouldSkipPlaybackSampling(for: mediaItem.id) { return }
        guard item.status == .readyToPlay else { return }
        let seconds = CMTimeGetSeconds(player.currentTime())
        guard seconds.isFinite, seconds >= 0 else { return }

        let interval = PersonLibraryPreferences.faceSamplingInterval
        let bucket = Int(seconds / interval)
        let sampleKey = "\(mediaItem.id)-\(bucket)"
        guard sampleKey != lastSampleBucket else { return }
        lastSampleBucket = sampleKey

        let capturedItem = mediaItem
        let capturedTime = seconds
        inFlightSample = true

        Task {
            defer { self.inFlightSample = false }
            guard !Task.isCancelled else { return }
            do {
                let cgImage = try await PlaybackFrameExtractor.extractFrame(
                    player: player,
                    mediaItem: capturedItem,
                    at: capturedTime,
                    frameCapture: frameCapture
                )
                await PersonLibraryEngine.shared.submitPlaybackSample(
                    mediaItem: capturedItem,
                    timestamp: capturedTime,
                    cgImage: cgImage
                )
            } catch VideoFaceFrameExtractor.ExtractorError.assetUnavailable {
                return
            } catch {
                PersonLibraryDiagnostics.recordFailure(
                    mediaItem: capturedItem,
                    stage: .playbackSample,
                    message: playbackSampleFailureMessage(error, mediaItem: capturedItem)
                )
            }
        }
    }
}

// MARK: - Background Indexer

final class BackgroundFaceIndexer {
    private let pipeline: FaceIndexingPipeline
    private let indexingQueue: PersonLibraryIndexingQueue

    init(pipeline: FaceIndexingPipeline, indexingQueue: PersonLibraryIndexingQueue) {
        self.pipeline = pipeline
        self.indexingQueue = indexingQueue
    }

    func enqueue(items: [MediaItem]) {
        guard PersonLibraryPreferences.isEnabled,
              PersonLibraryPreferences.backgroundIndexingEnabled else { return }

        Task {
            let store = PersonLibraryStore.shared
            for item in items {
                if store.isMediaProcessingComplete(item.id) { continue }

                if Self.needsFrameScan(for: item.id, store: store) {
                    let timestamps = VideoFaceFrameExtractor.uniformTimestamps(
                        duration: max(item.duration, 1),
                        count: VideoFaceFrameExtractor.backgroundSampleCount
                    )
                    var job = PersonLibraryIndexingQueue.Job(
                        mediaItem: item,
                        timestamps: timestamps,
                        priority: .background,
                        workKind: .frameScan
                    )
                    await indexingQueue.enqueue(job)
                } else if Self.needsRecognitionFromCache(for: item.id, store: store) {
                    let job = PersonLibraryIndexingQueue.Job(
                        mediaItem: item,
                        timestamps: [],
                        priority: .background,
                        workKind: .recognitionFromCache
                    )
                    await indexingQueue.enqueue(job)
                }
            }

            await PersonLibraryEngine.shared.drainIndexingQueueIfNeeded()
        }
    }

    /// 阶段二补扫：已有头像缓存、尚未识别的视频。
    func enqueueRecognitionBackfill(items: [MediaItem]) {
        guard PersonLibraryPreferences.isEnabled,
              PersonLibraryPreferences.faceRecognitionEnabled else { return }

        Task {
            let store = PersonLibraryStore.shared
            for item in items where Self.needsRecognitionFromCache(for: item.id, store: store) {
                let job = PersonLibraryIndexingQueue.Job(
                    mediaItem: item,
                    timestamps: [],
                    priority: .background,
                    workKind: .recognitionFromCache
                )
                await indexingQueue.enqueue(job)
            }
            await PersonLibraryEngine.shared.drainIndexingQueueIfNeeded()
        }
    }

    private static func needsFrameScan(for mediaItemID: String, store: PersonLibraryStore) -> Bool {
        if PersonLibraryPreferences.portraitCachingEnabled, !store.isPortraitCached(mediaItemID) {
            return true
        }
        if PersonLibraryPreferences.faceRecognitionEnabled,
           !store.isMediaIndexed(mediaItemID),
           !store.isPortraitCached(mediaItemID) {
            return true
        }
        return false
    }

    private static func needsRecognitionFromCache(for mediaItemID: String, store: PersonLibraryStore) -> Bool {
        PersonLibraryPreferences.faceRecognitionEnabled
            && store.isPortraitCached(mediaItemID)
            && !store.isMediaIndexed(mediaItemID)
    }

    func cancelPending() {
        Task {
            await indexingQueue.clearBackgroundJobs()
        }
    }
}

// MARK: - Engine

final class PersonLibraryEngine {
    static let shared = PersonLibraryEngine()

    private let store: PersonLibraryStore
    private let pipeline: FaceIndexingPipeline
    private let indexingQueue = PersonLibraryIndexingQueue()
    private lazy var backgroundIndexer = BackgroundFaceIndexer(
        pipeline: pipeline,
        indexingQueue: indexingQueue
    )
    private lazy var samplingCoordinator = FaceSamplingCoordinator(pipeline: pipeline)
    private var cancellables = Set<AnyCancellable>()
    private let progressPublisher = ChangePublisher()
    private var catalogItemIDs: [String] = []
    private var playbackAvatarRebuildAttempted = Set<String>()
    private let playbackRebuildLock = NSLock()

    var indexingProgressDidChange: AnyPublisher<Void, Never> {
        progressPublisher.publisher
    }

    private init(store: PersonLibraryStore = .shared) {
        self.store = store
        self.pipeline = FaceIndexingPipeline(store: store)
        bootstrapEmbeddingPreferencesIfNeeded()

        PersonLibraryPreferences.preferencesDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.preferencesDidChange()
            }
            .store(in: &cancellables)
    }

    func registerBackgroundTasks() {
        PersonLibraryBackgroundTask.register(engine: self)
    }

    private func bootstrapEmbeddingPreferencesIfNeeded() {
        let backend = PersonLibraryPreferences.embeddingBackend
        if UserDefaults.standard.object(forKey: "person_library_match_threshold") == nil {
            PersonLibraryPreferences.resetMatchingTunablesToDefaults(for: backend)
        }
        if PersonLibraryPreferences.embeddingSchemaVersion == 0 {
            PersonLibraryPreferences.markEmbeddingSchemaCurrent(
                using: FaceEmbeddingService.resolvedBackend()
            )
        }
    }

    func indexProgress() async -> PersonLibraryIndexProgress {
        let pending = await indexingQueue.pendingCount()
        return (try? store.indexProgress(forCatalogItemIDs: catalogItemIDs, pendingQueueCount: pending))
            ?? PersonLibraryIndexProgress(indexedCount: 0, totalCount: catalogItemIDs.count, pendingQueueCount: pending)
    }

    func notifyIndexingProgressDidChange() {
        progressPublisher.send()
    }

    func completeIndexingAttemptIfNeeded(mediaItem: MediaItem, sampledFrameCount: Int) {
        pipeline.completeIndexingAttemptIfNeeded(
            mediaItem: mediaItem,
            sampledFrameCount: sampledFrameCount
        )
    }

    func drainIndexingQueueIfNeeded() async {
        await indexingQueue.runDrainLoop { [weak self, pipeline] job in
            guard let self else { return }
            if store.isMediaProcessingComplete(job.mediaItem.id) { return }

            if let frame = job.prefetchedFrame {
                do {
                    _ = try await pipeline.processVideoFrame(
                        cgImage: frame,
                        mediaItem: job.mediaItem,
                        timestamp: job.timestamps.first ?? 0,
                        path: .playback
                    )
                    await MainActor.run {
                        PersonLibraryEngine.shared.notifyIndexingProgressDidChange()
                    }
                } catch {
                    PersonLibraryDiagnostics.recordFailure(
                        mediaItem: job.mediaItem,
                        stage: .faceAnalysis,
                        error: error
                    )
                    await MainActor.run {
                        PersonLibraryEngine.shared.notifyIndexingProgressDidChange()
                    }
                }
            } else if job.workKind == .recognitionFromCache {
                await pipeline.processRecognitionFromCache(mediaItem: job.mediaItem)
                await MainActor.run {
                    PersonLibraryEngine.shared.notifyIndexingProgressDidChange()
                }
            } else {
                await pipeline.process(
                    mediaItem: job.mediaItem,
                    timestamps: job.timestamps,
                    workKind: job.workKind
                )
                await MainActor.run {
                    PersonLibraryEngine.shared.notifyIndexingProgressDidChange()
                }
            }
        }
    }

    func submitPlaybackSample(
        mediaItem: MediaItem,
        timestamp: TimeInterval,
        cgImage: CGImage
    ) async {
        guard PersonLibraryPreferences.isEnabled else { return }
        guard !store.isMediaProcessingComplete(mediaItem.id) else { return }

        if PersonLibraryPreferences.portraitCachingEnabled,
           store.isPortraitCached(mediaItem.id),
           PersonLibraryPreferences.faceRecognitionEnabled,
           !store.isMediaIndexed(mediaItem.id) {
            let job = PersonLibraryIndexingQueue.Job(
                mediaItem: mediaItem,
                timestamps: [],
                priority: .playback,
                workKind: .recognitionFromCache
            )
            await indexingQueue.enqueue(job)
            await drainIndexingQueueIfNeeded()
            return
        }

        var job = PersonLibraryIndexingQueue.Job(
            mediaItem: mediaItem,
            timestamps: [timestamp],
            priority: .playback
        )
        job.prefetchedFrame = cgImage
        await indexingQueue.enqueue(job)
        await drainIndexingQueueIfNeeded()
    }

    func attachPlayback(player: AVPlayer, mediaItem: MediaItem) {
        guard PersonLibraryPreferences.isEnabled else { return }
        Task {
            await indexingQueue.setPlaybackActive(true)
            await ensureAvatarDuringPlayback(for: mediaItem)
        }
        samplingCoordinator.attach(player: player, mediaItem: mediaItem)
    }

    /// 播放页无头像时触发单视频重建（每视频每会话最多 reset 一次，避免死循环）。
    func ensureAvatarDuringPlayback(for mediaItem: MediaItem) async {
        guard PersonLibraryPreferences.isEnabled else { return }

        if store.hasDisplayableAvatar(for: mediaItem.id) {
            clearPlaybackAvatarRebuildAttempt(for: mediaItem.id)
            return
        }

        let needsReset = store.isMediaProcessingComplete(mediaItem.id)
            || store.hasMissingPortraitFiles(for: mediaItem.id)
            || store.hasMissingPortraitCacheFiles(for: mediaItem.id)

        if needsReset {
            guard markPlaybackAvatarRebuildAttempt(for: mediaItem.id) else { return }
            try? store.resetMediaItemForReindexing(mediaItem.id)
            pipeline.clearSessionTracking(for: mediaItem.id)
        }

        // 阶段一未缓存：只靠播放采样（Vision + 裁切），不在播放页再跑后台 6 帧扫。
        if PersonLibraryPreferences.portraitCachingEnabled,
           !store.isPortraitCached(mediaItem.id) {
            return
        }

        backgroundIndexer.enqueue(items: [mediaItem])
        await drainIndexingQueueIfNeeded()
    }

    private func markPlaybackAvatarRebuildAttempt(for mediaItemID: String) -> Bool {
        playbackRebuildLock.lock()
        defer { playbackRebuildLock.unlock() }
        if playbackAvatarRebuildAttempted.contains(mediaItemID) {
            return false
        }
        playbackAvatarRebuildAttempted.insert(mediaItemID)
        return true
    }

    private func clearPlaybackAvatarRebuildAttempt(for mediaItemID: String) {
        playbackRebuildLock.lock()
        defer { playbackRebuildLock.unlock() }
        playbackAvatarRebuildAttempted.remove(mediaItemID)
    }

    func detachPlayback() {
        samplingCoordinator.detach()
        Task {
            await indexingQueue.setPlaybackActive(false)
            if PersonLibraryPreferences.isEnabled,
               PersonLibraryPreferences.backgroundIndexingEnabled {
                await drainIndexingQueueIfNeeded()
            }
        }
    }

    func catalogDidReload(items: [MediaItem]) {
        guard PersonLibraryPreferences.isEnabled else { return }
        playbackRebuildLock.lock()
        playbackAvatarRebuildAttempted.removeAll()
        playbackRebuildLock.unlock()
        catalogItemIDs = items.map(\.id)
        backgroundIndexer.enqueue(items: items)
        backgroundIndexer.enqueueRecognitionBackfill(items: items)
        PersonLibraryBackgroundTask.scheduleIfNeeded()
        notifyIndexingProgressDidChange()
    }

    func runBackgroundProcessingTask() async {
        guard PersonLibraryPreferences.isEnabled else { return }
        guard PersonLibraryPreferences.backgroundIndexingEnabled
            || PersonLibraryPreferences.faceRecognitionEnabled else { return }
        await drainIndexingQueueIfNeeded()
    }

    private func preferencesDidChange() {
        if !PersonLibraryPreferences.isEnabled {
            detachPlayback()
            backgroundIndexer.cancelPending()
            #if INSPIRE_FACE_LINKED
            InspireFaceEmbeddingEngine.shared.releaseResourcesIfNeeded()
            #endif
        } else {
            if PersonLibraryPreferences.backgroundIndexingEnabled {
                backgroundIndexer.enqueue(items: catalogItemIDs.compactMap { id in
                    ContentCatalog.shared.playlist.items.first { $0.id == id }
                })
            } else {
                backgroundIndexer.cancelPending()
            }
            if PersonLibraryPreferences.faceRecognitionEnabled {
                backgroundIndexer.enqueueRecognitionBackfill(
                    items: ContentCatalog.shared.playlist.items.filter {
                        catalogItemIDs.contains($0.id)
                    }
                )
            }
        }
    }
}
