# 人员库 v2 设计（业界标准）

本文档是 **Person Library v2** 的完整实现规格，按相册 / 短视频类产品的 **工业最高标准** 设计，替换 v1 的全部核心限制。

**设计原则（一句话）**：

> **高质量 embedding + 视频内稳聚类 + 全局图聚类 + ANN 召回 + 精确重排 + 二段阈值 + 用户闭环 + 可度量**

v1 现状与问题分析见 [人员库 · 人脸识别与聚类](person-library.md)。

**状态**：M1–M6 已落地。**ArcFace R50**（buffalo_l · schema v4）为默认识别骨干；**SCRFD-500m** 为默认增强检测；**buffalo_l 实验套件**（det_10g · 2d106det · genderage）可选开启。**黄金集基线** `PersonLibraryGoldenBaseline.json`（65 对、6 类 category）已随 Resources 打包，诊断页可查看 FAR/FRR 与分类分布。

---

## 1. 设计目标

### 1.1 目标

| # | 目标 | 业界对标 |
|---|------|----------|
| G1 | 单视频识别 **多个稳定出镜者**（cast），口播类准确 **主角**（protagonist） | Google Photos 人物视图 |
| G2 | **质量门控**后再 embedding；对齐失败丢弃，不混用裁剪路径 | 商用 Face SDK |
| G3 | 持久化 **aligned chip**，换模型可 re-embed 不重扫视频 | InsightFace 工业流水线 |
| G4 | 视频内：**后台 HDBSCAN** + **播放轻量 track** 双路径 | 相册「先收集再聚类」 |
| G5 | 跨视频：**hnsw 召回 → 精确 rerank → 二段阈值**（auto / proposed / new） | Apple Photos 1:N |
| G6 | 周期 **Chinese Whispers** 全库整理，修正 online 累积误差 | 「整理人物」 |
| G7 | 用户合并 / 拆分 → **hard pairs** 反哺阈值（本地） | Active learning |
| G8 | **黄金集** FAR/FRR/ambiguous 率；CI 回归门禁 | 生产 ML 必备 |
| G9 | 主角可选 **脸 track × 说话活跃段** 融合（接音轨分析） | 短视频 UP 主场景 |
| G10 | 全本地；embedding schema 变更可重建；小库自动降级暴力 Top-K | 隐私 + 可维护 |

### 1.2 非目标

| 项 | 说明 |
|----|------|
| FAISS / 云端人脸库 | 个人规模 hnswlib 足够；包体积与隐私不变 |
| 完整 DeepSORT | 播放路径用轻量 track；后台用 HDBSCAN |
| 实时 1:N 百万级 | 非本产品场景 |

### 1.3 与 v1 的核心差异

| 维度 | v1 | v2 |
|------|----|----|
| 视频假设 | 单视频 ≈ 单人；≥2 脸早停 | 多人 cast + protagonist/auto |
| 首帧 | 锁定 personID | track 结束 / 聚类后再全局匹配 |
| 质量 | captureQuality + 固定 6% 脸宽 | Quality Gate：姿态 / 模糊 / 自适应脸宽 |
| 对齐 | 缺旋转的相似变换 | **Umeyama**；失败丢弃 |
| 存储 | portrait JPEG + embedding | + **aligned chip** + 质量元数据 |
| 跨视频 | 全库线性 scan + 单阈值 | **hnsw → rerank → 二段阈值** |
| 全局一致性 | 仅 online greedy merge | + **Chinese Whispers** 周期整理 |
| 无脸 | 空 embedding 新建 Person | **不建 identity** |
| 评测 | 无 | 黄金集 FAR/FRR |

---

## 2. 目标架构

```mermaid
flowchart TB
    subgraph detect [① 检测层 · 可插拔]
        D1[FaceDetectorProtocol]
        D1 --> VN[Vision 矩形 · 默认]
        D1 --> SCRFD[SCRFD-500m / 10G CoreML]
        EXP[buffalo_l 实验 · 可选]
        EXP --> LM[2d106det 106点对齐]
        EXP --> GA[genderage 性别年龄]
    end

    subgraph quality [② 质量门控]
        QG[FaceQualityGate]
        QG --> Q1[模糊 / 姿态 / 脸宽 / 遮挡]
    end

    subgraph embed [③ 表征层]
        AL[Umeyama 5点对齐]
        AL --> CHIP[aligned chip 112×112]
        CHIP --> ARC[ArcFace R50 / MBF CoreML 512d]
    end

    subgraph intravideo [④ 视频内身份]
        PATH{索引路径}
        PATH -->|播放采样| TRK[LightFaceTracker]
        PATH -->|后台全库| HDB[VideoFaceClusterer · HDBSCAN]
        TRK --> REP[TrackRepresentative]
        HDB --> REP
        PRO[ProtagonistScorer · 脸+音轨]
        REP --> PRO
    end

    subgraph intervideo [⑤ 跨视频身份]
        REP --> HNSW[hnswlib Top-K 召回]
        HNSW --> RR[精确 rerank + quality 加权]
        RR --> DT{二段阈值}
        DT -->|≤ T_high| AUTO[自动归并]
        DT -->|中间带| PROP[proposed]
        DT -->|> T_low| NEW[新建 Person]
    end

    subgraph maintain [⑥ 维护层]
        CW[Chinese Whispers 全库整理]
        HP[hard_pairs 用户反馈]
        GOLD[黄金集 FAR/FRR]
    end

    subgraph persist [持久化]
        SQL[(SQLite 真相源)]
        IDX[embedding_index / hnsw]
        CHIPS[aligned-chips]
    end

    detect --> quality
    quality --> embed
    embed --> intravideo
    intervideo --> persist
    maintain --> intervideo
    persist --> UI[Feed 头像栈 · 按人筛选 · 人员管理]
```

**职责分离**：

| 层级 | 组件 | 职责 |
|------|------|------|
| 检测 | `FaceDetectorProtocol` | 统一 bbox + landmark 输出；默认 Vision，可切换 SCRFD-500m / SCRFD-10G（实验） |
| 质量 | `FaceQualityGate` | 不合格脸 **不进入** embedding |
| 对齐 | `FaceAlignmentService`（Umeyama） | 成功 → chip；失败 → **丢弃**；实验模式可用 106 点增强 |
| 表征 | `FaceEmbeddingService` | ArcFace 512d；**优先 R50**（buffalo_l · schema v4），回退 MBF（buffalo_sc · v2） |
| 视频内 | `LightFaceTracker` / `VideoFaceClusterer` | 播放 vs 后台双路径 |
| 主角 | `ProtagonistScorer` | 几何 + 可选音轨 speaking overlap |
| 召回 | `PersonEmbeddingIndex` | hnswlib；小库 bruteForce |
| 裁决 | `PersonIdentityResolver` | rerank + 二段阈值 + ambiguous margin |
| 整理 | `PersonGraphClusteringService` | Chinese Whispers + kNN 图 |
| 闭环 | `PersonFeedbackStore` | hard pairs；合并/拆分/确认写入 |
| 持久化 | `PersonLibraryStore` | SQLite 真相源；HNSW 派生可重建 |

---

## 3. 流水线详述

### 3.1 检测层（`FaceDetectorProtocol`）

```swift
protocol FaceDetectorProtocol {
    func detectFaces(in cgImage: CGImage) throws -> [FaceDetectionResult]
}
```

| 实现 | 场景 | 说明 |
|------|------|------|
| `VisionFaceDetector` | **默认** | `VNDetectFaceRectanglesRequest`；landmark 由 `VNDetectFaceLandmarksRequest` 二次检测 |
| `SCRFDCoreMLFaceDetector` | 可选增强 | 参数化 SCRFD Core ML；**500m**（buffalo_sc）与 **10G**（buffalo_l 实验）共用 `SCRFDPostProcessor` |
| `SCRFCFaceDetector` | 兼容别名 | 指向 `SCRFDDetectors.scrfd500m` |

**SCRFD 实现要点**（`Detection/SCRFDCoreMLFaceDetector.swift` + `SCRFDPostProcessor.swift`）：

| 变体 | ONNX 来源 | 包内资源 | 体积（约） |
|------|-----------|----------|------------|
| SCRFD-500m | `buffalo_sc/det_500m.onnx` | `SCRFD500m.mlpackage`、`scrfd500m_meta.json` | ~3MB |
| SCRFD-10G（实验） | `buffalo_l/det_10g.onnx` | `SCRFD10G.mlpackage`、`scrfd10g_meta.json` | ~8MB |

| 项 | 值 |
|----|-----|
| 转换脚本 | `scripts/convert_scrfd_model.sh` / `scripts/convert_buffalo_l_experimental_models.sh` |
| 输入 | 640×640 letterbox；mean=127.5，std=128.0；NCHW RGB |
| 输出 | 3 尺度（stride 8/16/32）× score/bbox/kps；tensor 名由 meta `scaleOutputs` 驱动 |
| 对齐 | SCRFD 5 点 → `FaceAlignmentService.landmarks(fromPixelKeypoints:)`，**不依赖** Vision observation |
| 回退 | 模型未打入或推理失败 → 下一档检测器或 `VisionFaceDetector` |

**buffalo_l 实验套件**（`Media/PersonLibrary/BuffaloL/`）：

| 组件 | 模型 | 作用 |
|------|------|------|
| `BuffaloLLandmark106Engine` | `Landmark106.mlpackage`（2d106det） | 106 点 → 提取 5 点对齐；优先于 SCRFD/Vision landmark |
| `BuffaloLGenderAgeEngine` | `GenderAge.mlpackage` | 对齐后估计性别 / 年龄；写入 `IndexedFaceObservation` 实验字段 |
| `BuffaloLExperimentalEnricher` | — | 按 `PersonLibraryPreferences` 实验开关编排上述能力 |

实验功能**不改变 embedding schema**；gender/age 不参与 Re-ID。设置页总开关：**「实验 · buffalo_l 完整套件」**。

`FaceDetectionResult` 字段：

| 字段 | Vision | SCRFD |
|------|--------|-------|
| `boundingBox` | Vision 归一化坐标 | SCRFD 解码后转 Vision 坐标系 |
| `captureQuality` | `faceCaptureQuality` | 检测 score（0…1） |
| `observation` | `VNFaceObservation` | `nil` |
| `scrfdLandmarks` | `nil` | 像素坐标 5 点 |

设置页：**人脸检测**（Vision / SCRFD-500m / SCRFD-10G 实验）；切换不强制重扫；检测器变更 bbox 分布时建议「重建人脸索引」。开启实验套件后可单独开关 **106 点对齐** 与 **性别/年龄**。

模型准备：`bash scripts/ensure_bundled_models.sh`（含 ArcFace R50/MBF、InspireFace、SCRFD；可选 buffalo_l 实验模型）。

---

### 3.2 质量门控（`FaceQualityGate`）

**原则**：embedding 只接受 **可识别质量** 的脸；宁可漏检，不把垃圾向量写入 gallery。

```text
检测 bbox → Quality Gate → 通过才进入 Umeyama + ArcFace
```

| 信号 | 规则 | 默认 |
|------|------|------|
| 模糊 | Laplacian 方差 | ≥ 0.15（归一化 0…1） |
| 姿态 yaw / pitch | landmark 估算 | 均 ≤ 30° |
| 脸宽 | 相对 **视频短边** | ≥ 4%（自适应，非固定 6% 画面宽） |
| Vision captureQuality | 辅助 | ≥ 0.35 |
| 遮挡 | landmark 缺失 | 5 点中缺失 > 1 → 丢弃 |
| 同帧 dedup | IoU > 0.5 | 保留 `faceScore` 更高者 |

`faceScore`（排序用）：

```text
faceScore = 0.4·captureQuality + 0.3·widthFraction + 0.2·centerProximity + 0.1·(1 - blur)
```

每帧最多处理 **`maxFacesPerFrame = 3`** 张（按 faceScore 取 Top）。

---

### 3.3 对齐与表征（`FaceAlignmentService` + `AlignedChipStore`）

**Umeyama 5 点相似变换**（含旋转）对齐到 InsightFace 112×112 模板。

| 结果 | 行为 |
|------|------|
| 对齐成功 | 写 `aligned chip`（RGB 112×112 raw 或 PNG）→ ArcFace → 512d L2 归一化 |
| 对齐失败 | **丢弃**；不用方形裁剪 fallback（避免 embedding 分布分裂） |

**持久化**：

```text
Application Support/PersonLibrary/
├── aligned-chips/{personID}/{faceRecordID}.bin
└── person-portraits/{personID}/{faceRecordID}.jpg   # Feed 展示用 square portrait
```

**re-embed 路径**：换 ArcFace 模型 / schema 时，对 chip 批量 re-embed，**无需重扫视频**。

`FaceRecord` 扩展字段：`aligned_chip_path`、`pose_yaw`、`pose_pitch`、`blur_score`、`quality_score_composite`。

---

### 3.4 视频内身份（双路径）

#### 索引模式

```swift
enum VideoIndexingMode: String, Codable {
    case auto        // 默认
    case cast        // 最多 maxPersonsPerVideo 人
    case protagonist // 仅主角 1 人
}
```

| 模式 | 规则 |
|------|------|
| **cast** | 所有通过 `minScreenTime` 的 track/簇入库 |
| **protagonist** | 仅 `ProtagonistScorer` 最高者 |
| **auto** | >70% 采样桶为单脸 → protagonist；否则 cast |

#### 路径 A — 播放采样（低延迟）

`LightFaceTracker`：IoU + embedding 在线关联（无新 ML 模型）。

| 参数 | 默认 |
|------|------|
| `trackMatchThreshold` | 0.42 |
| `trackIoUMin` | 0.2 |
| `minTrackBuckets` | 2 |

维护每 track 的 `bestObservation`（quality 最高 embedding + chip + portrait）。

#### 路径 B — 后台全库（高准确）

`VideoFaceClusterer`：扫完 `maxSampleFramesPerVideo = 12` 帧后，对视频内全部合格 embedding 做 **HDBSCAN**（cosine 距离）。

| 参数 | 默认 |
|------|------|
| `hdbscanMinClusterSize` | 2 |
| `hdbscanMinSamples` | 1 |
| 噪声点 | 丢弃（路人单帧） |

每簇取 quality 最高观测 → `TrackRepresentative`。

#### 共用过滤

| 规则 | 说明 |
|------|------|
| `minScreenTime` | track/簇 有效观测 ≥ 2 桶，或累计 ≥ 3s |
| 路人单帧 | HDBSCAN 噪声 / 仅 1 桶 track → 丢弃 |
| `maxPersonsPerVideo` | 5；超出按 screen time 截断 |
| 每人每视频 | 1 张最佳 portrait + 1 chip + 1 代表 embedding |

#### 主角评分（`ProtagonistScorer`）

```text
mainScore = α·screenTimeFraction
          + β·meanFaceAreaFraction
          + γ·centerProximity
          + δ·speakingOverlapFraction   // 可选，接 AudioAnalysisEngine
```

| 权重 | 默认 | 说明 |
|------|------|------|
| α | 0.35 | 出镜时长占比 |
| β | 0.25 | 平均脸面积 |
| γ | 0.15 | 画面中心偏置 |
| δ | 0.25 | 与说话活跃段 overlap；无音轨时 δ=0，权重归一化 |

#### 视频结束：`finalizeVideoIdentity`

```swift
func finalizeVideoIdentity(mediaItem: MediaItem, path: IndexingPath) throws {
    let representatives = path == .background
        ? clusterer.finalize(mediaItemID:)
        : tracker.finalize(mediaItemID:)

    let selected = selector.select(representatives, mode: indexingMode)

    for rep in selected {
        let decision = identityResolver.resolve(rep.embedding, quality: rep.quality)
        store.ingestRepresentative(rep, decision: decision)
    }

    store.markMediaIndexed(mediaItem.id, personCount: selected.count)
}
```

**禁止**：v1 的 `validDetections.count >= 2` 早停、首帧 `assignToPersonID` 整视频锁定、空 embedding fallback Person。

无有效 track/簇 → 可选 `media_item_fallbacks` 展示帧，**不建 Person**。

---

### 3.5 跨视频身份（`PersonIdentityResolver`）

#### 检索链（标准三段）

```mermaid
flowchart LR
    Q[query embedding] --> R1[hnsw / bruteForce Top-K]
    R1 --> R2[按 personID 聚合 min exact cosine]
    R2 --> R3[effectiveDistance = cosine - λ·quality]
    R3 --> R4{二段阈值 + ambiguous}
    R4 --> AUTO[assign / proposed / create]
```

#### 二段阈值

| 区间 | 默认 | 行为 |
|------|------|------|
| `effectiveDistance ≤ T_high` | 0.32 | **自动**归并到最佳 Person；`confirmed` |
| `T_high < d ≤ T_low` | 0.45 | 归并候选 → **`proposed`**；Feed inbox 待确认 |
| `d > T_low` | — | **新建** Person |
| top-2 gap < `ambiguousMatchMargin` | 0.06 | 即使 ≤ T_low 也 **不自动归并** → proposed 或 new |

λ（rerank 质量加权）默认 **0.05**。

阈值由 **黄金集 + hard pairs** 校准；设置页保留高级手动覆盖。

#### hnswlib 索引（`PersonEmbeddingIndex`）

**索引条目**：每个 Person 写入 **质心 1 条 + prototype 最多 5 条**（quality 降序）。

| 参数 | 默认 |
|------|------|
| `searchTopK` | max(32, ⌈√N⌉) |
| `bruteForceThreshold` | 256 |
| `M` / `efConstruction` / `efSearch` | 16 / 200 / 64 |
| 距离 | cosine；向量 L2 归一化 |

**增量**：add / mark-delete；「重建向量索引」自 SQLite 全量 rebuild（cheap，不重扫视频）。

持久化：

```text
embedding_index/
├── manifest.sqlite
├── hnsw_cosine_512.bin
└── meta.json          # schemaVersion, vectorCount, buildParams
```

---

### 3.6 全局图聚类（`PersonGraphClusteringService`）

修正 online merge 累积误差；对标「整理人物」。

**触发**：设置页「整理人物」、充电 `BGProcessingTask`（可选）、hard pairs 积累 > 阈值。

**流程**：

1. 取全部 active prototype embeddings（当前 schema）  
2. hnsw 为每点查 k=16 邻居 → 无向 kNN 图  
3. **Chinese Whispers** 迭代至收敛  
4. 与现有 Person 映射对比：  
   - 簇内多 Person → **建议合并**（高置信自动，低置信 proposed）  
   - 单 Person 裂成多簇 → **建议拆分**  
5. 用户确认或自动执行 → 更新 SQLite + HNSW rebuild

---

### 3.7 用户闭环（`PersonFeedbackStore`）

| 用户操作 | 写入 | 用途 |
|----------|------|------|
| 合并 A→B | hard **positive** pair | 拉近阈值 / 黄金集扩充 |
| 拆分 | hard **negative** pair | 推远阈值 |
| 确认 proposed | positive + 升级 confirmed | 质心 / prototype 更新 |
| 删除误认脸 | negative | FAR 监控 |

全部 **本地 SQLite**；不上云。

---

### 3.8 评测（`PersonLibraryEvaluation`）

| 项 | 规格 |
|----|------|
| 黄金集 | **65 对**（基线 v1）；目标扩展至 50～200 对；覆盖同一人 / 不同人 / 歧义带 / 侧脸-like |
| 资源 | `LocalDouyin/Resources/PersonLibraryGoldenBaseline.json`（Copy Bundle Resources） |
| 生成 | `python3 scripts/generate_person_library_golden.py`（512 维合成向量 + category/note） |
| 字段 | `id`、`category`、`label`（`same` \| `different`）、`note`、`embeddingA/B` |
| 分类 | `same_easy` / `same_medium` / `same_hard` / `same_profile_like` / `ambiguous_band` / `different_clear` |
| 指标 | **FAR**、**FRR**、ambiguous 率、每视频平均 Person 数 |
| CI | `PersonLibraryGoldenTests`；改阈值/模型/对齐 → 对比基线 JSON |
| 门禁 | FAR、FRR 相对基线回归 ≤ 允许增量（如 +0.5%） |
| 诊断页 | FAR/FRR/ambiguous、黄金对数、**按 category 分布**（`PersonLibraryDiagnosticsView`） |

当前基线为 **合成 embedding**（非真实人脸 chip），用于阈值与 IdentityResolver 逻辑的 **回归形状** 校验；后续可替换为 ArcFace 对真实 chip 导出的向量对，并保留 category  schema。

---

## 4. 数据模型

### 4.1 SQLite（真相源）

**`face_records` 扩展**

```sql
ALTER TABLE face_records ADD COLUMN aligned_chip_path TEXT;
ALTER TABLE face_records ADD COLUMN pose_yaw REAL;
ALTER TABLE face_records ADD COLUMN pose_pitch REAL;
ALTER TABLE face_records ADD COLUMN blur_score REAL;
ALTER TABLE face_records ADD COLUMN quality_composite REAL;
ALTER TABLE face_records ADD COLUMN screen_time REAL DEFAULT 0;
```

**`embedding_index_manifest`**

```sql
CREATE TABLE embedding_index_manifest (
    internal_id INTEGER PRIMARY KEY,
    person_id TEXT NOT NULL,
    face_record_id TEXT,
    entry_kind TEXT NOT NULL,       -- 'centroid' | 'prototype'
    schema_version INTEGER NOT NULL,
    is_deleted INTEGER NOT NULL DEFAULT 0,
    created_at REAL NOT NULL
);
```

**`hard_pairs`**

```sql
CREATE TABLE hard_pairs (
    id INTEGER PRIMARY KEY,
    face_record_id_a TEXT NOT NULL,
    face_record_id_b TEXT NOT NULL,
    label TEXT NOT NULL,            -- 'positive' | 'negative'
    source TEXT NOT NULL,           -- 'user_merge' | 'user_split' | 'user_confirm' | 'golden'
    created_at REAL NOT NULL
);
```

**`media_index_state` 扩展**

```sql
ALTER TABLE media_index_state ADD COLUMN person_count INTEGER DEFAULT 0;
ALTER TABLE media_index_state ADD COLUMN indexing_mode TEXT DEFAULT 'auto';
ALTER TABLE media_index_state ADD COLUMN indexing_path TEXT DEFAULT 'background';
```

**`media_item_fallbacks`**（可选，无 identity）

```sql
CREATE TABLE media_item_fallbacks (
    media_item_id TEXT PRIMARY KEY,
    jpeg_path TEXT NOT NULL,
    timestamp REAL NOT NULL,
    clarity_score REAL NOT NULL
);
```

### 4.2 派生索引

HNSW 与 manifest 为派生数据；删除后可从 `face_records` + `persons.centroid_embedding` 重建。

---

## 5. 模块划分

| 模块 | 路径 | 职责 |
|------|------|------|
| `FaceDetectorProtocol` | `Media/PersonLibrary/Detection/` | 检测抽象 |
| `VisionFaceDetector` | 同上 | 默认实现 |
| `SCRFDCoreMLFaceDetector` | 同上 | 参数化 SCRFD（500m / 10G） |
| `SCRFDPostProcessor` | 同上 | 多尺度解码 + NMS（meta 驱动 tensor 映射） |
| `BuffaloLLandmark106Engine` | `Media/PersonLibrary/BuffaloL/` | 106 点 landmark（实验） |
| `BuffaloLGenderAgeEngine` | 同上 | 性别 / 年龄（实验） |
| `BuffaloLExperimentalEnricher` | 同上 | 实验管线编排 |
| `FaceQualityGate` | `Media/PersonLibrary/FaceQualityGate.swift` | 质量门控 |
| `FaceAlignmentService` | 改造 | Umeyama |
| `AlignedChipStore` | `Data/PersonLibrary/AlignedChipStore.swift` | chip 读写 |
| `LightFaceTracker` | `Media/PersonLibrary/LightFaceTracker.swift` | 播放路径 |
| `VideoFaceClusterer` | `Media/PersonLibrary/VideoFaceClusterer.swift` | HDBSCAN 后台 |
| `ProtagonistScorer` | `Domain/PersonLibrary/ProtagonistScorer.swift` | 主角评分 |
| `PersonIdentityResolver` | `Domain/PersonLibrary/PersonIdentityResolver.swift` | rerank + 二段阈值 |
| `PersonEmbeddingIndex` | `Data/PersonLibrary/PersonEmbeddingIndex.swift` | hnsw 封装 |
| `PersonEmbeddingIndexBridge` | `Data/PersonLibrary/PersonEmbeddingIndexBridge.mm` | hnswlib C++ |
| `PersonGraphClusteringService` | `Domain/PersonLibrary/PersonGraphClusteringService.swift` | Chinese Whispers |
| `PersonFeedbackStore` | `Data/PersonLibrary/PersonFeedbackStore.swift` | hard pairs |
| `PersonLibraryEvaluation` | `Domain/PersonLibrary/PersonLibraryEvaluation.swift` | 黄金集 / FAR/FRR |
| `PersonLibraryDiagnosticsView` | `Features/Settings/` | 诊断页（含 category 分布） |
| `PersonLibraryGoldenBaseline.json` | `Resources/` | 打包黄金集基线 |
| `FaceIndexingPipeline` | 改造 | 接 Quality Gate + 双路径 |
| `PersonLibraryStore` | 改造 | ingestRepresentative / 整理 / re-embed |
| `PersonLibraryEngine` | 改造 | 调度整理任务 |

**并发**：检测 / embedding 仍走 `PersonLibraryVisionRuntime` 串行；`PersonEmbeddingIndex` actor 串行 mutate/query。

---

## 6. 配置参考

### 6.1 `VideoIndexingPolicy`

| 键 | 默认 |
|----|------|
| `maxPersonsPerVideo` | 5 |
| `maxFacesPerFrame` | 3 |
| `maxSampleFramesPerVideo` | 12 |
| `minScreenTime` | 3.0s 或 2 buckets |
| `maxKeptPortraitsPerPersonPerVideo` | 1 |

### 6.2 `PersonIdentityPolicy`

| 键 | 默认 |
|----|------|
| `T_high` | 0.32 |
| `T_low` | 0.45 |
| `ambiguousMatchMargin` | 0.06 |
| `rerankQualityLambda` | 0.05 |
| `matchPrototypeLimit` | 5 |
| `searchTopK` | 32 |
| `bruteForceThreshold` | 256 |

### 6.3 设置页

| 项 | 说明 |
|----|------|
| 索引模式 | auto / cast / protagonist |
| 人脸检测 | Vision / SCRFD-500m / SCRFD-10G（实验） |
| 实验 · buffalo_l | 总开关 + 106 点对齐 + 性别/年龄子开关 |
| 人脸 Re-ID | ArcFace（R50 优先）/ InspireFace |
| 归并灵敏度 | T_high / T_low 向导（基于黄金集） |
| 整理人物 | 触发 Chinese Whispers |
| 重建人脸索引 | 清样本 + 重扫视频 + 重建 HNSW |
| 重建向量索引 | 仅 re-embed chip 或自 embedding 重建 HNSW |
| 诊断 | 向量数、FAR/FRR 快照、ambiguous 率、黄金集 category 分布 |

---

## 7. 迁移（v1 → v2）

1. App 升级检测 `PersonLibrarySchemaVersion < 2`  
2. 保留 `persons` 名称；清除 v1 `face_records`（无 chip，无法质量重放）  
3. **全库后台 re-index**（低优先级队列）；或用户手动「重建人脸索引」  
4. 自 re-index 完成的 embedding 构建 HNSW  
5. v1 空 embedding fallback Person ** prune 删除**

模拟器：Vision + ArcFace + bruteForce；SCRFD / 部分 Vision 能力受限时在诊断页提示真机验证。

---

## 8. 分阶段交付

设计为 **单一目标架构**；实现分 **6 个里程碑**，每步可独立验收。

### M1 — 基础流水线

- [x] `FaceQualityGate` + Umeyama + 对齐失败丢弃  
- [x] `AlignedChipStore`  
- [x] 去掉 v1 多人早停 / 首帧锁定 / fallback Person  
- [x] `LightFaceTracker` + `finalizeVideoIdentity`（暴力 Top-K + 单阈值过渡）

**验收**：双人视频 2 人；无 chip 不对齐的脸不入库。

### M2 — 视频内聚类 + 主角

- [x] `VideoFaceClusterer`（HDBSCAN）后台路径  
- [x] `minScreenTime` / 路人过滤  
- [x] `ProtagonistScorer`（几何）；`VideoIndexingMode`  
- [x] Feed 按 screen time 排序头像

**验收**：三人合影 + 口播 protagonist 场景通过黄金集场景用例。

### M3 — hnsw + 二段阈值

- [x] hnswlib bridge + `PersonEmbeddingIndex`  
- [x] `PersonIdentityResolver`：rerank + T_high/T_low + proposed  
- [x] 小库 bruteForce；增量 mark-delete

**验收**：10k 向量 P95 < 5ms；Top-K 召回 vs 暴力 > 99%。

### M4 — 全局整理 + 闭环

- [x] `PersonGraphClusteringService`（Chinese Whispers）  
- [x] `PersonFeedbackStore` / hard_pairs  
- [x] 设置页「整理人物」  
- [x] proposed inbox 与 Feed 打通

**验收**：故意拆分的同一人经整理后 merge 建议正确率 > 90%（黄金集）。

### M5 — 评测与 re-embed

- [x] 黄金集 + FAR/FRR CI  
- [x] `PersonLibraryGoldenBaseline.json`（65 对、6 category）  
- [x] `reembedFromChips()` 换模型不重扫  
- [x] 诊断页（含 category 分布）

**验收**：CI 门禁启用；schema 迁移测试通过。

### M6 — 增强（可选）

- [x] SCRFD 检测器（Core ML 推理 + Vision 回退；`SCRFD500m.mlpackage` 已打入）  
- [x] **ArcFace R50** 识别（`ArcFaceR50.mlpackage` · schema v4；优先于 MBF；`reembedFromChips` 迁移）  
- [x] **buffalo_l 实验套件**（`SCRFD10G` · `Landmark106` · `GenderAge`；设置页实验开关）  
- [x] `ProtagonistScorer` δ 音轨融合（`AudioAnalysisEngine`）  
- [ ] ORT Mobile 推理路径（可选；当前 R50 走 Core ML）

**验收**：真机切换 SCRFD 后小脸召回率相对 Vision 提升；R50 升级后须 Re-embed；实验套件不影响 schema。

---

## 9. 测试计划

| 类型 | 内容 |
|------|------|
| 单元 | Quality Gate 边界；Umeyama 已知点；HDBSCAN 簇数 |
| 单元 | IdentityResolver 二段阈值 + ambiguous |
| 单元 | HNSW rebuild ≡ bruteForce Top-K（小库） |
| 单元 | Chinese Whispers 玩具图 |
| 集成 | 双人 / 三人 / 口播 / 路人一闪而过 |
| 性能 | 1k / 10k 向量 P50/P95；12 帧×3 脸/视频 indexing 耗时 |
| 回归 | FAR/FRR 相对 `PersonLibraryGoldenBaseline.json`；merge/split → hard_pairs 写入 |

---

## 10. 风险与缓解

| 风险 | 缓解 |
|------|------|
| HNSW 漏召回 | 足够 Top-K；精确 rerank；小库 bruteForce |
| HDBSCAN 过碎 / 过并 | 调 minClusterSize；视频内阈值略松于跨视频 |
| 质量门控过严 FRR↑ | 黄金集调 Gate；播放路径略宽松于后台 |
| 对齐全丢弃导致无脸 | 诊断统计 discard 率；SCRFD 提升检出 |
| hnswlib iOS 编译 | ThirdParty 源码；CI 编 arm64 + sim |
| 音轨 fusion 不可用 | δ=0 回退几何 protagonist |
| v1 迁移 re-index 耗时 | 低优先级队列 + 进度 UI |

---

## 11. 相关文档

- [人员库 v1 现状](person-library.md)
- [架构设计 · 人员库](architecture.md#人员库person-library--v04)
- [功能说明 · 人员库](features.md#人员库v04--p1)
- [媒体分析存储](media-analysis-store.md) — 与音轨分析、调度错峰

---

---

## 附录 A：hnswlib 原理摘要

多层近邻图：上层稀疏「高速路」+ Layer 0 密图；查询自顶向下贪心 + `efSearch` 扩展。单位向量下 cosine 与 L2 单调一致。详见 [hnswlib](https://github.com/nmslib/hnswlib)。

## 附录 B：Chinese Whispers 摘要

在 kNN 图上迭代：每个节点 adopt 邻居中 **最多票** 的 cluster label，直至收敛；适合 face prototype 图的社区发现，常比单次 greedy merge 更稳。

## 附录 C：Bundled 模型与脚本

| 资源 / 脚本 | 说明 |
|-------------|------|
| `Resources/Models/ArcFaceMBF.mlpackage` | ArcFace embedding 回退（buffalo_sc w600k_mbf · schema v2） |
| `Resources/Models/ArcFaceR50.mlpackage` | ArcFace R50（buffalo_l w600k_r50 · schema v4，**默认优先**） |
| `Resources/Models/arcface_r50_meta.json` | R50 元数据 |
| `Resources/Models/SCRFD500m.mlpackage` | SCRFD-500m 检测（buffalo_sc） |
| `Resources/Models/scrfd500m_meta.json` | SCRFD 预处理、NMS、`scaleOutputs` |
| `Resources/Models/SCRFD10G.mlpackage` | SCRFD-10G 检测（buffalo_l 实验） |
| `Resources/Models/scrfd10g_meta.json` | 10G meta |
| `Resources/Models/Landmark106.mlpackage` | 2d106det（实验） |
| `Resources/Models/landmark106_meta.json` | 106 点 meta |
| `Resources/Models/GenderAge.mlpackage` | genderage（实验） |
| `Resources/Models/genderage_meta.json` | genderage meta |
| `Resources/PersonLibraryGoldenBaseline.json` | 黄金集基线（65 对） |
| `scripts/ensure_bundled_models.sh` | 一次性检查/生成上述模型（含可选 buffalo_l 实验） |
| `scripts/convert_arcface_r50_model.sh` | R50 ONNX → Core ML |
| `scripts/convert_buffalo_l_experimental_models.sh` | det_10g / 2d106det / genderage → Core ML |
| `scripts/convert_scrfd_model.sh` | SCRFD-500m ONNX → Core ML |
| `scripts/generate_person_library_golden.py` | 重新生成黄金集 JSON |

### buffalo_l 实验套件（可选）

设置页开启 **「实验 · buffalo_l 完整套件」** 后可用：

| 资源 | ONNX 来源 | 体积（约） | 用途 |
|------|-----------|----------|------|
| `SCRFD10G.mlpackage` | `det_10g` | 8MB | 检测（比 500m 更大，实验选项） |
| `Landmark106.mlpackage` | `2d106det` | 2.4MB | 106 点对齐增强 |
| `GenderAge.mlpackage` | `genderage` | 672KB | 性别 / 年龄估计（不参与 Re-ID） |
| `ArcFaceR50.mlpackage` | `w600k_r50` | 83MB | 识别（默认，schema v4） |

| 脚本 | 说明 |
|------|------|
| `scripts/convert_buffalo_l_experimental_models.sh` | 下载（hf-mirror 优先）并转换 det_10g / 2d106det / genderage |
| `scripts/convert_arcface_r50_model.sh` | 单独转换 R50 识别模型 |

InsightFace **buffalo_l** 与 **buffalo_sc** 对照：

| 组件 | buffalo_sc（生产默认） | buffalo_l |
|------|------------------------|-----------|
| 检测 | det_500m（SCRFD-500m） | det_10g（实验 SCRFD-10G） |
| 识别 | w600k_mbf（MBF · v2 回退） | w600k_r50（R50 · **默认优先**） |
| landmark | 检测自带 5 点 | 2d106det 106 点（实验） |
| 属性 | — | genderage（实验） |

实验功能**不改变 embedding schema**；106 点 / genderage 仅影响对齐质量与 `IndexedFaceObservation` 诊断字段。从 MBF 升级 R50 须 **Re-embed / 重建索引**；实验套件本身无需重建。

模型总体积（含 R50）约 **95MB**；纳入 git 前请确认团队 LFS / 本地生成策略。
