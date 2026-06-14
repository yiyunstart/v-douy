import CoreGraphics
import UIKit

struct ContentSafetyLabelAnnotation: Equatable {
    let trackID: Int
    let anchor: CGPoint
    let labelFrame: CGRect
    let labelText: String
    let leaderCurvePath: CGPath
    let leaderAnchorRingPath: CGPath
    let leaderAnchorDotPath: CGPath
}

enum ContentSafetyLabelLayout {
    private enum Direction: CaseIterable {
        case above, below, left, right

        var outward: CGVector {
            switch self {
            case .above: return CGVector(dx: 0, dy: -1)
            case .below: return CGVector(dx: 0, dy: 1)
            case .left: return CGVector(dx: -1, dy: 0)
            case .right: return CGVector(dx: 1, dy: 0)
            }
        }
    }

    private struct DetectionItem {
        let trackID: Int
        let viewRect: CGRect
        let text: String
        let labelSize: CGSize
    }

    static let canvasMargin: CGFloat = 8
    static let collisionPadding: CGFloat = 10
    private static let boxClearance: CGFloat = 6
    private static let curveStub: CGFloat = 34
    private static let anchorRingRadius: CGFloat = 6
    private static let anchorDotRadius: CGFloat = 2.6
    private static let labelPadding = CGSize(width: 10, height: 4)
    private static let labelFont = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
    private static let shiftSteps: [CGFloat] = [0, -22, 22, -44, 44, -66, 66]

    static func labelSize(for text: String) -> CGSize {
        let textSize = (text as NSString).size(withAttributes: [.font: labelFont])
        return CGSize(
            width: textSize.width + labelPadding.width,
            height: textSize.height + labelPadding.height
        )
    }

    static func labelFontStyle() -> UIFont { labelFont }

    static func resolve(
        detections: [(trackID: Int, viewRect: CGRect, text: String)],
        canvasSize: CGSize,
        leaderDistance: CGFloat
    ) -> [ContentSafetyLabelAnnotation] {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return [] }

        let canvas = CGRect(origin: .zero, size: canvasSize)
        let items = detections.map {
            DetectionItem(
                trackID: $0.trackID,
                viewRect: $0.viewRect,
                text: $0.text,
                labelSize: labelSize(for: $0.text)
            )
        }

        var placedFrames: [CGRect] = []
        var annotations: [ContentSafetyLabelAnnotation] = []

        for item in items {
            let directions = rankedDirections(
                viewRect: item.viewRect,
                labelSize: item.labelSize,
                canvas: canvas,
                leaderDistance: leaderDistance
            )

            var chosenFrame: CGRect?
            var chosenDirection: Direction = .above

            for direction in directions {
                for shift in shiftSteps {
                    let frame = normalizedFrame(
                        labelFrame(
                            viewRect: item.viewRect,
                            labelSize: item.labelSize,
                            direction: direction,
                            distance: leaderDistance,
                            shift: shift
                        ),
                        viewRect: item.viewRect,
                        direction: direction,
                        canvas: canvas
                    )
                    guard isOutsideDetectionBox(frame, viewRect: item.viewRect) else { continue }
                    guard fits(frame, in: canvas) else { continue }
                    guard !intersectsPlaced(frame, placedFrames) else { continue }
                    chosenFrame = frame
                    chosenDirection = direction
                    break
                }
                if chosenFrame != nil { break }
            }

            if chosenFrame == nil {
                for direction in Direction.allCases {
                    let frame = normalizedFrame(
                        labelFrame(
                            viewRect: item.viewRect,
                            labelSize: item.labelSize,
                            direction: direction,
                            distance: leaderDistance,
                            shift: 0
                        ),
                        viewRect: item.viewRect,
                        direction: direction,
                        canvas: canvas
                    )
                    guard isOutsideDetectionBox(frame, viewRect: item.viewRect) else { continue }
                    chosenFrame = frame
                    chosenDirection = direction
                    break
                }
            }

            guard let labelFrame = chosenFrame else { continue }

            let anchor = circleAnchor(for: item.viewRect, direction: chosenDirection)
            let attach = attachPoint(on: labelFrame, direction: chosenDirection)
            let leader = leaderPaths(anchor: anchor, attach: attach)

            placedFrames.append(labelFrame.insetBy(dx: -collisionPadding, dy: -collisionPadding))
            annotations.append(
                ContentSafetyLabelAnnotation(
                    trackID: item.trackID,
                    anchor: anchor,
                    labelFrame: labelFrame,
                    labelText: item.text,
                    leaderCurvePath: leader.curve,
                    leaderAnchorRingPath: leader.anchorRing,
                    leaderAnchorDotPath: leader.anchorDot
                )
            )
        }

        return annotations
    }

    private static func anchorPoint(for viewRect: CGRect, direction: Direction) -> CGPoint {
        circleAnchor(for: viewRect, direction: direction)
    }

    private static func circleAnchor(for viewRect: CGRect, direction: Direction) -> CGPoint {
        let center = CGPoint(x: viewRect.midX, y: viewRect.midY)
        let radius = min(viewRect.width, viewRect.height) / 2
        let angle: CGFloat
        switch direction {
        case .above: angle = -.pi / 2
        case .below: angle = .pi / 2
        case .left: angle = .pi
        case .right: angle = 0
        }
        return CGPoint(
            x: center.x + cos(angle) * radius,
            y: center.y + sin(angle) * radius
        )
    }

    private static func rankedDirections(
        viewRect: CGRect,
        labelSize: CGSize,
        canvas: CGRect,
        leaderDistance: CGFloat
    ) -> [Direction] {
        Direction.allCases
            .filter { hasRoom(for: $0, viewRect: viewRect, labelSize: labelSize, canvas: canvas, leaderDistance: leaderDistance) }
            .sorted { lhs, rhs in
                availableSpace(for: lhs, viewRect: viewRect, canvas: canvas)
                    > availableSpace(for: rhs, viewRect: viewRect, canvas: canvas)
            }
    }

    private static func hasRoom(
        for direction: Direction,
        viewRect: CGRect,
        labelSize: CGSize,
        canvas: CGRect,
        leaderDistance: CGFloat
    ) -> Bool {
        let space = availableSpace(for: direction, viewRect: viewRect, canvas: canvas)
        let required: CGFloat
        switch direction {
        case .above, .below:
            required = labelSize.height + leaderDistance + boxClearance
        case .left, .right:
            required = labelSize.width + leaderDistance + boxClearance
        }
        return space >= required
    }

    private static func availableSpace(
        for direction: Direction,
        viewRect: CGRect,
        canvas: CGRect
    ) -> CGFloat {
        switch direction {
        case .above:
            return viewRect.minY - canvas.minY - canvasMargin
        case .below:
            return canvas.maxY - viewRect.maxY - canvasMargin
        case .left:
            return viewRect.minX - canvas.minX - canvasMargin
        case .right:
            return canvas.maxX - viewRect.maxX - canvasMargin
        }
    }

    private static func labelFrame(
        viewRect: CGRect,
        labelSize: CGSize,
        direction: Direction,
        distance: CGFloat,
        shift: CGFloat
    ) -> CGRect {
        let anchor = anchorPoint(for: viewRect, direction: direction)
        switch direction {
        case .above:
            return CGRect(
                x: anchor.x - labelSize.width / 2 + shift,
                y: anchor.y - distance - labelSize.height,
                width: labelSize.width,
                height: labelSize.height
            )
        case .below:
            return CGRect(
                x: anchor.x - labelSize.width / 2 + shift,
                y: anchor.y + distance,
                width: labelSize.width,
                height: labelSize.height
            )
        case .left:
            return CGRect(
                x: anchor.x - distance - labelSize.width,
                y: anchor.y - labelSize.height / 2 + shift,
                width: labelSize.width,
                height: labelSize.height
            )
        case .right:
            return CGRect(
                x: anchor.x + distance,
                y: anchor.y - labelSize.height / 2 + shift,
                width: labelSize.width,
                height: labelSize.height
            )
        }
    }

    private static func normalizedFrame(
        _ frame: CGRect,
        viewRect: CGRect,
        direction: Direction,
        canvas: CGRect
    ) -> CGRect {
        let clamped = clamp(frame, to: canvas)
        guard clamped.intersects(exclusionZone(for: viewRect)) else { return clamped }
        return clamp(nudgeOutsideBox(clamped, viewRect: viewRect, direction: direction), to: canvas)
    }

    private static func exclusionZone(for viewRect: CGRect) -> CGRect {
        viewRect.insetBy(dx: -boxClearance, dy: -boxClearance)
    }

    private static func isOutsideDetectionBox(_ frame: CGRect, viewRect: CGRect) -> Bool {
        !frame.intersects(exclusionZone(for: viewRect))
    }

    private static func nudgeOutsideBox(_ frame: CGRect, viewRect: CGRect, direction: Direction) -> CGRect {
        var result = frame
        let forbidden = exclusionZone(for: viewRect)
        guard result.intersects(forbidden) else { return result }

        switch direction {
        case .above:
            result.origin.y = forbidden.minY - result.height
        case .below:
            result.origin.y = forbidden.maxY
        case .left:
            result.origin.x = forbidden.minX - result.width
        case .right:
            result.origin.x = forbidden.maxX
        }
        return result
    }

    private static func attachPoint(on labelFrame: CGRect, direction: Direction) -> CGPoint {
        switch direction {
        case .above:
            return CGPoint(x: labelFrame.midX, y: labelFrame.maxY)
        case .below:
            return CGPoint(x: labelFrame.midX, y: labelFrame.minY)
        case .left:
            return CGPoint(x: labelFrame.maxX, y: labelFrame.midY)
        case .right:
            return CGPoint(x: labelFrame.minX, y: labelFrame.midY)
        }
    }

    private struct LeaderPaths {
        let curve: CGPath
        let anchorRing: CGPath
        let anchorDot: CGPath
    }

    private static func leaderPaths(
        anchor: CGPoint,
        attach: CGPoint
    ) -> LeaderPaths {
        LeaderPaths(
            curve: leaderCurvePath(anchor: anchor, attach: attach).cgPath,
            anchorRing: anchorRingPath(at: anchor).cgPath,
            anchorDot: anchorDotPath(at: anchor).cgPath
        )
    }

    private static func leaderCurvePath(anchor: CGPoint, attach: CGPoint) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: attach)

        let dx = anchor.x - attach.x
        let dy = anchor.y - attach.y
        let distance = max(hypot(dx, dy), 0.001)
        let direction = CGVector(dx: dx / distance, dy: dy / distance)
        let handle = min(curveStub, distance * 0.42)

        let control1 = CGPoint(
            x: attach.x + direction.dx * handle,
            y: attach.y + direction.dy * handle * 0.28
        )
        let control2 = CGPoint(
            x: anchor.x - direction.dx * handle * 0.32,
            y: anchor.y - direction.dy * handle
        )
        path.addCurve(to: anchor, controlPoint1: control1, controlPoint2: control2)
        return path
    }

    private static func anchorRingPath(at anchor: CGPoint) -> UIBezierPath {
        UIBezierPath(
            arcCenter: anchor,
            radius: anchorRingRadius,
            startAngle: 0,
            endAngle: .pi * 2,
            clockwise: true
        )
    }

    private static func anchorDotPath(at anchor: CGPoint) -> UIBezierPath {
        UIBezierPath(
            arcCenter: anchor,
            radius: anchorDotRadius,
            startAngle: 0,
            endAngle: .pi * 2,
            clockwise: true
        )
    }

    private static func clamp(_ frame: CGRect, to canvas: CGRect) -> CGRect {
        var result = frame
        let minX = canvas.minX + canvasMargin
        let maxX = canvas.maxX - canvasMargin - result.width
        let minY = canvas.minY + canvasMargin
        let maxY = canvas.maxY - canvasMargin - result.height

        result.origin.x = min(max(result.origin.x, minX), maxX)
        result.origin.y = min(max(result.origin.y, minY), maxY)
        return result
    }

    private static func fits(_ frame: CGRect, in canvas: CGRect) -> Bool {
        let allowed = canvas.insetBy(dx: canvasMargin, dy: canvasMargin)
        return allowed.contains(frame)
    }

    private static func intersectsPlaced(_ frame: CGRect, _ placedFrames: [CGRect]) -> Bool {
        let expanded = frame.insetBy(dx: -collisionPadding, dy: -collisionPadding)
        return placedFrames.contains { $0.intersects(expanded) }
    }
}
