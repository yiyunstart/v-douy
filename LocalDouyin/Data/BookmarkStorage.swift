import Foundation

final class BookmarkStorage {
    private let defaultsKey = "folder_bookmarks"

    func saveBookmark(for url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else {
            throw ContentCatalogError.folderAccessFailed
        }
        defer { url.stopAccessingSecurityScopedResource() }

        let data = try url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )

        var bookmarks = loadBookmarkDataList()
        bookmarks.removeAll { existing in
            guard let resolved = resolveURL(from: existing) else { return false }
            return sameResource(resolved, url)
        }
        bookmarks.append(data)
        UserDefaults.standard.set(bookmarks, forKey: defaultsKey)
    }

    func removeBookmark(for url: URL) {
        let bookmarks = loadBookmarkDataList().filter { data in
            guard let resolved = resolveURL(from: data) else { return false }
            return !sameResource(resolved, url)
        }
        UserDefaults.standard.set(bookmarks, forKey: defaultsKey)
    }

    func loadBookmarks() -> [URL] {
        let bookmarks = loadBookmarkDataList()
        var resolvedURLs: [URL] = []
        var updatedBookmarks: [Data] = []
        var changed = false

        for data in bookmarks {
            guard let resolved = resolveAndRefresh(data) else {
                changed = true
                continue
            }
            if resolved.data != data {
                changed = true
            }
            updatedBookmarks.append(resolved.data)
            resolvedURLs.append(resolved.url)
        }

        if changed {
            UserDefaults.standard.set(updatedBookmarks, forKey: defaultsKey)
        }

        return resolvedURLs
    }

    private func loadBookmarkDataList() -> [Data] {
        UserDefaults.standard.array(forKey: defaultsKey) as? [Data] ?? []
    }

    private struct ResolvedBookmark {
        let url: URL
        let data: Data
    }

    private func resolveAndRefresh(_ data: Data) -> ResolvedBookmark? {
        var isStale = false
        guard let url = resolveURL(from: data, isStale: &isStale) else {
            return nil
        }

        var storedData = data
        if isStale {
            if url.startAccessingSecurityScopedResource() {
                defer { url.stopAccessingSecurityScopedResource() }
                if let refreshed = try? url.bookmarkData(
                    options: .minimalBookmark,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                ) {
                    storedData = refreshed
                }
            }
        }

        return ResolvedBookmark(url: url, data: storedData)
    }

    private func resolveURL(from data: Data, isStale: inout Bool) -> URL? {
        try? URL(
            resolvingBookmarkData: data,
            options: .withoutUI,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }

    private func resolveURL(from data: Data) -> URL? {
        var isStale = false
        return resolveURL(from: data, isStale: &isStale)
    }

    private func sameResource(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL.path == rhs.standardizedFileURL.path
    }
}
