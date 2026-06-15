import Combine
import SwiftUI

struct HighlightExcerptSettingsSection: View {
    @State private var isEnabled = HighlightExcerptPreferences.isEnabled
    @State private var strategy = HighlightExcerptPreferences.selectionStrategy
    @State private var multiSegmentEnabled = HighlightExcerptPreferences.multiSegmentEnabled
    @State private var excerptDuration = HighlightExcerptPreferences.excerptDuration
    @State private var maxCandidates = HighlightExcerptPreferences.maxCandidates
    @State private var minGap = HighlightExcerptPreferences.minGap
    @State private var minScoreRatio = HighlightExcerptPreferences.minScoreRatio
    @State private var exhaustPolicy = HighlightExcerptPreferences.exhaustPolicy

    var body: some View {
        Group {
            Toggle("高能节选", isOn: $isEnabled)

            if isEnabled {
                Picker("节选策略", selection: $strategy) {
                    ForEach(HighlightExcerptSelectionStrategy.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()

                Text(strategy.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Toggle("多段随机", isOn: $multiSegmentEnabled)

                if multiSegmentEnabled {
                    Stepper(value: $excerptDuration, in: HighlightExcerptPreferences.excerptDurationRange, step: 1) {
                        Text("节选时长：\(Int(excerptDuration)) 秒")
                    }

                    Stepper(value: $maxCandidates, in: HighlightExcerptPreferences.maxCandidatesRange, step: 1) {
                        Text("最多候选段数：\(maxCandidates)")
                    }

                    Stepper(value: $minGap, in: HighlightExcerptPreferences.minGapRange, step: 1) {
                        Text("段间最小间隔：\(Int(minGap)) 秒")
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("最低得分比例")
                            Spacer()
                            Text("\(Int(minScoreRatio * 100))%")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(
                            value: $minScoreRatio,
                            in: HighlightExcerptPreferences.minScoreRatioRange
                        )
                    }

                    Picker("段播完后", selection: $exhaustPolicy) {
                        ForEach(HighlightExcerptExhaustPolicy.allCases) { policy in
                            Text(policy.title).tag(policy)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Text("每条视频播放约 \(Int(excerptDuration)) 秒高能片段后自动切下一条。再次遇到同一条时，优先随机未播过的片段。可在播放页左下角 ⚡ 开关。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: syncFromPreferences)
        .onReceive(HighlightExcerptPreferences.preferencesDidChange) { _ in
            syncFromPreferences()
        }
        .onChange(of: isEnabled) { HighlightExcerptPreferences.isEnabled = $0 }
        .onChange(of: strategy) { HighlightExcerptPreferences.selectionStrategy = $0 }
        .onChange(of: multiSegmentEnabled) { HighlightExcerptPreferences.multiSegmentEnabled = $0 }
        .onChange(of: excerptDuration) { HighlightExcerptPreferences.excerptDuration = $0 }
        .onChange(of: maxCandidates) { HighlightExcerptPreferences.maxCandidates = $0 }
        .onChange(of: minGap) { HighlightExcerptPreferences.minGap = $0 }
        .onChange(of: minScoreRatio) { HighlightExcerptPreferences.minScoreRatio = $0 }
        .onChange(of: exhaustPolicy) { HighlightExcerptPreferences.exhaustPolicy = $0 }
    }

    private func syncFromPreferences() {
        isEnabled = HighlightExcerptPreferences.isEnabled
        strategy = HighlightExcerptPreferences.selectionStrategy
        multiSegmentEnabled = HighlightExcerptPreferences.multiSegmentEnabled
        excerptDuration = HighlightExcerptPreferences.excerptDuration
        maxCandidates = HighlightExcerptPreferences.maxCandidates
        minGap = HighlightExcerptPreferences.minGap
        minScoreRatio = HighlightExcerptPreferences.minScoreRatio
        exhaustPolicy = HighlightExcerptPreferences.exhaustPolicy
    }
}
