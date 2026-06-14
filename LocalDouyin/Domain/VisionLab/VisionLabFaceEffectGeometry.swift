import CoreGraphics
import UIKit

struct VisionLabEyeLayout: Equatable {
    let center: CGPoint
    let radius: CGFloat
    let tilt: CGFloat
}

enum VisionLabFaceEffectGeometry {
    static func eyeLayout(
        normalizedPoints: [CGPoint],
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata
    ) -> VisionLabEyeLayout? {
        guard normalizedPoints.count >= 3 else { return nil }

        let viewPoints = VisionLabCoordinateMapper.viewPoints(
            normalizedPoints: normalizedPoints,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata
        )
        guard let center = centroid(viewPoints) else { return nil }

        let radius = viewPoints
            .map { hypot($0.x - center.x, $0.y - center.y) }
            .max() ?? 0
        guard radius > 2 else { return nil }

        return VisionLabEyeLayout(center: center, radius: radius * 1.2, tilt: 0)
    }

    static func pairedEyeLayout(
        leftPoints: [CGPoint],
        rightPoints: [CGPoint],
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata
    ) -> (left: VisionLabEyeLayout, right: VisionLabEyeLayout)? {
        guard let left = eyeLayout(
            normalizedPoints: leftPoints,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata
        ),
        let right = eyeLayout(
            normalizedPoints: rightPoints,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata
        ) else { return nil }

        let tilt = atan2(right.center.y - left.center.y, right.center.x - left.center.x)
        return (
            VisionLabEyeLayout(center: left.center, radius: left.radius, tilt: tilt),
            VisionLabEyeLayout(center: right.center, radius: right.radius, tilt: tilt)
        )
    }

    static func sunglassesPaths(for layout: (left: VisionLabEyeLayout, right: VisionLabEyeLayout)) -> (
        lenses: [UIBezierPath],
        bridge: UIBezierPath?,
        temples: [UIBezierPath]
    ) {
        let tilt = layout.left.tilt
        var lenses: [UIBezierPath] = []
        for eye in [layout.left, layout.right] {
            let width = eye.radius * 2.35
            let height = eye.radius * 1.55
            let rect = CGRect(
                x: -width / 2,
                y: -height / 2,
                width: width,
                height: height
            )
            let path = UIBezierPath(roundedRect: rect, cornerRadius: height * 0.35)
            path.apply(CGAffineTransform(rotationAngle: tilt))
            path.apply(CGAffineTransform(translationX: eye.center.x, y: eye.center.y))
            lenses.append(path)
        }

        let innerLeft = CGPoint(
            x: layout.left.center.x + cos(tilt) * layout.left.radius * 0.95,
            y: layout.left.center.y + sin(tilt) * layout.left.radius * 0.95
        )
        let innerRight = CGPoint(
            x: layout.right.center.x - cos(tilt) * layout.right.radius * 0.95,
            y: layout.right.center.y - sin(tilt) * layout.right.radius * 0.95
        )
        let bridgeWidth = max(4, hypot(innerRight.x - innerLeft.x, innerRight.y - innerLeft.y))
        let bridgeHeight = max(layout.left.radius, layout.right.radius) * 0.28
        let bridgeCenter = CGPoint(
            x: (innerLeft.x + innerRight.x) / 2,
            y: (innerLeft.y + innerRight.y) / 2
        )
        let bridgeRect = CGRect(
            x: -bridgeWidth / 2,
            y: -bridgeHeight / 2,
            width: bridgeWidth,
            height: bridgeHeight
        )
        let bridge = UIBezierPath(roundedRect: bridgeRect, cornerRadius: bridgeHeight / 2)
        bridge.apply(CGAffineTransform(rotationAngle: tilt))
        bridge.apply(CGAffineTransform(translationX: bridgeCenter.x, y: bridgeCenter.y))

        var temples: [UIBezierPath] = []
        for (eye, direction) in [(layout.left, -1.0), (layout.right, 1.0)] {
            let start = CGPoint(
                x: eye.center.x + cos(tilt) * eye.radius * 1.25 * direction,
                y: eye.center.y + sin(tilt) * eye.radius * 1.25 * direction
            )
            let end = CGPoint(
                x: start.x + cos(tilt + .pi / 2 * direction) * eye.radius * 0.15 + cos(tilt) * eye.radius * 1.1 * direction,
                y: start.y + sin(tilt + .pi / 2 * direction) * eye.radius * 0.15 + sin(tilt) * eye.radius * 1.1 * direction
            )
            let path = UIBezierPath()
            path.move(to: start)
            path.addLine(to: end)
            temples.append(path)
        }

        return (lenses, bridge, temples)
    }

    private static func centroid(_ points: [CGPoint]) -> CGPoint? {
        guard !points.isEmpty else { return nil }
        let sum = points.reduce(CGPoint.zero) { partial, point in
            CGPoint(x: partial.x + point.x, y: partial.y + point.y)
        }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }
}
