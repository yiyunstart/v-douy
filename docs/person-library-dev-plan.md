# 人员库 · 研发计划

!!! info "文档状态"
    **研发计划 v1.0** · 对应 [人员库 PRD v0.6](person-library.md)  
    受众：iOS 开发 / 测试 · 预估 **1 人全职约 4～5 周** 完成 MVP

| 字段 | 内容 |
|------|------|
| 功能代号 | Person Library |
| PRD | [person-library.md](person-library.md) |
| 目标版本 | LocalDouyin **0.3.0**（MVP） / **0.4.0**（Phase 2） |
| 平台 | iOS 16.0+ |

---

## 1. 目标与交付边界

### 1.1 MVP（0.3.0）必须交付

| # | 交付物 | PRD 引用 |
|---|--------|----------|
| 1 | 播放焦点视频定时抽帧 → 人脸检测 → embedding → Person 合并（proposed） | §9.1、§9.2 |
| 2 | **后台全库索引** + 设置开关（**默认开**） | §9.1.1、D3 |
| 3 | 正方形原图画质 portrait + **每人最多 9 张**清晰度选举 | §9.8 |
| 4 | Person 质心（**仅 confirmed** 参与重算） | §9.7 |
| 5 | 规则占位名（禁序号） | §9.4 L2 |
| 6 | Feed 右侧人员头像栈（**仅 confirmed**） | §9.3 |
| 7 | 设置：总开关 / 采样间隔 / 后台索引 / 人员管理（确认·删·改名） | §9.5、§9.6 |
| 8 | 隐私 Sheet + 删除全部人脸数据 | §10 |

### 1.2 MVP 明确不做

- 按人员筛 Feed、点头像 seek  
- 合并 / 拆分两个 Person（Phase 2）  
- `BGProcessingTask`、索引进度条  
- FamilyRole、代表头像锁定  

---

## 2. 里程碑总览

```mermaid
gantt
    title 人员库 MVP 研发计划（估算）
    dateFormat  YYYY-MM-DD
    section M0 基础
    数据层与模型接入           :m0a, 2026-06-15, 4d
    Core ML embedding 验证     :m0b, after m0a, 3d
    section M1 检测流水线
    Vision 检测与 portrait 裁剪 :m1a, after m0b, 4d
    播放采样协调器             :m1b, after m1a, 3d
    section M2 人员逻辑
    质心合并与 9 张选举        :m2a, after m1b, 4d
    占位名生成器               :m2b, after m2a, 2d
    section M3 UI
    设置与人员管理             :m3a, after m2b, 4d
    Feed 头像栈                :m3b, after m3a, 3d
    section M4 集成
    后台索引与 Catalog 挂钩      :m4a, after m3b, 3d
    联调性能与验收               :m4b, after m4a, 4d
```

| 里程碑 | 名称 | 工期（估） | 出口标准 |
|--------|------|------------|----------|
| **M0** | 地基 | 5～7 天 | SQLite 可读写 Person/FaceRecord；Core ML 单张脸出 embedding |
| **M1** | 检测流水线 | 6～7 天 | 给定视频 URL 可离线产出 portrait 文件 + embedding |
| **M2** | 人员域逻辑 | 5～6 天 | 多脸合并、9 张选举、质心重算、占位名 |
| **M3** | 界面 | 6～7 天 | 设置 + 人员管理 + Feed 头像可演示 |
| **M4** | 集成与发布 | 6～7 天 | 后台索引、性能达标、真机验收通过 |

**合计：** 约 **28～34 人日**（4～5 个日历周，含联调缓冲）。

---

## 3. 工作分解（WBS）

### M0 · 地基（Foundation）

| ID | 任务 | 产出 / 文件 | 依赖 | 估时 |
|----|------|-------------|------|------|
| M0-1 | 定义 Domain 模型 | `Person.swift`, `FaceRecord.swift`, `FaceConfirmationStatus.swift`, `PersonPortraitPolicy.swift` | — | 0.5d |
| M0-2 | SQLite 表结构与迁移 | `FaceIndexStore.swift`, `PersonStore.swift`, `FaceIndexStateStore.swift` | M0-1 | 1.5d |
| M0-3 | UserDefaults 键 | `PersonLibraryPreferences.swift`（总开关、间隔、后台索引默认 true） | — | 0.5d |
| M0-4 | 选型并集成 Core ML 人脸 embedding | `FaceEmbeddingService.swift` + `.mlmodelc` 入工程 | — | 2d |
| M0-5 | 单元测试：embedding 维度、Store CRUD | `LocalDouyinTests/PersonStoreTests.swift` 等 | M0-2, M0-4 | 1d |

**M0 完成定义：** 测试里 mock 一张脸图 → embedding 写入 DB → 读出一致。

---

### M1 · 检测流水线（Detection Pipeline）

| ID | 任务 | 产出 / 文件 | 依赖 | 估时 |
|----|------|-------------|------|------|
| M1-1 | Vision 人脸检测封装 | `FaceDetectionService.swift` | — | 1d |
| M1-2 | 正方形 portrait 裁剪（2.5× 外扩、2048 上限、JPEG 0.92） | `PersonPortraitCropService.swift` | M1-1 | 1.5d |
| M1-3 | embedding 输入 crop（与人脸框对齐，与 portrait 分离） | `FaceEmbeddingService` 扩展 | M0-4, M1-1 | 1d |
| M1-4 | qualityScore 计算 | `FaceQualityScorer.swift` | M1-1 | 0.5d |
| M1-5 | 单视频抽帧器 | `VideoFaceFrameExtractor.swift`（AVAssetImageGenerator / VideoOutput） | — | 1d |
| M1-6 | 播放采样协调器 | `FaceSamplingCoordinator.swift` | M1-5, M1-2, M1-3 | 1.5d |
| M1-7 | 接入 `FeedPlaybackCoordinator` 焦点回调 | 修改 `FeedPlaybackCoordinator.swift` | M1-6 | 0.5d |

**M0 完成定义：** 播放某视频 30s，磁盘出现 portrait 文件，DB 有 FaceRecord。

**约束：** 所有 Vision/Core ML 在 `utility`/`background` 队列；**禁止**主线程。

---

### M2 · 人员域逻辑（Person Domain）

| ID | 任务 | 产出 / 文件 | 依赖 | 估时 |
|----|------|-------------|------|------|
| M2-1 | 相似度匹配 + 新建/归入 Person | `PersonMergeService.swift` | M0-4, M0-2 | 1.5d |
| M2-2 | 质心重算（仅 confirmed） | `PersonCentroidService.swift` | M2-1 | 1d |
| M2-3 | 9 张 portrait 选举与淘汰 | `PersonPortraitArchive.swift` | M1-2, M0-2 | 1.5d |
| M2-4 | `PersonMediaAppearance` 统计 | `PersonAppearanceStore.swift` 或合入 PersonStore | M2-1 | 0.5d |
| M2-5 | 规则占位名（禁序号） | `PlaceholderNameGenerator.swift` | M0-2 | 1d |
| M2-6 | 确认 / 删除 / 移出 / 改名 API | `PersonStore` 扩展 | M2-2, M2-3 | 1d |
| M2-7 | 单元测试：质心、9 张淘汰、合并阈值 | `PersonMergeServiceTests.swift` | M2-1～3 | 1d |

**M2 完成定义：** 同一视频两张脸 → 两个 Person；同一人两视频 → 一个 Person（proposed）；第 10 张清晰图替换最差。

---

### M3 · 界面（UI）

| ID | 任务 | 产出 / 文件 | 依赖 | 估时 |
|----|------|-------------|------|------|
| M3-1 | 设置 · 人员库 Form 区块 | `SettingsView.swift` 或 `PersonLibrarySettingsView.swift` | M0-3 | 1d |
| M3-2 | 首次开启隐私 Sheet | `PersonLibraryConsentSheet.swift` | M3-1 | 0.5d |
| M3-3 | 人员列表 + 详情（脸图网格 ≤9） | `PersonManagementView.swift`, `PersonDetailView.swift` | M2-6 | 2d |
| M3-4 | 确认 / 删除 / 改名交互 | 同上 | M2-6 | 1d |
| M3-5 | Feed 右侧头像栈 UIKit | `PersonAvatarStackView.swift` | M2-3 | 1.5d |
| M3-6 | `FeedViewController` 绑定当前视频 Person | 修改 `FeedViewController.swift` | M3-5, M1-7 | 1d |
| M3-7 | `[ai]` Badge 组件（MVP 仅 L2 占位，Badge 预留） | `AIGeneratedBadge.swift` | M3-3 | 0.5d |

**M3 完成定义：** 真机演示：开功能 → 刷视频见头像 → 设置里确认后 Feed 显示。

---

### M4 · 集成与发布（Integration）

| ID | 任务 | 产出 / 文件 | 依赖 | 估时 |
|----|------|-------------|------|------|
| M4-1 | 后台全库索引队列 | `BackgroundFaceIndexer.swift` | M1-5, M2-1 | 2d |
| M4-2 | `ContentCatalog.reload()` 挂钩 | 修改 `ContentCatalog.swift` | M4-1 | 0.5d |
| M4-3 | 播放采样 vs 后台优先级调度 | `FaceIndexingScheduler.swift` | M1-6, M4-1 | 1d |
| M4-4 | 重建索引 / 删除全部数据 | 设置按钮 → Store wipe | M0-2 | 0.5d |
| M4-5 | 日志 subsystem `PersonLibrary` | 统一 os.Logger | 全模块 | 0.5d |
| M4-6 | 真机性能：Feed 滑动 + 后台索引并行 | Instruments 报告 | M4-3 | 1d |
| M4-7 | embedding 阈值真机标定 | 更新 PRD 附录 C | M2-1 | 1d |
| M4-8 | 更新 `architecture.md` / `features.md` | 文档 | MVP 完成 | 0.5d |
| M4-9 | TestFlight / 真机回归清单 | 见 §6 | 全部 | 1d |

**M4 完成定义：** MVP 验收清单 §6 **全部通过**。

---

## 4. 模块与工程结构（新增文件）

```text
LocalDouyin/
├── Domain/
│   ├── Person.swift
│   ├── FaceRecord.swift
│   ├── PersonPortraitPolicy.swift
│   └── PlaceholderNameGenerator.swift
├── Data/
│   ├── PersonStore.swift
│   ├── FaceIndexStore.swift
│   ├── FaceIndexStateStore.swift
│   └── PersonLibraryPreferences.swift
├── Media/
│   ├── FaceDetectionService.swift
│   ├── FaceEmbeddingService.swift
│   ├── FaceQualityScorer.swift
│   ├── PersonPortraitCropService.swift
│   ├── VideoFaceFrameExtractor.swift
│   ├── FaceSamplingCoordinator.swift
│   └── BackgroundFaceIndexer.swift
├── Domain/  (或合并)
│   ├── PersonMergeService.swift
│   ├── PersonCentroidService.swift
│   ├── PersonPortraitArchive.swift
│   └── FaceIndexingScheduler.swift
├── Features/
│   ├── Feed/
│   │   ├── PersonAvatarStackView.swift
│   │   └── AIGeneratedBadge.swift
│   └── Settings/
│       ├── PersonManagementView.swift
│       ├── PersonDetailView.swift
│       └── PersonLibraryConsentSheet.swift
├── Resources/
│   └── FaceEmbedding.mlmodelc          # 待选型
└── Tests/
    ├── PersonStoreTests.swift
    └── PersonMergeServiceTests.swift
```

**改动现有文件（预计）：**

| 文件 | 改动 |
|------|------|
| `FeedPlaybackCoordinator.swift` | 焦点变化 → 启动/停止 `FaceSamplingCoordinator` |
| `FeedViewController.swift` | 添加 `PersonAvatarStackView`、订阅当前 item 的 Person |
| `ContentCatalog.swift` | reload 后通知 `BackgroundFaceIndexer` |
| `SettingsView.swift` | 人员库 NavigationLink + Toggles |
| `Info.plist` | 若需补充隐私描述（视法务） |

---

## 5. 关键路径与依赖

```mermaid
flowchart LR
    M04[M0-4 Core ML] --> M13[M1-3 Embed crop]
    M04 --> M21[M2-1 Merge]
    M11[M1-1 Vision] --> M12[M1-2 Portrait]
    M12 --> M23[M2-3 Nine elect]
    M21 --> M22[M2-2 Centroid]
    M16[M1-6 Sampling] --> M36[M3-6 Feed bind]
    M23 --> M35[M3-5 Avatar UI]
    M41[M4-1 BG Indexer] --> M42[M4-2 Catalog]
```

**阻塞项（须优先）：**

1. **Core ML 模型选型**（M0-4）— 无模型则全流程无法联调  
2. **embedding 阈值标定**（M4-7）— 影响误合并率  
3. **Feed 性能验证**（M4-6）— P0 发布门槛  

---

## 6. MVP 验收清单

### 6.1 功能

- [ ] 总开关默认关；开启后展示隐私 Sheet  
- [ ] 后台全库索引开关 **默认开**；关闭后仅播放采样  
- [ ] 播放含正脸视频 **30s 内** 管理页可见 portrait  
- [ ] Catalog 刷新后未播放视频进入后台队列并被索引  
- [ ] 同一人多视频合并为 1 Person（proposed）  
- [ ] 每人 portrait **≤ 9**，第 10 张更清晰时替换最差  
- [ ] portrait 为 **正方形、含肩/发型上下文**，非 tight 人脸框  
- [ ] 用户 **确认** 后 Feed 右侧显示该 Person 头像（confirmed）  
- [ ] proposed **默认不在** Feed 显示  
- [ ] 人员管理：确认、删除、改名；删除全部数据有效  
- [ ] 占位名 **无**「未命名人物 1」类序号  

### 6.2 性能与稳定

- [ ] 快滑 Feed 无主观卡顿；主线程无 Vision/Core ML  
- [ ] 后台索引 + 播放采样并行时播放采样优先  
- [ ] App 进后台 / 回前台后索引状态正常  
- [ ] 相册 + 文件夹视频均可索引（Security-Scoped 路径）  

### 6.3 测试覆盖（最低）

| 范围 | 类型 |
|------|------|
| PersonStore / FaceIndexStore CRUD | 单元测试 |
| PersonCentroidService 重算 | 单元测试 |
| PersonPortraitArchive 9 张淘汰 | 单元测试 |
| PlaceholderNameGenerator 无序号 | 单元测试 |
| 播放 + 索引 + UI | 真机手工回归 |

---

## 7. Phase 2 研发计划（0.4.0 预览）

| 顺序 | 任务 | 估时 |
|------|------|------|
| P2-1 | Person 合并 / 拆分 UI | 3d |
| P2-2 | 待确认 inbox | 2d |
| P2-3 | `BGProcessingTask` | 2d |
| P2-4 | 索引进度 UI | 1d |
| P2-5 | 规则昵称 + 简介 + JSON 模板弹幕 + `[ai]` Badge | 2d |
| P2-6 | 按人员筛 Feed + 点头像 seek | 3d |
| P2-7 | FamilyRole、代表头像锁定 | 2d |

**Phase 2 合计：** 约 **17 人日**（2～3 周）。

---

## 8. 风险与缓冲

| 风险 | 计划应对 | 缓冲 |
|------|----------|------|
| Core ML 模型精度不足 | 预留 2d 换模型 / 调阈值 | 含在 M0-4、M4-7 |
| 大相册索引耗电 | 后台队列限速；设置可关 | M4-3 |
| 误合并 | MVP 全 proposed；Phase 2 拆分 | — |
| 单人开发排期 slip | M4 联调预留 4d | 已含在 M4 |

---

## 9. 发布检查

- [ ] 版本号 **0.3.0**，更新 `features.md`  
- [ ] `architecture.md` 增加 Person Library 子图  
- [ ] 隐私政策 / App Store 描述（若上架）  
- [ ] `scripts/install-device.sh` 真机冒烟  
- [ ] 已知限制写入 `development.md`  

---

## 10. 相关文档

| 文档 | 用途 |
|------|------|
| [人员库 · 产品方案 v0.6](person-library.md) | PRD、验收标准、算法附录 |
| [架构设计](architecture.md) | 分层约束 |
| [开发指南](development.md) | 代码规范 |
| [专业播放架构](professional-playback.md) | 播放栈不可破坏 |

---

## 11. 建议执行顺序（给单人开发者）

**第 1 周：** M0 全完成 + M1-1～M1-5（离线管线打通）  
**第 2 周：** M1-6～M1-7 + M2 全完成  
**第 3 周：** M3 全完成（可演示 UI）  
**第 4 周：** M4 集成 + 性能 + 标定 + 验收  
**第 5 周（缓冲）：** Bugfix、Phase 2 预研（Core ML 模型 / 阈值数据）

每周结束前对照 **§6 验收清单** 勾选增量项，避免 UI 先行导致返工。
