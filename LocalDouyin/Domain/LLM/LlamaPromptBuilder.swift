import CryptoKit
import Foundation

enum LlamaPromptBuilder {
    static func promptHash(_ prompt: String) -> String {
        let digest = SHA256.hash(data: Data(prompt.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func chatPrompt(system: String, user: String) -> String {
        """
        <|im_start|>system
        \(system)
        <|im_start|>user
        \(user) /no_think
        <|im_start|>assistant
        """
    }

    static func personalityPrompt(
        personName: String,
        videoCount: Int,
        appearanceCount: Int
    ) -> String {
        let system = """
        你是本地家庭录像助手。根据出镜统计为人物生成稳定人设，输出 JSON，不要 markdown。
        字段：suggestedName(2-4字昵称)、suggestedBio(≤40字)、personalityArchetype、personalityTraits(3个短词数组)、voiceStyle(1句)、catchphrases(3条口癖数组)、personalitySummary(≤30字)。
        禁止推断疾病、关系真伪、收入、政治立场；不要用「你儿子/老公」等未验证家庭身份。
        """
        let user = """
        人物暂称：\(personName.isEmpty ? "新朋友" : personName)
        出镜视频数：\(videoCount)
        累计出镜次数：\(appearanceCount)
        只输出 JSON。
        """
        return chatPrompt(system: system, user: user)
    }

    static func danmakuBatchPrompt(
        context: PersonDanmakuContext,
        profile: PersonAIProfile?,
        appearanceCount: Int,
        lineCount: Int = 8
    ) -> String {
        let archetype = profile?.personalityArchetype ?? "热闹型"
        let voice = profile?.voiceStyle ?? "口语、短句"
        let catchphrase = profile?.catchphrases?.randomElement() ?? "你在看吗？"
        let name = context.personName.isEmpty ? "我" : context.personName
        let bio = context.bio ?? ""

        let system = """
        你是本地家庭录像里的人物「\(name)」，性格：\(archetype)，说话风格：\(voice)。
        口癖可参考：\(catchphrase)
        用第一人称写口语弹幕。每条≤15汉字；必须符合性格；不要 emoji；不要假身份（医生/明星等）。
        """
        var user = "当前视频 ID：\(context.mediaItemID)。写 \(lineCount) 条弹幕，每行一条，不要编号。"
        if !bio.isEmpty {
            user += "\n简介：\(bio)"
        }
        user += "\n本视频出镜 \(appearanceCount) 次。"
        return chatPrompt(system: system, user: user)
    }

    static func videoTeaserPrompt(displayName: String, duration: TimeInterval) -> String {
        let system = """
        你是本地家庭录像的盲盒预告文案助手。写一句口语 teaser，≤18汉字，勾起好奇心，不要剧透具体身份关系。
        """
        let user = """
        视频名：\(displayName.isEmpty ? "未命名视频" : displayName)
        时长：\(Int(duration)) 秒
        只输出一句 teaser。
        """
        return chatPrompt(system: system, user: user)
    }

    static func sanitizeLine(_ raw: String, maxLength: Int) -> String {
        var line = raw
        let thinkClose = "<" + "/" + "think" + ">"
        let thinkOpen = "<" + "think" + ">"
        if let closeRange = raw.range(of: thinkClose) {
            line = String(raw[closeRange.upperBound...])
        } else if let openRange = raw.range(of: thinkOpen) {
            line = String(raw[..<openRange.lowerBound])
        }
        line = line
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("\""), line.hasSuffix("\""), line.count >= 2 {
            line = String(line.dropFirst().dropLast())
        }
        if line.count > maxLength {
            line = String(line.prefix(maxLength))
        }
        return line
    }

    static func parseDanmakuLines(from response: String, maxCount: Int = 20) -> [String] {
        response
            .split(whereSeparator: \.isNewline)
            .map { sanitizeLine(String($0), maxLength: 20) }
            .filter { !$0.isEmpty && $0.count <= 20 }
            .prefix(maxCount)
            .map { String($0) }
    }

    static func parsePersonalityJSON(from response: String) -> PersonAIProfile? {
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"),
              let end = trimmed.lastIndex(of: "}") else {
            return nil
        }
        let json = String(trimmed[start...end])
        guard let data = json.data(using: .utf8) else { return nil }

        struct Payload: Decodable {
            var suggestedName: String?
            var suggestedBio: String?
            var personalityArchetype: String?
            var personalityTraits: [String]?
            var voiceStyle: String?
            var catchphrases: [String]?
            var personalitySummary: String?
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return nil
        }

        return PersonAIProfile(
            suggestedName: payload.suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines),
            suggestedBio: payload.suggestedBio?.trimmingCharacters(in: .whitespacesAndNewlines),
            personalityArchetype: payload.personalityArchetype,
            personalityTraits: payload.personalityTraits,
            voiceStyle: payload.voiceStyle,
            catchphrases: payload.catchphrases,
            personalitySummary: payload.personalitySummary,
            generatedAt: Date(),
            modelRevision: LocalLLMPreferences.modelRevision
        )
    }
}
