import Foundation

enum FaceDetectorKind: String, Codable, CaseIterable, Sendable {
    case vision
    case scrfd
    case scrfd10g

    var displayName: String {
        switch self {
        case .vision: return "Vision（默认）"
        case .scrfd: return "SCRFD-500m（增强）"
        case .scrfd10g: return "SCRFD-10G（实验 · buffalo_l）"
        }
    }

    /// 设置页可选检测器；10G 仅在实验套件开启时展示。
    static var selectableCases: [FaceDetectorKind] {
        var cases: [FaceDetectorKind] = [.vision, .scrfd]
        if PersonLibraryPreferences.experimentalBuffaloLEnabled {
            cases.append(.scrfd10g)
        }
        return cases
    }
}
