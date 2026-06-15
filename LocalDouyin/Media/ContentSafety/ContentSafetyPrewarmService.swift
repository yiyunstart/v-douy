import AVFoundation
import Foundation

/// 离线预扫描 NudeNet 时间桶，供播放时 cache hit。
enum ContentSafetyPrewarmService {
    static func prewarm(item: MediaItem) async {
        guard ContentSafetyPreferences.shouldRun else { return }
        if ContentSafetyAnalysisCache.shared.load(mediaItemID: item.id, item: item) != nil {
            return
        }

        do {
            let asset = try await MediaAssetResolver().resolveAsset(for: item)
            let duration = try await asset.load(.duration)
            let seconds = CMTimeGetSeconds(duration)
            guard seconds.isFinite, seconds > 0 else { return }

            let interval = ContentSafetyPreferences.samplingInterval
            guard interval > 0 else { return }

            var timeline = ContentSafetyTimeline(
                mediaItemID: item.id,
                duration: seconds,
                bucketInterval: interval,
                cacheSchemaVersion: ContentSafetyTimeline.cacheSchemaVersion,
                modelVersion: ContentSafetyModelVersion.current,
                preferencesHash: ContentSafetyPreferences.analysisCacheHash,
                buckets: []
            )

            var time: TimeInterval = 0
            while time < seconds {
                let cgImage = try await VisionFrameBus.shared.frame(for: item.id, asset: asset, at: time)
                let result = try await analyze(cgImage: cgImage, timestamp: time)
                let bucketIndex = Int(floor(time / interval))
                let bucketTime = TimeInterval(bucketIndex) * interval
                timeline.upsertBucket(
                    ContentSafetyBucket(
                        time: bucketTime,
                        imageWidth: Int(result.imageSize.width),
                        imageHeight: Int(result.imageSize.height),
                        detections: result.detections.map(CachedNsfwDetection.init)
                    )
                )
                time += interval
            }

            ContentSafetyAnalysisCache.shared.store(timeline, item: item)
        } catch {
            // 预扫描失败时播放路径仍会实时推理。
        }
    }

    private static func analyze(cgImage: CGImage, timestamp: TimeInterval) async throws -> ContentSafetyFrameResult {
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        let detections = try NudeNetDetector.shared.detect(in: cgImage)
        return ContentSafetyFrameResult(
            timestamp: timestamp,
            imageSize: imageSize,
            detections: detections.sorted { $0.confidence > $1.confidence },
            modelReady: NudeNetDetector.shared.isModelReady,
            statusMessage: NudeNetDetector.shared.statusMessage
        )
    }
}
