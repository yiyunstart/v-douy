import CoreGraphics
import Foundation
import Vision

protocol FaceDetectorProtocol {
    func detectFaces(in cgImage: CGImage) throws -> [FaceDetectionResult]
}

enum FaceDetectorFactory {
    static func makeDetector() -> FaceDetectorProtocol {
        switch PersonLibraryPreferences.faceDetector {
        case .vision:
            return VisionFaceDetector()
        case .scrfd:
            if SCRFDDetectors.scrfd500m.isAvailable {
                return SCRFDDetectors.scrfd500m
            }
            return VisionFaceDetector()
        case .scrfd10g:
            if PersonLibraryPreferences.experimentalBuffaloLEnabled,
               SCRFDDetectors.scrfd10g.isAvailable {
                return SCRFDDetectors.scrfd10g
            }
            if SCRFDDetectors.scrfd500m.isAvailable {
                return SCRFDDetectors.scrfd500m
            }
            return VisionFaceDetector()
        }
    }
}

struct VisionFaceDetector: FaceDetectorProtocol {
    func detectFaces(in cgImage: CGImage) throws -> [FaceDetectionResult] {
        try FaceDetectionService.detectFaces(in: cgImage)
    }
}
