# 功能说明

## 应用结构

应用采用底部 **TabBar** 三页布局：

```mermaid
flowchart TB
    Tab[MainTabBarController]
    Tab --> Feed[播放 FeedViewController]
    Tab --> Favorites[收藏 FeedViewController favorites scope]
    Tab --> Settings[设置 SettingsView SwiftUI]
    Settings --> Source[内容来源 SourceSelectionViewController]
```

---

## 播放（Feed）

抖音式竖滑全屏播放页，采用 **Cell 内嵌播放器 + 滚动跟手 + 首帧就绪淡出**，调度仍由 **FocusIndexController → FeedPlaybackCoordinator → PlaybackScheduler** 完成。

### 交互

| 手势 / 操作 | 行为 |
|-------------|------|
| 上滑 / 下滑 | 当前视频随 Cell 上推，下一条从底部进入；滑过 50% 切换焦点并预加载 |
| 点击画面 | 暂停 / 继续（`PlaybackScheduler.togglePlayPause`） |
| 右侧爱心 | 收藏 / 取消收藏当前视频（仅播放 Tab） |
| App 进入后台 | 自动暂停 |

### 视觉与切换（v0.5）

- **滚动跟手**：`FullscreenPlayerHostView` 挂载于 `FeedCell.playerSlotView`，随 `UICollectionView` 一起位移（非全屏固定 Layer）
- **封面占位**：Cell 封面 + Host 过渡封面双层保护；切换时不 `detach` 播放器，避免黑屏
- **首帧淡出**：监听 `AVPlayerLayer.isReadyForDisplay`，就绪后 Cell 封面与 Host 封面同步 0.2s 淡出
- **分页吸附**：`FeedLayout` 自定义 `targetContentOffset`（速度感知）；参数集中于 `FeedScrollTuning`
- **系统预取**：`UICollectionViewDataSourcePrefetching` 提前拉取下一条封面
- 底部显示视频名称
- **横竖屏策略**（`VideoDisplayMetadata`，阈值 1.0）：竖屏 `aspectFill` 铺满；横屏/方形 `aspectFit` 宽度撑满、上下黑边

### 列表焦点

- 来源开关、收藏变更等刷新播放列表时，**按当前视频 id 保留焦点**（`FeedFocusResolver`），避免跳回第一条

---

## 收藏

- 底部 Tab **收藏** 展示已收藏视频的 Feed（与播放页相同的竖滑体验）
- 收藏 Tab 右侧爱心为 **取消收藏**（实心粉心）
- 收藏状态保存在 `UserDefaults`（`FavoriteStore`），按 `MediaItem.id` 标识
- 在播放页点击右侧 **爱心** 可收藏；已收藏显示实心粉色爱心
- 取消收藏后，收藏 Tab 列表会自动刷新并保持当前位置（若仍有下一条）

---

## 内容来源

入口：**设置 → 内容来源**（`SourceSelectionViewController`）。

管理本地视频来源，合并为统一播放列表；每个来源可单独 **开关**，默认全开，选择持久化于 `SourceEnablementStore`。

### 相册视频

- 使用 **Photos Framework** 读取 `PHAsset`（仅 `mediaType == video`），索引 `pixelWidth/Height`
- 列表行带 **UISwitch**：关闭后不参与播放
- 未授权时点击行请求权限或跳转系统设置
- 相册项播放 URL 需异步 resolve（支持 iCloud 视频，`isNetworkAccessAllowed = true`）
- 相册加载失败时 `ContentCatalog.reload()` **抛出错误**（不再静默忽略）

### 本地文件夹

- 通过 **Document Picker** 选择文件夹（非拷贝模式）
- 每个已添加文件夹独立 **UISwitch** + 左滑移除
- Bookmark 写入 `UserDefaults`，应用重启后自动恢复

### 刷新

导航栏 **刷新** 按钮会重新执行 `ContentCatalog.reload()`，合并相册与所有已授权文件夹的视频。

---

## 设置（Settings）

SwiftUI `Form` 页面：

| 区块 | 说明 |
|------|------|
| 内容 | **内容来源** NavigationLink → UIKit 来源管理页 |
| 播放列表 | 视频/收藏数量 |
| 播放顺序 / 播完 / 静音 | 见下表 |

| 选项 | 存储键 | 说明 |
|------|--------|------|
| 播放顺序 | `playlist_sort_order` | 最新 / 最早 / 名称 / **随机播放**（未播放视频权重更高） |
| 播完以后 | `playback_end_behavior` | **重复播放当前视频** / **自动播放下一条** |
| 默认静音 | `playback_muted` | 已接入播放器静音 |
| 版本 / 说明 | — | 静态展示 |

播放顺序变更后立即重排 Feed 列表。播完行为在 `PlayerPool` 中生效：重复当前会 seek 到开头继续播；自动下一条会滑到下一个视频（最后一条则停住）。

**播放记录**：视频开始播放（首帧就绪）后写入 `PlayHistoryStore`（`UserDefaults`）。随机播放时使用加权排序（未播放权重 3、已播放权重 1），未看过的更容易排在前面，但列表中仍会穿插已播放视频。内容刷新时会清理已不存在视频的播放记录。

**播放引擎**：`PlaybackEngine` 单例，播放/收藏 Tab 共享同一套 `PlayerPool`（最多 3 个 AVPlayer）。切换 Tab 时 suspend/resume，避免双份解码资源。

### 高能节选（⚡）

入口：**设置 → 播放 → 高能节选**（`HighlightExcerptSettingsSection`）。

| 能力 | 说明 |
|------|------|
| 音轨分析 | `AudioAnalysisEngine` 预分析响度/节拍，结果持久化于 `AudioAnalysisCache` |
| 10 秒节选 | 自动 seek 到高能窗口起点，播满约 10 秒后切下一条 |
| 预分析 | `MediaAnalysisScheduler` 对焦点 ±N 调度音轨 / 安全 / 视觉分析 |
| Feed 按钮 | 播放页 ⚡ 按钮可快速开关 |

**当前实现：** [高能节选 · 多段随机](highlight-excerpt.md) — 多候选段、随机未播段、节选时长/策略等均可配置（设置 → 播放 → 高能节选）。  
分析结果统一缓存与扩展能力（场景、Shot、显著性封面等，**不含 OCR/转写**）见 [媒体分析存储与扩展路线](media-analysis-store.md)。播放 Hint / 冷启动恢复见 [播放持久化缓存](playback-cache.md)。

### Vision Lab

入口：**设置 → Vision Lab**（`VisionLabSettingsSection`）。

人体关键点、关节轨迹、规则动作识别等 overlay，绑定当前播放 `AVPlayer` 抽帧分析。

### 内容安全

入口：**设置 → 内容安全**（`ContentSafetySettingsSection`）。

基于 **NudeNet**（ONNX Runtime + CoreML）的本地检测 overlay；可配置采样间隔、置信度与类别开关。检测结果持久化于 `ContentSafetyAnalysisCache`（`MediaAnalysis/safety/`，见 [分析结果持久化缓存](analysis-cache.md)）；播放时 cache hit 跳过推理，后台可预扫描。

### 音轨分析可视化

入口：**设置 → 音轨分析**（`AudioAnalysisSettingsSection`）。

响度曲线、节拍脉冲 overlay；可与 Vision Lab 节拍联动、人物弹幕能量同步。

### 人员库（v0.4 · P1）

入口：**设置 → 人员库**（总开关默认关，首次开启需同意隐私说明）。

| 能力 | 说明 |
|------|------|
| 播放采样 + 后台全库索引 | 默认后台索引开；设置页显示索引进度 |
| 人脸检测 | Vision（默认）/ **SCRFD-500m** 增强 / **SCRFD-10G**（buffalo_l 实验） |
| 人脸 Re-ID | **ArcFace R50**（默认 · schema v4）/ MBF 回退 / InspireFace |
| buffalo_l 实验 | 106 点对齐增强、性别/年龄估计（不参与 Re-ID）；见 [v2 附录 C](person-library-v2.md#buffalo_l-实验套件可选) |
| 索引模式 | auto / cast（多人）/ protagonist（主角） |
| Feed 头像栈 | 右上最多 3 人；**点头像**打开人员详情 Sheet；**出镜视频**点击即筛选并播放该人视频 |
| 人员管理 | 与播放页相同的人员详情；⋯ 编辑名称 / 合并；展示头像长按纠错 |
| 整理人物 | Chinese Whispers 全库图聚类；hard pairs 用户反馈闭环 |
| 诊断 | 向量索引、FAR/FRR、黄金集 category 分布、Re-embed from chips |
| AI 文案 | 规则昵称 + 简介；带 `[ai]` Badge；用户改名后 Badge 消失 |
| 人物弹幕 | JSON 模板随机；最多 5 条同屏；可随响度变化 |
| BGProcessingTask | 充电息屏时系统可加速补扫未索引视频 |

技术细节见 [人员库 v1](person-library.md)（历史）；**当前实现**见 [person-library-v2.md](person-library-v2.md)。

**封面缓存**：内存 NSCache + 磁盘 LRU（`Caches/thumbnails`，最多 200 张）。文件夹视频封面/metadata 走 `BookmarkAccessManager` security scope。

---

## 不支持的功能（by design）

以下能力** intentionally 不在范围内**：

- 网络视频 / 流媒体
- 上传、分享、评论、点赞
- 推荐算法
- 用户账号体系
