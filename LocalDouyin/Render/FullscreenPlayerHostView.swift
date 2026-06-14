import AVFoundation
import UIKit

/// 全屏播放宿主：单一 AVPlayerLayer + 过渡封面（无动画，即时切换）。
final class FullscreenPlayerHostView: UIView {
    private let coverImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .black
        imageView.alpha = 0
        return imageView
    }()

    private let playerLayer: AVPlayerLayer = {
        let layer = AVPlayerLayer()
        layer.videoGravity = .resizeAspectFill
        layer.backgroundColor = UIColor.clear.cgColor
        return layer
    }()

    private(set) var displayMetadata: VideoDisplayMetadata = .portraitFillDefault

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        backgroundColor = .black
        addSubview(coverImageView)
        layer.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        coverImageView.frame = bounds
        playerLayer.frame = bounds
    }

    func applyDisplayMetadata(_ metadata: VideoDisplayMetadata) {
        displayMetadata = metadata
        playerLayer.videoGravity = metadata.videoGravity
        coverImageView.contentMode = metadata.coverContentMode
    }

    /// 切换视频前展示缩略图，避免 `detach` 后露出黑底。
    func setTransitionCover(_ image: UIImage?, metadata: VideoDisplayMetadata) {
        applyDisplayMetadata(metadata)
        coverImageView.image = image
        coverImageView.alpha = image != nil ? 1 : 0
    }

    func attach(player: AVPlayer?, displayMetadata: VideoDisplayMetadata) {
        applyDisplayMetadata(displayMetadata)
        playerLayer.player = player
        coverImageView.alpha = 0
    }

    /// 仅移除播放器；默认保留过渡封面以防黑屏。
    func detach(clearCover: Bool = false) {
        playerLayer.player = nil
        if clearCover {
            coverImageView.image = nil
            coverImageView.alpha = 0
        }
    }
}
