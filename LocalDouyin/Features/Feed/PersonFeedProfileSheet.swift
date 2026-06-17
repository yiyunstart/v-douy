import SwiftUI

/// 人员详情（播放页 Sheet / 设置 · 人员管理共用）。
struct PersonProfileView: View {
    let personID: UUID
    var onPlayVideo: ((String) -> Void)?
    var onCorrectionComplete: (() -> Void)?
    var onPersonRemoved: (() -> Void)?
    var showsDismissButton = false

    @Environment(\.dismiss) private var dismiss
    @State private var person: Person?
    @State private var faceRecords: [FaceRecord] = []
    @State private var appearances: [PersonMediaAppearance] = []
    @State private var videoItems: [MediaItem] = []
    @State private var showVectorSamples = false
    @State private var zoomImage: UIImage?
    @State private var loadError: String?

    @State private var isEditingName = false
    @State private var editedName = ""
    @State private var showMergePicker = false
    @State private var errorMessage: String?
    @State private var pendingDeleteRecord: FaceRecord?
    @State private var splitNewPersonID: UUID?
    @State private var navigateToPersonID: UUID?

    private let store = PersonLibraryStore.shared
    private let videoColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
    private let chipColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let loadError {
                    feedProfileEmpty(
                        title: "加载失败",
                        systemImage: "exclamationmark.triangle",
                        message: loadError
                    )
                } else if let person {
                    profileHeader(person: person)
                    statsRow
                    videoSection
                    portraitSection(person: person)
                    vectorSamplesSection
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .navigationTitle(person.map { store.displayName(for: $0) } ?? "人员详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDismissButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                correctionMenu
            }
        }
        .sheet(isPresented: $showMergePicker) {
            PersonMergePickerView(sourcePersonID: personID) {
                showMergePicker = false
                handlePersonRemovedAfterMerge()
            }
        }
        .navigationDestination(isPresented: Binding(
            get: { navigateToPersonID != nil },
            set: { if !$0 { navigateToPersonID = nil } }
        )) {
            if let navigateToPersonID {
                PersonProfileView(
                    personID: navigateToPersonID,
                    onPlayVideo: onPlayVideo,
                    onCorrectionComplete: onCorrectionComplete,
                    onPersonRemoved: onPersonRemoved,
                    showsDismissButton: showsDismissButton
                )
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { zoomImage != nil },
            set: { if !$0 { zoomImage = nil } }
        )) {
            if let zoomImage {
                PersonImageZoomView(image: zoomImage) {
                    self.zoomImage = nil
                }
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
        .confirmationDialog(
            "删除这张脸图样本？",
            isPresented: Binding(
                get: { pendingDeleteRecord != nil },
                set: { if !$0 { pendingDeleteRecord = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let record = pendingDeleteRecord {
                Button("删除", role: .destructive) {
                    performDelete(record)
                }
            }
            Button("取消", role: .cancel) {
                pendingDeleteRecord = nil
            }
        } message: {
            Text("将移除此条视频的 portrait 与向量样本；若这是最后一张脸图，整个人员也会被删除。")
        }
        .alert("已拆为新人员", isPresented: Binding(
            get: { splitNewPersonID != nil },
            set: { if !$0 { splitNewPersonID = nil } }
        )) {
            if splitNewPersonID != nil {
                Button("查看新人员") {
                    if let id = splitNewPersonID {
                        navigateToPersonID = id
                    }
                    splitNewPersonID = nil
                }
            }
            Button("知道了", role: .cancel) {
                splitNewPersonID = nil
            }
        } message: {
            Text("这张脸图已从当前人员移出，并创建了新的人员档案。")
        }
        .onAppear(perform: reload)
        .onReceive(store.storeDidChange) { _ in
            reload()
        }
    }

    @ViewBuilder
    private var correctionMenu: some View {
        Menu {
            Button {
                beginEditingName()
            } label: {
                Label("编辑名称", systemImage: "pencil")
            }
            Button {
                showMergePicker = true
            } label: {
                Label("和 TA 是同一个人", systemImage: "person.2.badge.gearshape")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .disabled(person == nil)
    }

    static func playFilteredVideo(personID: UUID, mediaItemID: String) {
        let store = PersonLibraryStore.shared
        let personName: String
        if let person = try? store.allPersons().first(where: { $0.id == personID }) {
            personName = store.displayName(for: person)
        } else {
            personName = "TA"
        }
        let seekTimestamp = try? store.bestTimestamp(forPersonID: personID, mediaItemID: mediaItemID)
        PersonFeedFilter.shared.apply(
            personID: personID,
            personName: personName,
            startAt: mediaItemID,
            seekTo: seekTimestamp
        )
    }

    @ViewBuilder
    private func profileHeader(person: Person) -> some View {
        HStack(alignment: .top, spacing: 16) {
            FeedProfileAvatar(person: person, store: store, size: 80)

            VStack(alignment: .leading, spacing: 8) {
                if isEditingName {
                    TextField("名称", text: $editedName)
                        .textFieldStyle(.roundedBorder)
                    HStack(spacing: 10) {
                        Button("保存") { saveName() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button("取消") {
                            isEditingName = false
                        }
                        .controlSize(.small)
                    }
                } else {
                    FeedProfileDisplayName(
                        name: store.displayName(for: person),
                        showsAIBadge: store.showsAIBadge(for: person)
                    )
                    .font(.title2.weight(.bold))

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
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }

    private var statsRow: some View {
        HStack(spacing: 0) {
            statItem(value: "\(videoItems.count)", label: "视频")
            Divider().frame(height: 28)
            statItem(value: "\(faceRecords.filter { !$0.portraitSquarePath.isEmpty }.count)", label: "脸图")
            Divider().frame(height: 28)
            statItem(
                value: "\(faceRecords.filter { $0.alignedChipPath?.isEmpty == false }.count)",
                label: "向量样本"
            )
        }
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemGroupedBackground)))
    }

    private func statItem(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline.monospacedDigit())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var videoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("出镜视频")
                .font(.headline)

            if videoItems.isEmpty {
                Text("暂无关联视频")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: videoColumns, spacing: 6) {
                    ForEach(videoItems, id: \.id) { item in
                        Button {
                            onPlayVideo?(item.id)
                        } label: {
                            PersonVideoThumbnailCell(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func portraitSection(person: Person) -> some View {
        let portraits = faceRecords.filter { !$0.portraitSquarePath.isEmpty }

        if !portraits.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("展示头像")
                        .font(.headline)
                    Spacer()
                    Text("长按纠错")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: videoColumns, spacing: 6) {
                    ForEach(portraits) { record in
                        portraitCell(record: record, person: person)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func portraitCell(record: FaceRecord, person: Person) -> some View {
        let isAvatar = person.avatarFaceID == record.id
        Button {
            if let image = UIImage(contentsOfFile: record.portraitSquarePath) {
                zoomImage = image
            }
        } label: {
            PersonGalleryThumb(
                image: UIImage(contentsOfFile: record.portraitSquarePath),
                caption: portraitCaption(for: record, isAvatar: isAvatar)
            )
            .overlay(alignment: .topTrailing) {
                if isAvatar {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                        .padding(4)
                        .background(Circle().fill(.black.opacity(0.55)))
                        .padding(4)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                splitFace(record)
            } label: {
                Label("这不是 TA", systemImage: "person.badge.plus")
            }
            Button {
                setAvatar(record)
            } label: {
                Label("设为展示头像", systemImage: "star")
            }
            Button(role: .destructive) {
                pendingDeleteRecord = record
            } label: {
                Label("删除这张样本", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var vectorSamplesSection: some View {
        let chipRecords = faceRecords.filter { record in
            guard let path = record.alignedChipPath, !path.isEmpty else { return false }
            return FileManager.default.fileExists(atPath: path)
        }

        DisclosureGroup(isExpanded: $showVectorSamples) {
            if chipRecords.isEmpty {
                Text("暂无 aligned chip（112×112 对齐脸图）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            } else {
                LazyVGrid(columns: chipColumns, spacing: 6) {
                    ForEach(chipRecords) { record in
                        Button {
                            if let path = record.alignedChipPath,
                               let image = UIImage(contentsOfFile: path) {
                                zoomImage = image
                            }
                        } label: {
                            PersonGalleryThumb(
                                image: chipPathImage(for: record),
                                caption: chipCaption(for: record)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 6)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("向量计算样本（调试）")
                    .font(.headline)
                Text("112×112 ArcFace 对齐脸 · 与展示头像（2.5× 方形裁切）用途不同")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("修改对齐逻辑后请「重建人脸索引」以刷新 chip。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func reload() {
        do {
            let fetched = try store.allPersons().first { $0.id == personID }
            if fetched == nil {
                if person != nil {
                    handlePersonRemovedAfterMerge()
                }
                return
            }
            person = fetched
            faceRecords = try store.faceRecords(forPersonID: personID)
            appearances = try store.mediaAppearances(forPersonID: personID)
            let mediaIDs = Set(appearances.map(\.mediaItemID))
            videoItems = ContentCatalog.shared.playlist.items.filter { mediaIDs.contains($0.id) }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func beginEditingName() {
        guard let person else { return }
        editedName = person.displayName ?? store.displayName(for: person)
        isEditingName = true
    }

    private func saveName() {
        do {
            try store.updatePersonName(personID: personID, name: editedName)
            isEditingName = false
            reload()
            onCorrectionComplete?()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func splitFace(_ record: FaceRecord) {
        do {
            let newPersonID = try store.splitFaceToNewPerson(recordID: record.id)
            reload()
            onCorrectionComplete?()
            splitNewPersonID = newPersonID
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func setAvatar(_ record: FaceRecord) {
        do {
            try store.setPortraitAsAvatar(recordID: record.id)
            reload()
            onCorrectionComplete?()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performDelete(_ record: FaceRecord) {
        pendingDeleteRecord = nil
        do {
            try store.deleteFace(recordID: record.id)
            if try store.allPersons().first(where: { $0.id == personID }) == nil {
                handlePersonRemovedAfterMerge()
            } else {
                reload()
                onCorrectionComplete?()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handlePersonRemovedAfterMerge() {
        if PersonFeedFilter.shared.personID == personID {
            PersonFeedFilter.shared.clear()
        }
        onPersonRemoved?()
        dismiss()
    }

    private func portraitCaption(for record: FaceRecord, isAvatar: Bool) -> String {
        let quality = String(format: "Q %.2f", record.qualityScore)
        return isAvatar ? "\(quality) · 展示" : quality
    }

    private func chipCaption(for record: FaceRecord) -> String {
        String(format: "v%d · Q%.2f", record.embeddingSchemaVersion, record.qualityComposite ?? record.qualityScore)
    }

    private func chipPathImage(for record: FaceRecord) -> UIImage? {
        guard let path = record.alignedChipPath else { return nil }
        return UIImage(contentsOfFile: path)
    }

    @ViewBuilder
    private func feedProfileEmpty(title: String, systemImage: String, message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

// MARK: - Merge Picker

struct PersonMergePickerView: View {
    let sourcePersonID: UUID
    var onMerged: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var persons: [Person] = []
    @State private var searchText = ""
    @State private var errorMessage: String?
    @State private var pendingMergeTarget: Person?

    private let store = PersonLibraryStore.shared

    private var filteredPersons: [Person] {
        guard !searchText.isEmpty else { return persons }
        let query = searchText.lowercased()
        return persons.filter {
            store.displayName(for: $0).lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List(filteredPersons) { person in
                Button {
                    pendingMergeTarget = person
                } label: {
                    PersonMergePickerRow(person: person, store: store)
                }
            }
            .searchable(text: $searchText, prompt: "搜索人员")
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
            dismiss()
            onMerged?()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct PersonMergePickerRow: View {
    let person: Person
    let store: PersonLibraryStore

    var body: some View {
        HStack(spacing: 12) {
            FeedProfileAvatar(person: person, store: store, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                FeedProfileDisplayName(
                    name: store.displayName(for: person),
                    showsAIBadge: store.showsAIBadge(for: person)
                )
                .font(.body.weight(.medium))
                if let subtitle = subtitleText {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitleText: String? {
        let videos = (try? store.mediaItemIDs(forPersonID: person.id).count) ?? 0
        let portraits = (try? store.faceRecords(forPersonID: person.id))?
            .filter { !$0.portraitSquarePath.isEmpty }
            .count ?? 0
        return "\(videos) 条视频 · \(portraits) 张脸图"
    }
}

/// 播放页点头像 · 半屏 Sheet 包装。
struct PersonFeedProfileSheet: View {
    let personID: UUID
    var onPlayVideo: ((String) -> Void)?
    var onCorrectionComplete: (() -> Void)?
    var onPersonRemoved: (() -> Void)?

    var body: some View {
        NavigationStack {
            PersonProfileView(
                personID: personID,
                onPlayVideo: onPlayVideo,
                onCorrectionComplete: onCorrectionComplete,
                onPersonRemoved: onPersonRemoved,
                showsDismissButton: true
            )
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Thumbnail & Gallery

private struct PersonVideoThumbnailCell: View {
    let item: MediaItem
    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Color(.secondarySystemFill)
                        Image(systemName: "play.rectangle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(9 / 16, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(item.displayName ?? "视频")
                .font(.caption2)
                .lineLimit(2)
                .foregroundStyle(.primary)
        }
        .task(id: item.id) {
            thumbnail = await ThumbnailPipeline.shared.loadThumbnail(
                for: item,
                size: CGSize(width: 180, height: 320)
            )
        }
    }
}

private struct PersonGalleryThumb: View {
    let image: UIImage?
    let caption: String

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color(.secondarySystemFill)
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(caption)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

// MARK: - Zoom

private struct PersonImageZoomView: View {
    let image: UIImage
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            PersonZoomableScrollView(image: image)
                .background(Color.black)
                .ignoresSafeArea()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", action: onClose)
                            .foregroundStyle(.white)
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
        }
    }
}

private struct PersonZoomableScrollView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.backgroundColor = .black
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.imageView?.image = image
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }
    }
}

// MARK: - Shared chrome (Feed-local copies)

private struct FeedProfileAvatar: View {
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

private struct FeedProfileDisplayName: View {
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
