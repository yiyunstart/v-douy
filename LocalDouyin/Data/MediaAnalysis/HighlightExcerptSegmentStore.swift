import Foundation

struct HighlightExcerptSegmentRecord: Codable, Equatable {
    var playedWindowIDs: Set<String>
}

/// 高能节选：每条视频已播过的 windowID（`MediaAnalysis/segments/`）。
final class HighlightExcerptSegmentStore {
    static let shared = HighlightExcerptSegmentStore()

    private let queue = DispatchQueue(label: "com.localdouyin.highlight.segments", qos: .utility)

    private init() {
        let directory = MediaAnalysisBlobPath.subdirectory(for: .segments)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func playedWindowIDs(for mediaItemID: String) -> Set<String> {
        queue.sync {
            loadRecord(for: mediaItemID)?.playedWindowIDs ?? []
        }
    }

    func markPlayed(mediaItemID: String, windowID: String, item: MediaItem?) {
        queue.async {
            var record = self.loadRecord(for: mediaItemID) ?? HighlightExcerptSegmentRecord(playedWindowIDs: [])
            record.playedWindowIDs.insert(windowID)
            self.persist(record, mediaItemID: mediaItemID, item: item)
        }
    }

    func clear(for mediaItemID: String) {
        queue.async {
            try? FileManager.default.removeItem(at: self.fileURL(for: mediaItemID))
            MediaAnalysisManifestDatabase.shared.remove(mediaItemID: mediaItemID, kind: .segments)
        }
    }

    func clearAll() {
        queue.async {
            let directory = MediaAnalysisBlobPath.subdirectory(for: .segments)
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            MediaAnalysisStore.clear(kind: .segments)
        }
    }

    private func loadRecord(for mediaItemID: String) -> HighlightExcerptSegmentRecord? {
        let url = fileURL(for: mediaItemID)
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(HighlightExcerptSegmentRecord.self, from: data) else {
            return nil
        }
        return record
    }

    private func persist(_ record: HighlightExcerptSegmentRecord, mediaItemID: String, item: MediaItem?) {
        let url = fileURL(for: mediaItemID)
        guard let data = try? JSONEncoder().encode(record) else { return }
        try? data.write(to: url, options: .atomic)
        if let item {
            MediaAnalysisStore.registerBlob(
                mediaItemID: mediaItemID,
                item: item,
                kind: .segments,
                relativeBlobPath: MediaAnalysisStore.relativePath(for: url),
                preferencesHash: HighlightExcerptPreferences.segmentCacheHash
            )
        }
    }

    private func fileURL(for mediaItemID: String) -> URL {
        MediaAnalysisBlobPath.fileURL(kind: .segments, mediaItemID: mediaItemID, fileExtension: "json")
    }
}
