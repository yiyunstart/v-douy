import Foundation
import os

/// 播放性能指标，便于 Instruments / 日志分析。
final class PlaybackMetrics {
    static let shared = PlaybackMetrics()

    private let logger = Logger(subsystem: "com.qitengfei.LocalDouyin", category: "Playback")
    private var focusStartTimes: [Int: CFAbsoluteTime] = [:]

    private init() {}

    func recordFocusStart(at index: Int) {
        focusStartTimes[index] = CFAbsoluteTimeGetCurrent()
    }

    func recordFirstFrame(at index: Int) {
        guard let start = focusStartTimes[index] else { return }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000
        logger.info("time_to_first_frame index=\(index) ms=\(elapsedMs, format: .fixed(precision: 1))")
        focusStartTimes.removeValue(forKey: index)
    }

    func recordFocusCancelled(at index: Int) {
        focusStartTimes.removeValue(forKey: index)
    }
}
