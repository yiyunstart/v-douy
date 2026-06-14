import Combine
import UIKit

final class AudioReactiveOverlayView: UIView {
    var onSeek: ((TimeInterval) -> Void)?

    private let borderPulseLayer = CAShapeLayer()
    private let progressTrackLayer = CAShapeLayer()
    private let progressFillLayer = CAShapeLayer()
    private let progressThumbLayer = CAShapeLayer()
    private let progressScrubberView = UIView()
    private var markerLayers: [CAShapeLayer] = []
    private var barLayers: [CAShapeLayer] = []
    private let edgeBreathingLayers: [CAGradientLayer] = (0..<4).map { _ in CAGradientLayer() }
    private let bpmLabel = UILabel()
    private let scoreLabel = UILabel()
    private var lastDuration: TimeInterval = 0
    private var lastMarkers: [Float] = []
    private var breathingPhase: Float = 0
    private var isScrubbing = false
    private var scrubProgress: Double = 0
    private var cancellables = Set<AnyCancellable>()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = true
        backgroundColor = .clear

        edgeBreathingLayers.forEach { layer in
            layer.locations = [0, 0.45, 1]
            layer.opacity = 0
            self.layer.addSublayer(layer)
        }

        borderPulseLayer.fillColor = UIColor.clear.cgColor
        borderPulseLayer.strokeColor = UIColor.systemPink.withAlphaComponent(0.85).cgColor
        borderPulseLayer.lineWidth = 3
        layer.addSublayer(borderPulseLayer)

        progressTrackLayer.strokeColor = UIColor.white.withAlphaComponent(0.18).cgColor
        progressTrackLayer.fillColor = UIColor.clear.cgColor
        progressTrackLayer.lineWidth = 3
        progressTrackLayer.lineCap = .round
        layer.addSublayer(progressTrackLayer)

        progressFillLayer.strokeColor = UIColor.white.withAlphaComponent(0.85).cgColor
        progressFillLayer.fillColor = UIColor.clear.cgColor
        progressFillLayer.lineWidth = 3
        progressFillLayer.lineCap = .round
        layer.addSublayer(progressFillLayer)

        progressThumbLayer.fillColor = UIColor.white.cgColor
        progressThumbLayer.strokeColor = UIColor.black.withAlphaComponent(0.25).cgColor
        progressThumbLayer.lineWidth = 0.5
        progressThumbLayer.isHidden = true
        layer.addSublayer(progressThumbLayer)

        for index in 0..<AudioAnalysisProfile.bandCount {
            let bar = CAShapeLayer()
            bar.fillColor = UIColor.cyan.withAlphaComponent(0.35 + CGFloat(index) * 0.05).cgColor
            bar.strokeColor = UIColor.white.withAlphaComponent(0.25).cgColor
            bar.lineWidth = 0.5
            layer.addSublayer(bar)
            barLayers.append(bar)
        }

        progressScrubberView.backgroundColor = .clear
        progressScrubberView.isUserInteractionEnabled = true
        addSubview(progressScrubberView)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleScrub(_:)))
        pan.maximumNumberOfTouches = 1
        progressScrubberView.addGestureRecognizer(pan)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleScrubTap(_:)))
        progressScrubberView.addGestureRecognizer(tap)

        bpmLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        bpmLabel.textColor = .white
        bpmLabel.layer.shadowColor = UIColor.black.cgColor
        bpmLabel.layer.shadowRadius = 3
        bpmLabel.layer.shadowOpacity = 1
        bpmLabel.translatesAutoresizingMaskIntoConstraints = false
        bpmLabel.isUserInteractionEnabled = false
        addSubview(bpmLabel)

        scoreLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        scoreLabel.textColor = .systemYellow
        scoreLabel.layer.shadowColor = UIColor.black.cgColor
        scoreLabel.layer.shadowRadius = 3
        scoreLabel.layer.shadowOpacity = 1
        scoreLabel.translatesAutoresizingMaskIntoConstraints = false
        scoreLabel.isUserInteractionEnabled = false
        addSubview(scoreLabel)

        NSLayoutConstraint.activate([
            bpmLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            bpmLabel.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -56),
            scoreLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            scoreLabel.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -56),
        ])

        AudioAnalysisPreferences.preferencesDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.setNeedsLayout()
                guard self.breathingPhase > 0 else { return }
                self.applyEdgeBreathing(intensity: self.breathingPhase)
            }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutProgressScrubberFrame()
        let progress = isScrubbing ? scrubProgress : 0
        layoutChrome(duration: lastDuration, progress: progress, markers: lastMarkers, showThumb: isScrubbing)
        layoutEdgeBreathingFrames(intensity: breathingPhase)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01 else { return nil }
        let converted = convert(point, to: progressScrubberView)
        if progressScrubberView.point(inside: converted, with: event) {
            return progressScrubberView.hitTest(converted, with: event)
        }
        return nil
    }

    func clear() {
        borderPulseLayer.path = nil
        borderPulseLayer.opacity = 0
        progressTrackLayer.path = nil
        progressFillLayer.path = nil
        progressThumbLayer.path = nil
        progressThumbLayer.isHidden = true
        markerLayers.forEach { $0.removeFromSuperlayer() }
        markerLayers.removeAll()
        barLayers.forEach { $0.path = nil }
        edgeBreathingLayers.forEach { $0.opacity = 0 }
        bpmLabel.text = nil
        scoreLabel.text = nil
        breathingPhase = 0
        lastDuration = 0
        lastMarkers = []
        isScrubbing = false
        scrubProgress = 0
    }

    func apply(snapshot: AudioPlaybackSnapshot) {
        lastDuration = snapshot.duration
        lastMarkers = AudioAnalysisPreferences.energyMarkersEnabled ? snapshot.highEnergyMarkers : []

        let progress: Double
        if isScrubbing {
            progress = scrubProgress
        } else {
            progress = snapshot.duration > 0 ? snapshot.time / snapshot.duration : 0
        }

        layoutChrome(
            duration: snapshot.duration,
            progress: progress,
            markers: lastMarkers,
            showThumb: isScrubbing
        )

        if AudioAnalysisPreferences.beatPulseEnabled {
            borderPulseLayer.opacity = Float(min(1, snapshot.beatPulse * 1.1))
            borderPulseLayer.lineWidth = 2 + CGFloat(snapshot.beatPulse) * 5
        } else {
            borderPulseLayer.opacity = 0
        }

        if AudioAnalysisPreferences.edgeBreathingLightEnabled {
            breathingPhase = snapshot.breathingLevel
            applyEdgeBreathing(intensity: breathingPhase)
        } else {
            breathingPhase = 0
            edgeBreathingLayers.forEach { $0.opacity = 0 }
        }

        if AudioAnalysisPreferences.spectrumBarsEnabled {
            layoutBars(snapshot.bands, energy: snapshot.energy)
        } else {
            barLayers.forEach { $0.path = nil }
        }

        if AudioAnalysisPreferences.bpmTagEnabled, let bpm = snapshot.bpm {
            bpmLabel.text = "\(bpm) BPM"
            bpmLabel.isHidden = false
        } else {
            bpmLabel.isHidden = true
        }

        if AudioAnalysisPreferences.beatAlignmentScoreEnabled {
            scoreLabel.text = "节拍 \(snapshot.beatRegularityScore)"
            scoreLabel.isHidden = false
        } else {
            scoreLabel.isHidden = true
        }
    }

    @objc private func handleScrubTap(_ gesture: UITapGestureRecognizer) {
        guard lastDuration > 0 else { return }
        updateScrubProgress(from: gesture.location(in: progressScrubberView))
        onSeek?(lastDuration * scrubProgress)
    }

    @objc private func handleScrub(_ gesture: UIPanGestureRecognizer) {
        guard lastDuration > 0 else { return }

        switch gesture.state {
        case .began:
            isScrubbing = true
            progressThumbLayer.isHidden = false
            updateScrubProgress(from: gesture.location(in: progressScrubberView))
        case .changed:
            updateScrubProgress(from: gesture.location(in: progressScrubberView))
            onSeek?(lastDuration * scrubProgress)
        case .ended, .cancelled, .failed:
            updateScrubProgress(from: gesture.location(in: progressScrubberView))
            onSeek?(lastDuration * scrubProgress)
            isScrubbing = false
            progressThumbLayer.isHidden = true
        default:
            break
        }
    }

    private func updateScrubProgress(from location: CGPoint) {
        let metrics = progressTrackMetrics()
        let absoluteX = progressScrubberView.frame.minX + location.x
        scrubProgress = metrics.progress(for: absoluteX)
        layoutChrome(
            duration: lastDuration,
            progress: scrubProgress,
            markers: lastMarkers,
            showThumb: true
        )
    }

    private func layoutProgressScrubberFrame() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let metrics = progressTrackMetrics()
        let hitHeight: CGFloat = 44
        progressScrubberView.frame = CGRect(
            x: metrics.trackLeft,
            y: metrics.trackY - hitHeight / 2,
            width: metrics.trackWidth,
            height: hitHeight
        )
    }

    private struct ProgressTrackMetrics {
        let trackY: CGFloat
        let trackLeft: CGFloat
        let trackRight: CGFloat

        var trackWidth: CGFloat { max(0, trackRight - trackLeft) }

        func progress(for x: CGFloat) -> Double {
            guard trackWidth > 0 else { return 0 }
            return Double(max(0, min(1, (x - trackLeft) / trackWidth)))
        }

        func x(for progress: Double) -> CGFloat {
            trackLeft + trackWidth * CGFloat(max(0, min(1, progress)))
        }
    }

    private func progressTrackMetrics() -> ProgressTrackMetrics {
        ProgressTrackMetrics(
            trackY: bounds.height - safeAreaInsets.bottom - 28,
            trackLeft: 16,
            trackRight: bounds.width - 16
        )
    }

    private func layoutChrome(
        duration: TimeInterval,
        progress: Double,
        markers: [Float],
        showThumb: Bool
    ) {
        guard bounds.width > 0, bounds.height > 0 else { return }

        let inset: CGFloat = 10
        let rect = bounds.insetBy(dx: inset, dy: inset)
        borderPulseLayer.path = UIBezierPath(roundedRect: rect, cornerRadius: 18).cgPath

        let metrics = progressTrackMetrics()
        let trackPath = UIBezierPath()
        trackPath.move(to: CGPoint(x: metrics.trackLeft, y: metrics.trackY))
        trackPath.addLine(to: CGPoint(x: metrics.trackRight, y: metrics.trackY))
        progressTrackLayer.path = trackPath.cgPath

        let fillX = metrics.x(for: progress)
        let fillPath = UIBezierPath()
        fillPath.move(to: CGPoint(x: metrics.trackLeft, y: metrics.trackY))
        fillPath.addLine(to: CGPoint(x: fillX, y: metrics.trackY))
        progressFillLayer.path = fillPath.cgPath

        if showThumb, duration > 0 {
            let thumbRadius: CGFloat = 7
            progressThumbLayer.path = UIBezierPath(
                ovalIn: CGRect(
                    x: fillX - thumbRadius,
                    y: metrics.trackY - thumbRadius,
                    width: thumbRadius * 2,
                    height: thumbRadius * 2
                )
            ).cgPath
            progressThumbLayer.isHidden = false
        } else {
            progressThumbLayer.isHidden = true
        }

        markerLayers.forEach { $0.removeFromSuperlayer() }
        markerLayers.removeAll()
        guard AudioAnalysisPreferences.energyMarkersEnabled else { return }

        for marker in markers {
            let layer = CAShapeLayer()
            let x = metrics.x(for: Double(marker))
            layer.path = UIBezierPath(
                roundedRect: CGRect(x: x - 2, y: metrics.trackY - 5, width: 4, height: 10),
                cornerRadius: 2
            ).cgPath
            layer.fillColor = UIColor.systemOrange.withAlphaComponent(0.9).cgColor
            self.layer.addSublayer(layer)
            markerLayers.append(layer)
        }
    }

    private func applyEdgeBreathing(intensity: Float) {
        layoutEdgeBreathingFrames(intensity: intensity)

        let baseColor = AudioAnalysisPreferences.edgeBreathingColor
        let colors = [
            baseColor.cgColor,
            baseColor.withAlphaComponent(0.22).cgColor,
            baseColor.withAlphaComponent(0).cgColor,
        ]

        let opacity = Float(min(0.75, 0.06 + intensity * 0.68))
        guard intensity > 0.035 else {
            edgeBreathingLayers.forEach { $0.opacity = 0 }
            return
        }

        for layer in edgeBreathingLayers {
            layer.colors = colors
            layer.opacity = opacity
        }
    }

    private func layoutEdgeBreathingFrames(intensity: Float) {
        guard bounds.width > 0, bounds.height > 0 else { return }

        let scale = CGFloat(AudioAnalysisPreferences.edgeBreathingSizeScale)
        let depth = (14 + CGFloat(intensity) * 28) * scale
        let width = bounds.width
        let height = bounds.height

        edgeBreathingLayers[0].frame = CGRect(x: 0, y: 0, width: width, height: depth)
        edgeBreathingLayers[0].startPoint = CGPoint(x: 0.5, y: 0)
        edgeBreathingLayers[0].endPoint = CGPoint(x: 0.5, y: 1)

        edgeBreathingLayers[1].frame = CGRect(x: 0, y: height - depth, width: width, height: depth)
        edgeBreathingLayers[1].startPoint = CGPoint(x: 0.5, y: 1)
        edgeBreathingLayers[1].endPoint = CGPoint(x: 0.5, y: 0)

        edgeBreathingLayers[2].frame = CGRect(x: 0, y: 0, width: depth, height: height)
        edgeBreathingLayers[2].startPoint = CGPoint(x: 0, y: 0.5)
        edgeBreathingLayers[2].endPoint = CGPoint(x: 1, y: 0.5)

        edgeBreathingLayers[3].frame = CGRect(x: width - depth, y: 0, width: depth, height: height)
        edgeBreathingLayers[3].startPoint = CGPoint(x: 1, y: 0.5)
        edgeBreathingLayers[3].endPoint = CGPoint(x: 0, y: 0.5)
    }

    private func layoutBars(_ bands: [Float], energy: Float) {
        guard bounds.width > 0 else { return }

        let barCount = barLayers.count
        let totalWidth = bounds.width - 32
        let spacing: CGFloat = 4
        let barWidth = max(4, (totalWidth - spacing * CGFloat(barCount - 1)) / CGFloat(barCount))
        let baseY = bounds.height - safeAreaInsets.bottom - 48
        let maxHeight: CGFloat = 42

        for index in 0..<barCount {
            let value = index < bands.count ? bands[index] : 0
            let boosted = max(value, energy * 0.35)
            let height = max(4, maxHeight * CGFloat(boosted))
            let x = 16 + CGFloat(index) * (barWidth + spacing)
            let rect = CGRect(x: x, y: baseY - height, width: barWidth, height: height)
            barLayers[index].path = UIBezierPath(roundedRect: rect, cornerRadius: barWidth / 2).cgPath
            barLayers[index].isHidden = boosted < 0.03 && energy < 0.04
        }
    }
}
