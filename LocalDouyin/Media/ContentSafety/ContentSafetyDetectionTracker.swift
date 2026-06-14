import CoreGraphics
import Foundation
import QuartzCore

struct StabilizedNsfwDetection: Equatable {
    let trackID: Int
    let label: String
    let confidence: Float
    let box: NormalizedRect
}

struct ContentSafetyPresentation: Equatable {
    let timestamp: TimeInterval
    let imageSize: CGSize
    let detections: [StabilizedNsfwDetection]
    let modelReady: Bool
    let statusMessage: String

    static let empty = ContentSafetyPresentation(
        timestamp: 0,
        imageSize: .zero,
        detections: [],
        modelReady: false,
        statusMessage: ""
    )
}

final class ContentSafetyDetectionTracker {
    private struct Track {
        let id: Int
        var label: String
        var targetConfidence: Float
        var targetBox: NormalizedRect
        var displayConfidence: Float
        var displayBox: NormalizedRect
        var missedSamples: Int
    }

    private var tracks: [Track] = []
    private var nextTrackID = 1
    private var latestSample = ContentSafetyFrameResult.empty
    private var sampleReceivedAt: CFTimeInterval = 0

    private let matchIoUThreshold: CGFloat = 0.25
    private let mergeIoUThreshold: CGFloat = 0.32
    private let presentationIoUThreshold: CGFloat = 0.35
    private let maxMissedSamples = 2
    private let boxSmoothingFactor: CGFloat = 0.22
    private let confidenceSmoothingFactor: Float = 0.18
    private let confidenceDisplayStep: Float = 0.05

    func reset() {
        tracks.removeAll(keepingCapacity: false)
        nextTrackID = 1
        latestSample = .empty
        sampleReceivedAt = 0
    }

    func ingest(_ result: ContentSafetyFrameResult, receivedAt: CFTimeInterval = CACurrentMediaTime()) {
        latestSample = result
        sampleReceivedAt = receivedAt
        associate(detections: Self.deduplicateDetections(result.detections))
    }

    func presentation(at now: CFTimeInterval = CACurrentMediaTime()) -> ContentSafetyPresentation {
        advanceDisplayTowardTargets(now: now)

        let detections = Self.deduplicatePresentation(
            tracks
                .sorted { $0.displayConfidence > $1.displayConfidence }
                .map {
                    StabilizedNsfwDetection(
                        trackID: $0.id,
                        label: $0.label,
                        confidence: $0.displayConfidence,
                        box: $0.displayBox
                    )
                },
            iouThreshold: presentationIoUThreshold
        )

        return ContentSafetyPresentation(
            timestamp: latestSample.timestamp,
            imageSize: latestSample.imageSize,
            detections: detections,
            modelReady: latestSample.modelReady,
            statusMessage: latestSample.statusMessage
        )
    }

    private func associate(detections: [NsfwDetection]) {
        guard !detections.isEmpty else {
            for index in tracks.indices {
                tracks[index].missedSamples += 1
            }
            tracks.removeAll { $0.missedSamples > maxMissedSamples }
            return
        }

        var unmatchedDetectionIndices = Array(detections.indices)
        var matchedTrackIndices = Set<Int>()

        let candidatePairs: [(trackIndex: Int, detectionIndex: Int, iou: CGFloat)] = tracks.enumerated()
            .flatMap { trackIndex, track in
                detections.enumerated().compactMap { detectionIndex, detection -> (Int, Int, CGFloat)? in
                    let overlap = Self.trackOverlap(track, detection.box)
                    guard overlap >= matchIoUThreshold else { return nil }
                    return (trackIndex, detectionIndex, overlap)
                }
            }
            .sorted { $0.iou > $1.iou }

        for pair in candidatePairs {
            guard !matchedTrackIndices.contains(pair.trackIndex),
                  unmatchedDetectionIndices.contains(pair.detectionIndex) else {
                continue
            }

            let detection = detections[pair.detectionIndex]
            tracks[pair.trackIndex].label = detection.label
            tracks[pair.trackIndex].targetConfidence = detection.confidence
            tracks[pair.trackIndex].targetBox = detection.box
            tracks[pair.trackIndex].missedSamples = 0

            matchedTrackIndices.insert(pair.trackIndex)
            unmatchedDetectionIndices.removeAll { $0 == pair.detectionIndex }
        }

        for trackIndex in tracks.indices where !matchedTrackIndices.contains(trackIndex) {
            tracks[trackIndex].missedSamples += 1
        }

        tracks.removeAll { $0.missedSamples > maxMissedSamples }

        for detectionIndex in unmatchedDetectionIndices {
            let detection = detections[detectionIndex]

            if let mergeIndex = tracks.indices.first(where: {
                Self.intersectionOverUnion(tracks[$0].displayBox, detection.box) >= mergeIoUThreshold
            }) {
                mergeTrack(at: mergeIndex, with: detection)
                continue
            }

            tracks.append(
                Track(
                    id: nextTrackID,
                    label: detection.label,
                    targetConfidence: detection.confidence,
                    targetBox: detection.box,
                    displayConfidence: detection.confidence,
                    displayBox: detection.box,
                    missedSamples: 0
                )
            )
            nextTrackID += 1
        }
    }

    private func mergeTrack(at index: Int, with detection: NsfwDetection) {
        tracks[index].label = detection.label
        tracks[index].targetConfidence = detection.confidence
        tracks[index].targetBox = detection.box
        tracks[index].missedSamples = 0
    }

    private static func trackOverlap(_ track: Track, _ box: NormalizedRect) -> CGFloat {
        max(
            intersectionOverUnion(track.displayBox, box),
            intersectionOverUnion(track.targetBox, box)
        )
    }

    private static func deduplicateDetections(_ detections: [NsfwDetection]) -> [NsfwDetection] {
        var kept: [NsfwDetection] = []
        for detection in detections.sorted(by: { $0.confidence > $1.confidence }) {
            if kept.contains(where: { intersectionOverUnion($0.box, detection.box) >= 0.4 }) {
                continue
            }
            kept.append(detection)
        }
        return kept
    }

    private static func deduplicatePresentation(
        _ detections: [StabilizedNsfwDetection],
        iouThreshold: CGFloat
    ) -> [StabilizedNsfwDetection] {
        var kept: [StabilizedNsfwDetection] = []
        for detection in detections {
            if kept.contains(where: { intersectionOverUnion($0.box, detection.box) >= iouThreshold }) {
                continue
            }
            kept.append(detection)
        }
        return kept
    }

    private func advanceDisplayTowardTargets(now: CFTimeInterval) {
        guard !tracks.isEmpty else { return }

        let interval = max(0.05, ContentSafetyPreferences.samplingInterval)
        let elapsedSinceSample = sampleReceivedAt > 0 ? now - sampleReceivedAt : interval
        let sampleBlend = min(1, max(0, elapsedSinceSample / interval))
        let frameFactor = boxSmoothingFactor * (0.35 + 0.65 * sampleBlend)

        for index in tracks.indices {
            tracks[index].displayBox = Self.lerp(
                tracks[index].displayBox,
                tracks[index].targetBox,
                factor: frameFactor
            )

            let rawConfidence = Self.lerp(
                tracks[index].displayConfidence,
                tracks[index].targetConfidence,
                factor: confidenceSmoothingFactor
            )
            tracks[index].displayConfidence = Self.quantizedConfidence(
                rawConfidence,
                previous: tracks[index].displayConfidence
            )
        }
    }

    private static func lerp(_ from: NormalizedRect, _ to: NormalizedRect, factor: CGFloat) -> NormalizedRect {
        let t = min(1, max(0, factor))
        return NormalizedRect(
            x: from.x + (to.x - from.x) * t,
            y: from.y + (to.y - from.y) * t,
            width: from.width + (to.width - from.width) * t,
            height: from.height + (to.height - from.height) * t
        )
    }

    private static func lerp(_ from: Float, _ to: Float, factor: Float) -> Float {
        from + (to - from) * factor
    }

    private static func quantizedConfidence(_ value: Float, previous: Float) -> Float {
        let quantized = (value / 0.05).rounded() * 0.05
        guard abs(quantized - previous) >= 0.05 else { return previous }
        return min(0.99, max(0.01, quantized))
    }

    private static func intersectionOverUnion(_ a: NormalizedRect, _ b: NormalizedRect) -> CGFloat {
        let intersection = a.cgRect.intersection(b.cgRect)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            return 0
        }

        let intersectionArea = intersection.width * intersection.height
        let unionArea = a.cgRect.width * a.cgRect.height + b.cgRect.width * b.cgRect.height - intersectionArea
        guard unionArea > 0 else { return 0 }
        return intersectionArea / unionArea
    }
}
