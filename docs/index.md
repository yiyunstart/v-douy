# LocalDouyin

**LocalDouyin** 是一款 iOS 原生应用，提供类似抖音的**竖滑全屏视频 Feed** 体验，但**仅播放本地内容**——来自系统相册或用户授权的文件夹，不涉及网络流媒体。

## 项目概览

| 属性 | 说明 |
|------|------|
| 平台 | iOS 16.0+ |
| 语言 | Swift 5 |
| UI 方案 | UIKit（Feed 核心）+ SwiftUI（设置页） |
| 播放引擎 | AVFoundation（`AVPlayer` / `AVPlayerLayer`） |
| 播放架构 | **PlaybackScheduler** 三阶段预加载 + 封面 crossfade |
| 数据源 | Photos Framework、FileManager + Security-Scoped Bookmark |
| 版本 | **0.2.1**（FullscreenPlayerHostView + Prewarm 消费链路） |

## 核心能力

- **竖滑切换**：全屏分页 `UICollectionView`，焦点由 `FocusIndexController` 统一管理
- **丝滑起播**：`ThumbnailPipeline` 封面占位 + `FullscreenPlayerHostView` crossfade
- **双数据源**：相册视频 + 本地文件夹（mp4 / mov / m4v 等）
- **播放器池**：3 槽位 `AVPlayer`，`PrewarmPipeline` 三阶段预加载
- **性能观测**：`PlaybackMetrics` 记录 time_to_first_frame

## 技术栈选型

```mermaid
flowchart LR
    subgraph UI
        Feed[UIKit Feed]
        Settings[SwiftUI Settings]
    end
    subgraph Playback
        Scheduler[PlaybackScheduler]
        Pool[PlayerPool]
    end
    subgraph Data
        Catalog[ContentCatalog]
        Photos[PhotoLibraryRepository]
    end
    Feed --> Scheduler
    Scheduler --> Pool
    Feed --> Catalog
    Catalog --> Photos
```

Feed 页采用 **UIKit** + **PlaybackScheduler** 中枢调度，是抖音类 App 的主流做法。详见 [专业播放架构](professional-playback.md)。

## 目录结构

```
ios-douy/
├── LocalDouyin.xcodeproj/
├── LocalDouyin/
│   ├── App/
│   ├── Domain/
│   ├── Data/
│   ├── Scroll/              # FocusIndexController
│   ├── Playback/            # Scheduler, Pool, Prewarm
│   ├── Media/               # Thumbnail, BookmarkAccess
│   ├── Render/              # FullscreenPlayerHostView
│   ├── Features/
│   └── Shared/
├── docs/
├── mkdocs.yml
└── requirements-docs.txt
```

## 下一步

- [快速开始](getting-started.md)：环境要求、编译运行
- [功能说明](features.md)：三个 Tab 的使用方式
- [架构设计](architecture.md)：分层与数据流
- [专业播放架构](professional-playback.md)：**高流畅度实现详解**
- [模块参考](modules.md)：各类职责说明
- [人员库 · 产品方案](person-library.md)（PRD v0.6）
- [人员库 · 研发计划](person-library-dev-plan.md)（MVP 4～5 周）
- [视觉索引扩展 · 宠物与主体（实验）](visual-library-extension.md)（PRD v0.2）
- [开发指南](development.md)：待办与扩展建议
