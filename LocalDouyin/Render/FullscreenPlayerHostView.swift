import AVFoundation
import UIKit

/// 全屏播放宿主：单一 AVPlayerLayer，与 Cell 封面层解耦。
final class FullscreenPlayerHostView: UIView {
    private let playerLayer: AVPlayerLayer = {
        let layer = AVPlayerLayer()
        layer.videoGravity = .resizeAspectFill
        layer.backgroundColor = UIColor.black.cgColor
        return layer
    }()

    private(set) var displayMetadata: VideoDisplayMetadata = .portraitFillDefault

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        backgroundColor = .black
        layer.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
    }

    func applyDisplayMetadata(_ metadata: VideoDisplayMetadata) {
        displayMetadata = metadata
        playerLayer.videoGravity = metadata.videoGravity
    }

    func attach(player: AVPlayer?, displayMetadata: VideoDisplayMetadata) {
        applyDisplayMetadata(displayMetadata)
        playerLayer.player = player
    }

    func detach() {
        playerLayer.player = nil
    }
}
