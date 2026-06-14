import Foundation

enum PersonPersonalityPolicy {
    static let minVideosForPersonality = 2
    static let minAppearancesForPersonality = 5

    static func shouldGeneratePersonality(videoCount: Int, appearanceCount: Int) -> Bool {
        videoCount >= minVideosForPersonality || appearanceCount >= minAppearancesForPersonality
    }

    static func ruleBasedProfile(for personID: UUID) -> PersonAIProfile {
        let archetype = ruleArchetype(for: personID)
        return PersonAIProfile(
            suggestedName: nil,
            suggestedBio: nil,
            personalityArchetype: archetype.title,
            personalityTraits: archetype.traits,
            voiceStyle: archetype.voiceStyle,
            catchphrases: archetype.catchphrases,
            personalitySummary: archetype.summary,
            generatedAt: Date(),
            modelRevision: "rule-personality"
        )
    }

    private static func ruleArchetype(for personID: UUID) -> RuleArchetype {
        let index = Int(stableHash(personID) % UInt64(RuleArchetype.all.count))
        return RuleArchetype.all[Int(index)]
    }

    private static func stableHash(_ personID: UUID) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        for byte in personID.uuidString.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return hash
    }

    private struct RuleArchetype {
        let title: String
        let traits: [String]
        let voiceStyle: String
        let catchphrases: [String]
        let summary: String

        static let all: [RuleArchetype] = [
            RuleArchetype(
                title: "热闹型",
                traits: ["爱互动", "句子短", "爱反问"],
                voiceStyle: "句子短、爱互动、偶尔反问",
                catchphrases: ["你在看吗？", "别划走呀", "这条不错"],
                summary: "爱互动、句子短、爱反问"
            ),
            RuleArchetype(
                title: "闷骚型",
                traits: ["表面淡定", "冷不丁一句", "不抢戏"],
                voiceStyle: "表面淡定，偶尔冷不丁一句",
                catchphrases: ["嗯…还行", "也就那样", "你猜我在看啥"],
                summary: "表面淡定、偶尔冷不丁一句"
            ),
            RuleArchetype(
                title: "话少型",
                traits: ["字少", "多省略号", "不抢戏"],
                voiceStyle: "字少、多省略号、不抢戏",
                catchphrases: ["…", "嗯", "在呢"],
                summary: "字少、多省略号、不抢戏"
            ),
            RuleArchetype(
                title: "爱吐槽型",
                traits: ["轻微调侃", "不伤人", "嘴硬"],
                voiceStyle: "轻微调侃、不伤人",
                catchphrases: ["这镜头…", "行吧行吧", "被你看到了"],
                summary: "轻微调侃、不伤人"
            ),
            RuleArchetype(
                title: "温柔型",
                traits: ["语气软", "爱关心", "慢热"],
                voiceStyle: "语气软、爱关心屏幕前的人",
                catchphrases: ["慢慢看", "别太累", "我在呢"],
                summary: "语气软、爱关心屏幕前的人"
            ),
            RuleArchetype(
                title: "臭美型",
                traits: ["爱提状态", "自信", "爱抢镜"],
                voiceStyle: "爱提「这条我状态不错」",
                catchphrases: ["今天状态可以", "这角度不错", "被我帅到了吧"],
                summary: "爱提「这条我状态不错」"
            ),
            RuleArchetype(
                title: "好奇型",
                traits: ["爱提问", "观察细", "活泼"],
                voiceStyle: "爱问「你在看啥」",
                catchphrases: ["你在看啥？", "这是哪儿？", "等等我"],
                summary: "爱问「你在看啥」"
            ),
            RuleArchetype(
                title: "淡定型",
                traits: ["像旁白", "陈述多", "感叹少"],
                voiceStyle: "像旁白、陈述多感叹少",
                catchphrases: ["继续", "嗯，记录", "就这样"],
                summary: "像旁白、陈述多感叹少"
            ),
        ]
    }
}
