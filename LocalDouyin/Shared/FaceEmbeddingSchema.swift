import Foundation

/// 人脸 embedding 后端与维度元数据（切换后端后须重建索引）。
enum FaceEmbeddingBackend: String, CaseIterable, Identifiable {
    /// 仅用于历史 schema；人员库 **不得** 使用（那是图片 FeaturePrint，不是人脸 Re-ID）。
    case featurePrint
    case arcFace
    case inspireFace

    /// 人员库可选后端：512 维人脸身份向量（ArcFace / InspireFace）。
    static let personLibraryCases: [FaceEmbeddingBackend] = [.arcFace, .inspireFace]

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .featurePrint: return "Vision FeaturePrint（非人员库）"
        case .arcFace: return "ArcFace"
        case .inspireFace: return "InspireFace"
        }
    }

    var supportsPersonLibrary: Bool {
        switch self {
        case .arcFace, .inspireFace: return true
        case .featurePrint: return false
        }
    }

    var schemaVersion: Int {
        switch self {
        case .featurePrint: return 1
        case .arcFace: return 2
        case .inspireFace: return 3
        }
    }

    var embeddingDimension: Int {
        switch self {
        case .featurePrint: return 0 // 变长，由 Vision 决定
        case .arcFace, .inspireFace: return 512
        }
    }

    var defaultMatchThreshold: Float {
        switch self {
        case .featurePrint: return 0.24
        case .arcFace, .inspireFace: return 0.38
        }
    }

    var defaultAmbiguousMatchMargin: Float {
        switch self {
        case .featurePrint: return 0.05
        case .arcFace, .inspireFace: return 0.06
        }
    }
}

enum FaceEmbeddingSchema {
    static let arcFaceInputSize = 112
    static let arcFaceMean: Float = 127.5
    static let arcFaceScale: Float = 127.5
    static let embeddingDimension = 512

    /// ArcFace 对齐前先裁人脸方形区域（相对脸框/关键点包络）。
    static let arcFaceCropExpansion: CGFloat = 1.5

    /// InspireFace track 输入边长（与 session detectPixelLevel=160 匹配，640=160×4）。
    static let inspireFaceTrackInputSide = 640
    /// InspireFace 相对检测框的方形裁剪放大倍率。
    static let inspireFaceCropExpansion: CGFloat = 1.5
}
