# 播放持久化缓存

!!! info "实现状态"
    **Phase 1～3 核心已落地**（2026-06）：`PlaybackCacheStore`、Hint/Session、冷启动恢复、PlayerPool 对齐策略、后台预分析、相册代理（默认关）。  
    **未做：** iCloud 超时触发代理导出队列、Playback manifest 与 `media_analysis` 合并 `has_*` 标志。

## 1. 目标

竖滑 Feed 的流畅度依赖「切条前邻居已就绪」。今天大部分预热状态只活在 **进程内存** 里——App 重启、内存压力或滑出 Prewarm 窗口后，又要重新走相册解析、音轨分析、metadata 探测。

持久化缓存要解决的问题：

| 目标 | 说明 |
|------|------|
| **切换更丝滑** | 滑到下一条时，高能 seek 起点、显示宽高、封面尽量已就绪 |
| **冷启动更快** | 再次打开 App，恢复上次观看位置并预热附近条目 |
| **可控体积** | 有上限、可清理；视频删除或变更后自动失效 |
| **不推翻现有架构** | 继续在 `PlaybackScheduler` / `PrewarmPipeline` / `PlayerPool` 上扩展 |

### 1.1 不追求的目标

以下 **不能** 或 **不应** 持久化：

| 项 | 原因 |
|----|------|
| `AVPlayerItem` / `AVPlayer` 实例 | 不可序列化，跨进程无效 |
| Photos 返回的 `AVAsset` 对象引用 | 由系统管理，重启后失效 |
| 解码后的视频帧缓冲 | 体积过大；必要时用「本地代理文件」代替 |
| 全库一次性预分析 | 耗电、占空间；改为按播放热度渐进预热 |

---

## 2. 现状：已有缓存

<a id="existing-caches"></a>

实现播放链路前，先对齐 **今天已经持久化** 的部分（详见 [功能说明 — 封面缓存](features.md)）。

```mermaid
flowchart LR
    subgraph disk [磁盘 Caches]
        TH[thumbnails LRU 200]
        PC[PlaybackCache hints/session]
        MA[MediaAnalysis audio/safety/vision]
    end

    subgraph defaults [UserDefaults]
        VA[video_aspect_metadata_v1]
        PH[played_media_ids]
    end

    subgraph memory [仅进程内]
        PW[preparedItems AVPlayerItem]
        PAC[PhotoLibraryAssetCache AVAsset]
        POOL[PlayerPool 3 槽位]
    end

    TP[ThumbnailPipeline] --> TH
    TP --> NSCache[NSCache 120]
    HEP[HighlightExcerpt Prewarm] --> AA
    PP[PlayerPool] --> PW
    Photos[PHImageManager] --> PAC
```

| 模块 | 位置 | 策略 | 对播放的帮助 |
|------|------|------|--------------|
| `ThumbnailDiskCache` | `Caches/thumbnails/` | LRU，最多 200 张 JPEG | 切条封面即时展示 |
| `ThumbnailPipeline` | 内存 `NSCache` | countLimit 120 | 同 session 内更快命中 |
| `VideoAspectCache` | UserDefaults JSON | 按 id 全量 + `prune` | 横竖屏 `aspectFill/Fit` |
| `AudioAnalysisCache` | `Caches/MediaAnalysis/audio/`（兼容 `audio_analysis/`） | 每视频 JSON；manifest 登记 | 高能节选、音轨 overlay |
| `ContentSafetyAnalysisCache` | `Caches/MediaAnalysis/safety/` | 每视频时间桶 JSON | NudeNet 按时间查表 |
| `PlaybackCacheStore` | `Caches/PlaybackCache/` | Hint + Session + manifest | 冷启动恢复、seek 加速 |
| `MediaProxyCache` | `Caches/PlaybackCache/proxies/` | 相册热视频 MP4（默认关） | 跳过 Photos / iCloud 请求 |
| `PhotoLibraryAssetCache` | Actor 内存 | 焦点窗口 `prune` | 合并并发 `requestAVAsset` |
| `PrewarmPipeline` | 内存 | 焦点 ±2，`trimCache` | 预解析 `AVPlayerItem` |
| `PlayHistoryStore` | UserDefaults | 已播 id 集合 | 随机排序加权，非播放预热 |

音轨与 NudeNet 的 blob 格式见 **[分析结果持久化缓存](analysis-cache.md)**；统一 manifest 与扩展分析见 **[媒体分析存储](media-analysis-store.md)**（不含 OCR/转写）。

### 2.1 当前切条瓶颈

```mermaid
sequenceDiagram
    participant User
    participant Pool as PlayerPool
    participant Prewarm as PrewarmPipeline
    participant Photos as PHImageManager
    participant Audio as AudioAnalysisCache

    User->>Pool: 滑到下一条
    alt preparedItems 命中（内存）
        Pool->>Prewarm: consumePreparedItem
    else miss
        Pool->>Photos: requestAVAsset（可能 iCloud）
        Photos-->>Pool: AVPlayerItem
    end
    Pool->>Audio: 读高能窗口
    alt 磁盘 miss + waitForAnalysis
        Pool-->>User: seek/首帧变慢
    end
```

主要耗时来源：

1. **`requestAVAsset`**：相册视频、尤其 iCloud 未下载时（超时 45s）
2. **`AVPlayerItem` 进入 ready**：首次解码
3. **高能节选**：`HighlightExcerptAlignmentPolicy.waitForAnalysis` 最长等 12s
4. **App 重启**：上述内存预热全部丢失

---

## 3. 设计概览

新增 **`PlaybackCacheStore`** 作为播放相关持久化数据的统一门面，与现有小缓存 **组合** 而非替换。

```mermaid
flowchart TB
    subgraph new [新增持久层]
        PCS[PlaybackCacheStore]
        MAN[manifest SQLite]
        HINT[hints JSON]
        SES[session.json]
        PROXY[proxies 可选]
    end

    subgraph existing [已有]
        VA[VideoAspectCache]
        AA[AudioAnalysisCache]
        TH[ThumbnailDiskCache]
    end

    Catalog[ContentCatalog.reload] --> PCS
    PCS --> MAN
    PCS --> HINT
    PCS --> SES
    PCS --> PROXY

    PCS -.索引.-> VA
    PCS -.索引.-> AA
    PCS -.索引.-> TH

    Prewarm[PrewarmPipeline] --> PCS
    Pool[PlayerPool] --> PCS
    FPC[FeedPlaybackCoordinator] --> PCS
```

### 3.1 目录布局

```
Caches/PlaybackCache/
├── manifest.sqlite       # 索引：id、指纹、各子缓存状态、优先级
├── hints/                # 小 JSON，按 mediaItemID
├── proxies/              # 可选：相册热视频的本地副本（Phase 3）
└── session.json          # 上次播放会话

（沿用现有目录，不搬家）
Caches/thumbnails/
Caches/audio_analysis/
UserDefaults → video_aspect_metadata_v1
```

!!! note "与人员库区分"
    人员库数据在 `Application Support/PersonLibrary/`（用户数据）。
    播放缓存均在 `Caches/`，系统可清理；用户可在设置中单独「清除播放缓存」。

---

## 4. 核心数据模型

### 4.1 内容指纹 `MediaFingerprint`

判断「缓存是否还对得上这条视频」。

```swift
struct MediaFingerprint: Codable, Equatable {
    let source: MediaSource           // photoLibrary | fileSystem
    let durationMs: Int
    let pixelWidth: Int?
    let pixelHeight: Int?
    let revisionToken: String         // 见下表
}
```

| 来源 | `revisionToken` 建议 |
|------|----------------------|
| 相册 | `localIdentifier` + `modificationDate` + `pixelWidth×pixelHeight` |
| 文件夹 | 文件 `contentModificationDate` + `fileSize`（需 security scope 可读） |

`ContentCatalog.reload()` 时为每条 `MediaItem` 计算指纹，与 manifest 对比；不一致则 **invalidate** 该 id 的 hint、proxy 引用（不删人员库数据）。

### 4.2 播放 Hint `PlaybackHint`

体积小、专供 **播放决策**；大对象仍放在原有 cache 里。

```swift
struct PlaybackHint: Codable {
    let mediaItemID: String
    let fingerprint: MediaFingerprint

    var displayMetadata: VideoDisplayMetadata
    var highlightStart: TimeInterval?     // 冗余自 AudioAnalysisCache，避免切换时再读盘
    var highlightStrategy: String?

    var lastAccess: Date
    var playCount: Int
    var priorityScore: Double             // 后台预热排序
}
```

**用途：**

| 消费者 | 行为 |
|--------|------|
| `PrewarmPipeline` | 已有 hint → 跳过 metadata 探测阶段 |
| `PlayerPool` | 有 `highlightStart` → 切换用 `.cacheOnly` / `.briefWait`，避免 12s 等待 |
| `VideoDisplayMetadataProvider` | 优先 hint，再 fallback `VideoAspectCache` |

磁盘路径：`Caches/PlaybackCache/hints/{base64(id)}.json`（文件名规则与 `AudioAnalysisCache` 一致）。

### 4.3 播放会话 `PlaybackSession`

```swift
struct PlaybackSession: Codable {
    var lastFocusItemID: String?
    var scope: String              // "all" | "favorites"
    var savedAt: Date
}
```

- **写入**：`FeedPlaybackCoordinator` 焦点变化时 **debounce 500ms**
- **读取**：App 启动 → `ContentCatalog.reload()` 后 → `FeedFocusResolver` 按 `lastFocusItemID` 定位索引 → `PrewarmPipeline.schedule(focusIndex, radius: 3)`

### 4.4 Manifest 表（SQLite）

便于 prune、统计占用、按分数调度后台任务。

```sql
CREATE TABLE playback_cache (
    media_item_id TEXT PRIMARY KEY,
    fingerprint_json TEXT NOT NULL,
    has_thumbnail INTEGER NOT NULL DEFAULT 0,
    has_audio_analysis INTEGER NOT NULL DEFAULT 0,
    has_proxy INTEGER NOT NULL DEFAULT 0,
    last_access REAL NOT NULL,
    play_count INTEGER NOT NULL DEFAULT 0,
    priority_score REAL NOT NULL DEFAULT 0
);
```

**优先级分**（与 `PlayHistoryStore` 随机权重对齐）：

```
score = playCount × 2
      + (未播放 ? 3 : 0)
      + recencyDecay(lastAccess)    // 例如 7 天内线性衰减
```

充电 + 息屏时，按 score 取 Top N（建议 20）做 **音轨预分析** 或 **代理导出**（Phase 3）。

---

## 5. 分层策略（Tier A / B / C）

### Tier A — 必做（低成本、收益最大）

| 能力 | 说明 |
|------|------|
| `PlaybackHint` + manifest | 聚合显示元数据与高能起点，加速 Prewarm / seek |
| `PlaybackSession` | 冷启动恢复焦点 |
| 统一 `reconcile` | `ContentCatalog.reload()` 时指纹校验 + prune |
| `PlayerPool` 对齐策略 | 有 hint 时高能节选不再 `waitForAnalysis` |

**预期效果：** 同一批视频第二次打开 App，切条延迟明显下降；高能 ⚡ 切换少卡顿。

### Tier B — 增强

| 能力 | 说明 |
|------|------|
| 后台按 score 预分析 | 窗口外 Top 20 写入 `AudioAnalysisCache` |
| 高能关键帧封面 | `ThumbnailDiskCache` 增加 key `{id}|fit|t{seconds}` |
| `ThumbnailDiskCache.prune` | 按 catalog 有效 id 清理孤儿文件 |

### Tier C — 可选（相册 4K / iCloud 专项）

**`MediaProxyCache`**：把常看的相册视频导出为本地 MP4。

```
Caches/PlaybackCache/proxies/{fingerprintHash}.mp4
```

| 项 | 说明 |
|----|------|
| 触发条件 | 曾播放 +（可选）iCloud 超时或 4K 降采样 |
| 分辨率 | 长边 1920，与 `PhotoLibraryPlaybackTuning` 一致 |
| 上限 | 默认 1 GB LRU，设置页可关 / 512M / 2G |
| 解析顺序 | proxy 命中 → 内存 `PhotoLibraryAssetCache` → `requestAVAsset` |

!!! warning "代理缓存代价"
    占磁盘、首次导出耗 CPU。默认 **关闭**，仅对「热视频」渐进导出。

---

## 6. 运行时集成

### 6.1 冷启动

```mermaid
sequenceDiagram
    participant App
    participant Catalog as ContentCatalog
    participant PCS as PlaybackCacheStore
    participant Feed as FeedViewController
    participant PW as PrewarmPipeline

    App->>Catalog: reload()
    Catalog->>PCS: reconcile(fingerprints)
    PCS-->>Feed: restoreSession()
    Feed->>Feed: FeedFocusResolver → index
    Feed->>PW: schedule(focusIndex, radius: 3)
    Feed->>Feed: HighlightExcerpt Prewarm schedule
```

### 6.2 焦点切换（有 Hint）

```mermaid
sequenceDiagram
    participant PS as PlaybackScheduler
    participant PCS as PlaybackCacheStore
    participant PP as PlayerPool
    participant AA as AudioAnalysisCache

    PS->>PCS: hint(for: itemID)
    alt highlightStart 存在
        PP->>PP: alignmentPolicy = cacheOnly
    else
        PP->>PP: briefWait 450ms
    end
    PP->>AA: 可选二次校验
    PP->>PP: seek + play + waitUntilReady
    PS->>PCS: update lastAccess, playCount
```

### 6.3 `MediaAssetResolver`（Phase 3）

```text
resolvePlayerItem(item)
  1. MediaProxyCache.url(for: fingerprint) → AVPlayerItem(url:)
  2. PrewarmPipeline.consumePreparedItem
  3. PhotoLibraryAssetCache / 文件 URL
  4. PHImageManager.requestAVAsset
```

### 6.4 写入节流

避免滑动时 I/O 风暴（与 `PersonLibraryStore` debounce 一致）：

| 数据 | 策略 |
|------|------|
| `lastAccess` / `playCount` | 每视频最多 30s 写盘一次 |
| `PlaybackSession` | focus 变化 debounce 500ms |
| hint 全量 | 仅在 fingerprint 变或 analysis 完成时写 |

---

## 7. 失效与清理

### 7.1 自动失效

| 事件 | 动作 |
|------|------|
| `ContentCatalog.reload()` | `reconcile`：指纹不匹配 → 删 hint、proxy 记录 |
| 视频从相册/文件夹消失 | manifest + 各子 cache `prune(validIDs:)` |
| 用户「清除播放缓存」 | 删 `Caches/PlaybackCache/` + 可选清 thumbnails/analysis |

### 7.2 容量预算（建议默认值）

| 类型 | 上限 | 淘汰 |
|------|------|------|
| hints JSON | 可忽略（每条 < 1KB） | id 不在 catalog |
| thumbnails | 200 张（已有） | LRU |
| audio_analysis | 无硬顶 | catalog prune |
| media_proxy | **1 GB** | LRU + 低 score |

### 7.3 设置页（已实现）

**设置 → 播放 → 播放缓存**（`PlaybackCacheSettingsSection`）

- 显示：Hint / 代理占用
- 操作：清除 Hint、清除代理、清除全部播放缓存（不影响人员库）
- 开关：相册代理缓存、后台预分析

---

## 8. 分阶段实现

### Phase 1（推荐先做）

- [x] `PlaybackCacheStore` + manifest SQLite
- [x] `PlaybackHint` / `PlaybackSession` 读写
- [x] `FeedPlaybackCoordinator` 保存 session；首帧时更新 hint
- [x] `PlayerPool`：有 `highlightStart` 时用 `.cacheOnly` / 切换用 `.briefWait`
- [x] 启动后按 session 恢复焦点，`PrewarmPipeline` radius 提到 3

**验收：** 重启 App 回到上次视频附近；连续切 3 条 TTFF 明显低于无 hint；高能 ⚡ 开启时切换少等待分析。

### Phase 2

- [x] `MediaFingerprint` 与 `ContentCatalog.reconcile` 完整链路
- [x] 后台 Top-N 预分析（`MediaAnalysisBackgroundTask` + `MediaAnalysisScheduler`）
- [x] 高能起点关键帧写入 `ThumbnailDiskCache`（`{id}|fit|t{ms}`）

### Phase 3

- [x] `MediaProxyCache` + 设置开关
- [ ] iCloud 超时后排队导出
- [x] `MediaAssetResolver` 代理优先解析

---

## 9. 模块与文件（实现参考）

| 模块 | 建议路径 |
|------|----------|
| `PlaybackCacheStore` | `LocalDouyin/Data/PlaybackCacheStore.swift` |
| `MediaFingerprint` | `LocalDouyin/Domain/MediaFingerprint.swift` |
| `MediaProxyCache` | `LocalDouyin/Data/MediaProxyCache.swift` |
| 设置 UI | `LocalDouyin/Features/Settings/PlaybackCacheSettingsSection.swift` |

**改动触点（Phase 1）：**

| 现有文件 | 改动 |
|----------|------|
| `ContentCatalog.swift` | `reload()` 末尾 `PlaybackCacheStore.reconcile` |
| `FeedPlaybackCoordinator.swift` | 焦点 debounce 写 session |
| `PlayerPool.swift` | 按 hint 选择 `HighlightExcerptAlignmentPolicy` |
| `PlaybackMetrics.swift` | 首帧时 `recordPlay(for:)` 更新 hint |
| `PrewarmPipeline.swift` | 读 hint 跳过 metadata |

---

## 10. 相关文档

- [专业播放架构](professional-playback.md) — `PrewarmPipeline` / `PlayerPool` 三阶段预热
- [架构设计](architecture.md) — 分层与 `VideoAspectCache`
- [分析结果持久化缓存](analysis-cache.md)
- [媒体分析存储与扩展路线](media-analysis-store.md)
- [高能节选 · 多段随机](highlight-excerpt.md) — 高能节选、封面缓存现状
- [模块参考](modules.md) — Playback / Media 模块索引
