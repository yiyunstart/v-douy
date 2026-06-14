import Combine
import SwiftUI

struct HighlightExcerptSettingsSection: View {
    @State private var isEnabled = HighlightExcerptPreferences.isEnabled
    @State private var strategy = HighlightExcerptPreferences.selectionStrategy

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

                Text("每条视频只播放约 10 秒高能片段，随后自动切到下一条。可在播放页左下角 ⚡ 开关。")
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
    }

    private func syncFromPreferences() {
        isEnabled = HighlightExcerptPreferences.isEnabled
        strategy = HighlightExcerptPreferences.selectionStrategy
    }
}
