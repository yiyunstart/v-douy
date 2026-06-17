import SwiftUI

// MARK: - Consent Sheet

struct PersonLibraryConsentSheet: View {
    let onAccept: () -> Void
    let onDecline: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("人员库仅在您的设备本地分析视频中的人脸，不会上传云端。")
                    Text("这不是 Face ID，也不会用于解锁或身份认证。")
                    Text("您可以随时在设置中关闭功能，或一键删除全部人脸数据。")
                    Text("AI 生成的昵称与简介会标注 [ai] 标识。")
                }
                .font(.body)
                .foregroundStyle(.primary)
                .padding()
            }
            .navigationTitle("隐私说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("暂不开启") {
                        onDecline()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("同意并开启") {
                        onAccept()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Management List

struct PersonManagementView: View {
    @State private var persons: [Person] = []
    @State private var loadError: String?

    private let store = PersonLibraryStore.shared

    var body: some View {
        Group {
            if let loadError {
                PersonEmptyStateView(
                    title: "加载失败",
                    systemImage: "exclamationmark.triangle",
                    message: loadError
                )
            } else if persons.isEmpty {
                PersonEmptyStateView(
                    title: "暂无人员",
                    systemImage: "person.2",
                    message: "播放视频后，系统会自动发现画面中的人物。"
                )
            } else {
                List {
                    ForEach(persons) { person in
                        NavigationLink {
                            PersonProfileView(
                                personID: person.id,
                                onPlayVideo: { mediaItemID in
                                    PersonProfileView.playFilteredVideo(
                                        personID: person.id,
                                        mediaItemID: mediaItemID
                                    )
                                },
                                onPersonRemoved: nil
                            )
                        } label: {
                            PersonRowView(person: person, store: store)
                        }
                    }
                }
            }
        }
        .navigationTitle("人员管理")
        .onAppear {
            pruneLegacyRecordsIfNeeded()
            reload()
        }
        .onReceive(store.storeDidChange) { _ in
            reload()
        }
    }

    private func pruneLegacyRecordsIfNeeded() {
        _ = try? store.pruneEmptyProposedFaceRecords()
    }

    private func reload() {
        do {
            persons = try store.allPersons()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}

private struct PersonRowView: View {
    let person: Person
    let store: PersonLibraryStore

    var body: some View {
        HStack(spacing: 12) {
            PersonAvatarThumbnail(person: person, store: store, size: 48)

            VStack(alignment: .leading, spacing: 4) {
                PersonDisplayNameView(
                    name: store.displayName(for: person),
                    showsAIBadge: store.showsAIBadge(for: person)
                )
                .font(.headline)

                if let subtitle = subtitleText {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var subtitleText: String? {
        let videos = (try? store.mediaItemIDs(forPersonID: person.id).count) ?? 0
        let portraits = (try? store.faceRecords(forPersonID: person.id))?
            .filter { !$0.portraitSquarePath.isEmpty }
            .count ?? 0
        return "\(videos) 条视频 · \(portraits) 张脸图"
    }
}

// MARK: - Components

private struct PersonEmptyStateView: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

private struct PersonAvatarThumbnail: View {
    let person: Person
    let store: PersonLibraryStore
    let size: CGFloat

    var body: some View {
        Group {
            if let image = store.portraitImage(for: person) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
                    .padding(size * 0.15)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .background(Circle().fill(Color(.secondarySystemFill)))
    }
}

#Preview("Consent") {
    PersonLibraryConsentSheet(onAccept: {}, onDecline: {})
}

#Preview("Management") {
    NavigationStack {
        PersonManagementView()
    }
}
