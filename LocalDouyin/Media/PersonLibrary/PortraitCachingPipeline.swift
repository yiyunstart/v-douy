import CoreGraphics
import Foundation
import UIKit

/// 阶段一：检测 + 质量门控 + 展示头像方形裁切（不写 embedding）。
enum PortraitCachingPipeline {
    struct Candidate: Sendable {
        let timestamp: TimeInterval
        let boundingBox: NormalizedRect
        let portraitJPEGData: Data
        let portraitPixelSize: Int
        let portraitCGImage: CGImage
        let qualityComposite: Float
        let faceScore: Float
        let bucketIndex: Int
    }

    static func processFace(
        cgImage: CGImage,
        scored: FaceQualityGate.ScoredDetection,
        timestamp: TimeInterval,
        bucketIndex: Int
    ) -> Candidate? {
        guard let portrait = PersonPortraitCropService.cropAndEncodePortrait(
            from: cgImage,
            faceBoundingBox: scored.detection.boundingBox
        ),
              let portraitImage = UIImage(data: portrait.jpegData)?.cgImage else {
            return nil
        }

        return Candidate(
            timestamp: timestamp,
            boundingBox: scored.detection.boundingBox,
            portraitJPEGData: portrait.jpegData,
            portraitPixelSize: portrait.pixelSize,
            portraitCGImage: portraitImage,
            qualityComposite: scored.metrics.qualityComposite,
            faceScore: scored.metrics.faceScore,
            bucketIndex: bucketIndex
        )
    }

    /// 无脸时取画面中心正方形，仅供展示；`eligibleForRecognition` 应为 false。
    static func makeFallbackFrame(
        cgImage: CGImage,
        timestamp: TimeInterval,
        bucketIndex: Int = 0
    ) -> Candidate? {
        guard let portrait = PersonPortraitCropService.cropAndEncodeCenterSquare(from: cgImage),
              let portraitImage = UIImage(data: portrait.jpegData)?.cgImage else {
            return nil
        }
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        let bounds = PersonPortraitCropService.normalizedCenterSquareBounds(imageSize: imageSize)
        let quality = min(0.15, Float(portrait.pixelSize) / Float(PersonPortraitPolicy.maxPortraitEdgePixels))

        return Candidate(
            timestamp: timestamp,
            boundingBox: bounds,
            portraitJPEGData: portrait.jpegData,
            portraitPixelSize: portrait.pixelSize,
            portraitCGImage: portraitImage,
            qualityComposite: quality,
            faceScore: 0,
            bucketIndex: bucketIndex
        )
    }
}
