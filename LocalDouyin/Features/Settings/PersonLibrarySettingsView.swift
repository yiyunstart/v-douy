import SwiftUI

/// 设置 · 人员库区块（PRD P0 + P1）。
struct PersonLibrarySettingsSection: View {
    let catalog: ContentCatalog

    @State private var isEnabled = PersonLibraryPreferences.isEnabled
    @State private var portraitCachingEnabled = PersonLibraryPreferences.portraitCachingEnabled
    @State private var faceRecognitionEnabled = PersonLibraryPreferences.faceRecognitionEnabled
    @State private var backgroundIndexing = PersonLibraryPreferences.backgroundIndexingEnabled
    @State private var samplingInterval = PersonLibraryPreferences.faceSamplingInterval
    @State private var aiNicknameEnabled = PersonLibraryPreferences.aiNicknameEnabled
    @State private var aiBioEnabled = PersonLibraryPreferences.aiBioEnabled
    @State private var danmakuEnabled = PersonLibraryPreferences.danmakuEnabled
    @State private var embeddingBackend = PersonLibraryPreferences.embeddingBackend
    @State private var videoIndexingMode = PersonLibraryPreferences.videoIndexingMode
    @State private var faceDetector = PersonLibraryPreferences.faceDetector
    @State private var experimentalBuffaloL = PersonLibraryPreferences.experimentalBuffaloLEnabled
    @State private var experimentalLandmarks = PersonLibraryPreferences.experimentalBuffaloLLandmarksEnabled
    @State private var experimentalGenderAge = PersonLibraryPreferences.experimentalBuffaloLGenderAgeEnabled
    @State private var indexProgress = PersonLibraryIndexProgress(indexedCount: 0, totalCount: 0, pendingQueueCount: 0)
    @State private var recentFailures = PersonLibraryDiagnostics.recentFailures()
    @State private var showConsent = false
    @State private var pendingPortraitCaching = false
    @State private var pendingFaceRecognition = false
    @State private var showDeleteConfirm = false
    @State private var showRebuildConfirm = false
    @State private var pendingBackend: FaceEmbeddingBackend?
    @State private var showBackendChangeConfirm = false
    @State private var rebuildErrorMessage: String?

    private let store = PersonLibraryStore.shared

    var body: some View {
        Section {
            Toggle("头像缓存（阶段一）", isOn: portraitCachingBinding)
            Toggle("人脸识别（阶段二）", isOn: faceRecognitionBinding)

            if isEnabled {
                if indexProgress.totalCount > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(
                            value: indexProgress.fractionComplete(
                                portraitStageEnabled: portraitCachingEnabled,
                                recognitionStageEnabled: faceRecognitionEnabled
                            )
                        )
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
                        Text(displayName(for: backend)).tag(backend)
                    }
                }
                .disabled(!faceRecognitionEnabled)

                Picker("视频索引模式", selection: $videoIndexingMode) {
                    Text("自动").tag(VideoIndexingMode.auto)
                    Text("多 cast").tag(VideoIndexingMode.cast)
                    Text("主角 protagonist").tag(VideoIndexingMode.protagonist)
                }

                Picker("人脸检测", selection: $faceDetector) {
                    ForEach(FaceDetectorKind.selectableCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }

                if faceDetector == .scrfd, !FaceModelBundle.isSCRFCBundled {
                    Text("SCRFD-500m 模型未打入安装包，当前回退 Vision。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if faceDetector == .scrfd10g, !FaceModelBundle.isSCRFD10GBundled {
                    Text("SCRFD-10G 模型未打入安装包，当前回退 SCRFD-500m 或 Vision。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Toggle("实验 · buffalo_l 完整套件", isOn: $experimentalBuffaloL)

                if experimentalBuffaloL {
                    Toggle("106 点对齐增强", isOn: $experimentalLandmarks)
                    Toggle("性别 / 年龄估计", isOn: $experimentalGenderAge)

                    if !FaceModelBundle.isBuffaloLExperimentalBundled {
                        Text("实验模型未完整打入安装包。请运行 scripts/convert_buffalo_l_experimental_models.sh。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Text("已加载：\(FaceModelBundle.buffaloLExperimentalBundleSummary)。不影响 Re-ID schema。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !FaceEmbeddingService.isPersonLibraryEmbeddingAvailable {
                    Text("未加载 ArcFace / InspireFace 模型，人脸识别不可用。头像缓存仍可独立运行。")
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
                    Text("ArcFace 模型未打入安装包。请运行 scripts/ensure_bundled_models.sh 后重新编译。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if embeddingBackend == .arcFace, !FaceEmbeddingService.isArcFaceModelAvailable {
                    Text("ArcFace 模型加载失败，请检查安装包内模型或改用 InspireFace。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if embeddingBackend == .arcFace, FaceModelBundle.isArcFaceR50Bundled {
                    Text("当前使用 buffalo_l · ResNet50（schema v4）。若自 MBF 升级，请「从 Chip Re-embed」或「重建人脸索引」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if embeddingBackend == .arcFace, FaceModelBundle.isArcFaceMBFBundled {
                    Text("当前使用 buffalo_sc · MobileFaceNet（schema v2）。运行 convert_arcface_r50_model.sh 可升级 R50。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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

                NavigationLink {
                    PersonLibraryDiagnosticsView()
                } label: {
                    Label("诊断与维护", systemImage: "waveform.path.ecg")
                }

                Button("整理人物") {
                    _ = try? store.organizePersonGraph()
                }

                Button("从 Chip Re-embed") {
                    _ = try? store.reembedFromChips()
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
                Text("两阶段流水线：① 抽帧检测并缓存展示头像裁切；② 在已裁头像上做人脸 Re-ID 与跨视频归并。可独立开关。")
                Text("人脸与头像仅在设备本地处理。充电且息屏时系统可能加速后台补扫。")
                #if targetEnvironment(simulator)
                Text("模拟器上 Vision 人脸分析能力有限；若出现「Could not create inference context」，请改用真机验证。")
                #endif
                Text("人员库用 ArcFace / InspireFace 提取 512 维人脸身份向量，跨视频归并到同一 Person；不是 Vision FeaturePrint 那种「相似图片分类」。")
                Text("v2：质量门控 + 裁切头像优先 + 裁切图 Re-ID + track/HDBSCAN + hnsw；无脸不建 Person。")
                Text("开启「播放页人物弹幕」后，视频播放期间会以出镜者口吻持续发送弹幕；速度与同屏条数随机，最多 5 条。文案可在 PersonDanmakuTemplates.json 中编辑。")
            } else {
                Text("开启「头像缓存」可在播放页展示裁切头像；开启「人脸识别」可跨视频归并到同一人员。")
            }
        }
        .onAppear {
            portraitCachingEnabled = PersonLibraryPreferences.portraitCachingEnabled
            faceRecognitionEnabled = PersonLibraryPreferences.faceRecognitionEnabled
            isEnabled = PersonLibraryPreferences.isEnabled
            refreshIndexProgress()
        }
        .onChange(of: portraitCachingEnabled) { value in
            PersonLibraryPreferences.portraitCachingEnabled = value
            isEnabled = PersonLibraryPreferences.isEnabled
            if value {
                PersonLibraryEngine.shared.catalogDidReload(items: catalog.playlist.items)
            }
            refreshIndexProgress()
        }
        .onChange(of: faceRecognitionEnabled) { value in
            PersonLibraryPreferences.faceRecognitionEnabled = value
            isEnabled = PersonLibraryPreferences.isEnabled
            if value {
                PersonLibraryEngine.shared.catalogDidReload(items: catalog.playlist.items)
            }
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
        .onChange(of: videoIndexingMode) { value in
            PersonLibraryPreferences.videoIndexingMode = value
        }
        .onChange(of: faceDetector) { value in
            PersonLibraryPreferences.faceDetector = value
        }
        .onChange(of: experimentalBuffaloL) { value in
            PersonLibraryPreferences.experimentalBuffaloLEnabled = value
            if !value, faceDetector == .scrfd10g {
                faceDetector = .scrfd
            }
        }
        .onChange(of: experimentalLandmarks) { value in
            PersonLibraryPreferences.experimentalBuffaloLLandmarksEnabled = value
        }
        .onChange(of: experimentalGenderAge) { value in
            PersonLibraryPreferences.experimentalBuffaloLGenderAgeEnabled = value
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
                    if pendingPortraitCaching {
                        portraitCachingEnabled = true
                        PersonLibraryPreferences.portraitCachingEnabled = true
                    }
                    if pendingFaceRecognition {
                        faceRecognitionEnabled = true
                        PersonLibraryPreferences.faceRecognitionEnabled = true
                    }
                    isEnabled = PersonLibraryPreferences.isEnabled
                    pendingPortraitCaching = false
                    pendingFaceRecognition = false
                    PersonLibraryEngine.shared.catalogDidReload(items: catalog.playlist.items)
                    refreshIndexProgress()
                },
                onDecline: {
                    if pendingPortraitCaching { portraitCachingEnabled = false }
                    if pendingFaceRecognition { faceRecognitionEnabled = false }
                    pendingPortraitCaching = false
                    pendingFaceRecognition = false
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
        var parts: [String] = []
        if portraitCachingEnabled {
            parts.append("头像缓存 \(indexProgress.portraitCachedCount)/\(indexProgress.totalCount)")
        }
        if faceRecognitionEnabled {
            parts.append("人脸识别 \(indexProgress.indexedCount)/\(indexProgress.totalCount)")
        }
        if parts.isEmpty {
            parts.append("已处理 \(indexProgress.indexedCount)/\(indexProgress.totalCount)")
        }
        var label = parts.joined(separator: " · ")
        if indexProgress.pendingQueueCount > 0 {
            label += " · 队列中 \(indexProgress.pendingQueueCount) 个"
        }
        return label
    }

    private var portraitCachingBinding: Binding<Bool> {
        Binding(
            get: { portraitCachingEnabled },
            set: { newValue in
                if newValue, !PersonLibraryPreferences.isEnabled {
                    pendingPortraitCaching = true
                    showConsent = true
                } else {
                    portraitCachingEnabled = newValue
                    PersonLibraryPreferences.portraitCachingEnabled = newValue
                    isEnabled = PersonLibraryPreferences.isEnabled
                }
            }
        )
    }

    private var faceRecognitionBinding: Binding<Bool> {
        Binding(
            get: { faceRecognitionEnabled },
            set: { newValue in
                if newValue, !PersonLibraryPreferences.isEnabled {
                    pendingFaceRecognition = true
                    showConsent = true
                } else {
                    faceRecognitionEnabled = newValue
                    PersonLibraryPreferences.faceRecognitionEnabled = newValue
                    isEnabled = PersonLibraryPreferences.isEnabled
                }
            }
        )
    }

    private func handleEmbeddingBackendChange(_ newValue: FaceEmbeddingBackend) {
        let previous = PersonLibraryPreferences.embeddingBackend
        guard newValue != previous else { return }

        if FaceEmbeddingService.schemaVersion(for: newValue) != PersonLibraryPreferences.embeddingSchemaVersion {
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

    private func displayName(for backend: FaceEmbeddingBackend) -> String {
        if backend == .arcFace {
            return FaceEmbeddingService.resolvedArcFaceDisplayName
        }
        return backend.displayName
    }
}
