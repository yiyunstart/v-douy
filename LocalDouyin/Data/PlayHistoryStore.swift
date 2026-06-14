import Foundation

final class PlayHistoryStore {
    static let shared = PlayHistoryStore()

    /// 未播放视频在随机排序中的相对权重（已播放为 1）。
    private let unplayedWeight = 3.0

    private let defaultsKey = "played_media_ids"
    private var ids: Set<String>

    private init() {
        let stored = UserDefaults.standard.array(forKey: defaultsKey) as? [String] ?? []
        ids = Set(stored)
    }

    func hasPlayed(_ item: MediaItem) -> Bool {
        ids.contains(item.id)
    }

    func hasPlayed(id: String) -> Bool {
        ids.contains(id)
    }

    func markPlayed(_ item: MediaItem) {
        guard !ids.contains(item.id) else { return }
        ids.insert(item.id)
        persist()
    }

    /// 按权重随机排序：未播放条目更容易排在前面，但仍可能混有已播放视频。
    func weightedRandomOrder(_ items: [MediaItem]) -> [MediaItem] {
        guard items.count > 1 else { return items }

        return items
            .map { item -> (MediaItem, Double) in
                let weight = hasPlayed(item) ? 1.0 : unplayedWeight
                let key = weightedSortKey(weight: weight)
                return (item, key)
            }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    func unplayedCount(in items: [MediaItem]) -> Int {
        items.reduce(into: 0) { count, item in
            if !hasPlayed(item) { count += 1 }
        }
    }

    func remove(id: String) {
        guard ids.remove(id) != nil else { return }
        persist()
    }

    func prune(validIDs: Set<String>) {
        let pruned = ids.intersection(validIDs)
        guard pruned.count != ids.count else { return }
        ids = pruned
        persist()
    }

    private func weightedSortKey(weight: Double) -> Double {
        var random = Double.random(in: 0..<1)
        if random == 0 { random = Double.leastNormalMagnitude }
        return -log(random) / weight
    }

    private func persist() {
        UserDefaults.standard.set(Array(ids), forKey: defaultsKey)
    }
}
