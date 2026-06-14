import AVFoundation
import CoreGraphics
import UIKit

enum BodyPoseCoordinateMapper {
    /// Vision 归一化框（左下原点）→ 播放 overlay 视图坐标。
    static func viewRect(
        for normalized: NormalizedRect,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata
    ) -> CGRect {
        viewRect(
            for: normalized,
            videoSize: videoSize,
            viewSize: viewSize,
            videoGravity: metadata.videoGravity
        )
    }

    static func viewRect(
        for normalized: NormalizedRect,
        videoSize: CGSize,
        viewSize: CGSize,
        videoGravity: AVLayerVideoGravity
    ) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0,
              viewSize.width > 0, viewSize.height > 0 else {
            return .zero
        }

        let displayRect = videoDisplayRect(
            viewSize: viewSize,
            videoSize: videoSize,
            videoGravity: videoGravity
        )

        let x = displayRect.minX + normalized.x * displayRect.width
        let y = displayRect.minY + (1 - normalized.y - normalized.height) * displayRect.height
        let width = normalized.width * displayRect.width
        let height = normalized.height * displayRect.height

        return CGRect(x: x, y: y, width: width, height: height).standardized
    }

    /// 与 `AVPlayerLayer` 一致的「视频内容在视图中的占位矩形」（Fill 时可能超出 view 边界）。
    static func videoDisplayRect(
        viewSize: CGSize,
        videoSize: CGSize,
        videoGravity: AVLayerVideoGravity
    ) -> CGRect {
        let videoAspect = videoSize.width / videoSize.height
        let viewAspect = viewSize.width / viewSize.height

        switch videoGravity {
        case .resizeAspect:
            if videoAspect > viewAspect {
                let width = viewSize.width
                let height = width / videoAspect
                let originY = (viewSize.height - height) / 2
                return CGRect(x: 0, y: originY, width: width, height: height)
            }
            let height = viewSize.height
            let width = height * videoAspect
            let originX = (viewSize.width - width) / 2
            return CGRect(x: originX, y: 0, width: width, height: height)

        case .resizeAspectFill:
            if videoAspect > viewAspect {
                let height = viewSize.height
                let width = height * videoAspect
                let originX = (viewSize.width - width) / 2
                return CGRect(x: originX, y: 0, width: width, height: height)
            }
            let width = viewSize.width
            let height = width / videoAspect
            let originY = (viewSize.height - height) / 2
            return CGRect(x: 0, y: originY, width: width, height: height)

        default:
            return CGRect(origin: .zero, size: viewSize)
        }
    }

    /// 标注框与 `viewSize` 的交集；用于判断是否在可见区域内。
    static func visibleIntersection(
        for normalized: NormalizedRect,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata
    ) -> CGRect {
        let mapped = viewRect(
            for: normalized,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata
        )
        return mapped.intersection(CGRect(origin: .zero, size: viewSize))
    }
}
