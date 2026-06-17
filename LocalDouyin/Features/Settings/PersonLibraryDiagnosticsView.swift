import SwiftUI

struct PersonLibraryDiagnosticsView: View {
    @State private var vectorCount = 0
    @State private var hardPairCount = 0
    @State private var metrics = PersonLibraryEvaluationMetrics(
        far: 0,
        frr: 0,
        ambiguousRate: 0,
        pairCount: 0,
        evaluatedAt: Date()
    )
    @State private var categorySummaries: [PersonLibraryEvaluation.GoldenCategorySummary] = []
    @State private var organizeResult: String?
    @State private var reembedResult: String?

    private let store = PersonLibraryStore.shared

    var body: some View {
        Form {
            Section("向量索引") {
                LabeledContent("索引向量数", value: "\(vectorCount)")
                LabeledContent("HNSW 模式", value: vectorCount > PersonLibraryPreferences.bruteForceThreshold ? "启用" : "暴力 Top-K")
            }

            Section("评测快照") {
                LabeledContent("FAR", value: percent(metrics.far))
                LabeledContent("FRR", value: percent(metrics.frr))
                LabeledContent("Ambiguous", value: percent(metrics.ambiguousRate))
                LabeledContent("黄金对数", value: "\(metrics.pairCount)")
            }

            if !categorySummaries.isEmpty {
                Section("黄金集分类") {
                    ForEach(categorySummaries, id: \.category) { summary in
                        LabeledContent(
                            summary.category,
                            value: "\(summary.pairCount)（同 \(summary.sameCount) / 异 \(summary.differentCount)）"
                        )
                    }
                }
            }

            Section("反馈闭环") {
                LabeledContent("Hard pairs", value: "\(hardPairCount)")
            }

            Section("维护") {
                Button("整理人物（Chinese Whispers）") {
                    runOrganize()
                }
                Button("重建向量索引") {
                    try? store.rebuildVectorIndexOnly()
                    refresh()
                }
                Button("从 Aligned Chip Re-embed") {
                    runReembed()
                }
                Button("重新评测黄金集") {
                    runEvaluation()
                }
            }

            if let organizeResult {
                Section("整理结果") {
                    Text(organizeResult)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let reembedResult {
                Section("Re-embed") {
                    Text(reembedResult)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("人员库诊断")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: refresh)
    }

    private func refresh() {
        vectorCount = store.embeddingIndexVectorCount()
        hardPairCount = (try? store.hardPairCount()) ?? 0
        runEvaluation()
    }

    private func runEvaluation() {
        let pairs = PersonLibraryEvaluation.loadBundledGoldenPairs()
        metrics = PersonLibraryEvaluation.evaluate(pairs: pairs)
        categorySummaries = PersonLibraryEvaluation.categorySummaries(for: pairs)
    }

    private func runOrganize() {
        do {
            let applied = try store.organizePersonGraph()
            organizeResult = applied > 0 ? "已自动合并 \(applied) 组建议。" : "未发现高置信合并建议。"
            refresh()
        } catch {
            organizeResult = error.localizedDescription
        }
    }

    private func runReembed() {
        do {
            let count = try store.reembedFromChips()
            reembedResult = "已 re-embed \(count) 条 chip 记录。"
            refresh()
        } catch {
            reembedResult = error.localizedDescription
        }
    }

    private func percent(_ value: Float) -> String {
        String(format: "%.2f%%", value * 100)
    }
}
