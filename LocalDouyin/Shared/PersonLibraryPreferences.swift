import Combine
import Foundation

enum PersonLibraryPreferences {
    private static let enabledKey = "person_library_enabled"
    private static let samplingIntervalKey = "face_sampling_interval"
    private static let backgroundIndexingKey = "face_background_indexing_enabled"
    private static let changePublisher = ChangePublisher()

    static var preferencesDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    static var isEnabled: Bool {
        get {
            UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? false
        }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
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

    private static let showProposedInFeedKey = "person_library_show_proposed_in_feed"
    private static let aiNicknameKey = "person_library_ai_nickname_enabled"
    private static let aiBioKey = "person_library_ai_bio_enabled"

    static var showProposedInFeed: Bool {
        get {
            if UserDefaults.standard.object(forKey: showProposedInFeedKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: showProposedInFeedKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: showProposedInFeedKey)
            changePublisher.send()
        }
    }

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
            UserDefaults.standard.set(backend.schemaVersion, forKey: embeddingSchemaKey)
            changePublisher.send()
        }
    }

    static var embeddingSchemaVersion: Int {
        UserDefaults.standard.integer(forKey: embeddingSchemaKey)
    }

    static func needsEmbeddingRebuild(resolvedBackend: FaceEmbeddingBackend) -> Bool {
        embeddingSchemaVersion != resolvedBackend.schemaVersion
    }

    static func markEmbeddingSchemaCurrent(using backend: FaceEmbeddingBackend) {
        UserDefaults.standard.set(backend.schemaVersion, forKey: embeddingSchemaKey)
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

    static func resetMatchingTunablesToDefaults(for backend: FaceEmbeddingBackend) {
        matchThreshold = backend.defaultMatchThreshold
        ambiguousMatchMargin = backend.defaultAmbiguousMatchMargin
        matchPrototypeLimit = defaultMatchPrototypeLimit
    }

    static func applyEmbeddingBackend(_ backend: FaceEmbeddingBackend, resetTunables: Bool = true) {
        embeddingBackend = backend
        if resetTunables {
            resetMatchingTunablesToDefaults(for: backend)
        }
    }
}
