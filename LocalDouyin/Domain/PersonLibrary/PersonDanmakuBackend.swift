import Foundation

protocol PersonDanmakuBackend: Sendable {
    func randomLine(context: PersonDanmakuContext, preferSpeech: Bool) -> String?
    func generateLines(context: PersonDanmakuContext) -> [String]
}

struct TemplatePersonDanmakuBackend: PersonDanmakuBackend {
    func randomLine(context: PersonDanmakuContext, preferSpeech: Bool) -> String? {
        PersonDanmakuService.templateRandomLine(context: context, preferSpeech: preferSpeech)
    }

    func generateLines(context: PersonDanmakuContext) -> [String] {
        PersonDanmakuService.templateGenerateLines(context: context)
    }
}

enum PersonDanmakuBackendProvider {
    static let active: PersonDanmakuBackend = TemplatePersonDanmakuBackend()
}
