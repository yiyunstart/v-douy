# 人员库 v2 设计（业界标准）

本文档是 **Person Library v2** 的完整实现规格，按相册 / 短视频类产品的 **工业最高标准** 设计，替换 v1 的全部核心限制。

**设计原则（一句话）**：

> **高质量 embedding + 视频内稳聚类 + 全局图聚类 + ANN 召回 + 精确重排 + 二段阈值 + 用户闭环 + 可度量**

v1 现状与问题分析见 [人员库 · 人脸识别与聚类](person-library.md)。

**状态**：设计稿（待实现）。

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
        D1 --> SCRFD[SCRFD CoreML · 可选增强]
    end

    subgraph quality [② 质量门控]
        QG[FaceQualityGate]
        QG --> Q1[模糊 / 姿态 / 脸宽 / 遮挡]
    end

    subgraph embed [③ 表征层]
        AL[Umeyama 5点对齐]
        AL --> CHIP[aligned chip 112×112]
        CHIP --> ARC[ArcFace CoreML 512d]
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
| 检测 | `FaceDetectorProtocol` | 统一 bbox + landmark 输出；默认 Vision，可切换 SCRFD |
| 质量 | `FaceQualityGate` | 不合格脸 **不进入** embedding |
| 对齐 | `FaceAlignmentService`（Umeyama） | 成功 → chip；失败 → **丢弃** |
| 表征 | `FaceEmbeddingService` | ArcFace 512d；Release 固定 buffalo_sc |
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
    func detect(in cgImage: CGImage) throws -> [FaceDetectionResult]
}
```

| 实现 | 场景 | 说明 |
|------|------|------|
| `VisionFaceDetector` | **默认** | `VNDetectFaceRectanglesRequest` + landmarks |
| `SCRFCFaceDetector` | 可选增强 | SCRFD-500m CoreML；小脸/侧脸召回更好 |

设置页：**人脸检测引擎**（Vision / SCRFD），切换不强制重扫；SCRFD 变更 bbox 分布时建议「重建人脸索引」。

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
| 黄金集 | 50～200 对；同一人 / 不同人 / 侧脸 / 低光 / 双人 / 三人 |
| 指标 | **FAR**、**FRR**、ambiguous 率、每视频平均 Person 数 |
| CI | `PersonLibraryGoldenTests`；改阈值/模型/对齐 → 对比基线 JSON |
| 门禁 | FAR、FRR 相对基线回归 ≤ 允许增量（如 +0.5%） |

TestFlight / 开发构建可展示诊断页：距离分布直方图、最近一次整理结果。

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
| `SCRFCFaceDetector` | 同上 | 可选 |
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
| `PersonLibraryEvaluation` | `LocalDouyinTests/` + `PersonLibraryDiagnostics` | 黄金集 / FAR/FRR |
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
| 人脸检测 | Vision / SCRFD |
| 归并灵敏度 | T_high / T_low 向导（基于黄金集） |
| 整理人物 | 触发 Chinese Whispers |
| 重建人脸索引 | 清样本 + 重扫视频 + 重建 HNSW |
| 重建向量索引 | 仅 re-embed chip 或自 embedding 重建 HNSW |
| 诊断 | 向量数、FAR/FRR 快照、ambiguous 率 |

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

- [ ] `FaceQualityGate` + Umeyama + 对齐失败丢弃  
- [ ] `AlignedChipStore`  
- [ ] 去掉 v1 多人早停 / 首帧锁定 / fallback Person  
- [ ] `LightFaceTracker` + `finalizeVideoIdentity`（暴力 Top-K + 单阈值过渡）

**验收**：双人视频 2 人；无 chip 不对齐的脸不入库。

### M2 — 视频内聚类 + 主角

- [ ] `VideoFaceClusterer`（HDBSCAN）后台路径  
- [ ] `minScreenTime` / 路人过滤  
- [ ] `ProtagonistScorer`（几何）；`VideoIndexingMode`  
- [ ] Feed 按 screen time 排序头像

**验收**：三人合影 + 口播 protagonist 场景通过黄金集场景用例。

### M3 — hnsw + 二段阈值

- [ ] hnswlib bridge + `PersonEmbeddingIndex`  
- [ ] `PersonIdentityResolver`：rerank + T_high/T_low + proposed  
- [ ] 小库 bruteForce；增量 mark-delete

**验收**：10k 向量 P95 < 5ms；Top-K 召回 vs 暴力 > 99%。

### M4 — 全局整理 + 闭环

- [ ] `PersonGraphClusteringService`（Chinese Whispers）  
- [ ] `PersonFeedbackStore` / hard_pairs  
- [ ] 设置页「整理人物」  
- [ ] proposed inbox 与 Feed 打通

**验收**：故意拆分的同一人经整理后 merge 建议正确率 > 90%（黄金集）。

### M5 — 评测与 re-embed

- [ ] 黄金集 + FAR/FRR CI  
- [ ] `reembedFromChips()` 换模型不重扫  
- [ ] 诊断页

**验收**：CI 门禁启用；schema 迁移测试通过。

### M6 — 增强（可选）

- [ ] SCRFD 检测器  
- [ ] `ProtagonistScorer` δ 音轨融合（`AudioAnalysisEngine`）  
- [ ] buffalo_l / ORT Mobile（经 chip re-embed 验证）

**验收**：小脸召回率相对 Vision 提升（黄金集子集）。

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
| 回归 | FAR/FRR 相对基线；merge/split → hard_pairs 写入 |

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

## 附录 A：hnswlib 原理摘要

多层近邻图：上层稀疏「高速路」+ Layer 0 密图；查询自顶向下贪心 + `efSearch` 扩展。单位向量下 cosine 与 L2 单调一致。详见 [hnswlib](https://github.com/nmslib/hnswlib)。

## 附录 B：Chinese Whispers 摘要

在 kNN 图上迭代：每个节点 adopt 邻居中 **最多票** 的 cluster label，直至收敛；适合 face prototype 图的社区发现，常比单次 greedy merge 更稳。
