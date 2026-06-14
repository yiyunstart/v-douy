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

        init(
            path: CGPath,
            lineWidth: CGFloat,
            strokeColor: UIColor,
            fillColor: UIColor? = nil,
            dashPattern: [CGFloat]? = nil,
            dashPhase: CGFloat = 0,
            glow: Bool = false,
            glowScale: CGFloat = 0.85
        ) {
            self.path = path
            self.lineWidth = lineWidth
            self.strokeColor = strokeColor
            self.fillColor = fillColor
            self.dashPattern = dashPattern
            self.dashPhase = dashPhase
            self.glow = glow
            self.glowScale = glowScale
        }
    }

    static func displayCircle(from viewRect: CGRect, scale: CGFloat) -> DisplayCircle {
        let baseRadius = max(viewRect.width, viewRect.height) * 0.55
        let radius = max(12, baseRadius * scale)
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
        phase: CGFloat,
        phaseOffset: CGFloat
    ) -> [LayerSpec] {
        let t = (phase + phaseOffset).truncatingRemainder(dividingBy: 1)
        let pulse = 0.5 + 0.5 * sin(t * .pi * 2)
        let breathe = 0.62 + 0.38 * sin((t * 1.35 + 0.15) * .pi * 2)

        switch style {
        case .none, .eyeRings:
            return []
        case .auroraGlow:
            return auroraGlowSpecs(center: center, radius: radius, color: color, secondary: secondaryColor, pulse: pulse, phase: t)
        case .glassCard:
            return glassCardSpecs(center: center, radius: radius, color: color, pulse: pulse)
        case .flowRibbon:
            return flowRibbonSpecs(center: center, radius: radius, color: color, secondary: secondaryColor, phase: t)
        case .haloBloom:
            return haloBloomSpecs(center: center, radius: radius, color: color, breathe: breathe, pulse: pulse)
        case .prismBracket:
            return prismBracketSpecs(center: center, radius: radius, color: color, secondary: secondaryColor, pulse: pulse)
        case .orbitPulse:
            return orbitPulseSpecs(center: center, radius: radius, color: color, secondary: secondaryColor, phase: t, pulse: pulse)
        case .starAnchor:
            return starAnchorSpecs(center: center, radius: radius, color: color, secondary: secondaryColor, pulse: pulse)
        }
    }

    // MARK: - Aurora Glow

    private static func auroraGlowSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        pulse: CGFloat,
        phase: CGFloat
    ) -> [LayerSpec] {
        [
            LayerSpec(
                path: circlePath(center: center, radius: radius + 5),
                lineWidth: 7,
                strokeColor: secondary.withAlphaComponent(0.14 + 0.12 * pulse),
                glow: true,
                glowScale: 1.15
            ),
            LayerSpec(
                path: circlePath(center: center, radius: radius),
                lineWidth: 2.4,
                strokeColor: color.withAlphaComponent(0.55 + 0.35 * pulse),
                dashPattern: [10, 7, 2, 7],
                dashPhase: phase * 28,
                glow: true,
                glowScale: 0.95
            ),
            LayerSpec(
                path: circlePath(center: center, radius: max(4, radius - 3)),
                lineWidth: 1,
                strokeColor: UIColor.white.withAlphaComponent(0.42 + 0.18 * pulse),
                glow: false
            ),
        ]
    }

    // MARK: - Glass Card

    private static func glassCardSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        pulse: CGFloat
    ) -> [LayerSpec] {
        let body = circlePath(center: center, radius: radius)
        return [
            LayerSpec(
                path: body,
                lineWidth: 0,
                strokeColor: .clear,
                fillColor: UIColor.black.withAlphaComponent(0.28 + 0.06 * pulse),
                glow: false
            ),
            LayerSpec(
                path: body,
                lineWidth: 2.2,
                strokeColor: color.withAlphaComponent(0.88),
                glow: true,
                glowScale: 0.75
            ),
            LayerSpec(
                path: topArcPath(center: center, radius: radius - 2),
                lineWidth: 1.2,
                strokeColor: UIColor.white.withAlphaComponent(0.55),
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
        phase: CGFloat
    ) -> [LayerSpec] {
        let path = circlePath(center: center, radius: radius - 1)
        return [
            LayerSpec(
                path: path,
                lineWidth: 4,
                strokeColor: color.withAlphaComponent(0.16),
                glow: true,
                glowScale: 1
            ),
            LayerSpec(
                path: path,
                lineWidth: 2,
                strokeColor: secondary.withAlphaComponent(0.75),
                dashPattern: [18, 12],
                dashPhase: -phase * 34,
                glow: true,
                glowScale: 0.8
            ),
            LayerSpec(
                path: path,
                lineWidth: 1,
                strokeColor: UIColor.white.withAlphaComponent(0.45),
                dashPattern: [6, 20],
                dashPhase: phase * 22,
                glow: false
            ),
        ]
    }

    // MARK: - Halo Bloom

    private static func haloBloomSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        breathe: CGFloat,
        pulse: CGFloat
    ) -> [LayerSpec] {
        [
            LayerSpec(
                path: circlePath(center: center, radius: radius + 7 * breathe),
                lineWidth: 10,
                strokeColor: color.withAlphaComponent(0.08 + 0.07 * pulse),
                glow: true,
                glowScale: 1.25
            ),
            LayerSpec(
                path: circlePath(center: center, radius: radius),
                lineWidth: 1.8,
                strokeColor: color.withAlphaComponent(0.92),
                glow: true,
                glowScale: 0.7
            ),
            LayerSpec(
                path: circlePath(center: center, radius: max(4, radius - 4)),
                lineWidth: 0.8,
                strokeColor: UIColor.white.withAlphaComponent(0.35),
                glow: false
            ),
        ]
    }

    // MARK: - Prism Bracket

    private static func prismBracketSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        pulse: CGFloat
    ) -> [LayerSpec] {
        let span = CGFloat.pi / 3.2
        return [
            LayerSpec(
                path: cardinalArcsPath(center: center, radius: radius + 1.5, span: span),
                lineWidth: 3,
                strokeColor: secondary.withAlphaComponent(0.35 + 0.2 * pulse),
                glow: true,
                glowScale: 1
            ),
            LayerSpec(
                path: cardinalArcsPath(center: center, radius: radius, span: span),
                lineWidth: 2,
                strokeColor: color.withAlphaComponent(0.95),
                glow: true,
                glowScale: 0.75
            ),
        ]
    }

    // MARK: - Orbit Pulse

    private static func orbitPulseSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        phase: CGFloat,
        pulse: CGFloat
    ) -> [LayerSpec] {
        let orbitRadius = radius + 8 + 3 * pulse
        return [
            LayerSpec(
                path: circlePath(center: center, radius: orbitRadius),
                lineWidth: 1.5,
                strokeColor: secondary.withAlphaComponent(0.55),
                dashPattern: [16, 22, 4, 22],
                dashPhase: phase * 40,
                glow: true,
                glowScale: 0.85
            ),
            LayerSpec(
                path: circlePath(center: center, radius: radius),
                lineWidth: 1.4,
                strokeColor: color.withAlphaComponent(0.85),
                glow: false
            ),
            LayerSpec(
                path: orbitMarkerPath(center: center, radius: orbitRadius, phase: phase),
                lineWidth: 2.5,
                strokeColor: UIColor.white.withAlphaComponent(0.85),
                fillColor: color.withAlphaComponent(0.95),
                glow: true,
                glowScale: 0.65
            ),
        ]
    }

    // MARK: - Star Anchor

    private static func starAnchorSpecs(
        center: CGPoint,
        radius: CGFloat,
        color: UIColor,
        secondary: UIColor,
        pulse: CGFloat
    ) -> [LayerSpec] {
        [
            LayerSpec(
                path: circlePath(center: center, radius: max(4, radius - 6)),
                lineWidth: 1,
                strokeColor: color.withAlphaComponent(0.42),
                glow: false
            ),
            LayerSpec(
                path: cardinalGemPath(center: center, radius: radius, gemRadius: 4 + pulse),
                lineWidth: 1.5,
                strokeColor: UIColor.white.withAlphaComponent(0.75),
                fillColor: secondary.withAlphaComponent(0.82 + 0.12 * pulse),
                glow: true,
                glowScale: 0.9
            ),
            LayerSpec(
                path: centerSparkPath(center: center, span: radius * 0.24),
                lineWidth: 1.2,
                strokeColor: color.withAlphaComponent(0.9),
                glow: true,
                glowScale: 0.6
            ),
        ]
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

    private static func orbitMarkerPath(center: CGPoint, radius: CGFloat, phase: CGFloat) -> CGPath {
        let angle = phase * .pi * 2 - .pi / 2
        let point = CGPoint(
            x: center.x + cos(angle) * radius,
            y: center.y + sin(angle) * radius
        )
        return UIBezierPath(
            arcCenter: point,
            radius: 3.2,
            startAngle: 0,
            endAngle: .pi * 2,
            clockwise: true
        ).cgPath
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

    private static func centerSparkPath(center: CGPoint, span: CGFloat) -> CGPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: center.x - span, y: center.y))
        path.addLine(to: CGPoint(x: center.x + span, y: center.y))
        path.move(to: CGPoint(x: center.x, y: center.y - span))
        path.addLine(to: CGPoint(x: center.x, y: center.y + span))
        return path.cgPath
    }
}
