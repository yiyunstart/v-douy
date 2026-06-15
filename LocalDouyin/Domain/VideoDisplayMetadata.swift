import AVFoundation
import Photos
import UIKit

/// 视频在竖屏 Feed 中的显示策略。横纵比 >= 1.0 视为非竖屏，宽度撑满并留黑边。
struct VideoDisplayMetadata: Equatable, Codable {
    let displayWidth: CGFloat
    let displayHeight: CGFloat

    static let portraitFillDefault = VideoDisplayMetadata(displayWidth: 9, displayHeight: 16)

    var aspectRatio: CGFloat {
        guard displayHeight > 0 else { return 1 }
        return displayWidth / displayHeight
    }

    var isLandscape: Bool {
        aspectRatio >= 1.0
    }

    var videoGravity: AVLayerVideoGravity {
        isLandscape ? .resizeAspect : .resizeAspectFill
    }

    var coverContentMode: UIView.ContentMode {
        isLandscape ? .scaleAspectFit : .scaleAspectFill
    }

    var thumbnailContentMode: PHImageContentMode {
        isLandscape ? .aspectFit : .aspectFill
    }

    static func fromPixelSize(width: Int, height: Int) -> VideoDisplayMetadata? {
        guard width > 0, height > 0 else { return nil }
        return VideoDisplayMetadata(displayWidth: CGFloat(width), displayHeight: CGFloat(height))
    }

    static func from(displaySize: CGSize) -> VideoDisplayMetadata? {
        guard displaySize.width > 0, displaySize.height > 0 else { return nil }
        return VideoDisplayMetadata(displayWidth: abs(displaySize.width), displayHeight: abs(displaySize.height))
    }
}
