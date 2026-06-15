# 分析结果持久化缓存

本文说明 **音轨分析** 与 **NudeNet 内容安全检测** 的磁盘缓存：现状、读写路径、失效规则，以及 NudeNet 待实现的 `ContentSafetyAnalysisCache` 设计。

!!! info "实现状态"
    | 模块 | 状态 |
    |------|------|
    | `AudioAnalysisCache` | **已实现**（`MediaAnalysis/audio/`，manifest 登记） |
    | `ContentSafetyAnalysisCache` | **已实现**（播放读/写 + 后台预扫描） |
    | `MediaAnalysisStore` | **已实现**（统一 reconcile / clear） |
    | 设置页分析缓存 | **已实现**（`MediaAnalysisCacheSettingsSection`） |

与播放预热、Session 恢复相关的设计见 [播放持久化缓存](playback-cache.md)。  
**统一索引、失效、调度与扩展分析路线**见 [媒体分析存储与扩展路线](media-analysis-store.md)（不含 OCR / 语音转写）。

---

## 1. 为什么要持久化分析结果

两类分析都在播放时做 **重计算**：

| 分析 | 典型成本 | 不持久化的后果 |
|------|----------|----------------|
| 音轨 | 解码整段音频 + FFT / 节拍 | 高能 ⚡ seek 慢、overlay 首帧空 |
| NudeNet | 抽帧 + ONNX/CoreML 推理 | overlay 延迟出现、滑动时 CPU/GPU 尖峰 |

持久化后：**第二次看同一视频**（含 App 重启）可直接按时间查表，跳过大部分重算。

```mermaid
flowchart TB
    subgraph play [播放 attach]
        T{磁盘有 timeline?}
        T -->|是| Read[按 currentTime 查桶]
        T -->|否| Compute[抽帧/解码 + 推理]
        Compute --> Store[写入 Caches]
        Read --> UI[Overlay / 高能 seek]
        Store --> UI
    end
```

---

## 2. 音轨分析 — 已实现

### 2.1 模块与路径

| 项 | 说明 |
|----|------|
| 类型 | `AudioAnalysisCache`（单例） |
| 磁盘 | `Caches/MediaAnalysis/audio/{base64(mediaItemID)}.json`（兼容旧 `audio_analysis/`） |
| 模型 | `AudioAnalysisProfile`（`Codable`） |
| 线程 | `DispatchQueue`（label: `com.localdouyin.audio.cache`，qos: `.utility`） |

文件名规则：对 `mediaItemID` UTF-8 做 Base64，替换 `/` → `_`、`+` → `-`，后缀 `.json`（与 `ThumbnailDiskCache` 一致）。

### 2.2 缓存内容

`AudioAnalysisProfile` 是一条视频的 **完整离线时间轴**，主要包括：

| 字段 | 用途 |
|------|------|
| `duration` | 校验、桶索引 |
| `energyBuckets` / `bandBuckets` | 每 0.1s 响度与 8 频段（overlay 可视化） |
| `beatTimes` / `bassPeakTimes` | 节拍脉冲、Rhythm Tap |
| `highEnergySegments` | 高能节选 ⚡ 窗口选取 |
| `leadingSilenceEnd` / `playbackGain` | 跳过开头静音、音量归一 |
| `bpm` / `beatRegularityScore` | UI 展示 |

单条 3 分钟视频 JSON 通常在 **几十 KB～数百 KB**（与时长成正比）。

### 2.3 读写路径

```mermaid
sequenceDiagram
    participant Engine as AudioAnalysisEngine
    participant HEP as HighlightExcerptAnalysisPrewarm
    participant Cache as AudioAnalysisCache
    participant Svc as AudioAnalysisService

    Note over Engine,HEP: attach / schedule 时
    Engine->>Cache: load(mediaItemID)
    HEP->>Cache: load(mediaItemID)
    alt miss
        Svc->>Svc: analyze(asset)
        Svc->>Cache: store(profile)
    end
```

| 调用方 | 行为 |
|--------|------|
| `AudioAnalysisEngine.attachPlayback` | 先 `load`；miss 则异步 `analyze` 后 `store` |
| `HighlightExcerptAnalysisPrewarm` | 焦点 ±2 预分析；命中则跳过；结果供 ⚡ seek |
| `HighlightExcerptPlaybackAlignment` | 有缓存时用 `.cacheOnly`，避免切换卡 12s 等待 |

多段候选与随机未播段见 **[高能节选 · 多段随机](highlight-excerpt.md)**（**已实现**）。

### 2.4 失效与清理

| 事件 | 动作 |
|------|------|
| `ContentCatalog.reload()` | `AudioAnalysisCache.prune(validIDs:)` — 删除已不在列表中的 json |
| `ContentCatalog.deleteMediaItem` | `AudioAnalysisCache.remove(mediaItemID:)` |
| 分析算法 / profile 结构变更 | **规划**：JSON 内增加 `schemaVersion`，版本不匹配则 miss 并重算 |

当前 **未** 在以下情况自动失效（已知限制）：

- 用户仅修改设置里的分析相关开关（一般不影响 profile 结构）
- 视频文件内容变更但 `mediaItemID` 不变（文件夹侧极少见；相册编辑后 id 通常仍有效）

### 2.5 可加强项（仍用同一 Cache，不新建模块）

| 改进 | 说明 |
|------|------|
| 后台预分析 | 按播放次数 / 焦点队列对窗口外视频写入同一 json |
| `schemaVersion` | Profile 或 Cache 头增加版本号，升级算法时批量失效 |
| Manifest 索引 | [播放持久化缓存](playback-cache.md) 中 `has_audio_analysis` 标志，便于启动预热排序 |

---

## 3. NudeNet 内容安全 — 已实现

### 3.1 运行时路径

`ContentSafetyEngine` 播放时：

```text
Timer（samplingInterval）
  → VisionFrameBus 抽帧（共享 LRU）
  → ContentSafetyAnalysisCache 查桶
  → miss 时 NudeNetDetector.detect
  → 写入 timeline → ContentSafetyDetectionTracker → Overlay
```

- 第二次播放同一视频（含 App 重启）在已缓存时间点 **跳过 ONNX 推理**。
- `ContentSafetyPrewarmService` + `MediaAnalysisScheduler` 可在焦点窗口外 / 后台预扫描写 cache。
- `ContentSafetyDetectionTracker` 的 track ID、框平滑 **不** 持久化（纯 UI 状态）。

### 3.2 `ContentSafetyAnalysisCache`

| 项 | 说明 |
|----|------|
| 路径 | `LocalDouyin/Data/MediaAnalysis/ContentSafetyAnalysisCache.swift` |
| 磁盘 | `Caches/MediaAnalysis/safety/{base64(mediaItemID)}.json` |
| 队列 | `DispatchQueue`（label: `com.localdouyin.content-safety.cache`，qos: `.utility`） |

#### 数据模型

```swift
struct ContentSafetyTimeline: Codable {
    let mediaItemID: String
    let duration: TimeInterval
    let bucketInterval: TimeInterval
    let cacheSchemaVersion: Int
    let modelVersion: String
    let preferencesHash: String
    var buckets: [ContentSafetyBucket]
}
```

**不存：** 原始 `CGImage`、Tracker 的 `trackID`、overlay 动画相位。

#### 稀疏桶（推荐）

仅持久化 **至少有一个 detection** 的时间桶，或「曾跑过推理」的桶（含空结果），以减少体积。播放时：

```text
bucketIndex = Int(floor(currentTime / bucketInterval))
if let cached = timeline.bucket(at: bucketIndex):
    ingest(cached) → Tracker → Overlay
else if shouldSample(currentTime):
    推理 → append/merge bucket → store(async) → Tracker → Overlay
else:
    Tracker 自然衰减 / 清空
```

### 3.3 运行时集成（已实现）

```mermaid
flowchart LR
    SC[ContentSafetySamplingCoordinator]
    Cache[ContentSafetyAnalysisCache]
    Det[NudeNetDetector]
    Trk[ContentSafetyDetectionTracker]
    OV[ContentSafetyOverlayView]

    SC --> Cache
    Cache -->|hit| Trk
    Cache -->|miss| Det
    Det --> Cache
    Det --> Trk
    Trk --> OV
```

| 文件 | 状态 |
|------|------|
| `ContentSafetyAnalysisCache.swift` | `load` / `store` + manifest |
| `ContentSafetyEngine.swift` | 采样前查 cache；miss 推理并 `store` |
| `ContentSafetyPrewarmService.swift` | 后台 / 调度预扫描 |
| `ContentCatalog.swift` | 经 `MediaAnalysisStore.reconcile` / `remove` |
| `MediaAnalysisCacheSettingsSection.swift` | 占用显示 + 按 kind 清除 |

`ContentSafetyDetectionTracker` **保留在内存**：磁盘只提供各时刻的 **原始检测框**，平滑与去重仍在播放时实时做。

### 3.4 失效条件

读 cache 前校验；任一不匹配则 **整文件 miss**，重新按时间桶积累：

| 字段 | 变更时 |
|------|--------|
| `cacheSchemaVersion` | App 升级、JSON 结构变更 |
| `modelVersion` | 更换 NudeNet / NMS 模型 |
| `enabledClassMask` | 用户开关任一检测类别（经 `preferencesHash`） |
| `bucketInterval` | 用户调整「采样间隔」 |
| `mediaItemID` 不在 catalog | `prune` 删除文件 |

`preferencesHash` 可定义为上述设置的组合 hash，写入 timeline 头便于一次比较。

### 3.5 体积估算

| 假设 | 估算 |
|------|------|
| 60s 视频，间隔 0.5s | 最多 120 个时间桶 |
| 每桶 0～3 个框 | 约 5～30 KB / 视频（JSON） |
| 500 条有检测记录的视频 | 约 2.5～15 MB |

可设 **上限**（如每视频最多 500 桶、或总目录 100 MB LRU），超出时按 `lastAccess` 淘汰（与 [播放持久化缓存](playback-cache.md) manifest 联动）。

### 3.6 后台预扫描（已实现）

- 焦点 ±N：`MediaAnalysisScheduler.enqueueSafetyPrewarm`
- 充电 + 息屏：`MediaAnalysisBackgroundTask`（Top-20，`PlaybackCachePreferences.backgroundAnalysisEnabled`）
- 用户可在 **设置 → 播放 → 播放缓存** 关闭后台预分析

---

## 4. 与 `MediaAnalysisStore` / `PlaybackCacheStore` 的关系

总架构见 **[媒体分析存储与扩展路线](media-analysis-store.md)**：`manifest.sqlite` 索引各 analyzer blob，统一 `reconcile` / `preferencesHash` 失效。

[播放持久化缓存](playback-cache.md) 中的 Playback manifest **不重复存大 JSON**，只记标志位：

```sql
-- 规划：可合并进 media_analysis.manifest，或 PlaybackHint 专用表
has_audio_analysis INTEGER
has_content_safety INTEGER
has_vision_analysis INTEGER
```

`PlaybackHint` 可冗余：

- `highlightStart` ← 来自 `AudioAnalysisProfile`（避免切换时再读盘）
- **不**冗余 NudeNet 框列表（按 currentTime 查 `ContentSafetyAnalysisCache` 即可）

---

## 5. 统一清理入口（已实现）

`ContentCatalog.reload()` / `deleteMediaItem` 调用 **`MediaAnalysisStore.reconcile` / `remove`**（见 [media-analysis-store.md](media-analysis-store.md)）。播放 Hint 由 **`PlaybackCacheStore.reconcile` / `remove`** 单独维护。

设置页 **设置 → 分析缓存**（`MediaAnalysisCacheSettingsSection`）：

| 类型 | 路径 | 操作 |
|------|------|------|
| 音轨 | `MediaAnalysis/audio/` | 按 kind 清除 |
| 内容安全 | `MediaAnalysis/safety/` | 按 kind 清除 |
| 视觉分析 | `MediaAnalysis/vision/` | 按 kind 清除 |
| 高能节选记录 | `MediaAnalysis/segments/` | 按 kind 清除 |
| 封面 | `Caches/thumbnails/` | LRU 200（catalog prune 孤儿） |

---

## 6. 分阶段实现

### Phase A — NudeNet 磁盘缓存（P0）

- [x] `ContentSafetyAnalysisCache` + `ContentSafetyTimeline` 模型
- [x] `ContentSafetySamplingCoordinator` 读/写桶
- [x] `ContentCatalog` 经 `MediaAnalysisStore` prune / remove
- [x] Timeline 头写入 `modelVersion` + `preferencesHash`

**验收：** 同一视频第二次播放（含杀进程重启），overlay 在相同时间点 **无 ONNX 推理**；改置信度或类别开关后自动重算。

### Phase B — 体验增强

- [x] `MediaAnalysisStore` manifest 挂接
- [ ] `AudioAnalysisProfile.schemaVersion`（仍靠 manifest schema + fingerprint）
- [x] 设置页占用与按 kind 清理

### Phase C — 后台预扫描

- [x] 与高能节选共用 `MediaAnalysisScheduler`（焦点 ±N + Top 播放次数）
- [x] 后台任务 + 用户开关（`PlaybackCachePreferences.backgroundAnalysisEnabled`）

---

## 7. 相关代码索引

| 模块 | 路径 |
|------|------|
| 音轨缓存（已有） | `LocalDouyin/Media/Audio/AudioAnalysisCache.swift` |
| 音轨 Profile | `LocalDouyin/Media/Audio/AudioAnalysisProfile.swift` |
| 音轨引擎 | `LocalDouyin/Media/Audio/AudioAnalysisEngine.swift` |
| 高能预分析 | `LocalDouyin/Media/Audio/HighlightExcerptAnalysisPrewarm.swift` |
| 内容安全引擎 | `LocalDouyin/Media/ContentSafety/ContentSafetyEngine.swift` |
| NudeNet 推理 | `LocalDouyin/Media/ContentSafety/NudeNetDetector.swift` |
| 检测跟踪（内存） | `LocalDouyin/Media/ContentSafety/ContentSafetyDetectionTracker.swift` |
| 内容安全缓存 | `LocalDouyin/Data/MediaAnalysis/ContentSafetyAnalysisCache.swift` |
| 内容安全预扫描 | `LocalDouyin/Media/ContentSafety/ContentSafetyPrewarmService.swift` |
| 统一调度 | `LocalDouyin/Media/MediaAnalysisScheduler.swift` |
| 后台任务 | `LocalDouyin/Media/MediaAnalysisBackgroundTask.swift` |
| Catalog | `LocalDouyin/Data/ContentCatalog.swift` |

---

## 8. 相关文档

- [播放持久化缓存](playback-cache.md) — Session、Hint
- [媒体分析存储与扩展路线](media-analysis-store.md) — 统一 manifest、扩展分析（无 OCR/转写）
- [功能说明 — 音轨分析 / 内容安全](features.md)
- [专业播放架构](professional-playback.md) — 播放 attach 链路
