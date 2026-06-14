import CoreGraphics
import Foundation
import Vision

enum VisionLabRuleActions {
    private static let minHoldCount = 2

    private struct State {
        var jumpFrames = 0
        var raiseHandFrames = 0
        var waveFrames = 0
        var lastLeftWrist: CGPoint?
        var lastRightWrist: CGPoint?
    }

    private static var states: [Int: State] = [:]

    static func reset() {
        states.removeAll()
    }

    static func detectPrimaryAction(in poses: [VisionLabBodyPose]) -> String? {
        guard let primary = poses.first else { return nil }
        let index = primary.personIndex
        var state = states[index] ?? State()

        defer { states[index] = state }

        guard let nose = primary.joint(.nose)?.point else { return nil }

        var labels: [String] = []

        let leftRaised = primary.joint(.leftWrist).map {
            $0.confidence >= VisionLabPreferences.detectionConfidence && $0.point.y > nose.y + 0.06
        } ?? false
        let rightRaised = primary.joint(.rightWrist).map {
            $0.confidence >= VisionLabPreferences.detectionConfidence && $0.point.y > nose.y + 0.06
        } ?? false

        if leftRaised || rightRaised {
            state.raiseHandFrames += 1
        } else {
            state.raiseHandFrames = 0
        }

        if state.raiseHandFrames >= minHoldCount {
            labels.append("举手")
        }

        if let leftAnkle = primary.joint(.leftAnkle),
           let rightAnkle = primary.joint(.rightAnkle),
           leftAnkle.confidence >= VisionLabPreferences.detectionConfidence,
           rightAnkle.confidence >= VisionLabPreferences.detectionConfidence {
            let hipY = averageY(
                primary.joint(.leftHip)?.point.y,
                primary.joint(.rightHip)?.point.y
            ) ?? nose.y - 0.2
            let ankleY = (leftAnkle.point.y + rightAnkle.point.y) / 2
            if ankleY > hipY + 0.04 {
                state.jumpFrames += 1
            } else if state.jumpFrames > 0 {
                state.jumpFrames -= 1
            }
        }

        if state.jumpFrames >= minHoldCount {
            labels.append("跳跃")
        }

        if let wrist = primary.joint(.rightWrist) ?? primary.joint(.leftWrist),
           wrist.confidence >= VisionLabPreferences.detectionConfidence {
            let previous = state.lastRightWrist ?? state.lastLeftWrist
            if let previous, abs(wrist.point.x - previous.x) > 0.04 {
                state.waveFrames += 1
            } else if state.waveFrames > 0 {
                state.waveFrames -= 1
            }
            state.lastRightWrist = primary.joint(.rightWrist)?.point
            state.lastLeftWrist = primary.joint(.leftWrist)?.point
        }

        if state.waveFrames >= minHoldCount {
            labels.append("挥手")
        }

        if labels.isEmpty { return nil }
        return labels.joined(separator: " · ")
    }

    private static func averageY(_ lhs: CGFloat?, _ rhs: CGFloat?) -> CGFloat? {
        switch (lhs, rhs) {
        case let (left?, right?): return (left + right) / 2
        case let (value?, nil), let (nil, value?): return value
        default: return nil
        }
    }
}
