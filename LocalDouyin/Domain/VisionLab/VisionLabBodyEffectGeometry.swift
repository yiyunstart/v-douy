import CoreGraphics
import UIKit
import Vision

/// 躯干曲线运动学提示（由帧间骨架差分得到）。
struct VisionLabSpineMotion: Equatable, Sendable {
    let lateralBias: Float
    let bendEnergy: Float
    let twist: Float

    static let neutral = VisionLabSpineMotion(lateralBias: 0, bendEnergy: 0, twist: 0)
}

/// 颈 → 根三次贝塞尔曲线（可随姿态与运动弯曲）。
struct VisionLabBodySpinePath: Equatable {
    let start: CGPoint
    let control1: CGPoint
    let control2: CGPoint
    let end: CGPoint
    let cachedLength: CGFloat

    var angle: CGFloat {
        tangentAngle(at: 0.5)
    }

    var length: CGFloat {
        cachedLength
    }

    func point(at t: CGFloat) -> CGPoint {
        let u = min(1, max(0, t))
        let o = 1 - u
        let o2 = o * o
        let u2 = u * u
        let o3 = o2 * o
        let u3 = u2 * u

        return CGPoint(
            x: o3 * start.x + 3 * o2 * u * control1.x + 3 * o * u2 * control2.x + u3 * end.x,
            y: o3 * start.y + 3 * o2 * u * control1.y + 3 * o * u2 * control2.y + u3 * end.y
        )
    }

    func tangentAngle(at t: CGFloat) -> CGFloat {
        let u = min(1, max(0, t))
        let o = 1 - u
        let o2 = o * o
        let u2 = u * u

        let dx = 3 * o2 * (control1.x - start.x)
            + 6 * o * u * (control2.x - control1.x)
            + 3 * u2 * (end.x - control2.x)
        let dy = 3 * o2 * (control1.y - start.y)
            + 6 * o * u * (control2.y - control1.y)
            + 3 * u2 * (end.y - control2.y)
        return atan2(dy, dx)
    }

    func offset(perpendicular amount: CGFloat) -> VisionLabBodySpinePath {
        let referenceAngle = tangentAngle(at: 0.5)
        let normal = CGPoint(x: -sin(referenceAngle), y: cos(referenceAngle))
        let delta = CGPoint(x: normal.x * amount, y: normal.y * amount)
        return VisionLabBodySpinePath(
            start: start + delta,
            control1: control1 + delta,
            control2: control2 + delta,
            end: end + delta
        )
    }

    fileprivate init(start: CGPoint, control1: CGPoint, control2: CGPoint, end: CGPoint) {
        self.start = start
        self.control1 = control1
        self.control2 = control2
        self.end = end
        self.cachedLength = Self.approximateLength(
            start: start,
            control1: control1,
            control2: control2,
            end: end
        )
    }

    private static func approximateLength(
        start: CGPoint,
        control1: CGPoint,
        control2: CGPoint,
        end: CGPoint
    ) -> CGFloat {
        var total: CGFloat = 0
        var previous = start
        let steps = 24
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let u = t
            let o = 1 - u
            let current = CGPoint(
                x: o * o * o * start.x + 3 * o * o * u * control1.x + 3 * o * u * u * control2.x + u * u * u * end.x,
                y: o * o * o * start.y + 3 * o * o * u * control1.y + 3 * o * u * u * control2.y + u * u * u * end.y
            )
            total += hypot(current.x - previous.x, current.y - previous.y)
            previous = current
        }
        return total
    }
}

private extension CGPoint {
    static func + (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }
}

enum VisionLabBodyEffectGeometry {
    enum ShoulderSide: Equatable {
        case left
        case right

        var shoulderJoint: VNHumanBodyPoseObservation.JointName {
            switch self {
            case .left: return .leftShoulder
            case .right: return .rightShoulder
            }
        }

        var elbowJoint: VNHumanBodyPoseObservation.JointName {
            switch self {
            case .left: return .leftElbow
            case .right: return .rightElbow
            }
        }

        var hipJoint: VNHumanBodyPoseObservation.JointName {
            switch self {
            case .left: return .leftHip
            case .right: return .rightHip
            }
        }

        var lateralSign: CGFloat {
            switch self {
            case .left: return -1
            case .right: return 1
            }
        }
    }

    /// 颈 → 根、左肩 → 根、右肩 → 根（最多三条）。
    static func bodyArrowPaths(
        from pose: VisionLabBodyPose,
        motion: VisionLabSpineMotion,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata,
        minConfidence: Float
    ) -> [VisionLabBodySpinePath] {
        var paths: [VisionLabBodySpinePath] = []
        if let neckPath = spinePath(
            from: pose,
            motion: motion,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata,
            minConfidence: minConfidence
        ) {
            paths.append(neckPath)
        }
        for side in [ShoulderSide.left, .right] {
            if let shoulderPath = shoulderRootPath(
                side: side,
                from: pose,
                motion: motion,
                videoSize: videoSize,
                viewSize: viewSize,
                metadata: metadata,
                minConfidence: minConfidence
            ) {
                paths.append(shoulderPath)
            }
        }
        return paths
    }

    /// 根部（骨盆中心）眼环布局，半径参考髋宽。
    static func rootRingLayout(
        from pose: VisionLabBodyPose,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata,
        minConfidence: Float
    ) -> VisionLabEyeLayout? {
        guard let root = pose.joints[.root],
              root.confidence >= minConfidence else { return nil }

        let rootMapped = map(root.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
        let torsoLength = torsoReferenceLength(
            pose: pose,
            rootMapped: rootMapped,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata,
            minConfidence: minConfidence
        )
        let center = adjustedRootPoint(rootMapped: rootMapped, torsoLength: torsoLength)

        var radius: CGFloat = 16

        if let leftHip = pose.joints[.leftHip],
           let rightHip = pose.joints[.rightHip],
           leftHip.confidence >= minConfidence,
           rightHip.confidence >= minConfidence {
            let left = map(leftHip.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let right = map(rightHip.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            radius = hypot(right.x - left.x, right.y - left.y) * 0.28
        } else if let left = pose.joints[.leftShoulder],
                  let right = pose.joints[.rightShoulder],
                  left.confidence >= minConfidence,
                  right.confidence >= minConfidence {
            let leftPoint = map(left.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let rightPoint = map(right.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            radius = hypot(rightPoint.x - leftPoint.x, rightPoint.y - leftPoint.y) * 0.22
        } else if let neck = pose.joints[.neck], neck.confidence >= minConfidence {
            let neckPoint = map(neck.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            radius = hypot(center.x - neckPoint.x, center.y - neckPoint.y) * 0.42
        }

        radius = max(10, min(112, radius * 1.2))
        guard radius > 2 else { return nil }
        return VisionLabEyeLayout(center: center, radius: radius, tilt: 0)
    }

    static func shoulderRootPath(
        side: ShoulderSide,
        from pose: VisionLabBodyPose,
        motion: VisionLabSpineMotion,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata,
        minConfidence: Float
    ) -> VisionLabBodySpinePath? {
        guard let shoulder = pose.joints[side.shoulderJoint],
              let root = pose.joints[.root],
              shoulder.confidence >= minConfidence,
              root.confidence >= minConfidence else { return nil }

        let shoulderPoint = map(shoulder.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
        let rootMapped = map(root.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
        let torsoLength = torsoReferenceLength(
            pose: pose,
            rootMapped: rootMapped,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata,
            minConfidence: minConfidence
        )
        let rootTarget = adjustedRootPoint(rootMapped: rootMapped, torsoLength: torsoLength)

        let start: CGPoint
        if let neck = pose.joints[.neck], neck.confidence >= minConfidence {
            let neckPoint = map(neck.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            start = expandedShoulderStart(
                shoulder: shoulderPoint,
                neck: neckPoint,
                outwardFactor: CGFloat(VisionLabPreferences.bodyArrowShoulderOutwardFactor)
            )
        } else {
            start = shoulderPoint
        }

        let end = pathEndPoint(
            start: start,
            rootTarget: rootTarget,
            reachFactor: CGFloat(VisionLabPreferences.bodyArrowRootReachFactor)
        )
        guard hypot(end.x - start.x, end.y - start.y) > 20 else { return nil }

        let limbVector = CGPoint(x: end.x - start.x, y: end.y - start.y)
        let limbLength = hypot(limbVector.x, limbVector.y)
        let limbUnit = CGPoint(x: limbVector.x / limbLength, y: limbVector.y / limbLength)
        let perpendicular = CGPoint(x: -limbUnit.y, y: limbUnit.x)

        var upperLateral: CGFloat = 0
        if let elbow = pose.joints[side.elbowJoint], elbow.confidence >= minConfidence {
            let elbowPoint = map(elbow.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let anchor = lerp(start, end, t: 0.38)
            let offset = CGPoint(x: elbowPoint.x - anchor.x, y: elbowPoint.y - anchor.y)
            upperLateral = (offset.x * perpendicular.x + offset.y * perpendicular.y) * 0.72
        }

        var lowerLateral = upperLateral * 0.45
        if let hip = pose.joints[side.hipJoint], hip.confidence >= minConfidence {
            let hipPoint = map(hip.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let anchor = lerp(start, end, t: 0.72)
            let offset = CGPoint(x: hipPoint.x - anchor.x, y: hipPoint.y - anchor.y)
            let hipLateral = offset.x * perpendicular.x + offset.y * perpendicular.y
            lowerLateral = upperLateral * 0.35 + hipLateral * 0.55
        }

        let sign = side.lateralSign
        let motionLateral = CGFloat(motion.lateralBias) * limbLength * 0.16 * sign
        let motionBend = CGFloat(motion.bendEnergy) * limbLength * 0.22
        let twistPush = CGFloat(motion.twist) * limbLength * 0.1 * sign

        return curvedPath(
            start: start,
            end: end,
            upperLateral: upperLateral + motionLateral + twistPush,
            lowerLateral: lowerLateral + motionLateral * 0.6 + motionBend + twistPush * 0.5,
            perpendicular: perpendicular
        )
    }

    static func spinePath(
        from pose: VisionLabBodyPose,
        motion: VisionLabSpineMotion,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata,
        minConfidence: Float
    ) -> VisionLabBodySpinePath? {
        guard let neck = pose.joints[.neck],
              let root = pose.joints[.root],
              neck.confidence >= minConfidence,
              root.confidence >= minConfidence else { return nil }

        let start = map(neck.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
        let rootMapped = map(root.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
        let torsoLength = torsoReferenceLength(
            pose: pose,
            rootMapped: rootMapped,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata,
            minConfidence: minConfidence
        )
        let rootTarget = adjustedRootPoint(rootMapped: rootMapped, torsoLength: torsoLength)
        let end = pathEndPoint(
            start: start,
            rootTarget: rootTarget,
            reachFactor: CGFloat(VisionLabPreferences.bodyArrowRootReachFactor)
        )
        guard hypot(end.x - start.x, end.y - start.y) > 24 else { return nil }

        let spineVector = CGPoint(x: end.x - start.x, y: end.y - start.y)
        let spineLength = hypot(spineVector.x, spineVector.y)
        let spineUnit = CGPoint(x: spineVector.x / spineLength, y: spineVector.y / spineLength)
        let perpendicular = CGPoint(x: -spineUnit.y, y: spineUnit.x)

        var poseLateral: CGFloat = 0
        if let left = pose.joints[.leftShoulder],
           let right = pose.joints[.rightShoulder],
           left.confidence >= minConfidence,
           right.confidence >= minConfidence {
            let leftPoint = map(left.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let rightPoint = map(right.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let shoulderMid = CGPoint(x: (leftPoint.x + rightPoint.x) / 2, y: (leftPoint.y + rightPoint.y) / 2)
            let spineMid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            let offset = CGPoint(x: shoulderMid.x - spineMid.x, y: shoulderMid.y - spineMid.y)
            poseLateral = offset.x * perpendicular.x + offset.y * perpendicular.y
        }

        if let leftHip = pose.joints[.leftHip],
           let rightHip = pose.joints[.rightHip],
           leftHip.confidence >= minConfidence,
           rightHip.confidence >= minConfidence {
            let leftPoint = map(leftHip.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let rightPoint = map(rightHip.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let hipMid = CGPoint(x: (leftPoint.x + rightPoint.x) / 2, y: (leftPoint.y + rightPoint.y) / 2)
            let lowerMid = lerp(start, end, t: 0.72)
            let hipOffset = CGPoint(x: hipMid.x - lowerMid.x, y: hipMid.y - lowerMid.y)
            let hipLateral = hipOffset.x * perpendicular.x + hipOffset.y * perpendicular.y
            poseLateral = poseLateral * 0.65 + hipLateral * 0.35
        }

        let motionLateral = CGFloat(motion.lateralBias) * spineLength * 0.22
        let motionBend = CGFloat(motion.bendEnergy) * spineLength * 0.28
        let twistPush = CGFloat(motion.twist) * spineLength * 0.12
        let totalLateral = poseLateral * 0.55 + motionLateral + twistPush

        let upperBase = lerp(start, end, t: 0.28)
        let lowerBase = lerp(start, end, t: 0.68)
        let upper = CGPoint(
            x: upperBase.x + perpendicular.x * (totalLateral * 0.85),
            y: upperBase.y + perpendicular.y * (totalLateral * 0.85)
        )
        let lower = CGPoint(
            x: lowerBase.x + perpendicular.x * (totalLateral * 0.55 + motionBend),
            y: lowerBase.y + perpendicular.y * (totalLateral * 0.55 + motionBend)
        )

        if let nose = pose.joints[.nose], nose.confidence >= minConfidence {
            let nosePoint = map(nose.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let headPull = CGPoint(x: nosePoint.x - start.x, y: nosePoint.y - start.y)
            let headLateral = headPull.x * perpendicular.x + headPull.y * perpendicular.y
            let adjustedStart = CGPoint(
                x: start.x + perpendicular.x * headLateral * 0.08,
                y: start.y + perpendicular.y * headLateral * 0.08
            )
            return VisionLabBodySpinePath(
                start: adjustedStart,
                control1: upper,
                control2: lower,
                end: end
            )
        }

        return VisionLabBodySpinePath(
            start: start,
            control1: upper,
            control2: lower,
            end: end
        )
    }

    static func curvePath(for path: VisionLabBodySpinePath) -> UIBezierPath {
        let bezier = UIBezierPath()
        bezier.move(to: path.start)
        bezier.addCurve(to: path.end, controlPoint1: path.control1, controlPoint2: path.control2)
        return bezier
    }

    static func chevronPath(
        center: CGPoint,
        angle: CGFloat,
        size: CGFloat,
        thickness: CGFloat = 0.42
    ) -> UIBezierPath {
        let forward = CGPoint(x: cos(angle), y: sin(angle))
        let lateral = CGPoint(x: -sin(angle), y: cos(angle))
        let tip = CGPoint(
            x: center.x + forward.x * size * 0.55,
            y: center.y + forward.y * size * 0.55
        )
        let back = CGPoint(
            x: center.x - forward.x * size * 0.25,
            y: center.y - forward.y * size * 0.25
        )
        let left = CGPoint(
            x: back.x - lateral.x * size * thickness,
            y: back.y - lateral.y * size * thickness
        )
        let right = CGPoint(
            x: back.x + lateral.x * size * thickness,
            y: back.y + lateral.y * size * thickness
        )
        let path = UIBezierPath()
        path.move(to: left)
        path.addLine(to: tip)
        path.addLine(to: right)
        return path
    }

    static func arrowheadPath(
        tip: CGPoint,
        angle: CGFloat,
        size: CGFloat
    ) -> UIBezierPath {
        chevronPath(center: CGPoint(
            x: tip.x - cos(angle) * size * 0.35,
            y: tip.y - sin(angle) * size * 0.35
        ), angle: angle, size: size, thickness: 0.5)
    }

    static func ringPath(center: CGPoint, radius: CGFloat) -> UIBezierPath {
        UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: 0,
            endAngle: .pi * 2,
            clockwise: true
        )
    }

    private static func map(
        _ normalized: CGPoint,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata
    ) -> CGPoint {
        VisionLabCoordinateMapper.viewPoint(
            normalized: normalized,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata
        )
    }

    private static func lerp(_ start: CGPoint, _ end: CGPoint, t: CGFloat) -> CGPoint {
        CGPoint(
            x: start.x + (end.x - start.x) * t,
            y: start.y + (end.y - start.y) * t
        )
    }

    private static func expandedShoulderStart(
        shoulder: CGPoint,
        neck: CGPoint,
        outwardFactor: CGFloat
    ) -> CGPoint {
        let away = CGPoint(x: shoulder.x - neck.x, y: shoulder.y - neck.y)
        let distance = hypot(away.x, away.y)
        guard distance > 0.001, outwardFactor > 0 else { return shoulder }
        let push = distance * outwardFactor
        return CGPoint(
            x: shoulder.x + away.x / distance * push,
            y: shoulder.y + away.y / distance * push
        )
    }

    private static func torsoReferenceLength(
        pose: VisionLabBodyPose,
        rootMapped: CGPoint,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata,
        minConfidence: Float
    ) -> CGFloat {
        if let neck = pose.joints[.neck], neck.confidence >= minConfidence {
            let neckPoint = map(neck.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            return max(24, hypot(rootMapped.x - neckPoint.x, rootMapped.y - neckPoint.y))
        }

        if let left = pose.joints[.leftShoulder],
           let right = pose.joints[.rightShoulder],
           left.confidence >= minConfidence,
           right.confidence >= minConfidence {
            let leftPoint = map(left.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let rightPoint = map(right.point, videoSize: videoSize, viewSize: viewSize, metadata: metadata)
            let shoulderMid = CGPoint(x: (leftPoint.x + rightPoint.x) / 2, y: (leftPoint.y + rightPoint.y) / 2)
            return max(24, hypot(rootMapped.x - shoulderMid.x, rootMapped.y - shoulderMid.y))
        }

        return 80
    }

    private static func adjustedRootPoint(rootMapped: CGPoint, torsoLength: CGFloat) -> CGPoint {
        let offsetY = torsoLength * CGFloat(VisionLabPreferences.bodyArrowRootVerticalOffset)
        return CGPoint(x: rootMapped.x, y: rootMapped.y + offsetY)
    }

    private static func pathEndPoint(
        start: CGPoint,
        rootTarget: CGPoint,
        reachFactor: CGFloat
    ) -> CGPoint {
        let clampedReach = min(1, max(0.05, reachFactor))
        return lerp(start, rootTarget, t: clampedReach)
    }

    private static func curvedPath(
        start: CGPoint,
        end: CGPoint,
        upperLateral: CGFloat,
        lowerLateral: CGFloat,
        perpendicular: CGPoint
    ) -> VisionLabBodySpinePath {
        let upperBase = lerp(start, end, t: 0.32)
        let lowerBase = lerp(start, end, t: 0.68)
        let upper = CGPoint(
            x: upperBase.x + perpendicular.x * upperLateral,
            y: upperBase.y + perpendicular.y * upperLateral
        )
        let lower = CGPoint(
            x: lowerBase.x + perpendicular.x * lowerLateral,
            y: lowerBase.y + perpendicular.y * lowerLateral
        )
        return VisionLabBodySpinePath(
            start: start,
            control1: upper,
            control2: lower,
            end: end
        )
    }
}
