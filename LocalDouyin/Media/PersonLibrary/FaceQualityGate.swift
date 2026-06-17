import CoreGraphics
import Foundation
import Vision

/// v2 质量门控：不合格脸不进入 embedding。
enum FaceQualityGate {
    struct Metrics: Sendable {
        let blurScore: Float
        let poseYaw: Float
        let posePitch: Float
        let widthFractionOfShortEdge: Float
        let faceScore: Float
        let qualityComposite: Float
        let missingLandmarkCount: Int
    }

    struct ScoredDetection: Sendable {
        let detection: FaceDetectionResult
        let metrics: Metrics
    }

    static func rankDetections(
        _ detections: [FaceDetectionResult],
        imageSize: CGSize
    ) -> [ScoredDetection] {
        let shortEdge = max(1, min(imageSize.width, imageSize.height))
        var scored: [ScoredDetection] = []

        for detection in detections {
            guard let metrics = evaluate(detection: detection, imageSize: imageSize, shortEdge: shortEdge) else {
                continue
            }
            scored.append(ScoredDetection(detection: detection, metrics: metrics))
        }

        let deduped = dedupeSameFrame(scored, imageSize: imageSize)
        return deduped
            .sorted { $0.metrics.faceScore > $1.metrics.faceScore }
            .prefix(VideoIndexingPolicy.maxFacesPerFrame)
            .map { $0 }
    }

    private static func evaluate(
        detection: FaceDetectionResult,
        imageSize: CGSize,
        shortEdge: CGFloat
    ) -> Metrics? {
        let facePixels = PersonPortraitCropService.visionRectToPixels(
            detection.boundingBox,
            imageWidth: imageSize.width,
            imageHeight: imageSize.height
        )
        let widthFraction = Float(facePixels.width / shortEdge)
        guard widthFraction >= VideoIndexingPolicy.minFaceWidthFractionOfShortEdge else { return nil }
        guard detection.captureQuality >= VideoIndexingPolicy.minCaptureQuality else { return nil }

        let center = detection.boundingBox.center
        let centerDistance = hypot(center.x - 0.5, center.y - 0.5)
        let centerProximity = max(0, 1 - Float(centerDistance / 0.75))

        // 仅作记录；bbox 宽高比不能可靠代表真实姿态，不做硬过滤。
        let aspect = facePixels.width / max(facePixels.height, 1)
        let poseYaw = Float(abs(aspect - 1) * 55)
        let posePitch = max(0, Float(0.85 - aspect)) * 40

        let blurScore = min(1, detection.captureQuality * 0.6 + 0.4)
        let faceScore =
            0.4 * detection.captureQuality
            + 0.3 * widthFraction
            + 0.2 * centerProximity
            + 0.1 * blurScore

        let qualityComposite = faceScore
        return Metrics(
            blurScore: blurScore,
            poseYaw: poseYaw,
            posePitch: posePitch,
            widthFractionOfShortEdge: widthFraction,
            faceScore: faceScore,
            qualityComposite: qualityComposite,
            missingLandmarkCount: 0
        )
    }

    private static func dedupeSameFrame(
        _ scored: [ScoredDetection],
        imageSize: CGSize
    ) -> [ScoredDetection] {
        var kept: [ScoredDetection] = []
        for candidate in scored.sorted(by: { $0.metrics.faceScore > $1.metrics.faceScore }) {
            let rect = PersonPortraitCropService.visionRectToPixels(
                candidate.detection.boundingBox,
                imageWidth: imageSize.width,
                imageHeight: imageSize.height
            )
            let overlaps = kept.contains { existing in
                let other = PersonPortraitCropService.visionRectToPixels(
                    existing.detection.boundingBox,
                    imageWidth: imageSize.width,
                    imageHeight: imageSize.height
                )
                return intersectionOverUnion(rect, other) > VideoIndexingPolicy.sameFrameIoUDedupe
            }
            if !overlaps {
                kept.append(candidate)
            }
        }
        return kept
    }

    static func intersectionOverUnion(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        guard !intersection.isNull else { return 0 }
        let interArea = intersection.width * intersection.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        guard unionArea > 0 else { return 0 }
        return interArea / unionArea
    }

    static func samplingBucket(for timestamp: TimeInterval, interval: TimeInterval) -> Int {
        guard interval > 0 else { return 0 }
        return Int(timestamp / interval)
    }
}
