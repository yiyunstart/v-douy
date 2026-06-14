import CoreGraphics
import Foundation

enum ContentSafetyNestedBoxFilter {
    static let containmentThreshold: CGFloat = 0.88
    static let circleContainmentInset: CGFloat = 0.96
    private static let displayRadiusFactor: CGFloat = 0.55

    static func filter(_ detections: [NsfwDetection]) -> [NsfwDetection] {
        suppressContained(detections) { $0.box }
    }

    static func filter(_ detections: [StabilizedNsfwDetection]) -> [StabilizedNsfwDetection] {
        suppressContained(detections) { $0.box }
    }

    static func filterNestedCircles<T>(
        _ items: [T],
        circle: (T) -> ContentSafetyHighlightGeometry.DisplayCircle
    ) -> [T] {
        let sorted = items.sorted { circle($0).radius > circle($1).radius }
        var kept: [T] = []
        for item in sorted {
            let inner = circle(item)
            if kept.contains(where: { isCircleContained(inner: inner, in: circle($0)) }) {
                continue
            }
            kept.append(item)
        }
        return kept
    }

    static func isMostlyContained(inner: NormalizedRect, in outer: NormalizedRect) -> Bool {
        guard boxArea(inner) > 0, boxArea(outer) > 0 else { return false }
        if boxArea(inner) >= boxArea(outer) { return false }

        let intersection = inner.cgRect.intersection(outer.cgRect)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            return false
        }

        let containedRatio = (intersection.width * intersection.height) / boxArea(inner)
        return containedRatio >= containmentThreshold
    }

    static func isCenterContained(inner: NormalizedRect, in outer: NormalizedRect) -> Bool {
        guard boxArea(inner) > 0, boxArea(outer) > 0 else { return false }
        guard boxArea(inner) < boxArea(outer) else { return false }
        return outer.cgRect.contains(inner.center)
    }

    static func isNormalizedCircleContained(
        inner: NormalizedRect,
        in outer: NormalizedRect,
        scale: CGFloat
    ) -> Bool {
        isCircleContained(
            inner: normalizedDisplayCircle(from: inner, scale: scale),
            in: normalizedDisplayCircle(from: outer, scale: scale)
        )
    }

    static func isCircleContained(
        inner: ContentSafetyHighlightGeometry.DisplayCircle,
        in outer: ContentSafetyHighlightGeometry.DisplayCircle
    ) -> Bool {
        guard inner.radius > 0, inner.radius < outer.radius else { return false }
        let distance = hypot(inner.center.x - outer.center.x, inner.center.y - outer.center.y)
        return distance + inner.radius <= outer.radius * circleContainmentInset
    }

    static func shouldSuppress(
        inner: NormalizedRect,
        in outer: NormalizedRect,
        scale: CGFloat = ContentSafetyPreferences.highlightScale
    ) -> Bool {
        guard boxArea(inner) > 0, boxArea(outer) > 0 else { return false }
        guard boxArea(inner) < boxArea(outer) else { return false }

        if isMostlyContained(inner: inner, in: outer) { return true }
        if isCenterContained(inner: inner, in: outer) { return true }
        if isNormalizedCircleContained(inner: inner, in: outer, scale: scale) { return true }
        return false
    }

    private static func normalizedDisplayCircle(
        from box: NormalizedRect,
        scale: CGFloat
    ) -> ContentSafetyHighlightGeometry.DisplayCircle {
        ContentSafetyHighlightGeometry.DisplayCircle(
            center: box.center,
            radius: max(box.width, box.height) * displayRadiusFactor * scale
        )
    }

    private static func suppressContained<T>(
        _ detections: [T],
        box: (T) -> NormalizedRect
    ) -> [T] {
        let scale = ContentSafetyPreferences.highlightScale
        let sorted = detections.sorted { boxArea(box($0)) > boxArea(box($1)) }
        var kept: [T] = []
        for detection in sorted {
            let innerBox = box(detection)
            if kept.contains(where: { shouldSuppress(inner: innerBox, in: box($0), scale: scale) }) {
                continue
            }
            kept.append(detection)
        }
        return kept
    }

    private static func boxArea(_ box: NormalizedRect) -> CGFloat {
        max(0, box.width * box.height)
    }
}
