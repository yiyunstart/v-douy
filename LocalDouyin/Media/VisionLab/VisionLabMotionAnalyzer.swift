import CoreGraphics
import Foundation
import Vision

final class VisionLabMotionAnalyzer {
    private var previousJoints: [VNHumanBodyPoseObservation.JointName: CGPoint] = [:]
    private var trailBuffers: [String: [VisionLabTrailPoint]] = [:]

    func reset() {
        previousJoints.removeAll()
        trailBuffers.removeAll()
        VisionLabRuleActions.reset()
    }

    func enrich(
        snapshot: VisionLabFrameSnapshot,
        bodyObservations: [VNHumanBodyPoseObservation],
        actionPredictions: [VisionLabActionPrediction]
    ) -> VisionLabFrameSnapshot {
        let primaryPose = snapshot.bodyPoses.first
        let energy = computeEnergy(primaryPose: primaryPose)
        let ruleLabel = VisionLabPreferences.ruleActionsEnabled
            ? VisionLabRuleActions.detectPrimaryAction(in: snapshot.bodyPoses)
            : nil
        let trails = VisionLabPreferences.jointTrailsEnabled
            ? updateTrails(from: primaryPose, timestamp: snapshot.timestamp)
            : []
        let spineMotion = computeSpineMotion(primaryPose: primaryPose)

        if let primaryPose {
            previousJoints = primaryPose.joints.mapValues(\.point)
        }

        return VisionLabFrameSnapshot(
            timestamp: snapshot.timestamp,
            imageSize: snapshot.imageSize,
            humanRects: snapshot.humanRects,
            bodyPoses: snapshot.bodyPoses,
            hands: snapshot.hands,
            faces: snapshot.faces,
            motion: VisionLabMotionState(
                energy: energy,
                ruleActionLabel: ruleLabel,
                personCount: max(snapshot.humanRects.count, snapshot.bodyPoses.count),
                actionPredictions: actionPredictions,
                trails: trails,
                spineMotion: spineMotion
            )
        )
    }

    private func computeSpineMotion(primaryPose: VisionLabBodyPose?) -> VisionLabSpineMotion {
        guard let pose = primaryPose,
              let neck = pose.joints[.neck],
              let root = pose.joints[.root],
              !previousJoints.isEmpty else {
            return .neutral
        }

        let spine = CGPoint(x: root.point.x - neck.point.x, y: root.point.y - neck.point.y)
        let spineLength = hypot(spine.x, spine.y)
        guard spineLength > 0.001 else { return .neutral }

        let spineUnit = CGPoint(x: spine.x / spineLength, y: spine.y / spineLength)
        let perpendicular = CGPoint(x: -spineUnit.y, y: spineUnit.y)

        var lateralDelta: Float = 0
        var bendEnergy: Float = 0
        var twist: Float = 0

        let trackedJoints: [VNHumanBodyPoseObservation.JointName] = [
            .leftShoulder, .rightShoulder, .leftHip, .rightHip, .root, .neck,
            .leftElbow, .rightElbow,
        ]

        for name in trackedJoints {
            guard let joint = pose.joints[name],
                  joint.confidence >= VisionLabPreferences.detectionConfidence,
                  let previous = previousJoints[name] else { continue }

            let delta = CGPoint(x: joint.point.x - previous.x, y: joint.point.y - previous.y)
            let lateral = Float(delta.x * perpendicular.x + delta.y * perpendicular.y)
            let axial = Float(delta.x * spineUnit.x + delta.y * spineUnit.y)
            lateralDelta += lateral
            bendEnergy += abs(lateral) + abs(axial) * 0.35
        }

        if let left = pose.joints[.leftShoulder],
           let right = pose.joints[.rightShoulder],
           let prevLeft = previousJoints[.leftShoulder],
           let prevRight = previousJoints[.rightShoulder],
           left.confidence >= VisionLabPreferences.detectionConfidence,
           right.confidence >= VisionLabPreferences.detectionConfidence {
            let currentAngle = Float(atan2(
                Double(right.point.y - left.point.y),
                Double(right.point.x - left.point.x)
            ))
            let previousAngle = Float(atan2(
                Double(prevRight.y - prevLeft.y),
                Double(prevRight.x - prevLeft.x)
            ))
            twist = (currentAngle - previousAngle) * 3.2
        }

        let normalizedLateral = max(-1, min(1, lateralDelta * 8))
        let normalizedBend = min(1, bendEnergy * 10)
        let normalizedTwist = max(-1, min(1, twist))

        return VisionLabSpineMotion(
            lateralBias: normalizedLateral,
            bendEnergy: normalizedBend,
            twist: normalizedTwist
        )
    }

    private func computeEnergy(primaryPose: VisionLabBodyPose?) -> Float {
        guard let primaryPose, !previousJoints.isEmpty else { return 0 }

        var total: Float = 0
        var count: Float = 0

        for (name, joint) in primaryPose.joints {
            guard joint.confidence >= VisionLabPreferences.detectionConfidence,
                  let previous = previousJoints[name] else { continue }
            let dx = Float(joint.point.x - previous.x)
            let dy = Float(joint.point.y - previous.y)
            total += hypot(dx, dy)
            count += 1
        }

        guard count > 0 else { return 0 }
        return min(1, total / count * 12)
    }

    private func updateTrails(from pose: VisionLabBodyPose?, timestamp: TimeInterval) -> [VisionLabTrailPath] {
        guard let pose else { return [] }

        var paths: [VisionLabTrailPath] = []
        let limit = VisionLabPreferences.trailPointCount

        for joint in VisionLabTrailJoint.allCases where VisionLabPreferences.isTrailJointEnabled(joint) {
            guard let sample = pose.trailPoint(for: joint),
                  sample.confidence >= VisionLabPreferences.detectionConfidence else { continue }

            let key = "\(pose.personIndex)-\(joint.rawValue)"
            var buffer = trailBuffers[key] ?? []
            buffer.append(VisionLabTrailPoint(point: sample.point, timestamp: timestamp))
            if buffer.count > limit {
                buffer.removeFirst(buffer.count - limit)
            }
            trailBuffers[key] = buffer

            paths.append(
                VisionLabTrailPath(
                    joint: joint,
                    personIndex: pose.personIndex,
                    points: buffer
                )
            )
        }

        return paths
    }
}
