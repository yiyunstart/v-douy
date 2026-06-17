import AVFoundation
import UIKit

/// 全屏播放宿主：单一 AVPlayerLayer + 过渡封面，首帧就绪后再淡出封面，避免切换闪黑。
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

    private var readyForDisplayObservation: NSKeyValueObservation?
    private var onReveal: (() -> Void)?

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

    /// 切换视频前展示缩略图，避免切换间隙露出黑底。
    func setTransitionCover(_ image: UIImage?, metadata: VideoDisplayMetadata) {
        cancelReveal()
        applyDisplayMetadata(metadata)
        coverImageView.image = image
        coverImageView.alpha = image != nil ? 1 : 0
    }

    func attach(
        player: AVPlayer?,
        displayMetadata: VideoDisplayMetadata,
        onReveal: (() -> Void)? = nil
    ) {
        cancelReveal()
        self.onReveal = onReveal
        applyDisplayMetadata(displayMetadata)
        playerLayer.player = player

        guard player != nil else { return }

        if playerLayer.isReadyForDisplay {
            revealVideo(animated: true)
        } else {
            if coverImageView.image != nil {
                coverImageView.alpha = 1
            }
            readyForDisplayObservation = playerLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
                guard layer.isReadyForDisplay else { return }
                DispatchQueue.main.async {
                    self?.revealVideo(animated: true)
                }
            }
        }
    }

    /// 仅移除播放器；默认保留过渡封面以防黑屏。
    func detach(clearCover: Bool = false) {
        cancelReveal()
        playerLayer.player = nil
        if clearCover {
            coverImageView.image = nil
            coverImageView.alpha = 0
        }
    }

    private func cancelReveal() {
        readyForDisplayObservation?.invalidate()
        readyForDisplayObservation = nil
        onReveal = nil
        coverImageView.layer.removeAllAnimations()
    }

    private func revealVideo(animated: Bool) {
        readyForDisplayObservation?.invalidate()
        readyForDisplayObservation = nil

        let callback = onReveal
        onReveal = nil
        callback?()

        guard coverImageView.alpha > 0 else { return }

        let animations = {
            self.coverImageView.alpha = 0
        }

        if animated {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut], animations: animations)
        } else {
            animations()
        }
    }
}
