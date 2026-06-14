import Combine
import Foundation

final class FavoriteStore {
    static let shared = FavoriteStore()

    private let defaultsKey = "favorite_media_ids"
    private let changePublisher = ChangePublisher()
    private var ids: Set<String>

    var favoritesDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    private init() {
        let stored = UserDefaults.standard.array(forKey: defaultsKey) as? [String] ?? []
        ids = Set(stored)
    }

    func isFavorite(_ item: MediaItem) -> Bool {
        ids.contains(item.id)
    }

    func isFavorite(id: String) -> Bool {
        ids.contains(id)
    }

    func remove(id: String) {
        guard ids.remove(id) != nil else { return }
        persist()
        changePublisher.send()
    }

    @discardableResult
    func toggle(_ item: MediaItem) -> Bool {
        let added: Bool
        if ids.contains(item.id) {
            ids.remove(item.id)
            added = false
        } else {
            ids.insert(item.id)
            added = true
        }
        persist()
        changePublisher.send()
        return added
    }

    func favoriteItems(from items: [MediaItem]) -> [MediaItem] {
        items.filter { ids.contains($0.id) }
    }

    var count: Int { ids.count }

    private func persist() {
        UserDefaults.standard.set(Array(ids), forKey: defaultsKey)
    }
}
