import Foundation

final class AudioAnalysisCache {
    static let shared = AudioAnalysisCache()

    private let directory: URL
    private let queue = DispatchQueue(label: "com.localdouyin.audio.cache", qos: .utility)

    private init() {
        directory = MediaAnalysisBlobPath.subdirectory(for: .audio)
        let legacy = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("audio_analysis", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
    }

    func load(mediaItemID: String, item: MediaItem? = nil) -> AudioAnalysisProfile? {
        queue.sync {
            if let item,
               let row = MediaAnalysisManifestDatabase.shared.row(mediaItemID: mediaItemID, kind: .audio) {
                let fingerprint = MediaFingerprint.from(item)
                if row.fingerprint != fingerprint
                    || row.schemaVersion != AnalyzerKind.audio.schemaVersion
                    || row.preferencesHash != MediaAnalysisStore.preferencesHash(for: .audio) {
                    return nil
                }
            }

            if let profile = readProfile(from: fileURL(for: mediaItemID)) {
                return profile
            }
            return readProfile(from: MediaAnalysisBlobPath.legacyAudioFileURL(mediaItemID: mediaItemID))
        }
    }

    func store(_ profile: AudioAnalysisProfile, item: MediaItem? = nil) {
        queue.async { [weak self] in
            guard let self,
                  let data = try? JSONEncoder().encode(profile) else { return }
            let url = self.fileURL(for: profile.mediaItemID)
            try? data.write(to: url, options: .atomic)
            MediaAnalysisStore.registerBlob(
                mediaItemID: profile.mediaItemID,
                item: item,
                kind: .audio,
                relativeBlobPath: MediaAnalysisStore.relativePath(for: url),
                preferencesHash: MediaAnalysisStore.preferencesHash(for: .audio)
            )
        }
    }

    func remove(mediaItemID: String) {
        queue.async { [weak self] in
            guard let self else { return }
            try? FileManager.default.removeItem(at: self.fileURL(for: mediaItemID))
            try? FileManager.default.removeItem(at: MediaAnalysisBlobPath.legacyAudioFileURL(mediaItemID: mediaItemID))
            MediaAnalysisManifestDatabase.shared.remove(mediaItemID: mediaItemID, kind: .audio)
        }
    }

    func prune(validIDs: Set<String>) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pruneDirectory(self.directory, validIDs: validIDs)
            let legacy = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("audio_analysis", isDirectory: true)
            self.pruneDirectory(legacy, validIDs: validIDs)
        }
    }

    private func readProfile(from url: URL) -> AudioAnalysisProfile? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let profile = try? JSONDecoder().decode(AudioAnalysisProfile.self, from: data) else {
            return nil
        }
        return profile
    }

    private func pruneDirectory(_ directory: URL, validIDs: Set<String>) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return
        }
        for url in files {
            let id = url.deletingPathExtension().lastPathComponent
            if !validIDs.contains(id) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func fileURL(for mediaItemID: String) -> URL {
        MediaAnalysisBlobPath.fileURL(kind: .audio, mediaItemID: mediaItemID, fileExtension: "json")
    }
}
