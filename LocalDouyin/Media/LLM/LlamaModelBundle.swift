import Foundation

enum LlamaModelBundleError: LocalizedError {
    case modelNotFound

    var errorDescription: String? {
        switch self {
        case .modelNotFound:
            return "未找到端侧 LLM 模型文件，请运行 scripts/setup_llama.sh。"
        }
    }
}

final class LlamaModelBundle {
    static let shared = LlamaModelBundle()

    static let bundledFileName = "Qwen3-4B-Instruct-2507-Q4_K_M"
    static let bundledFileExtension = "gguf"

    var isBundledModelAvailable: Bool {
        bundledModelURL() != nil
    }

    func bundledModelURL() -> URL? {
        if let url = Bundle.main.url(
            forResource: Self.bundledFileName,
            withExtension: Self.bundledFileExtension
        ) {
            return url
        }
        let fallback = Bundle.main.bundleURL
            .appendingPathComponent("Models/\(Self.bundledFileName).\(Self.bundledFileExtension)")
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    func resolvedModelPath() throws -> String {
        guard let url = bundledModelURL() else {
            throw LlamaModelBundleError.modelNotFound
        }
        return url.path
    }

    func formattedModelSize() -> String? {
        guard let url = bundledModelURL(),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else {
            return nil
        }
        let gb = Double(size) / 1_073_741_824
        return String(format: "%.1f GB", gb)
    }
}
