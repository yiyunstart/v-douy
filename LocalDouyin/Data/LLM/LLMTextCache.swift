import Foundation

final class LLMTextCache {
    static let shared = LLMTextCache()

    private struct StoreFile: Codable {
        var entries: [String: LLMTextEntry]
    }

    private let queue = DispatchQueue(label: "com.localdouyin.llm.cache", qos: .utility)
    private let fileURL: URL
    private var entries: [String: LLMTextEntry] = [:]

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("llm_text_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("entries.json")
        entries = (try? Data(contentsOf: fileURL))
            .flatMap { try? JSONDecoder().decode(StoreFile.self, from: $0) }?
            .entries ?? [:]
    }

    func entry(
        kind: LLMTextKind,
        personID: UUID? = nil,
        mediaItemID: String? = nil
    ) -> LLMTextEntry? {
        queue.sync {
            entries[key(kind: kind, personID: personID, mediaItemID: mediaItemID)]
        }
    }

    func store(_ entry: LLMTextEntry) {
        queue.async { [weak self] in
            guard let self else { return }
            self.entries[self.key(kind: entry.kind, personID: entry.personID, mediaItemID: entry.mediaItemID)] = entry
            self.persistLocked()
        }
    }

    func remove(
        kind: LLMTextKind,
        personID: UUID? = nil,
        mediaItemID: String? = nil
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.entries.removeValue(forKey: self.key(kind: kind, personID: personID, mediaItemID: mediaItemID))
            self.persistLocked()
        }
    }

    func removeAll(forPersonID personID: UUID) {
        queue.async { [weak self] in
            guard let self else { return }
            self.entries = self.entries.filter { $0.value.personID != personID }
            self.persistLocked()
        }
    }

    func prune(validMediaItemIDs: Set<String>) {
        queue.async { [weak self] in
            guard let self else { return }
            self.entries = self.entries.filter { _, entry in
                guard let mediaItemID = entry.mediaItemID else { return true }
                return validMediaItemIDs.contains(mediaItemID)
            }
            self.persistLocked()
        }
    }

    func danmakuLines(personID: UUID, mediaItemID: String) -> [String]? {
        guard let entry = entry(kind: .personDanmakuPool, personID: personID, mediaItemID: mediaItemID) else {
            return nil
        }
        if let lines = try? JSONDecoder().decode([String].self, from: Data(entry.text.utf8)) {
            return lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        return entry.text
            .split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func videoTeaser(mediaItemID: String) -> String? {
        entry(kind: .videoTeaser, mediaItemID: mediaItemID)?.text
    }

    private func key(kind: LLMTextKind, personID: UUID?, mediaItemID: String?) -> String {
        "\(kind.rawValue)|\(personID?.uuidString ?? "")|\(mediaItemID ?? "")"
    }

    private func persistLocked() {
        let payload = StoreFile(entries: entries)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
