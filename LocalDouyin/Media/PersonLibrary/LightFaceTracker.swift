import CoreGraphics
import Foundation

/// 播放采样路径：IoU + embedding 在线 track。
final class LightFaceTracker {
    private struct Track {
        let id: UUID
        var best: IndexedFaceObservation
        var hitCount: Int
        var bucketSet: Set<Int>
        var firstTimestamp: TimeInterval
        var lastTimestamp: TimeInterval
    }

    private var active: [Track] = []

    func ingest(_ observation: IndexedFaceObservation) {
        let normalized = PersonCentroidService.normalizeEmbedding(observation.embedding)
        var bestIndex: Int?
        var bestDistance: Float = .greatestFiniteMagnitude

        for (index, track) in active.enumerated() {
            let distance = PersonMergeService.cosineDistance(
                normalized,
                PersonCentroidService.normalizeEmbedding(track.best.embedding)
            )
            guard distance <= VideoIndexingPolicy.trackMatchThreshold else { continue }

            let trackRect = track.best.boundingBox.cgRect
            let obsRect = observation.boundingBox.cgRect
            let iou = FaceQualityGate.intersectionOverUnion(trackRect, obsRect)
            guard iou >= VideoIndexingPolicy.trackIoUMin else { continue }

            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }

        if let bestIndex {
            var track = active[bestIndex]
            track.hitCount += 1
            track.bucketSet.insert(observation.bucketIndex)
            track.lastTimestamp = observation.timestamp
            if observation.qualityComposite > track.best.qualityComposite {
                track.best = observation
            }
            active[bestIndex] = track
        } else {
            active.append(
                Track(
                    id: UUID(),
                    best: observation,
                    hitCount: 1,
                    bucketSet: [observation.bucketIndex],
                    firstTimestamp: observation.timestamp,
                    lastTimestamp: observation.timestamp
                )
            )
        }
    }

    func finalizedRepresentatives(mediaItemID: String) -> [VideoTrackRepresentative] {
        active
            .filter { qualifies($0) }
            .map { track in
                VideoTrackRepresentative(
                    trackID: track.id,
                    mediaItemID: mediaItemID,
                    bestObservation: track.best,
                    hitCount: track.hitCount,
                    screenTime: max(0, track.lastTimestamp - track.firstTimestamp),
                    firstTimestamp: track.firstTimestamp,
                    lastTimestamp: track.lastTimestamp
                )
            }
    }

    private func qualifies(_ track: Track) -> Bool {
        if track.hitCount >= 2 { return true }
        if track.bucketSet.count >= VideoIndexingPolicy.minTrackBuckets { return true }
        let duration = track.lastTimestamp - track.firstTimestamp
        if duration >= VideoIndexingPolicy.minScreenTimeSeconds { return true }
        return track.best.qualityComposite >= VideoIndexingPolicy.minSingleFrameQuality
    }
}
