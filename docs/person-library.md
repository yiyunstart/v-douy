# 人员库 · 人脸识别与聚类

本文档说明 LocalDouyin **人员库（Person Library）** 的当前实现、ArcFace / InspireFace 后端差异、效果问题根因，以及 **InsightFace + FAISS** 等工业化方案的评估与推荐路线。

相关代码：`LocalDouyin/Media/PersonLibrary/`、`LocalDouyin/Data/PersonLibrary/`、`LocalDouyin/Domain/PersonLibrary/`。

!!! note "v2 已落地"
    **业界标准**完整规格与实现说明见 **[人员库 v2 设计](person-library-v2.md)**（Quality Gate · HDBSCAN · hnsw · 二段阈值 · 图聚类 · SCRFD · ArcFace R50 · buffalo_l 实验套件 · 黄金集）。本文档侧重 v1 历史与问题分析；当前 App 默认走 v2 流水线。

---

## 能力概览

| 能力 | 说明 |
|------|------|
| 播放采样 | 播放页 attach 后按间隔（默认 4s）抽帧识别人脸 |
| 后台索引 | 目录 reload 后均匀抽帧（默认 10 帧/视频）补扫未索引项 |
| 跨视频聚类 | 512 维人脸 embedding + 余弦距离，归并到同一 `Person` |
| Feed 头像栈 | 播放页展示本视频识别到的人员，支持按人筛选 Feed |
| 人员管理 | 合并、拆分、确认、删除；规则 / AI 昵称与人物弹幕 |

入口：**设置 → 人员库**（总开关默认关）。功能清单见 [功能说明 · 人员库](features.md#人员库v04--p1)。

---

## 架构

```mermaid
flowchart TB
    Feed[FeedPlaybackCoordinator] --> Engine[PersonLibraryEngine]
    Catalog[ContentCatalog.reload] --> Engine
    Engine --> Queue[PersonLibraryIndexingQueue]
    Engine --> Sampling[FaceSamplingCoordinator]
    Engine --> BG[BackgroundFaceIndexer]
    Engine --> BGTask[BGProcessingTask]
    Sampling --> Pipeline[FaceIndexingPipeline]
    BG --> Pipeline
    Queue --> Pipeline
    Pipeline --> Detect[FaceDetectionService · Vision]
    Detect --> Embed[FaceEmbeddingService · ArcFace / InspireFace]
    Embed --> Store[PersonLibraryStore]
    Store --> Merge[PersonMergeService]
    Store --> DB[(SQLite)]
    Store --> Portraits[Application Support / person-portraits]
    Feed --> Avatar[PersonAvatarStackView]
    Avatar --> Filter[PersonFeedFilter]
```

- **播放采样优先级高于后台队列**（`PersonLibraryIndexingQueue.Priority.playback > background`）。
- **检测**：Apple Vision `VNDetectFaceRectanglesRequest`（全局串行，`PersonLibraryVisionRuntime`）。
- **识别**：ArcFace Core ML 或 InspireFace SDK，输出 **512 维 L2 归一化**向量；**不使用** Vision FeaturePrint（那是整图特征，不是人脸 Re-ID）。
- **存储**：用户数据在 Application Support，不纳入播放 Caches LRU（见 [播放持久化缓存](playback-cache.md)）。

---

## 单帧处理流水线

`FaceIndexingPipeline.processVideoFrame` 是核心逻辑：

1. **检测**：`VNDetectFaceRectanglesRequest`
2. **质量过滤**（`FaceQualityScorer`）：
   - `faceCaptureQuality >= 0.35`
   - 人脸宽度占画面宽度 `>= 6%`
3. **分支**（单视频 ≈ 单人假设）：

| 检测结果 | 行为 |
|----------|------|
| 0 张脸 | 记录 fallback 帧（中心裁剪 + 拉普拉斯清晰度），索引结束时可选作头像 |
| ≥ 2 张脸 | 只 ingest **第一张**有效脸，**立即 finalize**，不再继续扫帧 |
| 1 张脸 | 首帧做跨库匹配；后续帧 **锁定** 该视频已有 `personID`，只替换更清晰头像 |

4. **Embedding**：`FaceEmbeddingService.generateEmbedding`
5. **入库**：`PersonLibraryStore.ingestDetectedFace` → 匹配 / 新建 Person → 保存 portrait JPEG

---

## 特征后端：ArcFace vs InspireFace

| 维度 | ArcFace（默认） | InspireFace（可选） |
|------|-----------------|---------------------|
| 交付物 | `ArcFaceR50.mlpackage`（**优先** · buffalo_l w600k_r50 · schema **v4**）+ `ArcFaceMBF.mlpackage`（回退 · buffalo_sc · v2） | `InspireFace.framework` + tar 包 `InspireFacePikachu` |
| 检测 | 上游 Vision / SCRFD（可选） | SDK 在裁剪图上 **再检测一次** |
| 对齐 | Vision / SCRFD 5 点 / 实验 106 点 + `FaceAlignmentService` Umeyama（112×112） | 方形裁剪，无 Vision 对齐 |
| 推理 | Core ML | SDK Session + ANE |
| 模拟器 | ✅ | ❌（需 `INSPIRE_FACE_LINKED` 真机） |
| schema 版本 | 4（R50）/ 2（MBF 回退） | 3 |

**向量不可混比**：切换后端须 **重建人脸索引**（保留人员名称，清除脸图样本与质心）。

转换脚本：

- ArcFace R50：`scripts/convert_arcface_r50_model.sh`（buffalo_l · w600k_r50）
- ArcFace MBF 回退：`scripts/convert_arcface_model.sh`（buffalo_sc · w600k_mbf）
- SCRFD-500m：`scripts/convert_scrfd_model.sh`
- buffalo_l 实验（det_10g · 2d106det · genderage）：`scripts/convert_buffalo_l_experimental_models.sh`
- 一键检查：`scripts/ensure_bundled_models.sh`
- InspireFace：`scripts/setup_inspireface.sh`

### 工业化推荐（生产默认）

推荐形态：

```
Vision 检脸 + 5 点对齐（固定预处理）
        ↓
ArcFace Core ML（固定模型版本）
        ↓
512 维向量 → PersonMergeService 聚类
```

- **Release 固定 ArcFace**；InspireFace 适合真机对比实验，不宜长期双轨让用户切换。
- 模型元数据应记录 `model_id`、`preprocess` 版本，而不只依赖 `FaceEmbeddingBackend` enum。
- 换模型时优先对已有 portrait **离线 re-embed**，避免全库重扫视频。

### InsightFace 模型包：buffalo_sc vs buffalo_l

| 组件 | buffalo_sc（生产默认） | buffalo_l |
|------|------------------------|-----------|
| 检测 | det_500m → SCRFD-500m | det_10g → SCRFD-10G（**实验**） |
| 识别 | w600k_mbf → ArcFace MBF（schema v2 回退） | w600k_r50 → ArcFace R50（**默认** · schema v4） |
| 关键点 | 检测自带 5 点 | 2d106det 106 点（**实验**） |
| 属性 | — | genderage 性别/年龄（**实验**） |

App 默认混用：**SCRFD-500m 检测 + ArcFace R50 识别**。开启设置页「实验 · buffalo_l 完整套件」后可选用 det_10g、106 点对齐与 genderage。详见 [v2 §3.1](person-library-v2.md#31-检测层facedetectorprotocol) 与 [附录 C](person-library-v2.md#buffalo_l-实验套件可选)。

---

## 跨视频匹配（聚类）

`PersonMergeService.findBestPersonMatch`：

1. 对库中每个 `Person` 计算 embedding 到 **质心** 与最多 **5 张** prototype 脸图的最小 **余弦距离**
2. 距离 `<= matchThreshold`（ArcFace / InspireFace 默认 **0.38**）视为候选
3. 若 top-2 候选距离差 `< ambiguousMatchMargin`（默认 **0.06**）→ **不合并**，新建 Person

可调项：**设置 → 人员库 → 归并灵敏度**（`PersonLibraryMatchingSettingsView`）。

质心：`PersonCentroidService.recompute` — 优先用 `confirmed` 脸；若无则用 quality 最高的 `proposed`。

---

## 效果问题：根因分析

ArcFace 本身（InsightFace buffalo_sc）是移动端常见 Re-ID 选择。**当前效果差，主要来自人员库产品假设与流水线实现，而非模型品牌选错。**

### 1. 产品设计：单视频 ≈ 单人

- 每个视频最终只保留 **1 张** 最清晰脸图（`VideoIndexingPolicy.maxKeptPortraitsPerVideo = 1`）。
- **≥2 脸** 时 arbitrary 取 `validDetections[0]` 并立刻结束索引 — 不适合双人、路人入镜、画中画等短视频场景。
- **首帧锁定**：第一帧 ingest 后，同视频后续帧 `assignToPersonID` 锁定，**不再重新做跨库匹配**；首帧侧脸/模糊会导致整段视频锁错人。

### 2. 对齐实现缺陷

`FaceAlignmentService.similarityTransform` 当前仅 **缩放 + 平移**，**缺少旋转**。InsightFace 标准 5 点对齐需要完整相似变换。

后果：侧脸/歪头时「对齐成功」的路径可能产生 **比方形裁剪更差** 的 embedding；不同帧在对齐 / 非对齐路径间切换，同一人易被拆成多个 Person。

### 3. 无脸 fallback 污染库

`ingestFallbackFramePortrait` 为无脸视频 **新建 Person**，embedding 为空，**不参与跨视频匹配**。大量视频检不出脸时会产生大量「有头像但无法归并」的幽灵 Person。

### 4. 阈值未针对数据校准

默认 `0.38` / `0.06` 为后端推荐初值，**未**针对本地视频分布做黄金集回归。歧义保护在库内存在相似面孔时会 **频繁新建 Person**（宁可多分人）。

### 5. 模型转换风险（次要）

ArcFace 经 `ONNX → onnx2torch → trace → CoreML` 自转换，应与原生 ONNX 做同图向量对比（余弦相似度应 > 0.99）。若偏低，属于转换链路问题。

### 症状对照

| 现象 | 更可能原因 |
|------|-----------|
| 同一人多个「XX 的小伙伴」 | 阈值过严 / 对齐不一致 / 歧义保护 / 首帧锁定 |
| 不同人合成一个 | 阈值过松 / 首帧误匹配后锁定 |
| 有头像但按人筛不出视频 | fallback 空 embedding / 索引未完成 |
| 多人视频头像常是路人 | ≥2 脸策略 + 取第一张脸 |
| 模拟器特别差 | Vision 能力受限；须在真机验证 |

---

## InsightFace + FAISS 方案评估

### 各自职责

| 组件 | 作用 |
|------|------|
| **InsightFace** | 检测 + 5 点对齐 + ArcFace 512 维 embedding（完整预处理 pipeline） |
| **FAISS** | 向量索引与近似最近邻（ANN），加速百万～亿级 Top-K 检索 |

典型工业流水线：

```
视频抽帧 → InsightFace embedding → 写入 FAISS 索引
新脸 → query FAISS → Top-K 候选 → 阈值过滤 → 归并 / 新建 ID
```

### 与当前方案对比

| 维度 | 当前（ArcFace CoreML + SQLite 线性匹配） | InsightFace + FAISS |
|------|----------------------------------------|---------------------|
| 预处理 | Vision 检测 + 有缺陷的对齐 | InsightFace 官方一条龙 |
| 检索 | 全量扫 Person（质心 + ≤5 prototype） | FAISS ANN |
| 适用规模 | 个人库 **10²～10³** 向量 | **10⁵～10⁸** 向量 |
| iOS 落地 | Core ML，较轻 | InsightFace 可接；**FAISS 在 iOS 很重** |
| 在线 ingest | 逐视频 greedy merge | FAISS 更偏批量建索引 + 查询 |

### 结论

| 组件 | 是否推荐（当前阶段） | 说明 |
|------|---------------------|------|
| **InsightFace 完整 pipeline** | ✅ 值得 | 主要价值在 **对齐与预处理一致性**；可用官方对齐替代当前 Vision+有 bug 对齐，或真机 InspireFace |
| **FAISS** | ❌ 现阶段 overkill | 500 Person × 5 prototype 线性扫描为 **毫秒级**；FAISS 不解決首帧锁定、fallback 等问题 |

**FAISS 适合**：服务端百万级人脸库、离线全库重聚类、跨设备云端 gallery。  
**不适合**：纯本地、单用户、播放时在线 ingest 的当前产品形态。

### 移动端检索替代（若未来向量上万）

| 方案 | 说明 |
|------|------|
| 暴力 Top-K + Accelerate | N < 10⁴ 首选 |
| hnswlib | 比 FAISS 轻，万～十万级 |
| FAISS mobile build | 可行但包体积与维护成本高 |

---

## 改进路线

v1 核心限制已由 **[人员库 v2 设计（业界标准）](person-library-v2.md)** 替换并 **已落地**（M1～M6）。里程碑摘要：

| 里程碑 | 内容 | 状态 |
|--------|------|------|
| M1 | Quality Gate · Umeyama · aligned chip · 多人 track | 已完成 |
| M2 | 后台 HDBSCAN · protagonist · minScreenTime | 已完成 |
| M3 | hnsw · 二段阈值 · proposed | 已完成 |
| M4 | Chinese Whispers · hard pairs · 整理人物 | 已完成 |
| M5 | 黄金集 FAR/FRR · re-embed from chips · 诊断页 | 已完成（基线 65 对 JSON） |
| M6 | SCRFD · ArcFace R50 · buffalo_l 实验 · 音轨融合主角 | 已完成 |

v1 遗留问题（首帧锁定、fallback 幽灵 Person、对齐缺旋转等）在 v2 中 **直接删除或替换**，不再作为独立 patch 维护。

---

## 关键源码索引

| 模块 | 路径 |
|------|------|
| 引擎与队列 | `Media/PersonLibrary/PersonLibraryCoordinator.swift` |
| 检测 / 裁剪 / 抽帧 | `Media/PersonLibrary/PersonLibraryVision.swift` |
| 检测（Vision / SCRFD / SCRFD-10G 实验） | `Media/PersonLibrary/Detection/` |
| buffalo_l 实验（106 点 · genderage） | `Media/PersonLibrary/BuffaloL/` |
| ArcFace Core ML（R50 优先 / MBF 回退） | `Media/PersonLibrary/ArcFaceEmbeddingEngine.swift` |
| InspireFace SDK | `Media/PersonLibrary/InspireFaceEmbeddingEngine.swift` |
| 5 点对齐 | `Media/PersonLibrary/FaceAlignmentService.swift` |
| 聚类 / 质心 | `Domain/PersonLibrary/PersonLibraryServices.swift` |
| 入库与索引状态 | `Data/PersonLibrary/PersonLibraryStore.swift` |
| 偏好与阈值 | `Shared/PersonLibraryPreferences.swift` |
| Embedding 元数据 | `Shared/FaceEmbeddingSchema.swift` |

---

## 相关文档

- **[人员库 v2 设计（多人 + hnswlib）](person-library-v2.md)**
- [架构设计 · 人员库](architecture.md#人员库person-library--v04)
- [功能说明 · 人员库](features.md#人员库v04--p1)
- [模块参考 · PersonLibrary](modules.md#domain--personlibrary)
- [媒体分析存储](media-analysis-store.md) — 与人员库错峰调度、manifest 标志
