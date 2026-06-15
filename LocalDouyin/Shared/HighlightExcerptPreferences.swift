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
            return "在整段音轨中找总响度最高的片段。"
        case .beatAndLoudness:
            return "综合响度、节拍密度与低频冲击，优先更「带劲」的片段。"
        }
    }
}

enum HighlightExcerptExhaustPolicy: String, CaseIterable, Identifiable, Codable {
    case resetAndRandom
    case pickBestRemaining
    case playFromStart

    var id: String { rawValue }

    var title: String {
        switch self {
        case .resetAndRandom: return "重置已播段并重新随机"
        case .pickBestRemaining: return "选剩余最高分"
        case .playFromStart: return "从开头播放"
        }
    }
}

enum HighlightExcerptPreferences {
    static let excerptDurationRange: ClosedRange<Double> = 5...30
    static let maxCandidatesRange = 1...10
    static let minGapRange: ClosedRange<Double> = 0...30
    static let minScoreRatioRange: ClosedRange<Float> = 0.3...0.9

    private static let changePublisher = ChangePublisher()

    static var preferencesDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    private static let enabledKey = "highlight_excerpt_enabled"
    private static let strategyKey = "highlight_excerpt_strategy"
    private static let durationKey = "highlight_excerpt_duration"
    private static let multiSegmentKey = "highlight_excerpt_multi_segment_enabled"
    private static let maxCandidatesKey = "highlight_excerpt_max_candidates"
    private static let minGapKey = "highlight_excerpt_min_gap"
    private static let minScoreRatioKey = "highlight_excerpt_min_score_ratio"
    private static let exhaustPolicyKey = "highlight_excerpt_exhaust_policy"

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
            invalidateSegmentCacheIfNeeded()
            changePublisher.send()
        }
    }

    static var excerptDuration: TimeInterval {
        get {
            let stored = UserDefaults.standard.object(forKey: durationKey) as? Double ?? 10
            return min(excerptDurationRange.upperBound, max(excerptDurationRange.lowerBound, stored))
        }
        set {
            UserDefaults.standard.set(
                min(excerptDurationRange.upperBound, max(excerptDurationRange.lowerBound, newValue)),
                forKey: durationKey
            )
            invalidateSegmentCacheIfNeeded()
            changePublisher.send()
        }
    }

    static var multiSegmentEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: multiSegmentKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: multiSegmentKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: multiSegmentKey)
            changePublisher.send()
        }
    }

    static var maxCandidates: Int {
        get {
            let stored = UserDefaults.standard.object(forKey: maxCandidatesKey) as? Int ?? 5
            return min(maxCandidatesRange.upperBound, max(maxCandidatesRange.lowerBound, stored))
        }
        set {
            UserDefaults.standard.set(
                min(maxCandidatesRange.upperBound, max(maxCandidatesRange.lowerBound, newValue)),
                forKey: maxCandidatesKey
            )
            invalidateSegmentCacheIfNeeded()
            changePublisher.send()
        }
    }

    static var minGap: TimeInterval {
        get {
            let stored = UserDefaults.standard.object(forKey: minGapKey) as? Double ?? 8
            return min(minGapRange.upperBound, max(minGapRange.lowerBound, stored))
        }
        set {
            UserDefaults.standard.set(
                min(minGapRange.upperBound, max(minGapRange.lowerBound, newValue)),
                forKey: minGapKey
            )
            invalidateSegmentCacheIfNeeded()
            changePublisher.send()
        }
    }

    static var minScoreRatio: Float {
        get {
            let stored = UserDefaults.standard.object(forKey: minScoreRatioKey) as? Float ?? 0.55
            return min(minScoreRatioRange.upperBound, max(minScoreRatioRange.lowerBound, stored))
        }
        set {
            UserDefaults.standard.set(
                min(minScoreRatioRange.upperBound, max(minScoreRatioRange.lowerBound, newValue)),
                forKey: minScoreRatioKey
            )
            invalidateSegmentCacheIfNeeded()
            changePublisher.send()
        }
    }

    static var exhaustPolicy: HighlightExcerptExhaustPolicy {
        get {
            guard let raw = UserDefaults.standard.string(forKey: exhaustPolicyKey),
                  let policy = HighlightExcerptExhaustPolicy(rawValue: raw) else {
                return .resetAndRandom
            }
            return policy
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: exhaustPolicyKey)
            changePublisher.send()
        }
    }

    private static func invalidateSegmentCacheIfNeeded() {
        HighlightExcerptSegmentStore.shared.clearAll()
        MediaAnalysisStore.clear(kind: .segments)
    }
}

struct HighlightExcerptWindow: Equatable, Sendable {
    let start: TimeInterval
    let end: TimeInterval

    var duration: TimeInterval { max(0, end - start) }
}

struct ScoredHighlightWindow: Equatable, Sendable {
    let windowID: String
    let start: TimeInterval
    let end: TimeInterval
    let score: Float

    var highlightWindow: HighlightExcerptWindow {
        HighlightExcerptWindow(start: start, end: end)
    }

    static func windowID(start: TimeInterval, end: TimeInterval) -> String {
        "\(Int((start * 1_000).rounded()))-\(Int((end * 1_000).rounded()))"
    }
}
