import CoreGraphics
import UIKit

enum ContentSafetyHighlightGeometry {
    struct DisplayCircle {
        let center: CGPoint
        let radius: CGFloat

        var bounds: CGRect {
            CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
        }

        init(center: CGPoint, radius: CGFloat) {
            self.center = center
            self.radius = radius
        }
    }

    struct LayerSpec {
        let path: CGPath
        let lineWidth: CGFloat
        let strokeColor: UIColor
        let fillColor: UIColor?
        let dashPattern: [CGFloat]?
        let dashPhase: CGFloat
        let glow: Bool
        let glowScale: CGFloat
        let glowIntensity: CGFloat

        init(
            path: CGPath,
            lineWidth: CGFloat,
            strokeColor: UIColor,
            fillColor: UIColor? = nil,
            dashPattern: [CGFloat]? = nil,
            dashPhase: CGFloat = 0,
            glow: Bool = false,
            glowScale: CGFloat = 0.85,
            glowIntensity: CGFloat = 1
        ) {
            self.path = path
            self.lineWidth = lineWidth
            self.strokeColor = strokeColor
            self.fillColor = fillColor
            self.dashPattern = dashPattern
            self.dashPhase = dashPhase
            self.glow = glow
            self.glowScale = glowScale
            self.glowIntensity = glowIntensity
        }
    }

    enum HighlightLayerSpec {
        case shape(LayerSpec)
        case radialHalo(center: CGPoint, radius: CGFloat, colors: [UIColor])
    }

    static func displayCircle(from viewRect: CGRect, scale: CGFloat) -> DisplayCircle {
        let baseRadius = max(viewRect.width, viewRect.height) * 0.55
        let radius = max(12, min(baseRadius * scale, max(viewRect.width, viewRect.height) * 0.85))
        return DisplayCircle(
            center: CGPoint(x: viewRect.midX, y: viewRect.midY),
            radius: radius
        )
    }

    static func layerSpecs(
        for style: ContentSafetyHighlightStyle,
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondaryColor: UIColor,
        accentColor: UIColor,
        phase: CGFloat,
        phaseOffset: CGFloat,
        confidence: Float
    ) -> [HighlightLayerSpec] {
        let t = (phase + phaseOffset).truncatingRemainder(dividingBy: 1)
        let pulse = 0.5 + 0.5 * sin(t * .pi * 2)
        let breathe = 0.62 + 0.38 * sin((t * 1.35 + 0.15) * .pi * 2)
        let intensity = 0.55 + 0.45 * CGFloat(confidence)

        var specs: [HighlightLayerSpec] = luminousBase(
            center: center,
            radius: radius,
            color: color,
            secondary: secondaryColor,
            pulse: pulse,
            intensity: intensity
        )

        switch style {
        case .none:
            return []
        case .eyeRings:
            specs.append(contentsOf: eyeRingSpecs(
                center: center,
                radius: radius,
                color: color,
                secondary: secondaryColor,
                accent: accentColor,
                t: t,
                pulse: pulse,
                intensity: intensity
            ))
        case .auroraGlow:
            specs.append(contentsOf: auroraGlowSpecs(
                center: center,
                radius: radius,
                color: color,
                secondary: secondaryColor,
                accent: accentColor,
                pulse: pulse,
                intensity: intensity
            ))
        case .glassCard:
            specs.append(contentsOf: glassCardSpecs(
                center: center,
                radius: radius,
                color: color,
                secondary: secondaryColor,
                pulse: pulse,
                intensity: intensity
            ))
        case .flowRibbon:
            specs.append(contentsOf: flowRibbonSpecs(
                center: center,
                radius: radius,
                color: color,
                secondary: secondaryColor,
                accent: accentColor,
                intensity: intensity
            ))
        case .haloBloom:
            specs.append(contentsOf: haloBloomSpecs(
                center: center,
                radius: radius,
                color: color,
                secondary: secondaryColor,
                breathe: breathe,
                pulse: pulse,
                intensity: intensity
            ))
        case .prismBracket:
            specs.append(contentsOf: prismBracketSpecs(
                center: center,
                radius: radius,
                color: color,
                secondary: secondaryColor,
                accent: accentColor,
                pulse: pulse,
                intensity: intensity
            ))
        case .orbitPulse:
            specs.append(contentsOf: orbitPulseSpecs(
                center: center,
                radius: radius,
                color: color,
                secondary: secondaryColor,
                accent: accentColor,
                pulse: pulse,
                intensity: intensity
            ))
        case .starAnchor:
            specs.append(contentsOf: starAnchorSpecs(
                center: center,
                radius: radius,
                color: color,
                secondary: secondaryColor,
                accent: accentColor,
                pulse: pulse,
                intensity: intensity
            ))
        }

        return specs
    }

    // MARK: - Shared Luminous Stack

    private static func luminousBase(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        pulse: CGFloat,
        intensity: CGFloat
    ) -> [HighlightLayerSpec] {
        [
            .radialHalo(
                center: center,
                radius: radius + 14 + 4 * pulse,
                colors: [
                    color.withAlphaComponent(0.34 * intensity),
                    secondary.withAlphaComponent(0.12 * intensity),
                    UIColor.clear,
                ]
            ),
            ringStroke(
                center: center,
                radius: radius + 1.5,
                lineWidth: 2.2,
                color: color.withAlphaComponent(0.72 * intensity),
                glowScale: 0.75,
                glowIntensity: intensity * 0.85
            ),
        ]
    }

    // MARK: - Eye Rings

    private static func eyeRingSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        accent: UIColor,
        t: CGFloat,
        pulse: CGFloat,
        intensity: CGFloat
    ) -> [HighlightLayerSpec] {
        var specs: [HighlightLayerSpec] = []
        let phase = t * .pi * 2

        for ring in 0..<4 {
            let wobble = sin(phase * (1.1 + CGFloat(ring) * 0.23) + CGFloat(ring) * 0.9)
            let ringRadius = radius * (1 + 0.08 * wobble) * (1 + CGFloat(ring) * 0.14)
            let ringColor = [color, secondary, accent, color][ring % 4]
            let alpha = (0.42 + 0.48 * (0.5 + 0.5 * sin(phase * 1.35 + CGFloat(ring)))) * intensity

            specs.append(
                ringStroke(
                    center: center,
                    radius: ringRadius,
                    lineWidth: 2.2 + CGFloat(ring) * 0.55,
                    color: ringColor.withAlphaComponent(alpha),
                    dashPattern: [CGFloat(8 + ring * 2), CGFloat(5 + ring)],
                    glowScale: 1 + CGFloat(ring) * 0.08,
                    glowIntensity: intensity
                )
            )
        }

        return specs
    }

    // MARK: - Aurora Glow

    private static func auroraGlowSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        accent: UIColor,
        pulse: CGFloat,
        intensity: CGFloat
    ) -> [HighlightLayerSpec] {
        [
            .radialHalo(
                center: center,
                radius: radius + 10 + 3 * pulse,
                colors: [
                    accent.withAlphaComponent(0.22 * intensity),
                    secondary.withAlphaComponent(0.1 * intensity),
                    UIColor.clear,
                ]
            ),
            ringStroke(
                center: center,
                radius: radius,
                lineWidth: 3.2,
                color: color.withAlphaComponent(0.88 * intensity),
                glowScale: 0.9,
                glowIntensity: intensity
            ),
            ringStroke(
                center: center,
                radius: radius + 6,
                lineWidth: 5,
                color: secondary.withAlphaComponent(0.16 + 0.14 * pulse),
                glowScale: 1.2,
                glowIntensity: intensity
            ),
            ringStroke(
                center: center,
                radius: radius - 2,
                lineWidth: 1.4,
                color: accent.withAlphaComponent(0.55 + 0.25 * pulse),
                dashPattern: [10, 7, 2, 7],
                glowScale: 0.85,
                glowIntensity: intensity * 0.9
            ),
        ]
    }

    // MARK: - Glass Card

    private static func glassCardSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        pulse: CGFloat,
        intensity: CGFloat
    ) -> [HighlightLayerSpec] {
        let body = circlePath(center: center, radius: radius)
        return [
            .radialHalo(
                center: center,
                radius: radius + 2,
                colors: [
                    UIColor.white.withAlphaComponent(0.14 * intensity),
                    color.withAlphaComponent(0.08 * intensity),
                    UIColor.clear,
                ]
            ),
            .shape(
                LayerSpec(
                    path: body,
                    lineWidth: 0,
                    strokeColor: .clear,
                    fillColor: UIColor.black.withAlphaComponent(0.32 + 0.08 * pulse),
                    glow: false
                )
            ),
            ringStroke(
                center: center,
                radius: radius,
                lineWidth: 2.6,
                color: color.withAlphaComponent(0.82 * intensity),
                glowScale: 0.8,
                glowIntensity: intensity
            ),
            .shape(
                LayerSpec(
                    path: topArcPath(center: center, radius: radius - 2),
                    lineWidth: 1.8,
                    strokeColor: secondary.withAlphaComponent(0.55 + 0.15 * pulse),
                    glow: true,
                    glowScale: 0.65,
                    glowIntensity: intensity * 0.85
                )
            ),
            ringStroke(
                center: center,
                radius: max(4, radius - 6),
                lineWidth: 0.9,
                color: secondary.withAlphaComponent(0.45),
                glow: false
            ),
        ]
    }

    // MARK: - Flow Ribbon

    private static func flowRibbonSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        accent: UIColor,
        intensity: CGFloat
    ) -> [HighlightLayerSpec] {
        [
            ringStroke(
                center: center,
                radius: radius + 2,
                lineWidth: 3.2,
                color: accent.withAlphaComponent(0.75 * intensity),
                glowScale: 0.85,
                glowIntensity: intensity
            ),
            ringStroke(
                center: center,
                radius: radius - 1,
                lineWidth: 4.5,
                color: color.withAlphaComponent(0.18 * intensity),
                glowScale: 1.05,
                glowIntensity: intensity
            ),
            ringStroke(
                center: center,
                radius: radius - 1,
                lineWidth: 2.2,
                color: secondary.withAlphaComponent(0.78),
                dashPattern: [22, 14],
                glowScale: 0.85,
                glowIntensity: intensity
            ),
        ]
    }

    // MARK: - Halo Bloom

    private static func haloBloomSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        breathe: CGFloat,
        pulse: CGFloat,
        intensity: CGFloat
    ) -> [HighlightLayerSpec] {
        [
            .radialHalo(
                center: center,
                radius: radius + 12 * breathe,
                colors: [
                    color.withAlphaComponent(0.28 * intensity),
                    secondary.withAlphaComponent(0.1 * intensity),
                    UIColor.clear,
                ]
            ),
            ringStroke(
                center: center,
                radius: radius + 7 * breathe,
                lineWidth: 10,
                color: color.withAlphaComponent(0.1 + 0.09 * pulse),
                glowScale: 1.35,
                glowIntensity: intensity
            ),
            ringStroke(
                center: center,
                radius: radius,
                lineWidth: 2.4,
                color: color.withAlphaComponent(0.82 * intensity),
                glowScale: 0.75,
                glowIntensity: intensity
            ),
            ringStroke(
                center: center,
                radius: max(4, radius - 4),
                lineWidth: 1,
                color: secondary.withAlphaComponent(0.42),
                glowScale: 0.55,
                glowIntensity: intensity * 0.85
            ),
        ]
    }

    // MARK: - Prism Bracket

    private static func prismBracketSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        accent: UIColor,
        pulse: CGFloat,
        intensity: CGFloat
    ) -> [HighlightLayerSpec] {
        let span = CGFloat.pi / 2.8
        return [
            ringStroke(
                center: center,
                radius: radius + 3,
                lineWidth: 1.6,
                color: accent.withAlphaComponent(0.35 + 0.15 * pulse),
                glowScale: 0.7,
                glowIntensity: intensity * 0.8
            ),
            .shape(
                LayerSpec(
                    path: cardinalArcsPath(center: center, radius: radius + 2, span: span),
                    lineWidth: 4,
                    strokeColor: secondary.withAlphaComponent(0.38 + 0.22 * pulse),
                    glow: true,
                    glowScale: 1.1,
                    glowIntensity: intensity
                )
            ),
            .shape(
                LayerSpec(
                    path: cardinalArcsPath(center: center, radius: radius, span: span * 0.92),
                    lineWidth: 2.4,
                    strokeColor: color.withAlphaComponent(0.96),
                    glow: true,
                    glowScale: 0.85,
                    glowIntensity: intensity
                )
            ),
            .shape(
                LayerSpec(
                    path: cardinalGemPath(center: center, radius: radius, gemRadius: 5 + pulse * 1.5),
                    lineWidth: 1.4,
                    strokeColor: accent.withAlphaComponent(0.75),
                    fillColor: accent.withAlphaComponent(0.75 + 0.15 * pulse),
                    glow: true,
                    glowScale: 0.95,
                    glowIntensity: intensity
                )
            ),
        ]
    }

    // MARK: - Orbit Pulse

    private static func orbitPulseSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        accent: UIColor,
        pulse: CGFloat,
        intensity: CGFloat
    ) -> [HighlightLayerSpec] {
        let orbitRadius = radius + 10 + 4 * pulse
        return [
            ringStroke(
                center: center,
                radius: orbitRadius,
                lineWidth: 1.8,
                color: secondary.withAlphaComponent(0.55),
                dashPattern: [16, 22, 4, 22],
                glowScale: 0.85,
                glowIntensity: intensity
            ),
            ringStroke(
                center: center,
                radius: radius,
                lineWidth: 2,
                color: color.withAlphaComponent(0.9),
                glowScale: 0.75,
                glowIntensity: intensity
            ),
            ringStroke(
                center: center,
                radius: orbitRadius - 4,
                lineWidth: 1.2,
                color: accent.withAlphaComponent(0.45 + 0.2 * pulse),
                glowScale: 0.6,
                glowIntensity: intensity * 0.85
            ),
        ]
    }

    // MARK: - Star Anchor

    private static func starAnchorSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        accent: UIColor,
        pulse: CGFloat,
        intensity: CGFloat
    ) -> [HighlightLayerSpec] {
        [
            .radialHalo(
                center: center,
                radius: radius + 6,
                colors: [
                    accent.withAlphaComponent(0.2 * intensity),
                    color.withAlphaComponent(0.06 * intensity),
                    UIColor.clear,
                ]
            ),
            ringStroke(
                center: center,
                radius: radius,
                lineWidth: 2.2,
                color: color.withAlphaComponent(0.82 * intensity),
                glowScale: 0.75,
                glowIntensity: intensity
            ),
            ringStroke(
                center: center,
                radius: max(4, radius - 6),
                lineWidth: 1.2,
                color: secondary.withAlphaComponent(0.48),
                glow: false
            ),
            .shape(
                LayerSpec(
                    path: cardinalGemPath(center: center, radius: radius, gemRadius: 5 + pulse * 1.2),
                    lineWidth: 1.6,
                    strokeColor: accent.withAlphaComponent(0.75),
                    fillColor: secondary.withAlphaComponent(0.86 + 0.1 * pulse),
                    glow: true,
                    glowScale: 0.95,
                    glowIntensity: intensity
                )
            ),
        ]
    }

    // MARK: - Helpers

    private static func ringStroke(
        center: CGPoint,
        radius: CGFloat,
        lineWidth: CGFloat,
        color: UIColor,
        dashPattern: [CGFloat]? = nil,
        glow: Bool = true,
        glowScale: CGFloat = 0.85,
        glowIntensity: CGFloat = 1
    ) -> HighlightLayerSpec {
        .shape(
            LayerSpec(
                path: circlePath(center: center, radius: radius),
                lineWidth: lineWidth,
                strokeColor: color,
                dashPattern: dashPattern,
                dashPhase: 0,
                glow: glow,
                glowScale: glowScale,
                glowIntensity: glowIntensity
            )
        )
    }

    // MARK: - Paths

    private static func circlePath(center: CGPoint, radius: CGFloat) -> CGPath {
        UIBezierPath(
            arcCenter: center,
            radius: max(1, radius),
            startAngle: 0,
            endAngle: .pi * 2,
            clockwise: true
        ).cgPath
    }

    private static func topArcPath(center: CGPoint, radius: CGFloat) -> CGPath {
        UIBezierPath(
            arcCenter: center,
            radius: max(1, radius),
            startAngle: -.pi * 5 / 6,
            endAngle: -.pi / 6,
            clockwise: true
        ).cgPath
    }

    private static func cardinalArcsPath(center: CGPoint, radius: CGFloat, span: CGFloat) -> CGPath {
        let path = UIBezierPath()
        let angles: [CGFloat] = [-.pi / 2, 0, .pi / 2, .pi]
        for angle in angles {
            path.addArc(
                withCenter: center,
                radius: max(1, radius),
                startAngle: angle - span / 2,
                endAngle: angle + span / 2,
                clockwise: true
            )
        }
        return path.cgPath
    }

    private static func cardinalGemPath(center: CGPoint, radius: CGFloat, gemRadius: CGFloat) -> CGPath {
        let path = UIBezierPath()
        let angles: [CGFloat] = [-.pi / 2, 0, .pi / 2, .pi]
        for angle in angles {
            let point = CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            path.move(to: CGPoint(x: point.x, y: point.y - gemRadius))
            path.addLine(to: CGPoint(x: point.x + gemRadius * 0.78, y: point.y))
            path.addLine(to: CGPoint(x: point.x, y: point.y + gemRadius))
            path.addLine(to: CGPoint(x: point.x - gemRadius * 0.78, y: point.y))
            path.close()
        }
        return path.cgPath
    }
}
