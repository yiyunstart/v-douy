import Foundation

final class AudioAnalysisCache {
    static let shared = AudioAnalysisCache()

    private let directory: URL
    private let queue = DispatchQueue(label: "com.localdouyin.audio.cache", qos: .utility)

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("audio_analysis", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func load(mediaItemID: String) -> AudioAnalysisProfile? {
        queue.sync {
            let url = fileURL(for: mediaItemID)
            guard let data = try? Data(contentsOf: url),
                  let profile = try? JSONDecoder().decode(AudioAnalysisProfile.self, from: data) else {
                return nil
            }
            return profile
        }
    }

    func store(_ profile: AudioAnalysisProfile) {
        queue.async { [weak self] in
            guard let self,
                  let data = try? JSONEncoder().encode(profile) else { return }
            try? data.write(to: self.fileURL(for: profile.mediaItemID), options: .atomic)
        }
    }

    func remove(mediaItemID: String) {
        queue.async { [weak self] in
            guard let self else { return }
            try? FileManager.default.removeItem(at: self.fileURL(for: mediaItemID))
        }
    }

    func prune(validIDs: Set<String>) {
        queue.async { [weak self] in
            guard let self,
                  let files = try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil) else {
                return
            }
            for url in files {
                let id = url.deletingPathExtension().lastPathComponent
                if !validIDs.contains(id) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    private func fileURL(for mediaItemID: String) -> URL {
        let hashed = Data(mediaItemID.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
        return directory.appendingPathComponent(hashed + ".json")
    }
}
