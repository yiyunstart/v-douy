import Combine
import Foundation
import UIKit

enum AudioAnalysisPreferences {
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

    private static let enabledKey = "audio_analysis_enabled"

    static var isEnabled: Bool {
        get { bool(enabledKey) }
        set { setBool(enabledKey, newValue) }
    }

    static var shouldRunAnalysis: Bool { isEnabled }

    // MARK: - Visual

    private static let spectrumKey = "audio_analysis_spectrum"
    private static let beatPulseKey = "audio_analysis_beat_pulse"
    private static let edgeBreathingKey = "audio_analysis_edge_breathing"
    private static let energyMarkersKey = "audio_analysis_energy_markers"
    private static let bpmTagKey = "audio_analysis_bpm_tag"

    static var spectrumBarsEnabled: Bool {
        get { bool(spectrumKey, default: true) }
        set { setBool(spectrumKey, newValue) }
    }

    static var beatPulseEnabled: Bool {
        get { bool(beatPulseKey, default: true) }
        set { setBool(beatPulseKey, newValue) }
    }

    static var edgeBreathingLightEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: edgeBreathingKey) == nil,
               UserDefaults.standard.object(forKey: "audio_analysis_bass_shake") != nil {
                return UserDefaults.standard.bool(forKey: "audio_analysis_bass_shake")
            }
            return bool(edgeBreathingKey, default: true)
        }
        set { setBool(edgeBreathingKey, newValue) }
    }

    private static let edgeBreathingSizeKey = "audio_analysis_edge_breathing_size"
    private static let edgeBreathingRedKey = "audio_analysis_edge_breathing_red"
    private static let edgeBreathingGreenKey = "audio_analysis_edge_breathing_green"
    private static let edgeBreathingBlueKey = "audio_analysis_edge_breathing_blue"

    /// 边缘呼吸灯宽度倍率（0.25…3.0），1.0 为默认。
    static var edgeBreathingSizeScale: Double {
        get {
            let stored = double(edgeBreathingSizeKey, default: defaultEdgeBreathingSizeScale)
            return min(maximumEdgeBreathingSizeScale, max(minimumEdgeBreathingSizeScale, stored))
        }
        set {
            setDouble(
                edgeBreathingSizeKey,
                min(maximumEdgeBreathingSizeScale, max(minimumEdgeBreathingSizeScale, newValue))
            )
        }
    }

    static let defaultEdgeBreathingSizeScale: Double = 1.0
    static let minimumEdgeBreathingSizeScale: Double = 0.25
    static let maximumEdgeBreathingSizeScale: Double = 3.0

    static var edgeBreathingColor: UIColor {
        get {
            guard UserDefaults.standard.object(forKey: edgeBreathingRedKey) != nil else {
                return defaultEdgeBreathingColor
            }
            let red = UserDefaults.standard.double(forKey: edgeBreathingRedKey)
            let green = UserDefaults.standard.double(forKey: edgeBreathingGreenKey)
            let blue = UserDefaults.standard.double(forKey: edgeBreathingBlueKey)
            return UIColor(red: red, green: green, blue: blue, alpha: 1)
        }
        set {
            var red: CGFloat = 0
            var green: CGFloat = 0
            var blue: CGFloat = 0
            var alpha: CGFloat = 0
            newValue.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            UserDefaults.standard.set(Double(red), forKey: edgeBreathingRedKey)
            UserDefaults.standard.set(Double(green), forKey: edgeBreathingGreenKey)
            UserDefaults.standard.set(Double(blue), forKey: edgeBreathingBlueKey)
            changePublisher.send()
        }
    }

    static var defaultEdgeBreathingColor: UIColor { .white }

    static var energyMarkersEnabled: Bool {
        get { bool(energyMarkersKey, default: true) }
        set { setBool(energyMarkersKey, newValue) }
    }

    static var bpmTagEnabled: Bool {
        get { bool(bpmTagKey, default: true) }
        set { setBool(bpmTagKey, newValue) }
    }

    // MARK: - Integration

    private static let danmakuEnergyKey = "audio_analysis_danmaku_energy"
    private static let speechDanmakuKey = "audio_analysis_speech_danmaku"

    static var danmakuEnergySyncEnabled: Bool {
        get { bool(danmakuEnergyKey, default: true) }
        set { setBool(danmakuEnergyKey, newValue) }
    }

    static var speechDanmakuEnabled: Bool {
        get { bool(speechDanmakuKey, default: true) }
        set { setBool(speechDanmakuKey, newValue) }
    }

    // MARK: - Practical

    private static let loudnessKey = "audio_analysis_loudness_norm"
    private static let skipSilenceKey = "audio_analysis_skip_silence"
    private static let volumeSmoothKey = "audio_analysis_volume_smooth"

    static var loudnessNormalizationEnabled: Bool {
        get { bool(loudnessKey, default: true) }
        set { setBool(loudnessKey, newValue) }
    }

    static var skipLeadingSilenceEnabled: Bool {
        get { bool(skipSilenceKey) }
        set { setBool(skipSilenceKey, newValue) }
    }

    static var crossVideoVolumeSmoothingEnabled: Bool {
        get { bool(volumeSmoothKey, default: true) }
        set { setBool(volumeSmoothKey, newValue) }
    }

    // MARK: - Play

    private static let alignmentScoreKey = "audio_analysis_alignment_score"
    private static let rhythmTapKey = "audio_analysis_rhythm_tap"

    static var beatAlignmentScoreEnabled: Bool {
        get { bool(alignmentScoreKey, default: true) }
        set { setBool(alignmentScoreKey, newValue) }
    }

    static var rhythmTapGameEnabled: Bool {
        get { bool(rhythmTapKey) }
        set { setBool(rhythmTapKey, newValue) }
    }
}
