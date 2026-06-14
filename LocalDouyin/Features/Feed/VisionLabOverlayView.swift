import UIKit
import Vision

final class VisionLabOverlayView: UIView {
    private struct RedrawState: Equatable {
        let timestamp: TimeInterval
        let blendMilli: Int
        let beatMilli: Int
        let effectPhaseMilli: Int
        let boundsSize: CGSize
        let videoGravity: String
        let theme: VisionLabVisualTheme
        let layerMask: Int
        let faceEffect: VisionLabFaceEffect
        let bodyEffect: VisionLabBodyEffect
        let rootRingEnabled: Bool
    }

    private final class DrawLayerPool {
        private weak var container: CALayer?
        private var bones: [CAShapeLayer] = []
        private var joints: [CAShapeLayer] = []
        private var polylines: [CAShapeLayer] = []
        private var rects: [CAShapeLayer] = []
        private var labels: [CATextLayer] = []

        private var boneIndex = 0
        private var jointIndex = 0
        private var polylineIndex = 0
        private var rectIndex = 0
        private var labelIndex = 0

        func attach(to container: CALayer) {
            self.container = container
            for layer in bones + joints + polylines + rects + labels where layer.superlayer == nil {
                container.addSublayer(layer)
            }
        }

        func beginDraw() {
            boneIndex = 0
            jointIndex = 0
            polylineIndex = 0
            rectIndex = 0
            labelIndex = 0
        }

        func endDraw() {
            hideShapeLayers(&bones, used: boneIndex)
            hideShapeLayers(&joints, used: jointIndex)
            hideShapeLayers(&polylines, used: polylineIndex)
            hideShapeLayers(&rects, used: rectIndex)
            hideTextLayers(&labels, used: labelIndex)
        }

        func boneLayer() -> CAShapeLayer {
            layer(from: &bones, index: &boneIndex)
        }

        func jointLayer() -> CAShapeLayer {
            layer(from: &joints, index: &jointIndex)
        }

        func polylineLayer() -> CAShapeLayer {
            layer(from: &polylines, index: &polylineIndex)
        }

        func rectLayer() -> CAShapeLayer {
            layer(from: &rects, index: &rectIndex)
        }

        func labelLayer() -> CATextLayer {
            let layer: CATextLayer
            if labelIndex < labels.count {
                layer = labels[labelIndex]
            } else {
                layer = CATextLayer()
                labels.append(layer)
                if layer.superlayer == nil {
                    container?.addSublayer(layer)
                }
            }
            labelIndex += 1
            layer.isHidden = false
            return layer
        }

        private func layer(from pool: inout [CAShapeLayer], index: inout Int) -> CAShapeLayer {
            let layer: CAShapeLayer
            if index < pool.count {
                layer = pool[index]
            } else {
                layer = CAShapeLayer()
                pool.append(layer)
                if layer.superlayer == nil {
                    container?.addSublayer(layer)
                }
            }
            index += 1
            layer.isHidden = false
            return layer
        }

        private func hideShapeLayers(_ pool: inout [CAShapeLayer], used: Int) {
            guard used < pool.count else { return }
            for index in used..<pool.count {
                pool[index].isHidden = true
            }
        }

        private func hideTextLayers(_ pool: inout [CATextLayer], used: Int) {
            guard used < pool.count else { return }
            for index in used..<pool.count {
                pool[index].isHidden = true
            }
        }
    }

    private var display = VisionLabDisplaySnapshot(from: .empty, to: .empty, blend: 1)
    private var metadata: VideoDisplayMetadata = .portraitFillDefault
    private var beatPulse: Float = 0
    private var effectPhase: CGFloat = 0
    private var style = VisionLabVisualStyle.resolved()
    private var lastRedrawState: RedrawState?
    private let layerPool = DrawLayerPool()

    private let drawingLayer = CALayer()
    private let energyBackground = CALayer()
    private let energyFill = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = false
        layer.addSublayer(drawingLayer)
        layer.addSublayer(energyBackground)
        energyBackground.addSublayer(energyFill)
        energyBackground.isHidden = true
        layerPool.attach(to: drawingLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        drawingLayer.frame = bounds
        layoutEnergyBar()
        redraw(force: true)
    }

    func clear() {
        display = VisionLabDisplaySnapshot(from: .empty, to: .empty, blend: 1)
        beatPulse = 0
        effectPhase = 0
        lastRedrawState = nil
        layerPool.beginDraw()
        layerPool.endDraw()
        energyBackground.isHidden = true
    }

    func refreshTheme() {
        style = VisionLabVisualStyle.resolved()
        lastRedrawState = nil
        redraw(force: true)
    }

    func update(
        display: VisionLabDisplaySnapshot,
        metadata: VideoDisplayMetadata,
        beatPulse: Float,
        effectPhase: CGFloat = 0,
        force: Bool = false
    ) {
        self.display = display
        self.metadata = metadata
        self.beatPulse = beatPulse
        self.effectPhase = effectPhase

        let state = makeRedrawState()
        if !force, state == lastRedrawState {
            return
        }
        lastRedrawState = state
        redraw(force: true)
    }

    private func makeRedrawState() -> RedrawState {
        RedrawState(
            timestamp: display.to.timestamp,
            blendMilli: Int(display.blend * 1000),
            beatMilli: Int(beatPulse * 1000),
            effectPhaseMilli: (VisionLabPreferences.faceEffect.needsAnimation
                || VisionLabPreferences.bodyTorsoEffectsNeedAnimation)
                ? Int(effectPhase * 1000)
                : -1,
            boundsSize: bounds.size,
            videoGravity: metadata.videoGravity.rawValue,
            theme: VisionLabPreferences.visualTheme,
            layerMask: enabledLayerMask(),
            faceEffect: VisionLabPreferences.faceEffect,
            bodyEffect: VisionLabPreferences.bodyEffect,
            rootRingEnabled: VisionLabPreferences.rootRingEnabled
        )
    }

    private func enabledLayerMask() -> Int {
        var mask = 0
        if VisionLabPreferences.humanRectEnabled { mask |= 1 << 0 }
        if VisionLabPreferences.bodySkeletonEnabled { mask |= 1 << 1 }
        if VisionLabPreferences.handJointsEnabled { mask |= 1 << 2 }
        if VisionLabPreferences.faceLandmarksEnabled { mask |= 1 << 3 }
        if VisionLabPreferences.jointTrailsEnabled { mask |= 1 << 4 }
        if VisionLabPreferences.motionEnergyEnabled { mask |= 1 << 5 }
        if VisionLabPreferences.showJointLabels { mask |= 1 << 6 }
        return mask
    }

    private func layoutEnergyBar() {
        let height: CGFloat = 4
        let inset: CGFloat = 24
        let y = bounds.height - safeAreaInsets.bottom - 18
        energyBackground.frame = CGRect(x: inset, y: y, width: bounds.width - inset * 2, height: height)
        energyBackground.backgroundColor = UIColor.white.withAlphaComponent(0.12).cgColor
        energyBackground.cornerRadius = height / 2
        energyFill.frame = energyBackground.bounds
        energyFill.cornerRadius = height / 2
        energyFill.startPoint = CGPoint(x: 0, y: 0.5)
        energyFill.endPoint = CGPoint(x: 1, y: 0.5)
        energyFill.colors = gradientBoneColors()
    }

    private func redraw(force: Bool) {
        guard bounds.width > 0, bounds.height > 0 else { return }

        let bodySnapshot = display.renderingSnapshot
        let layerSnapshot = display.to
        guard bodySnapshot.imageSize.width > 0 || layerSnapshot.imageSize.width > 0 else { return }

        if !force, let lastRedrawState, lastRedrawState == makeRedrawState() {
            return
        }

        layerPool.beginDraw()

        if VisionLabPreferences.humanRectEnabled {
            drawHumanRects(layerSnapshot)
        }
        if VisionLabPreferences.bodySkeletonEnabled {
            drawBodySkeletons(bodySnapshot)
        }
        if VisionLabPreferences.handJointsEnabled {
            drawHands(layerSnapshot)
        }
        if VisionLabPreferences.faceLandmarksEnabled {
            drawFaces(layerSnapshot)
        }
        if VisionLabPreferences.jointTrailsEnabled {
            drawTrails(layerSnapshot)
        }
        if VisionLabPreferences.faceEffect != .none {
            drawFaceEffects(layerSnapshot)
        }
        if VisionLabPreferences.bodyEffect != .none {
            drawBodyArrowEffects(bodySnapshot)
        }
        if VisionLabPreferences.rootRingEnabled {
            drawRootRingEffects(bodySnapshot)
        }

        layerPool.endDraw()

        if VisionLabPreferences.motionEnergyEnabled {
            drawEnergyBar(layerSnapshot.motion.energy)
        } else {
            energyBackground.isHidden = true
        }
    }

    private func drawHumanRects(_ snapshot: VisionLabFrameSnapshot) {
        for rect in snapshot.humanRects {
            let viewRect = VisionLabCoordinateMapper.viewRect(
                for: rect.box,
                videoSize: snapshot.imageSize,
                viewSize: bounds.size,
                metadata: metadata
            )
            let color = style.personColor(index: rect.personIndex)
            configureDashedRect(layerPool.rectLayer(), rect: viewRect, color: color)
            configureLabel(
                layerPool.labelLayer(),
                text: "#\(rect.personIndex)",
                at: CGPoint(x: viewRect.minX + 4, y: viewRect.minY + 4),
                color: color
            )
        }
    }

    private func drawBodySkeletons(_ snapshot: VisionLabFrameSnapshot) {
        for pose in snapshot.bodyPoses {
            let color = style.personColor(index: pose.personIndex)
            let lineWidth = style.boneWidth + CGFloat(beatPulse) * 1.5

            for (startName, endName) in VisionLabSkeletonTopology.bodyBones {
                guard let start = mappedJoint(pose, name: startName, snapshot: snapshot),
                      let end = mappedJoint(pose, name: endName, snapshot: snapshot) else { continue }
                configureBone(layerPool.boneLayer(), from: start, to: end, color: color, width: lineWidth)
            }

            for (name, joint) in pose.joints {
                let viewPoint = mapPoint(joint.point, snapshot: snapshot)
                let jointColor = style.jointColor(confidence: joint.confidence, base: color)
                configureJoint(layerPool.jointLayer(), at: viewPoint, color: jointColor)
                if VisionLabPreferences.showJointLabels {
                    configureLabel(
                        layerPool.labelLayer(),
                        text: VisionLabSkeletonTopology.shortLabel(for: name),
                        at: viewPoint,
                        color: jointColor
                    )
                }
            }
        }
    }

    private func drawHands(_ snapshot: VisionLabFrameSnapshot) {
        for hand in snapshot.hands {
            let color = style.handColor(chirality: hand.chirality, personIndex: hand.personIndex)
            for (start, end) in VisionLabSkeletonTopology.handBones {
                guard let startJoint = hand.joints[start], let endJoint = hand.joints[end] else { continue }
                let startPoint = mapPoint(startJoint.point, snapshot: snapshot)
                let endPoint = mapPoint(endJoint.point, snapshot: snapshot)
                configureBone(
                    layerPool.boneLayer(),
                    from: startPoint,
                    to: endPoint,
                    color: color,
                    width: style.boneWidth * 0.85
                )
            }
            for (_, joint) in hand.joints {
                let point = mapPoint(joint.point, snapshot: snapshot)
                configureJoint(
                    layerPool.jointLayer(),
                    at: point,
                    color: style.jointColor(confidence: joint.confidence, base: color),
                    radius: style.jointRadius * 0.75
                )
            }
        }
    }

    private func drawFaces(_ snapshot: VisionLabFrameSnapshot) {
        for face in snapshot.faces {
            let color = style.faceColor(personIndex: face.personIndex)
            for region in face.regions {
                let points = VisionLabCoordinateMapper.viewPoints(
                    normalizedPoints: region.points,
                    videoSize: snapshot.imageSize,
                    viewSize: bounds.size,
                    metadata: metadata
                )
                guard points.count >= 2 else { continue }
                configurePolyline(
                    layerPool.polylineLayer(),
                    points: points,
                    color: color,
                    closed: region.region == .lips || region.region == .contour
                )
            }
        }
    }

    private func drawFaceEffects(_ snapshot: VisionLabFrameSnapshot) {
        let effect = VisionLabPreferences.faceEffect
        guard effect != .none else { return }

        for face in snapshot.faces {
            let accent = style.personColor(index: face.personIndex)
            switch effect {
            case .none:
                break
            case .animatedEyeRings:
                drawAnimatedEyeRings(for: face, snapshot: snapshot, accent: accent)
            case .sunglasses:
                drawSunglasses(for: face, snapshot: snapshot, accent: accent)
            }
        }
    }

    private func drawAnimatedEyeRings(
        for face: VisionLabFaceLandmarks,
        snapshot: VisionLabFrameSnapshot,
        accent: UIColor
    ) {
        let eyes = [face.leftEyePoints, face.rightEyePoints]

        for (index, eyePoints) in eyes.enumerated() {
            guard let layout = VisionLabFaceEffectGeometry.eyeLayout(
                normalizedPoints: eyePoints,
                videoSize: snapshot.imageSize,
                viewSize: bounds.size,
                metadata: metadata
            ) else { continue }

            let ringColor = index == 0
                ? accent
                : style.faceColor(personIndex: face.personIndex)

            drawPulsingEyeRings(
                center: layout.center,
                radius: layout.radius,
                primaryColor: ringColor,
                secondaryColor: style.faceColor(personIndex: face.personIndex),
                phaseOffset: CGFloat(index) * 0.12
            )
        }
    }

    private func drawPulsingEyeRings(
        center: CGPoint,
        radius: CGFloat,
        primaryColor: UIColor,
        secondaryColor: UIColor,
        phaseOffset: CGFloat = 0,
        intensity: CGFloat = 1,
        phaseSpeed: CGFloat = 1
    ) {
        let phase = ((effectPhase * phaseSpeed) + phaseOffset).truncatingRemainder(dividingBy: 1) * .pi * 2

        for ring in 0..<3 {
            let pulse = sin(phase + CGFloat(ring) * 0.9)
            let ringRadius = radius * (1 + 0.12 * pulse) * (1 + CGFloat(ring) * 0.18)
            let alpha = (0.35 + 0.45 * (0.5 + 0.5 * sin(phase * 1.4 + CGFloat(ring)))) * intensity
            let ringColor = ring.isMultiple(of: 2) ? primaryColor : secondaryColor

            let layer = layerPool.boneLayer()
            layer.path = UIBezierPath(
                arcCenter: center,
                radius: ringRadius,
                startAngle: 0,
                endAngle: .pi * 2,
                clockwise: true
            ).cgPath
            layer.fillColor = nil
            layer.strokeColor = ringColor.withAlphaComponent(alpha).cgColor
            layer.lineWidth = max(1.5, style.boneWidth + CGFloat(ring) * 0.6)
            layer.lineDashPattern = [NSNumber(value: 7 + ring * 2), NSNumber(value: 5 + ring)]
            layer.lineDashPhase = phase * 18 + CGFloat(ring) * 10
            layer.lineCap = .round
            applyGlow(to: layer, color: ringColor.withAlphaComponent(alpha), scale: 0.85)
        }
    }

    private func drawSunglasses(
        for face: VisionLabFaceLandmarks,
        snapshot: VisionLabFrameSnapshot,
        accent: UIColor
    ) {
        guard let layout = VisionLabFaceEffectGeometry.pairedEyeLayout(
            leftPoints: face.leftEyePoints,
            rightPoints: face.rightEyePoints,
            videoSize: snapshot.imageSize,
            viewSize: bounds.size,
            metadata: metadata
        ) else { return }

        let paths = VisionLabFaceEffectGeometry.sunglassesPaths(for: layout)

        for path in paths.lenses {
            let layer = layerPool.rectLayer()
            layer.path = path.cgPath
            layer.fillColor = UIColor.black.withAlphaComponent(0.78).cgColor
            layer.strokeColor = accent.withAlphaComponent(0.95).cgColor
            layer.lineWidth = 2
            layer.lineDashPattern = nil
            layer.shadowColor = accent.cgColor
            layer.shadowRadius = 6
            layer.shadowOpacity = 0.35
            layer.shadowOffset = .zero
        }

        if let bridge = paths.bridge {
            let layer = layerPool.rectLayer()
            layer.path = bridge.cgPath
            layer.fillColor = UIColor.black.withAlphaComponent(0.9).cgColor
            layer.strokeColor = accent.withAlphaComponent(0.8).cgColor
            layer.lineWidth = 1.5
            layer.shadowOpacity = 0
        }

        for path in paths.temples {
            let layer = layerPool.boneLayer()
            layer.path = path.cgPath
            layer.strokeColor = UIColor.black.withAlphaComponent(0.85).cgColor
            layer.fillColor = nil
            layer.lineWidth = 3
            layer.lineCap = .round
            layer.shadowOpacity = 0
        }

        for lens in paths.lenses {
            let highlight = layerPool.boneLayer()
            let bounds = lens.bounds
            let highlightRect = CGRect(
                x: bounds.minX + bounds.width * 0.12,
                y: bounds.minY + bounds.height * 0.14,
                width: bounds.width * 0.55,
                height: max(2, bounds.height * 0.12)
            )
            highlight.path = UIBezierPath(roundedRect: highlightRect, cornerRadius: highlightRect.height / 2).cgPath
            highlight.strokeColor = UIColor.white.withAlphaComponent(0.35).cgColor
            highlight.fillColor = nil
            highlight.lineWidth = 1.2
            highlight.shadowOpacity = 0
        }
    }

    // MARK: - Body arrow effects (neck / shoulders → root)

    private func drawBodyArrowEffects(_ snapshot: VisionLabFrameSnapshot) {
        let effect = VisionLabPreferences.bodyEffect
        guard effect != .none else { return }

        for pose in snapshot.bodyPoses {
            let spineMotion = pose.personIndex == 0 ? snapshot.motion.spineMotion : .neutral
            let arrowPaths = VisionLabBodyEffectGeometry.bodyArrowPaths(
                from: pose,
                motion: spineMotion,
                videoSize: snapshot.imageSize,
                viewSize: bounds.size,
                metadata: metadata,
                minConfidence: VisionLabPreferences.detectionConfidence
            )
            guard !arrowPaths.isEmpty else { continue }

            let accent = style.personColor(index: pose.personIndex)
            let secondary = style.faceColor(personIndex: pose.personIndex)
            let pulse = CGFloat(beatPulse)

            for (pathIndex, spinePath) in arrowPaths.enumerated() {
                let phaseOffset = CGFloat(pathIndex) / max(1, CGFloat(arrowPaths.count))

                switch effect {
                case .none:
                    break
                case .showcaseAll:
                    drawNeonStream(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 0.85, phaseOffset: phaseOffset)
                    drawChevronRain(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 1, phaseOffset: phaseOffset)
                    drawTripleBeam(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 0.9, phaseOffset: phaseOffset)
                    drawPlasmaRings(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 1, phaseOffset: phaseOffset)
                    drawSparkCascade(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 1, phaseOffset: phaseOffset)
                case .neonStream:
                    drawNeonStream(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 1, phaseOffset: phaseOffset)
                case .chevronRain:
                    drawChevronRain(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 1, phaseOffset: phaseOffset)
                case .tripleBeam:
                    drawTripleBeam(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 1, phaseOffset: phaseOffset)
                case .plasmaRings:
                    drawPlasmaRings(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 1, phaseOffset: phaseOffset)
                case .sparkCascade:
                    drawSparkCascade(spinePath: spinePath, accent: accent, secondary: secondary, pulse: pulse, intensity: 1, phaseOffset: phaseOffset)
                }
            }
        }
    }

    private func drawRootRingEffects(_ snapshot: VisionLabFrameSnapshot) {
        for pose in snapshot.bodyPoses {
            let accent = style.personColor(index: pose.personIndex)
            let secondary = style.faceColor(personIndex: pose.personIndex)
            drawRootEyeRings(for: pose, snapshot: snapshot, accent: accent, secondary: secondary)
        }
    }

    private func drawRootEyeRings(
        for pose: VisionLabBodyPose,
        snapshot: VisionLabFrameSnapshot,
        accent: UIColor,
        secondary: UIColor
    ) {
        guard let layout = VisionLabBodyEffectGeometry.rootRingLayout(
            from: pose,
            videoSize: snapshot.imageSize,
            viewSize: bounds.size,
            metadata: metadata,
            minConfidence: VisionLabPreferences.detectionConfidence
        ) else { return }

        drawPulsingEyeRings(
            center: layout.center,
            radius: layout.radius * CGFloat(VisionLabPreferences.rootRingSizeScale),
            primaryColor: accent,
            secondaryColor: secondary,
            phaseOffset: 0.08,
            intensity: 1,
            phaseSpeed: CGFloat(VisionLabPreferences.rootRingPulseSpeed)
        )
    }

    private func drawNeonStream(
        spinePath: VisionLabBodySpinePath,
        accent: UIColor,
        secondary: UIColor,
        pulse: CGFloat,
        intensity: CGFloat,
        phaseOffset: CGFloat = 0
    ) {
        let phase = (effectPhase + phaseOffset).truncatingRemainder(dividingBy: 1) * .pi * 2
        let basePath = VisionLabBodyEffectGeometry.curvePath(for: spinePath).cgPath

        let glow = layerPool.boneLayer()
        glow.path = basePath
        glow.fillColor = nil
        glow.strokeColor = accent.withAlphaComponent(0.18 * intensity).cgColor
        glow.lineWidth = 10 + pulse * 3
        glow.lineCap = .round
        applyGlow(to: glow, color: accent, scale: 1.2)

        let core = layerPool.boneLayer()
        core.path = basePath
        core.fillColor = nil
        core.strokeColor = secondary.withAlphaComponent(0.35 * intensity).cgColor
        core.lineWidth = 2.2
        core.lineCap = .round

        let stream = layerPool.boneLayer()
        stream.path = basePath
        stream.fillColor = nil
        stream.strokeColor = accent.withAlphaComponent(0.95 * intensity).cgColor
        stream.lineWidth = 3 + pulse * 1.2
        stream.lineCap = .round
        stream.lineDashPattern = [NSNumber(value: 10), NSNumber(value: 6)]
        stream.lineDashPhase = phase * 22
        applyGlow(to: stream, color: accent, scale: 0.9)

        let tipT = ((effectPhase + phaseOffset) * 0.85 + 0.08).truncatingRemainder(dividingBy: 1)
        let tip = spinePath.point(at: tipT)
        let head = layerPool.rectLayer()
        head.path = VisionLabBodyEffectGeometry.arrowheadPath(
            tip: tip,
            angle: spinePath.tangentAngle(at: tipT),
            size: 14 + pulse * 4
        ).cgPath
        head.fillColor = nil
        head.strokeColor = UIColor.white.withAlphaComponent(0.95 * intensity).cgColor
        head.lineWidth = 2.5
        head.lineJoin = .round
        head.lineCap = .round
        applyGlow(to: head, color: accent, scale: 1)
    }

    private func drawChevronRain(
        spinePath: VisionLabBodySpinePath,
        accent: UIColor,
        secondary: UIColor,
        pulse: CGFloat,
        intensity: CGFloat,
        phaseOffset: CGFloat = 0
    ) {
        let phase = (effectPhase + phaseOffset).truncatingRemainder(dividingBy: 1)
        let count = max(14, min(20, Int(spinePath.length / 7)))
        let sizeBase = min(20, max(10, spinePath.length * 0.08))

        for index in 0..<count {
            let travel = (CGFloat(index) / CGFloat(count) + phase).truncatingRemainder(dividingBy: 1)
            let tangent = spinePath.tangentAngle(at: travel)
            let center = spinePath.point(at: travel)
            let wave = sin((phase + CGFloat(index) * 0.17) * .pi * 2) * 3
            let offsetCenter = CGPoint(
                x: center.x + cos(tangent + .pi / 2) * wave,
                y: center.y + sin(tangent + .pi / 2) * wave
            )
            let size = sizeBase * (0.75 + 0.35 * (1 - travel))
            let alpha = (0.25 + 0.75 * (1 - travel)) * intensity
            let color = index.isMultiple(of: 2) ? accent : secondary

            let layer = layerPool.boneLayer()
            layer.path = VisionLabBodyEffectGeometry.chevronPath(
                center: offsetCenter,
                angle: tangent,
                size: size + pulse * 2
            ).cgPath
            layer.fillColor = nil
            layer.strokeColor = color.withAlphaComponent(alpha).cgColor
            layer.lineWidth = 2 + pulse * 0.8
            layer.lineJoin = .round
            layer.lineCap = .round
            if index % 3 == 0 {
                applyGlow(to: layer, color: color.withAlphaComponent(alpha), scale: 0.75)
            } else {
                layer.shadowOpacity = 0
            }
        }
    }

    private func drawTripleBeam(
        spinePath: VisionLabBodySpinePath,
        accent: UIColor,
        secondary: UIColor,
        pulse: CGFloat,
        intensity: CGFloat,
        phaseOffset: CGFloat = 0
    ) {
        let phase = (effectPhase + phaseOffset).truncatingRemainder(dividingBy: 1) * .pi * 2
        let spread = min(18, spinePath.length * 0.12)
        let lanes: [(offset: CGFloat, color: UIColor, width: CGFloat, dash: [CGFloat])] = [
            (-spread, accent, 2.2, [10, 8]),
            (0, UIColor.white, 3.2, [16, 6]),
            (spread, secondary, 2.2, [8, 10]),
        ]

        for (laneIndex, lane) in lanes.enumerated() {
            let lanePath = spinePath.offset(perpendicular: lane.offset)
            let path = VisionLabBodyEffectGeometry.curvePath(for: lanePath).cgPath
            let layer = layerPool.boneLayer()
            layer.path = path
            layer.fillColor = nil
            layer.strokeColor = lane.color.withAlphaComponent((0.55 + pulse * 0.25) * intensity).cgColor
            layer.lineWidth = lane.width + pulse * 0.6
            layer.lineCap = .round
            layer.lineDashPattern = lane.dash.map { NSNumber(value: $0) }
            layer.lineDashPhase = phase * (14 + CGFloat(laneIndex) * 4)
            applyGlow(to: layer, color: lane.color, scale: laneIndex == 1 ? 1 : 0.65)

            let headT = (effectPhase + phaseOffset + CGFloat(laneIndex) * 0.08).truncatingRemainder(dividingBy: 1)
            let tip = lanePath.point(at: headT)
            let head = layerPool.boneLayer()
            head.path = VisionLabBodyEffectGeometry.chevronPath(
                center: tip,
                angle: lanePath.tangentAngle(at: headT),
                size: 10 + pulse * 2
            ).cgPath
            head.strokeColor = lane.color.withAlphaComponent(0.9 * intensity).cgColor
            head.fillColor = nil
            head.lineWidth = 1.8
            head.lineJoin = .round
        }
    }

    private func drawPlasmaRings(
        spinePath: VisionLabBodySpinePath,
        accent: UIColor,
        secondary: UIColor,
        pulse: CGFloat,
        intensity: CGFloat,
        phaseOffset: CGFloat = 0
    ) {
        let phase = (effectPhase + phaseOffset).truncatingRemainder(dividingBy: 1) * .pi * 2
        let ringCount = 5

        for index in 0..<ringCount {
            let baseT = CGFloat(index + 1) / CGFloat(ringCount + 1)
            let wobble = sin(phase + CGFloat(index) * 0.8) * 0.04
            let center = spinePath.point(at: min(1, baseT + wobble))
            let radius = (10 + CGFloat(index) * 3) * (0.85 + 0.15 * sin(phase * 1.3 + CGFloat(index)))
            let color = index.isMultiple(of: 2) ? accent : secondary
            let alpha = (0.35 + 0.45 * (1 - baseT)) * intensity

            let ring = layerPool.boneLayer()
            ring.path = VisionLabBodyEffectGeometry.ringPath(center: center, radius: radius).cgPath
            ring.fillColor = nil
            ring.strokeColor = color.withAlphaComponent(alpha).cgColor
            ring.lineWidth = 2 + pulse * 0.6
            ring.lineDashPattern = [NSNumber(value: 5), NSNumber(value: 4)]
            ring.lineDashPhase = phase * 6 + CGFloat(index) * 3
            applyGlow(to: ring, color: color.withAlphaComponent(alpha), scale: 0.7)
        }

        let spine = layerPool.boneLayer()
        spine.path = VisionLabBodyEffectGeometry.curvePath(for: spinePath).cgPath
        spine.fillColor = nil
        spine.strokeColor = UIColor.white.withAlphaComponent(0.22 * intensity).cgColor
        spine.lineWidth = 1.5
        spine.lineDashPattern = [NSNumber(value: 2), NSNumber(value: 5)]
        spine.lineDashPhase = -phase * 10
    }

    private func drawSparkCascade(
        spinePath: VisionLabBodySpinePath,
        accent: UIColor,
        secondary: UIColor,
        pulse: CGFloat,
        intensity: CGFloat,
        phaseOffset: CGFloat = 0
    ) {
        let phase = (effectPhase + phaseOffset).truncatingRemainder(dividingBy: 1)
        let sparkCount = max(16, min(22, Int(spinePath.length / 6)))
        for index in 0..<sparkCount {
            let travel = (phase + CGFloat(index) / CGFloat(sparkCount)).truncatingRemainder(dividingBy: 1)
            let center = spinePath.point(at: travel)
            let twinkle = 0.4 + 0.6 * (0.5 + 0.5 * sin((phase + CGFloat(index) * 0.11) * .pi * 2))
            let radius = (2 + CGFloat(index % 3)) * (0.8 + pulse * 0.4)
            let color = index.isMultiple(of: 2) ? accent : secondary

            let dot = layerPool.jointLayer()
            dot.path = VisionLabBodyEffectGeometry.ringPath(center: center, radius: radius).cgPath
            dot.fillColor = color.withAlphaComponent(twinkle * 0.85 * intensity).cgColor
            dot.strokeColor = UIColor.white.withAlphaComponent(twinkle * 0.35 * intensity).cgColor
            dot.lineWidth = 0.8
            applyGlow(to: dot, color: color, scale: 0.45)
        }

        let cometT = (phase * 0.9 + 0.05).truncatingRemainder(dividingBy: 1)
        let comet = spinePath.point(at: cometT)
        for trailIndex in 0..<4 {
            let t = max(0, cometT - CGFloat(trailIndex) * 0.04)
            let point = spinePath.point(at: t)
            let alpha = (0.7 - CGFloat(trailIndex) * 0.15) * intensity
            let tail = layerPool.boneLayer()
            tail.path = VisionLabBodyEffectGeometry.ringPath(
                center: point,
                radius: 5 - CGFloat(trailIndex) * 0.8
            ).cgPath
            tail.fillColor = accent.withAlphaComponent(alpha * 0.35).cgColor
            tail.strokeColor = nil
        }

        let cometHead = layerPool.rectLayer()
        cometHead.path = VisionLabBodyEffectGeometry.arrowheadPath(
            tip: comet,
            angle: spinePath.tangentAngle(at: cometT),
            size: 18 + pulse * 5
        ).cgPath
        cometHead.fillColor = accent.withAlphaComponent(0.25 * intensity).cgColor
        cometHead.strokeColor = UIColor.white.withAlphaComponent(0.95 * intensity).cgColor
        cometHead.lineWidth = 2.8
        cometHead.lineJoin = .round
        applyGlow(to: cometHead, color: accent, scale: 1.1)
    }

    private func drawTrails(_ snapshot: VisionLabFrameSnapshot) {
        for trail in snapshot.motion.trails {
            let color = style.personColor(index: trail.personIndex)
            let viewPoints = trail.points.map { mapPoint($0.point, snapshot: snapshot) }
            guard viewPoints.count >= 2 else { continue }

            for index in 1..<viewPoints.count {
                let alpha = CGFloat(index) / CGFloat(viewPoints.count)
                configureBone(
                    layerPool.boneLayer(),
                    from: viewPoints[index - 1],
                    to: viewPoints[index],
                    color: color.withAlphaComponent(0.15 + alpha * 0.75),
                    width: style.trailWidth
                )
            }
        }
    }

    private func drawEnergyBar(_ energy: Float) {
        energyBackground.isHidden = false
        let width = energyBackground.bounds.width * CGFloat(min(1, max(0, energy)))
        energyFill.frame = CGRect(x: 0, y: 0, width: width, height: energyBackground.bounds.height)
    }

    // MARK: - Mapping

    private func mappedJoint(
        _ pose: VisionLabBodyPose,
        name: VNHumanBodyPoseObservation.JointName,
        snapshot: VisionLabFrameSnapshot
    ) -> CGPoint? {
        guard let joint = pose.joints[name],
              joint.confidence >= VisionLabPreferences.detectionConfidence else { return nil }
        return mapPoint(joint.point, snapshot: snapshot)
    }

    private func mapPoint(_ normalized: CGPoint, snapshot: VisionLabFrameSnapshot) -> CGPoint {
        VisionLabCoordinateMapper.viewPoint(
            normalized: normalized,
            videoSize: snapshot.imageSize,
            viewSize: bounds.size,
            metadata: metadata
        )
    }

    // MARK: - Layer configuration

    private func configureBone(
        _ layer: CAShapeLayer,
        from: CGPoint,
        to: CGPoint,
        color: UIColor,
        width: CGFloat
    ) {
        let path = UIBezierPath()
        path.move(to: from)
        path.addLine(to: to)
        layer.path = path.cgPath
        layer.strokeColor = color.cgColor
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = .round
        applyGlow(to: layer, color: color)
        if style.usesGradientBones {
            layer.strokeColor = gradientBoneColors().first
        }
    }

    private func configureJoint(
        _ layer: CAShapeLayer,
        at point: CGPoint,
        color: UIColor,
        radius: CGFloat? = nil
    ) {
        let r = radius ?? style.jointRadius
        layer.path = UIBezierPath(
            arcCenter: point,
            radius: r,
            startAngle: 0,
            endAngle: .pi * 2,
            clockwise: true
        ).cgPath
        layer.fillColor = color.cgColor
        layer.strokeColor = nil
        applyGlow(to: layer, color: color, scale: 0.6)
    }

    private func configurePolyline(
        _ layer: CAShapeLayer,
        points: [CGPoint],
        color: UIColor,
        closed: Bool
    ) {
        let path = UIBezierPath()
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        if closed { path.close() }
        layer.path = path.cgPath
        layer.strokeColor = color.cgColor
        layer.fillColor = UIColor.clear.cgColor
        layer.lineWidth = max(1, style.boneWidth * 0.8)
        layer.lineJoin = .round
        layer.shadowOpacity = 0
    }

    private func configureDashedRect(_ layer: CAShapeLayer, rect: CGRect, color: UIColor) {
        layer.path = UIBezierPath(rect: rect).cgPath
        layer.strokeColor = color.withAlphaComponent(0.85).cgColor
        layer.fillColor = color.withAlphaComponent(0.08).cgColor
        layer.lineWidth = 1.5
        layer.lineDashPattern = [6, 4]
        layer.shadowOpacity = 0
    }

    private func configureLabel(_ textLayer: CATextLayer, text: String, at point: CGPoint, color: UIColor) {
        textLayer.string = text
        textLayer.font = style.labelFont
        textLayer.fontSize = style.labelFont.pointSize
        textLayer.foregroundColor = UIColor.white.cgColor
        textLayer.backgroundColor = color.withAlphaComponent(0.55).cgColor
        textLayer.cornerRadius = 4
        textLayer.alignmentMode = .center
        textLayer.contentsScale = UIScreen.main.scale
        let size = (text as NSString).size(withAttributes: [.font: style.labelFont])
        textLayer.frame = CGRect(x: point.x, y: point.y, width: size.width + 8, height: size.height + 4)
    }

    private func applyGlow(to layer: CAShapeLayer, color: UIColor, scale: CGFloat = 1) {
        if style.glowRadius > 0 {
            layer.shadowColor = color.cgColor
            layer.shadowRadius = style.glowRadius * scale
            layer.shadowOpacity = style.glowOpacity
            layer.shadowOffset = .zero
        } else {
            layer.shadowOpacity = 0
        }
    }

    private func gradientBoneColors() -> [CGColor] {
        [
            UIColor.systemTeal.withAlphaComponent(0.85).cgColor,
            UIColor.systemPink.withAlphaComponent(0.85).cgColor,
        ]
    }
}
