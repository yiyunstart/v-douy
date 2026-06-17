import UIKit

final class FeedCell: UICollectionViewCell {
    static let reuseIdentifier = "FeedCell"

    /// 视频渲染槽：播放器挂在此处，随 Cell 一起滚动，形成抖音式上推效果。
    let playerSlotView: UIView = {
        let view = UIView()
        view.backgroundColor = .black
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let coverImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .clear
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.numberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let teaserLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = UIColor.white.withAlphaComponent(0.92)
        label.numberOfLines = 1
        label.alpha = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    var coverLoadToken: Int = -1
    private var coverHiddenForVideo = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .black
        contentView.addSubview(playerSlotView)
        contentView.addSubview(coverImageView)
        contentView.addSubview(teaserLabel)
        contentView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            playerSlotView.topAnchor.constraint(equalTo: contentView.topAnchor),
            playerSlotView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            playerSlotView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            playerSlotView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            coverImageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            titleLabel.bottomAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.bottomAnchor, constant: -24),

            teaserLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            teaserLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            teaserLabel.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        coverImageView.layer.removeAllAnimations()
        coverLoadToken = -1
        coverImageView.image = nil
        coverHiddenForVideo = false
        coverImageView.alpha = 1
        titleLabel.text = nil
        teaserLabel.text = nil
        teaserLabel.alpha = 0
        teaserLabel.layer.removeAllAnimations()
    }

    func mountPlayerHost(_ host: UIView) {
        host.removeFromSuperview()
        playerSlotView.addSubview(host)
        host.frame = playerSlotView.bounds
        host.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    func configure(with item: MediaItem, index: Int, displayMetadata: VideoDisplayMetadata) {
        applyDisplayMetadata(displayMetadata)
        titleLabel.text = item.displayName ?? "相册视频"
    }

    func applyVideoTeaser(_ text: String?) {
        teaserLabel.layer.removeAllAnimations()
        guard let text, !text.isEmpty else {
            teaserLabel.text = nil
            teaserLabel.alpha = 0
            return
        }
        teaserLabel.text = text
        teaserLabel.alpha = 0
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut]) {
            self.teaserLabel.alpha = 1
        } completion: { _ in
            UIView.animate(withDuration: 0.35, delay: 2.0, options: [.curveEaseIn]) {
                self.teaserLabel.alpha = 0
            }
        }
    }

    func applyDisplayMetadata(_ metadata: VideoDisplayMetadata) {
        coverImageView.contentMode = metadata.coverContentMode
    }

    func setCover(_ image: UIImage?) {
        coverImageView.image = image
        if !coverHiddenForVideo {
            coverImageView.alpha = 1
        }
    }

    func showCover() {
        coverImageView.layer.removeAllAnimations()
        coverHiddenForVideo = false
        coverImageView.alpha = 1
    }

    func crossfadeCoverOut(duration: TimeInterval = 0.2, completion: (() -> Void)? = nil) {
        guard coverImageView.alpha > 0 else {
            coverHiddenForVideo = true
            completion?()
            return
        }
        coverHiddenForVideo = true
        coverImageView.layer.removeAllAnimations()
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut]) {
            self.coverImageView.alpha = 0
        } completion: { _ in
            completion?()
        }
    }
}
