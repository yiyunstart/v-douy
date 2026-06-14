import Foundation

struct PersonAISuggestionContext: Sendable {
    let videoCount: Int
    let appearanceCount: Int
    let portraitJPEGData: Data?
}

/// 本地 AI 昵称 / 简介；无 Apple Intelligence 时降级为规则文案（PRD §9.4）。
enum PersonAISuggestionService {
    static func generateSuggestions(
        for personID: UUID,
        context: PersonAISuggestionContext
    ) async -> PersonAIProfile {
        await PersonAISuggestionBackendProvider.active.generateProfile(for: personID, context: context)
    }

    static func ruleBasedProfile(
        for personID: UUID,
        context: PersonAISuggestionContext
    ) -> PersonAIProfile {
        let name = PersonLibraryPreferences.aiNicknameEnabled
            ? PlaceholderNameGenerator.name(for: personID)
            : nil
        let bio = PersonLibraryPreferences.aiBioEnabled
            ? ruleBasedBio(videoCount: context.videoCount, appearanceCount: context.appearanceCount)
            : nil
        return PersonAIProfile(
            suggestedName: name,
            suggestedBio: bio,
            generatedAt: Date(),
            modelRevision: "rule-based"
        )
    }

    static func ruleBasedBio(videoCount: Int, appearanceCount: Int) -> String {
        if videoCount <= 0 {
            return "刚被发现的新朋友，再多看看视频就能更了解 TA。"
        }
        return "曾在 \(videoCount) 条视频中出现，共 \(appearanceCount) 次出镜。"
    }
}
