import SwiftUI

/// PRD §9.4：`[ai]` 独立 Badge，secondary 色。
struct AIGeneratedBadge: View {
    var body: some View {
        Text("ai")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(.tertiarySystemFill))
            )
            .accessibilityLabel("AI 生成")
    }
}

struct PersonDisplayNameView: View {
    let name: String
    let showsAIBadge: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(name)
            if showsAIBadge {
                AIGeneratedBadge()
            }
        }
    }
}
