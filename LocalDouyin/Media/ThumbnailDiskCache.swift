import UIKit

/// 封面磁盘 LRU 缓存（Caches/thumbnails）。
final class ThumbnailDiskCache {
    static let shared = ThumbnailDiskCache()

    private let directory: URL
    private let maxEntries = 200
    private let queue = DispatchQueue(label: "com.localdouyin.thumbnail.disk", qos: .utility)

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func read(key: String) -> UIImage? {
        queue.sync {
            let url = fileURL(for: key)
            guard FileManager.default.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url),
                  let image = UIImage(data: data) else {
                return nil
            }
            touch(url)
            return image
        }
    }

    func write(key: String, image: UIImage) {
        queue.async { [weak self] in
            guard let self,
                  let data = OpaqueJPEGEncoder.jpegData(from: image, compressionQuality: 0.82) else { return }
            let url = self.fileURL(for: key)
            try? data.write(to: url, options: .atomic)
            self.touch(url)
            self.trimIfNeeded()
        }
    }

    func remove(key: String) {
        queue.async { [weak self] in
            guard let self else { return }
            let url = self.fileURL(for: key)
            try? FileManager.default.removeItem(at: url)
        }
    }

    func clear() {
        queue.async { [weak self] in
            guard let self else { return }
            try? FileManager.default.removeItem(at: self.directory)
            try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        }
    }

    func hasAnyThumbnail(for mediaItemID: String) -> Bool {
        queue.sync {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { return false }
            let prefix = Data(mediaItemID.utf8).base64EncodedString()
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "+", with: "-")
            return files.contains { $0.lastPathComponent.hasPrefix(prefix) }
        }
    }

    func prune(validMediaItemIDs: Set<String>) {
        queue.async { [weak self] in
            guard let self,
                  let files = try? FileManager.default.contentsOfDirectory(
                    at: self.directory,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                  ) else { return }

            for url in files {
                let name = url.deletingPathExtension().lastPathComponent
                let isKnown = validMediaItemIDs.contains { mediaItemID in
                    let hashed = Data(mediaItemID.utf8).base64EncodedString()
                        .replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: "+", with: "-")
                    return name.hasPrefix(hashed)
                }
                if !isKnown {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    private func fileURL(for key: String) -> URL {
        let hashed = Data(key.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
        return directory.appendingPathComponent(hashed + ".jpg")
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func trimIfNeeded() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        guard files.count > maxEntries else { return }

        let sorted = files.sorted {
            let d0 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let d1 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d0 < d1
        }

        for url in sorted.prefix(files.count - maxEntries) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
