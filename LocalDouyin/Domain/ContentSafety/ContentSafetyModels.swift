import CoreGraphics
import Foundation

struct NsfwDetection: Sendable, Equatable {
    let label: String
    let confidence: Float
    let box: NormalizedRect
}

struct ContentSafetyFrameResult: Sendable, Equatable {
    let timestamp: TimeInterval
    let imageSize: CGSize
    let detections: [NsfwDetection]
    let modelReady: Bool
    let statusMessage: String

    static let empty = ContentSafetyFrameResult(
        timestamp: 0,
        imageSize: .zero,
        detections: [],
        modelReady: false,
        statusMessage: ""
    )
}

enum NudeNetClassLabels {
    static let ordered = [
        "FEMALE_GENITALIA_COVERED",
        "FACE_FEMALE",
        "BUTTOCKS_EXPOSED",
        "FEMALE_BREAST_EXPOSED",
        "FEMALE_GENITALIA_EXPOSED",
        "MALE_BREAST_EXPOSED",
        "ANUS_EXPOSED",
        "FEET_EXPOSED",
        "BELLY_COVERED",
        "FEET_COVERED",
        "ARMPITS_COVERED",
        "ARMPITS_EXPOSED",
        "FACE_MALE",
        "BELLY_EXPOSED",
        "MALE_GENITALIA_EXPOSED",
        "ANUS_COVERED",
        "FEMALE_BREAST_COVERED",
        "BUTTOCKS_COVERED",
    ]

    static func displayName(for label: String) -> String {
        switch label {
        case "FEMALE_GENITALIA_COVERED": return "女性私处(遮挡)"
        case "FACE_FEMALE": return "女性面部"
        case "BUTTOCKS_EXPOSED": return "臀部(暴露)"
        case "FEMALE_BREAST_EXPOSED": return "女性胸部(暴露)"
        case "FEMALE_GENITALIA_EXPOSED": return "女性私处(暴露)"
        case "MALE_BREAST_EXPOSED": return "男性胸部(暴露)"
        case "ANUS_EXPOSED": return "肛门(暴露)"
        case "FEET_EXPOSED": return "脚部(暴露)"
        case "BELLY_COVERED": return "腹部(遮挡)"
        case "FEET_COVERED": return "脚部(遮挡)"
        case "ARMPITS_COVERED": return "腋下(遮挡)"
        case "ARMPITS_EXPOSED": return "腋下(暴露)"
        case "FACE_MALE": return "男性面部"
        case "BELLY_EXPOSED": return "腹部(暴露)"
        case "MALE_GENITALIA_EXPOSED": return "男性私处(暴露)"
        case "ANUS_COVERED": return "肛门(遮挡)"
        case "FEMALE_BREAST_COVERED": return "女性胸部(遮挡)"
        case "BUTTOCKS_COVERED": return "臀部(遮挡)"
        default: return label
        }
    }
}
