# LocalDouyin

**LocalDouyin** 是一款 iOS 原生应用，提供类似抖音的**竖滑全屏视频 Feed** 体验，但**仅播放本地内容**——来自系统相册或用户授权的文件夹，不涉及网络流媒体。

## 项目概览

| 属性 | 说明 |
|------|------|
| 平台 | iOS 16.0+ |
| 语言 | Swift 5 |
| UI 方案 | UIKit（Feed 核心）+ SwiftUI（设置页） |
| 播放引擎 | AVFoundation（`AVPlayer` / `AVPlayerLayer`） |
| 播放架构 | **PlaybackEngine** 单例 + **PlaybackScheduler** 三阶段预加载 |
| 数据源 | Photos Framework、FileManager + Security-Scoped Bookmark |
| 版本 | **0.5.0** |

## 核心能力

- **竖滑切换**：全屏分页 `UICollectionView`，焦点由 `FocusIndexController` 统一管理
- **丝滑起播**：`ThumbnailPipeline` 封面占位 + `FullscreenPlayerHostView` 全屏渲染
- **双数据源**：相册视频 + 本地文件夹（mp4 / mov / m4v 等）
- **播放器池**：3 槽位 `AVPlayer`，`PrewarmPipeline` 三阶段预加载（metadata → prepare → play）
- **高能节选**：音轨分析 + 10 秒高能片段（⚡）
- **人员库**：本地人脸索引、Feed 头像栈、人物弹幕
- **Vision Lab / 内容安全 / 音轨可视化**：可选播放 overlay 与设置项
- **性能观测**：`PlaybackMetrics` 记录 time_to_first_frame

## 技术栈选型

```mermaid
flowchart LR
    subgraph UI
        Feed[UIKit Feed]
        Settings[SwiftUI Settings]
    end
    subgraph Playback
        Engine[PlaybackEngine]
        Scheduler[PlaybackScheduler]
        Pool[PlayerPool]
    end
    subgraph Data
        Catalog[ContentCatalog]
        Photos[PhotoLibraryRepository]
    end
    Feed --> Engine
    Engine --> Scheduler
    Scheduler --> Pool
    Feed --> Catalog
    Catalog --> Photos
```

Feed 页采用 **UIKit** + **PlaybackScheduler** 中枢调度。详见 [专业播放架构](professional-playback.md)。

## 目录结构

```
ios-douy/
├── LocalDouyin.xcodeproj/
├── LocalDouyin/
│   ├── App/
│   ├── Domain/
│   ├── Data/
│   ├── Scroll/              # FocusIndexController
│   ├── Playback/            # Engine, Scheduler, Pool, Prewarm
│   ├── Media/               # Thumbnail, PersonLibrary, Audio, ContentSafety…
│   ├── Render/              # FullscreenPlayerHostView
│   ├── Features/
│   └── Shared/
├── docs/
├── mkdocs.yml
└── requirements-docs.txt
```

## 文档导航

| 类别 | 文档 |
|------|------|
| 上手 | [快速开始](getting-started.md) · [功能说明](features.md) |
| 架构 | [架构设计](architecture.md) · [专业播放架构](professional-playback.md) · [播放持久化缓存](playback-cache.md) · [分析结果持久化缓存](analysis-cache.md) · [媒体分析存储](media-analysis-store.md) · [高能节选](highlight-excerpt.md) · [人员库 v1](person-library.md) · [人员库 v2](person-library-v2.md) · [模块参考](modules.md) |
| 开发 | [开发指南](development.md) |

## 本地预览文档

```bash
python3 -m venv .venv-docs
source .venv-docs/bin/activate
pip install -r requirements-docs.txt
mkdocs serve
```

浏览器打开 <http://127.0.0.1:8000>。
