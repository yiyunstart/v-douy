import CoreGraphics
import Foundation

/// SCRFD-500m；实现已迁移至 `SCRFDCoreMLFaceDetector`。
typealias SCRFCFaceDetector = SCRFDCoreMLFaceDetector

extension SCRFCFaceDetector {
    static var isAvailable: Bool {
        SCRFDDetectors.scrfd500m.isAvailable
    }

    static func makeDefault() -> SCRFCFaceDetector {
        SCRFDDetectors.scrfd500m
    }
}
