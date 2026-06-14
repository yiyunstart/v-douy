import SwiftUI

struct ContentSafetySettingsSection: View {
    @State private var nudeNetEnabled = ContentSafetyPreferences.nudeNetEnabled
    @State private var showLabels = ContentSafetyPreferences.showLabels
    @State private var showEyeRings = ContentSafetyPreferences.showEyeRings
    @State private var showBoundingBoxes = ContentSafetyPreferences.showBoundingBoxes
    @State private var confidence = ContentSafetyPreferences.detectionConfidence
    @State private var samplingInterval = ContentSafetyPreferences.samplingInterval
    @State private var nudeNetClassesExpanded = false

    private var detectionEnabled: Bool {
        nudeNetEnabled && ContentSafetyPreferences.hasAnyNudeNetClassEnabled
    }

    var body: some View {
        Section {
            Toggle("NudeNet 检测", isOn: $nudeNetEnabled)

            if nudeNetEnabled {
                DisclosureGroup("检测类别", isExpanded: $nudeNetClassesExpanded) {
                    HStack {
                        Button("全部开启") {
                            ContentSafetyPreferences.setAllNudeNetClassesEnabled(true)
                        }
                        Spacer()
                        Button("全部关闭") {
                            ContentSafetyPreferences.setAllNudeNetClassesEnabled(false)
                        }
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    .padding(.vertical, 4)

                    ForEach(NudeNetClassLabels.ordered, id: \.self) { label in
                        Toggle(
                            NudeNetClassLabels.displayName(for: label),
                            isOn: nudeNetClassBinding(label)
                        )
                    }
                }

                if !ContentSafetyPreferences.hasAnyNudeNetClassEnabled {
                    Text("未选择任何检测类别，检测不会运行。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if detectionEnabled {
                Toggle("显示眼环动画", isOn: $showEyeRings)
                Toggle("显示原始检测框", isOn: $showBoundingBoxes)
                Toggle("显示中文标签", isOn: $showLabels)

                HStack {
                    Text("置信度阈值")
                    Spacer()
                    Text(String(format: "%.2f", confidence))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $confidence, in: 0.05...0.95)

                HStack {
                    Text("采样间隔")
                    Spacer()
                    Text(String(format: "%.1f 秒", samplingInterval))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: $samplingInterval,
                    in: ContentSafetyPreferences.samplingIntervalRange,
                    step: 0.1
                )

                Text("眼环、原始框、标签可独立开关，便于对比不同展示效果。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("内容安全")
        }
        .onChange(of: nudeNetEnabled) { ContentSafetyPreferences.nudeNetEnabled = $0 }
        .onChange(of: showLabels) { ContentSafetyPreferences.showLabels = $0 }
        .onChange(of: showEyeRings) { ContentSafetyPreferences.showEyeRings = $0 }
        .onChange(of: showBoundingBoxes) { ContentSafetyPreferences.showBoundingBoxes = $0 }
        .onChange(of: confidence) { ContentSafetyPreferences.detectionConfidence = $0 }
        .onChange(of: samplingInterval) { ContentSafetyPreferences.samplingInterval = $0 }
    }

    private func nudeNetClassBinding(_ label: String) -> Binding<Bool> {
        Binding(
            get: { ContentSafetyPreferences.isNudeNetClassEnabled(label) },
            set: { ContentSafetyPreferences.setNudeNetClassEnabled(label, $0) }
        )
    }
}

#Preview {
    Form {
        ContentSafetySettingsSection()
    }
}
