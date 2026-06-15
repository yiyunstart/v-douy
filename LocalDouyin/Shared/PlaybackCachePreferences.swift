import Combine
import Foundation

enum PlaybackCachePreferences {
    private static let changePublisher = ChangePublisher()

    static var preferencesDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    private static let proxyEnabledKey = "playback_cache_proxy_enabled"
    private static let proxyMaxBytesKey = "playback_cache_proxy_max_bytes"
    private static let backgroundAnalysisKey = "playback_cache_background_analysis"

    static var mediaProxyEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: proxyEnabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: proxyEnabledKey)
            changePublisher.send()
        }
    }

    static var mediaProxyMaxBytes: Int64 {
        get {
            let stored = UserDefaults.standard.object(forKey: proxyMaxBytesKey) as? Int64 ?? 1_073_741_824
            return max(536_870_912, min(2_147_483_648, stored))
        }
        set {
            UserDefaults.standard.set(newValue, forKey: proxyMaxBytesKey)
            changePublisher.send()
        }
    }

    static var backgroundAnalysisEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: backgroundAnalysisKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: backgroundAnalysisKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: backgroundAnalysisKey)
            changePublisher.send()
        }
    }
}
