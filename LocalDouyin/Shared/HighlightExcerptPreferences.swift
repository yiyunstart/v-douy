import Combine
import Foundation

/// 节选策略：在固定时长窗口内如何挑选片段。
enum HighlightExcerptSelectionStrategy: String, CaseIterable, Identifiable, Codable {
    case loudest
    case beatAndLoudness

    var id: String { rawValue }

    var title: String {
        switch self {
        case .loudest: return "最响优先"
        case .beatAndLoudness: return "节拍 + 响度"
        }
    }

    var detail: String {
        switch self {
        case .loudest:
            return "在整段音轨中找总响度最高的 10 秒。"
        case .beatAndLoudness:
            return "综合响度、节拍密度与低频冲击，优先更「带劲」的片段。"
        }
    }
}

enum HighlightExcerptPreferences {
    static let excerptDuration: TimeInterval = 10

    private static let changePublisher = ChangePublisher()

    static var preferencesDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    private static let enabledKey = "highlight_excerpt_enabled"
    private static let strategyKey = "highlight_excerpt_strategy"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            changePublisher.send()
        }
    }

    static var selectionStrategy: HighlightExcerptSelectionStrategy {
        get {
            guard let raw = UserDefaults.standard.string(forKey: strategyKey),
                  let strategy = HighlightExcerptSelectionStrategy(rawValue: raw) else {
                return .beatAndLoudness
            }
            return strategy
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: strategyKey)
            changePublisher.send()
        }
    }
}

struct HighlightExcerptWindow: Equatable, Sendable {
    let start: TimeInterval
    let end: TimeInterval

    var duration: TimeInterval { max(0, end - start) }
}
