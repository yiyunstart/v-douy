import Foundation

protocol VideoDisplayMetadataProviding {
    func metadata(for item: MediaItem) -> VideoDisplayMetadata
    func isProbed(for item: MediaItem) -> Bool
    func needsPlaybackProbe(for item: MediaItem) -> Bool
}

final class VideoDisplayMetadataProvider: VideoDisplayMetadataProviding {
    private let cache: VideoAspectCache

    init(cache: VideoAspectCache = .shared) {
        self.cache = cache
    }

    func metadata(for item: MediaItem) -> VideoDisplayMetadata {
        if let hint = PlaybackCacheStore.shared.hint(for: item.id) {
            return hint.displayMetadata
        }
        if let cached = cache.metadata(for: item.id) {
            return cached
        }
        if let width = item.pixelWidth, let height = item.pixelHeight,
           let metadata = VideoDisplayMetadata.fromPixelSize(width: width, height: height) {
            return metadata
        }
        return .portraitFillDefault
    }

    func isProbed(for item: MediaItem) -> Bool {
        !cache.needsProbe(for: item.id)
    }

    /// 文件夹视频在精确探测完成前延迟 attach，避免横屏先裁切后 letterbox。
    func needsPlaybackProbe(for item: MediaItem) -> Bool {
        guard item.source == .fileSystem else { return false }
        return cache.needsProbe(for: item.id)
    }
}
