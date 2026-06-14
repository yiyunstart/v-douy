import Foundation
import UniformTypeIdentifiers

final class FileSystemRepository {
    private let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "hevc", "mkv"]

    func scanVideos(in folderURL: URL) throws -> [MediaItem] {
        guard folderURL.startAccessingSecurityScopedResource() else {
            throw ContentCatalogError.folderAccessFailed
        }
        defer { folderURL.stopAccessingSecurityScopedResource() }

        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .nameKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [MediaItem] = []
        for case let fileURL as URL in enumerator {
            guard videoExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }

            items.append(
                MediaItem(
                    id: fileURL.absoluteString,
                    source: .fileSystem,
                    fileURL: fileURL,
                    accessScopeURL: folderURL,
                    duration: 0,
                    creationDate: values?.contentModificationDate,
                    displayName: values?.name ?? fileURL.lastPathComponent
                )
            )
        }
        return items
    }

    func isVideoFile(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }

    func deleteVideo(_ item: MediaItem) throws {
        guard item.source == .fileSystem, let fileURL = item.fileURL else {
            throw ContentCatalogError.deleteFailed
        }

        if let scopeURL = item.accessScopeURL {
            guard scopeURL.startAccessingSecurityScopedResource() else {
                throw ContentCatalogError.folderAccessFailed
            }
            defer { scopeURL.stopAccessingSecurityScopedResource() }
        }

        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch {
            throw ContentCatalogError.deleteFailed
        }
    }
}
