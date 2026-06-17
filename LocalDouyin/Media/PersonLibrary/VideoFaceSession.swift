import CoreGraphics
import Foundation

/// 单视频人脸采集会话：播放 track / 后台聚类，结束时输出 track 代表。
final class VideoFaceSession {
    let mediaItemID: String
    let path: PersonLibraryIndexingPath
    private let samplingInterval: TimeInterval
    private let tracker = LightFaceTracker()
    private var observations: [IndexedFaceObservation] = []
    private var singleFaceFrames = 0
    private var sampledFrames = 0

    var ingestedFaceCount: Int { observations.count }

    init(mediaItemID: String, path: PersonLibraryIndexingPath, samplingInterval: TimeInterval) {
        self.mediaItemID = mediaItemID
        self.path = path
        self.samplingInterval = samplingInterval
    }

    func ingest(_ observation: IndexedFaceObservation, faceCountInFrame: Int) {
        observations.append(observation)
        sampledFrames += 1
        if faceCountInFrame == 1 {
            singleFaceFrames += 1
        }
        if path == .playback {
            tracker.ingest(observation)
        }
    }

    func finalize(mode: VideoIndexingMode, audioProfile: AudioAnalysisProfile? = nil) -> [VideoTrackRepresentative] {
        let singleFaceRatio = sampledFrames > 0 ? Float(singleFaceFrames) / Float(sampledFrames) : 0
        let raw: [VideoTrackRepresentative]
        switch path {
        case .playback:
            raw = tracker.finalizedRepresentatives(mediaItemID: mediaItemID)
        case .background:
            raw = VideoFaceClusterer.cluster(observations, mediaItemID: mediaItemID)
        }
        return ProtagonistScorer.selectRepresentatives(
            raw,
            mode: mode,
            singleFaceFrameRatio: singleFaceRatio,
            audioProfile: audioProfile
        )
    }
}
