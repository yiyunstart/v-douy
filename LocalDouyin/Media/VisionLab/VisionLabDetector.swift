import CoreGraphics
import Foundation
import Vision

enum VisionLabDetector {
    private static var minConfidence: Float {
        VisionLabPreferences.detectionConfidence
    }

    static func detect(in cgImage: CGImage, timestamp: TimeInterval) throws -> (
        snapshot: VisionLabFrameSnapshot,
        bodyObservations: [VNHumanBodyPoseObservation]
    ) {
        guard VisionLabPreferences.shouldRun else {
            return (.empty, [])
        }

        var requests: [VNRequest] = []
        var humanRectRequest: VNDetectHumanRectanglesRequest?
        var bodyPoseRequest: VNDetectHumanBodyPoseRequest?
        var handPoseRequest: VNDetectHumanHandPoseRequest?
        var faceLandmarksRequest: VNDetectFaceLandmarksRequest?

        if VisionLabPreferences.needsHumanRectangles {
            let request = VNDetectHumanRectanglesRequest()
            humanRectRequest = request
            requests.append(request)
        }

        if VisionLabPreferences.needsBodyPose {
            let request = VNDetectHumanBodyPoseRequest()
            bodyPoseRequest = request
            requests.append(request)
        }

        if VisionLabPreferences.needsHandPose {
            let request = VNDetectHumanHandPoseRequest()
            handPoseRequest = request
            requests.append(request)
        }

        if VisionLabPreferences.needsFaceLandmarks {
            let request = VNDetectFaceLandmarksRequest()
            faceLandmarksRequest = request
            requests.append(request)
        }

        guard !requests.isEmpty else {
            return (.empty, [])
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try PersonLibraryVisionRuntime.perform(requests, on: handler)

        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)

        let humanRects = parseHumanRects(humanRectRequest?.results ?? [])
        let bodyObservations = (bodyPoseRequest?.results ?? []).filter { $0.confidence >= minConfidence }
        let bodyPoses = parseBodyPoses(bodyObservations)
        let hands = parseHands(handPoseRequest?.results ?? [])
        let faces = parseFaces(faceLandmarksRequest?.results ?? [])

        let snapshot = VisionLabFrameSnapshot(
            timestamp: timestamp,
            imageSize: imageSize,
            humanRects: humanRects,
            bodyPoses: bodyPoses,
            hands: hands,
            faces: faces,
            motion: VisionLabMotionState(
                energy: 0,
                ruleActionLabel: nil,
                personCount: max(humanRects.count, bodyPoses.count),
                actionPredictions: [],
                trails: [],
                spineMotion: .neutral
            )
        )

        return (snapshot, bodyObservations)
    }

    static func detectBodyOnly(in cgImage: CGImage, timestamp: TimeInterval) throws -> (
        snapshot: VisionLabFrameSnapshot,
        bodyObservations: [VNHumanBodyPoseObservation]
    ) {
        guard VisionLabPreferences.needsBodyPose else {
            return (.empty, [])
        }

        let request = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try PersonLibraryVisionRuntime.perform(request, on: handler)

        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        let bodyObservations = (request.results ?? []).filter { $0.confidence >= minConfidence }
        let bodyPoses = parseBodyPoses(bodyObservations)

        let snapshot = VisionLabFrameSnapshot(
            timestamp: timestamp,
            imageSize: imageSize,
            humanRects: [],
            bodyPoses: bodyPoses,
            hands: [],
            faces: [],
            motion: VisionLabMotionState(
                energy: 0,
                ruleActionLabel: nil,
                personCount: bodyPoses.count,
                actionPredictions: [],
                trails: [],
                spineMotion: .neutral
            )
        )

        return (snapshot, bodyObservations)
    }

    // MARK: - Parsers

    private static func parseHumanRects(_ observations: [VNHumanObservation]) -> [VisionLabScoredRect] {
        observations.enumerated().compactMap { index, observation in
            guard observation.confidence >= minConfidence else { return nil }
            return VisionLabScoredRect(
                box: NormalizedRect(cgRect: observation.boundingBox),
                confidence: observation.confidence,
                personIndex: index
            )
        }
    }

    private static func parseBodyPoses(_ observations: [VNHumanBodyPoseObservation]) -> [VisionLabBodyPose] {
        observations.enumerated().map { index, observation in
            var joints: [VNHumanBodyPoseObservation.JointName: VisionLabJoint] = [:]
            for jointName in observation.availableJointNames {
                guard let point = try? observation.recognizedPoint(jointName),
                      point.confidence >= minConfidence else { continue }
                joints[jointName] = VisionLabJoint(
                    point: CGPoint(x: CGFloat(point.location.x), y: CGFloat(point.location.y)),
                    confidence: point.confidence
                )
            }
            return VisionLabBodyPose(personIndex: index, joints: joints)
        }
    }

    private static func parseHands(_ observations: [VNHumanHandPoseObservation]) -> [VisionLabHandPose] {
        observations.enumerated().map { index, observation in
            var joints: [VNHumanHandPoseObservation.JointName: VisionLabJoint] = [:]
            for jointName in VisionLabSkeletonTopology.handBones.map(\.0)
                + VisionLabSkeletonTopology.handBones.map(\.1) {
                guard let point = try? observation.recognizedPoint(jointName),
                      point.confidence >= minConfidence else { continue }
                joints[jointName] = VisionLabJoint(
                    point: CGPoint(x: CGFloat(point.location.x), y: CGFloat(point.location.y)),
                    confidence: point.confidence
                )
            }
            for jointName in observation.availableJointNames {
                guard joints[jointName] == nil,
                      let point = try? observation.recognizedPoint(jointName),
                      point.confidence >= minConfidence else { continue }
                joints[jointName] = VisionLabJoint(
                    point: CGPoint(x: CGFloat(point.location.x), y: CGFloat(point.location.y)),
                    confidence: point.confidence
                )
            }

            let chirality: VisionLabHandChirality
            switch observation.chirality {
            case .left: chirality = .left
            case .right: chirality = .right
            default: chirality = .unknown
            }

            return VisionLabHandPose(personIndex: index, chirality: chirality, joints: joints)
        }
    }

    private static func parseFaces(_ observations: [VNFaceObservation]) -> [VisionLabFaceLandmarks] {
        observations.enumerated().compactMap { index, observation in
            guard observation.confidence >= minConfidence,
                  let landmarks = observation.landmarks else { return nil }

            let faceBox = observation.boundingBox
            var regions: [VisionLabFaceRegionPoints] = []

            if VisionLabPreferences.isFaceRegionEnabled(.contour), let contour = landmarks.faceContour {
                regions.append(regionPoints(.contour, from: contour, faceBox: faceBox))
            }
            if VisionLabPreferences.isFaceRegionEnabled(.eyes) {
                if let left = landmarks.leftEye {
                    regions.append(regionPoints(.eyes, from: left, faceBox: faceBox))
                }
                if let right = landmarks.rightEye {
                    regions.append(regionPoints(.eyes, from: right, faceBox: faceBox))
                }
            }

            let leftEyePoints = landmarks.leftEye.map { regionPoints(.eyes, from: $0, faceBox: faceBox).points } ?? []
            let rightEyePoints = landmarks.rightEye.map { regionPoints(.eyes, from: $0, faceBox: faceBox).points } ?? []
            if VisionLabPreferences.isFaceRegionEnabled(.eyebrows) {
                if let left = landmarks.leftEyebrow {
                    regions.append(regionPoints(.eyebrows, from: left, faceBox: faceBox))
                }
                if let right = landmarks.rightEyebrow {
                    regions.append(regionPoints(.eyebrows, from: right, faceBox: faceBox))
                }
            }
            if VisionLabPreferences.isFaceRegionEnabled(.nose), let nose = landmarks.nose {
                regions.append(regionPoints(.nose, from: nose, faceBox: faceBox))
            }
            if VisionLabPreferences.isFaceRegionEnabled(.lips) {
                if let lips = landmarks.outerLips ?? landmarks.innerLips {
                    regions.append(regionPoints(.lips, from: lips, faceBox: faceBox))
                }
            }

            guard !regions.isEmpty || !leftEyePoints.isEmpty || !rightEyePoints.isEmpty else { return nil }
            return VisionLabFaceLandmarks(
                personIndex: index,
                regions: regions,
                leftEyePoints: leftEyePoints,
                rightEyePoints: rightEyePoints
            )
        }
    }

    private static func regionPoints(
        _ region: VisionLabFaceRegion,
        from landmark: VNFaceLandmarkRegion2D,
        faceBox: CGRect
    ) -> VisionLabFaceRegionPoints {
        let points = landmark.normalizedPoints.map { point in
            CGPoint(
                x: faceBox.origin.x + CGFloat(point.x) * faceBox.width,
                y: faceBox.origin.y + CGFloat(point.y) * faceBox.height
            )
        }
        return VisionLabFaceRegionPoints(region: region, points: points)
    }
}
