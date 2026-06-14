import Foundation

enum FeedFocusResolver {
    static func targetIndex(
        previousFocusedID: String?,
        previousIndex: Int,
        items: [MediaItem],
        resetToStart: Bool
    ) -> Int {
        guard !items.isEmpty else { return 0 }
        if resetToStart { return 0 }
        if let previousFocusedID,
           let index = items.firstIndex(where: { $0.id == previousFocusedID }) {
            return index
        }
        return min(max(previousIndex, 0), items.count - 1)
    }
}
