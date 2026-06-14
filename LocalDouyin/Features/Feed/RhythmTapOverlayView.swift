import UIKit

final class RhythmTapOverlayView: UIView {
    var onBeatTap: (() -> Void)?
    var isActive = false {
        didSet {
            isUserInteractionEnabled = isActive
            alpha = isActive ? 1 : 0
            scoreLabel.isHidden = !isActive
        }
    }

    private let scoreLabel = UILabel()
    private let feedbackLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        alpha = 0

        scoreLabel.font = .systemFont(ofSize: 15, weight: .bold)
        scoreLabel.textColor = .white
        scoreLabel.textAlignment = .center
        scoreLabel.layer.shadowColor = UIColor.black.cgColor
        scoreLabel.layer.shadowRadius = 4
        scoreLabel.layer.shadowOpacity = 1
        scoreLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scoreLabel)

        feedbackLabel.font = .systemFont(ofSize: 28, weight: .heavy)
        feedbackLabel.textAlignment = .center
        feedbackLabel.alpha = 0
        feedbackLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(feedbackLabel)

        NSLayoutConstraint.activate([
            scoreLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            scoreLabel.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 72),
            feedbackLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            feedbackLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reset() {
        isActive = false
        scoreLabel.text = nil
        feedbackLabel.alpha = 0
    }

    func updateScore(_ score: Int) {
        guard isActive else { return }
        scoreLabel.text = "节奏 \(score)"
    }

    func flashSuccess() {
        showFeedback(text: "Perfect", color: .systemGreen)
    }

    func flashMiss() {
        showFeedback(text: "Miss", color: .systemRed)
    }

    @objc private func handleTap() {
        guard isActive else { return }
        onBeatTap?()
    }

    private func showFeedback(text: String, color: UIColor) {
        feedbackLabel.text = text
        feedbackLabel.textColor = color
        feedbackLabel.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        feedbackLabel.alpha = 1
        UIView.animate(withDuration: 0.45, delay: 0, options: [.curveEaseOut]) {
            self.feedbackLabel.alpha = 0
            self.feedbackLabel.transform = .identity
        }
    }
}
