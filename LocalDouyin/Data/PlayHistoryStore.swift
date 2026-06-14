import Foundation

final class PlayHistoryStore {
    static let shared = PlayHistoryStore()

    /// 未播放视频在加权排序中的相对权重（已播放为 1）。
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

    func unplayedCount(in items: [MediaItem]) -> Int {
        items.reduce(into: 0) { count, item in
            if !hasPlayed(item) { count += 1 }
        }
    }

    func playedCount(in items: [MediaItem]) -> Int {
        items.count - unplayedCount(in: items)
    }

    /// 加权随机：全部视频参与排序，未播放更容易靠前；若已全部看过则自动清空记录并整库重洗。
    func weightedRandomOrder(_ items: [MediaItem]) -> [MediaItem] {
        guard items.count > 1 else { return items }

        if unplayedCount(in: items) == 0 {
            clearAllPlayed()
            return fisherYatesShuffle(items)
        }

        return items
            .map { item -> (MediaItem, Double) in
                let weight = hasPlayed(item) ? 1.0 : unplayedWeight
                return (item, weightedSortKey(weight: weight))
            }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// 手动洗牌：清空播放记录，并对全部视频做均匀随机排序。
    func freshShuffle(_ items: [MediaItem]) -> [MediaItem] {
        clearAllPlayed()
        return fisherYatesShuffle(items)
    }

    func clearAllPlayed() {
        guard !ids.isEmpty else { return }
        ids.removeAll(keepingCapacity: false)
        persist()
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

    private func fisherYatesShuffle(_ items: [MediaItem]) -> [MediaItem] {
        var array = items
        for index in stride(from: array.count - 1, through: 1, by: -1) {
            let swapIndex = Int.random(in: 0...index)
            if swapIndex != index {
                array.swapAt(index, swapIndex)
            }
        }
        return array
    }

    private func persist() {
        UserDefaults.standard.set(Array(ids), forKey: defaultsKey)
    }
}
