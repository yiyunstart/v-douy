import Combine
import Foundation

enum ContentCatalogError: LocalizedError {
    case photoLibraryDenied
    case folderAccessFailed
    case deleteFailed

    var errorDescription: String? {
        switch self {
        case .photoLibraryDenied: return "无法访问相册，请在系统设置中开启权限。"
        case .folderAccessFailed: return "无法访问所选文件夹，请前往「设置 → 内容来源」重新授权。"
        case .deleteFailed: return "删除视频失败。"
        }
    }
}

final class ContentCatalog {
    static let shared = ContentCatalog()

    private(set) var playlist = Playlist()
    private(set) var folderBookmarks: [URL] = []
    private var pendingFeedReset = false

    private let photoRepository = PhotoLibraryRepository()
    private let fileRepository = FileSystemRepository()
    private let bookmarkStorage = BookmarkStorage()
    private let sourceEnablement = SourceEnablementStore()
    private let changePublisher = ChangePublisher()

    /// 重装或 bookmark 失效时，已自动移除的文件夹名称。
    var onFolderAccessLost: (([String]) -> Void)?

    var playlistDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    var videoCount: Int { playlist.items.count }

    private init() {
        folderBookmarks = bookmarkStorage.loadBookmarks()
    }

    func reload() async throws {
        var items: [MediaItem] = []

        if sourceEnablement.isPhotoLibraryEnabled() {
            let photoItems = try await photoRepository.fetchVideoItems()
            items.append(contentsOf: photoItems)
        }

        var lostFolderNames: [String] = []
        for folderURL in folderBookmarks {
            guard sourceEnablement.isFolderEnabled(folderURL) else { continue }
            do {
                let folderItems = try fileRepository.scanVideos(in: folderURL)
                items.append(contentsOf: folderItems)
            } catch {
                lostFolderNames.append(folderURL.lastPathComponent)
                bookmarkStorage.removeBookmark(for: folderURL)
            }
        }

        if !lostFolderNames.isEmpty {
            folderBookmarks = bookmarkStorage.loadBookmarks()
        }

        sourceEnablement.pruneFolders(validURLs: folderBookmarks)

        PlayHistoryStore.shared.prune(validIDs: Set(items.map(\.id)))
        VideoAspectCache.shared.prune(validIDs: Set(items.map(\.id)))
        MediaAnalysisStore.reconcile(items: items)
        PlaybackCacheStore.shared.reconcile(items: items)

        var playlist = Playlist(items: items, sortOrder: PlaybackPreferences.sortOrder)
        playlist.applySort()

        let lostNames = lostFolderNames
        let sortedPlaylist = playlist
        await MainActor.run {
            if !lostNames.isEmpty {
                self.onFolderAccessLost?(lostNames)
            }
            self.playlist = sortedPlaylist
            self.changePublisher.send()
            PersonLibraryEngine.shared.catalogDidReload(items: sortedPlaylist.items)
            MediaAnalysisScheduler.shared.scheduleBackground(items: sortedPlaylist.items, limit: 20)
        }
    }

    /// 设置页变更播放顺序时，基于当前列表重新排序并通知 Feed。
    func applyPlaybackPreferences() {
        guard !playlist.items.isEmpty else { return }
        var updated = playlist
        updated.sortOrder = PlaybackPreferences.sortOrder
        updated.applySort()
        playlist = updated
        changePublisher.send()
    }

    /// 随机模式下手动洗牌：清空播放记录，全部视频重新均匀随机排序。
    func shuffleRandomPlaylist() {
        guard !playlist.items.isEmpty else { return }
        var updated = playlist
        updated.sortOrder = .random
        updated.items = PlayHistoryStore.shared.freshShuffle(updated.items)
        playlist = updated
        pendingFeedReset = true
        changePublisher.send()
    }

    func consumePendingFeedReset() -> Bool {
        defer { pendingFeedReset = false }
        return pendingFeedReset
    }

    var randomPlaybackStats: (unplayed: Int, played: Int) {
        let items = playlist.items
        return (
            unplayed: PlayHistoryStore.shared.unplayedCount(in: items),
            played: PlayHistoryStore.shared.playedCount(in: items)
        )
    }

    var isPhotoLibrarySourceEnabled: Bool {
        sourceEnablement.isPhotoLibraryEnabled()
    }

    func setPhotoLibrarySourceEnabled(_ enabled: Bool) {
        sourceEnablement.setPhotoLibraryEnabled(enabled)
    }

    func isFolderSourceEnabled(_ url: URL) -> Bool {
        sourceEnablement.isFolderEnabled(url)
    }

    func setFolderSourceEnabled(_ url: URL, enabled: Bool) {
        sourceEnablement.setFolderEnabled(url, enabled: enabled)
    }

    func addFolderBookmark(from url: URL) throws {
        try bookmarkStorage.saveBookmark(for: url)
        folderBookmarks = bookmarkStorage.loadBookmarks()
    }

    func removeFolder(at url: URL) {
        bookmarkStorage.removeBookmark(for: url)
        sourceEnablement.removeFolder(url)
        folderBookmarks = bookmarkStorage.loadBookmarks()
    }

    func deleteMediaItem(_ item: MediaItem) async throws {
        switch item.source {
        case .photoLibrary:
            try await photoRepository.deleteVideo(localIdentifier: item.id)
        case .fileSystem:
            try fileRepository.deleteVideo(item)
        }

        FavoriteStore.shared.remove(id: item.id)
        PlayHistoryStore.shared.remove(id: item.id)
        VideoAspectCache.shared.remove(id: item.id)
        ThumbnailPipeline.shared.invalidateThumbnail(for: item.id)
        MediaAnalysisStore.remove(mediaItemID: item.id)
        PlaybackCacheStore.shared.remove(mediaItemID: item.id)
        try? PersonLibraryStore.shared.resetMediaItemForReindexing(item.id)

        try await reload()
    }
}
