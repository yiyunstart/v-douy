import UIKit

final class ContentSafetyOverlayView: UIView {
    private var ringLayers: [String: CAShapeLayer] = [:]
    private var boxLayers: [Int: CAShapeLayer] = [:]
    private var labelLayers: [Int: CATextLayer] = [:]
    private var lastPresentation = ContentSafetyPresentation.empty
    private var lastMetadata = VideoDisplayMetadata.portraitFillDefault
    private var lastEffectPhase: CGFloat = 0

    private let ringColors: [UIColor] = [
        UIColor(red: 1, green: 0.35, blue: 0.55, alpha: 1),
        UIColor(red: 0.95, green: 0.55, blue: 1, alpha: 1),
        UIColor(red: 1, green: 0.75, blue: 0.35, alpha: 1),
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        presentation: ContentSafetyPresentation,
        metadata: VideoDisplayMetadata,
        effectPhase: CGFloat
    ) {
        lastPresentation = presentation
        lastMetadata = metadata
        lastEffectPhase = effectPhase
        if bounds.width > 0, bounds.height > 0 {
            renderPresentation()
        } else {
            setNeedsLayout()
        }
    }

    func clear() {
        lastPresentation = .empty
        ringLayers.values.forEach { $0.removeFromSuperlayer() }
        boxLayers.values.forEach { $0.removeFromSuperlayer() }
        labelLayers.values.forEach { $0.removeFromSuperlayer() }
        ringLayers.removeAll(keepingCapacity: false)
        boxLayers.removeAll(keepingCapacity: false)
        labelLayers.removeAll(keepingCapacity: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        renderPresentation()
    }

    private func renderPresentation() {
        let detections = lastPresentation.detections
        let showRings = ContentSafetyPreferences.showEyeRings
        let showBoxes = ContentSafetyPreferences.showBoundingBoxes
        let showLabels = ContentSafetyPreferences.showLabels
        let activeTrackIDs = Set(detections.map(\.trackID))
        var activeRingKeys = Set<String>()

        pruneLayers(&boxLayers, activeTrackIDs: activeTrackIDs)
        pruneLayers(&labelLayers, activeTrackIDs: activeTrackIDs)

        for detection in detections {
            let viewRect = BodyPoseCoordinateMapper.viewRect(
                for: detection.box,
                videoSize: lastPresentation.imageSize,
                viewSize: bounds.size,
                metadata: lastMetadata
            )
            guard viewRect.width > 1, viewRect.height > 1 else { continue }

            let primary = color(for: detection.trackID)
            let secondary = color(for: detection.trackID + 1)
            let center = CGPoint(x: viewRect.midX, y: viewRect.midY)
            let baseRadius = max(12, max(viewRect.width, viewRect.height) * 0.55)
            let phaseOffset = CGFloat(detection.trackID % 7) * 0.11

            if showRings {
                let keys = drawPulsingEyeRings(
                    trackID: detection.trackID,
                    center: center,
                    radius: baseRadius,
                    primaryColor: primary,
                    secondaryColor: secondary,
                    phaseOffset: phaseOffset
                )
                activeRingKeys.formUnion(keys)
            }

            if showBoxes {
                let boxLayer = layer(in: &boxLayers, trackID: detection.trackID, make: makeBoxLayer)
                boxLayer.path = UIBezierPath(roundedRect: viewRect, cornerRadius: 6).cgPath
                boxLayer.strokeColor = primary.cgColor
                boxLayer.isHidden = false
            } else if let boxLayer = boxLayers[detection.trackID] {
                boxLayer.isHidden = true
            }

            if showLabels {
                let labelLayer = layer(in: &labelLayers, trackID: detection.trackID, make: makeLabelLayer)
                let displayLabel = NudeNetClassLabels.displayName(for: detection.label)
                let labelText = "\(displayLabel) \(Int((detection.confidence * 100).rounded()))%"
                configureLabel(
                    labelLayer,
                    text: labelText,
                    center: CGPoint(x: center.x, y: center.y - baseRadius - 10),
                    color: primary
                )
                labelLayer.isHidden = false
            } else if let labelLayer = labelLayers[detection.trackID] {
                labelLayer.isHidden = true
            }
        }

        pruneRingLayers(activeKeys: activeRingKeys, showRings: showRings)
    }

    @discardableResult
    private func drawPulsingEyeRings(
        trackID: Int,
        center: CGPoint,
        radius: CGFloat,
        primaryColor: UIColor,
        secondaryColor: UIColor,
        phaseOffset: CGFloat
    ) -> Set<String> {
        let phase = (lastEffectPhase + phaseOffset).truncatingRemainder(dividingBy: 1) * .pi * 2
        var keys = Set<String>()

        for ring in 0..<3 {
            let key = ringKey(trackID: trackID, ring: ring)
            keys.insert(key)

            let pulse = sin(phase + CGFloat(ring) * 0.9)
            let ringRadius = radius * (1 + 0.12 * pulse) * (1 + CGFloat(ring) * 0.18)
            let alpha = 0.35 + 0.45 * (0.5 + 0.5 * sin(phase * 1.4 + CGFloat(ring)))
            let ringColor = ring.isMultiple(of: 2) ? primaryColor : secondaryColor

            let layer = ringLayer(for: key)
            layer.path = UIBezierPath(
                arcCenter: center,
                radius: ringRadius,
                startAngle: 0,
                endAngle: .pi * 2,
                clockwise: true
            ).cgPath
            layer.fillColor = nil
            layer.strokeColor = ringColor.withAlphaComponent(alpha).cgColor
            layer.lineWidth = 2 + CGFloat(ring) * 0.6
            layer.lineDashPattern = [NSNumber(value: 7 + ring * 2), NSNumber(value: 5 + ring)]
            layer.lineDashPhase = phase * 18 + CGFloat(ring) * 10
            layer.lineCap = .round
            layer.isHidden = false
            applyGlow(to: layer, color: ringColor.withAlphaComponent(alpha), scale: 0.85)
        }

        return keys
    }

    private func configureLabel(_ layer: CATextLayer, text: String, center: CGPoint, color: UIColor) {
        let font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let size = (text as NSString).size(withAttributes: attributes)
        let padding = CGSize(width: 10, height: 4)
        layer.string = text
        layer.font = font
        layer.fontSize = font.pointSize
        layer.foregroundColor = UIColor.white.cgColor
        layer.backgroundColor = color.withAlphaComponent(0.72).cgColor
        layer.cornerRadius = 6
        layer.alignmentMode = .center
        layer.contentsScale = UIScreen.main.scale
        layer.frame = CGRect(
            x: center.x - (size.width + padding.width) / 2,
            y: center.y - (size.height + padding.height) / 2,
            width: size.width + padding.width,
            height: size.height + padding.height
        )
    }

    private func ringLayer(for key: String) -> CAShapeLayer {
        if let existing = ringLayers[key] {
            return existing
        }
        let layer = CAShapeLayer()
        self.layer.addSublayer(layer)
        ringLayers[key] = layer
        return layer
    }

    private func ringKey(trackID: Int, ring: Int) -> String {
        "\(trackID)-\(ring)"
    }

    private func layer<T: CALayer>(
        in layers: inout [Int: T],
        trackID: Int,
        make: () -> T
    ) -> T {
        if let existing = layers[trackID] {
            return existing
        }
        let layer = make()
        self.layer.addSublayer(layer)
        layers[trackID] = layer
        return layer
    }

    private func pruneLayers<T: CALayer>(_ layers: inout [Int: T], activeTrackIDs: Set<Int>) {
        for trackID in layers.keys where !activeTrackIDs.contains(trackID) {
            layers[trackID]?.removeFromSuperlayer()
            layers.removeValue(forKey: trackID)
        }
    }

    private func pruneRingLayers(activeKeys: Set<String>, showRings: Bool) {
        guard showRings else {
            ringLayers.values.forEach { $0.isHidden = true }
            return
        }
        for key in ringLayers.keys where !activeKeys.contains(key) {
            ringLayers[key]?.removeFromSuperlayer()
            ringLayers.removeValue(forKey: key)
        }
    }

    private func makeBoxLayer() -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.fillColor = UIColor.clear.cgColor
        layer.lineWidth = 2
        return layer
    }

    private func makeLabelLayer() -> CATextLayer {
        let layer = CATextLayer()
        layer.masksToBounds = true
        return layer
    }

    private func applyGlow(to layer: CAShapeLayer, color: UIColor, scale: CGFloat) {
        layer.shadowColor = color.cgColor
        layer.shadowRadius = 8 * scale
        layer.shadowOpacity = 0.65
        layer.shadowOffset = .zero
    }

    private func color(for trackID: Int) -> UIColor {
        ringColors[max(0, trackID - 1) % ringColors.count]
    }
}
