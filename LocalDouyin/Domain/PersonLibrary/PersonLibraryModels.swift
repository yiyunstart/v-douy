import CoreGraphics
import Foundation

// MARK: - Confirmation

enum FaceConfirmationStatus: String, Codable, CaseIterable {
    case unassigned
    case proposed
    case confirmed
}

// MARK: - Portrait Policy

enum PersonPortraitPolicy {
    static let maxPortraitsPerPerson = 9
    static let squareExpansionFactor: CGFloat = 2.5
    static let jpegQuality: CGFloat = 0.92
    static let maxPortraitEdgePixels = 2048
}

/// 单条视频索引策略：每个视频只服务一位主要人物。
enum VideoIndexingPolicy {
    /// 单脸场景下最多抽帧采样次数（从中只保留 1 张最清晰脸图）。
    static let maxSampleFramesPerVideo = 9
    /// 每个视频最终只保留的脸图张数。
    static let maxKeptPortraitsPerVideo = 1
}

/// 单条视频内的人物索引模式。
enum VideoPersonIndexingMode {
    /// 首视频：抽帧后只留 1 张最清晰，自动确认。
    case establishGallery
    /// 后续视频认出同一人：与首视频相同，自动确认。
    case crossVideoLink
}

// MARK: - Geometry

/// Vision 归一化坐标系（原点左下，0…1）。
struct NormalizedRect: Codable, Hashable, Sendable {
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat

    init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(cgRect: CGRect) {
        x = cgRect.origin.x
        y = cgRect.origin.y
        width = cgRect.size.width
        height = cgRect.size.height
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    var center: CGPoint {
        CGPoint(x: x + width / 2, y: y + height / 2)
    }
}

// MARK: - Face Record

struct FaceRecord: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let mediaItemID: String
    let timestamp: TimeInterval
    let faceBoundingBox: NormalizedRect
    let portraitSquarePath: String
    let portraitPixelSize: Int
    let embedding: Data
    /// 与 `FaceEmbeddingBackend.schemaVersion` 对齐；跨版本不得参与匹配。
    let embeddingSchemaVersion: Int
    let qualityScore: Float
    var personID: UUID?
    var confirmationStatus: FaceConfirmationStatus
    var isAvatarLocked: Bool
    let createdAt: Date

    init(
        id: UUID = UUID(),
        mediaItemID: String,
        timestamp: TimeInterval,
        faceBoundingBox: NormalizedRect,
        portraitSquarePath: String,
        portraitPixelSize: Int,
        embedding: Data,
        embeddingSchemaVersion: Int = 0,
        qualityScore: Float,
        personID: UUID? = nil,
        confirmationStatus: FaceConfirmationStatus = .proposed,
        isAvatarLocked: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.timestamp = timestamp
        self.faceBoundingBox = faceBoundingBox
        self.portraitSquarePath = portraitSquarePath
        self.portraitPixelSize = portraitPixelSize
        self.embedding = embedding
        self.embeddingSchemaVersion = embeddingSchemaVersion
        self.qualityScore = qualityScore
        self.personID = personID
        self.confirmationStatus = confirmationStatus
        self.isAvatarLocked = isAvatarLocked
        self.createdAt = createdAt
    }
}

// MARK: - Person

struct Person: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var displayName: String?
    var isNameUserEdited: Bool
    var avatarFaceID: UUID?
    var centroidEmbedding: Data
    /// 质心向量对应的 embedding schema；0 表示未计算。
    var centroidSchemaVersion: Int
    var aiProfile: PersonAIProfile?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        displayName: String? = nil,
        isNameUserEdited: Bool = false,
        avatarFaceID: UUID? = nil,
        centroidEmbedding: Data = Data(),
        centroidSchemaVersion: Int = 0,
        aiProfile: PersonAIProfile? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.isNameUserEdited = isNameUserEdited
        self.avatarFaceID = avatarFaceID
        self.centroidEmbedding = centroidEmbedding
        self.centroidSchemaVersion = centroidSchemaVersion
        self.aiProfile = aiProfile
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct PersonAIProfile: Codable, Hashable, Sendable {
    var suggestedName: String?
    var suggestedBio: String?
    var personalityArchetype: String?
    var personalityTraits: [String]?
    var voiceStyle: String?
    var catchphrases: [String]?
    var personalitySummary: String?
    var generatedAt: Date
    var modelRevision: String?

    init(
        suggestedName: String? = nil,
        suggestedBio: String? = nil,
        personalityArchetype: String? = nil,
        personalityTraits: [String]? = nil,
        voiceStyle: String? = nil,
        catchphrases: [String]? = nil,
        personalitySummary: String? = nil,
        generatedAt: Date = Date(),
        modelRevision: String? = nil
    ) {
        self.suggestedName = suggestedName
        self.suggestedBio = suggestedBio
        self.personalityArchetype = personalityArchetype
        self.personalityTraits = personalityTraits
        self.voiceStyle = voiceStyle
        self.catchphrases = catchphrases
        self.personalitySummary = personalitySummary
        self.generatedAt = generatedAt
        self.modelRevision = modelRevision
    }
}

struct PersonLibraryIndexProgress: Equatable, Sendable {
    let indexedCount: Int
    let totalCount: Int
    let pendingQueueCount: Int

    var fractionComplete: Double {
        guard totalCount > 0 else { return 1 }
        return Double(indexedCount) / Double(totalCount)
    }
}

// MARK: - Media Appearance

struct PersonMediaAppearance: Identifiable, Codable, Hashable, Sendable {
    let personID: UUID
    let mediaItemID: String
    var appearanceCount: Int
    var bestQualityScore: Float
    var updatedAt: Date

    var id: String { "\(personID.uuidString)-\(mediaItemID)" }

    init(
        personID: UUID,
        mediaItemID: String,
        appearanceCount: Int = 1,
        bestQualityScore: Float = 0,
        updatedAt: Date = Date()
    ) {
        self.personID = personID
        self.mediaItemID = mediaItemID
        self.appearanceCount = appearanceCount
        self.bestQualityScore = bestQualityScore
        self.updatedAt = updatedAt
    }
}

// MARK: - Index State

struct MediaIndexState: Codable, Hashable, Sendable {
    let mediaItemID: String
    var isIndexed: Bool
    var lastIndexedAt: Date?
    var frameCount: Int

    init(
        mediaItemID: String,
        isIndexed: Bool = false,
        lastIndexedAt: Date? = nil,
        frameCount: Int = 0
    ) {
        self.mediaItemID = mediaItemID
        self.isIndexed = isIndexed
        self.lastIndexedAt = lastIndexedAt
        self.frameCount = frameCount
    }
}
