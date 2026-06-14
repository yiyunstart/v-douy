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
    private static let highlightStyleKey = "content_safety_highlight_style"
    private static let confidenceKey = "content_safety_confidence"
    private static let samplingIntervalKey = "content_safety_sampling_interval"
    private static let labelLeaderDistanceKey = "content_safety_label_leader_distance"
    private static let highlightScaleKey = "content_safety_highlight_scale"
    private static let highlightOpacityKey = "content_safety_highlight_opacity"

    private static var didMigrateLegacyEnabled = false
    private static var didMigrateHighlightStyle = false

    static let samplingIntervalRange: ClosedRange<TimeInterval> = 0.2...2.0
    static let defaultSamplingInterval: TimeInterval = 0.5
    static let labelLeaderDistanceRange: ClosedRange<CGFloat> = 40...100
    static let defaultLabelLeaderDistance: CGFloat = 60
    static let highlightScaleRange: ClosedRange<CGFloat> = 0.5...1.5
    static let defaultHighlightScale: CGFloat = 1.0
    static let highlightOpacityRange: ClosedRange<CGFloat> = 0.15...1.0
    static let defaultHighlightOpacity: CGFloat = 1.0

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
        get { highlightStyle == .eyeRings }
        set {
            if newValue {
                highlightStyle = .eyeRings
            } else if highlightStyle == .eyeRings {
                highlightStyle = .none
            }
        }
    }

    static var showBoundingBoxes: Bool {
        get { highlightStyle != .none && highlightStyle != .eyeRings }
        set {
            if newValue {
                if highlightStyle == .none || highlightStyle == .eyeRings {
                    highlightStyle = .auroraGlow
                }
            } else if highlightStyle != .eyeRings {
                highlightStyle = showEyeRings ? .eyeRings : .none
            }
        }
    }

    static var highlightStyle: ContentSafetyHighlightStyle {
        get {
            migrateHighlightStyleIfNeeded()
            guard let raw = UserDefaults.standard.string(forKey: highlightStyleKey) else {
                return .eyeRings
            }
            return ContentSafetyHighlightStyle.resolved(fromStoredRaw: raw)
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: highlightStyleKey)
            changePublisher.send()
        }
    }

    private static func migrateHighlightStyleIfNeeded() {
        guard !didMigrateHighlightStyle else { return }
        didMigrateHighlightStyle = true
        guard UserDefaults.standard.object(forKey: highlightStyleKey) == nil else { return }

        let defaults = UserDefaults.standard
        let rings = defaults.object(forKey: showEyeRingsKey) == nil
            ? true
            : defaults.bool(forKey: showEyeRingsKey)
        let boxes = defaults.bool(forKey: showBoundingBoxesKey)

        if boxes && !rings {
            defaults.set(ContentSafetyHighlightStyle.glassCard.rawValue, forKey: highlightStyleKey)
        } else if !rings && !boxes {
            defaults.set(ContentSafetyHighlightStyle.none.rawValue, forKey: highlightStyleKey)
        } else if boxes && rings {
            defaults.set(ContentSafetyHighlightStyle.flowRibbon.rawValue, forKey: highlightStyleKey)
        } else {
            defaults.set(ContentSafetyHighlightStyle.eyeRings.rawValue, forKey: highlightStyleKey)
        }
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

    static var labelLeaderDistance: CGFloat {
        get {
            let stored = UserDefaults.standard.object(forKey: labelLeaderDistanceKey) as? Double
            let value = stored.map { CGFloat($0) } ?? defaultLabelLeaderDistance
            return min(labelLeaderDistanceRange.upperBound, max(labelLeaderDistanceRange.lowerBound, value))
        }
        set {
            UserDefaults.standard.set(
                Double(min(labelLeaderDistanceRange.upperBound, max(labelLeaderDistanceRange.lowerBound, newValue))),
                forKey: labelLeaderDistanceKey
            )
            changePublisher.send()
        }
    }

    static var highlightScale: CGFloat {
        get {
            let stored = UserDefaults.standard.object(forKey: highlightScaleKey) as? Double
            let value = stored.map { CGFloat($0) } ?? defaultHighlightScale
            return min(highlightScaleRange.upperBound, max(highlightScaleRange.lowerBound, value))
        }
        set {
            UserDefaults.standard.set(
                Double(min(highlightScaleRange.upperBound, max(highlightScaleRange.lowerBound, newValue))),
                forKey: highlightScaleKey
            )
            changePublisher.send()
        }
    }

    static var highlightOpacity: CGFloat {
        get {
            let stored = UserDefaults.standard.object(forKey: highlightOpacityKey) as? Double
            let value = stored.map { CGFloat($0) } ?? defaultHighlightOpacity
            return min(highlightOpacityRange.upperBound, max(highlightOpacityRange.lowerBound, value))
        }
        set {
            UserDefaults.standard.set(
                Double(min(highlightOpacityRange.upperBound, max(highlightOpacityRange.lowerBound, newValue))),
                forKey: highlightOpacityKey
            )
            changePublisher.send()
        }
    }
}
