import Foundation

// MARK: - Timeline models

struct CachedNsfwDetection: Codable, Equatable, Sendable {
    let label: String
    let confidence: Float
    let box: NormalizedRect

    init(detection: NsfwDetection) {
        label = detection.label
        confidence = detection.confidence
        box = detection.box
    }

    var nsfwDetection: NsfwDetection {
        NsfwDetection(label: label, confidence: confidence, box: box)
    }
}

struct ContentSafetyBucket: Codable, Equatable, Sendable {
    let time: TimeInterval
    let imageWidth: Int
    let imageHeight: Int
    let detections: [CachedNsfwDetection]
}

struct ContentSafetyTimeline: Codable, Equatable, Sendable {
    static let cacheSchemaVersion = 1

    let mediaItemID: String
    let duration: TimeInterval
    let bucketInterval: TimeInterval
    let cacheSchemaVersion: Int
    let modelVersion: String
    let preferencesHash: String
    var buckets: [ContentSafetyBucket]

    func bucket(containing time: TimeInterval) -> ContentSafetyBucket? {
        guard bucketInterval > 0 else { return nil }
        let index = Int(floor(time / bucketInterval))
        let bucketTime = TimeInterval(index) * bucketInterval
        return buckets.first { abs($0.time - bucketTime) < 0.001 }
    }

    mutating func upsertBucket(_ bucket: ContentSafetyBucket) {
        if let index = buckets.firstIndex(where: { abs($0.time - bucket.time) < 0.001 }) {
            buckets[index] = bucket
        } else {
            buckets.append(bucket)
        }
    }
}

// MARK: - Disk cache

final class ContentSafetyAnalysisCache {
    static let shared = ContentSafetyAnalysisCache()

    private let queue = DispatchQueue(label: "com.localdouyin.content-safety.cache", qos: .utility)

    private init() {
        let directory = MediaAnalysisBlobPath.subdirectory(for: .safety)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func load(mediaItemID: String, item: MediaItem) -> ContentSafetyTimeline? {
        queue.sync {
            guard MediaAnalysisStore.isBlobValid(
                mediaItemID: mediaItemID,
                item: item,
                kind: .safety,
                preferencesHash: ContentSafetyPreferences.analysisCacheHash
            ) else { return nil }

            let url = fileURL(for: mediaItemID)
            guard let data = try? Data(contentsOf: url),
                  let timeline = try? JSONDecoder().decode(ContentSafetyTimeline.self, from: data) else {
                return nil
            }
            guard timeline.preferencesHash == ContentSafetyPreferences.analysisCacheHash,
                  timeline.cacheSchemaVersion == ContentSafetyTimeline.cacheSchemaVersion else {
                return nil
            }
            return timeline
        }
    }

    func store(_ timeline: ContentSafetyTimeline, item: MediaItem) {
        queue.async {
            guard let data = try? JSONEncoder().encode(timeline) else { return }
            let url = self.fileURL(for: timeline.mediaItemID)
            try? data.write(to: url, options: .atomic)
            MediaAnalysisStore.registerBlob(
                mediaItemID: timeline.mediaItemID,
                item: item,
                kind: .safety,
                relativeBlobPath: MediaAnalysisStore.relativePath(for: url),
                preferencesHash: ContentSafetyPreferences.analysisCacheHash
            )
        }
    }

    func remove(mediaItemID: String) {
        queue.async {
            try? FileManager.default.removeItem(at: self.fileURL(for: mediaItemID))
            MediaAnalysisManifestDatabase.shared.remove(mediaItemID: mediaItemID, kind: .safety)
        }
    }

    private func fileURL(for mediaItemID: String) -> URL {
        MediaAnalysisBlobPath.fileURL(kind: .safety, mediaItemID: mediaItemID, fileExtension: "json")
    }
}

enum ContentSafetyModelVersion {
    static var current: String {
        if NudeNetModelBundle.detectorURL() != nil {
            return "nudenet-bundled-v1"
        }
        return "nudenet-missing-v1"
    }
}
