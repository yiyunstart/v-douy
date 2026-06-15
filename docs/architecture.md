# 架构设计

!!! tip "专业播放架构"
    v0.2 播放链路已重构为 **PlaybackScheduler + FocusIndexController + ThumbnailPipeline**。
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
| **Scroll** | 焦点 index 计算 |
| **Playback** | 调度、池化、三阶段预加载 |
| **Media** | 封面、Security-Scoped 访问 |
| **Render** | 全屏 Layer 宿主 |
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

## 播放流程（v0.2）

```mermaid
sequenceDiagram
    participant Feed as FeedViewController
    participant FIC as FocusIndexController
    participant PS as PlaybackScheduler
    participant PP as PlayerPool
    participant Host as FullscreenPlayerHostView

    Feed->>FIC: updateFocus (滑停)
    FIC->>PS: focus(on: index)
    PS->>PP: prepare + playItem
    PP-->>PS: ready
    PS->>Host: attach(player)
    PS->>Feed: crossfade 封面（FeedCell）
```

CollectionView 仅滚动封面；视频由 **FullscreenPlayerHostView** 全屏固定渲染，Cell 不再挂载 `AVPlayerLayer`。

### PlayerPool 槽位策略

默认 **3 个槽位**（`poolSize = 3`），对应当前 index 及相邻项：

```
Index:   n-1    n    n+1
Slot:    P0     P1    P2
```

- 当前项：`play()`
- 相邻项：预 `loadItem`，保持 pause
- 滑走后 recycle 槽位给新的邻居 index

### PlayerCellBinding / Layer 挂载

v0.2 使用 `FullscreenPlayerHostView` 全屏挂载 `AVPlayerLayer`，Cell 仅展示封面，滑动与渲染解耦。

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

- **检测**：Apple Vision `VNDetectFaceRectanglesRequest`
- **Embedding**：ArcFace Core ML（默认）或 InspireFace SDK，512 维人脸 Re-ID；**非** Vision FeaturePrint
- **聚类**：`PersonMergeService` 余弦距离 + 质心 / prototype gallery
- **播放采样优先于后台队列**（`PersonLibraryIndexingQueue` 优先级）
- **已实现**：Person 合并 / 拆分、Feed 按人筛选（`PersonFeedFilter`）、点头像 seek、`BGProcessingTask` 充电补扫

详见 [人员库 v1 现状](person-library.md) 与 **[人员库 v2 设计（业界标准）](person-library-v2.md)**（待实现）。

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
| **PlaybackScheduler 中枢** | 避免 VC / Cell 散落播放逻辑 |
| **FullscreenPlayerHostView** | Layer 与 Cell 解耦，滑动更稳 |
| **ThumbnailPipeline** | 封面消除黑屏 |
| Settings 用 SwiftUI | 表单开发效率高 |

---

## 依赖关系

- **系统框架**：UIKit、SwiftUI、AVFoundation、Photos、UniformTypeIdentifiers
- **第三方库**：无
