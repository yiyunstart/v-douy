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
        let id = UUID()
        let mediaItem: MediaItem
        let timestamps: [TimeInterval]
        let priority: Priority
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

    private struct StoredFallbackFrame {
        let jpegData: Data
        let pixelSize: Int
        let boundingBox: NormalizedRect
        let timestamp: TimeInterval
        let score: Float
    }

    private var bestFallbackByMediaID: [String: StoredFallbackFrame] = [:]
    private let fallbackLock = NSLock()

    init(store: PersonLibraryStore = .shared) {
        self.store = store
    }

    func process(mediaItem: MediaItem, timestamps: [TimeInterval]) async {
        guard PersonLibraryPreferences.isEnabled else { return }
        guard !store.isMediaIndexed(mediaItem.id) else { return }

        var sampledFrameCount = 0
        store.beginBatchIngest()
        defer {
            store.endBatchIngest()
            completeIndexingAttemptIfNeeded(
                mediaItem: mediaItem,
                sampledFrameCount: sampledFrameCount
            )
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
                    if store.isMediaIndexed(mediaItem.id) { break }

                    do {
                        let completed = try await processVideoFrame(
                            cgImage: cgImage,
                            mediaItem: mediaItem,
                            timestamp: time
                        )
                        if completed {
                            PersonLibraryLog.logger.info(
                                "Finished indexing \(mediaItem.id, privacy: .public) after \(time)s"
                            )
                            break
                        }
                    } catch {
                        PersonLibraryDiagnostics.recordFailure(
                            mediaItem: mediaItem,
                            stage: .faceAnalysis,
                            error: error
                        )
                        PersonLibraryLog.logger.error(
                            "Face analysis failed for \(mediaItem.id, privacy: .public) @ \(time): \(error.localizedDescription, privacy: .public)"
                        )
                        considerFallbackFrame(
                            cgImage: cgImage,
                            mediaItem: mediaItem,
                            timestamp: time
                        )
                    }
                }

                if !store.isMediaIndexed(mediaItem.id) {
                    try? store.finalizeVideoIfReady(
                        for: mediaItem,
                        sampledFrameCount: sampledFrameCount
                    )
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

    /// 无论成功、失败或无脸，都标记该视频已处理，避免后台队列反复卡住同一项。
    func completeIndexingAttemptIfNeeded(mediaItem: MediaItem, sampledFrameCount: Int) {
        applyFallbackPortraitIfNeeded(for: mediaItem)
        guard !store.isMediaIndexed(mediaItem.id) else { return }
        do {
            try store.markMediaIndexingAttemptComplete(
                mediaItem.id,
                frameCount: sampledFrameCount
            )
            PersonLibraryLog.logger.info(
                "Marked indexing attempt complete for \(mediaItem.id, privacy: .public) (frames: \(sampledFrameCount))"
            )
        } catch {
            PersonLibraryLog.logger.error(
                "Failed to mark indexing attempt for \(mediaItem.id, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func applyFallbackPortraitIfNeeded(for mediaItem: MediaItem) {
        guard !store.isMediaIndexed(mediaItem.id) else {
            clearFallbackFrame(for: mediaItem.id)
            return
        }
        if mediaItemHasPortrait(mediaItem.id) {
            clearFallbackFrame(for: mediaItem.id)
            return
        }

        guard let fallback = consumeFallbackFrame(for: mediaItem.id) else { return }

        do {
            _ = try store.ingestFallbackFramePortrait(
                mediaItemID: mediaItem.id,
                timestamp: fallback.timestamp,
                jpegData: fallback.jpegData,
                pixelSize: fallback.pixelSize,
                qualityScore: fallback.score,
                boundingBox: fallback.boundingBox
            )
            try store.finalizeVideoIfReady(for: mediaItem, sampledFrameCount: 1)
            PersonLibraryLog.logger.info(
                "Used clearest frame fallback portrait for \(mediaItem.id, privacy: .public)"
            )
        } catch {
            PersonLibraryLog.logger.error(
                "Fallback portrait ingest failed for \(mediaItem.id, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func considerFallbackFrame(
        cgImage: CGImage,
        mediaItem: MediaItem,
        timestamp: TimeInterval
    ) {
        guard let crop = PersonPortraitCropService.cropAndEncodeCenterSquare(from: cgImage) else { return }
        let score = FrameClarityScorer.score(cgImage)
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        let boundingBox = PersonPortraitCropService.normalizedCenterSquareBounds(imageSize: imageSize)
        let candidate = StoredFallbackFrame(
            jpegData: crop.jpegData,
            pixelSize: crop.pixelSize,
            boundingBox: boundingBox,
            timestamp: timestamp,
            score: score
        )

        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        if let existing = bestFallbackByMediaID[mediaItem.id], existing.score >= candidate.score {
            return
        }
        bestFallbackByMediaID[mediaItem.id] = candidate
    }

    private func clearFallbackFrame(for mediaItemID: String) {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        bestFallbackByMediaID.removeValue(forKey: mediaItemID)
    }

    private func consumeFallbackFrame(for mediaItemID: String) -> StoredFallbackFrame? {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        return bestFallbackByMediaID.removeValue(forKey: mediaItemID)
    }

    private func mediaItemHasPortrait(_ mediaItemID: String) -> Bool {
        guard let personID = try? store.primaryPersonID(forMediaItemID: mediaItemID) else {
            return false
        }
        return ((try? store.portraitCount(forPersonID: personID, mediaItemID: mediaItemID)) ?? 0) > 0
    }

    func clearFallbackTracking(for mediaItemID: String) {
        clearFallbackFrame(for: mediaItemID)
    }

    /// 处理单帧；返回 true 表示该视频已完成索引、后续不再处理。
    func processVideoFrame(
        cgImage: CGImage,
        mediaItem: MediaItem,
        timestamp: TimeInterval
    ) async throws -> Bool {
        if Task.isCancelled { return store.isMediaIndexed(mediaItem.id) }
        if store.isMediaIndexed(mediaItem.id) { return true }

        let detections = try FaceDetectionService.detectFaces(in: cgImage)
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        let validDetections = detections.filter {
            FaceQualityScorer.passesThreshold(detection: $0, imageSize: imageSize)
        }

        guard !validDetections.isEmpty else {
            considerFallbackFrame(cgImage: cgImage, mediaItem: mediaItem, timestamp: timestamp)
            return false
        }

        if validDetections.count >= 2 {
            _ = try ingestDetection(
                validDetections[0],
                cgImage: cgImage,
                mediaItem: mediaItem,
                timestamp: timestamp,
                assignToPersonID: nil
            )
            clearFallbackFrame(for: mediaItem.id)
            try store.finalizeVideoIfReady(for: mediaItem, sampledFrameCount: 1)
            return true
        }

        let lockedPersonID = try store.primaryPersonID(forMediaItemID: mediaItem.id)
        _ = try ingestDetection(
            validDetections[0],
            cgImage: cgImage,
            mediaItem: mediaItem,
            timestamp: timestamp,
            assignToPersonID: lockedPersonID
        )
        clearFallbackFrame(for: mediaItem.id)
        return false
    }

    private func ingestDetection(
        _ detection: FaceDetectionResult,
        cgImage: CGImage,
        mediaItem: MediaItem,
        timestamp: TimeInterval,
        assignToPersonID: UUID?
    ) throws -> UUID {
        let embedding = try FaceEmbeddingService.generateEmbedding(
            from: cgImage,
            faceBoundingBox: detection.boundingBox,
            faceObservation: detection.observation
        )

        let quality = FaceQualityScorer.score(detection: detection, imageSize: CGSize(
            width: cgImage.width,
            height: cgImage.height
        ))
        let portrait = PersonPortraitCropService.cropAndEncodePortrait(
            from: cgImage,
            faceBoundingBox: detection.boundingBox
        )

        let input = PersonLibraryStore.IngestInput(
            mediaItemID: mediaItem.id,
            timestamp: timestamp,
            boundingBox: detection.boundingBox,
            embedding: embedding,
            embeddingSchemaVersion: FaceEmbeddingService.currentSchemaVersion,
            qualityScore: quality,
            portraitJPEGData: portrait?.jpegData,
            portraitPixelSize: portrait?.pixelSize ?? 0
        )

        return try store.ingestDetectedFace(input, assignToPersonID: assignToPersonID)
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
            try? PersonLibraryStore.shared.finalizeVideoIfReady(for: mediaItem)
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

    private func sampleCurrentFrame() {
        guard !inFlightSample,
              let player,
              let mediaItem,
              let item = player.currentItem else { return }
        if PersonLibraryStore.shared.isMediaIndexed(mediaItem.id) { return }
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
            let ids = items.map(\.id)
            let unindexed = (try? PersonLibraryStore.shared.unindexedMediaItemIDs(from: ids)) ?? ids
            let pendingItems = items.filter { unindexed.contains($0.id) }

            for item in pendingItems {
                let timestamps = VideoFaceFrameExtractor.uniformTimestamps(
                    duration: max(item.duration, 1),
                    count: VideoFaceFrameExtractor.backgroundSampleCount
                )
                let job = PersonLibraryIndexingQueue.Job(
                    mediaItem: item,
                    timestamps: timestamps,
                    priority: .background
                )
                await indexingQueue.enqueue(job)
            }

            await PersonLibraryEngine.shared.drainIndexingQueueIfNeeded()
        }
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
            if store.isMediaIndexed(job.mediaItem.id) { return }

            if let frame = job.prefetchedFrame {
                do {
                    let completed = try await pipeline.processVideoFrame(
                        cgImage: frame,
                        mediaItem: job.mediaItem,
                        timestamp: job.timestamps.first ?? 0
                    )
                    if completed {
                        pipeline.completeIndexingAttemptIfNeeded(
                            mediaItem: job.mediaItem,
                            sampledFrameCount: 1
                        )
                    }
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
            } else {
                await pipeline.process(mediaItem: job.mediaItem, timestamps: job.timestamps)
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
        guard !store.isMediaIndexed(mediaItem.id) else { return }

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
            await ensureAvatarDuringPlayback(for: mediaItem)
            await indexingQueue.setPlaybackActive(true)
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

        let needsReset = store.isMediaIndexed(mediaItem.id)
            || store.hasMissingPortraitFiles(for: mediaItem.id)

        if needsReset {
            guard markPlaybackAvatarRebuildAttempt(for: mediaItem.id) else { return }
            try? store.resetMediaItemForReindexing(mediaItem.id)
            pipeline.clearFallbackTracking(for: mediaItem.id)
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
        PersonLibraryBackgroundTask.scheduleIfNeeded()
        notifyIndexingProgressDidChange()
    }

    func runBackgroundProcessingTask() async {
        guard PersonLibraryPreferences.isEnabled,
              PersonLibraryPreferences.backgroundIndexingEnabled else { return }
        await drainIndexingQueueIfNeeded()
    }

    private func preferencesDidChange() {
        if !PersonLibraryPreferences.isEnabled {
            detachPlayback()
            backgroundIndexer.cancelPending()
            #if INSPIRE_FACE_LINKED
            InspireFaceEmbeddingEngine.shared.releaseResourcesIfNeeded()
            #endif
        } else if PersonLibraryPreferences.backgroundIndexingEnabled {
            Task { await drainIndexingQueueIfNeeded() }
        } else {
            backgroundIndexer.cancelPending()
        }
    }
}
