import UIKit

final class VisionLabHUDView: UIView {
    private struct HUDState: Equatable {
        let personCount: Int
        let ruleActionLabel: String?
        let energyPercent: Int?
        let actionClassifierEnabled: Bool
        let classifierLoaded: Bool
        let filledFrames: Int
        let windowSize: Int
        let predictions: [VisionLabActionPrediction]
        let showTop3: Bool
    }

    private final class PredictionRowView: UIView {
        let titleLabel = UILabel()
        private let barBackground = UIView()
        private let barFill = UIView()
        private var fillWidth: NSLayoutConstraint!

        override init(frame: CGRect) {
            super.init(frame: frame)
            titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
            titleLabel.textColor = .white
            titleLabel.translatesAutoresizingMaskIntoConstraints = false

            barBackground.backgroundColor = UIColor.white.withAlphaComponent(0.15)
            barBackground.layer.cornerRadius = 3
            barBackground.translatesAutoresizingMaskIntoConstraints = false

            barFill.backgroundColor = UIColor.systemTeal.withAlphaComponent(0.9)
            barFill.layer.cornerRadius = 3
            barFill.translatesAutoresizingMaskIntoConstraints = false

            addSubview(titleLabel)
            addSubview(barBackground)
            barBackground.addSubview(barFill)

            fillWidth = barFill.widthAnchor.constraint(equalToConstant: 0)
            fillWidth.isActive = true

            NSLayoutConstraint.activate([
                titleLabel.topAnchor.constraint(equalTo: topAnchor),
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
                titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),

                barBackground.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
                barBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
                barBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
                barBackground.heightAnchor.constraint(equalToConstant: 6),
                barBackground.bottomAnchor.constraint(equalTo: bottomAnchor),

                barFill.topAnchor.constraint(equalTo: barBackground.topAnchor),
                barFill.leadingAnchor.constraint(equalTo: barBackground.leadingAnchor),
                barFill.bottomAnchor.constraint(equalTo: barBackground.bottomAnchor),
                fillWidth,
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(label: String, progress: Float) {
            titleLabel.text = label
            layoutIfNeeded()
            fillWidth.constant = barBackground.bounds.width * CGFloat(min(1, max(0, progress)))
        }
    }

    private let leftPanel = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let rightPanel = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))

    private let leftTitleLabel = UILabel()
    private let leftSubtitleLabel = UILabel()
    private let rightTitleLabel = UILabel()
    private let rightStack = UIStackView()

    private var predictionRows: [PredictionRowView] = []
    private var lastHUDState: HUDState?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        configure(panel: leftPanel, title: leftTitleLabel, subtitle: leftSubtitleLabel, alignment: .left)
        configure(panel: rightPanel, title: rightTitleLabel, subtitle: nil, alignment: .right)

        rightStack.axis = .vertical
        rightStack.spacing = 6
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightPanel.contentView.addSubview(rightStack)

        NSLayoutConstraint.activate([
            leftPanel.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 64),
            leftPanel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            leftPanel.widthAnchor.constraint(lessThanOrEqualToConstant: 180),

            rightPanel.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
            rightPanel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            rightPanel.widthAnchor.constraint(lessThanOrEqualToConstant: 200),

            rightStack.topAnchor.constraint(equalTo: rightPanel.contentView.topAnchor, constant: 10),
            rightStack.leadingAnchor.constraint(equalTo: rightPanel.contentView.leadingAnchor, constant: 12),
            rightStack.trailingAnchor.constraint(equalTo: rightPanel.contentView.trailingAnchor, constant: -12),
            rightStack.bottomAnchor.constraint(equalTo: rightPanel.contentView.bottomAnchor, constant: -10),
        ])

        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func clear() {
        isHidden = true
        leftSubtitleLabel.text = nil
        rightTitleLabel.text = nil
        lastHUDState = nil
        setPredictionRowCount(0)
    }

    func refreshTheme() {
        leftPanel.layer.cornerRadius = VisionLabVisualStyle.resolved().hudCornerRadius
        rightPanel.layer.cornerRadius = VisionLabVisualStyle.resolved().hudCornerRadius
    }

    func update(
        snapshot: VisionLabFrameSnapshot,
        classifierStatus: VisionLabActionClassifier.Status,
        force: Bool = false
    ) {
        guard VisionLabPreferences.isEnabled else {
            clear()
            return
        }

        let state = makeHUDState(snapshot: snapshot, classifierStatus: classifierStatus)
        if !force, state == lastHUDState {
            return
        }
        lastHUDState = state

        isHidden = false
        refreshTheme()

        leftTitleLabel.text = "Vision Lab"
        var leftLines: [String] = ["\(state.personCount) 人"]
        if VisionLabPreferences.ruleActionsEnabled {
            leftLines.append(state.ruleActionLabel ?? "—")
        }
        if let energyPercent = state.energyPercent {
            leftLines.append(String(format: "能量 %d%%", energyPercent))
        }
        leftSubtitleLabel.text = leftLines.joined(separator: "\n")

        if state.actionClassifierEnabled {
            rightTitleLabel.text = "动作"
            if state.classifierLoaded {
                if state.predictions.isEmpty {
                    setPredictionRowCount(1)
                    predictionRows[0].update(
                        label: "缓冲中…",
                        progress: Float(state.filledFrames) / Float(max(1, state.windowSize))
                    )
                } else {
                    let visible = Array(state.predictions.prefix(state.showTop3 ? 3 : 1))
                    setPredictionRowCount(visible.count)
                    for (index, prediction) in visible.enumerated() {
                        predictionRows[index].update(
                            label: prediction.localizedLabel,
                            progress: Float(prediction.confidence)
                        )
                    }
                }
            } else {
                setPredictionRowCount(1)
                predictionRows[0].update(label: "模型未安装", progress: 0)
            }
        } else {
            rightTitleLabel.text = nil
            setPredictionRowCount(0)
        }
    }

    private func makeHUDState(
        snapshot: VisionLabFrameSnapshot,
        classifierStatus: VisionLabActionClassifier.Status
    ) -> HUDState {
        HUDState(
            personCount: snapshot.motion.personCount,
            ruleActionLabel: VisionLabPreferences.ruleActionsEnabled ? snapshot.motion.ruleActionLabel : nil,
            energyPercent: VisionLabPreferences.motionEnergyEnabled
                ? Int(snapshot.motion.energy * 100)
                : nil,
            actionClassifierEnabled: VisionLabPreferences.actionClassifierEnabled,
            classifierLoaded: classifierStatus.isModelLoaded,
            filledFrames: classifierStatus.filledFrames,
            windowSize: classifierStatus.windowSize,
            predictions: snapshot.motion.actionPredictions,
            showTop3: VisionLabPreferences.actionShowTop3
        )
    }

    private func setPredictionRowCount(_ count: Int) {
        while predictionRows.count < count {
            let row = PredictionRowView()
            predictionRows.append(row)
            rightStack.addArrangedSubview(row)
        }
        for (index, row) in predictionRows.enumerated() {
            row.isHidden = index >= count
        }
    }

    private func configure(
        panel: UIVisualEffectView,
        title: UILabel,
        subtitle: UILabel?,
        alignment: NSTextAlignment
    ) {
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.layer.cornerRadius = 14
        panel.clipsToBounds = true
        panel.layer.borderWidth = 1
        panel.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        addSubview(panel)

        title.font = .systemFont(ofSize: 13, weight: .bold)
        title.textColor = .white
        title.textAlignment = alignment
        title.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView.addSubview(title)

        var constraints = [
            title.topAnchor.constraint(equalTo: panel.contentView.topAnchor, constant: 10),
            title.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: 12),
            title.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -12),
        ]

        if let subtitle {
            subtitle.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
            subtitle.textColor = UIColor.white.withAlphaComponent(0.88)
            subtitle.numberOfLines = 0
            subtitle.textAlignment = alignment
            subtitle.translatesAutoresizingMaskIntoConstraints = false
            panel.contentView.addSubview(subtitle)
            constraints += [
                subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
                subtitle.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: 12),
                subtitle.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -12),
                subtitle.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor, constant: -10),
            ]
        } else {
            constraints += [
                title.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor, constant: -10),
            ]
        }

        NSLayoutConstraint.activate(constraints)
    }
}
