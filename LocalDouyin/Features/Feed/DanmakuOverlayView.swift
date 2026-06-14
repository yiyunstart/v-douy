import UIKit

/// 视频上方横向飞过的弹幕层（不拦截触摸）。
final class DanmakuOverlayView: UIView {
    private var activeAnimations: [UIView] = []
    private var spawnTimer: Timer?
    private var messageProvider: (() -> String?)?
    private var avatarImage: UIImage?
    private var maxConcurrentLimit = PersonDanmakuService.maxConcurrentLines
    private var currentConcurrentCap = 3
    private var energyLevel: Float = 0.5

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        spawnTimer?.invalidate()
    }

    /// 持续发射弹幕：间隔、速度、同屏条数均随机，同屏最多 `maxConcurrent` 条。
    func startContinuousStream(
        messageProvider: @escaping () -> String?,
        avatarImage: UIImage? = nil,
        maxConcurrent: Int = PersonDanmakuService.maxConcurrentLines
    ) {
        stopContinuousStream()
        self.messageProvider = messageProvider
        self.avatarImage = avatarImage
        maxConcurrentLimit = min(PersonDanmakuService.maxConcurrentLines, max(1, maxConcurrent))
        rerollConcurrentCap()
        scheduleNextSpawn(after: randomSpawnDelay())
    }

    func stopContinuousStream() {
        spawnTimer?.invalidate()
        spawnTimer = nil
        messageProvider = nil
        avatarImage = nil
        stop()
    }

    func stop() {
        activeAnimations.forEach {
            $0.layer.removeAllAnimations()
            $0.removeFromSuperview()
        }
        activeAnimations.removeAll()
    }

    func updateEnergyLevel(_ level: Float) {
        energyLevel = min(1, max(0, level))
        if AudioAnalysisPreferences.danmakuEnergySyncEnabled {
            rerollConcurrentCap()
        }
    }

    private func scheduleNextSpawn(after delay: TimeInterval) {
        spawnTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.spawnIfNeeded()
            self?.scheduleNextSpawn(after: self?.randomSpawnDelay() ?? 1.2)
        }
        spawnTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func spawnIfNeeded() {
        layoutIfNeeded()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if Int.random(in: 0..<4) == 0 {
            rerollConcurrentCap()
        }
        guard activeAnimations.count < currentConcurrentCap else { return }
        guard let message = messageProvider?() else { return }

        let lane = CGFloat.random(in: 0.28...0.64)
        var speed = CGFloat.random(in: 38...88)
        if AudioAnalysisPreferences.danmakuEnergySyncEnabled {
            speed *= 0.75 + CGFloat(energyLevel) * 0.55
        }
        launch(message: message, lane: lane, speed: speed)
    }

    private func rerollConcurrentCap() {
        if AudioAnalysisPreferences.danmakuEnergySyncEnabled {
            let boosted = 1 + Int(energyLevel * Float(maxConcurrentLimit - 1))
            currentConcurrentCap = min(maxConcurrentLimit, max(1, boosted))
        } else {
            currentConcurrentCap = Int.random(in: 1...maxConcurrentLimit)
        }
    }

    private func randomSpawnDelay() -> TimeInterval {
        if AudioAnalysisPreferences.danmakuEnergySyncEnabled {
            let base = TimeInterval.random(in: 2...8)
            return max(0.6, base / Double(0.5 + energyLevel))
        }
        return TimeInterval.random(in: 1...10)
    }

    private func launch(message: String, lane: CGFloat, speed: CGFloat) {
        guard bounds.width > 0, bounds.height > 0 else { return }

        let bubbleHeight: CGFloat = 40
        let avatarSize = bubbleHeight - 8
        let hasAvatar = avatarImage != nil
        let leadingInset: CGFloat = 6
        let avatarTextGap: CGFloat = 8
        let trailingInset: CGFloat = 14
        let textLeading = hasAvatar
            ? leadingInset + avatarSize + avatarTextGap
            : leadingInset + 8

        let label = makeLabel(text: message)
        let maxTextWidth = min(bounds.width * 0.72, 300)
        let fittedSize = label.sizeThatFits(CGSize(width: maxTextWidth, height: CGFloat.greatestFiniteMagnitude))
        let bubbleWidth = textLeading + min(maxTextWidth, fittedSize.width) + trailingInset

        let bubble = UIView(frame: CGRect(x: bounds.width + 8, y: 0, width: bubbleWidth, height: bubbleHeight))
        bubble.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        bubble.layer.cornerRadius = bubbleHeight / 2
        bubble.layer.borderWidth = 0.5
        bubble.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor

        if let avatarImage {
            let imageView = UIImageView(image: avatarImage)
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = avatarSize / 2
            imageView.layer.borderWidth = 0.5
            imageView.layer.borderColor = UIColor.white.withAlphaComponent(0.45).cgColor
            imageView.frame = CGRect(
                x: leadingInset,
                y: (bubbleHeight - avatarSize) / 2,
                width: avatarSize,
                height: avatarSize
            )
            bubble.addSubview(imageView)
        }

        label.frame = CGRect(
            x: textLeading,
            y: 0,
            width: bubbleWidth - textLeading - trailingInset,
            height: bubbleHeight
        )
        bubble.addSubview(label)

        let y = bounds.height * lane - bubbleHeight / 2
        bubble.frame.origin.y = max(72, min(y, bounds.height - bubbleHeight - 120))
        addSubview(bubble)
        activeAnimations.append(bubble)

        let travelDistance = bounds.width + bubbleWidth + 32
        let duration = max(5, TimeInterval(travelDistance / speed))

        UIView.animate(
            withDuration: duration,
            delay: 0,
            options: [.curveLinear, .allowUserInteraction],
            animations: {
                bubble.frame.origin.x = -bubbleWidth - 16
            },
            completion: { [weak self] finished in
                guard finished else { return }
                bubble.removeFromSuperview()
                self?.activeAnimations.removeAll { $0 === bubble }
            }
        )
    }

    private func makeLabel(text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.textColor = .white
        label.font = .systemFont(ofSize: 16, weight: .bold)
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        label.layer.shadowColor = UIColor.black.cgColor
        label.layer.shadowOffset = CGSize(width: 0, height: 1)
        label.layer.shadowRadius = 3
        label.layer.shadowOpacity = 1
        return label
    }
}
