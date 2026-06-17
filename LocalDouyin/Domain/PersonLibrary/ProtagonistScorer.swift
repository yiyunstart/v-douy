import Foundation

enum ProtagonistScorer {
    static func selectRepresentatives(
        _ representatives: [VideoTrackRepresentative],
        mode: VideoIndexingMode,
        singleFaceFrameRatio: Float,
        audioProfile: AudioAnalysisProfile? = nil
    ) -> [VideoTrackRepresentative] {
        guard !representatives.isEmpty else { return [] }

        let resolvedMode: VideoIndexingMode = {
            switch mode {
            case .auto:
                return singleFaceFrameRatio >= VideoIndexingPolicy.autoSingleFaceRatio ? .protagonist : .cast
            case .cast, .protagonist:
                return mode
            }
        }()

        switch resolvedMode {
        case .protagonist:
            guard let best = representatives.max(by: { mainScore($0, audioProfile: audioProfile) < mainScore($1, audioProfile: audioProfile) }) else {
                return []
            }
            return [best]
        case .cast, .auto:
            return representatives
                .sorted { mainScore($0, audioProfile: audioProfile) > mainScore($1, audioProfile: audioProfile) }
                .prefix(VideoIndexingPolicy.maxPersonsPerVideo)
                .map { $0 }
        }
    }

    private static func mainScore(
        _ representative: VideoTrackRepresentative,
        audioProfile: AudioAnalysisProfile?
    ) -> Float {
        let screenFraction = Float(min(1, representative.screenTime / 30))
        let areaFraction = representative.bestObservation.faceScore
        let center = representative.bestObservation.boundingBox.center
        let centerProximity = max(0, 1 - Float(hypot(center.x - 0.5, center.y - 0.5) / 0.75))
        let speakingOverlap = speakingOverlapFraction(for: representative, profile: audioProfile)

        if let audioProfile, !audioProfile.speechSegments.isEmpty {
            return 0.35 * screenFraction
                + 0.25 * areaFraction
                + 0.15 * centerProximity
                + 0.25 * speakingOverlap
        }
        return 0.35 * screenFraction
            + 0.25 * areaFraction
            + 0.15 * centerProximity
            + 0.25 * representative.qualityComposite
    }

    private static func speakingOverlapFraction(
        for representative: VideoTrackRepresentative,
        profile: AudioAnalysisProfile?
    ) -> Float {
        guard let profile, !profile.speechSegments.isEmpty else { return 0 }
        let rangeStart = representative.firstTimestamp
        let rangeEnd = representative.lastTimestamp
        guard rangeEnd > rangeStart else { return 0 }

        var overlap: TimeInterval = 0
        for segment in profile.speechSegments {
            let start = max(rangeStart, segment.start)
            let end = min(rangeEnd, segment.end)
            if end > start {
                overlap += end - start
            }
        }
        return Float(min(1, overlap / max(representative.screenTime, 0.001)))
    }
}
