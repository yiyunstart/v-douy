import AVFoundation
import Foundation

struct MediaKeyframePlan: Codable, Equatable, Sendable {
    static let schemaVersion = 1

    let mediaItemID: String
    let duration: TimeInterval
    let schemaVersion: Int
    var sampleTimes: [TimeInterval]
    var shotBoundaries: [TimeInterval]

    static func make(duration: TimeInterval, interval: TimeInterval = 2) -> MediaKeyframePlan {
        var times: [TimeInterval] = []
        if duration <= 0 {
            return MediaKeyframePlan(
                mediaItemID: "",
                duration: 0,
                schemaVersion: schemaVersion,
                sampleTimes: [0],
                shotBoundaries: [0]
            )
        }
        var t: TimeInterval = 0
        while t < duration {
            times.append(t)
            t += interval
        }
        if times.last != duration {
            times.append(min(duration, times.last.map { $0 + interval } ?? duration))
        }
        return MediaKeyframePlan(
            mediaItemID: "",
            duration: duration,
            schemaVersion: schemaVersion,
            sampleTimes: times,
            shotBoundaries: [0, duration]
        )
    }

    func mergedSampleTimes() -> [TimeInterval] {
        var merged = Set(sampleTimes.map { ( $0 * 10 ).rounded() / 10 })
        for boundary in shotBoundaries {
            merged.insert((boundary * 10).rounded() / 10)
        }
        return merged.sorted()
    }
}

enum MediaKeyframePlanStore {
    static func load(mediaItemID: String) -> MediaKeyframePlan? {
        let url = fileURL(for: mediaItemID)
        guard let data = try? Data(contentsOf: url),
              let plan = try? JSONDecoder().decode(MediaKeyframePlan.self, from: data) else {
            return nil
        }
        return plan
    }

    static func store(_ plan: MediaKeyframePlan, item: MediaItem) {
        let directory = MediaAnalysisBlobPath.rootURL().appendingPathComponent("keyframes", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(plan) else { return }
        let url = fileURL(for: plan.mediaItemID)
        try? data.write(to: url, options: .atomic)
        MediaAnalysisStore.registerBlob(
            mediaItemID: plan.mediaItemID,
            item: item,
            kind: .vision,
            relativeBlobPath: MediaAnalysisStore.relativePath(for: url),
            preferencesHash: "keyframes-v1"
        )
    }

    private static func fileURL(for mediaItemID: String) -> URL {
        MediaAnalysisBlobPath.rootURL()
            .appendingPathComponent("keyframes", isDirectory: true)
            .appendingPathComponent(MediaAnalysisBlobPath.hashedFileName(for: mediaItemID) + ".json")
    }
}
