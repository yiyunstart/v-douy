import Foundation

protocol PersonAISuggestionBackend: Sendable {
    func generateProfile(for personID: UUID, context: PersonAISuggestionContext) async -> PersonAIProfile
}

struct RulePersonAISuggestionBackend: PersonAISuggestionBackend {
    func generateProfile(for personID: UUID, context: PersonAISuggestionContext) async -> PersonAIProfile {
        var profile = PersonAISuggestionService.ruleBasedProfile(for: personID, context: context)
        if PersonPersonalityPolicy.shouldGeneratePersonality(
            videoCount: context.videoCount,
            appearanceCount: context.appearanceCount
        ) {
            let personality = PersonPersonalityPolicy.ruleBasedProfile(for: personID)
            profile.personalityArchetype = personality.personalityArchetype
            profile.personalityTraits = personality.personalityTraits
            profile.voiceStyle = personality.voiceStyle
            profile.catchphrases = personality.catchphrases
            profile.personalitySummary = personality.personalitySummary
        }
        return profile
    }
}

enum PersonAISuggestionBackendProvider {
    static let active: PersonAISuggestionBackend = RulePersonAISuggestionBackend()
}
