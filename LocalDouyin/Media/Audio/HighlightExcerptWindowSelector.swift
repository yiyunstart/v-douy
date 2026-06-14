import Foundation

extension AudioAnalysisProfile {
    /// 在整段音轨中选取固定时长的高能窗口。
    func bestHighlightWindow(
        duration windowDuration: TimeInterval = HighlightExcerptPreferences.excerptDuration,
        strategy: HighlightExcerptSelectionStrategy = HighlightExcerptPreferences.selectionStrategy
    ) -> HighlightExcerptWindow {
        guard duration > 0 else {
            return HighlightExcerptWindow(start: 0, end: 0)
        }

        let effectiveDuration = min(windowDuration, duration)
        guard effectiveDuration > 0 else {
            return HighlightExcerptWindow(start: 0, end: duration)
        }

        guard !energyBuckets.isEmpty else {
            return HighlightExcerptWindow(start: 0, end: effectiveDuration)
        }

        let windowBuckets = max(1, Int(ceil(effectiveDuration / Self.bucketDuration)))
        guard energyBuckets.count > windowBuckets else {
            return HighlightExcerptWindow(start: 0, end: duration)
        }

        var prefixSum = [Float](repeating: 0, count: energyBuckets.count + 1)
        for index in energyBuckets.indices {
            prefixSum[index + 1] = prefixSum[index] + energyBuckets[index]
        }

        var bestStartBucket = 0
        var bestScore: Float = -.greatestFiniteMagnitude

        for startBucket in 0...(energyBuckets.count - windowBuckets) {
            let endBucket = startBucket + windowBuckets
            let energySum = prefixSum[endBucket] - prefixSum[startBucket]
            let windowStart = TimeInterval(startBucket) * Self.bucketDuration
            let windowEnd = windowStart + effectiveDuration

            let score: Float
            switch strategy {
            case .loudest:
                score = energySum
            case .beatAndLoudness:
                let beatCount = beatTimes.filter { $0 >= windowStart && $0 < windowEnd }.count
                let bassCount = bassPeakTimes.filter { $0 >= windowStart && $0 < windowEnd }.count
                let beatDensity = Float(beatCount) / Float(windowBuckets)
                let bassDensity = Float(bassCount) / Float(windowBuckets)
                score = energySum * 0.62 + beatDensity * energySum * 0.28 + bassDensity * energySum * 0.10
            }

            if score > bestScore {
                bestScore = score
                bestStartBucket = startBucket
            }
        }

        let start = TimeInterval(bestStartBucket) * Self.bucketDuration
        let end = min(duration, start + effectiveDuration)
        return HighlightExcerptWindow(start: start, end: end)
    }
}
