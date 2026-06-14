import SwiftUI

/// 人员库 · 聚类 / 合并阈值（仅影响之后新检测到的脸图如何归人）。
struct PersonLibraryMatchingSettingsView: View {
    @State private var matchPreset: MatchThresholdPreset = .recommended
    @State private var marginPreset: AmbiguousMarginPreset = .medium
    @State private var prototypeLimit: PrototypeLimitPreset = .five

    private var activeBackend: FaceEmbeddingBackend {
        FaceEmbeddingService.resolvedPersonLibraryBackend() ?? .arcFace
    }

    var body: some View {
        Form {
            Section {
                Picker("合并宽松度", selection: $matchPreset) {
                    ForEach(MatchThresholdPreset.allCases) { preset in
                        Text(preset.label(for: activeBackend)).tag(preset)
                    }
                }

                Picker("歧义保护", selection: $marginPreset) {
                    ForEach(AmbiguousMarginPreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }

                Picker("脸图原型数", selection: $prototypeLimit) {
                    ForEach(PrototypeLimitPreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
            } header: {
                Text("人物归并")
            } footer: {
                Text("合并宽松度越小，越不容易把不同人合成一人。歧义保护在两名候选人距离接近时优先新建人物。调整仅对之后新扫描的脸图生效；已合并的请在人员管理里「移出」或重建索引。")
            }

            Section {
                LabeledContent("当前合并阈值", value: String(format: "%.2f", PersonLibraryPreferences.matchThreshold))
                LabeledContent("当前歧义间距", value: marginLabel(PersonLibraryPreferences.ambiguousMatchMargin))
                LabeledContent("当前原型数", value: "\(PersonLibraryPreferences.matchPrototypeLimit)")
            }

            Section {
                Button("恢复推荐默认值") {
                    applyDefaults()
                }
            }
        }
        .navigationTitle("归并灵敏度")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadFromPreferences)
        .onChange(of: matchPreset) { preset in
            PersonLibraryPreferences.matchThreshold = preset.threshold(for: activeBackend)
        }
        .onChange(of: marginPreset) { preset in
            PersonLibraryPreferences.ambiguousMatchMargin = preset.margin
        }
        .onChange(of: prototypeLimit) { preset in
            PersonLibraryPreferences.matchPrototypeLimit = preset.count
        }
    }

    private func loadFromPreferences() {
        matchPreset = MatchThresholdPreset.closest(
            to: PersonLibraryPreferences.matchThreshold,
            backend: activeBackend
        )
        marginPreset = AmbiguousMarginPreset.closest(to: PersonLibraryPreferences.ambiguousMatchMargin)
        prototypeLimit = PrototypeLimitPreset.closest(to: PersonLibraryPreferences.matchPrototypeLimit)
    }

    private func applyDefaults() {
        PersonLibraryPreferences.resetMatchingTunablesToDefaults(for: activeBackend)
        loadFromPreferences()
    }

    private func marginLabel(_ margin: Float) -> String {
        margin > 0 ? String(format: "%.2f", margin) : "关闭"
    }
}

// MARK: - Presets

private enum MatchThresholdPreset: String, CaseIterable, Identifiable {
    case strict
    case recommended
    case standard
    case loose

    var id: String { rawValue }

    func threshold(for backend: FaceEmbeddingBackend) -> Float {
        switch backend {
        case .featurePrint:
            switch self {
            case .strict: return 0.18
            case .recommended: return 0.24
            case .standard: return 0.30
            case .loose: return 0.35
            }
        case .arcFace, .inspireFace:
            switch self {
            case .strict: return 0.32
            case .recommended: return 0.38
            case .standard: return 0.42
            case .loose: return 0.48
            }
        }
    }

    func label(for backend: FaceEmbeddingBackend) -> String {
        let value = threshold(for: backend)
        switch self {
        case .strict: return String(format: "严格（%.2f）· 少误合并", value)
        case .recommended: return String(format: "推荐（%.2f）", value)
        case .standard: return String(format: "标准（%.2f）", value)
        case .loose: return String(format: "宽松（%.2f）· 易合并", value)
        }
    }

    static func closest(to value: Float, backend: FaceEmbeddingBackend) -> MatchThresholdPreset {
        allCases.min {
            abs($0.threshold(for: backend) - value) < abs($1.threshold(for: backend) - value)
        } ?? .recommended
    }
}

private enum AmbiguousMarginPreset: String, CaseIterable, Identifiable {
    case strong
    case medium
    case weak
    case off

    var id: String { rawValue }

    var margin: Float {
        switch self {
        case .strong: return 0.08
        case .medium: return 0.05
        case .weak: return 0.03
        case .off: return 0
        }
    }

    var label: String {
        switch self {
        case .strong: return "强（0.08）"
        case .medium: return "中（0.05）"
        case .weak: return "弱（0.03）"
        case .off: return "关闭"
        }
    }

    static func closest(to value: Float) -> AmbiguousMarginPreset {
        allCases.min { abs($0.margin - value) < abs($1.margin - value) } ?? .medium
    }
}

private enum PrototypeLimitPreset: String, CaseIterable, Identifiable {
    case three
    case five
    case seven

    var id: String { rawValue }

    var count: Int {
        switch self {
        case .three: return 3
        case .five: return 5
        case .seven: return 7
        }
    }

    var label: String {
        switch self {
        case .three: return "3 张"
        case .five: return "5 张（推荐）"
        case .seven: return "7 张"
        }
    }

    static func closest(to value: Int) -> PrototypeLimitPreset {
        allCases.min { abs($0.count - value) < abs($1.count - value) } ?? .five
    }
}

#Preview {
    NavigationStack {
        PersonLibraryMatchingSettingsView()
    }
}
