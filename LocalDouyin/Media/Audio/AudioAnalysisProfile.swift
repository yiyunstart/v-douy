import Foundation

struct AudioTimeRange: Codable, Equatable, Sendable {
    let start: TimeInterval
    let end: TimeInterval
}

/// 离线音频分析结果，播放时按时间查表。
struct AudioAnalysisProfile: Codable, Equatable, Sendable {
    static let bucketDuration: TimeInterval = 0.1
    static let bandCount = 8

    let mediaItemID: String
    let duration: TimeInterval
    let bpm: Int?
    /// 响度归一化增益（乘到 AVPlayer.volume）。
    let playbackGain: Float
    /// 开头静音结束时间（秒）。
    let leadingSilenceEnd: TimeInterval?
    /// 每个 0.1s 桶的总能量 0…1。
    let energyBuckets: [Float]
    /// 每个 0.1s 桶的 8 频段能量 0…1。
    let bandBuckets: [[Float]]
    let beatTimes: [TimeInterval]
    let bassPeakTimes: [TimeInterval]
    let speechSegments: [AudioTimeRange]
    let highEnergySegments: [AudioTimeRange]
    /// 节拍间隔稳定度 0…100。
    let beatRegularityScore: Int

    func bucketIndex(for time: TimeInterval) -> Int {
        guard duration > 0, !energyBuckets.isEmpty else { return 0 }
        let clamped = max(0, min(time, duration))
        return min(energyBuckets.count - 1, Int(clamped / Self.bucketDuration))
    }

    func energy(at time: TimeInterval) -> Float {
        guard !energyBuckets.isEmpty else { return 0 }
        return energyBuckets[bucketIndex(for: time)]
    }

    func energyInterpolated(at time: TimeInterval) -> Float {
        guard !energyBuckets.isEmpty, duration > 0 else { return 0 }
        let position = max(0, min(time, duration)) / Self.bucketDuration
        let lower = min(energyBuckets.count - 1, Int(floor(position)))
        let upper = min(energyBuckets.count - 1, lower + 1)
        let fraction = Float(position - Double(lower))
        return energyBuckets[lower] + (energyBuckets[upper] - energyBuckets[lower]) * fraction
    }

    func bandsInterpolated(at time: TimeInterval) -> [Float] {
        guard !bandBuckets.isEmpty, duration > 0 else {
            return Array(repeating: 0, count: Self.bandCount)
        }
        let position = max(0, min(time, duration)) / Self.bucketDuration
        let lower = min(bandBuckets.count - 1, Int(floor(position)))
        let upper = min(bandBuckets.count - 1, lower + 1)
        let fraction = Float(position - Double(lower))
        return zip(bandBuckets[lower], bandBuckets[upper]).map { $0 + ($1 - $0) * fraction }
    }

    /// 0…1，在相邻节拍之间呈呼吸曲线（拍点最亮，拍间最暗）。
    func beatBreathingEnvelope(at time: TimeInterval) -> Float {
        guard beatTimes.count >= 2 else { return energyInterpolated(at: time) }

        var previous = beatTimes[0]
        var next = beatTimes[1]
        for index in 0..<(beatTimes.count - 1) {
            if time >= beatTimes[index], time < beatTimes[index + 1] {
                previous = beatTimes[index]
                next = beatTimes[index + 1]
                break
            }
        }

        if time >= beatTimes[beatTimes.count - 1] {
            previous = beatTimes[beatTimes.count - 2]
            next = beatTimes[beatTimes.count - 1]
        }

        let interval = next - previous
        guard interval > 0.15 else { return 1 }

        let phase = (time - previous) / interval
        let wave = cos(phase * .pi * 2) * 0.5 + 0.5
        return Float(wave)
    }

    func melodicAccent(at time: TimeInterval) -> Float {
        let bands = bandsInterpolated(at: time)
        guard bands.count >= 6 else { return 0 }
        let melodic = bands[3...5].reduce(0, +) / 3
        let bass = (bands[0] + bands[1]) * 0.5
        return max(0, min(1, melodic - bass * 0.35))
    }

    func energyFlux(at time: TimeInterval) -> Float {
        let current = energyInterpolated(at: time)
        let lookback = max(0, time - 0.08)
        let previous = energyInterpolated(at: lookback)
        return max(0, min(1, (current - previous) * 4))
    }

    func bands(at time: TimeInterval) -> [Float] {
        guard !bandBuckets.isEmpty else { return Array(repeating: 0, count: Self.bandCount) }
        return bandBuckets[bucketIndex(for: time)]
    }

    func isNearBeat(_ time: TimeInterval, tolerance: TimeInterval = 0.09) -> Bool {
        beatTimes.contains { abs($0 - time) <= tolerance }
    }

    func isNearBassPeak(_ time: TimeInterval, tolerance: TimeInterval = 0.12) -> Bool {
        bassPeakTimes.contains { abs($0 - time) <= tolerance }
    }

    func isSpeech(at time: TimeInterval) -> Bool {
        speechSegments.contains { time >= $0.start && time <= $0.end }
    }

    static func empty(mediaItemID: String) -> AudioAnalysisProfile {
        AudioAnalysisProfile(
            mediaItemID: mediaItemID,
            duration: 0,
            bpm: nil,
            playbackGain: 1,
            leadingSilenceEnd: nil,
            energyBuckets: [],
            bandBuckets: [],
            beatTimes: [],
            bassPeakTimes: [],
            speechSegments: [],
            highEnergySegments: [],
            beatRegularityScore: 0
        )
    }
}

struct AudioPlaybackSnapshot: Sendable {
    let time: TimeInterval
    let duration: TimeInterval
    let bands: [Float]
    let energy: Float
    let isBeat: Bool
    let isBassPeak: Bool
    let isSpeech: Bool
    let beatPulse: Float
    /// 边缘呼吸灯强度，跟节拍相位 + 旋律起伏。
    let breathingLevel: Float
    let bpm: Int?
    let beatRegularityScore: Int
    let highEnergyMarkers: [Float]
    let rhythmScore: Int
}
