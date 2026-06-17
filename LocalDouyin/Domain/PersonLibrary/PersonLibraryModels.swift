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

/// v2 视频索引策略。
enum VideoIndexingPolicy {
    static let maxSampleFramesPerVideo = 12
    /// 阶段一仅缓存头像时抽帧更少，加快全库扫一遍。
    static let portraitOnlyMaxSampleFramesPerVideo = 6
    static let maxPersonsPerVideo = 5
    static let maxFacesPerFrame = 3
    static let maxKeptPortraitsPerPersonPerVideo = 1
    static let minTrackBuckets = 1
    static let minScreenTimeSeconds: TimeInterval = 2
    static let minCaptureQuality: Float = 0.30
    static let minFaceWidthFractionOfShortEdge: Float = 0.035
    static let maxPoseDegrees: Float = 30
    /// 单帧入库最低质量（无跨帧 track 时）。
    static let minSingleFrameQuality: Float = 0.32
    static let maxMissingLandmarks = 1
    static let sameFrameIoUDedupe: CGFloat = 0.5
    static let trackMatchThreshold: Float = 0.42
    static let trackIoUMin: CGFloat = 0.2
    static let clusterMatchThreshold: Float = 0.40
    static let autoSingleFaceRatio: Float = 0.7
    static let hdbscanMinClusterSize = 1
    static let hdbscanMinSamples = 1

    static var indexingMode: VideoIndexingMode {
        PersonLibraryPreferences.videoIndexingMode
    }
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
    var alignedChipPath: String?
    var poseYaw: Float?
    var posePitch: Float?
    var blurScore: Float?
    var qualityComposite: Float?
    var screenTime: TimeInterval?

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
        confirmationStatus: FaceConfirmationStatus = .confirmed,
        isAvatarLocked: Bool = false,
        createdAt: Date = Date(),
        alignedChipPath: String? = nil,
        poseYaw: Float? = nil,
        posePitch: Float? = nil,
        blurScore: Float? = nil,
        qualityComposite: Float? = nil,
        screenTime: TimeInterval? = nil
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
        self.alignedChipPath = alignedChipPath
        self.poseYaw = poseYaw
        self.posePitch = posePitch
        self.blurScore = blurScore
        self.qualityComposite = qualityComposite
        self.screenTime = screenTime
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
    let portraitCachedCount: Int
    let indexedCount: Int
    let totalCount: Int
    let pendingQueueCount: Int

    init(
        portraitCachedCount: Int = 0,
        indexedCount: Int,
        totalCount: Int,
        pendingQueueCount: Int
    ) {
        self.portraitCachedCount = portraitCachedCount
        self.indexedCount = indexedCount
        self.totalCount = totalCount
        self.pendingQueueCount = pendingQueueCount
    }

    func fractionComplete(portraitStageEnabled: Bool, recognitionStageEnabled: Bool) -> Double {
        guard totalCount > 0 else { return 1 }
        var parts: [Double] = []
        if portraitStageEnabled {
            parts.append(Double(portraitCachedCount) / Double(totalCount))
        }
        if recognitionStageEnabled {
            parts.append(Double(indexedCount) / Double(totalCount))
        }
        guard !parts.isEmpty else { return 1 }
        return parts.reduce(0, +) / Double(parts.count)
    }

    var fractionComplete: Double {
        fractionComplete(portraitStageEnabled: true, recognitionStageEnabled: true)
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
    /// 阶段一：展示头像裁切已缓存。
    var portraitCached: Bool
    var lastIndexedAt: Date?
    var frameCount: Int
    var personCount: Int
    var indexingMode: String?
    var indexingPath: String?

    init(
        mediaItemID: String,
        isIndexed: Bool = false,
        portraitCached: Bool = false,
        lastIndexedAt: Date? = nil,
        frameCount: Int = 0,
        personCount: Int = 0,
        indexingMode: String? = nil,
        indexingPath: String? = nil
    ) {
        self.mediaItemID = mediaItemID
        self.isIndexed = isIndexed
        self.portraitCached = portraitCached
        self.lastIndexedAt = lastIndexedAt
        self.frameCount = frameCount
        self.personCount = personCount
        self.indexingMode = indexingMode
        self.indexingPath = indexingPath
    }
}
