import Foundation

struct Playlist {
    var items: [MediaItem]
    var sortOrder: SortOrder

    enum SortOrder: String, CaseIterable, Codable {
        case creationDateDescending
        case creationDateAscending
        case nameAscending
        case random

        var title: String {
            switch self {
            case .creationDateDescending: return "最新优先"
            case .creationDateAscending: return "最早优先"
            case .nameAscending: return "名称"
            case .random: return "随机播放"
            }
        }
    }

    init(items: [MediaItem] = [], sortOrder: SortOrder = .creationDateDescending) {
        self.items = items
        self.sortOrder = sortOrder
    }

    mutating func applySort() {
        switch sortOrder {
        case .creationDateDescending:
            items.sort {
                ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast)
            }
        case .creationDateAscending:
            items.sort {
                ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast)
            }
        case .nameAscending:
            items.sort {
                ($0.displayName ?? "").localizedCaseInsensitiveCompare($1.displayName ?? "") == .orderedAscending
            }
        case .random:
            items = PlayHistoryStore.shared.weightedRandomOrder(items)
        }
    }
}
