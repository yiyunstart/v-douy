import UIKit

/// Feed 人员头像栈：支持横向（顶部从左到右）或纵向（如收藏按钮上方）排列。
final class PersonAvatarStackView: UIView {
    enum Layout {
        /// 顶部待确认：从左到右，最多 5 个 +「+N」
        case proposedTopRow
        /// 收藏按钮上方：纵向，最多 3 个 +「+N」
        case confirmedBesideFavorite

        var axis: NSLayoutConstraint.Axis {
            switch self {
            case .proposedTopRow: return .horizontal
            case .confirmedBesideFavorite: return .vertical
            }
        }

        var alignment: UIStackView.Alignment {
            switch self {
            case .proposedTopRow: return .leading
            case .confirmedBesideFavorite: return .trailing
            }
        }

        var maxVisibleAvatars: Int {
            switch self {
            case .proposedTopRow: return 5
            case .confirmedBesideFavorite: return 3
            }
        }
    }

    enum Style {
        case confirmed
        case proposed
    }

    var onPersonTapped: ((UUID) -> Void)?

    private(set) var configuredPersonIDs: [UUID] = []
    private let layout: Layout
    private let style: Style

    private let stackView: UIStackView
    private let overflowLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.textAlignment = .center
        label.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        label.layer.cornerRadius = 22
        label.clipsToBounds = true
        label.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private var avatarButtons: [UIButton] = []
    private var avatarImageViews: [UIImageView] = []
    private let avatarSize: CGFloat = 44

    init(layout: Layout, style: Style) {
        self.layout = layout
        self.style = style
        stackView = UIStackView()
        stackView.axis = layout.axis
        stackView.alignment = layout.alignment
        stackView.spacing = 8
        stackView.translatesAutoresizingMaskIntoConstraints = false
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),

            overflowLabel.widthAnchor.constraint(equalToConstant: avatarSize),
            overflowLabel.heightAnchor.constraint(equalToConstant: avatarSize),
        ])

        let maxVisible = layout.maxVisibleAvatars
        if layout.axis == .vertical {
            stackView.addArrangedSubview(overflowLabel)
            for _ in 0..<maxVisible {
                let (button, imageView) = makeAvatarSlot()
                avatarButtons.append(button)
                avatarImageViews.append(imageView)
                button.isHidden = true
                stackView.insertArrangedSubview(button, at: 0)
            }
        } else {
            for _ in 0..<maxVisible {
                let (button, imageView) = makeAvatarSlot()
                avatarButtons.append(button)
                avatarImageViews.append(imageView)
                button.isHidden = true
                stackView.addArrangedSubview(button)
            }
            stackView.addArrangedSubview(overflowLabel)
        }

        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with persons: [(id: UUID, image: UIImage?, name: String)]) {
        configuredPersonIDs = persons.map(\.id)

        guard !persons.isEmpty else {
            hideAllSlots()
            isHidden = true
            return
        }

        isHidden = false
        let maxVisible = layout.maxVisibleAvatars
        let visible = Array(persons.prefix(maxVisible))
        let overflow = persons.count - visible.count

        if layout.axis == .vertical {
            for index in 0..<maxVisible {
                let reverseIndex = maxVisible - 1 - index
                configureSlot(at: reverseIndex, entry: index < visible.count ? visible[index] : nil)
            }
        } else {
            for index in 0..<maxVisible {
                configureSlot(at: index, entry: index < visible.count ? visible[index] : nil)
            }
        }

        if overflow > 0 {
            overflowLabel.text = "+\(overflow)"
            overflowLabel.isHidden = false
            overflowLabel.accessibilityLabel = "另有 \(overflow) 位人员"
        } else {
            overflowLabel.isHidden = true
        }
    }

    private func configureSlot(at index: Int, entry: (id: UUID, image: UIImage?, name: String)?) {
        let button = avatarButtons[index]
        let imageView = avatarImageViews[index]

        guard let entry else {
            button.isHidden = true
            imageView.image = nil
            return
        }

        imageView.image = entry.image
        button.accessibilityLabel = entry.name
        button.isHidden = false
        button.removeAction(identifiedBy: UIAction.Identifier(entry.id.uuidString), for: .touchUpInside)
        button.addAction(UIAction(identifier: UIAction.Identifier(entry.id.uuidString)) { [weak self] _ in
            self?.onPersonTapped?(entry.id)
        }, for: .touchUpInside)
    }

    private func hideAllSlots() {
        avatarButtons.forEach {
            $0.isHidden = true
        }
        avatarImageViews.forEach {
            $0.image = nil
        }
        overflowLabel.isHidden = true
        configuredPersonIDs.removeAll()
    }

    private func makeAvatarSlot() -> (UIButton, UIImageView) {
        let imageView = makeAvatarImageView()
        imageView.isUserInteractionEnabled = false

        let button = UIButton(type: .custom)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: button.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            button.widthAnchor.constraint(equalToConstant: avatarSize),
            button.heightAnchor.constraint(equalToConstant: avatarSize),
        ])
        return (button, imageView)
    }

    private func makeAvatarImageView() -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = avatarSize / 2
        imageView.layer.borderWidth = 1.5
        imageView.translatesAutoresizingMaskIntoConstraints = false

        switch style {
        case .confirmed:
            imageView.layer.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
            imageView.backgroundColor = UIColor.white.withAlphaComponent(0.15)
        case .proposed:
            imageView.layer.borderColor = UIColor.systemOrange.withAlphaComponent(0.9).cgColor
            imageView.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.12)
        }

        return imageView
    }
}
