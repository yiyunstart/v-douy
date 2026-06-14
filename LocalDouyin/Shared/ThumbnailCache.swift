import Photos
import UIKit

final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let imageManager = PHCachingImageManager()
    private var memoryCache: [String: UIImage] = [:]

    func thumbnail(for item: MediaItem, size: CGSize, completion: @escaping (UIImage?) -> Void) {
        if let cached = memoryCache[item.id] {
            completion(cached)
            return
        }

        switch item.source {
        case .photoLibrary:
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil)
            guard let asset = assets.firstObject else {
                completion(nil)
                return
            }
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            imageManager.requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFill,
                options: options
            ) { [weak self] image, _ in
                if let image {
                    self?.memoryCache[item.id] = image
                }
                completion(image)
            }
        case .fileSystem:
            completion(nil)
        }
    }

    func clear() {
        memoryCache.removeAll()
    }
}
