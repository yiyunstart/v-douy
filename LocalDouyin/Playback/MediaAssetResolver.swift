import AVFoundation
import Foundation

/// 统一解析相册 / 文件系统媒体为 AVPlayerItem。
final class MediaAssetResolver {
    private let photoRepository = PhotoLibraryRepository()
    private let accessManager = BookmarkAccessManager.shared

    func resolvePlayerItem(for item: MediaItem) async throws -> AVPlayerItem {
        if let proxyItem = MediaProxyCache.shared.proxyPlayerItem(for: item) {
            return proxyItem
        }

        switch item.source {
        case .fileSystem:
            guard let fileURL = item.fileURL else {
                throw MediaAssetResolverError.missingURL
            }
            if let scopeURL = item.accessScopeURL {
                guard accessManager.beginAccess(scopeURL) else {
                    throw MediaAssetResolverError.scopeAccessDenied
                }
            }
            return AVPlayerItem(url: fileURL)
        case .photoLibrary:
            return try await photoRepository.resolvePlayerItem(for: item)
        }
    }

    func resolveAsset(for item: MediaItem) async throws -> AVAsset {
        switch item.source {
        case .photoLibrary:
            return try await photoRepository.resolveAVAsset(for: item)
        case .fileSystem:
            let playerItem = try await resolvePlayerItem(for: item)
            return playerItem.asset
        }
    }

    func releaseScope(for item: MediaItem) {
        guard item.source == .fileSystem, let scopeURL = item.accessScopeURL else { return }
        accessManager.endAccess(scopeURL)
    }
}

enum MediaAssetResolverError: LocalizedError {
    case missingURL
    case scopeAccessDenied

    var errorDescription: String? {
        switch self {
        case .missingURL: return "找不到本地视频文件。"
        case .scopeAccessDenied: return "无法访问所选文件夹。"
        }
    }
}
