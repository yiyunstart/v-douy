import Combine
import Foundation

enum VisionAnalysisPreferences {
    private static let changePublisher = ChangePublisher()

    static var preferencesDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    private static let enabledKey = "vision_analysis_enabled"

    static var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            changePublisher.send()
        }
    }

    static var analysisCacheHash: String {
        "v1|\(isEnabled ? "1" : "0")"
    }
}
