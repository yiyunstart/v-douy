# 开发指南

## 代码规范

- 遵循现有文件分层：新功能先确定属于 Presentation / Domain / Data / Playback / Render
- Feed 相关 UI 优先 UIKit；简单配置页可用 SwiftUI
- **禁止**在 `FeedCell` 内嵌 `AVPlayerLayer`；视频渲染统一走 `FullscreenPlayerHostView`
- **禁止** Feed 直接调用 `PlayerPool`；滚动焦点 → `FeedPlaybackCoordinator` / `PlaybackScheduler`
- 播放相关逻辑优先放入 `FeedPlaybackCoordinator`，Feed VC 负责 CollectionView 与封面
- 显示策略通过 `VideoDisplayMetadataProviding` 注入，Domain 不直接读 `VideoAspectCache.shared`
- 文件夹访问必须 `startAccessingSecurityScopedResource()` / `stopAccessingSecurityScopedResource()`（经 `BookmarkAccessManager`）

## 本地调试技巧

### 模拟器

- 相册：可通过 Simulator 菜单 **File → Import Photos** 导入测试视频
- 文件夹：Document Picker 可选择 Mac 上挂载的目录（视系统版本而定）

### 真机

- 需配置 Development Team
- 大相册首次索引可能较慢，建议在 `ContentCatalog.reload()` 加进度 UI

### 日志建议

Console 过滤 `subsystem: com.qitengfei.LocalDouyin`：

- `PlaybackMetrics` — time_to_first_frame
- `PlayerPool` / `MediaAssetResolver` — 加载失败
- `ContentCatalog.reload` — 各源 item 数量

---

## 已知限制（v0.2.2）

| 限制 | 说明 |
|------|------|
| 无进度条 | 未展示 seek |
| iCloud 无进度 UI | 下载中仅封面占位 |
| 滑动中 Host 固定 | 视频不随 Cell 位移（设计如此，与抖音单 Layer 一致） |
| 方形视频 | 宽高比 ≥ 1.0 按横屏 letterbox 处理 |

---

## 路线图 {#roadmap}

### 短期

- [x] `PrewarmPipeline` → `PlayerPool` 消费链路
- [x] `FullscreenPlayerHostView` 单 Layer 架构
- [x] `SettingsView` 排序 / 静音 / 播完行为接入
- [x] 内容来源独立开关（`SourceEnablementStore`）
- [x] 横竖屏显示策略 + `VideoAspectCache`
- [x] `FeedPlaybackCoordinator` 抽离播放逻辑
- [ ] 播放进度条
- [ ] iCloud 下载进度提示

### 中期

- [ ] `isReadyForDisplay` 精确首帧
- [x] 磁盘 LRU 封面缓存
- [ ] 120fps ProMotion 调优
- [x] 相册 / 文件夹来源开关（按来源粒度）

### 长期

- [x] 播放历史、收藏
- [ ] [人员库 MVP](person-library-dev-plan.md)（目标 **0.3.0**，见 [PRD](person-library.md)）
- [ ] 网络 Feed 扩展

---

## MkDocs 预览

```bash
python3 -m venv .venv-docs
source .venv-docs/bin/activate
pip install -r requirements-docs.txt
mkdocs serve
```

浏览器打开 `http://127.0.0.1:8000`。
