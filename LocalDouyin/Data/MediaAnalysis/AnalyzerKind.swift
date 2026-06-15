import Foundation

enum AnalyzerKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case audio
    case safety
    case vision
    case feature
    case segments

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .audio: return "音轨分析"
        case .safety: return "内容安全"
        case .vision: return "视觉分析"
        case .feature: return "相似指纹"
        case .segments: return "高能节选记录"
        }
    }

    var schemaVersion: Int {
        switch self {
        case .audio: return 1
        case .safety: return 1
        case .vision: return 1
        case .feature: return 1
        case .segments: return 1
        }
    }
}

enum MediaAnalysisBlobPath {
    static let rootDirectoryName = "MediaAnalysis"

    static func rootURL() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(rootDirectoryName, isDirectory: true)
    }

    static func subdirectory(for kind: AnalyzerKind) -> URL {
        rootURL().appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    static func fileURL(kind: AnalyzerKind, mediaItemID: String, fileExtension: String) -> URL {
        let hashed = hashedFileName(for: mediaItemID)
        return subdirectory(for: kind).appendingPathComponent(hashed + "." + fileExtension)
    }

    static func legacyAudioFileURL(mediaItemID: String) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("audio_analysis", isDirectory: true)
        let hashed = hashedFileName(for: mediaItemID)
        return directory.appendingPathComponent(hashed + ".json")
    }

    static func hashedFileName(for key: String) -> String {
        Data(key.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
    }
}
