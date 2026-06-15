import AVFoundation
import CoreGraphics
import Foundation
import Vision

enum VisionAnalysisService {
    static func analyze(asset: AVAsset, item: MediaItem) async throws -> VisionAnalysisProfile {
        let duration = try await assetDuration(asset)
        var plan = MediaKeyframePlan.make(duration: duration)
        plan = MediaKeyframePlan(
            mediaItemID: item.id,
            duration: duration,
            schemaVersion: MediaKeyframePlan.schemaVersion,
            sampleTimes: plan.sampleTimes,
            shotBoundaries: plan.shotBoundaries
        )
        MediaKeyframePlanStore.store(plan, item: item)

        let sampleTimes = plan.mergedSampleTimes()
        guard !sampleTimes.isEmpty else {
            return emptyProfile(item: item, duration: duration)
        }

        var previousGray: [UInt8]?
        var shotBoundaries: [TimeInterval] = [0]
        var motionScores: [Float] = []
        var saliencyScores: [(time: TimeInterval, score: Float)] = []
        var sceneMap: [String: Float] = [:]
        var animalMap: [String: Float] = [:]
        var qualitySamples: [Float] = []
        var featurePrintObservation: VNFeaturePrintObservation?

        for time in sampleTimes {
            let cgImage = try await VisionFrameBus.shared.frame(for: item.id, asset: asset, at: time)

            if let saliency = try? saliencyScore(for: cgImage) {
                saliencyScores.append((time, saliency))
            }

            if let labels = try? classifyScene(in: cgImage) {
                for label in labels {
                    sceneMap[label.label, default: 0] = max(sceneMap[label.label, default: 0], label.confidence)
                }
            }

            if let animalsFound = try? recognizeAnimals(in: cgImage) {
                for animal in animalsFound {
                    animalMap[animal.label, default: 0] = max(animalMap[animal.label, default: 0], animal.confidence)
                }
            }

            qualitySamples.append(blurScore(for: cgImage))

            if featurePrintObservation == nil, let fp = try? generateFeaturePrint(for: cgImage) {
                featurePrintObservation = fp
            }

            if let gray = grayscaleBytes(from: cgImage) {
                if let previousGray, let motion = motionScore(previous: previousGray, current: gray) {
                    if motion > 0.22, let last = shotBoundaries.last, time - last > 1.5 {
                        shotBoundaries.append(time)
                    }
                    motionScores.append(motion)
                }
                previousGray = gray
            }
        }

        if shotBoundaries.last != duration {
            shotBoundaries.append(duration)
        }

        let bestThumbnailTime = saliencyScores.max(by: { $0.score < $1.score })?.time ?? 0
        let qualityScore = qualitySamples.isEmpty ? 0 : qualitySamples.reduce(0, +) / Float(qualitySamples.count)
        let motionByShot = shotMotionScores(boundaries: shotBoundaries, motionScores: motionScores, sampleTimes: sampleTimes)

        return VisionAnalysisProfile(
            mediaItemID: item.id,
            duration: duration,
            cacheSchemaVersion: VisionAnalysisProfile.cacheSchemaVersion,
            preferencesHash: VisionAnalysisPreferences.analysisCacheHash,
            bestThumbnailTime: bestThumbnailTime,
            saliencyPeaks: saliencyScores.filter { $0.score > 0.35 }.map(\.time),
            shotBoundaries: shotBoundaries,
            sceneLabels: sceneMap.map { VisionSceneLabel(label: $0.key, confidence: $0.value) }
                .sorted { $0.confidence > $1.confidence },
            animals: animalMap.map { VisionAnimalLabel(label: $0.key, confidence: $0.value) }
                .sorted { $0.confidence > $1.confidence },
            qualityScore: qualityScore,
            motionScoreByShot: motionByShot,
            featurePrintDigest: featurePrintObservation.map(featurePrintDigest)
        )
    }

    private static func saliencyScore(for cgImage: CGImage) throws -> Float {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first as? VNSaliencyImageObservation,
              let salientObjects = observation.salientObjects, !salientObjects.isEmpty else {
            return 0
        }
        return salientObjects.map(\.confidence).max() ?? 0
    }

    private static func classifyScene(in cgImage: CGImage) throws -> [VisionSceneLabel] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        return (request.results ?? [])
            .prefix(8)
            .map { VisionSceneLabel(label: $0.identifier, confidence: $0.confidence) }
    }

    private static func recognizeAnimals(in cgImage: CGImage) throws -> [VisionAnimalLabel] {
        let request = VNRecognizeAnimalsRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        return (request.results ?? []).map {
            VisionAnimalLabel(label: $0.labels.first?.identifier ?? "animal", confidence: $0.confidence)
        }
    }

    private static func generateFeaturePrint(for cgImage: CGImage) throws -> VNFeaturePrintObservation {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        guard let result = request.results?.first as? VNFeaturePrintObservation else {
            throw VisionAnalysisError.featurePrintFailed
        }
        return result
    }

    private static func assetDuration(_ asset: AVAsset) async throws -> TimeInterval {
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        return seconds.isFinite && seconds > 0 ? seconds : 0
    }

    private static func emptyProfile(item: MediaItem, duration: TimeInterval) -> VisionAnalysisProfile {
        VisionAnalysisProfile(
            mediaItemID: item.id,
            duration: duration,
            cacheSchemaVersion: VisionAnalysisProfile.cacheSchemaVersion,
            preferencesHash: VisionAnalysisPreferences.analysisCacheHash,
            bestThumbnailTime: 0,
            saliencyPeaks: [],
            shotBoundaries: [0, duration],
            sceneLabels: [],
            animals: [],
            qualityScore: 0,
            motionScoreByShot: [],
            featurePrintDigest: nil
        )
    }

    private static func blurScore(for cgImage: CGImage) -> Float {
        guard let gray = grayscaleBytes(from: cgImage), !gray.isEmpty else { return 0 }
        let mean = Float(gray.reduce(0) { $0 + Int($1) }) / Float(gray.count)
        let variance = gray.reduce(Float(0)) { partial, value in
            let delta = Float(value) - mean
            return partial + delta * delta
        } / Float(gray.count)
        return min(1, variance / 2_500)
    }

    private static func grayscaleBytes(from cgImage: CGImage) -> [UInt8]? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }

    private static func motionScore(previous: [UInt8], current: [UInt8]) -> Float? {
        guard previous.count == current.count, !previous.isEmpty else { return nil }
        var diff: Float = 0
        for index in previous.indices {
            diff += Float(abs(Int(previous[index]) - Int(current[index])))
        }
        return diff / Float(previous.count) / 255
    }

    private static func shotMotionScores(
        boundaries: [TimeInterval],
        motionScores: [Float],
        sampleTimes: [TimeInterval]
    ) -> [Float] {
        guard boundaries.count > 1, !motionScores.isEmpty else { return [] }
        var result: [Float] = []
        for index in 0..<(boundaries.count - 1) {
            let start = boundaries[index]
            let end = boundaries[index + 1]
            let samples = zip(sampleTimes.dropFirst(), motionScores).compactMap { time, score -> Float? in
                time >= start && time < end ? score : nil
            }
            result.append(samples.isEmpty ? 0 : samples.reduce(0, +) / Float(samples.count))
        }
        return result
    }

    private static func featurePrintDigest(_ observation: VNFeaturePrintObservation) -> String {
        observation.data.withUnsafeBytes { raw in
            [UInt8](raw).prefix(16).map { String(format: "%02x", $0) }.joined()
        }
    }
}

enum VisionAnalysisError: Error {
    case featurePrintFailed
}
