import Combine
import Foundation

enum FeedScope {
    case all
    case favorites
}

@MainActor
final class FeedViewModel {
    private(set) var items: [MediaItem] = []
    private let catalog: ContentCatalog
    private let scope: FeedScope
    private let receivesFolderAlerts: Bool

    private var itemIDs: [String] = []
    private(set) var isFeedVisible = false
    private var needsRefreshOnAppear = false
    private var pendingFeedResetOnAppear = false
    private var cancellables = Set<AnyCancellable>()

    var onItemsUpdated: ((Bool) -> Void)?
    var onError: ((Error) -> Void)?
    var onDeleteError: ((Error) -> Void)?
    var onFolderAccessLost: (([String]) -> Void)?

    var isFavoritesScope: Bool { scope == .favorites }
    var shouldLoadCatalogOnStart: Bool { scope == .all }

    init(catalog: ContentCatalog, scope: FeedScope = .all, receivesFolderAlerts: Bool = false) {
        self.catalog = catalog
        self.scope = scope
        self.receivesFolderAlerts = receivesFolderAlerts

        if receivesFolderAlerts {
            catalog.onFolderAccessLost = { [weak self] names in
                Task { @MainActor in
                    self?.onFolderAccessLost?(names)
                }
            }
        }

        catalog.playlistDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.handleCatalogDidChange()
            }
            .store(in: &cancellables)

        FavoriteStore.shared.favoritesDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.handleFavoritesDidChange()
            }
            .store(in: &cancellables)

        PersonFeedFilter.shared.filterDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.handlePersonFilterDidChange()
            }
            .store(in: &cancellables)

        PersonLibraryStore.shared.storeDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.handlePersonLibraryDidChange()
            }
            .store(in: &cancellables)

        _ = applyIfChanged(playlist: catalog.playlist)
    }

    func setFeedVisible(_ visible: Bool) {
        isFeedVisible = visible
        if visible, needsRefreshOnAppear {
            needsRefreshOnAppear = false
            onItemsUpdated?(pendingFeedResetOnAppear)
            pendingFeedResetOnAppear = false
        }
    }

    func loadContent() {
        Task {
            do {
                try await catalog.reload()
            } catch {
                await MainActor.run {
                    self.onError?(error)
                }
            }
        }
    }

    func refreshFromCurrentPlaylist() {
        guard applyIfChanged(playlist: catalog.playlist) else { return }
        onItemsUpdated?(false)
    }

    func deleteMediaItem(at index: Int) {
        guard items.indices.contains(index) else { return }
        let item = items[index]
        Task {
            do {
                try await catalog.deleteMediaItem(item)
            } catch {
                await MainActor.run {
                    self.onDeleteError?(error)
                }
            }
        }
    }

    var isEmpty: Bool {
        items.isEmpty
    }

    private func handleCatalogDidChange() {
        let resetToStart = catalog.consumePendingFeedReset()
        let changed = applyIfChanged(playlist: catalog.playlist)
        guard changed || resetToStart else { return }

        if isFeedVisible {
            onItemsUpdated?(resetToStart)
        } else {
            needsRefreshOnAppear = true
            pendingFeedResetOnAppear = resetToStart
        }
    }

    private func handleFavoritesDidChange() {
        guard scope == .favorites else { return }
        refreshFromCurrentPlaylist()
    }

    private func handlePersonFilterDidChange() {
        guard scope == .all else { return }
        guard applyIfChanged(playlist: catalog.playlist) else { return }
        onItemsUpdated?(false)
    }

    private func handlePersonLibraryDidChange() {
        guard scope == .all, PersonFeedFilter.shared.isActive else { return }
        guard applyIfChanged(playlist: catalog.playlist) else { return }
        if isFeedVisible {
            onItemsUpdated?(false)
        } else {
            needsRefreshOnAppear = true
        }
    }

    @discardableResult
    private func applyIfChanged(playlist: Playlist) -> Bool {
        let newItems: [MediaItem]
        switch scope {
        case .all:
            newItems = filteredAllScopeItems(from: playlist.items)
        case .favorites:
            newItems = FavoriteStore.shared.favoriteItems(from: playlist.items)
        }

        let newIDs = newItems.map(\.id)
        guard newIDs != itemIDs else { return false }
        itemIDs = newIDs
        items = newItems
        return true
    }

    private func filteredAllScopeItems(from items: [MediaItem]) -> [MediaItem] {
        guard let personID = PersonFeedFilter.shared.personID else { return items }
        guard let mediaIDs = try? PersonLibraryStore.shared.mediaItemIDs(forPersonID: personID) else {
            return items
        }
        let allowed = Set(mediaIDs)
        return items.filter { allowed.contains($0.id) }
    }

    var activePersonFilterName: String? {
        guard scope == .all, PersonFeedFilter.shared.isActive else { return nil }
        return PersonFeedFilter.shared.personName
    }
}
