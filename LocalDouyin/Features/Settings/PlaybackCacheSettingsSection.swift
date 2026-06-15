import SwiftUI

struct PlaybackCacheSettingsSection: View {
    @State private var proxyEnabled = PlaybackCachePreferences.mediaProxyEnabled
    @State private var backgroundAnalysis = PlaybackCachePreferences.backgroundAnalysisEnabled
    @State private var hintsBytes: Int64 = 0
    @State private var proxyBytes: Int64 = 0

    var body: some View {
        Section("播放缓存") {
            LabeledContent("播放 Hint", value: formattedByteCount(hintsBytes))
            LabeledContent("相册代理", value: formattedByteCount(proxyBytes))

            Toggle("相册代理缓存", isOn: $proxyEnabled)
            Toggle("后台预分析", isOn: $backgroundAnalysis)

            Button("清除播放 Hint") {
                PlaybackCacheStore.shared.clear(includeProxies: false)
                refreshSizes()
            }

            Button("清除相册代理", role: .destructive) {
                MediaProxyCache.shared.clearAll()
                refreshSizes()
            }

            Button("清除全部播放缓存", role: .destructive) {
                PlaybackCacheStore.shared.clear(includeProxies: true)
                refreshSizes()
            }

            Text("播放 Hint 记录显示宽高与高能 seek 起点，冷启动可恢复上次观看位置。相册代理默认关闭，适合 iCloud / 4K 热视频。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .onAppear(perform: refreshSizes)
        .onChange(of: proxyEnabled) { PlaybackCachePreferences.mediaProxyEnabled = $0 }
        .onChange(of: backgroundAnalysis) { PlaybackCachePreferences.backgroundAnalysisEnabled = $0 }
    }

    private func refreshSizes() {
        let summary = PlaybackCacheStore.shared.byteSizeSummary()
        hintsBytes = summary.hints
        proxyBytes = summary.proxies
    }

    private func formattedByteCount(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

struct VisionAnalysisSettingsSection: View {
    @State private var isEnabled = VisionAnalysisPreferences.isEnabled

    var body: some View {
        Section("视觉分析") {
            Toggle("视觉分析缓存", isOn: $isEnabled)

            Text("显著性封面、场景标签、动物识别、镜头切分与质量分。结果写入本地 vision 缓存，不含 OCR / 语音转写。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .onAppear { isEnabled = VisionAnalysisPreferences.isEnabled }
        .onChange(of: isEnabled) { VisionAnalysisPreferences.isEnabled = $0 }
    }
}
