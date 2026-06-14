import XCTest
@testable import LocalDouyin

final class HighlightExcerptWindowSelectorTests: XCTestCase {
    func testLoudestStrategyPicksPeakWindow() {
        let buckets = Array(repeating: Float(0.1), count: 100) + Array(repeating: Float(1.0), count: 100) + Array(repeating: Float(0.1), count: 100)
        let profile = makeProfile(duration: 30, energyBuckets: buckets)

        let window = profile.bestHighlightWindow(duration: 10, strategy: .loudest)

        XCTAssertEqual(window.start, 10, accuracy: 0.15)
        XCTAssertEqual(window.end, 20, accuracy: 0.15)
    }

    func testBeatAndLoudnessPrefersDenseBeatRegion() {
        var buckets = Array(repeating: Float(0.8), count: 300)
        for index in 120..<220 {
            buckets[index] = 0.55
        }

        let quietBeats = stride(from: 0.0, to: 12.0, by: 0.5).map { $0 }
        let denseBeats = stride(from: 12.0, to: 22.0, by: 0.25).map { $0 }

        let profile = makeProfile(
            duration: 30,
            energyBuckets: buckets,
            beatTimes: quietBeats + denseBeats
        )

        let window = profile.bestHighlightWindow(duration: 10, strategy: .beatAndLoudness)

        XCTAssertGreaterThanOrEqual(window.start, 11.5)
        XCTAssertLessThanOrEqual(window.end, 23.5)
    }

    func testShortVideoUsesFullDuration() {
        let buckets = Array(repeating: Float(0.5), count: 40)
        let profile = makeProfile(duration: 4, energyBuckets: buckets)

        let window = profile.bestHighlightWindow(duration: 10, strategy: .loudest)

        XCTAssertEqual(window.start, 0, accuracy: 0.01)
        XCTAssertEqual(window.end, 4, accuracy: 0.01)
    }

    func testEmptyProfileFallsBackToStart() {
        let profile = AudioAnalysisProfile.empty(mediaItemID: "empty")

        let window = profile.bestHighlightWindow(duration: 10, strategy: .loudest)

        XCTAssertEqual(window.start, 0, accuracy: 0.01)
        XCTAssertEqual(window.end, 0, accuracy: 0.01)
    }

    private func makeProfile(
        duration: TimeInterval,
        energyBuckets: [Float],
        beatTimes: [TimeInterval] = []
    ) -> AudioAnalysisProfile {
        AudioAnalysisProfile(
            mediaItemID: "test",
            duration: duration,
            bpm: 120,
            playbackGain: 1,
            leadingSilenceEnd: nil,
            energyBuckets: energyBuckets,
            bandBuckets: energyBuckets.map { Array(repeating: $0, count: AudioAnalysisProfile.bandCount) },
            beatTimes: beatTimes,
            bassPeakTimes: [],
            speechSegments: [],
            highEnergySegments: [],
            beatRegularityScore: 80
        )
    }
}
