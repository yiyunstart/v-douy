import SwiftUI

struct MediaAnalysisCacheSettingsSection: View {
    @State private var byteSizes: [AnalyzerKind: Int64] = [:]

    private var totalBytes: Int64 {
        byteSizes.values.reduce(0, +)
    }

    var body: some View {
        Section("分析缓存") {
            cacheRow(kind: .audio)
            cacheRow(kind: .safety)
            cacheRow(kind: .vision)
            cacheRow(kind: .segments)

            LabeledContent("合计", value: formattedByteCount(totalBytes))

            Button("清除音轨分析缓存") {
                MediaAnalysisStore.clear(kind: .audio)
                refreshSizes()
            }

            Button("清除内容安全缓存") {
                MediaAnalysisStore.clear(kind: .safety)
                refreshSizes()
            }

            Button("清除视觉分析缓存") {
                MediaAnalysisStore.clear(kind: .vision)
                refreshSizes()
            }

            Button("清除高能节选记录") {
                HighlightExcerptSegmentStore.shared.clearAll()
                refreshSizes()
            }

            Button("清除全部分析缓存", role: .destructive) {
                MediaAnalysisStore.clear(kind: nil)
                refreshSizes()
            }

            Text("分析结果保存在本地缓存，第二次播放同一视频可跳过大部分重算。修改相关设置后，对应缓存会自动失效并重算。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .onAppear(perform: refreshSizes)
    }

    @ViewBuilder
    private func cacheRow(kind: AnalyzerKind) -> some View {
        LabeledContent(kind.displayName, value: formattedByteCount(byteSizes[kind] ?? 0))
    }

    private func refreshSizes() {
        byteSizes = MediaAnalysisStore.byteSizeByKind()
    }

    private func formattedByteCount(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
