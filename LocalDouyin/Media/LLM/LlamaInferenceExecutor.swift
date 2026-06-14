import Foundation

/// 串行执行 llama 推理，避免阻塞主线程；Metal 仅在前台时提交。
final class LlamaInferenceExecutor: @unchecked Sendable {
    static let shared = LlamaInferenceExecutor()

    private let queue = DispatchQueue(label: "com.localdouyin.llama.inference", qos: .utility)

    private init() {}

    func run<T>(_ work: @Sendable @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
