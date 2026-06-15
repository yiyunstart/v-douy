import Foundation

struct PlaybackHint: Codable, Equatable, Sendable {
    let mediaItemID: String
    let fingerprint: MediaFingerprint
    var displayMetadata: VideoDisplayMetadata
    var highlightStart: TimeInterval?
    var highlightStrategy: String?
    var lastAccess: Date
    var playCount: Int
    var priorityScore: Double

    static func priorityScore(playCount: Int, unplayed: Bool, lastAccess: Date) -> Double {
        let recency: Double
        let days = Date().timeIntervalSince(lastAccess) / 86_400
        recency = max(0, 1 - min(days, 7) / 7)
        return Double(playCount) * 2 + (unplayed ? 3 : 0) + recency
    }
}

struct PlaybackSession: Codable, Equatable, Sendable {
    var lastFocusItemID: String?
    var scope: String
    var savedAt: Date

    static let defaultScope = "all"

    static var empty: PlaybackSession {
        PlaybackSession(lastFocusItemID: nil, scope: defaultScope, savedAt: .distantPast)
    }
}
