import Foundation

/// 人员库索引诊断：供设置页展示最近失败/异常。
enum PersonLibraryDiagnostics {
    enum Stage: String, Sendable {
        case loadVideo = "加载视频"
        case extractFrames = "抽帧"
        case faceAnalysis = "人脸分析"
        case playbackSample = "播放采样"
        case database = "数据库"
    }

    struct Entry: Sendable, Identifiable {
        let id = UUID()
        let occurredAt: Date
        let videoLabel: String
        let stage: Stage
        let message: String
    }

    private static let lock = NSLock()
    private static var recentFailures: [Entry] = []
    private static let maxEntries = 8

    static func currentFailure() -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return recentFailures.last
    }

    static func recentFailures(limit: Int = maxEntries) -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return Array(recentFailures.suffix(limit).reversed())
    }

    static func recordFailure(
        mediaItem: MediaItem,
        stage: Stage,
        error: Error
    ) {
        recordFailure(
            mediaItem: mediaItem,
            stage: stage,
            message: error.localizedDescription
        )
    }

    static func recordFailure(
        mediaItem: MediaItem,
        stage: Stage,
        message: String
    ) {
        append(
            Entry(
                occurredAt: Date(),
                videoLabel: mediaItem.indexingLabel,
                stage: stage,
                message: message
            )
        )
    }

    static func recordDatabaseFailure(_ error: PersonLibraryDatabaseError) {
        append(
            Entry(
                occurredAt: Date(),
                videoLabel: "人员库",
                stage: .database,
                message: error.localizedDescription
            )
        )
    }

    private static func append(_ entry: Entry) {
        lock.lock()
        recentFailures.append(entry)
        if recentFailures.count > maxEntries {
            recentFailures.removeFirst(recentFailures.count - maxEntries)
        }
        lock.unlock()

        PersonLibraryLog.logger.error(
            "Diagnostic [\(entry.stage.rawValue, privacy: .public)] \(entry.videoLabel, privacy: .public): \(entry.message, privacy: .public)"
        )

        Task { @MainActor in
            PersonLibraryEngine.shared.notifyIndexingProgressDidChange()
        }
    }

    static func clear() {
        lock.lock()
        recentFailures.removeAll()
        lock.unlock()

        Task { @MainActor in
            PersonLibraryEngine.shared.notifyIndexingProgressDidChange()
        }
    }
}

private extension MediaItem {
    var indexingLabel: String {
        if let displayName, !displayName.isEmpty {
            return displayName
        }
        switch source {
        case .photoLibrary:
            return "相册视频"
        case .fileSystem:
            return fileURL?.lastPathComponent ?? "本地视频"
        }
    }
}
