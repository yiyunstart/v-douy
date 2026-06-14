# 专业级播放架构

LocalDouyin v0.2 采用面向**高流畅度竖滑 Feed** 的分层架构，目标：

| KPI | 目标 |
|-----|------|
| 滑动帧率 | 稳定 60fps（主线程不做重活） |
| 切条感知 | Cell 封面随列表滚动，视频由全屏 Host 固定渲染 |
| 黑屏率 | 接近 0（ThumbnailPipeline 占位 + ready 后 crossfade） |
| 内存 | Player Pool 限制 3 路，离窗裁剪 Prewarm 缓存 |

---

## 总体架构

```mermaid
flowchart TB
    subgraph Scroll["Scroll 层"]
        FIC[FocusIndexController]
        CV[UICollectionView + FeedLayout]
    end

    subgraph Playback["Playback 层"]
        PS[PlaybackScheduler]
        PP[PlayerPool x3]
        PW[PrewarmPipeline]
        MAR[MediaAssetResolver]
        PM[PlaybackMetrics]
    end

    subgraph Media["Media 层"]
        TP[ThumbnailPipeline]
        BAM[BookmarkAccessManager]
    end

    subgraph Render["Render 层"]
        Host[FullscreenPlayerHostView]
        Cell[FeedCell 封面 + 标题]
    end

    CV --> FIC
    FIC --> FPC
    FPC --> Engine
    Engine --> PS
    PS --> PP
    PS --> PW
    PP -->|consumePreparedItem| PW
    PP -->|storeProbedMetadata| AspectCache[VideoAspectCache]
    PW -->|metadata stage| AspectCache
    PP --> MAR
    PS --> PM
    MAR --> BAM
    TP --> Cell
    PS -->|player ready| Host
    Host -->|crossfade| Cell
    FPC --> Host
```

---

## 数据流（焦点切换 → 起播）

```mermaid
sequenceDiagram
    participant User
    participant CV as UICollectionView
    participant FIC as FocusIndexController
    participant PS as PlaybackScheduler
    participant TP as ThumbnailPipeline
    participant PW as PrewarmPipeline
    participant PP as PlayerPool
    participant Host as FullscreenPlayerHostView
    participant Cell as FeedCell

    User->>CV: 滑过 50% / 停稳
    CV->>FIC: commitFocus
    FIC->>PS: focus(on: index)
    PS->>Host: detach（旧视频）
    PS->>Cell: showCover
    PS->>PW: schedule ±2
    PS->>PP: prepare + playItem
    PP->>PW: consumePreparedItem（若有）
    PP-->>PS: AVPlayer ready
    PS->>Host: attach(player)
    PS->>Cell: crossfadeCoverOut
    PS->>PM: recordFirstFrame
```

---

## 模块职责

### Scroll — `FocusIndexController`

- 从 `UIScrollView.contentOffset` 计算焦点 index
- `dominantIndex`：滑动过半（±0.5 页）切换焦点，跟手切条
- `settledIndex`：停稳页（四舍五入），用于 prewarm 与最终对齐
- Feed 层**禁止**直接调用 `PlayerPool`

### Presentation — `FeedPlaybackCoordinator`

- 薄化 `FeedViewController`：Engine 激活/暂停、Host attach、横竖屏 metadata、播完下一条
- 实现 `PlaybackSchedulerDelegate`；Tab 互斥仍由 `PlaybackEngine` 保证
- 文件夹视频在精确 probe 完成前延迟 attach，避免横屏闪动

### Playback — `PlaybackEngine`

- 双 Feed Tab 共享 `PlayerPool` / `PrewarmPipeline`
- `activate` / `suspend` 切换 delegate 与播放状态

### Playback — `PlaybackScheduler`

**由 `FeedPlaybackCoordinator` 持有 delegate 并转发焦点。**

| 方法 | 说明 |
|------|------|
| `updateItems(_:)` | 列表变更，重置 Pool 与 Prewarm |
| `focus(on:)` | 焦点变化时调用 |
| `prewarm(around:)` | 用户滑动中预加载 |
| `togglePlayPause()` | 用户点击 |
| `pause()` | 进后台 |

### Playback — `PrewarmPipeline`

三阶段预加载窗口（默认 radius = 2）：

| 距离 | 阶段 | 行为 |
|------|------|------|
| 0 | **play** | metadata + prepare `AVPlayerItem` |
| 1 | **prepare** | 异步 resolve，供 Pool `consumePreparedItem` |
| ≥2 | **metadata** | 相册写入估算尺寸；文件夹 track probe 写入 `VideoAspectCache` |

**与 Pool 的衔接**：`PlayerPool.ensureLoaded` 优先 `consumePreparedItem(for:)`；`applyPlayerItem` 时对 AVAsset **单次** `storeProbedMetadata`，不再单独 resolve。

### Render — `FullscreenPlayerHostView`

- **单一全屏 `AVPlayerLayer`**，按 `VideoDisplayMetadata` 切换 `resizeAspectFill` / `resizeAspect`
- `attach(player:displayMetadata:)` / `detach()` 由 `FeedPlaybackCoordinator` 调用
- Cell 仅负责封面 crossfade，与 Layer 生命周期解耦

### Playback — `PlayerPool`

- 3 槽位 `AVPlayer`（**不含 Layer**，渲染由 Host 负责）
- `loadGeneration` 防止异步竞态
- `automaticallyWaitsToMinimizeStalling = false`（本地文件）
- 循环 observer 按槽位去重

### Playback — `MediaAssetResolver`

- 相册：`PhotoLibraryRepository.resolvePlayerItem`
- 文件：`AVPlayerItem(url:)` + `BookmarkAccessManager`

### Media — `ThumbnailPipeline`

- 相册：`PHCachingImageManager`
- 文件：`AVAssetImageGenerator` 首帧
- Cell 滚动层展示封面，Host 层展示视频；封面/缩略图 contentMode 与 `VideoDisplayMetadataProviding` 一致

### Diagnostics — `PlaybackMetrics`

- 记录 `time_to_first_frame`（focus → ready）
- Console 过滤 `subsystem: com.qitengfei.LocalDouyin`

---

## 线程模型

| 线程 | 允许 |
|------|------|
| **Main** | UI、Scheduler、Pool、Player play/pause、Host attach |
| **Background** | Thumbnail 生成、metadata、resolve AVAsset |
| **回调** | resolve 完成后 hop 回 Main 再 `replaceCurrentItem` |

`PlayerPool`、`PrewarmPipeline`、`PlaybackScheduler` 均为 `@MainActor`。

---

## 分页策略

- `UICollectionView.isPagingEnabled = false`
- 仅 `FeedLayout.targetContentOffset` 做速度感知吸附（与抖音手感一致）

---

## 与 v0.1 骨架的差异

| v0.1 | v0.2 专业版 |
|------|-------------|
| `PlaybackCoordinator` | `PlaybackScheduler` |
| `PreloadManager` | `PrewarmPipeline` + Pool 消费 |
| Cell 内嵌 Layer | `FullscreenPlayerHostView` 全屏宿主 |
| `ThumbnailCache` | `ThumbnailPipeline` |
| VC 内 scattered 播放逻辑 | `FocusIndexController` 单一入口 |

已移除：`PlaybackCoordinator`、`PreloadManager`、`PlayerCellBinding`、`ThumbnailCache`、`AVPlayer+Loop`

---

## 目录结构

```
LocalDouyin/
├── Scroll/
│   └── FocusIndexController.swift
├── Playback/
│   ├── PlaybackScheduler.swift
│   ├── PlayerPool.swift
│   ├── PrewarmPipeline.swift
│   ├── MediaAssetResolver.swift
│   └── PlaybackMetrics.swift
├── Media/
│   ├── ThumbnailPipeline.swift
│   └── BookmarkAccessManager.swift
├── Render/
│   └── FullscreenPlayerHostView.swift
└── Features/Feed/
    ├── FeedViewController.swift     # 薄 UI：Host + Scheduler 回调
    ├── FeedCell.swift               # 封面 + 标题
    └── FeedLayout.swift             # 分页吸附
```

---

## 后续演进

- [x] `PrewarmPipeline.consumePreparedItem` 注入 Pool
- [x] `FullscreenPlayerHostView` 单 Layer 渲染
- [ ] iCloud 下载进度 UI
- [ ] `AVPlayerLayer.isReadyForDisplay` 精确首帧
- [ ] 120fps ProMotion 滑动调优
- [ ] 磁盘 LRU 封面缓存

详见 [开发指南 — 路线图](development.md#roadmap)。
