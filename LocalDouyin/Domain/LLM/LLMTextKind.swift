import Foundation

enum LLMTextKind: String, Codable, CaseIterable, Sendable {
    case personDanmakuPool
    case videoTeaser
    case personPersonality
}

struct LLMTextEntry: Codable, Hashable, Sendable {
    let id: UUID
    let kind: LLMTextKind
    let personID: UUID?
    let mediaItemID: String?
    var text: String
    let modelRevision: String
    let promptHash: String
    let createdAt: Date

    init(
        id: UUID = UUID(),
        kind: LLMTextKind,
        personID: UUID? = nil,
        mediaItemID: String? = nil,
        text: String,
        modelRevision: String,
        promptHash: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.personID = personID
        self.mediaItemID = mediaItemID
        self.text = text
        self.modelRevision = modelRevision
        self.promptHash = promptHash
        self.createdAt = createdAt
    }
}
