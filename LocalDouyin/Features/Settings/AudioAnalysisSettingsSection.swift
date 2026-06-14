import SwiftUI

struct AudioAnalysisSettingsSection: View {
    @State private var isEnabled = AudioAnalysisPreferences.isEnabled
    @State private var spectrumBars = AudioAnalysisPreferences.spectrumBarsEnabled
    @State private var beatPulse = AudioAnalysisPreferences.beatPulseEnabled
    @State private var edgeBreathing = AudioAnalysisPreferences.edgeBreathingLightEnabled
    @State private var edgeBreathingSize = AudioAnalysisPreferences.edgeBreathingSizeScale
    @State private var edgeBreathingColor = Color(uiColor: AudioAnalysisPreferences.edgeBreathingColor)
    @State private var energyMarkers = AudioAnalysisPreferences.energyMarkersEnabled
    @State private var bpmTag = AudioAnalysisPreferences.bpmTagEnabled
    @State private var danmakuEnergy = AudioAnalysisPreferences.danmakuEnergySyncEnabled
    @State private var speechDanmaku = AudioAnalysisPreferences.speechDanmakuEnabled
    @State private var loudnessNorm = AudioAnalysisPreferences.loudnessNormalizationEnabled
    @State private var skipSilence = AudioAnalysisPreferences.skipLeadingSilenceEnabled
    @State private var volumeSmooth = AudioAnalysisPreferences.crossVideoVolumeSmoothingEnabled
    @State private var alignmentScore = AudioAnalysisPreferences.beatAlignmentScoreEnabled
    @State private var rhythmTap = AudioAnalysisPreferences.rhythmTapGameEnabled

    var body: some View {
        Section {
            Toggle("音频分析", isOn: $isEnabled)

            if isEnabled {
                Group {
                    Text("视觉")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Toggle("底部频谱条", isOn: $spectrumBars)
                    Toggle("强拍边框脉冲", isOn: $beatPulse)
                    Toggle("边缘呼吸灯", isOn: $edgeBreathing)

                    if edgeBreathing {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("呼吸灯宽度")
                                Spacer()
                                Text("\(Int(edgeBreathingSize * 100))%")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Slider(
                                value: $edgeBreathingSize,
                                in: AudioAnalysisPreferences.minimumEdgeBreathingSizeScale
                                    ... AudioAnalysisPreferences.maximumEdgeBreathingSizeScale
                            )
                        }

                        ColorPicker("呼吸灯颜色", selection: $edgeBreathingColor, supportsOpacity: false)

                        edgeBreathingColorQuickPick
                    }

                    Toggle("高能进度标记", isOn: $energyMarkers)
                    Toggle("BPM 标签", isOn: $bpmTag)
                }

                Group {
                    Text("联动")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Toggle("弹幕随响度变化", isOn: $danmakuEnergy)
                    Toggle("人声段台词弹幕", isOn: $speechDanmaku)
                }

                Group {
                    Text("实用")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Toggle("响度归一化", isOn: $loudnessNorm)
                    Toggle("跳过开头静音", isOn: $skipSilence)
                    Toggle("换视频音量平滑", isOn: $volumeSmooth)
                }

                Group {
                    Text("互动")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Toggle("节拍稳定度显示", isOn: $alignmentScore)
                    Toggle("节奏点按游戏", isOn: $rhythmTap)
                }

                Text("首次播放会离线分析音轨并缓存；可在播放页看到频谱、节拍脉冲与高能段标记。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("音频分析")
        }
        .onChange(of: isEnabled) { AudioAnalysisPreferences.isEnabled = $0 }
        .onChange(of: spectrumBars) { AudioAnalysisPreferences.spectrumBarsEnabled = $0 }
        .onChange(of: beatPulse) { AudioAnalysisPreferences.beatPulseEnabled = $0 }
        .onChange(of: edgeBreathing) { AudioAnalysisPreferences.edgeBreathingLightEnabled = $0 }
        .onChange(of: edgeBreathingSize) { AudioAnalysisPreferences.edgeBreathingSizeScale = $0 }
        .onChange(of: edgeBreathingColor) { AudioAnalysisPreferences.edgeBreathingColor = UIColor($0) }
        .onChange(of: energyMarkers) { AudioAnalysisPreferences.energyMarkersEnabled = $0 }
        .onChange(of: bpmTag) { AudioAnalysisPreferences.bpmTagEnabled = $0 }
        .onChange(of: danmakuEnergy) { AudioAnalysisPreferences.danmakuEnergySyncEnabled = $0 }
        .onChange(of: speechDanmaku) { AudioAnalysisPreferences.speechDanmakuEnabled = $0 }
        .onChange(of: loudnessNorm) { AudioAnalysisPreferences.loudnessNormalizationEnabled = $0 }
        .onChange(of: skipSilence) { AudioAnalysisPreferences.skipLeadingSilenceEnabled = $0 }
        .onChange(of: volumeSmooth) { AudioAnalysisPreferences.crossVideoVolumeSmoothingEnabled = $0 }
        .onChange(of: alignmentScore) { AudioAnalysisPreferences.beatAlignmentScoreEnabled = $0 }
        .onChange(of: rhythmTap) { AudioAnalysisPreferences.rhythmTapGameEnabled = $0 }
    }

    private var edgeBreathingColorQuickPick: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("快捷色")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                ForEach(EdgeBreathingColorPresets.all) { preset in
                    Button {
                        edgeBreathingColor = Color(uiColor: preset.uiColor)
                        AudioAnalysisPreferences.edgeBreathingColor = preset.uiColor
                    } label: {
                        VStack(spacing: 4) {
                            Circle()
                                .fill(Color(uiColor: preset.uiColor))
                                .frame(width: 28, height: 28)
                                .overlay {
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5)
                                }
                            Text(preset.name)
                                .font(.caption2)
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private enum EdgeBreathingColorPresets {
    struct Preset: Identifiable {
        let id: String
        let name: String
        let uiColor: UIColor
    }

    static let all: [Preset] = [
        Preset(id: "white", name: "白", uiColor: .white),
        Preset(id: "pink", name: "粉", uiColor: UIColor(red: 1, green: 0.35, blue: 0.65, alpha: 1)),
        Preset(id: "cyan", name: "青", uiColor: UIColor(red: 0.2, green: 0.95, blue: 0.95, alpha: 1)),
        Preset(id: "purple", name: "紫", uiColor: UIColor(red: 0.65, green: 0.4, blue: 1, alpha: 1)),
        Preset(id: "gold", name: "金", uiColor: UIColor(red: 1, green: 0.82, blue: 0.35, alpha: 1)),
    ]
}
