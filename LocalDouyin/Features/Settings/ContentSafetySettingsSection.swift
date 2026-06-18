import SwiftUI

struct ContentSafetySettingsSection: View {
    @State private var nudeNetEnabled = ContentSafetyPreferences.nudeNetEnabled
    @State private var highlightStyle = ContentSafetyPreferences.highlightStyle
    @State private var showLabels = ContentSafetyPreferences.showLabels
    @State private var confidence = ContentSafetyPreferences.detectionConfidence
    @State private var samplingInterval = ContentSafetyPreferences.samplingInterval
    @State private var labelLeaderDistance = Double(ContentSafetyPreferences.labelLeaderDistance)
    @State private var highlightScale = Double(ContentSafetyPreferences.highlightScale)
    @State private var highlightOpacity = Double(ContentSafetyPreferences.highlightOpacity)
    @State private var nudeNetClassesExpanded = false
    @State private var showClearCacheConfirm = false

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
                Text("播放时实时检测：有缓存读缓存，无缓存按采样间隔检测并自动保存。再次播放同一段会直接用缓存。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Button("清除检测缓存", role: .destructive) {
                    showClearCacheConfirm = true
                }
                .confirmationDialog(
                    "清除全部 NudeNet 检测缓存？",
                    isPresented: $showClearCacheConfirm,
                    titleVisibility: .visible
                ) {
                    Button("清除", role: .destructive) {
                        MediaAnalysisStore.clear(kind: .safety)
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("不影响其他分析缓存。下次播放将重新实时检测。")
                }

                Picker("检测框样式", selection: $highlightStyle) {
                    ForEach(ContentSafetyHighlightStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }

                if highlightStyle != .none {
                    HStack {
                        Text("检测框大小")
                        Spacer()
                        Text(String(format: "%.0f%%", highlightScale * 100))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: $highlightScale,
                        in: Double(ContentSafetyPreferences.highlightScaleRange.lowerBound)...Double(ContentSafetyPreferences.highlightScaleRange.upperBound),
                        step: 0.05
                    )

                    HStack {
                        Text("检测框与引线透明度")
                        Spacer()
                        Text(String(format: "%.0f%%", highlightOpacity * 100))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: $highlightOpacity,
                        in: Double(ContentSafetyPreferences.highlightOpacityRange.lowerBound)...Double(ContentSafetyPreferences.highlightOpacityRange.upperBound),
                        step: 0.05
                    )

                    Text("以圆形区域显示检测结果；透明度同时作用于检测框、引线与标签。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Toggle("显示中文标签", isOn: $showLabels)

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

                if showLabels {
                    HStack {
                        Text("标签外置距离")
                        Spacer()
                        Text(String(format: "%.0f pt", labelLeaderDistance))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: $labelLeaderDistance,
                        in: Double(ContentSafetyPreferences.labelLeaderDistanceRange.lowerBound)...Double(ContentSafetyPreferences.labelLeaderDistanceRange.upperBound),
                        step: 5
                    )

                    Text("标签通过曲线引线指向圆环边缘，并自动避让重叠。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Text(highlightStyleHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("内容安全")
        }
        .onChange(of: nudeNetEnabled) { ContentSafetyPreferences.nudeNetEnabled = $0 }
        .onChange(of: highlightStyle) { ContentSafetyPreferences.highlightStyle = $0 }
        .onChange(of: showLabels) { ContentSafetyPreferences.showLabels = $0 }
        .onChange(of: confidence) { ContentSafetyPreferences.detectionConfidence = $0 }
        .onChange(of: samplingInterval) { ContentSafetyPreferences.samplingInterval = $0 }
        .onChange(of: labelLeaderDistance) { ContentSafetyPreferences.labelLeaderDistance = CGFloat($0) }
        .onChange(of: highlightScale) { ContentSafetyPreferences.highlightScale = CGFloat($0) }
        .onChange(of: highlightOpacity) { ContentSafetyPreferences.highlightOpacity = CGFloat($0) }
    }

    private var highlightStyleHint: String {
        switch highlightStyle {
        case .none:
            return "仅显示标签（若开启），不绘制检测区域。"
        case .eyeRings:
            return "四层脉冲虚线环 + 旋转圆锥渐变 + 轨道光点，霓虹眼环。"
        case .auroraGlow:
            return "多层极光圆环叠加径向光晕，冷暖三色呼吸。"
        case .glassCard:
            return "圆形磨砂底 + 彩色描边 + 顶部高光线 + 底层光晕。"
        case .flowRibbon:
            return "双层反向流光沿圆环流动 + 圆锥主环。"
        case .haloBloom:
            return "外圈柔光晕 + 内圈细圆线，整体轻盈脉动。"
        case .prismBracket:
            return "圆周四向弧角标，双层棱镜色 + 旋转光带。"
        case .orbitPulse:
            return "虚线外轨道 + 沿圆环游动的光点。"
        case .starAnchor:
            return "圆环四向菱形锚点 + 中心星芒 + 底层光晕。"
        }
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
