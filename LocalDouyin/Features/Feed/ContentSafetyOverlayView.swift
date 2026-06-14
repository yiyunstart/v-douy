import UIKit

final class ContentSafetyOverlayView: UIView {
    private var ringLayers: [String: CAShapeLayer] = [:]
    private var highlightLayers: [String: CAShapeLayer] = [:]
    private var leaderLayers: [String: CAShapeLayer] = [:]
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
        highlightLayers.values.forEach { $0.removeFromSuperlayer() }
        leaderLayers.values.forEach { $0.removeFromSuperlayer() }
        labelLayers.values.forEach { $0.removeFromSuperlayer() }
        ringLayers.removeAll(keepingCapacity: false)
        highlightLayers.removeAll(keepingCapacity: false)
        leaderLayers.removeAll(keepingCapacity: false)
        labelLayers.removeAll(keepingCapacity: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        renderPresentation()
    }

    private func renderPresentation() {
        let highlightStyle = ContentSafetyPreferences.highlightStyle
        let showLabels = ContentSafetyPreferences.showLabels
        let highlightScale = ContentSafetyPreferences.highlightScale
        let highlightOpacity = ContentSafetyPreferences.highlightOpacity
        let renderItems = buildRenderItems(
            from: lastPresentation.detections,
            highlightScale: highlightScale
        )
        let activeTrackIDs = Set(renderItems.map(\.detection.trackID))
        var activeRingKeys = Set<String>()
        var activeHighlightKeys = Set<String>()
        var activeLeaderKeys = Set<String>()

        pruneLayers(&labelLayers, activeTrackIDs: activeTrackIDs)

        var labelInputs: [(trackID: Int, viewRect: CGRect, text: String)] = []

        for item in renderItems {
            let detection = item.detection
            let displayCircle = item.displayCircle

            let primary = color(for: detection.trackID)
            let secondary = color(for: detection.trackID + 1)
            let phaseOffset = CGFloat(detection.trackID % 7) * 0.11

            switch highlightStyle {
            case .eyeRings:
                let keys = drawPulsingEyeRings(
                    trackID: detection.trackID,
                    center: displayCircle.center,
                    radius: displayCircle.radius,
                    primaryColor: primary,
                    secondaryColor: secondary,
                    phaseOffset: phaseOffset,
                    opacity: highlightOpacity
                )
                activeRingKeys.formUnion(keys)
            case .none:
                break
            default:
                let keys = drawHighlightStyle(
                    trackID: detection.trackID,
                    style: highlightStyle,
                    center: displayCircle.center,
                    radius: displayCircle.radius,
                    color: primary,
                    secondaryColor: secondary,
                    phaseOffset: phaseOffset,
                    opacity: highlightOpacity
                )
                activeHighlightKeys.formUnion(keys)
            }

            if showLabels {
                let displayLabel = NudeNetClassLabels.displayName(for: detection.label)
                let labelText = "\(displayLabel) \(Int((detection.confidence * 100).rounded()))%"
                labelInputs.append((trackID: detection.trackID, viewRect: displayCircle.bounds, text: labelText))
            }
        }

        if showLabels {
            let annotations = ContentSafetyLabelLayout.resolve(
                detections: labelInputs,
                canvasSize: bounds.size,
                leaderDistance: ContentSafetyPreferences.labelLeaderDistance
            )

            for annotation in annotations {
                let primary = color(for: annotation.trackID)
                activeLeaderKeys.formUnion(
                    drawLeader(
                        trackID: annotation.trackID,
                        annotation: annotation,
                        color: primary,
                        opacity: highlightOpacity
                    )
                )

                let labelLayer = layer(in: &labelLayers, trackID: annotation.trackID, make: makeLabelLayer)
                configureLabel(
                    labelLayer,
                    text: annotation.labelText,
                    frame: annotation.labelFrame,
                    color: primary,
                    opacity: highlightOpacity
                )
                labelLayer.isHidden = false
            }
        } else {
            leaderLayers.values.forEach { $0.isHidden = true }
            labelLayers.values.forEach { $0.isHidden = true }
        }

        pruneKeyedLayers(&leaderLayers, activeKeys: activeLeaderKeys)
        pruneRingLayers(activeKeys: activeRingKeys, enabled: highlightStyle == .eyeRings)
        pruneHighlightLayers(activeKeys: activeHighlightKeys, enabled: highlightStyle != .none && highlightStyle != .eyeRings)
    }

    private struct RenderItem {
        let detection: StabilizedNsfwDetection
        let displayCircle: ContentSafetyHighlightGeometry.DisplayCircle
    }

    private func buildRenderItems(
        from detections: [StabilizedNsfwDetection],
        highlightScale: CGFloat
    ) -> [RenderItem] {
        let candidates = detections.compactMap { detection -> RenderItem? in
            let viewRect = BodyPoseCoordinateMapper.viewRect(
                for: detection.box,
                videoSize: lastPresentation.imageSize,
                viewSize: bounds.size,
                metadata: lastMetadata
            )
            guard viewRect.width > 1, viewRect.height > 1 else { return nil }
            return RenderItem(
                detection: detection,
                displayCircle: ContentSafetyHighlightGeometry.displayCircle(
                    from: viewRect,
                    scale: highlightScale
                )
            )
        }

        return ContentSafetyNestedBoxFilter.filterNestedCircles(candidates) { $0.displayCircle }
    }

    @discardableResult
    private func drawHighlightStyle(
        trackID: Int,
        style: ContentSafetyHighlightStyle,
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondaryColor: UIColor,
        phaseOffset: CGFloat,
        opacity: CGFloat
    ) -> Set<String> {
        let specs = ContentSafetyHighlightGeometry.layerSpecs(
            for: style,
            center: center,
            radius: radius,
            color: color,
            secondaryColor: secondaryColor,
            phase: lastEffectPhase,
            phaseOffset: phaseOffset
        )
        var keys = Set<String>()

        for (index, spec) in specs.enumerated() {
            let key = highlightKey(trackID: trackID, index: index)
            keys.insert(key)

            let strokeColor = scaledColor(spec.strokeColor, opacity: opacity)
            let fillColor = spec.fillColor.map { scaledColor($0, opacity: opacity) }

            let layer = highlightLayer(for: key)
            layer.path = spec.path
            layer.lineWidth = spec.lineWidth
            layer.strokeColor = strokeColor.cgColor
            layer.fillColor = fillColor?.cgColor
            layer.lineDashPattern = spec.dashPattern?.map { NSNumber(value: $0) }
            layer.lineDashPhase = spec.dashPhase
            layer.lineCap = .round
            layer.lineJoin = .round
            layer.isHidden = false

            if spec.glow {
                applyGlow(to: layer, color: strokeColor, scale: spec.glowScale, opacity: opacity)
            } else {
                layer.shadowOpacity = 0
            }
        }

        return keys
    }

    @discardableResult
    private func drawPulsingEyeRings(
        trackID: Int,
        center: CGPoint,
        radius: CGFloat,
        primaryColor: UIColor,
        secondaryColor: UIColor,
        phaseOffset: CGFloat,
        opacity: CGFloat
    ) -> Set<String> {
        let phase = (lastEffectPhase + phaseOffset).truncatingRemainder(dividingBy: 1) * .pi * 2
        var keys = Set<String>()

        for ring in 0..<3 {
            let key = ringKey(trackID: trackID, ring: ring)
            keys.insert(key)

            let pulse = sin(phase + CGFloat(ring) * 0.9)
            let ringRadius = radius * (1 + 0.12 * pulse) * (1 + CGFloat(ring) * 0.18)
            let alpha = (0.35 + 0.45 * (0.5 + 0.5 * sin(phase * 1.4 + CGFloat(ring)))) * opacity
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
            applyGlow(to: layer, color: ringColor.withAlphaComponent(alpha), scale: 0.85, opacity: opacity)
        }

        return keys
    }

    @discardableResult
    private func drawLeader(
        trackID: Int,
        annotation: ContentSafetyLabelAnnotation,
        color: UIColor,
        opacity: CGFloat
    ) -> Set<String> {
        var keys = Set<String>()

        let glowKey = leaderKey(trackID: trackID, part: "glow")
        let glowLayer = leaderLayer(for: glowKey)
        glowLayer.path = annotation.leaderCurvePath
        glowLayer.fillColor = nil
        glowLayer.strokeColor = UIColor.white.withAlphaComponent(0.14 * opacity).cgColor
        glowLayer.lineWidth = 4.5
        glowLayer.lineDashPattern = nil
        glowLayer.lineCap = .round
        glowLayer.isHidden = false
        glowLayer.shadowOpacity = 0
        keys.insert(glowKey)

        let strokeKey = leaderKey(trackID: trackID, part: "stroke")
        let strokeLayer = leaderLayer(for: strokeKey)
        strokeLayer.path = annotation.leaderCurvePath
        strokeLayer.fillColor = nil
        strokeLayer.strokeColor = scaledColor(color.withAlphaComponent(0.92), opacity: opacity).cgColor
        strokeLayer.lineWidth = 1.6
        strokeLayer.lineDashPattern = [NSNumber(value: 9), NSNumber(value: 6)]
        strokeLayer.lineCap = .round
        strokeLayer.isHidden = false
        applyGlow(to: strokeLayer, color: scaledColor(color, opacity: opacity * 0.75), scale: 0.55, opacity: opacity)
        keys.insert(strokeKey)

        let anchorRingKey = leaderKey(trackID: trackID, part: "ring")
        let anchorRingLayer = leaderLayer(for: anchorRingKey)
        anchorRingLayer.path = annotation.leaderAnchorRingPath
        anchorRingLayer.fillColor = nil
        anchorRingLayer.strokeColor = scaledColor(color.withAlphaComponent(0.82), opacity: opacity).cgColor
        anchorRingLayer.lineWidth = 1.4
        anchorRingLayer.lineDashPattern = nil
        anchorRingLayer.isHidden = false
        applyGlow(to: anchorRingLayer, color: scaledColor(color, opacity: opacity * 0.6), scale: 0.45, opacity: opacity)
        keys.insert(anchorRingKey)

        let dotKey = leaderKey(trackID: trackID, part: "dot")
        let dotLayer = leaderLayer(for: dotKey)
        dotLayer.path = annotation.leaderAnchorDotPath
        dotLayer.fillColor = scaledColor(UIColor.white.withAlphaComponent(0.95), opacity: opacity).cgColor
        dotLayer.strokeColor = scaledColor(color.withAlphaComponent(0.95), opacity: opacity).cgColor
        dotLayer.lineWidth = 1
        dotLayer.lineDashPattern = nil
        dotLayer.isHidden = false
        applyGlow(to: dotLayer, color: scaledColor(color, opacity: opacity * 0.85), scale: 0.35, opacity: opacity)
        keys.insert(dotKey)

        return keys
    }

    private func configureLabel(_ layer: CATextLayer, text: String, frame: CGRect, color: UIColor, opacity: CGFloat) {
        let font = ContentSafetyLabelLayout.labelFontStyle()
        layer.string = text
        layer.font = font
        layer.fontSize = font.pointSize
        layer.foregroundColor = UIColor.white.withAlphaComponent(0.96 * opacity).cgColor
        layer.backgroundColor = UIColor.black.withAlphaComponent(0.58 * opacity).cgColor
        layer.borderColor = scaledColor(color.withAlphaComponent(0.88), opacity: opacity).cgColor
        layer.borderWidth = 1
        layer.cornerRadius = 8
        layer.alignmentMode = .center
        layer.contentsScale = UIScreen.main.scale
        layer.frame = frame
    }

    private func leaderLayer(for key: String) -> CAShapeLayer {
        if let existing = leaderLayers[key] {
            return existing
        }
        let layer = CAShapeLayer()
        layer.lineJoin = .round
        self.layer.addSublayer(layer)
        leaderLayers[key] = layer
        return layer
    }

    private func leaderKey(trackID: Int, part: String) -> String {
        "\(trackID)-\(part)"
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

    private func highlightLayer(for key: String) -> CAShapeLayer {
        if let existing = highlightLayers[key] {
            return existing
        }
        let layer = CAShapeLayer()
        layer.fillColor = UIColor.clear.cgColor
        self.layer.addSublayer(layer)
        highlightLayers[key] = layer
        return layer
    }

    private func ringKey(trackID: Int, ring: Int) -> String {
        "\(trackID)-\(ring)"
    }

    private func highlightKey(trackID: Int, index: Int) -> String {
        "\(trackID)-h-\(index)"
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

    private func pruneKeyedLayers(_ layers: inout [String: CAShapeLayer], activeKeys: Set<String>) {
        for key in layers.keys where !activeKeys.contains(key) {
            layers[key]?.removeFromSuperlayer()
            layers.removeValue(forKey: key)
        }
    }

    private func pruneRingLayers(activeKeys: Set<String>, enabled: Bool) {
        guard enabled else {
            ringLayers.values.forEach { $0.isHidden = true }
            return
        }
        for key in ringLayers.keys where !activeKeys.contains(key) {
            ringLayers[key]?.removeFromSuperlayer()
            ringLayers.removeValue(forKey: key)
        }
    }

    private func pruneHighlightLayers(activeKeys: Set<String>, enabled: Bool) {
        guard enabled else {
            highlightLayers.values.forEach { $0.isHidden = true }
            return
        }
        for key in highlightLayers.keys where !activeKeys.contains(key) {
            highlightLayers[key]?.removeFromSuperlayer()
            highlightLayers.removeValue(forKey: key)
        }
    }

    private func makeLabelLayer() -> CATextLayer {
        let layer = CATextLayer()
        layer.masksToBounds = true
        return layer
    }

    private func applyGlow(to layer: CAShapeLayer, color: UIColor, scale: CGFloat, opacity: CGFloat = 1) {
        layer.shadowColor = color.cgColor
        layer.shadowRadius = 8 * scale
        layer.shadowOpacity = Float(0.65 * opacity)
        layer.shadowOffset = .zero
    }

    private func scaledColor(_ color: UIColor, opacity: CGFloat) -> UIColor {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return color.withAlphaComponent(opacity)
        }
        return UIColor(red: red, green: green, blue: blue, alpha: alpha * opacity)
    }

    private func color(for trackID: Int) -> UIColor {
        ringColors[max(0, trackID - 1) % ringColors.count]
    }
}
