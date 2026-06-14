import Combine
import Foundation

enum LocalLLMPreferences {
    static let modelRevision = "qwen3-4b-instruct-2507-q4_k_m"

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

    private static let enabledKey = "local_llm_enabled"
    private static let danmakuKey = "local_llm_danmaku_enabled"
    private static let teaserKey = "local_llm_teaser_enabled"
    private static let personalityKey = "local_llm_personality_enabled"

    /// 端侧 LLM 总开关；默认开启（模型打包进 App 时）。
    static var isEnabled: Bool {
        get { bool(enabledKey, default: true) }
        set { setBool(enabledKey, newValue) }
    }

    static var danmakuEnabled: Bool {
        get { bool(danmakuKey, default: true) }
        set { setBool(danmakuKey, newValue) }
    }

    static var teaserEnabled: Bool {
        get { bool(teaserKey, default: true) }
        set { setBool(teaserKey, newValue) }
    }

    static var personalityEnabled: Bool {
        get { bool(personalityKey, default: true) }
        set { setBool(personalityKey, newValue) }
    }

    static var shouldRunGeneration: Bool {
        isEnabled && LlamaModelBundle.shared.isBundledModelAvailable
    }
}
