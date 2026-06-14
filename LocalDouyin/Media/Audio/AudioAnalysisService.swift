import AVFoundation
import Accelerate
import Foundation

enum AudioAnalysisService {
    private static let targetSampleRate: Double = 22_050
    private static let windowSize = 2048
    private static let hopSize = 1024
    private static let bandFrequencies: [Double] = [60, 120, 250, 500, 1_000, 2_000, 4_000, 8_000]

    static func analyze(asset: AVAsset, mediaItemID: String) async throws -> AudioAnalysisProfile {
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration > 0 else {
            return .empty(mediaItemID: mediaItemID)
        }

        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            return .empty(mediaItemID: mediaItemID)
        }

        let samples = try await readMonoSamples(from: asset, track: track)
        guard samples.count > hopSize else {
            return .empty(mediaItemID: mediaItemID)
        }

        return buildProfile(
            mediaItemID: mediaItemID,
            duration: duration,
            samples: samples,
            sampleRate: targetSampleRate
        )
    }

    // MARK: - PCM

    private static func readMonoSamples(from asset: AVAsset, track: AVAssetTrack) async throws -> [Float] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let reader = try AVAssetReader(asset: asset)
                    let outputSettings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatLinearPCM,
                        AVLinearPCMBitDepthKey: 32,
                        AVLinearPCMIsFloatKey: true,
                        AVLinearPCMIsBigEndianKey: false,
                        AVLinearPCMIsNonInterleaved: false,
                        AVSampleRateKey: targetSampleRate,
                        AVNumberOfChannelsKey: 1,
                    ]
                    let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
                    output.alwaysCopiesSampleData = false
                    reader.add(output)
                    guard reader.startReading() else {
                        throw reader.error ?? AudioAnalysisError.readFailed
                    }

                    var samples: [Float] = []
                    samples.reserveCapacity(Int(targetSampleRate * 30))

                    while reader.status == .reading {
                        guard let buffer = output.copyNextSampleBuffer(),
                              let block = CMSampleBufferGetDataBuffer(buffer) else { break }

                        let length = CMBlockBufferGetDataLength(block)
                        var data = Data(count: length)
                        data.withUnsafeMutableBytes { raw in
                            guard let base = raw.baseAddress else { return }
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                        }

                        data.withUnsafeBytes { raw in
                            let floats = raw.bindMemory(to: Float.self)
                            samples.append(contentsOf: floats)
                        }
                    }

                    if reader.status == .failed {
                        throw reader.error ?? AudioAnalysisError.readFailed
                    }

                    continuation.resume(returning: samples)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Profile

    private static func buildProfile(
        mediaItemID: String,
        duration: TimeInterval,
        samples: [Float],
        sampleRate: Double
    ) -> AudioAnalysisProfile {
        let frameEnergies = computeFrameFeatures(samples: samples, sampleRate: sampleRate)
        let bucketCount = max(1, Int(ceil(duration / AudioAnalysisProfile.bucketDuration)))

        var energyBuckets = [Float](repeating: 0, count: bucketCount)
        var bandBuckets = [[Float]](repeating: Array(repeating: 0, count: AudioAnalysisProfile.bandCount), count: bucketCount)

        for frame in frameEnergies {
            let bucket = min(bucketCount - 1, Int(frame.time / AudioAnalysisProfile.bucketDuration))
            energyBuckets[bucket] = max(energyBuckets[bucket], frame.rms)
            for index in 0..<AudioAnalysisProfile.bandCount {
                bandBuckets[bucket][index] = max(bandBuckets[bucket][index], frame.bands[index])
            }
        }

        normalizeInPlace(&energyBuckets)
        for index in bandBuckets.indices {
            normalizeInPlace(&bandBuckets[index])
        }

        let beatTimes = detectBeats(energyBuckets: energyBuckets, bucketDuration: AudioAnalysisProfile.bucketDuration)
        let bpm = estimateBPM(from: beatTimes)
        let bassPeakTimes = detectBassPeaks(bandBuckets: bandBuckets, bucketDuration: AudioAnalysisProfile.bucketDuration)
        let speechSegments = detectSpeechSegments(energyBuckets: energyBuckets, bandBuckets: bandBuckets)
        let highEnergySegments = detectHighEnergySegments(energyBuckets: energyBuckets)
        let leadingSilenceEnd = detectLeadingSilenceEnd(energyBuckets: energyBuckets)
        let playbackGain = computePlaybackGain(energyBuckets: energyBuckets)
        let beatRegularityScore = computeBeatRegularityScore(beatTimes: beatTimes)

        return AudioAnalysisProfile(
            mediaItemID: mediaItemID,
            duration: duration,
            bpm: bpm,
            playbackGain: playbackGain,
            leadingSilenceEnd: leadingSilenceEnd,
            energyBuckets: energyBuckets,
            bandBuckets: bandBuckets,
            beatTimes: beatTimes,
            bassPeakTimes: bassPeakTimes,
            speechSegments: speechSegments,
            highEnergySegments: highEnergySegments,
            beatRegularityScore: beatRegularityScore
        )
    }

    private struct FrameFeature {
        let time: TimeInterval
        let rms: Float
        let bands: [Float]
    }

    private static func computeFrameFeatures(samples: [Float], sampleRate: Double) -> [FrameFeature] {
        var features: [FrameFeature] = []
        var hop = 0

        while hop + windowSize <= samples.count {
            let slice = Array(samples[hop..<(hop + windowSize)])
            var rms: Float = 0
            vDSP_rmsqv(slice, 1, &rms, vDSP_Length(windowSize))

            let bands = bandFrequencies.map { frequency in
                goertzelMagnitude(samples: slice, sampleRate: sampleRate, frequency: frequency)
            }

            let time = Double(hop) / sampleRate
            features.append(FrameFeature(time: time, rms: rms, bands: bands))
            hop += hopSize
        }

        return features
    }

    private static func goertzelMagnitude(samples: [Float], sampleRate: Double, frequency: Double) -> Float {
        let count = samples.count
        guard count > 0 else { return 0 }

        let k = Int(0.5 + Double(count) * frequency / sampleRate)
        let omega = 2 * Double.pi * Double(k) / Double(count)
        let coeff = Float(2 * cos(omega))
        var previous1: Float = 0
        var previous2: Float = 0

        for sample in samples {
            let current = sample + coeff * previous1 - previous2
            previous2 = previous1
            previous1 = current
        }

        return previous1 * previous1 + previous2 * previous2 - coeff * previous1 * previous2
    }

    private static func normalizeInPlace(_ values: inout [Float]) {
        guard let peak = values.max(), peak > 0 else { return }
        for index in values.indices {
            values[index] /= peak
        }
    }

    private static func detectBeats(energyBuckets: [Float], bucketDuration: TimeInterval) -> [TimeInterval] {
        guard energyBuckets.count > 3 else { return [] }

        var flux: [Float] = [0]
        for index in 1..<energyBuckets.count {
            flux.append(max(0, energyBuckets[index] - energyBuckets[index - 1]))
        }

        let threshold = (flux.max() ?? 0) * 0.42
        var beats: [TimeInterval] = []
        var lastBeat: TimeInterval = -1

        for index in 1..<(flux.count - 1) {
            let value = flux[index]
            guard value > threshold,
                  value >= flux[index - 1],
                  value >= flux[index + 1] else { continue }

            let time = TimeInterval(index) * bucketDuration
            if lastBeat < 0 || time - lastBeat >= 0.22 {
                beats.append(time)
                lastBeat = time
            }
        }

        return beats
    }

    private static func estimateBPM(from beatTimes: [TimeInterval]) -> Int? {
        guard beatTimes.count >= 3 else { return nil }

        var intervals: [TimeInterval] = []
        for index in 1..<beatTimes.count {
            intervals.append(beatTimes[index] - beatTimes[index - 1])
        }

        let average = intervals.reduce(0, +) / Double(intervals.count)
        guard average > 0.25, average < 1.2 else { return nil }
        return Int((60.0 / average).rounded())
    }

    private static func detectBassPeaks(bandBuckets: [[Float]], bucketDuration: TimeInterval) -> [TimeInterval] {
        guard !bandBuckets.isEmpty else { return [] }

        var bassCurve = bandBuckets.map { ($0.first ?? 0) + ($0.dropFirst().first ?? 0) * 0.5 }
        normalizeInPlace(&bassCurve)

        let threshold = (bassCurve.max() ?? 0) * 0.58
        var peaks: [TimeInterval] = []
        var lastPeak: TimeInterval = -1

        for index in 1..<(bassCurve.count - 1) {
            let value = bassCurve[index]
            guard value > threshold,
                  value >= bassCurve[index - 1],
                  value >= bassCurve[index + 1] else { continue }

            let time = TimeInterval(index) * bucketDuration
            if lastPeak < 0 || time - lastPeak >= 0.18 {
                peaks.append(time)
                lastPeak = time
            }
        }

        return peaks
    }

    private static func detectSpeechSegments(
        energyBuckets: [Float],
        bandBuckets: [[Float]]
    ) -> [AudioTimeRange] {
        guard !energyBuckets.isEmpty else { return [] }

        var flags: [Bool] = []
        flags.reserveCapacity(energyBuckets.count)

        for index in energyBuckets.indices {
            let energy = energyBuckets[index]
            guard energy > 0.12 else {
                flags.append(false)
                continue
            }
            let bands = bandBuckets[index]
            let low = (bands.first ?? 0) + (bands.dropFirst().first ?? 0)
            let mid = bands.dropFirst(2).prefix(3).reduce(0, +)
            let total = max(bands.reduce(0, +), 0.001)
            let midRatio = mid / total
            flags.append(midRatio > 0.42 && mid > low * 0.8)
        }

        return mergeRanges(flags: flags, bucketDuration: AudioAnalysisProfile.bucketDuration, minDuration: 0.35)
    }

    private static func detectHighEnergySegments(energyBuckets: [Float]) -> [AudioTimeRange] {
        guard !energyBuckets.isEmpty else { return [] }
        let threshold = (energyBuckets.max() ?? 0) * 0.72
        let flags = energyBuckets.map { $0 >= threshold }
        return mergeRanges(flags: flags, bucketDuration: AudioAnalysisProfile.bucketDuration, minDuration: 0.5)
    }

    private static func mergeRanges(flags: [Bool], bucketDuration: TimeInterval, minDuration: TimeInterval) -> [AudioTimeRange] {
        var ranges: [AudioTimeRange] = []
        var start: TimeInterval?

        for index in flags.indices {
            if flags[index] {
                if start == nil { start = TimeInterval(index) * bucketDuration }
            } else if let rangeStart = start {
                let end = TimeInterval(index) * bucketDuration
                if end - rangeStart >= minDuration {
                    ranges.append(AudioTimeRange(start: rangeStart, end: end))
                }
                start = nil
            }
        }

        if let rangeStart = start {
            let end = TimeInterval(flags.count) * bucketDuration
            if end - rangeStart >= minDuration {
                ranges.append(AudioTimeRange(start: rangeStart, end: end))
            }
        }

        return ranges
    }

    private static func detectLeadingSilenceEnd(energyBuckets: [Float]) -> TimeInterval? {
        for (index, energy) in energyBuckets.enumerated() {
            if energy > 0.08 {
                let time = TimeInterval(index) * AudioAnalysisProfile.bucketDuration
                return time > 0.05 ? time : nil
            }
        }
        return nil
    }

    private static func computePlaybackGain(energyBuckets: [Float]) -> Float {
        guard !energyBuckets.isEmpty else { return 1 }
        let sorted = energyBuckets.sorted()
        let median = sorted[sorted.count / 2]
        guard median > 0.001 else { return 1 }
        let target: Float = 0.22
        return min(2.4, max(0.35, target / median))
    }

    private static func computeBeatRegularityScore(beatTimes: [TimeInterval]) -> Int {
        guard beatTimes.count >= 4 else { return 0 }

        var intervals: [Double] = []
        for index in 1..<beatTimes.count {
            intervals.append(beatTimes[index] - beatTimes[index - 1])
        }

        let mean = intervals.reduce(0, +) / Double(intervals.count)
        guard mean > 0 else { return 0 }

        let variance = intervals.reduce(0) { $0 + pow($1 - mean, 2) } / Double(intervals.count)
        let std = sqrt(variance)
        let cv = std / mean
        return Int(max(0, min(100, 100 - cv * 180)))
    }
}

enum AudioAnalysisError: LocalizedError {
    case readFailed

    var errorDescription: String? {
        switch self {
        case .readFailed: return "读取音轨失败。"
        }
    }
}
