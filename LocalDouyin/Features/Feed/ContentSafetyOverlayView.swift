import UIKit

final class ContentSafetyOverlayView: UIView {
    private var highlightLayers: [String: CAShapeLayer] = [:]
    private var gradientLayers: [String: CAGradientLayer] = [:]
    private var gradientMaskLayers: [String: CAShapeLayer] = [:]
    private var leaderLayers: [String: CAShapeLayer] = [:]
    private var labelLayers: [Int: CATextLayer] = [:]
    private var lastPresentation = ContentSafetyPresentation.empty
    private var lastMetadata = VideoDisplayMetadata.portraitFillDefault
    private var lastEffectPhase: CGFloat = 0

    private let ringColors: [UIColor] = [
        UIColor(red: 1, green: 0.35, blue: 0.55, alpha: 1),
        UIColor(red: 0.95, green: 0.55, blue: 1, alpha: 1),
        UIColor(red: 1, green: 0.75, blue: 0.35, alpha: 1),
        UIColor(red: 0.35, green: 0.92, blue: 1, alpha: 1),
        UIColor(red: 0.55, green: 1, blue: 0.65, alpha: 1),
        UIColor(red: 1, green: 0.45, blue: 0.85, alpha: 1),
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
        highlightLayers.values.forEach { $0.removeFromSuperlayer() }
        gradientLayers.values.forEach { $0.removeFromSuperlayer() }
        gradientMaskLayers.removeAll(keepingCapacity: false)
        leaderLayers.values.forEach { $0.removeFromSuperlayer() }
        labelLayers.values.forEach { $0.removeFromSuperlayer() }
        highlightLayers.removeAll(keepingCapacity: false)
        gradientLayers.removeAll(keepingCapacity: false)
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
        var activeHighlightKeys = Set<String>()
        var activeLeaderKeys = Set<String>()

        pruneLayers(&labelLayers, activeTrackIDs: activeTrackIDs)

        var labelInputs: [(trackID: Int, viewRect: CGRect, text: String)] = []

        for item in renderItems {
            let detection = item.detection
            let displayCircle = item.displayCircle

            let primary = color(for: detection.trackID)
            let secondary = color(for: detection.trackID + 1)
            let accent = color(for: detection.trackID + 2)
            let phaseOffset = CGFloat(detection.trackID % 7) * 0.11

            if highlightStyle != .none {
                let keys = drawHighlightStyle(
                    trackID: detection.trackID,
                    style: highlightStyle,
                    center: displayCircle.center,
                    radius: displayCircle.radius,
                    color: primary,
                    secondaryColor: secondary,
                    accentColor: accent,
                    confidence: detection.confidence,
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
        pruneHighlightLayers(activeKeys: activeHighlightKeys, enabled: highlightStyle != .none)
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
        accentColor: UIColor,
        confidence: Float,
        phaseOffset: CGFloat,
        opacity: CGFloat
    ) -> Set<String> {
        let specs = ContentSafetyHighlightGeometry.layerSpecs(
            for: style,
            center: center,
            radius: radius,
            color: color,
            secondaryColor: secondaryColor,
            accentColor: accentColor,
            phase: lastEffectPhase,
            phaseOffset: phaseOffset,
            confidence: confidence
        )
        var keys = Set<String>()

        for (index, spec) in specs.enumerated() {
            let key = highlightKey(trackID: trackID, index: index)
            keys.insert(key)

            switch spec {
            case .shape(let layerSpec):
                hideGradientLayer(for: key)
                let strokeColor = scaledColor(layerSpec.strokeColor, opacity: opacity)
                let fillColor = layerSpec.fillColor.map { scaledColor($0, opacity: opacity) }

                let layer = highlightLayer(for: key)
                layer.path = layerSpec.path
                layer.lineWidth = layerSpec.lineWidth
                layer.strokeColor = strokeColor.cgColor
                layer.fillColor = fillColor?.cgColor
                layer.lineDashPattern = layerSpec.dashPattern?.map { NSNumber(value: $0) }
                layer.lineDashPhase = layerSpec.dashPhase
                layer.lineCap = .round
                layer.lineJoin = .round
                layer.isHidden = false

                if layerSpec.glow {
                    applyGlow(
                        to: layer,
                        color: strokeColor,
                        scale: layerSpec.glowScale,
                        opacity: opacity * layerSpec.glowIntensity
                    )
                } else {
                    layer.shadowOpacity = 0
                }

            case .radialHalo(let haloCenter, let haloRadius, let colors):
                hideShapeLayer(for: key)
                let gradient = gradientLayer(for: key)
                let frame = CGRect(
                    x: haloCenter.x - haloRadius,
                    y: haloCenter.y - haloRadius,
                    width: haloRadius * 2,
                    height: haloRadius * 2
                )
                gradient.frame = frame
                gradient.type = .radial
                gradient.colors = colors.map { scaledColor($0, opacity: opacity).cgColor }
                gradient.locations = gradientLocationCount(for: colors)
                gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
                gradient.endPoint = CGPoint(x: 1, y: 1)
                gradient.mask = nil
                gradient.isHidden = false

            case .conicRing(let ringCenter, let ringRadius, let lineWidth, let colors, let rotation):
                hideShapeLayer(for: key)
                let gradient = gradientLayer(for: key)
                let outer = ringRadius + lineWidth * 0.5
                let inner = max(0, ringRadius - lineWidth * 0.5)
                let frame = CGRect(
                    x: ringCenter.x - outer,
                    y: ringCenter.y - outer,
                    width: outer * 2,
                    height: outer * 2
                )
                gradient.frame = frame
                gradient.type = .conic
                gradient.colors = colors.map { scaledColor($0, opacity: opacity).cgColor }
                gradient.locations = gradientLocationCount(for: colors)
                gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
                gradient.endPoint = CGPoint(x: 0.5, y: 0)
                gradient.transform = CATransform3DMakeRotation(rotation * .pi * 2, 0, 0, 1)

                let mask = gradientMaskLayer(for: key)
                let maskPath = CGMutablePath()
                maskPath.addEllipse(in: CGRect(x: 0, y: 0, width: outer * 2, height: outer * 2))
                let inset = outer - inner
                maskPath.addEllipse(in: CGRect(x: inset, y: inset, width: inner * 2, height: inner * 2))
                mask.path = maskPath
                mask.fillRule = .evenOdd
                gradient.mask = mask
                gradient.isHidden = false
            }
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
        glowLayer.strokeColor = UIColor.white.withAlphaComponent(0.22 * opacity).cgColor
        glowLayer.lineWidth = 6
        glowLayer.lineDashPattern = nil
        glowLayer.lineCap = .round
        glowLayer.isHidden = false
        glowLayer.shadowOpacity = 0
        keys.insert(glowKey)

        let strokeKey = leaderKey(trackID: trackID, part: "stroke")
        let strokeLayer = leaderLayer(for: strokeKey)
        strokeLayer.path = annotation.leaderCurvePath
        strokeLayer.fillColor = nil
        strokeLayer.strokeColor = scaledColor(color.withAlphaComponent(0.95), opacity: opacity).cgColor
        strokeLayer.lineWidth = 2
        strokeLayer.lineDashPattern = [NSNumber(value: 11), NSNumber(value: 5)]
        strokeLayer.lineCap = .round
        strokeLayer.isHidden = false
        applyGlow(to: strokeLayer, color: scaledColor(color, opacity: opacity * 0.85), scale: 0.72, opacity: opacity)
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
        layer.foregroundColor = UIColor.white.withAlphaComponent(0.98 * opacity).cgColor
        layer.backgroundColor = UIColor.black.withAlphaComponent(0.62 * opacity).cgColor
        layer.borderColor = scaledColor(color.withAlphaComponent(0.95), opacity: opacity).cgColor
        layer.borderWidth = 1.2
        layer.cornerRadius = 9
        layer.alignmentMode = .center
        layer.contentsScale = UIScreen.main.scale
        layer.frame = frame
        layer.shadowColor = scaledColor(color, opacity: opacity * 0.9).cgColor
        layer.shadowRadius = 6
        layer.shadowOpacity = Float(0.55 * opacity)
        layer.shadowOffset = .zero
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

    private func gradientLayer(for key: String) -> CAGradientLayer {
        if let existing = gradientLayers[key] {
            return existing
        }
        let layer = CAGradientLayer()
        self.layer.insertSublayer(layer, at: 0)
        gradientLayers[key] = layer
        return layer
    }

    private func gradientMaskLayer(for key: String) -> CAShapeLayer {
        if let existing = gradientMaskLayers[key] {
            return existing
        }
        let layer = CAShapeLayer()
        gradientMaskLayers[key] = layer
        return layer
    }

    private func hideShapeLayer(for key: String) {
        highlightLayers[key]?.isHidden = true
    }

    private func hideGradientLayer(for key: String) {
        gradientLayers[key]?.isHidden = true
    }

    private func gradientLocationCount(for colors: [UIColor]) -> [NSNumber] {
        guard colors.count > 1 else { return [0, 1] }
        return (0..<colors.count).map { NSNumber(value: Double($0) / Double(colors.count - 1)) }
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

    private func pruneHighlightLayers(activeKeys: Set<String>, enabled: Bool) {
        guard enabled else {
            highlightLayers.values.forEach { $0.isHidden = true }
            gradientLayers.values.forEach { $0.isHidden = true }
            return
        }
        for key in highlightLayers.keys where !activeKeys.contains(key) {
            highlightLayers[key]?.removeFromSuperlayer()
            highlightLayers.removeValue(forKey: key)
        }
        for key in gradientLayers.keys where !activeKeys.contains(key) {
            gradientLayers[key]?.removeFromSuperlayer()
            gradientLayers.removeValue(forKey: key)
            gradientMaskLayers.removeValue(forKey: key)
        }
    }

    private func makeLabelLayer() -> CATextLayer {
        let layer = CATextLayer()
        layer.masksToBounds = true
        return layer
    }

    private func applyGlow(to layer: CAShapeLayer, color: UIColor, scale: CGFloat, opacity: CGFloat = 1) {
        layer.shadowColor = color.cgColor
        layer.shadowRadius = 10 * scale
        layer.shadowOpacity = Float(0.72 * opacity)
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
