import SwiftUI

struct LocalLLMSettingsSection: View {
    @State private var engineState: LlamaEngineState = LlamaInferenceEngine.shared.currentState
    @State private var isWarmingUp = false

    var body: some View {
        Section("端侧 AI（llama）") {
            Toggle("启用端侧 LLM", isOn: Binding(
                get: { LocalLLMPreferences.isEnabled },
                set: { LocalLLMPreferences.isEnabled = $0 }
            ))

            if LocalLLMPreferences.isEnabled {
                Toggle("LLM 人物弹幕", isOn: Binding(
                    get: { LocalLLMPreferences.danmakuEnabled },
                    set: { LocalLLMPreferences.danmakuEnabled = $0 }
                ))
                Toggle("视频盲盒预告", isOn: Binding(
                    get: { LocalLLMPreferences.teaserEnabled },
                    set: { LocalLLMPreferences.teaserEnabled = $0 }
                ))
                Toggle("人物性格与人设", isOn: Binding(
                    get: { LocalLLMPreferences.personalityEnabled },
                    set: { LocalLLMPreferences.personalityEnabled = $0 }
                ))
            }

            LabeledContent("模型", value: "Qwen3-4B-Instruct Q4")
            LabeledContent("模型文件", value: modelFileStatus)
            LabeledContent("引擎状态", value: engineStatusText)

            if LocalLLMPreferences.isEnabled, LlamaModelBundle.shared.isBundledModelAvailable {
                Button(isWarmingUp ? "加载中…" : "预加载模型") {
                    warmUpModel()
                }
                .disabled(isWarmingUp)
            }

            Text("生成在后台索引阶段完成；播放时只读缓存，不会实时推理。播放视频期间会自动暂停 LLM，切到设置页或离开 Feed 后再继续。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var modelFileStatus: String {
        if LlamaModelBundle.shared.isBundledModelAvailable {
            if let size = LlamaModelBundle.shared.formattedModelSize() {
                return "已打包（\(size)）"
            }
            return "已打包"
        }
        return "未找到（运行 scripts/setup_llama.sh）"
    }

    private var engineStatusText: String {
        switch engineState {
        case .unavailable: return "不可用（模拟器或未链接）"
        case .modelMissing: return "模型缺失"
        case .idle: return "待命"
        case .loading: return "加载中"
        case .ready: return "就绪"
        case .failed(let message): return "失败：\(message)"
        }
    }

    private func warmUpModel() {
        isWarmingUp = true
        engineState = .loading
        Task {
            await LlamaInferenceEngine.shared.warmUpIfNeeded()
            await MainActor.run {
                engineState = LlamaInferenceEngine.shared.currentState
                isWarmingUp = false
            }
        }
    }
}
