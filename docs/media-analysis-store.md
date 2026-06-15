# 媒体分析存储与扩展路线

本文描述 **统一分析缓存架构**（`MediaAnalysisStore`）及在 **不含 OCR / 语音转写** 前提下可扩展的视频分析能力。各分析器的 blob 格式见 [分析结果持久化缓存](analysis-cache.md)；播放 Session / Hint 见 [播放持久化缓存](playback-cache.md)。

!!! info "实现状态"
    **Phase 0～2 已落地**（2026-06）：`MediaAnalysisStore` manifest、指纹失效、`MediaAnalysisScheduler`、`VisionFrameBus`、safety/vision/segments blob、设置页。  
    **Phase 3 部分：** FeaturePrint/质量/运动分已写入 `vision/{id}.json`；**未做** 独立 `feature/` blob、全局 LRU 预算。  
    **明确不做：** OCR、语音转写。

---

## 1. 为什么要统一缓存层

当前各分析器已挂接 **Manifest 索引层**；`ContentCatalog.reload()` 统一 `MediaAnalysisStore.reconcile` + `PlaybackCacheStore.reconcile`。

| 问题 | 加多种分析后 |
|------|--------------|
| `ContentCatalog.reload()` 多次 `prune` | 漏清、顺序不一致 |
| 视觉类各自抽帧 | 同一视频 N 倍 I/O 与解码 |
| 失效只靠 `mediaItemID` | 改设置 / 换模型仍读到旧结果 |
| 无总索引 | 设置页无法展示占用、按类清理 |

**结论：** 保留 **分分析器 blob 文件**（与 today `AudioAnalysisCache` 同构），增加 **Manifest 索引层 + 统一失效 + 共享调度与抽帧**。

```mermaid
flowchart TB
    subgraph facade [MediaAnalysisStore 门面]
        M[manifest.sqlite]
        FP[MediaFingerprint]
    end

    subgraph blobs [分分析器 Blob]
        AU[audio/]
        VI[vision/]
        SA[safety/]
        SE[segments/]
        TH[thumbnails 已有]
    end

    subgraph runtime [运行时]
        KF[MediaKeyframePlan]
        FB[VisionFrameBus]
        SCH[MediaAnalysisScheduler]
    end

    Catalog[ContentCatalog.reload] --> M
    M --> blobs
    SCH --> KF --> FB
    FB --> VI
    FB --> SA
    SCH --> AU
```

---

## 2. 目录布局

```text
Caches/MediaAnalysis/
├── manifest.sqlite                 # 索引（必做）
├── audio/{id}.json                 # 音轨 AudioAnalysisProfile（迁移自 audio_analysis/）
├── vision/{id}.json                # 场景 / 动物 / 显著性 / shot / 质量等（轻量合并）
├── safety/{id}.json                # NudeNet 时间桶 timeline
├── feature/{id}.bin                # FeaturePrint 等二进制（可选）
├── segments/{mediaItemID}.json     # 高能节选已播段（见 highlight-excerpt.md）
└── keyframes/{id}.json             # 可选：持久化关键帧时间点计划

（沿用，manifest 登记引用）
Caches/thumbnails/
UserDefaults → video_aspect_metadata_v1   # 极小，可后续并入 manifest
Application Support/PersonLibrary/        # 用户数据，不纳入 Caches LRU
```

**刻意不包含：** OCR、语音转写及其 `text/` 目录（不在产品范围内）。

---

## 3. Manifest 表

```sql
CREATE TABLE media_analysis (
    media_item_id TEXT NOT NULL,
    analyzer_kind TEXT NOT NULL,          -- 见 §4
    fingerprint_json TEXT NOT NULL,
    schema_version INTEGER NOT NULL,
    preferences_hash TEXT NOT NULL,
    blob_path TEXT,                       -- 相对 MediaAnalysis/ 或外部路径
    byte_size INTEGER NOT NULL DEFAULT 0,
    last_access REAL NOT NULL,
    PRIMARY KEY (media_item_id, analyzer_kind)
);

CREATE INDEX idx_analysis_last_access ON media_analysis(last_access);
```

| 字段 | 用途 |
|------|------|
| `fingerprint_json` | 视频内容修订 token（见 §5） |
| `schema_version` | 该分析器 JSON/结构版本 |
| `preferences_hash` | 相关设置快照（阈值、策略、节选参数等） |
| `blob_path` | 如 `audio/xxx.json`；thumbnail 可记 `thumbnails/...` |

**读 cache 条件：** `mediaItemID` + `analyzerKind` + fingerprint 匹配 + schema + preferencesHash **全部一致**才 hit。

---

## 4. 分析器种类（`AnalyzerKind`）

| Kind | Blob | 状态 | 消费方 |
|------|------|------|--------|
| `audio` | `audio/{id}.json` | **已实现** | 音轨 overlay、高能节选 |
| `safety` | `safety/{id}.json` | **已实现** | 内容安全 overlay |
| `vision` | `vision/{id}.json` | **已实现** | 显著性封面、场景/动物标签、Shot |
| `feature` | `feature/{id}.bin` | 未做（digest 在 vision JSON） | 相似 / 去重 |
| `segments` | `segments/{id}.json` | **已实现** | 多段高能已播记录 |
| `display` | UserDefaults 或 manifest 列 | 已实现 | 横竖屏（`VideoAspectCache`） |
| `thumbnail` | `Caches/thumbnails/` | 已实现 | 封面 |

人员库（SQLite + 头像）**不**并入 `MediaAnalysis` Caches，但 manifest 可记 `person_indexed` 标志供调度参考。

---

## 5. 内容指纹 `MediaFingerprint`

与 [播放持久化缓存](playback-cache.md) 一致，全分析器共享：

| 来源 | `revisionToken` |
|------|-----------------|
| 相册 | `localIdentifier` + modificationDate + 像素尺寸 |
| 文件夹 | 文件 size + contentModificationDate |

fingerprint 变化 → 该 `mediaItemID` **所有** analyzer 行与 blob 删除并重算。

---

## 6. 统一 API（已实现核心）

```swift
enum MediaAnalysisStore {
    static func reconcile(items: [MediaItem])
    static func remove(mediaItemID: String)
    static func registerBlob(...)
    static func isBlobValid(...)
    static func byteSizeByKind() -> [AnalyzerKind: Int64]
    static func totalByteSize() -> Int64
    static func clear(kind: AnalyzerKind?)
    static func preferencesHash(for: AnalyzerKind) -> String
}
```

`load<T>` / `store<T>` / `missingKinds` 仍由各分析器 Cache 薄封装承担（`AudioAnalysisCache`、`VisionAnalysisCache` 等）。

---

## 7. 共享抽帧与调度

### 7.1 `MediaKeyframePlan`

对每条视频 **算一次** 关键帧时间点（可持久化到 `keyframes/{id}.json`）：

```text
来源合并：
  · 均匀采样（如每 2s）
  · Shot 切分边界（vision 分析产出后回填）
  · 显著性峰值帧（saliency）
  · 人员库采样点（可选，与 PersonLibrary 错峰）
```

### 7.2 `VisionFrameBus`

| 项 | 说明 |
|----|------|
| 输入 | `mediaItemID` + `MediaKeyframePlan` 中的 `t` |
| 输出 | `CGImage`（短 LRU，如 32 帧） |
| 消费者 | NudeNet、VNClassify、VNRecognizeAnimals、FeaturePrint、质量评分 |

**音轨**仍走整段 PCM 解码（`AudioAnalysisService`），不经过 FrameBus，但由 **同一 Scheduler** 排队。

### 7.3 `MediaAnalysisScheduler`

```text
优先级：焦点 ±N > 播放次数 Top-K > 全库低优先级
并发上限：如视觉 2 路、音轨 1 路（可配置）
去重：同 mediaItemID + analyzerKind 合并 inFlight Task
```

替代各模块分散的 prewarm / 后台任务抢 CPU。

---

## 8. 可扩展分析能力（不含 OCR / 转写）

以下均为 **端侧、可持久化**；结果主要写入 `vision/{id}.json` 或专用 blob，由 manifest 索引。

### 8.1 第一梯队（已实现）

| 能力 | 状态 |
|------|------|
| **显著性 / 封面优选** | ✅ `VisionAnalysisService` → `bestThumbnailTime` |
| **场景 / 物体标签** | ✅ `VNClassifyImageRequest` |
| **动物识别** | ✅ `VNRecognizeAnimalsRequest` |
| **Shot 切分** | ✅ 帧差 + 阈值 |

### 8.2 第二梯队（部分已实现）

| 能力 | 状态 |
|------|------|
| **视频质量分** | ✅ `qualityScore`（拉普拉斯方差） |
| **运动强度** | ✅ `motionScoreByShot` |
| **FeaturePrint 相似** | ✅ `featurePrintDigest`（vision JSON 内；无独立去重 UI） |
| **人脸质量 / 正脸** | 未做 |

### 8.3 第三梯队（人员库增强）

| 能力 | 说明 |
|------|------|
| 笑脸 / 表情峰值 | 节选或封面优先笑脸帧 |
| 同框共现 | 扩展按人筛选 |
| 活动标签 | 沉淀 Vision Lab ActionClassifier 结果为标签，非仅 overlay |

### 8.4 明确不做（当前范围）

| 能力 | 原因 |
|------|------|
| **OCR / 画面文字** | 用户要求不纳入 |
| **语音转写 / 关键词搜索** | 用户要求不纳入 |
| 端侧 CLIP 语义搜 | 包体与算力；与「轻量 manifest」目标不符 |
| 重型分割特效 | 偏展示，与 Feed 刷法弱相关 |

---

## 9. `vision/{id}.json` 结构（已实现）

轻量、可版本升级（`schemaVersion`）：

```json
{
  "mediaItemID": "...",
  "schemaVersion": 1,
  "duration": 120.5,
  "bestThumbnailTime": 3.2,
  "shotBoundaries": [0, 12.4, 45.0, 120.5],
  "sceneLabels": [{"label": "beach", "confidence": 0.82}],
  "animals": [{"label": "cat", "confidence": 0.91}],
  "qualityScore": 0.78,
  "motionScoreByShot": [0.2, 0.85, 0.4]
}
```

NudeNet **不**塞进 vision 文件，保持 `safety/{id}.json` 时间桶独立（体积与失效策略不同）。

---

## 10. 与其他存储的关系

| 存储 | 关系 |
|------|------|
| [播放持久化缓存](playback-cache.md) | `PlaybackHint` / Session **不**复制 analysis blob；manifest 仅 `has_*` 标志 |
| [分析结果持久化缓存](analysis-cache.md) | 各 analyzer 文件格式与读写细节 |
| [高能节选 · 多段随机](highlight-excerpt.md) | `segments/` + 运行时从 `audio` 算候选 |
| 人员库 | 独立 SQLite；调度上与 `MediaAnalysisScheduler` 错峰 |

---

## 11. 设置页（已实现）

**设置 → 分析缓存**（`MediaAnalysisCacheSettingsSection`）· **设置 → 视觉分析**（`VisionAnalysisSettingsSection`）

| 展示 | 操作 |
|------|------|
| 总占用（audio / vision / safety / feature / segments） | — |
| 清除「内容安全缓存」 | `clear(kind: .safety)` |
| 清除「视觉分析缓存」 | `clear(kind: .vision)` |
| 清除全部分析缓存（不含人员库、不含 thumbnail 可选） | `clear(kind: nil)` |

各分析模块设置变更时，更新对应 `preferencesHash` → 自动 miss 并重算（不必用户手动清）。

---

## 12. 迁移与分阶段

### Phase 0 — Manifest 壳层

- [x] `MediaAnalysisStore` + `manifest.sqlite`
- [x] `ContentCatalog.reconcile` / `deleteMediaItem` 只调 Store
- [x] `AudioAnalysisCache.store/load` 成功后登记 manifest

### Phase 1 — 失效与调度

- [x] `MediaFingerprint` + `preferencesHash` 校验
- [x] `MediaAnalysisScheduler` + inFlight 去重
- [x] `ContentSafetyAnalysisCache` → `safety/`，挂 manifest

### Phase 2 — 共享抽帧 + Vision 第一梯队

- [x] `MediaKeyframePlan` + `VisionFrameBus`
- [x] 显著性封面 + 场景标签 + Shot 切分 → `vision/`
- [x] 设置页占用统计

### Phase 3 — 第二梯队

- [x] FeaturePrint digest、质量分、运动强度（写入 vision JSON）
- [ ] 全局 LRU 预算（如 MediaAnalysis 500 MB，可配置）
- [x] [多段高能](highlight-excerpt.md) `segments/` 挂 manifest

---

## 13. 相关代码

| 模块 | 路径 |
|------|------|
| 统一 Store | `LocalDouyin/Data/MediaAnalysis/MediaAnalysisStore.swift` |
| Manifest | `LocalDouyin/Data/MediaAnalysis/MediaAnalysisManifestDatabase.swift` |
| 指纹 | `LocalDouyin/Domain/MediaFingerprint.swift` |
| 调度 | `LocalDouyin/Media/MediaAnalysisScheduler.swift` |
| 抽帧总线 | `LocalDouyin/Media/VisionFrameBus.swift` |
| 关键帧计划 | `LocalDouyin/Domain/MediaKeyframePlan.swift` |
| 视觉分析 | `LocalDouyin/Media/VisionAnalysisService.swift` |
| 视觉缓存 | `LocalDouyin/Data/MediaAnalysis/VisionAnalysisCache.swift` |
| 音轨缓存 | `LocalDouyin/Media/Audio/AudioAnalysisCache.swift` |
| 安全缓存 | `LocalDouyin/Data/MediaAnalysis/ContentSafetyAnalysisCache.swift` |
| 高能段记录 | `LocalDouyin/Data/MediaAnalysis/HighlightExcerptSegmentStore.swift` |
| 播放 Hint | `LocalDouyin/Data/PlaybackCacheStore.swift` |

---

## 14. 相关文档

- [分析结果持久化缓存](analysis-cache.md)
- [播放持久化缓存](playback-cache.md)
- [高能节选 · 多段随机](highlight-excerpt.md)
- [功能说明](features.md)
