import Combine
import Foundation

enum ContentSafetyPreferences {
    private static let changePublisher = ChangePublisher()

    static var preferencesDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    private static func bool(_ key: String, default defaultValue: Bool = false) -> Bool {
        if UserDefaults.standard.object(forKey: key) == nil {
            return defaultValue
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    private static func setBool(_ key: String, _ value: Bool) {
        UserDefaults.standard.set(value, forKey: key)
        changePublisher.send()
    }

    private static func float(_ key: String, default defaultValue: Float) -> Float {
        if UserDefaults.standard.object(forKey: key) == nil {
            return defaultValue
        }
        return UserDefaults.standard.float(forKey: key)
    }

    private static func setFloat(_ key: String, _ value: Float) {
        UserDefaults.standard.set(value, forKey: key)
        changePublisher.send()
    }

    private static let legacyEnabledKey = "content_safety_nsfw_enabled"
    private static let legacyYoloEnabledKey = "content_safety_yolo_small_enabled"
    private static let nudeNetEnabledKey = "content_safety_nudenet_enabled"
    private static let nudeNetClassEnabledKeyPrefix = "content_safety_nudenet_class_"
    private static let showLabelsKey = "content_safety_show_labels"
    private static let showEyeRingsKey = "content_safety_show_eye_rings"
    private static let showBoundingBoxesKey = "content_safety_show_bounding_boxes"
    private static let confidenceKey = "content_safety_confidence"
    private static let samplingIntervalKey = "content_safety_sampling_interval"

    private static var didMigrateLegacyEnabled = false

    static let samplingIntervalRange: ClosedRange<TimeInterval> = 0.2...2.0
    static let defaultSamplingInterval: TimeInterval = 0.5

    private static func migrateLegacyEnabledIfNeeded() {
        guard !didMigrateLegacyEnabled else { return }
        didMigrateLegacyEnabled = true

        let defaults = UserDefaults.standard
        guard defaults.object(forKey: nudeNetEnabledKey) == nil else { return }

        if defaults.object(forKey: legacyYoloEnabledKey) != nil {
            defaults.set(defaults.bool(forKey: legacyYoloEnabledKey), forKey: nudeNetEnabledKey)
            return
        }

        if defaults.object(forKey: legacyEnabledKey) != nil {
            defaults.set(defaults.bool(forKey: legacyEnabledKey), forKey: nudeNetEnabledKey)
        }
    }

    static var nudeNetEnabled: Bool {
        get {
            migrateLegacyEnabledIfNeeded()
            return bool(nudeNetEnabledKey)
        }
        set { setBool(nudeNetEnabledKey, newValue) }
    }

    static var shouldRun: Bool {
        nudeNetEnabled && hasAnyNudeNetClassEnabled
    }

    static var hasAnyNudeNetClassEnabled: Bool {
        NudeNetClassLabels.ordered.contains { isNudeNetClassEnabled($0) }
    }

    static func isNudeNetClassEnabled(_ label: String) -> Bool {
        bool(nudeNetClassKey(label), default: true)
    }

    static func setNudeNetClassEnabled(_ label: String, _ enabled: Bool) {
        setBool(nudeNetClassKey(label), enabled)
    }

    static func setAllNudeNetClassesEnabled(_ enabled: Bool) {
        for label in NudeNetClassLabels.ordered {
            setNudeNetClassEnabled(label, enabled)
        }
    }

    private static func nudeNetClassKey(_ label: String) -> String {
        nudeNetClassEnabledKeyPrefix + label
    }

    /// 兼容旧设置页绑定。
    static var isEnabled: Bool {
        get { shouldRun }
        set { nudeNetEnabled = newValue }
    }

    static var showLabels: Bool {
        get { bool(showLabelsKey, default: true) }
        set { setBool(showLabelsKey, newValue) }
    }

    static var showEyeRings: Bool {
        get { bool(showEyeRingsKey, default: true) }
        set { setBool(showEyeRingsKey, newValue) }
    }

    static var showBoundingBoxes: Bool {
        get { bool(showBoundingBoxesKey, default: false) }
        set { setBool(showBoundingBoxesKey, newValue) }
    }

    static var detectionConfidence: Float {
        get { float(confidenceKey, default: 0.35) }
        set { setFloat(confidenceKey, min(0.95, max(0.05, newValue))) }
    }

    static var samplingInterval: TimeInterval {
        get {
            let stored = UserDefaults.standard.object(forKey: samplingIntervalKey) as? Double
            let value = stored ?? defaultSamplingInterval
            return min(samplingIntervalRange.upperBound, max(samplingIntervalRange.lowerBound, value))
        }
        set {
            UserDefaults.standard.set(
                min(samplingIntervalRange.upperBound, max(samplingIntervalRange.lowerBound, newValue)),
                forKey: samplingIntervalKey
            )
            changePublisher.send()
        }
    }
}
