import Foundation

enum LlamaEngineState: Equatable, Sendable {
    case unavailable
    case modelMissing
    case idle
    case loading
    case ready
    case failed(String)
}

enum LlamaInferenceError: LocalizedError {
    case unavailable
    case modelMissing
    case notReady
    case foregroundRequired
    case playbackDeferred
    case inferenceFailed

    var errorDescription: String? {
        switch self {
        case .unavailable: return "端侧 LLM 未链接（仅真机构建可用）。"
        case .modelMissing: return "未找到 GGUF 模型文件。"
        case .notReady: return "LLM 引擎尚未就绪。"
        case .foregroundRequired: return "App 需在前台才能运行 Metal 推理。"
        case .playbackDeferred: return "播放中已推迟 LLM 推理。"
        case .inferenceFailed: return "LLM 推理失败，已重置引擎。"
        }
    }
}

final class LlamaInferenceEngine: @unchecked Sendable {
    static let shared = LlamaInferenceEngine()

    private let stateLock = NSLock()
    private var state: LlamaEngineState = .idle

    #if LLAMA_CPP_LINKED
    private var context: LlamaContext?
    #endif

    private init() {
        if !LlamaModelBundle.shared.isBundledModelAvailable {
            state = .modelMissing
        }
        #if !LLAMA_CPP_LINKED
        state = .unavailable
        #endif
    }

    var currentState: LlamaEngineState {
        stateLock.lock()
        defer { stateLock.unlock() }
        return state
    }

    var isReady: Bool {
        if case .ready = currentState { return true }
        return false
    }

    func warmUpIfNeeded() async {
        guard LocalLLMPreferences.shouldRunGeneration else { return }
        #if LLAMA_CPP_LINKED
        await LLMRuntimeGate.shared.waitUntilInferenceAllowed()
        do {
            _ = try await ensureContext()
        } catch {
            updateState(.failed(error.localizedDescription))
        }
        #endif
    }

    func generate(prompt: String, maxTokens: Int32 = 256) async throws -> String {
        guard LocalLLMPreferences.shouldRunGeneration else {
            throw LlamaInferenceError.unavailable
        }
        #if LLAMA_CPP_LINKED
        await LLMRuntimeGate.shared.waitUntilInferenceAllowed()
        guard await LLMRuntimeGate.shared.allowsInference else {
            throw LlamaInferenceError.playbackDeferred
        }

        do {
            let context = try await ensureContext()
            let result = try await LlamaInferenceExecutor.shared.run {
                try context.generateComplete(prompt: prompt, maxTokens: maxTokens)
            }
            if result.isEmpty {
                invalidateContext()
                throw LlamaInferenceError.inferenceFailed
            }
            return result
        } catch let error as LlamaInferenceError {
            invalidateContext()
            throw error
        } catch {
            invalidateContext()
            throw LlamaInferenceError.inferenceFailed
        }
        #else
        throw LlamaInferenceError.unavailable
        #endif
    }

    #if LLAMA_CPP_LINKED
    private func ensureContext() async throws -> LlamaContext {
        if let context {
            return context
        }

        updateState(.loading)
        let path = try LlamaModelBundle.shared.resolvedModelPath()

        do {
            let created = try await LlamaInferenceExecutor.shared.run {
                try LlamaContext.create_context(path: path)
            }
            context = created
            updateState(.ready)
            return created
        } catch {
            updateState(.failed(error.localizedDescription))
            throw error
        }
    }

    private func invalidateContext() {
        context = nil
        updateState(.idle)
    }
    #endif

    private func updateState(_ newState: LlamaEngineState) {
        stateLock.lock()
        state = newState
        stateLock.unlock()
    }
}
