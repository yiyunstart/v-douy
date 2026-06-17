import CoreGraphics
import Foundation

/// buffalo_l 实验套件：106 点对齐增强 + 性别年龄估计。
enum BuffaloLExperimentalEnricher {
    static func resolveLandmarks(
        in cgImage: CGImage,
        detection: FaceDetectionResult
    ) -> FaceAlignmentService.LandmarkPoints? {
        guard PersonLibraryPreferences.experimentalBuffaloLEnabled else { return nil }

        if PersonLibraryPreferences.experimentalBuffaloLLandmarksEnabled,
           BuffaloLLandmark106Engine.isAvailable,
           let landmarkResult = BuffaloLLandmark106Engine.inferLandmarks(
            in: cgImage,
            faceBox: detection.boundingBox
           ),
           let alignment = BuffaloLLandmark106Engine.alignmentLandmarks(from106: landmarkResult.points) {
            return alignment
        }
        return nil
    }

    static func inferDemographics(fromAlignedFace aligned: CGImage) -> BuffaloLGenderAgeEngine.Result? {
        guard PersonLibraryPreferences.experimentalBuffaloLEnabled else { return nil }
        return BuffaloLGenderAgeEngine.infer(fromAlignedFace: aligned)
    }
}
