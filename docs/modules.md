# 模块参考

## App

| 文件 | 说明 |
|------|------|
| `AppDelegate.swift` | `@main` 入口 |
| `SceneDelegate.swift` | Window + `MainTabBarController` |
| `MainTabBarController.swift` | 三 Tab，共享 `ContentCatalog.shared` |

---

## Domain

| 文件 | 说明 |
|------|------|
| `MediaItem.swift` | 统一媒体模型，含 `accessScopeURL` |
| `Playlist.swift` | 列表容器与排序 |

---

## Data

| 文件 | 说明 |
|------|------|
| `ContentCatalog.swift` | 聚合相册 + 文件夹索引 |
| `PhotoLibraryRepository.swift` | PHAsset 列表与 `resolvePlayerItem` |
| `FileSystemRepository.swift` | 递归扫描视频文件 |
| `BookmarkStorage.swift` | 文件夹 Bookmark 持久化 |

---

## Scroll

### FocusIndexController.swift

| API | 说明 |
|-----|------|
| `pageIndex(for:)` | 从 ScrollView offset 计算页码 |
| `updateFocus(from:force:)` | index 变化时通知 delegate |
| `itemCountProvider` | 列表条数闭包 |

---

## Playback

### PlaybackScheduler.swift

播放调度中枢，`@MainActor`。详见 [专业播放架构](professional-playback.md)。

### PlayerPool.swift

3 槽位 `AVPlayer`（无 Layer），`loadGeneration` 防竞态；优先消费 `PrewarmPipeline.consumePreparedItem`。

### PrewarmPipeline.swift

三阶段：`metadata` / `prepare` / `play`；prepare 产出由 Pool 消费，trim 时释放未用 scope。

### MediaAssetResolver.swift

统一 resolve `AVPlayerItem`，委托 `BookmarkAccessManager`。

### PlaybackMetrics.swift

`time_to_first_frame` 日志。

---

## Media

### ThumbnailPipeline.swift

相册 + 文件首帧封面，`NSCache` 缓存。

### BookmarkAccessManager.swift

Security-Scoped 引用计数。

---

## Render

### FullscreenPlayerHostView.swift

全屏 `AVPlayerLayer` 宿主，与 Cell 解耦。

---

## Features / Feed

| 文件 | 说明 |
|------|------|
| `FeedViewController.swift` | CollectionView + Coordinator + Host |
| `FeedPlaybackCoordinator.swift` | 播放焦点、封面、Scheduler 委托 |
| `FeedCell.swift` | 封面 ImageView + crossfade |
| `FeedLayout.swift` | 垂直分页吸附 |
| `FeedViewModel.swift` | 订阅 Catalog，`@MainActor` |
| `FeedFocusResolver.swift` | 列表刷新后保留焦点 id |

**Feed 约束**：不直接调用 `PlayerPool`，经 `FeedPlaybackCoordinator` → `PlaybackScheduler`。

---

## Media · 扩展能力

| 目录 / 文件 | 说明 |
|-------------|------|
| `Media/Audio/` | 音轨分析、`HighlightExcerptPicker`、`MediaAnalysisScheduler` |
| `Media/ContentSafety/` | NudeNet 检测 overlay |
| `Media/VisionLab/` | 人体关键点 / 动作 overlay |
| `Media/PersonLibrary/` | 人脸索引、Feed 采样、弹幕（[人员库文档](person-library.md)） |
| `Playback/HighlightExcerptController.swift` | 高能节选窗口与计时（[多段随机](highlight-excerpt.md)） |
| `Data/PlaybackCacheStore.swift` | 播放 Hint / Session / manifest（[播放持久化缓存](playback-cache.md)） |
| `Data/MediaAnalysis/MediaAnalysisStore.swift` | 分析缓存统一门面（[媒体分析存储](media-analysis-store.md)） |
| `Media/MediaAnalysisScheduler.swift` | 音轨 / 安全 / 视觉统一调度 |
| `Media/VisionFrameBus.swift` | 共享抽帧 LRU |
| `Media/VisionAnalysisService.swift` | 显著性、场景、动物、Shot、质量分 |

---

## Features / SourcePicker & Settings

与 v0.1 相同，见 [功能说明](features.md)。

---

## Shared

`AppAppearance.swift` — 透明导航栏 / TabBar 样式。

---

## Domain / PersonLibrary

详见 [人员库 v1](person-library.md) 与 **[人员库 v2 设计（业界标准）](person-library-v2.md)**。

| 文件 | 说明 |
|------|------|
| `PersonDanmakuService.swift` | 人物弹幕；`TemplatePersonDanmakuBackend` |
| `PersonAISuggestionService.swift` | 昵称 / 简介；`RulePersonAISuggestionBackend` |
| `PersonPersonalityPolicy.swift` | 规则性格原型 + 口癖 |
| `PlaceholderNameGenerator.swift` | UUID 稳定规则外号 |
| `PersonDanmakuBackend.swift` / `PersonAISuggestionBackend.swift` | 协议 + 模板 / 规则实现 |

---

## 已移除（v0.2）

| 模块 | 替代 |
|------|------|
| `PlaybackCoordinator` | `PlaybackScheduler` |
| `PreloadManager` | `PrewarmPipeline` |
| `PlayerCellBinding` / Cell 内 Layer | `FullscreenPlayerHostView` |
| `ThumbnailCache` | `ThumbnailPipeline` |
| `AVPlayer+Loop.swift` | `PlayerPool` 槽位 loop observer |
