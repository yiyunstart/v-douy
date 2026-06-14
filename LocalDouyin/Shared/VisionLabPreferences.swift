import Combine
import Foundation

enum VisionLabSamplingMode: String, CaseIterable, Identifiable {
    case standard
    case fine
    case actionML

    var id: String { rawValue }

    /// 动作分类开启时的固定采样率（约 15 fps）。
    static let actionMLInterval: TimeInterval = 1.0 / 15.0

    var interval: TimeInterval {
        switch self {
        case .standard: return 0.5
        case .fine: return 0.33
        case .actionML: return Self.actionMLInterval
        }
    }
}

enum VisionLabVisualTheme: String, CaseIterable, Identifiable {
    case neon
    case minimal
    case cyber

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .neon: return "霓虹"
        case .minimal: return "极简白"
        case .cyber: return "赛博渐变"
        }
    }
}

enum VisionLabBodyEffect: String, CaseIterable, Identifiable {
    case none
    case showcaseAll
    case neonStream
    case chevronRain
    case tripleBeam
    case plasmaRings
    case sparkCascade

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "关闭"
        case .showcaseAll: return "全套"
        case .neonStream: return "霓虹流"
        case .chevronRain: return "箭雨"
        case .tripleBeam: return "三束光"
        case .plasmaRings: return "能量环"
        case .sparkCascade: return "粒子瀑"
        }
    }

    var needsAnimation: Bool {
        self != .none
    }
}

enum VisionLabFaceEffect: String, CaseIterable, Identifiable {
    case none
    case animatedEyeRings
    case sunglasses

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "关闭"
        case .animatedEyeRings: return "动画眼环"
        case .sunglasses: return "墨镜"
        }
    }

    var needsAnimation: Bool {
        self == .animatedEyeRings
    }
}

enum VisionLabFaceRegion: String, CaseIterable, Identifiable {
    case contour
    case eyes
    case eyebrows
    case nose
    case lips

    var id: String { rawValue }

    var settingsTitle: String {
        switch self {
        case .contour: return "脸轮廓"
        case .eyes: return "眼睛"
        case .eyebrows: return "眉毛"
        case .nose: return "鼻子"
        case .lips: return "嘴唇"
        }
    }
}

enum VisionLabTrailJoint: String, CaseIterable, Identifiable {
    case leftWrist
    case rightWrist
    case leftAnkle
    case rightAnkle
    case nose

    var id: String { rawValue }

    var settingsTitle: String {
        switch self {
        case .leftWrist: return "左腕"
        case .rightWrist: return "右腕"
        case .leftAnkle: return "左脚"
        case .rightAnkle: return "右脚"
        case .nose: return "鼻"
        }
    }
}

enum VisionLabPreferences {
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

    private static func double(_ key: String, default defaultValue: Double) -> Double {
        if UserDefaults.standard.object(forKey: key) == nil {
            return defaultValue
        }
        return UserDefaults.standard.double(forKey: key)
    }

    private static func setDouble(_ key: String, _ value: Double) {
        UserDefaults.standard.set(value, forKey: key)
        changePublisher.send()
    }

    // MARK: - Master

    private static let enabledKey = "vision_lab_enabled"

    static var isEnabled: Bool {
        get { bool(enabledKey) }
        set { setBool(enabledKey, newValue) }
    }

    static var shouldRun: Bool { isEnabled && hasAnyLayerEnabled }

    static var hasAnyLayerEnabled: Bool {
        humanRectEnabled || bodySkeletonEnabled || handJointsEnabled || faceLandmarksEnabled
            || jointTrailsEnabled || motionEnergyEnabled || ruleActionsEnabled
            || actionClassifierEnabled || faceEffect != .none || bodyEffect != .none
            || rootRingEnabled
    }

    // MARK: - Sampling

    static let samplingIntervalRange: ClosedRange<TimeInterval> = 0.1...2.0
    static let defaultSamplingInterval: TimeInterval = 0.5

    private static let samplingIntervalKey = "vision_lab_sampling_interval"
    private static let samplingModeKey = "vision_lab_sampling_mode"
    private static let confidenceKey = "vision_lab_confidence"

    static var samplingInterval: TimeInterval {
        get {
            if UserDefaults.standard.object(forKey: samplingIntervalKey) != nil {
                return clampSamplingInterval(double(samplingIntervalKey, default: defaultSamplingInterval))
            }
            guard let raw = UserDefaults.standard.string(forKey: samplingModeKey),
                  let mode = VisionLabSamplingMode(rawValue: raw) else {
                return defaultSamplingInterval
            }
            return clampSamplingInterval(mode.interval)
        }
        set {
            setDouble(samplingIntervalKey, clampSamplingInterval(newValue))
        }
    }

    static func clampSamplingInterval(_ value: TimeInterval) -> TimeInterval {
        min(samplingIntervalRange.upperBound, max(samplingIntervalRange.lowerBound, value))
    }

    /// 旧版预设；新设置请用 `samplingInterval`。
    static var samplingMode: VisionLabSamplingMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: samplingModeKey),
                  let mode = VisionLabSamplingMode(rawValue: raw) else {
                return .standard
            }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: samplingModeKey)
            changePublisher.send()
        }
    }

    static var effectiveSamplingInterval: TimeInterval {
        if actionClassifierEnabled {
            return VisionLabSamplingMode.actionMLInterval
        }
        return samplingInterval
    }

    static var detectionConfidence: Float {
        get { float(confidenceKey, default: 0.25) }
        set { setFloat(confidenceKey, min(0.95, max(0.05, newValue))) }
    }

    // MARK: - Detection layers

    private static let humanRectKey = "vision_lab_human_rect"
    private static let bodySkeletonKey = "vision_lab_body_skeleton"
    private static let handJointsKey = "vision_lab_hand_joints"
    private static let faceLandmarksKey = "vision_lab_face_landmarks"

    static var humanRectEnabled: Bool {
        get { bool(humanRectKey, default: true) }
        set { setBool(humanRectKey, newValue) }
    }

    static var bodySkeletonEnabled: Bool {
        get { bool(bodySkeletonKey, default: true) }
        set { setBool(bodySkeletonKey, newValue) }
    }

    static var handJointsEnabled: Bool {
        get { bool(handJointsKey, default: true) }
        set { setBool(handJointsKey, newValue) }
    }

    static var faceLandmarksEnabled: Bool {
        get { bool(faceLandmarksKey, default: true) }
        set { setBool(faceLandmarksKey, newValue) }
    }

    static func isFaceRegionEnabled(_ region: VisionLabFaceRegion) -> Bool {
        bool("vision_lab_face_\(region.rawValue)", default: true)
    }

    static func setFaceRegionEnabled(_ region: VisionLabFaceRegion, enabled: Bool) {
        setBool("vision_lab_face_\(region.rawValue)", enabled)
    }

    static var needsHumanRectangles: Bool { shouldRun && humanRectEnabled }
    static var needsBodyPose: Bool {
        shouldRun && (bodySkeletonEnabled || jointTrailsEnabled || motionEnergyEnabled
            || ruleActionsEnabled || actionClassifierEnabled || bodyEffect != .none
            || rootRingEnabled)
    }
    static var needsHandPose: Bool { shouldRun && handJointsEnabled }
    static var needsFaceLandmarks: Bool { shouldRun && (faceLandmarksEnabled || faceEffect != .none) }

    // MARK: - Face effects

    private static let faceEffectKey = "vision_lab_face_effect"

    static var faceEffect: VisionLabFaceEffect {
        get {
            guard let raw = UserDefaults.standard.string(forKey: faceEffectKey),
                  let effect = VisionLabFaceEffect(rawValue: raw) else {
                return .none
            }
            return effect
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: faceEffectKey)
            changePublisher.send()
        }
    }

    // MARK: - Body effects

    private static let bodyEffectKey = "vision_lab_body_effect"

    static var bodyEffect: VisionLabBodyEffect {
        get {
            guard let raw = UserDefaults.standard.string(forKey: bodyEffectKey),
                  let effect = VisionLabBodyEffect(rawValue: raw) else {
                return .none
            }
            return effect
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: bodyEffectKey)
            changePublisher.send()
        }
    }

    static let rootRingSizeScaleRange: ClosedRange<Double> = 0.5...4.0
    static let defaultRootRingSizeScale: Double = 2.0
    static let rootRingPulseSpeedRange: ClosedRange<Double> = 0.25...4.0
    static let defaultRootRingPulseSpeed: Double = 1.0

    private static let rootRingSizeScaleKey = "vision_lab_root_ring_size_scale"
    private static let rootRingPulseSpeedKey = "vision_lab_root_ring_pulse_speed"

    /// 根部圆环相对骨架估算尺寸的放大倍数（默认 2×）。
    static var rootRingSizeScale: Double {
        get {
            clampRootRingSizeScale(double(rootRingSizeScaleKey, default: defaultRootRingSizeScale))
        }
        set {
            setDouble(rootRingSizeScaleKey, clampRootRingSizeScale(newValue))
        }
    }

    /// 根部圆环脉冲 / 虚线流动速度倍率。
    static var rootRingPulseSpeed: Double {
        get {
            clampRootRingPulseSpeed(double(rootRingPulseSpeedKey, default: defaultRootRingPulseSpeed))
        }
        set {
            setDouble(rootRingPulseSpeedKey, clampRootRingPulseSpeed(newValue))
        }
    }

    static func clampRootRingSizeScale(_ value: Double) -> Double {
        min(rootRingSizeScaleRange.upperBound, max(rootRingSizeScaleRange.lowerBound, value))
    }

    static func clampRootRingPulseSpeed(_ value: Double) -> Double {
        min(rootRingPulseSpeedRange.upperBound, max(rootRingPulseSpeedRange.lowerBound, value))
    }

    static let bodyArrowShoulderOutwardRange: ClosedRange<Double> = 0...1.5
    static let defaultBodyArrowShoulderOutward: Double = 0.5
    static let bodyArrowRootReachRange: ClosedRange<Double> = 0.3...1.0
    static let defaultBodyArrowRootReach: Double = 1.0
    static let bodyArrowRootVerticalOffsetRange: ClosedRange<Double> = -0.5...0.5
    static let defaultBodyArrowRootVerticalOffset: Double = 0

    private static let bodyArrowShoulderOutwardKey = "vision_lab_body_arrow_shoulder_outward"
    private static let bodyArrowRootReachKey = "vision_lab_body_arrow_root_reach"
    private static let bodyArrowRootVerticalOffsetKey = "vision_lab_body_arrow_root_vertical_offset"

    /// 肩部起点外扩，相对「肩→颈」距离的倍数。
    static var bodyArrowShoulderOutwardFactor: Double {
        get {
            clampBodyArrowShoulderOutward(double(bodyArrowShoulderOutwardKey, default: defaultBodyArrowShoulderOutward))
        }
        set {
            setDouble(bodyArrowShoulderOutwardKey, clampBodyArrowShoulderOutward(newValue))
        }
    }

    /// 箭头沿路径到达 root 的比例（1.0 = 顶到 root）。
    static var bodyArrowRootReachFactor: Double {
        get {
            clampBodyArrowRootReach(double(bodyArrowRootReachKey, default: defaultBodyArrowRootReach))
        }
        set {
            setDouble(bodyArrowRootReachKey, clampBodyArrowRootReach(newValue))
        }
    }

    /// root 上下偏移，相对「颈→根」距离的倍数（正值向下）。
    static var bodyArrowRootVerticalOffset: Double {
        get {
            clampBodyArrowRootVerticalOffset(double(bodyArrowRootVerticalOffsetKey, default: defaultBodyArrowRootVerticalOffset))
        }
        set {
            setDouble(bodyArrowRootVerticalOffsetKey, clampBodyArrowRootVerticalOffset(newValue))
        }
    }

    static func clampBodyArrowShoulderOutward(_ value: Double) -> Double {
        min(bodyArrowShoulderOutwardRange.upperBound, max(bodyArrowShoulderOutwardRange.lowerBound, value))
    }

    static func clampBodyArrowRootReach(_ value: Double) -> Double {
        min(bodyArrowRootReachRange.upperBound, max(bodyArrowRootReachRange.lowerBound, value))
    }

    static func clampBodyArrowRootVerticalOffset(_ value: Double) -> Double {
        min(bodyArrowRootVerticalOffsetRange.upperBound, max(bodyArrowRootVerticalOffsetRange.lowerBound, value))
    }

    static var bodyTorsoEffectsNeedAnimation: Bool {
        bodyEffect.needsAnimation || rootRingEnabled
    }

    private static let rootRingEnabledKey = "vision_lab_root_ring_enabled"

    /// 根部脉冲圆环（与躯干箭头独立开关）。
    static var rootRingEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: rootRingEnabledKey) == nil {
                return bodyEffect != .none
            }
            return bool(rootRingEnabledKey)
        }
        set { setBool(rootRingEnabledKey, newValue) }
    }

    // MARK: - Motion

    private static let jointTrailsKey = "vision_lab_joint_trails"
    private static let motionEnergyKey = "vision_lab_motion_energy"
    private static let ruleActionsKey = "vision_lab_rule_actions"

    static var jointTrailsEnabled: Bool {
        get { bool(jointTrailsKey, default: true) }
        set { setBool(jointTrailsKey, newValue) }
    }

    static var motionEnergyEnabled: Bool {
        get { bool(motionEnergyKey, default: true) }
        set { setBool(motionEnergyKey, newValue) }
    }

    static var ruleActionsEnabled: Bool {
        get { bool(ruleActionsKey, default: true) }
        set { setBool(ruleActionsKey, newValue) }
    }

    static func isTrailJointEnabled(_ joint: VisionLabTrailJoint) -> Bool {
        bool("vision_lab_trail_\(joint.rawValue)", default: true)
    }

    static func setTrailJointEnabled(_ joint: VisionLabTrailJoint, enabled: Bool) {
        setBool("vision_lab_trail_\(joint.rawValue)", enabled)
    }

    static var trailPointCount: Int { 20 }

    // MARK: - Create ML

    private static let actionClassifierKey = "vision_lab_action_classifier"
    private static let actionTop3Key = "vision_lab_action_top3"

    static var actionClassifierEnabled: Bool {
        get { bool(actionClassifierKey) }
        set { setBool(actionClassifierKey, newValue) }
    }

    static var actionShowTop3: Bool {
        get { bool(actionTop3Key, default: true) }
        set { setBool(actionTop3Key, newValue) }
    }

    // MARK: - Appearance

    private static let themeKey = "vision_lab_theme"
    private static let showLabelsKey = "vision_lab_show_labels"
    private static let showConfidenceKey = "vision_lab_show_confidence"
    private static let beatSyncKey = "vision_lab_beat_sync"
    private static let interpolationKey = "vision_lab_interpolation"

    static var visualTheme: VisionLabVisualTheme {
        get {
            guard let raw = UserDefaults.standard.string(forKey: themeKey),
                  let theme = VisionLabVisualTheme(rawValue: raw) else {
                return .neon
            }
            return theme
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: themeKey)
            changePublisher.send()
        }
    }

    static var showJointLabels: Bool {
        get { bool(showLabelsKey) }
        set { setBool(showLabelsKey, newValue) }
    }

    static var showConfidence: Bool {
        get { bool(showConfidenceKey, default: true) }
        set { setBool(showConfidenceKey, newValue) }
    }

    static var beatSyncEnabled: Bool {
        get { bool(beatSyncKey, default: true) }
        set { setBool(beatSyncKey, newValue) }
    }

    static var interpolationEnabled: Bool {
        get { bool(interpolationKey, default: true) }
        set { setBool(interpolationKey, newValue) }
    }

    // MARK: - Presets

    static func enableFullPreview() {
        isEnabled = true
        humanRectEnabled = true
        bodySkeletonEnabled = true
        handJointsEnabled = true
        faceLandmarksEnabled = true
        jointTrailsEnabled = true
        motionEnergyEnabled = true
        ruleActionsEnabled = true
        actionClassifierEnabled = true
        for region in VisionLabFaceRegion.allCases {
            setFaceRegionEnabled(region, enabled: true)
        }
        faceEffect = .animatedEyeRings
        bodyEffect = .showcaseAll
        rootRingEnabled = true
        changePublisher.send()
    }

    static func resetToDefaults() {
        isEnabled = false
        samplingInterval = defaultSamplingInterval
        detectionConfidence = 0.25
        visualTheme = .neon
        rootRingSizeScale = defaultRootRingSizeScale
        rootRingPulseSpeed = defaultRootRingPulseSpeed
        bodyArrowShoulderOutwardFactor = defaultBodyArrowShoulderOutward
        bodyArrowRootReachFactor = defaultBodyArrowRootReach
        bodyArrowRootVerticalOffset = defaultBodyArrowRootVerticalOffset
        rootRingEnabled = false
        changePublisher.send()
    }
}
