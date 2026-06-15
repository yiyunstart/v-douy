import CoreGraphics
import Foundation

struct VisionSceneLabel: Codable, Equatable, Sendable {
    let label: String
    let confidence: Float
}

struct VisionAnimalLabel: Codable, Equatable, Sendable {
    let label: String
    let confidence: Float
}

struct VisionAnalysisProfile: Codable, Equatable, Sendable {
    static let cacheSchemaVersion = 1

    let mediaItemID: String
    let duration: TimeInterval
    let cacheSchemaVersion: Int
    let preferencesHash: String
    var bestThumbnailTime: TimeInterval?
    var saliencyPeaks: [TimeInterval]
    var shotBoundaries: [TimeInterval]
    var sceneLabels: [VisionSceneLabel]
    var animals: [VisionAnimalLabel]
    var qualityScore: Float
    var motionScoreByShot: [Float]
    var featurePrintDigest: String?
}
