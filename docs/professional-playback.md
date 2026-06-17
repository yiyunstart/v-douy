# 专业级播放架构

!!! tip "持久化缓存方案"
    播放预热与高能节选的可落盘设计见 [播放持久化缓存](playback-cache.md)。分析结果统一索引见 [媒体分析存储与扩展路线](media-analysis-store.md)。

LocalDouyin v0.5 面向**抖音式竖滑 Feed**：视频随 Cell 滚动、切换无闪黑、预加载跟手。

| KPI | 目标 |
|-----|------|
| 滑动帧率 | 稳定 60fps（主线程不做重活） |
| 切条感知 | 视频随 Cell 上推，下一条从底部进入 |
| 黑屏率 | 接近 0（封面占位 + `isReadyForDisplay` 后淡出） |
| 内存 | Player Pool 限制 3 路，离窗裁剪 Prewarm 缓存 |

---

## 总体架构

```mermaid
flowchart TB
    subgraph Scroll["Scroll 层"]
        Tuning[FeedScrollTuning]
        FIC[FocusIndexController]
        CV[UICollectionView + FeedLayout]
    end

    subgraph Playback["Playback 层"]
        FPC[FeedPlaybackCoordinator]
        PS[PlaybackScheduler]
        PP[PlayerPool x3]
        PW[PrewarmPipeline]
        MAR[MediaAssetResolver]
        PM[PlaybackMetrics]
    end

    subgraph Media["Media 层"]
        TP[ThumbnailPipeline]
        Prefetch[UICollectionViewDataSourcePrefetching]
        BAM[BookmarkAccessManager]
    end

    subgraph Render["Render 层"]
        Cell[FeedCell]
        Slot[playerSlotView]
        Host[FullscreenPlayerHostView]
    end

    CV --> FIC
    Tuning --> FIC
    Tuning --> CV
    FIC --> FPC
    FPC --> PS
    PS --> PP
    PS --> PW
    PP -->|consumePreparedItem| PW
    PP -->|storeProbedMetadata| AspectCache[VideoAspectCache]
    PW -->|metadata stage| AspectCache
    PP --> MAR
    PS --> PM
    MAR --> BAM
    TP --> Cell
    Prefetch --> TP
    PS -->|player ready| Host
    Host --> Slot
    Slot --> Cell
    FPC --> Host
```

---

## 数据流（焦点切换 → 起播）

```mermaid
sequenceDiagram
    participant User
    participant CV as UICollectionView
    participant Cell as FeedCell
    participant FIC as FocusIndexController
    participant FPC as FeedPlaybackCoordinator
    participant PS as PlaybackScheduler
    participant PW as PrewarmPipeline
    participant PP as PlayerPool
    participant Host as FullscreenPlayerHostView

    User->>CV: 上滑（Cell 跟手位移）
    CV->>FIC: dominantIndex 过半
    FIC->>FPC: focus(on: index)
    FPC->>Cell: showCover + mountPlayerHost
    FPC->>Host: setTransitionCover（不切 detach）
    FPC->>PS: focus(on: index)
    PS->>PW: schedule ±3
    PS->>PP: beginFocusedPlayback
    PP-->>PS: AVPlayer ready
    PS->>Host: attach(player, onReveal)
    Host->>Host: isReadyForDisplay
    Host->>Cell: 0.2s crossfadeCoverOut
    PS->>PM: recordFirstFrame
```

---

## 模块职责

### Scroll — `FeedScrollTuning`

统一调参入口（分页吸附、焦点切换、预加载窗口）：

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `pagingVelocityThreshold` | 0.25 | 慢滑就近吸附 / 快滑翻页 |
| `focusDominantThreshold` | 0.5 | 滑过半屏切焦点 |
| `playerPoolSize` | 3 | PlayerPool 槽位 |
| `prewarmRadius` | 3 | PrewarmPipeline 窗口 |
| `thumbnailPrefetchRadius` | 2 | 封面预取半径 |

提供可单测的 `snapTargetPage` / `dominantIndex` / `settledIndex` 纯函数。

### Scroll — `FocusIndexController`

- 从 `UIScrollView.contentOffset` 计算焦点 index（算法委托 `FeedScrollTuning`）
- `dominantIndex`：滑动过半切换焦点，跟手切条
- `settledIndex`：停稳页（四舍五入），用于 prewarm 与最终对齐
- Feed 层**禁止**直接调用 `PlayerPool`

### Scroll — `FeedLayout`

- `isPagingEnabled = false`，自定义 `targetContentOffset` 速度感知吸附
- 一屏一条，零间距

### Presentation — `FeedPlaybackCoordinator`

- 薄化 `FeedViewController`：Host 挂载、封面、Scheduler 委托
- **切换时不 detach 播放器**，靠封面遮住直到新流 ready
- `mountPlayerHostAt` 将 Host 移入目标 Cell 的 `playerSlotView`
- 实现 `PlaybackSchedulerDelegate`；Tab 互斥由 `PlaybackEngine` 保证

### Presentation — `FeedViewController`

- `UICollectionViewDataSourcePrefetching` 预取下一条封面
- 焦点切换时：上一条恢复封面 → 下一条先 showCover → 再 mount Host
- 分析 overlay（弹幕、Vision Lab、内容安全等）全屏固定在 `view` 上层

### Playback — `PlaybackEngine`

- 双 Feed Tab 共享 `PlayerPool` / `PrewarmPipeline`
- `activate` / `suspend` 切换 delegate 与播放状态

### Playback — `PlaybackScheduler`

| 方法 | 说明 |
|------|------|
| `updateItems(_:)` | 列表变更，重置 Pool 与 Prewarm |
| `focus(on:)` | 焦点变化时调用 |
| `prewarm(around:)` | 用户滑动中预加载 |
| `togglePlayPause()` | 用户点击 |
| `pause()` | 进后台 |

### Playback — `PrewarmPipeline`

三阶段预加载窗口（`FeedScrollTuning.prewarmRadius = 3`）：

| 距离 | 阶段 | 行为 |
|------|------|------|
| 0 | **play** | metadata + prepare `AVPlayerItem` |
| 1 | **prepare** | 异步 resolve，供 Pool `consumePreparedItem` |
| ≥2 | **metadata** | 相册估算尺寸；文件夹 probe 写入 `VideoAspectCache` |

### Render — `FeedCell`

```
FeedCell
├── playerSlotView      ← FullscreenPlayerHostView 挂载点，随 Cell 滚动
├── coverImageView      ← ThumbnailPipeline 封面，起播后淡出
├── teaserLabel
└── titleLabel
```

### Render — `FullscreenPlayerHostView`

- 单一 `AVPlayerLayer`，按 `VideoDisplayMetadata` 切换 `videoGravity`
- `attach(player:onReveal:)`：监听 `isReadyForDisplay`，首帧就绪后 0.2s 淡出过渡封面，再回调淡出 Cell 封面
- `setTransitionCover`：切换前展示缩略图，避免间隙黑屏
- `detach(clearCover:)`：仅 suspend / 列表清空时调用

### Playback — `PlayerPool`

- `FeedScrollTuning.playerPoolSize` 槽位 `AVPlayer`（渲染由 Host 负责）
- `loadGeneration` 防止异步竞态
- `automaticallyWaitsToMinimizeStalling = false`（本地文件）
- `SwitchAudioCrossfade` 切换时音频交叉淡化（可选）

### Media — `ThumbnailPipeline`

- 相册：`PHCachingImageManager`；文件：`AVAssetImageGenerator` 首帧
- `prefetch(items:around:)` 窗口预取 + `prefetch(items:indices:)` 供系统 Prefetching 回调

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

## 分页与手感

- `UICollectionView.isPagingEnabled = false`
- `FeedLayout.targetContentOffset` 速度感知吸附（对齐抖音）
- 滑过 50% 即 `commitFocus`（不等停稳），停稳后 `finalizeScrollFocus` 校准

---

## 版本演进

| 版本 | 播放渲染 | 切换防闪 |
|------|----------|----------|
| v0.1 | Cell 内嵌 Layer | 无 |
| v0.2 | 全屏固定 Host | 封面 instant hide（易闪黑） |
| **v0.5** | **Cell 内嵌 Host，随滚动位移** | **`isReadyForDisplay` + 0.2s 淡出** |

---

## 目录结构

```
LocalDouyin/
├── Scroll/
│   ├── FeedScrollTuning.swift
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
    ├── FeedViewController.swift
    ├── FeedPlaybackCoordinator.swift
    ├── FeedCell.swift               # playerSlotView + 封面
    └── FeedLayout.swift
```

---

## 测试

| 文件 | 覆盖 |
|------|------|
| `FeedLayoutTests.swift` | 分页吸附、焦点阈值 |
| `FocusIndexControllerTests.swift` | settled / dominant index |
| `PrewarmPipelineTests.swift` | 三阶段映射 |
