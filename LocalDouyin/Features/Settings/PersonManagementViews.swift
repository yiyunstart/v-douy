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

private enum PersonListFilter: String, CaseIterable, Identifiable {
    case all
    case pending

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .pending: return "待确认"
        }
    }
}

struct PersonManagementView: View {
    @State private var persons: [Person] = []
    @State private var pendingPersonIDs: Set<UUID> = []
    @State private var filter: PersonListFilter = .all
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
            } else if filteredPersons.isEmpty {
                PersonEmptyStateView(
                    title: filter == .pending ? "暂无待确认" : "暂无人员",
                    systemImage: "person.2",
                    message: filter == .pending
                        ? "所有脸图都已确认。"
                        : "播放视频后，系统会自动发现画面中的人物。"
                )
            } else {
                List {
                    Section {
                        Picker("筛选", selection: $filter) {
                            ForEach(PersonListFilter.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    Section {
                        ForEach(filteredPersons) { person in
                            NavigationLink {
                                PersonDetailView(personID: person.id)
                            } label: {
                                PersonRowView(
                                    person: person,
                                    store: store,
                                    showsPendingBadge: pendingPersonIDs.contains(person.id)
                                )
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("人员管理")
        .toolbar {
            if !pendingPersonIDs.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("全部确认") {
                        confirmAllPendingPersons()
                    }
                }
            }
        }
        .onAppear {
            pruneLegacyRecordsIfNeeded()
            reload()
        }
        .onReceive(store.storeDidChange) { _ in
            reload()
        }
    }

    private var filteredPersons: [Person] {
        switch filter {
        case .all:
            return persons
        case .pending:
            return persons.filter { pendingPersonIDs.contains($0.id) }
        }
    }

    private func pruneLegacyRecordsIfNeeded() {
        _ = try? store.pruneEmptyProposedFaceRecords()
    }

    private func reload() {
        do {
            persons = try store.allPersons()
            pendingPersonIDs = Set(try store.personIDsWithPendingConfirmation())
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func confirmAllPendingPersons() {
        do {
            for personID in pendingPersonIDs {
                try store.confirmAllProposedFaces(for: personID)
            }
            reload()
        } catch {
            loadError = error.localizedDescription
        }
    }
}

private struct PersonRowView: View {
    let person: Person
    let store: PersonLibraryStore
    var showsPendingBadge: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            PersonAvatarThumbnail(person: person, store: store, size: 48)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    PersonDisplayNameView(
                        name: store.displayName(for: person),
                        showsAIBadge: store.showsAIBadge(for: person)
                    )
                    .font(.headline)

                    if showsPendingBadge {
                        Text("待确认")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.15)))
                    }
                }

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
        guard let records = try? store.faceRecords(forPersonID: person.id) else { return nil }
        let videos = (try? store.mediaItemIDs(forPersonID: person.id).count) ?? 0
        let confirmed = records.filter {
            $0.confirmationStatus == .confirmed && !$0.portraitSquarePath.isEmpty
        }.count
        let proposed = (try? store.proposedPortraitCount(for: person.id)) ?? 0
        var parts = ["\(videos) 条视频"]
        if confirmed > 0 { parts.append("\(confirmed) 已确认") }
        if proposed > 0 { parts.append("\(proposed) 张脸图待确认") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Detail

struct PersonDetailView: View {
    let personID: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var person: Person?
    @State private var faceRecords: [FaceRecord] = []
    @State private var editedName = ""
    @State private var isEditingName = false
    @State private var showMergePicker = false
    @State private var errorMessage: String?

    private let store = PersonLibraryStore.shared
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                faceGridSection

                if person != nil {
                    Button {
                        openPersonFeedFilter()
                    } label: {
                        Label("查看 TA 的视频", systemImage: "play.rectangle.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
        .navigationTitle(person.map { store.displayName(for: $0) } ?? "人员详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .sheet(isPresented: $showMergePicker) {
            PersonMergePickerView(sourcePersonID: personID) {
                showMergePicker = false
                dismiss()
            }
        }
        .alert("操作失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear(perform: reload)
        .onReceive(store.storeDidChange) { _ in
            reload()
        }
    }

    @ViewBuilder
    private var headerSection: some View {
        if let person {
            HStack(alignment: .top, spacing: 16) {
                PersonAvatarThumbnail(person: person, store: store, size: 72)

                VStack(alignment: .leading, spacing: 8) {
                    if isEditingName {
                        TextField("名称", text: $editedName)
                            .textFieldStyle(.roundedBorder)
                        Button("保存名称") {
                            saveName()
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        PersonDisplayNameView(
                            name: store.displayName(for: person),
                            showsAIBadge: store.showsAIBadge(for: person)
                        )
                        .font(.title2.weight(.semibold))

                        if let bio = store.bio(for: person), !bio.isEmpty {
                            HStack(alignment: .top, spacing: 6) {
                                Text(bio)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                AIGeneratedBadge()
                            }
                        }

                        if let profile = person.aiProfile,
                           let summary = profile.personalitySummary,
                           !summary.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("性格")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                HStack(alignment: .top, spacing: 6) {
                                    Text(summary)
                                        .font(.subheadline)
                                    AIGeneratedBadge()
                                }
                                if let archetype = profile.personalityArchetype {
                                    Text(archetype)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if let traits = profile.personalityTraits, !traits.isEmpty {
                                    HStack {
                                        ForEach(traits, id: \.self) { trait in
                                            Text(trait)
                                                .font(.caption2)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(Color.secondary.opacity(0.15))
                                                .clipShape(Capsule())
                                        }
                                    }
                                }
                            }
                        }

                        Button("编辑名称") {
                            editedName = person.displayName ?? store.displayName(for: person)
                            isEditingName = true
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var faceGridSection: some View {
        let visibleRecords = faceRecords.filter { !$0.portraitSquarePath.isEmpty }
        let proposedCount = visibleRecords.filter { $0.confirmationStatus == .proposed }.count

        if visibleRecords.isEmpty {
            PersonEmptyStateView(
                title: "暂无脸图",
                systemImage: "face.smiling",
                message: "继续播放含该人物的视频以收集更多样本。"
            )
        } else {
            if proposedCount > 0 {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(proposedCount) 张脸图待确认")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text("播放与后台扫描会多次采样；每人最多保留 9 张最清晰头像。确认后才会用于 Feed 展示与跨视频匹配。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        confirmAll(for: personID)
                    } label: {
                        Label("全部确认", systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            Text("脸图样本")
                .font(.headline)

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(visibleRecords) { record in
                    PersonFaceCell(
                        record: record,
                        onConfirm: { confirm(record) },
                        onDelete: { delete(record) },
                        onSplit: { split(record) }
                    )
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                if faceRecords.contains(where: { $0.confirmationStatus == .proposed }) {
                    Button("全部确认") {
                        confirmAll(for: personID)
                    }
                }
                Button("合并到…") {
                    showMergePicker = true
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private func reload() {
        do {
            person = try store.allPersons().first { $0.id == personID }
            faceRecords = try store.faceRecords(forPersonID: personID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveName() {
        do {
            try store.updatePersonName(personID: personID, name: editedName)
            isEditingName = false
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func confirm(_ record: FaceRecord) {
        do {
            try store.confirmFace(recordID: record.id)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func confirmAll(for personID: UUID) {
        do {
            try store.confirmAllProposedFaces(for: personID)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ record: FaceRecord) {
        do {
            try store.deleteFace(recordID: record.id)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func split(_ record: FaceRecord) {
        do {
            _ = try store.splitFaceToNewPerson(recordID: record.id)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openPersonFeedFilter() {
        guard let person else { return }
        PersonFeedFilter.shared.apply(
            personID: person.id,
            personName: store.displayName(for: person)
        )
    }
}

// MARK: - Merge Picker

struct PersonMergePickerView: View {
    let sourcePersonID: UUID
    var onMerged: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var persons: [Person] = []
    @State private var errorMessage: String?
    @State private var pendingMergeTarget: Person?

    private let store = PersonLibraryStore.shared

    var body: some View {
        NavigationStack {
            List(persons) { person in
                Button {
                    pendingMergeTarget = person
                } label: {
                    PersonRowView(person: person, store: store)
                }
            }
            .navigationTitle("合并到…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear(perform: reload)
            .confirmationDialog(
                "合并人员",
                isPresented: Binding(
                    get: { pendingMergeTarget != nil },
                    set: { if !$0 { pendingMergeTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = pendingMergeTarget {
                    Button("合并到 \(store.displayName(for: target))", role: .destructive) {
                        merge(into: target.id)
                    }
                }
                Button("取消", role: .cancel) {
                    pendingMergeTarget = nil
                }
            } message: {
                if let target = pendingMergeTarget {
                    Text("当前人员的脸图与出现记录将并入「\(store.displayName(for: target))」，此操作不可撤销。")
                }
            }
            .alert("操作失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func reload() {
        persons = (try? store.allPersons().filter { $0.id != sourcePersonID }) ?? []
    }

    private func merge(into targetID: UUID) {
        pendingMergeTarget = nil
        do {
            try store.mergePersons(sourceID: sourcePersonID, into: targetID)
            onMerged?()
        } catch {
            errorMessage = error.localizedDescription
        }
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

private struct PersonFaceCell: View {
    let record: FaceRecord
    let onConfirm: () -> Void
    let onDelete: () -> Void
    let onSplit: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let image = UIImage(contentsOfFile: record.portraitSquarePath) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color(.secondarySystemFill)
                }
            }
            .frame(height: 100)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 4) {
                if record.confirmationStatus != .confirmed {
                    Button("确认", action: onConfirm)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                } else {
                    Text("已确认")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Button("移出", action: onSplit)
                    .font(.caption2)
                    .buttonStyle(.borderless)

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
            }
        }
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
