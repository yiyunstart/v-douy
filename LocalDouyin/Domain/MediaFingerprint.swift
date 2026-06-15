import Foundation

/// 用于判断分析缓存是否仍对应当前媒体内容。
struct MediaFingerprint: Codable, Equatable, Sendable {
    let source: MediaSource
    let durationMs: Int
    let pixelWidth: Int?
    let pixelHeight: Int?
    let revisionToken: String

    static func from(_ item: MediaItem) -> MediaFingerprint {
        let durationMs = Int((item.duration * 1_000).rounded())
        let revisionToken: String
        switch item.source {
        case .photoLibrary:
            var parts = [item.id]
            if let creationDate = item.creationDate {
                parts.append(String(Int(creationDate.timeIntervalSince1970)))
            }
            if let pixelWidth = item.pixelWidth, let pixelHeight = item.pixelHeight {
                parts.append("\(pixelWidth)x\(pixelHeight)")
            }
            revisionToken = parts.joined(separator: "|")
        case .fileSystem:
            var parts = [item.id]
            if let creationDate = item.creationDate {
                parts.append(String(Int(creationDate.timeIntervalSince1970)))
            }
            revisionToken = parts.joined(separator: "|")
        }
        return MediaFingerprint(
            source: item.source,
            durationMs: durationMs,
            pixelWidth: item.pixelWidth,
            pixelHeight: item.pixelHeight,
            revisionToken: revisionToken
        )
    }
}
