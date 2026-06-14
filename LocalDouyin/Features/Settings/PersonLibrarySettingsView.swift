import SwiftUI

/// 设置 · 人员库区块（PRD P0 + P1）。
struct PersonLibrarySettingsSection: View {
    let catalog: ContentCatalog

    @State private var isEnabled = PersonLibraryPreferences.isEnabled
    @State private var backgroundIndexing = PersonLibraryPreferences.backgroundIndexingEnabled
    @State private var samplingInterval = PersonLibraryPreferences.faceSamplingInterval
    @State private var showProposedInFeed = PersonLibraryPreferences.showProposedInFeed
    @State private var aiNicknameEnabled = PersonLibraryPreferences.aiNicknameEnabled
    @State private var aiBioEnabled = PersonLibraryPreferences.aiBioEnabled
    @State private var danmakuEnabled = PersonLibraryPreferences.danmakuEnabled
    @State private var embeddingBackend = PersonLibraryPreferences.embeddingBackend
    @State private var indexProgress = PersonLibraryIndexProgress(indexedCount: 0, totalCount: 0, pendingQueueCount: 0)
    @State private var recentFailures = PersonLibraryDiagnostics.recentFailures()
    @State private var showConsent = false
    @State private var pendingEnable = false
    @State private var showDeleteConfirm = false
    @State private var showRebuildConfirm = false
    @State private var pendingBackend: FaceEmbeddingBackend?
    @State private var showBackendChangeConfirm = false
    @State private var rebuildErrorMessage: String?

    private let store = PersonLibraryStore.shared

    var body: some View {
        Section {
            Toggle("启用人脸识别", isOn: enableBinding)

            if isEnabled {
                if indexProgress.totalCount > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: indexProgress.fractionComplete)
                        Text(indexProgressLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        ForEach(recentFailures) { entry in
                            indexingDiagnosticView(entry)
                        }
                    }
                }

                Picker("播放采样间隔", selection: $samplingInterval) {
                    Text("2 秒").tag(2.0)
                    Text("4 秒").tag(4.0)
                    Text("6 秒").tag(6.0)
                    Text("8 秒").tag(8.0)
                    Text("10 秒").tag(10.0)
                }

                Picker("人脸 Re-ID", selection: $embeddingBackend) {
                    ForEach(FaceEmbeddingBackend.personLibraryCases) { backend in
                        Text(backend.displayName).tag(backend)
                    }
                }

                if !FaceEmbeddingService.isPersonLibraryEmbeddingAvailable {
                    Text("未加载 ArcFace / InspireFace 模型，人员库无法认人。请确认模型已打入安装包并在真机上验证。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if embeddingBackend == .inspireFace, let issue = FaceModelBundle.inspireFaceBundleIssue {
                    Text(issue)
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if embeddingBackend == .inspireFace, !FaceModelBundle.isInspireFaceBundled {
                    Text("InspireFace tar 包未打入安装包。请运行 scripts/setup_inspireface.sh 后重新编译。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if embeddingBackend == .inspireFace, !FaceEmbeddingService.isInspireFaceModelAvailable {
                    #if targetEnvironment(simulator)
                    Text("InspireFace 仅支持真机；模拟器请改用 ArcFace。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    #endif
                } else if embeddingBackend == .arcFace, !FaceModelBundle.isArcFaceBundled {
                    Text("ArcFace 模型未打入安装包。请运行 scripts/convert_arcface_model.sh 生成到 Resources 后重新编译。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if embeddingBackend == .arcFace, !FaceEmbeddingService.isArcFaceModelAvailable {
                    Text("ArcFace 模型加载失败，请检查安装包内模型或改用 InspireFace。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if PersonLibraryPreferences.needsEmbeddingRebuild(
                    resolvedBackend: FaceEmbeddingService.resolvedBackend()
                ) {
                    Text("特征后端与当前索引不一致，请「重建人脸索引」后再继续扫描。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if let rebuildErrorMessage {
                    Text(rebuildErrorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Toggle("后台全库索引", isOn: $backgroundIndexing)
                Toggle("Feed 显示待确认人员", isOn: $showProposedInFeed)
                Toggle("AI 自动生成昵称", isOn: $aiNicknameEnabled)
                Toggle("AI 自动生成简介", isOn: $aiBioEnabled)
                Toggle("播放页人物弹幕", isOn: $danmakuEnabled)

                NavigationLink {
                    PersonManagementView()
                } label: {
                    Label("人员管理", systemImage: "person.2.fill")
                }

                NavigationLink {
                    PersonLibraryMatchingSettingsView()
                } label: {
                    Label("归并灵敏度", systemImage: "slider.horizontal.3")
                }

                Button("重建人脸索引") {
                    showRebuildConfirm = true
                }

                Button("删除全部人脸数据", role: .destructive) {
                    showDeleteConfirm = true
                }
            }
        } header: {
            Text("人员库")
        } footer: {
            if isEnabled {
                Text("人脸与头像仅在设备本地处理。充电且息屏时系统可能加速后台补扫。")
                #if targetEnvironment(simulator)
                Text("模拟器上 Vision 人脸分析能力有限；若出现「Could not create inference context」，请改用真机验证。")
                #endif
                Text("人员库用 ArcFace / InspireFace 提取 512 维人脸身份向量，跨视频归并到同一 Person；不是 Vision FeaturePrint 那种「相似图片分类」。")
                Text("切换 ArcFace / InspireFace 会清除脸图样本并保留人员名称，随后后台重扫。")
                Text("每个视频最多抽 9 帧，只保留最清晰 1 张脸图；首视频自动确认，后续视频认出同一人时该 1 张待确认。")
                Text("播放页默认可展示本视频已识别的人员；关闭「Feed 显示待确认人员」后仅展示已确认脸图。")
                Text("开启「播放页人物弹幕」后，视频播放期间会以出镜者口吻持续发送弹幕；速度与同屏条数随机，最多 5 条。文案可在 PersonDanmakuTemplates.json 中编辑。")
            } else {
                Text("开启后可自动发现视频中的人物，并在播放页右侧展示头像。")
            }
        }
        .onAppear {
            refreshIndexProgress()
        }
        .onChange(of: samplingInterval) { value in
            PersonLibraryPreferences.faceSamplingInterval = value
        }
        .onChange(of: backgroundIndexing) { value in
            PersonLibraryPreferences.backgroundIndexingEnabled = value
            if value, isEnabled {
                PersonLibraryEngine.shared.catalogDidReload(items: catalog.playlist.items)
            }
        }
        .onChange(of: showProposedInFeed) { value in
            PersonLibraryPreferences.showProposedInFeed = value
        }
        .onChange(of: aiNicknameEnabled) { value in
            PersonLibraryPreferences.aiNicknameEnabled = value
        }
        .onChange(of: aiBioEnabled) { value in
            PersonLibraryPreferences.aiBioEnabled = value
        }
        .onChange(of: danmakuEnabled) { value in
            PersonLibraryPreferences.danmakuEnabled = value
        }
        .onChange(of: embeddingBackend) { value in
            handleEmbeddingBackendChange(value)
        }
        .onReceive(store.storeDidChange) { _ in
            refreshIndexProgress()
        }
        .onReceive(PersonLibraryEngine.shared.indexingProgressDidChange) { _ in
            refreshIndexProgress()
        }
        .onReceive(catalog.playlistDidChange) { _ in
            refreshIndexProgress()
        }
        .sheet(isPresented: $showConsent) {
            PersonLibraryConsentSheet(
                onAccept: {
                    PersonLibraryPreferences.isEnabled = true
                    isEnabled = true
                    pendingEnable = false
                    PersonLibraryEngine.shared.catalogDidReload(items: catalog.playlist.items)
                    refreshIndexProgress()
                },
                onDecline: {
                    isEnabled = false
                    pendingEnable = false
                }
            )
        }
        .confirmationDialog(
            "删除全部人脸数据？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                try? store.deleteAllData()
                PersonLibraryDiagnostics.clear()
                refreshIndexProgress()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除所有人员、脸图样本与索引记录，且无法恢复。")
        }
        .confirmationDialog(
            "重建人脸索引？",
            isPresented: $showRebuildConfirm,
            titleVisibility: .visible
        ) {
            Button("重建") {
                rebuildIndex()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除全部脸图样本与索引状态，保留已命名人员，并用当前特征后端重新扫描视频库。")
        }
        .confirmationDialog(
            "切换特征后端？",
            isPresented: $showBackendChangeConfirm,
            titleVisibility: .visible
        ) {
            Button("切换并重建") {
                applyPendingBackendChange(rebuild: true)
            }
            Button("取消", role: .cancel) {
                pendingBackend = nil
                embeddingBackend = PersonLibraryPreferences.embeddingBackend
            }
        } message: {
            if let pendingBackend {
                Text("切换到 \(pendingBackend.displayName) 会清除现有脸图样本与质心，保留人员名称后重新扫描。归并灵敏度将恢复为该后端推荐值。")
            }
        }
    }

    private var indexProgressLabel: String {
        if indexProgress.pendingQueueCount > 0 {
            return "已索引 \(indexProgress.indexedCount)/\(indexProgress.totalCount) 个视频 · 队列中 \(indexProgress.pendingQueueCount) 个"
        }
        return "已索引 \(indexProgress.indexedCount)/\(indexProgress.totalCount) 个视频（含未检测到人脸的片段）"
    }

    private var enableBinding: Binding<Bool> {
        Binding(
            get: { isEnabled },
            set: { newValue in
                if newValue {
                    if !PersonLibraryPreferences.isEnabled {
                        pendingEnable = true
                        showConsent = true
                    } else {
                        isEnabled = true
                        PersonLibraryPreferences.isEnabled = true
                        PersonLibraryEngine.shared.catalogDidReload(items: catalog.playlist.items)
                        refreshIndexProgress()
                    }
                } else {
                    isEnabled = false
                    PersonLibraryPreferences.isEnabled = false
                }
            }
        )
    }

    private func handleEmbeddingBackendChange(_ newValue: FaceEmbeddingBackend) {
        let previous = PersonLibraryPreferences.embeddingBackend
        guard newValue != previous else { return }

        if newValue.schemaVersion != PersonLibraryPreferences.embeddingSchemaVersion {
            pendingBackend = newValue
            embeddingBackend = previous
            showBackendChangeConfirm = true
        } else {
            PersonLibraryPreferences.applyEmbeddingBackend(newValue)
        }
    }

    private func applyPendingBackendChange(rebuild: Bool) {
        guard let backend = pendingBackend else { return }
        pendingBackend = nil
        PersonLibraryPreferences.applyEmbeddingBackend(backend)
        embeddingBackend = backend
        if rebuild {
            rebuildIndex()
        }
    }

    private func rebuildIndex() {
        rebuildErrorMessage = nil
        do {
            try store.rebuildFaceEmbeddingIndex()
            PersonLibraryDiagnostics.clear()
            PersonLibraryPreferences.markEmbeddingSchemaCurrent(
                using: FaceEmbeddingService.resolvedBackend()
            )
            PersonLibraryEngine.shared.catalogDidReload(items: catalog.playlist.items)
            refreshIndexProgress()
        } catch {
            rebuildErrorMessage = error.localizedDescription
        }
    }

    @ViewBuilder
    private func indexingDiagnosticView(_ entry: PersonLibraryDiagnostics.Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("索引问题")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            Text("\(entry.stage.rawValue) · \(entry.videoLabel)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(entry.message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(entry.occurredAt, format: .relative(presentation: .named))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 4)
    }

    private func refreshIndexProgress() {
        Task {
            let progress = await PersonLibraryEngine.shared.indexProgress()
            let failures = PersonLibraryDiagnostics.recentFailures()
            await MainActor.run {
                indexProgress = progress
                recentFailures = failures
            }
        }
    }
}
