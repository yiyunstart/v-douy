import CoreGraphics
import Foundation

// MARK: - Indexing path & mode

enum PersonLibraryIndexingPath: String, Codable, Sendable {
    case playback
    case background
}

enum VideoIndexingMode: String, Codable, CaseIterable, Sendable {
    case auto
    case cast
    case protagonist
}

// MARK: - Frame observation

/// 单帧通过质量门控与对齐后的可索引人脸。
struct IndexedFaceObservation: Sendable {
    let timestamp: TimeInterval
    let boundingBox: NormalizedRect
    let embedding: Data
    let alignedChip: CGImage
    let portraitJPEGData: Data
    let portraitPixelSize: Int
    let qualityComposite: Float
    let blurScore: Float
    let poseYaw: Float
    let posePitch: Float
    let faceScore: Float
    let bucketIndex: Int
    /// buffalo_l 实验：性别 / 年龄估计（不参与 Re-ID）。
    let experimentalGender: BuffaloLGenderAgeEngine.Gender?
    let experimentalAgeEstimate: Int?
}

// MARK: - Track representative

struct VideoTrackRepresentative: Sendable {
    let trackID: UUID
    let mediaItemID: String
    let bestObservation: IndexedFaceObservation
    let hitCount: Int
    let screenTime: TimeInterval
    let firstTimestamp: TimeInterval
    let lastTimestamp: TimeInterval

    var representativeEmbedding: Data { bestObservation.embedding }
    var qualityComposite: Float { bestObservation.qualityComposite }
}

// MARK: - Identity resolution

enum PersonIdentityDecision: Equatable, Sendable {
    case assignExisting(personID: UUID, status: FaceConfirmationStatus)
    case createNew
}

struct PersonIdentityCandidate: Sendable {
    let personID: UUID
    let effectiveDistance: Float
    let exactDistance: Float
}
