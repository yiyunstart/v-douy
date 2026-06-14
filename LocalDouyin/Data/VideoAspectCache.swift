import Combine
import Foundation

final class VideoAspectCache {
    static let shared = VideoAspectCache()

    private struct StoredAspect: Codable, Equatable {
        let displayWidth: Double
        let displayHeight: Double
        let isProbed: Bool
    }

    private let defaultsKey = "video_aspect_metadata_v1"
    private let changePublisher = ChangePublisher()
    private var storage: [String: StoredAspect] = [:]

    var metadataDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    private init() {
        load()
    }

    func metadata(for id: String) -> VideoDisplayMetadata? {
        guard let stored = storage[id] else { return nil }
        return VideoDisplayMetadata(
            displayWidth: CGFloat(stored.displayWidth),
            displayHeight: CGFloat(stored.displayHeight)
        )
    }

    func needsProbe(for id: String) -> Bool {
        guard let stored = storage[id] else { return true }
        return !stored.isProbed
    }

    @discardableResult
    func store(id: String, metadata: VideoDisplayMetadata, probed: Bool) -> Bool {
        let stored = StoredAspect(
            displayWidth: Double(metadata.displayWidth),
            displayHeight: Double(metadata.displayHeight),
            isProbed: probed
        )
        guard storage[id] != stored else { return false }
        storage[id] = stored
        persist()
        changePublisher.send()
        return true
    }

    func remove(id: String) {
        guard storage.removeValue(forKey: id) != nil else { return }
        persist()
        changePublisher.send()
    }

    func prune(validIDs: Set<String>) {
        let before = storage.count
        storage = storage.filter { validIDs.contains($0.key) }
        guard storage.count != before else { return }
        persist()
        changePublisher.send()
    }

    func resetForTesting() {
        storage.removeAll()
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        changePublisher.send()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: StoredAspect].self, from: data) else {
            storage = [:]
            return
        }
        storage = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(storage) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}
