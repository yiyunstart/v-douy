import UIKit

struct VisionLabVisualStyle {
    let jointRadius: CGFloat
    let boneWidth: CGFloat
    let glowRadius: CGFloat
    let glowOpacity: Float
    let trailWidth: CGFloat
    let labelFont: UIFont
    let hudCornerRadius: CGFloat
    let usesGradientBones: Bool

    static func resolved(theme: VisionLabVisualTheme = VisionLabPreferences.visualTheme) -> VisionLabVisualStyle {
        switch theme {
        case .neon:
            return VisionLabVisualStyle(
                jointRadius: 5,
                boneWidth: 2.2,
                glowRadius: 8,
                glowOpacity: 0.85,
                trailWidth: 2.5,
                labelFont: .monospacedSystemFont(ofSize: 9, weight: .medium),
                hudCornerRadius: 14,
                usesGradientBones: false
            )
        case .minimal:
            return VisionLabVisualStyle(
                jointRadius: 4,
                boneWidth: 1.5,
                glowRadius: 0,
                glowOpacity: 0,
                trailWidth: 1.8,
                labelFont: .systemFont(ofSize: 9, weight: .regular),
                hudCornerRadius: 10,
                usesGradientBones: false
            )
        case .cyber:
            return VisionLabVisualStyle(
                jointRadius: 5.5,
                boneWidth: 2.4,
                glowRadius: 10,
                glowOpacity: 0.9,
                trailWidth: 3,
                labelFont: .monospacedSystemFont(ofSize: 9, weight: .semibold),
                hudCornerRadius: 16,
                usesGradientBones: true
            )
        }
    }

    func personColor(index: Int) -> UIColor {
        switch index % 4 {
        case 0: return UIColor(red: 0.2, green: 0.95, blue: 0.95, alpha: 1)
        case 1: return UIColor(red: 1.0, green: 0.55, blue: 0.2, alpha: 1)
        case 2: return UIColor(red: 0.65, green: 0.45, blue: 1.0, alpha: 1)
        default: return UIColor(red: 0.35, green: 1.0, blue: 0.55, alpha: 1)
        }
    }

    func handColor(chirality: VisionLabHandChirality, personIndex: Int) -> UIColor {
        let base = personColor(index: personIndex)
        switch chirality {
        case .left: return base.withAlphaComponent(0.85)
        case .right: return base.withSaturationMultiplier(1.15)
        case .unknown: return base.withAlphaComponent(0.7)
        }
    }

    func faceColor(personIndex: Int) -> UIColor {
        personColor(index: personIndex).withAlphaComponent(0.75)
    }

    func jointColor(confidence: Float, base: UIColor) -> UIColor {
        guard VisionLabPreferences.showConfidence else { return base }
        if confidence < VisionLabPreferences.detectionConfidence {
            return base.withAlphaComponent(0.2)
        }
        let t = min(1, max(0, (confidence - 0.25) / 0.75))
        return base.withAlphaComponent(0.35 + CGFloat(t) * 0.65)
    }
}

private extension UIColor {
    func withSaturationMultiplier(_ multiplier: CGFloat) -> UIColor {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
        return UIColor(hue: h, saturation: min(1, s * multiplier), brightness: b, alpha: a)
    }
}
