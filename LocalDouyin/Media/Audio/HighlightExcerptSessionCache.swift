import Foundation

/// 当前会话内为每条视频保留已选高能窗口，避免 PlayerPool 对齐时重复随机。
enum HighlightExcerptSessionCache {
    private static let lock = NSLock()
    private static var windows: [String: HighlightExcerptWindow] = [:]
    private static var scored: [String: ScoredHighlightWindow] = [:]

    static func store(_ scoredWindow: ScoredHighlightWindow, for mediaItemID: String) {
        lock.lock()
        scored[mediaItemID] = scoredWindow
        windows[mediaItemID] = scoredWindow.highlightWindow
        lock.unlock()
    }

    static func window(for mediaItemID: String) -> HighlightExcerptWindow? {
        lock.lock()
        defer { lock.unlock() }
        return windows[mediaItemID]
    }

    static func scoredWindow(for mediaItemID: String) -> ScoredHighlightWindow? {
        lock.lock()
        defer { lock.unlock() }
        return scored[mediaItemID]
    }

    static func clear(for mediaItemID: String) {
        lock.lock()
        windows.removeValue(forKey: mediaItemID)
        scored.removeValue(forKey: mediaItemID)
        lock.unlock()
    }
}
