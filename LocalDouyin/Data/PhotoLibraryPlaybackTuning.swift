import AVFoundation
import CoreGraphics
import Foundation

enum PhotoLibraryPlaybackTuning {
    /// Feed 播放长边上限（约 1080p），4K 相册视频仍走 Photos 原片，但解码器输出限制在此以内。
    static let feedMaxLongEdge: CGFloat = 1920

    static func shouldDownscaleForFeed(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        return CGFloat(max(width, height)) > feedMaxLongEdge
    }

    static func preferredMaximumResolution(width: Int, height: Int) -> CGSize? {
        guard shouldDownscaleForFeed(width: width, height: height) else { return nil }
        let scale = feedMaxLongEdge / CGFloat(max(width, height))
        return CGSize(
            width: max(CGFloat(width) * scale, 1),
            height: max(CGFloat(height) * scale, 1)
        )
    }

    static func configure(playerItem: AVPlayerItem, mediaItem: MediaItem) {
        guard mediaItem.source == .photoLibrary,
              let width = mediaItem.pixelWidth,
              let height = mediaItem.pixelHeight,
              let target = preferredMaximumResolution(width: width, height: height) else { return }
        playerItem.preferredMaximumResolution = target
    }
}
