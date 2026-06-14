import CoreGraphics
import Foundation
import Vision

enum VisionLabHandChirality: Sendable {
    case left
    case right
    case unknown
}

struct VisionLabJoint: Sendable, Equatable {
    let point: CGPoint
    let confidence: Float
}

struct VisionLabScoredRect: Sendable, Equatable {
    let box: NormalizedRect
    let confidence: Float
    let personIndex: Int
}

struct VisionLabBodyPose: Sendable {
    let personIndex: Int
    let joints: [VNHumanBodyPoseObservation.JointName: VisionLabJoint]
}

struct VisionLabHandPose: Sendable, Equatable {
    let personIndex: Int
    let chirality: VisionLabHandChirality
    let joints: [VNHumanHandPoseObservation.JointName: VisionLabJoint]
}

struct VisionLabFaceRegionPoints: Sendable, Equatable {
    let region: VisionLabFaceRegion
    let points: [CGPoint]
}

struct VisionLabFaceLandmarks: Sendable, Equatable {
    let personIndex: Int
    let regions: [VisionLabFaceRegionPoints]
    let leftEyePoints: [CGPoint]
    let rightEyePoints: [CGPoint]
}

struct VisionLabTrailPoint: Sendable, Equatable {
    let point: CGPoint
    let timestamp: TimeInterval
}

struct VisionLabTrailPath: Sendable, Equatable {
    let joint: VisionLabTrailJoint
    let personIndex: Int
    let points: [VisionLabTrailPoint]
}

struct VisionLabActionPrediction: Sendable, Equatable {
    let label: String
    let confidence: Double
}

struct VisionLabMotionState: Sendable, Equatable {
    let energy: Float
    let ruleActionLabel: String?
    let personCount: Int
    let actionPredictions: [VisionLabActionPrediction]
    let trails: [VisionLabTrailPath]
    let spineMotion: VisionLabSpineMotion
}

struct VisionLabFrameSnapshot: Sendable {
    let timestamp: TimeInterval
    let imageSize: CGSize
    let humanRects: [VisionLabScoredRect]
    let bodyPoses: [VisionLabBodyPose]
    let hands: [VisionLabHandPose]
    let faces: [VisionLabFaceLandmarks]
    let motion: VisionLabMotionState

    static let empty = VisionLabFrameSnapshot(
        timestamp: 0,
        imageSize: .zero,
        humanRects: [],
        bodyPoses: [],
        hands: [],
        faces: [],
        motion: VisionLabMotionState(
            energy: 0,
            ruleActionLabel: nil,
            personCount: 0,
            actionPredictions: [],
            trails: [],
            spineMotion: .neutral
        )
    )
}

struct VisionLabDisplaySnapshot {
    let from: VisionLabFrameSnapshot
    let to: VisionLabFrameSnapshot
    let blend: CGFloat

    /// Body poses may be interpolated; other layers prefer the latest detection frame.
    var renderingSnapshot: VisionLabFrameSnapshot {
        if blend >= 1 || from.timestamp <= 0 || to.timestamp <= from.timestamp {
            return to
        }
        if blend <= 0 {
            return from
        }
        return to.interpolatingBodyPoses(from: from, blend: blend)
    }
}

extension VisionLabBodyPose {
    func joint(_ name: VNHumanBodyPoseObservation.JointName) -> VisionLabJoint? {
        joints[name]
    }

    func trailPoint(for joint: VisionLabTrailJoint) -> VisionLabJoint? {
        switch joint {
        case .leftWrist: return joints[.leftWrist]
        case .rightWrist: return joints[.rightWrist]
        case .leftAnkle: return joints[.leftAnkle]
        case .rightAnkle: return joints[.rightAnkle]
        case .nose: return joints[.nose]
        }
    }
}

extension VisionLabBodyPose {
    static func interpolated(from: VisionLabBodyPose, to: VisionLabBodyPose, blend: CGFloat) -> VisionLabBodyPose {
        let t = blend
        var joints: [VNHumanBodyPoseObservation.JointName: VisionLabJoint] = [:]
        let allNames = Set(from.joints.keys).union(to.joints.keys)
        for name in allNames {
            guard let toJoint = to.joints[name] else {
                if let fromJoint = from.joints[name] {
                    joints[name] = fromJoint
                }
                continue
            }
            guard let fromJoint = from.joints[name] else {
                joints[name] = toJoint
                continue
            }
            let point = CGPoint(
                x: fromJoint.point.x + (toJoint.point.x - fromJoint.point.x) * t,
                y: fromJoint.point.y + (toJoint.point.y - fromJoint.point.y) * t
            )
            let confidence = fromJoint.confidence + (toJoint.confidence - fromJoint.confidence) * Float(t)
            joints[name] = VisionLabJoint(point: point, confidence: confidence)
        }
        return VisionLabBodyPose(personIndex: to.personIndex, joints: joints)
    }
}

extension VisionLabFrameSnapshot {
    func interpolatingBodyPoses(from previous: VisionLabFrameSnapshot, blend: CGFloat) -> VisionLabFrameSnapshot {
        let imageSize = self.imageSize.width > 0 ? self.imageSize : previous.imageSize
        var poses: [VisionLabBodyPose] = []
        for toPose in bodyPoses {
            let fromPose = previous.bodyPoses.first { $0.personIndex == toPose.personIndex }
            if let fromPose {
                poses.append(.interpolated(from: fromPose, to: toPose, blend: blend))
            } else {
                poses.append(toPose)
            }
        }
        if poses.isEmpty {
            poses = previous.bodyPoses
        }
        return VisionLabFrameSnapshot(
            timestamp: timestamp,
            imageSize: imageSize,
            humanRects: humanRects.isEmpty ? previous.humanRects : humanRects,
            bodyPoses: poses,
            hands: hands.isEmpty ? previous.hands : hands,
            faces: faces.isEmpty ? previous.faces : faces,
            motion: motion
        )
    }
}

extension Array where Element == VisionLabActionPrediction {
    var displayLabel: String? {
        guard let first = first, first.confidence > 0.35 else { return nil }
        return first.localizedLabel
    }
}

extension VisionLabActionPrediction {
    static func localizedLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "jumping_jacks", "jumping jacks": return "开合跳"
        case "lunges", "lunge": return "弓步"
        case "burpees", "burpee": return "波比跳"
        default: return raw.replacingOccurrences(of: "_", with: " ")
        }
    }

    var localizedLabel: String { Self.localizedLabel(label) }
}
