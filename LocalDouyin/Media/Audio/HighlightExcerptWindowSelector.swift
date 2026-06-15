import Foundation

extension AudioAnalysisProfile {
    /// 在整段音轨中选取固定时长的高能窗口。
    func bestHighlightWindow(
        duration windowDuration: TimeInterval = HighlightExcerptPreferences.excerptDuration,
        strategy: HighlightExcerptSelectionStrategy = HighlightExcerptPreferences.selectionStrategy
    ) -> HighlightExcerptWindow {
        let candidates = candidateHighlightWindows(
            duration: windowDuration,
            strategy: strategy,
            maxCount: 1,
            minGap: 0,
            minScoreRatio: 0
        )
        if let first = candidates.first {
            return first.highlightWindow
        }

        guard duration > 0 else {
            return HighlightExcerptWindow(start: 0, end: 0)
        }
        let effectiveDuration = min(windowDuration, duration)
        return HighlightExcerptWindow(start: 0, end: effectiveDuration)
    }

    /// 滑动窗口 Top-K，段间最小间隔去重。
    func candidateHighlightWindows(
        duration windowDuration: TimeInterval,
        strategy: HighlightExcerptSelectionStrategy,
        maxCount: Int,
        minGap: TimeInterval,
        minScoreRatio: Float
    ) -> [ScoredHighlightWindow] {
        guard duration > 0 else { return [] }

        let effectiveDuration = min(windowDuration, duration)
        guard effectiveDuration > 0 else { return [] }

        guard !energyBuckets.isEmpty else {
            return [
                ScoredHighlightWindow(
                    windowID: ScoredHighlightWindow.windowID(start: 0, end: effectiveDuration),
                    start: 0,
                    end: effectiveDuration,
                    score: 0
                ),
            ]
        }

        let windowBuckets = max(1, Int(ceil(effectiveDuration / Self.bucketDuration)))
        guard energyBuckets.count > windowBuckets else {
            return [
                ScoredHighlightWindow(
                    windowID: ScoredHighlightWindow.windowID(start: 0, end: duration),
                    start: 0,
                    end: duration,
                    score: 0
                ),
            ]
        }

        var prefixSum = [Float](repeating: 0, count: energyBuckets.count + 1)
        for index in energyBuckets.indices {
            prefixSum[index + 1] = prefixSum[index] + energyBuckets[index]
        }

        var scored: [ScoredHighlightWindow] = []
        for startBucket in 0...(energyBuckets.count - windowBuckets) {
            let endBucket = startBucket + windowBuckets
            let energySum = prefixSum[endBucket] - prefixSum[startBucket]
            let windowStart = TimeInterval(startBucket) * Self.bucketDuration
            let windowEnd = min(duration, windowStart + effectiveDuration)
            let score = windowScore(
                energySum: energySum,
                windowStart: windowStart,
                windowEnd: windowEnd,
                windowBuckets: windowBuckets,
                strategy: strategy
            )
            scored.append(
                ScoredHighlightWindow(
                    windowID: ScoredHighlightWindow.windowID(start: windowStart, end: windowEnd),
                    start: windowStart,
                    end: windowEnd,
                    score: score
                )
            )
        }

        scored.sort { $0.score > $1.score }
        guard let bestScore = scored.first?.score, bestScore > -.greatestFiniteMagnitude else { return [] }

        let threshold = minScoreRatio > 0 ? bestScore * minScoreRatio : -.greatestFiniteMagnitude
        var selected: [ScoredHighlightWindow] = []

        for candidate in scored {
            guard candidate.score >= threshold else { break }
            guard selected.count < max(1, maxCount) else { break }
            if selected.contains(where: { abs($0.start - candidate.start) < minGap }) {
                continue
            }
            selected.append(candidate)
        }

        if selected.isEmpty, let first = scored.first {
            return [first]
        }
        return selected
    }

    private func windowScore(
        energySum: Float,
        windowStart: TimeInterval,
        windowEnd: TimeInterval,
        windowBuckets: Int,
        strategy: HighlightExcerptSelectionStrategy
    ) -> Float {
        switch strategy {
        case .loudest:
            return energySum
        case .beatAndLoudness:
            let beatCount = beatTimes.filter { $0 >= windowStart && $0 < windowEnd }.count
            let bassCount = bassPeakTimes.filter { $0 >= windowStart && $0 < windowEnd }.count
            let beatDensity = Float(beatCount) / Float(max(windowBuckets, 1))
            let bassDensity = Float(bassCount) / Float(max(windowBuckets, 1))
            return energySum * 0.62 + beatDensity * energySum * 0.28 + bassDensity * energySum * 0.10
        }
    }
}
