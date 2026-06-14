import Foundation

struct PersonDanmakuContext: Sendable {
    let personID: UUID
    let personName: String
    let mediaItemID: String
    let bio: String?
}

private struct PersonDanmakuTemplateFile: Decodable {
    let version: Int
    let pickCount: Int
    let templates: [String]
    let speechTemplates: [String]?
}

/// 从 Bundle 模板文件随机抽取弹幕；文件缺失时用内置兜底。
enum PersonDanmakuService {
    static let maxConcurrentLines = 5

    private static let resourceName = "PersonDanmakuTemplates"
    private static let lock = NSLock()
    private static var cachedTemplates: [String]?
    private static var cachedSpeechTemplates: [String]?
    private static var cachedPickCount = 3

    static func generateLines(context: PersonDanmakuContext) -> [String] {
        PersonDanmakuBackendProvider.active.generateLines(context: context)
    }

    /// 持续弹幕模式：从模板池随机抽一条。
    static func randomLine(context: PersonDanmakuContext, preferSpeech: Bool = false) -> String? {
        PersonDanmakuBackendProvider.active.randomLine(context: context, preferSpeech: preferSpeech)
    }

    static func templateGenerateLines(context: PersonDanmakuContext) -> [String] {
        templateGenerateLinesInternal(context: context)
    }

    static func templateRandomLine(context: PersonDanmakuContext, preferSpeech: Bool = false) -> String? {
        if preferSpeech, let speech = templateSpeechRandomLine(context: context) {
            return speech
        }
        let pool = loadTemplates()
        guard !pool.isEmpty else { return nil }

        for _ in 0..<12 {
            guard let template = pool.randomElement() else { break }
            if let line = render(template: template, context: context) {
                return line
            }
        }
        return nil
    }

    private static func templateGenerateLinesInternal(context: PersonDanmakuContext) -> [String] {
        let pool = loadTemplates()
        let pickCount = min(cachedPickCount, pool.count)
        guard pickCount > 0 else { return [] }

        var rng = SeededRandomNumberGenerator(
            seed: stableSeed(personID: context.personID, mediaItemID: context.mediaItemID)
        )

        var indices = Array(pool.indices)
        indices.shuffle(using: &rng)

        var lines: [String] = []
        lines.reserveCapacity(pickCount)
        for index in indices {
            guard let line = render(template: pool[index], context: context) else { continue }
            lines.append(line)
            if lines.count >= pickCount { break }
        }
        return lines
    }

    static func templateSpeechRandomLine(context: PersonDanmakuContext) -> String? {
        let pool = loadSpeechTemplates()
        guard !pool.isEmpty else { return nil }

        for _ in 0..<12 {
            guard let template = pool.randomElement() else { break }
            if let line = render(template: template, context: context) {
                return line
            }
        }
        return nil
    }

    /// 开发时可调用以丢弃缓存，重新读取 Bundle 内 JSON。
    static func reloadTemplatesFromBundle() {
        lock.lock()
        cachedTemplates = nil
        cachedSpeechTemplates = nil
        lock.unlock()
    }

    private static func loadSpeechTemplates() -> [String] {
        lock.lock()
        if let cachedSpeechTemplates {
            lock.unlock()
            return cachedSpeechTemplates
        }
        lock.unlock()

        _ = loadTemplates()
        lock.lock()
        let speech = cachedSpeechTemplates ?? fallbackSpeechTemplates()
        cachedSpeechTemplates = speech
        lock.unlock()
        return speech
    }

    private static func loadTemplates() -> [String] {
        lock.lock()
        if let cachedTemplates {
            lock.unlock()
            return cachedTemplates
        }
        lock.unlock()

        let loaded = loadTemplatesFromBundle() ?? fallbackTemplates()
        lock.lock()
        cachedTemplates = loaded.templates
        cachedSpeechTemplates = loaded.speechTemplates
        cachedPickCount = loaded.pickCount
        lock.unlock()
        return loaded.templates
    }

    private static func loadTemplatesFromBundle() -> (templates: [String], speechTemplates: [String], pickCount: Int)? {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(PersonDanmakuTemplateFile.self, from: data) else {
            return nil
        }

        let trimmed = file.templates
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !trimmed.isEmpty else { return nil }
        let speech = (file.speechTemplates ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return (trimmed, speech.isEmpty ? fallbackSpeechTemplates() : speech, max(1, file.pickCount))
    }

    private static func render(template: String, context: PersonDanmakuContext) -> String? {
        let name = context.personName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = name.isEmpty ? "我" : name
        let bio = context.bio?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if template.contains("{bio}"), bio.isEmpty {
            return nil
        }

        var line = template
            .replacingOccurrences(of: "{name}", with: displayName)
            .replacingOccurrences(of: "{bio}", with: bio)

        line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : line
    }

    private static func fallbackTemplates() -> (templates: [String], speechTemplates: [String], pickCount: Int) {
        (
            [
                "嘿，{name} 在这儿呢，你也在看这条？",
                "我就当你是在跟我聊天了，听见没？",
                "看完了记得跟我说一声，我还在这儿。",
            ],
            fallbackSpeechTemplates(),
            3
        )
    }

    private static func fallbackSpeechTemplates() -> [String] {
        [
            "（独白）{name}：这条我想认真说一句",
            "听我说，{name} 此刻就在画面里",
            "别快进，这句是说给你听的",
            "嗯…{bio}",
        ]
    }

    private static func stableSeed(personID: UUID, mediaItemID: String) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        for byte in personID.uuidString.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        for byte in mediaItemID.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return hash
    }
}

private struct SeededRandomNumberGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0xDEADBEEF : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
