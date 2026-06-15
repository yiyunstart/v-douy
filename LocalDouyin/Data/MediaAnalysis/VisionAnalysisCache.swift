import Foundation

final class VisionAnalysisCache {
    static let shared = VisionAnalysisCache()

    private let queue = DispatchQueue(label: "com.localdouyin.vision.cache", qos: .utility)

    private init() {
        let directory = MediaAnalysisBlobPath.subdirectory(for: .vision)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func load(mediaItemID: String, item: MediaItem) -> VisionAnalysisProfile? {
        queue.sync {
            guard MediaAnalysisStore.isBlobValid(
                mediaItemID: mediaItemID,
                item: item,
                kind: .vision,
                preferencesHash: VisionAnalysisPreferences.analysisCacheHash
            ) else { return nil }

            let url = fileURL(for: mediaItemID)
            guard let data = try? Data(contentsOf: url),
                  let profile = try? JSONDecoder().decode(VisionAnalysisProfile.self, from: data) else {
                return nil
            }
            guard profile.preferencesHash == VisionAnalysisPreferences.analysisCacheHash,
                  profile.cacheSchemaVersion == VisionAnalysisProfile.cacheSchemaVersion else {
                return nil
            }
            return profile
        }
    }

    func store(_ profile: VisionAnalysisProfile, item: MediaItem) {
        queue.async {
            guard let data = try? JSONEncoder().encode(profile) else { return }
            let url = self.fileURL(for: profile.mediaItemID)
            try? data.write(to: url, options: .atomic)
            MediaAnalysisStore.registerBlob(
                mediaItemID: profile.mediaItemID,
                item: item,
                kind: .vision,
                relativeBlobPath: MediaAnalysisStore.relativePath(for: url),
                preferencesHash: VisionAnalysisPreferences.analysisCacheHash
            )
        }
    }

    func remove(mediaItemID: String) {
        queue.async {
            try? FileManager.default.removeItem(at: self.fileURL(for: mediaItemID))
            MediaAnalysisManifestDatabase.shared.remove(mediaItemID: mediaItemID, kind: .vision)
        }
    }

    private func fileURL(for mediaItemID: String) -> URL {
        MediaAnalysisBlobPath.fileURL(kind: .vision, mediaItemID: mediaItemID, fileExtension: "json")
    }
}
