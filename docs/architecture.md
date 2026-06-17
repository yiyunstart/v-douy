# 架构设计

!!! tip "专业播放架构"
    v0.5 播放链路：**Cell 内嵌 Host + FeedScrollTuning + 首帧就绪淡出**。
    完整说明见 [专业播放架构](professional-playback.md)。

## 分层概览

```mermaid
flowchart TB
    subgraph Presentation
        FeedVC[FeedViewController]
        Coordinator[FeedPlaybackCoordinator]
        SourceVC[SourceSelectionViewController]
        SettingsVC[SettingsViewController]
    end

    subgraph Scroll
        Tuning[FeedScrollTuning]
        FIC[FocusIndexController]
    end

    subgraph Playback
        Engine[PlaybackEngine]
        Scheduler[PlaybackScheduler]
        Pool[PlayerPool]
        Prewarm[PrewarmPipeline]
    end

    subgraph Domain
        DisplayMeta[VideoDisplayMetadataProvider]
        AspectCache[VideoAspectCache]
    end

    subgraph Data
        Catalog[ContentCatalog]
        Enablement[SourceEnablementStore]
    end

    FeedVC --> Coordinator
    FeedVC --> FIC
    Coordinator --> Engine
    Engine --> Scheduler
    FIC --> Coordinator
    Scheduler --> Pool
    Scheduler --> Prewarm
    Pool -->|probe on load| AspectCache
    Prewarm -->|metadata| AspectCache
    DisplayMeta --> AspectCache
    FeedVC --> DisplayMeta
    SourceVC --> Catalog
    Catalog --> Enablement
```

| 层 | 职责 |
|----|------|
| **Presentation** | 薄 UI 层；Feed 不直接操作 AVPlayer |
| **Scroll** | 焦点 index、`FeedScrollTuning` 调参 |
| **Playback** | 调度、池化、三阶段预加载 |
| **Media** | 封面、Security-Scoped 访问 |
| **Render** | Cell 内 `FullscreenPlayerHostView` |
| **Data** | 相册 / 文件索引 |

---

## 核心数据模型

### MediaItem

统一表示一条可播放媒体，屏蔽相册与文件系统差异：

```swift
struct MediaItem {
    let id: String              // PHAsset.localIdentifier 或 file URL 字符串
    let source: MediaSource     // .photoLibrary | .fileSystem
    let fileURL: URL?
    let accessScopeURL: URL?    // 文件系统 Security-Scoped 目录
    let duration: TimeInterval
    let creationDate: Date?
    let displayName: String?
}
```

### Playlist

内存中的播放列表容器，支持排序策略：

| SortOrder | 说明 |
|-----------|------|
| `creationDateDescending` | 最新优先（默认） |
| `creationDateAscending` | 最早优先 |
| `nameAscending` | 按显示名称 |

---

## 内容索引流程

```mermaid
sequenceDiagram
    participant UI as SourceSelection / Feed
    participant Cat as ContentCatalog
    participant Photo as PhotoLibraryRepository
    participant File as FileSystemRepository
    participant BM as BookmarkStorage

    UI->>Cat: reload()
    alt 相册已启用
        Cat->>Photo: fetchVideoItems()
        Photo-->>Cat: [MediaItem]
    end
    loop 每个 Bookmark 文件夹
        Cat->>BM: loadBookmarks()
        Cat->>File: scanVideos(in: url)
        File-->>Cat: [MediaItem]
    end
    Cat->>Cat: applySort()
    Cat-->>UI: onPlaylistUpdated(playlist)
```

`ContentCatalog` 为单例（`shared`），在 `MainTabBarController` 中创建并注入 Feed 与 Source 页面，保证播放列表一致。

---

## 播放流程（v0.5）

```mermaid
sequenceDiagram
    participant User
    participant CV as UICollectionView
    participant Cell as FeedCell
    participant FIC as FocusIndexController
    participant FPC as FeedPlaybackCoordinator
    participant PS as PlaybackScheduler
    participant Host as FullscreenPlayerHostView
    participant PP as PlayerPool

    User->>CV: 上滑（手指跟手）
    CV->>Cell: Cell + playerSlotView 同步位移
    User->>CV: 滑过 50%
    CV->>FIC: dominantIndex → commitFocus
    FIC->>FPC: focus(on: index)
    FPC->>Cell: showCover + mount Host
    FPC->>PS: focus(on: index)
    PS->>PP: beginFocusedPlayback
    PP-->>PS: ready
    PS->>Host: attach（保留封面）
    Host->>Host: isReadyForDisplay
    Host->>Cell: 0.2s 淡出封面
```

**关键变化（相对 v0.2）**：播放器挂在 `FeedCell.playerSlotView` 内随列表滚动，而非全屏固定 overlay；切换时不提前 `detach`，封面保持到首帧就绪。

### PlayerPool 槽位策略

默认 **3 个槽位**（`FeedScrollTuning.playerPoolSize`），对应当前 index 及相邻项：

```
Index:   n-1    n    n+1
Slot:    P0     P1    P2
```

- 当前项：`play()`
- 相邻项：预 `loadItem`，保持 pause
- 滑走后 recycle 槽位给新的邻居 index

### Layer 挂载

v0.5：`FullscreenPlayerHostView` 动态挂载到当前焦点 Cell 的 `playerSlotView`，`AVPlayerLayer` 随 Cell 滚动；分析 overlay（弹幕、Vision Lab 等）仍全屏固定在 `FeedViewController.view` 上层。

持久化预热与 Hint 设计见 [播放持久化缓存](playback-cache.md)。分析 manifest 见 [媒体分析存储](media-analysis-store.md)。

---

## 人员库（Person Library · v0.4）

```mermaid
flowchart TB
    Feed[FeedPlaybackCoordinator] --> Engine[PersonLibraryEngine]
    Catalog[ContentCatalog.reload] --> Engine
    Engine --> Sampling[FaceSamplingCoordinator]
    Engine --> BGIndexer[BackgroundFaceIndexer]
    Engine --> BGTask[BGProcessingTask]
    Sampling --> Pipeline[FaceIndexingPipeline]
    BGIndexer --> Pipeline
    Pipeline --> Store[PersonLibraryStore]
    Store --> DB[(SQLite)]
    Store --> Portraits[Caches/person-portraits]
    Feed --> Avatar[PersonAvatarStackView]
    Avatar --> Filter[PersonFeedFilter]
```

- **检测**：Apple Vision（默认）、**SCRFD-500m** 或 **SCRFD-10G**（buffalo_l 实验）；见 [v2 §3.1](person-library-v2.md#31-检测层facedetectorprotocol)
- **Embedding**：**ArcFace R50** Core ML（默认 · schema v4）或 MBF 回退 / InspireFace SDK，512 维人脸 Re-ID；**非** Vision FeaturePrint
- **实验**：buffalo_l 106 点对齐 + genderage（设置页开关；不改变 schema）
- **聚类**：v2 `PersonIdentityResolver` + hnsw；v1 为 `PersonMergeService` 全库线性 scan（已替换）
- **播放采样优先于后台队列**（`PersonLibraryIndexingQueue` 优先级）
- **已实现**：Person 合并 / 拆分、Feed 按人筛选（`PersonFeedFilter`）、点头像人员详情 Sheet（出镜视频点击筛选播放）、`BGProcessingTask` 充电补扫、诊断页与黄金集评测

详见 [人员库 v1 现状](person-library.md) 与 **[人员库 v2 设计（业界标准）](person-library-v2.md)**（**已实现**）。

---

## 状态机

`PlaybackScheduler` 维护播放状态：

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> loading: play(at:)
    loading --> playing: asset ready
    loading --> failed: error
    playing --> paused: pause / background
    paused --> playing: resume / tap
    playing --> idle: playlist cleared
```

---

## 技术选型理由

| 决策 | 理由 |
|------|------|
| Feed 用 UIKit | 分页、性能可控 |
| **Cell 内嵌 Host** | 抖音式滚动跟手，视频随手指位移 |
| **FeedScrollTuning** | 分页/焦点/预加载参数单点配置 |
| **首帧就绪淡出** | `isReadyForDisplay` 消除切换闪黑 |
| **PlaybackScheduler 中枢** | 避免 VC / Cell 散落播放逻辑 |
| **ThumbnailPipeline** | 封面消除黑屏 |
| Settings 用 SwiftUI | 表单开发效率高 |

---

## 依赖关系

- **系统框架**：UIKit、SwiftUI、AVFoundation、Photos、UniformTypeIdentifiers
- **第三方库**：无
