import CoreGraphics
import Foundation
import UIKit
import Vision

enum FaceEmbeddingPipeline {
    enum PipelineError: LocalizedError {
        case qualityRejected
        case alignmentFailed
        case embeddingUnavailable
        case noFaceInPortraitCrop

        var errorDescription: String? {
            switch self {
            case .qualityRejected: return "人脸质量不足。"
            case .alignmentFailed: return "人脸对齐失败。"
            case .embeddingUnavailable: return "特征模型不可用。"
            case .noFaceInPortraitCrop: return "头像裁切内未检测到人脸。"
            }
        }
    }

    /// 阶段二：在已裁好的展示头像上做人脸 Re-ID（不再使用整帧）。
    static func processPortraitCrop(
        portraitCGImage: CGImage,
        originalBoundingBox: NormalizedRect,
        timestamp: TimeInterval,
        qualityMetrics: FaceQualityGate.Metrics,
        bucketIndex: Int
    ) throws -> IndexedFaceObservation {
        guard FaceEmbeddingService.isPersonLibraryEmbeddingAvailable else {
            throw PipelineError.embeddingUnavailable
        }

        let detections = try FaceDetectorFactory.makeDetector().detectFaces(in: portraitCGImage)
        let imageSize = CGSize(width: portraitCGImage.width, height: portraitCGImage.height)
        let ranked = FaceQualityGate.rankDetections(detections, imageSize: imageSize)
        guard let scored = ranked.first else {
            throw PipelineError.noFaceInPortraitCrop
        }

        let detection = scored.detection
        let landmarks = resolveLandmarks(in: portraitCGImage, detection: detection)
        guard let aligned = FaceAlignmentService.resolveAlignedChip(
            from: portraitCGImage,
            boundingBox: detection.boundingBox,
            landmarks: landmarks
        ) else {
            throw PipelineError.alignmentFailed
        }

        if let landmarks, landmarks.missingCount > VideoIndexingPolicy.maxMissingLandmarks {
            throw PipelineError.alignmentFailed
        }

        let embedding = try resolveEmbedding(
            from: portraitCGImage,
            aligned: aligned,
            boundingBox: detection.boundingBox,
            observation: detection.observation
        )
        let demographics = BuffaloLExperimentalEnricher.inferDemographics(fromAlignedFace: aligned)

        guard let portrait = PersonPortraitCropService.cropAndEncodePortrait(
            from: portraitCGImage,
            faceBoundingBox: detection.boundingBox
        ) else {
            throw PipelineError.alignmentFailed
        }

        return IndexedFaceObservation(
            timestamp: timestamp,
            boundingBox: originalBoundingBox,
            embedding: embedding,
            alignedChip: aligned,
            portraitJPEGData: portrait.jpegData,
            portraitPixelSize: portrait.pixelSize,
            qualityComposite: qualityMetrics.qualityComposite,
            blurScore: qualityMetrics.blurScore,
            poseYaw: qualityMetrics.poseYaw,
            posePitch: qualityMetrics.posePitch,
            faceScore: qualityMetrics.faceScore,
            bucketIndex: bucketIndex,
            experimentalGender: demographics?.gender,
            experimentalAgeEstimate: demographics?.ageEstimate
        )
    }

    /// 兼容旧路径：整帧检测后处理（内部仍优先走裁切逻辑时由协调器调用 `processPortraitCrop`）。
    static func processFace(
        cgImage: CGImage,
        scored: FaceQualityGate.ScoredDetection,
        timestamp: TimeInterval,
        bucketIndex: Int
    ) throws -> IndexedFaceObservation {
        guard let candidate = PortraitCachingPipeline.processFace(
            cgImage: cgImage,
            scored: scored,
            timestamp: timestamp,
            bucketIndex: bucketIndex
        ) else {
            throw PipelineError.alignmentFailed
        }
        return try processPortraitCrop(
            portraitCGImage: candidate.portraitCGImage,
            originalBoundingBox: candidate.boundingBox,
            timestamp: timestamp,
            qualityMetrics: scored.metrics,
            bucketIndex: bucketIndex
        )
    }

    private static func resolveLandmarks(
        in cgImage: CGImage,
        detection: FaceDetectionResult
    ) -> FaceAlignmentService.LandmarkPoints? {
        if let buffaloLLandmarks = BuffaloLExperimentalEnricher.resolveLandmarks(
            in: cgImage,
            detection: detection
        ) {
            return buffaloLLandmarks
        }
        if let scrfdLandmarks = detection.scrfdLandmarks {
            return scrfdLandmarks
        }
        if let observation = detection.observation {
            return try? FaceAlignmentService.detectLandmarks(
                in: cgImage,
                faceObservation: observation
            )
        }
        return nil
    }

    /// InspireFace 失败时回退 ArcFace 对齐 chip，避免整帧丢弃。
    private static func resolveEmbedding(
        from cgImage: CGImage,
        aligned: CGImage,
        boundingBox: NormalizedRect,
        observation: VNFaceObservation?
    ) throws -> Data {
        guard let backend = FaceEmbeddingService.resolvedPersonLibraryBackend() else {
            throw PipelineError.embeddingUnavailable
        }

        switch backend {
        case .arcFace:
            return try FaceEmbeddingService.generateEmbedding(fromAligned: aligned)
        case .inspireFace:
            do {
                return try FaceEmbeddingService.generateEmbedding(
                    from: cgImage,
                    faceBoundingBox: boundingBox,
                    faceObservation: observation
                )
            } catch {
                guard ArcFaceEmbeddingEngine.shared.isAvailable else { throw error }
                PersonLibraryLog.logger.warning(
                    "InspireFace 特征失败，回退 ArcFace：\(error.localizedDescription, privacy: .public)"
                )
                return try ArcFaceEmbeddingEngine.shared.generateEmbedding(fromAligned: aligned)
            }
        case .featurePrint:
            throw PipelineError.embeddingUnavailable
        }
    }
}
