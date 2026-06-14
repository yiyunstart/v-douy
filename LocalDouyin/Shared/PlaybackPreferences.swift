import Combine
import Foundation

enum PlaybackEndBehavior: String, CaseIterable, Identifiable {
    case repeatCurrent
    case autoPlayNext

    var id: String { rawValue }

    var title: String {
        switch self {
        case .repeatCurrent: return "重复播放当前视频"
        case .autoPlayNext: return "自动播放下一条"
        }
    }
}

enum PlaybackPreferences {
    private static let sortOrderKey = "playlist_sort_order"
    private static let mutedKey = "playback_muted"
    private static let endBehaviorKey = "playback_end_behavior"
    private static let changePublisher = ChangePublisher()

    static var preferencesDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    static var sortOrder: Playlist.SortOrder {
        get {
            guard let raw = UserDefaults.standard.string(forKey: sortOrderKey),
                  let order = Playlist.SortOrder(rawValue: raw) else {
                return .creationDateDescending
            }
            return order
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: sortOrderKey)
            changePublisher.send()
        }
    }

    static var isMuted: Bool {
        get { UserDefaults.standard.bool(forKey: mutedKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: mutedKey)
            changePublisher.send()
        }
    }

    static var endBehavior: PlaybackEndBehavior {
        get {
            guard let raw = UserDefaults.standard.string(forKey: endBehaviorKey),
                  let behavior = PlaybackEndBehavior(rawValue: raw) else {
                return .repeatCurrent
            }
            return behavior
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: endBehaviorKey)
            changePublisher.send()
        }
    }

    private static let loopCrossfadeKey = "playback_loop_audio_crossfade"
    private static let loopCrossfadeDurationKey = "playback_loop_crossfade_duration"

    /// 重复播放时，结尾与开头音频交叉淡入淡出。
    static var loopAudioCrossfadeEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: loopCrossfadeKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: loopCrossfadeKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: loopCrossfadeKey)
            changePublisher.send()
        }
    }

    static var loopCrossfadeDuration: TimeInterval {
        get {
            let stored = UserDefaults.standard.object(forKey: loopCrossfadeDurationKey) as? Double
            return stored ?? 1.0
        }
        set {
            UserDefaults.standard.set(newValue, forKey: loopCrossfadeDurationKey)
            changePublisher.send()
        }
    }

    private static let switchCrossfadeKey = "playback_switch_audio_crossfade"

    /// 上下滑切换视频时，新旧音频交叉淡入淡出。
    static var switchAudioCrossfadeEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: switchCrossfadeKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: switchCrossfadeKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: switchCrossfadeKey)
            changePublisher.send()
        }
    }

    /// 循环与切换共用的交叉淡入淡出时长。
    static var audioCrossfadeDuration: TimeInterval {
        loopCrossfadeDuration
    }
}

/// 响度归一化与循环交叉淡入淡出共享的目标音量。
@MainActor
final class PlaybackVolumeState {
    static let shared = PlaybackVolumeState()

    private(set) var targetVolume: Float = 1
    private(set) var isCrossfading = false

    private init() {}

    func setTargetVolume(_ volume: Float) {
        targetVolume = min(2.4, max(0, volume))
    }

    func setCrossfading(_ active: Bool) {
        isCrossfading = active
    }

    func effectiveVolume(primaryScale: Float, muted: Bool) -> Float {
        guard !muted else { return 0 }
        return targetVolume * min(1, max(0, primaryScale))
    }
}
