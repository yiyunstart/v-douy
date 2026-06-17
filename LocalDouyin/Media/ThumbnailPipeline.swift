import AVFoundation
import Photos
import UIKit

/// 封面 / 首帧流水线，起播前展示，配合 crossfade 消除黑屏。
final class ThumbnailPipeline {
    static let shared = ThumbnailPipeline()

    private let imageCache = NSCache<NSString, UIImage>()
    private let diskCache = ThumbnailDiskCache.shared
    private let imageManager = PHCachingImageManager()
    private let queue = DispatchQueue(label: "com.localdouyin.thumbnail", qos: .userInitiated)
    private let accessManager = BookmarkAccessManager.shared

    private init() {
        imageCache.countLimit = 120
    }

    func loadThumbnail(for item: MediaItem, size: CGSize, completion: @escaping (UIImage?) -> Void) {
        let provider = VideoDisplayMetadataProvider()
        loadThumbnail(for: item, size: size, displayMetadata: provider.metadata(for: item), completion: completion)
    }

    func loadThumbnail(
        for item: MediaItem,
        size: CGSize,
        displayMetadata: VideoDisplayMetadata,
        completion: @escaping (UIImage?) -> Void
    ) {
        let cacheKey = thumbnailCacheKey(for: item.id, displayMetadata: displayMetadata)
        if let cached = imageCache.object(forKey: cacheKey) {
            completion(cached)
            return
        }
        if let diskImage = diskCache.read(key: cacheKey as String) {
            imageCache.setObject(diskImage, forKey: cacheKey)
            completion(diskImage)
            return
        }

        guard size.width > 0, size.height > 0 else {
            DispatchQueue.main.async { completion(nil) }
            return
        }

        switch item.source {
        case .photoLibrary:
            loadPhotoThumbnail(
                for: item,
                size: size,
                contentMode: displayMetadata.thumbnailContentMode,
                cacheKey: cacheKey,
                completion: completion
            )
        case .fileSystem:
            loadFileThumbnail(
                for: item,
                size: size,
                displayMetadata: displayMetadata,
                cacheKey: cacheKey,
                completion: completion
            )
        }
    }

    func loadThumbnail(for item: MediaItem, size: CGSize, metadataProvider: VideoDisplayMetadataProviding) async -> UIImage? {
        await loadThumbnail(for: item, size: size, displayMetadata: metadataProvider.metadata(for: item))
    }

    func loadThumbnail(for item: MediaItem, size: CGSize) async -> UIImage? {
        await loadThumbnail(for: item, size: size, metadataProvider: VideoDisplayMetadataProvider())
    }

    func loadThumbnail(for item: MediaItem, size: CGSize, displayMetadata: VideoDisplayMetadata) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let gate = ThumbnailContinuationGate(continuation: continuation)
            loadThumbnail(for: item, size: size, displayMetadata: displayMetadata) { image in
                gate.resume(returning: image)
            }
        }
    }

    func prefetch(
        items: [MediaItem],
        around index: Int,
        size: CGSize,
        metadataProvider: VideoDisplayMetadataProviding,
        radius: Int = FeedScrollTuning.thumbnailPrefetchRadius
    ) {
        guard !items.isEmpty else { return }
        let indices = (-radius...radius).compactMap { offset -> Int? in
            let target = index + offset
            return items.indices.contains(target) ? target : nil
        }
        prefetch(items: items, indices: indices, size: size, metadataProvider: metadataProvider)
    }

    /// 由 `UICollectionViewDataSourcePrefetching` 或窗口预取调用。
    func prefetch(
        items: [MediaItem],
        indices: [Int],
        size: CGSize,
        metadataProvider: VideoDisplayMetadataProviding
    ) {
        guard size.width > 0, size.height > 0 else { return }

        for index in indices {
            guard items.indices.contains(index) else { continue }
            let item = items[index]
            let metadata = metadataProvider.metadata(for: item)
            loadThumbnail(for: item, size: size, displayMetadata: metadata) { _ in }
            if let profile = VisionAnalysisCache.shared.load(mediaItemID: item.id, item: item),
               let time = profile.bestThumbnailTime {
                prefetchTimedThumbnail(for: item, at: time, size: size, displayMetadata: metadata)
            }
            if HighlightExcerptPreferences.isEnabled,
               let start = PlaybackCacheStore.shared.hint(for: item.id)?.highlightStart {
                prefetchTimedThumbnail(for: item, at: start, size: size, displayMetadata: metadata)
            }
        }
    }

    func prefetchVisionThumbnail(for item: MediaItem, profile: VisionAnalysisProfile) {
        guard let time = profile.bestThumbnailTime else { return }
        let metadata = VideoDisplayMetadataProvider().metadata(for: item)
        prefetchTimedThumbnail(for: item, at: time, size: CGSize(width: 720, height: 1280), displayMetadata: metadata)
    }

    func prefetchTimedThumbnail(
        for item: MediaItem,
        at time: TimeInterval,
        size: CGSize,
        displayMetadata: VideoDisplayMetadata
    ) {
        let cacheKey = timedThumbnailCacheKey(for: item.id, time: time, displayMetadata: displayMetadata)
        if diskCache.read(key: cacheKey as String) != nil { return }

        Task {
            do {
                let asset = try await MediaAssetResolver().resolveAsset(for: item)
                let cgImage = try await VisionFrameBus.shared.frame(for: item.id, asset: asset, at: time)
                let image = UIImage(cgImage: cgImage)
                store(image, cacheKey: cacheKey)
            } catch {
                // 关键帧封面失败时静默降级。
            }
        }
    }

    func clear() {
        imageCache.removeAllObjects()
        diskCache.clear()
    }

    func invalidateThumbnail(for itemID: String) {
        for mode in ["fit", "fill"] {
            let key = "\(itemID)|\(mode)" as NSString
            imageCache.removeObject(forKey: key)
            diskCache.remove(key: key as String)
        }
    }

    /// 同步读取内存 / 磁盘缓存，供切换视频时即时展示过渡封面。
    func cachedThumbnail(for item: MediaItem, displayMetadata: VideoDisplayMetadata) -> UIImage? {
        let cacheKey = thumbnailCacheKey(for: item.id, displayMetadata: displayMetadata)
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }
        if let diskImage = diskCache.read(key: cacheKey as String) {
            imageCache.setObject(diskImage, forKey: cacheKey)
            return diskImage
        }
        return nil
    }

    private func thumbnailCacheKey(for itemID: String, displayMetadata: VideoDisplayMetadata) -> NSString {
        let mode = displayMetadata.isLandscape ? "fit" : "fill"
        return "\(itemID)|\(mode)" as NSString
    }

    private func timedThumbnailCacheKey(
        for itemID: String,
        time: TimeInterval,
        displayMetadata: VideoDisplayMetadata
    ) -> NSString {
        let mode = displayMetadata.isLandscape ? "fit" : "fill"
        let ms = Int((time * 1_000).rounded())
        return "\(itemID)|\(mode)|t\(ms)" as NSString
    }

    private func loadPhotoThumbnail(
        for item: MediaItem,
        size: CGSize,
        contentMode: PHImageContentMode,
        cacheKey: NSString,
        completion: @escaping (UIImage?) -> Void
    ) {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil)
        guard let asset = assets.firstObject else {
            DispatchQueue.main.async { completion(nil) }
            return
        }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true

        imageManager.requestImage(
            for: asset,
            targetSize: size,
            contentMode: contentMode,
            options: options
        ) { [weak self] image, info in
            if Self.isDegradedPhotoThumbnail(info) {
                return
            }
            if let image {
                self?.store(image, cacheKey: cacheKey)
            }
            DispatchQueue.main.async {
                completion(image)
            }
        }
    }

    private static func isDegradedPhotoThumbnail(_ info: [AnyHashable: Any]?) -> Bool {
        (info?[PHImageResultIsDegradedKey] as? Bool) == true
    }

    private func loadFileThumbnail(
        for item: MediaItem,
        size: CGSize,
        displayMetadata: VideoDisplayMetadata,
        cacheKey: NSString,
        completion: @escaping (UIImage?) -> Void
    ) {
        guard let url = item.fileURL else {
            DispatchQueue.main.async { completion(nil) }
            return
        }

        let cacheKeyString = cacheKey as String

        queue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let generate = {
                let asset = AVURLAsset(url: url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = self.thumbnailMaximumSize(for: displayMetadata, targetSize: size)

                let time = CMTime(seconds: 0, preferredTimescale: 600)
                guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }

                let image = UIImage(cgImage: cgImage)
                self.store(image, cacheKey: cacheKeyString as NSString)
                DispatchQueue.main.async {
                    completion(image)
                }
            }

            if let scopeURL = item.accessScopeURL {
                _ = self.accessManager.withAccess(scopeURL, perform: generate)
            } else {
                generate()
            }
        }
    }

    private func thumbnailMaximumSize(for metadata: VideoDisplayMetadata, targetSize: CGSize) -> CGSize {
        guard metadata.isLandscape, targetSize.width > 0, targetSize.height > 0 else {
            return targetSize
        }

        let widthScale = targetSize.width / metadata.displayWidth
        let heightScale = targetSize.height / metadata.displayHeight
        let scale = min(widthScale, heightScale)
        return CGSize(
            width: max(metadata.displayWidth * scale, 1),
            height: max(metadata.displayHeight * scale, 1)
        )
    }

    private func store(_ image: UIImage, cacheKey: NSString) {
        imageCache.setObject(image, forKey: cacheKey)
        diskCache.write(key: cacheKey as String, image: image)
    }
}

private final class ThumbnailContinuationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UIImage?, Never>?

    init(continuation: CheckedContinuation<UIImage?, Never>) {
        self.continuation = continuation
    }

    func resume(returning image: UIImage?) {
        lock.lock()
        guard let continuation else {
            lock.unlock()
            return
        }
        self.continuation = nil
        lock.unlock()
        continuation.resume(returning: image)
    }
}
