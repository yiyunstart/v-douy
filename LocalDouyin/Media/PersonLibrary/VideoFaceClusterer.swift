import Foundation

/// 后台全库路径：扫帧结束后对 embedding 做 HDBSCAN 密度聚类。
enum VideoFaceClusterer {
    static func cluster(
        _ observations: [IndexedFaceObservation],
        mediaItemID: String
    ) -> [VideoTrackRepresentative] {
        guard !observations.isEmpty else { return [] }

        let points = observations.enumerated().map {
            HDBSCANClusterer.Point(index: $0.offset, embedding: $0.element.embedding)
        }
        let clusters = HDBSCANClusterer.cluster(points: points)

        var representatives = clusters.compactMap { cluster in
            makeRepresentative(
                members: cluster.memberIndices.map { observations[$0] },
                mediaItemID: mediaItemID
            )
        }

        if representatives.isEmpty,
           let best = observations.max(by: { $0.qualityComposite < $1.qualityComposite }),
           passesTrackPersistence(members: [best]) {
            if let rep = makeRepresentative(members: [best], mediaItemID: mediaItemID) {
                representatives = [rep]
            }
        }

        return representatives
    }

    private static func makeRepresentative(
        members: [IndexedFaceObservation],
        mediaItemID: String
    ) -> VideoTrackRepresentative? {
        guard passesTrackPersistence(members: members),
              let best = members.max(by: { $0.qualityComposite < $1.qualityComposite }) else {
            return nil
        }
        let screenTime = (members.map(\.timestamp).max() ?? 0) - (members.map(\.timestamp).min() ?? 0)
        return VideoTrackRepresentative(
            trackID: UUID(),
            mediaItemID: mediaItemID,
            bestObservation: best,
            hitCount: members.count,
            screenTime: screenTime,
            firstTimestamp: members.map(\.timestamp).min() ?? best.timestamp,
            lastTimestamp: members.map(\.timestamp).max() ?? best.timestamp
        )
    }

    /// 放宽：聚类 ≥2 帧、跨桶/时长足够、或单帧高质量均可入库。
    private static func passesTrackPersistence(members: [IndexedFaceObservation]) -> Bool {
        guard let best = members.max(by: { $0.qualityComposite < $1.qualityComposite }) else {
            return false
        }
        if members.count >= 2 { return true }

        let buckets = Set(members.map(\.bucketIndex))
        let screenTime = (members.map(\.timestamp).max() ?? 0) - (members.map(\.timestamp).min() ?? 0)
        if buckets.count >= VideoIndexingPolicy.minTrackBuckets { return true }
        if screenTime >= VideoIndexingPolicy.minScreenTimeSeconds { return true }
        return best.qualityComposite >= VideoIndexingPolicy.minSingleFrameQuality
    }
}
