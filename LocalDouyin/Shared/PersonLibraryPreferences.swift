import Combine
import Foundation

enum PersonLibraryPreferences {
    private static let enabledKey = "person_library_enabled"
    private static let portraitCachingKey = "person_library_portrait_caching_enabled"
    private static let faceRecognitionKey = "person_library_face_recognition_enabled"
    private static let samplingIntervalKey = "face_sampling_interval"
    private static let backgroundIndexingKey = "face_background_indexing_enabled"
    private static let changePublisher = ChangePublisher()

    static var preferencesDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    /// 人员库总开关：头像缓存或人脸识别任一开启即为 true。
    static var isEnabled: Bool {
        get {
            portraitCachingEnabled || faceRecognitionEnabled
        }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if newValue {
                if UserDefaults.standard.object(forKey: portraitCachingKey) == nil {
                    portraitCachingEnabled = true
                }
                if UserDefaults.standard.object(forKey: faceRecognitionKey) == nil {
                    faceRecognitionEnabled = true
                }
            } else {
                portraitCachingEnabled = false
                faceRecognitionEnabled = false
            }
            changePublisher.send()
        }
    }

    /// 阶段一：抽帧检测并缓存展示头像裁切（全库 / 播放采样）。
    static var portraitCachingEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: portraitCachingKey) != nil {
                return UserDefaults.standard.bool(forKey: portraitCachingKey)
            }
            return UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? false
        }
        set {
            UserDefaults.standard.set(newValue, forKey: portraitCachingKey)
            UserDefaults.standard.set(newValue || faceRecognitionEnabled, forKey: enabledKey)
            changePublisher.send()
        }
    }

    /// 阶段二：基于已裁头像（或同帧裁切）做人脸 Re-ID 与跨视频归并。
    static var faceRecognitionEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: faceRecognitionKey) != nil {
                return UserDefaults.standard.bool(forKey: faceRecognitionKey)
            }
            return UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? false
        }
        set {
            UserDefaults.standard.set(newValue, forKey: faceRecognitionKey)
            UserDefaults.standard.set(portraitCachingEnabled || newValue, forKey: enabledKey)
            changePublisher.send()
        }
    }

    static var faceSamplingInterval: TimeInterval {
        get {
            let stored = UserDefaults.standard.object(forKey: samplingIntervalKey) as? Double
            return stored ?? 4.0
        }
        set {
            UserDefaults.standard.set(newValue, forKey: samplingIntervalKey)
            changePublisher.send()
        }
    }

    static var backgroundIndexingEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: backgroundIndexingKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: backgroundIndexingKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: backgroundIndexingKey)
            changePublisher.send()
        }
    }

    private static let aiNicknameKey = "person_library_ai_nickname_enabled"
    private static let aiBioKey = "person_library_ai_bio_enabled"

    static var aiNicknameEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: aiNicknameKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: aiNicknameKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: aiNicknameKey)
            changePublisher.send()
        }
    }

    static var aiBioEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: aiBioKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: aiBioKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: aiBioKey)
            changePublisher.send()
        }
    }

    private static let danmakuEnabledKey = "person_library_danmaku_enabled"

    /// 播放页人物弹幕；关闭后不再飞出弹幕。
    static var danmakuEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: danmakuEnabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: danmakuEnabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: danmakuEnabledKey)
            changePublisher.send()
        }
    }

    // MARK: - Embedding 后端

    private static let embeddingBackendKey = "person_library_embedding_backend"
    private static let embeddingSchemaKey = "person_library_embedding_schema_version"

    static var embeddingBackend: FaceEmbeddingBackend {
        get {
            guard let raw = UserDefaults.standard.string(forKey: embeddingBackendKey),
                  let backend = FaceEmbeddingBackend(rawValue: raw) else {
                return .arcFace
            }
            return backend.supportsPersonLibrary ? backend : .arcFace
        }
        set {
            let backend = newValue.supportsPersonLibrary ? newValue : .arcFace
            UserDefaults.standard.set(backend.rawValue, forKey: embeddingBackendKey)
            UserDefaults.standard.set(
                FaceEmbeddingService.schemaVersion(for: backend),
                forKey: embeddingSchemaKey
            )
            changePublisher.send()
        }
    }

    static var embeddingSchemaVersion: Int {
        UserDefaults.standard.integer(forKey: embeddingSchemaKey)
    }

    static func needsEmbeddingRebuild(resolvedBackend: FaceEmbeddingBackend) -> Bool {
        embeddingSchemaVersion != FaceEmbeddingService.schemaVersion(for: resolvedBackend)
    }

    static func markEmbeddingSchemaCurrent(using backend: FaceEmbeddingBackend) {
        UserDefaults.standard.set(
            FaceEmbeddingService.schemaVersion(for: backend),
            forKey: embeddingSchemaKey
        )
    }

    // MARK: - 聚类 / 合并阈值

    static func defaultMatchThreshold(for backend: FaceEmbeddingBackend) -> Float {
        backend.defaultMatchThreshold
    }

    static func defaultAmbiguousMatchMargin(for backend: FaceEmbeddingBackend) -> Float {
        backend.defaultAmbiguousMatchMargin
    }
    static let defaultMatchPrototypeLimit = 5

    private static let matchThresholdKey = "person_library_match_threshold"
    private static let ambiguousMatchMarginKey = "person_library_ambiguous_match_margin"
    private static let matchPrototypeLimitKey = "person_library_match_prototype_limit"

    /// 余弦距离上限；越小越不易误合并（宁可多分人）。
    static var matchThreshold: Float {
        get {
            guard UserDefaults.standard.object(forKey: matchThresholdKey) != nil else {
                return embeddingBackend.defaultMatchThreshold
            }
            return UserDefaults.standard.float(forKey: matchThresholdKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: matchThresholdKey)
            changePublisher.send()
        }
    }

    /// 最佳与次佳候选距离差低于此值时新建 Person；0 表示关闭歧义保护。
    static var ambiguousMatchMargin: Float {
        get {
            guard UserDefaults.standard.object(forKey: ambiguousMatchMarginKey) != nil else {
                return embeddingBackend.defaultAmbiguousMatchMargin
            }
            return UserDefaults.standard.float(forKey: ambiguousMatchMarginKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: ambiguousMatchMarginKey)
            changePublisher.send()
        }
    }

    /// 每人参与 Gallery 匹配的脸图原型数量上限。
    static var matchPrototypeLimit: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: matchPrototypeLimitKey)
            return stored > 0 ? stored : defaultMatchPrototypeLimit
        }
        set {
            UserDefaults.standard.set(newValue, forKey: matchPrototypeLimitKey)
            changePublisher.send()
        }
    }

    static func applyEmbeddingBackend(_ backend: FaceEmbeddingBackend, resetTunables: Bool = true) {
        embeddingBackend = backend
        if resetTunables {
            resetMatchingTunablesToDefaults(for: backend)
        }
    }

    // MARK: - v2 索引与匹配

    private static let videoIndexingModeKey = "person_library_video_indexing_mode"
    private static let matchThresholdHighKey = "person_library_match_threshold_high"
    private static let matchThresholdLowKey = "person_library_match_threshold_low"
    private static let rerankQualityLambdaKey = "person_library_rerank_quality_lambda"
    private static let searchTopKKey = "person_library_search_top_k"

    static var videoIndexingMode: VideoIndexingMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: videoIndexingModeKey),
                  let mode = VideoIndexingMode(rawValue: raw) else {
                return .auto
            }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: videoIndexingModeKey)
            changePublisher.send()
        }
    }

    /// 高置信自动归并（余弦距离）。
    static var matchThresholdHigh: Float {
        get {
            guard UserDefaults.standard.object(forKey: matchThresholdHighKey) != nil else {
                return 0.32
            }
            return UserDefaults.standard.float(forKey: matchThresholdHighKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: matchThresholdHighKey)
            changePublisher.send()
        }
    }

    /// proposed 带上限（余弦距离）。
    static var matchThresholdLow: Float {
        get {
            guard UserDefaults.standard.object(forKey: matchThresholdLowKey) != nil else {
                return max(matchThresholdHigh, 0.45)
            }
            return UserDefaults.standard.float(forKey: matchThresholdLowKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: matchThresholdLowKey)
            changePublisher.send()
        }
    }

    static var rerankQualityLambda: Float {
        get {
            guard UserDefaults.standard.object(forKey: rerankQualityLambdaKey) != nil else {
                return 0.05
            }
            return UserDefaults.standard.float(forKey: rerankQualityLambdaKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: rerankQualityLambdaKey)
            changePublisher.send()
        }
    }

    static var searchTopK: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: searchTopKKey)
            return stored > 0 ? stored : 32
        }
        set {
            UserDefaults.standard.set(newValue, forKey: searchTopKKey)
            changePublisher.send()
        }
    }

    private static let bruteForceThresholdKey = "person_library_brute_force_threshold"
    private static let hnswMKey = "person_library_hnsw_m"
    private static let hnswEfConstructionKey = "person_library_hnsw_ef_construction"
    private static let hnswEfSearchKey = "person_library_hnsw_ef_search"
    private static let faceDetectorKey = "person_library_face_detector"

    static var bruteForceThreshold: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: bruteForceThresholdKey)
            return stored > 0 ? stored : 256
        }
        set {
            UserDefaults.standard.set(newValue, forKey: bruteForceThresholdKey)
            changePublisher.send()
        }
    }

    static var hnswM: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: hnswMKey)
            return stored > 0 ? stored : 16
        }
        set {
            UserDefaults.standard.set(newValue, forKey: hnswMKey)
            changePublisher.send()
        }
    }

    static var hnswEfConstruction: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: hnswEfConstructionKey)
            return stored > 0 ? stored : 200
        }
        set {
            UserDefaults.standard.set(newValue, forKey: hnswEfConstructionKey)
            changePublisher.send()
        }
    }

    static var hnswEfSearch: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: hnswEfSearchKey)
            return stored > 0 ? stored : 64
        }
        set {
            UserDefaults.standard.set(newValue, forKey: hnswEfSearchKey)
            changePublisher.send()
        }
    }

    static var faceDetector: FaceDetectorKind {
        get {
            guard let raw = UserDefaults.standard.string(forKey: faceDetectorKey),
                  let kind = FaceDetectorKind(rawValue: raw) else {
                return .vision
            }
            if kind == .scrfd10g, !experimentalBuffaloLEnabled {
                return .scrfd
            }
            return kind
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: faceDetectorKey)
            changePublisher.send()
        }
    }

    // MARK: - buffalo_l 实验套件

    private static let experimentalBuffaloLKey = "person_library_experimental_buffalo_l"
    private static let experimentalBuffaloLLandmarksKey = "person_library_experimental_buffalo_l_landmarks"
    private static let experimentalBuffaloLGenderAgeKey = "person_library_experimental_buffalo_l_genderage"

    /// 启用 InsightFace buffalo_l 完整实验管线（det_10g · 106 点 · 性别年龄）。
    static var experimentalBuffaloLEnabled: Bool {
        get {
            UserDefaults.standard.bool(forKey: experimentalBuffaloLKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: experimentalBuffaloLKey)
            if !newValue, faceDetector == .scrfd10g {
                faceDetector = .scrfd
            }
            changePublisher.send()
        }
    }

    /// 实验：用 2d106det 关键点改善对齐（不影响 embedding schema）。
    static var experimentalBuffaloLLandmarksEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: experimentalBuffaloLLandmarksKey) == nil {
                return experimentalBuffaloLEnabled
            }
            return UserDefaults.standard.bool(forKey: experimentalBuffaloLLandmarksKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: experimentalBuffaloLLandmarksKey)
            changePublisher.send()
        }
    }

    /// 实验：对齐后估计性别 / 年龄（仅诊断，不参与 Re-ID）。
    static var experimentalBuffaloLGenderAgeEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: experimentalBuffaloLGenderAgeKey) == nil {
                return experimentalBuffaloLEnabled
            }
            return UserDefaults.standard.bool(forKey: experimentalBuffaloLGenderAgeKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: experimentalBuffaloLGenderAgeKey)
            changePublisher.send()
        }
    }

    static func resetMatchingTunablesToDefaults(for backend: FaceEmbeddingBackend) {
        if backend == .arcFace, ArcFaceEmbeddingEngine.shared.activeVariant == .r50 {
            matchThreshold = ArcFaceEmbeddingEngine.Variant.r50.defaultMatchThreshold
            matchThresholdHigh = ArcFaceEmbeddingEngine.Variant.r50.defaultMatchThresholdHigh
            matchThresholdLow = ArcFaceEmbeddingEngine.Variant.r50.defaultMatchThresholdLow
        } else {
            matchThreshold = backend.defaultMatchThreshold
            matchThresholdHigh = 0.32
            matchThresholdLow = 0.45
        }
        ambiguousMatchMargin = backend.defaultAmbiguousMatchMargin
        matchPrototypeLimit = defaultMatchPrototypeLimit
        rerankQualityLambda = 0.05
        searchTopK = 32
        bruteForceThreshold = 256
        hnswM = 16
        hnswEfConstruction = 200
        hnswEfSearch = 64
    }
}
