import AVFoundation
import Foundation
import Photos

enum PhotoLibraryRepositoryError: LocalizedError {
    case unauthorized
    case fetchFailed
    case timedOut
    case deleteFailed

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "相册访问未授权。"
        case .fetchFailed: return "读取相册视频失败。"
        case .timedOut: return "读取相册视频超时，请确认模拟器/设备中视频已下载到本地。"
        case .deleteFailed: return "从相册删除视频失败。"
        }
    }
}

final class PhotoLibraryRepository {
    func fetchVideoItems() async throws -> [MediaItem] {
        let status = await requestAuthorization()
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryRepositoryError.unauthorized
        }

        return try await Task.detached(priority: .userInitiated) {
            var results: [MediaItem] = []

            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)

            let assets = PHAsset.fetchAssets(with: options)
            assets.enumerateObjects { asset, _, _ in
                results.append(
                    MediaItem(
                        id: asset.localIdentifier,
                        source: .photoLibrary,
                        fileURL: nil,
                        duration: asset.duration,
                        creationDate: asset.creationDate,
                        displayName: nil,
                        pixelWidth: asset.pixelWidth,
                        pixelHeight: asset.pixelHeight
                    )
                )
            }

            return results
        }.value
    }

    func resolvePlayerItem(for item: MediaItem) async throws -> AVPlayerItem {
        let avAsset = try await resolveAVAsset(for: item)
        let playerItem = AVPlayerItem(asset: avAsset)
        PhotoLibraryPlaybackTuning.configure(playerItem: playerItem, mediaItem: item)
        return playerItem
    }

    func resolveAVAsset(for item: MediaItem) async throws -> AVAsset {
        guard item.source == .photoLibrary else {
            throw PhotoLibraryRepositoryError.fetchFailed
        }

        return try await PhotoLibraryAssetCache.shared.asset(for: item.id) {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil)
            guard let asset = assets.firstObject else {
                throw PhotoLibraryRepositoryError.fetchFailed
            }
            return try await self.requestAVAsset(for: asset)
        }
    }

    private func requestAVAsset(for asset: PHAsset) async throws -> AVAsset {
        try await withThrowingTaskGroup(of: AVAsset.self) { group in
            group.addTask {
                try await self.requestAVAssetOnce(for: asset)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 45_000_000_000)
                throw PhotoLibraryRepositoryError.timedOut
            }

            defer { group.cancelAll() }

            guard let asset = try await group.next() else {
                throw PhotoLibraryRepositoryError.fetchFailed
            }
            return asset
        }
    }

    private func requestAVAssetOnce(for asset: PHAsset) async throws -> AVAsset {
        try await withCheckedThrowingContinuation { continuation in
            let resumeOnce = ResumeOnce<AVAsset>(continuation: continuation)

            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.version = .current

            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                if let cancelled = info?[PHImageCancelledKey] as? Bool, cancelled {
                    resumeOnce.fail(PhotoLibraryRepositoryError.fetchFailed)
                    return
                }

                if let error = info?[PHImageErrorKey] as? Error {
                    resumeOnce.fail(error)
                    return
                }

                if let isDegraded = info?[PHImageResultIsDegradedKey] as? Bool, isDegraded {
                    return
                }

                if let avAsset {
                    resumeOnce.succeed(avAsset)
                    return
                }

                // 等待 iCloud 下载或后续非 degraded 回调。
            }
        }
    }

    func resolvePlayableURL(for item: MediaItem) async throws -> URL {
        let playerItem = try await resolvePlayerItem(for: item)
        let asset = await playerItem.asset
        guard let urlAsset = asset as? AVURLAsset else {
            throw PhotoLibraryRepositoryError.fetchFailed
        }
        return urlAsset.url
    }

    func authorizationStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func deleteVideo(localIdentifier: String) async throws {
        let status = await requestAuthorization()
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryRepositoryError.unauthorized
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
            guard let asset = assets.firstObject else {
                continuation.resume(throwing: PhotoLibraryRepositoryError.fetchFailed)
                return
            }

            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets([asset] as NSArray)
            }) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoLibraryRepositoryError.deleteFailed)
                }
            }
        }
    }

    private func requestAuthorization() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard current == .notDetermined else { return current }
        return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }
}

/// PHImageManager 回调可能多次触发，防止 continuation 重复 resume 导致闪退。
private final class ResumeOnce<T> {
    private var continuation: CheckedContinuation<T, Error>?
    private let lock = NSLock()

    init(continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func succeed(_ value: T) {
        lock.lock()
        defer { lock.unlock() }
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: value)
    }

    func fail(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(throwing: error)
    }
}
