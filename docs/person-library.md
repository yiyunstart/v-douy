# 人员库 · 产品方案

!!! info "文档状态"
    **PRD 草案 v0.7** · 部分已落地（v0.4 P1）· 最后更新：2026-06  
    受众：产品 / 设计 / iOS 开发

| 字段 | 内容 |
|------|------|
| 功能代号 | Person Library |
| 依赖版本 | LocalDouyin ≥ 0.2 |
| 平台 | iOS 16+（AI 昵称 / 弹幕：**规则引擎 + JSON 模板**） |
| 关联文档 | [功能说明](features.md) · [架构设计](architecture.md) · [开发指南](development.md) · [视觉索引扩展（宠物 / 主体）](visual-library-extension.md) |

---

## 1. 摘要

**人员库**在本地视频播放过程中，自动发现画面中的人脸、跨视频归并为「人员」，并在 Feed 右侧展示头像，让 LocalDouyin 从「纯播放工具」升级为**可探索、可整理的私人影像库**。

**一句话价值：** 刷着刷着，App 帮你认出「常出现的人」，用**正方形原图画质头像**（非 tight 人脸框）和**好听的外号**占位，每人最多精选 **9 张**最清晰照片，你随时可在设置里确认、改名或删除。

**核心约束：** 全部在本机完成；不读取系统相册「人物」分组；不影响现有播放流畅度。

---

## 2. 背景与机会

### 2.1 用户痛点

| 痛点 | 现状（无人员库） |
|------|------------------|
| 记不住哪条视频里有谁 | 只能靠标题或肉眼翻 |
| 家庭视频难聚合 | 无「只看爸爸 / 儿子」入口 |
| **背影、帽檐遮脸仍有人在画里** | 纯人脸检测 **漏检**，被当成「空镜」 |
| 本地库越大越「冷」 | 缺少可玩性与发现感 |

### 2.2 产品机会

- LocalDouyin 已有竖滑 Feed、收藏、随机权重播放——**缺「人」这一维度**。
- iOS 提供 Vision 检测 + 本地规则文案能力，可在**不上云**前提下做差异化。
- 右侧互动区（收藏爱心）已存在，可扩展为**抖音式人物头像栏**，学习成本低。

### 2.3 设计定位

```text
不是：安防监控、身份认证、社交关注
而是：私人相册的「人物索引 + 轻量互动」
```

---

## 3. 产品原则

结合 **Apple Human Interface Guidelines** 与 LocalDouyin 现有体验，本功能遵循：

| 原则 | 含义 | 在本功能中的体现 |
|------|------|------------------|
| **Clarity（清晰）** | 用户始终知道发生了什么 | AI 内容带 `[ai]`；待确认与已确认视觉区分 |
| **Deference（克制）** | UI 让位于内容 | 头像最多 3 个；Feed 不展示长简介；检测不卡播放 |
| **Depth（深度）** | 轻触表面，深入管理 | Feed 点头像 → 人员详情；设置 → 全量脸图管理 |
| **Privacy（隐私）** | 敏感数据默认保守 | 功能默认关；一键清除；首次开启说明「仅本机」 |
| **User Control（可控）** | 算法提议，用户裁定 | 合并/拆分/删脸/改名；禁止硬塞序号名 |
| **Performance（性能）** | 播放第一 | 人脸流水线与 `AVPlayer` 解耦，后台队列执行 |
| **Consistency（一致）** | 融入现有 App | 设置用 SwiftUI Form；Feed 用 UIKit；不改 Tab 核心动线 |

---

## 4. 用户与场景

### 4.1 目标用户（Primary）

**家庭本地视频整理者** — 相册/文件夹里大量孩子、家人片段，希望「按人回看」，愿意偶尔在设置里点确认。

### 4.2 关键场景（Jobs to be Done）

| # | 当… | 我想… | 以便… |
|---|-----|-------|-------|
| S1 | 刷 Feed 看到有趣视频 | 知道画面里有哪些「熟人」 | 产生「又是 TA」的亲切感 |
| S2 | 周末整理相册 | 只看「儿子」出现的视频 | 快速回忆，不用搜索 |
| S3 | App 误把两张脸合成一人 | 在设置里拆开或删错脸 | 信任人员库，敢开功能 |
| S4 | 新人第一次出现 | 看到一个好玩的名字而非「人物 3」 | 愿意留下，而不是觉得像测试数据 |
| S5 | 担心隐私 | 随时关功能、删数据 | 安心使用 |

---

## 5. 成功指标（建议）

| 类型 | 指标 | MVP 目标（定性） |
|------|------|------------------|
| 采用 | 开启人员库的用户占比 | 有本地视频的用户中可观测 |
| 参与 | 7 日内至少 1 次「确认/改名/删脸」 | 证明用户在「驯化」算法 |
| 体验 | 播放卡顿投诉 / 掉帧 | **零**因人脸索引导致的 P0 |
| 质量 | 用户主动「拆分/移出」率 | 可接受且随阈值调优下降 |
| 留存 | 开启人员库后的 Feed 时长 | 较对照组不下降 |

---

## 6. 范围定义

### 6.1 In Scope

| 模块 | 说明 |
|------|------|
| 播放采样 | 焦点视频按可配置间隔抽帧检测人脸 |
| 后台补索引 | 全库低优先级补扫；**设置独立开关，默认开**（见 §9.1.1）；MVP **含** |
| 人员聚合 | 相似脸合并为 Person；每人 **最多保留 9 张** 最清晰 **正方形头像图**（见 §9.8） |
| Feed 展示 | 右侧偏上人员头像栈（最多 3 +「+N」） |
| 占位命名 | 规则昵称 + 可选 AI 昵称/简介，**禁止默认序号名** |
| 人员管理 | 设置内确认、删除、合并、拆分、改名 |
| 隐私控制 | 总开关、清除数据、重建索引 |

### 6.2 Out of Scope（明确不做）

- 读取系统 Photos「人物」相册
- Face ID / 生物识别登录
- 云端人脸 API、账号、社交关注
- 识别真实身份证姓名（无此需求）
- 播放中实时 AR 贴纸、60fps 跟踪
- 首版 **按人员筛 Feed**（列为 Phase 2）

---

## 7. 信息架构

```mermaid
flowchart TB
    Feed[播放 Feed]
    Settings[设置 SettingsView]

    Feed --> AvatarStack[右侧人员头像栈]
    AvatarStack -->|点击 Phase2| PersonSheet[人员摘要 Sheet]

    Settings --> PL[人员库]
    PL --> Toggle[开关与采样间隔]
    PL --> BGToggle[后台全库索引开关]
    PL --> AI[AI 昵称 / 简介开关]
    PL --> Manage[人员管理]
    PL --> Data[重建索引 / 删除全部数据]

    Manage --> List[人员列表]
    List --> Detail[人员详情]
    Detail --> Faces[脸图网格]
    Detail --> Rename[编辑名称]
    Detail --> Merge[合并 / 拆分]
```

**入口原则：** 日常「看」在 Feed；「管」在设置。不在 Feed 强塞复杂管理流程。

---

## 8. 核心用户旅程

### 8.1 首次启用

```mermaid
flowchart TD
    A[设置 → 人员库] --> B[阅读隐私说明 Sheet]
    B --> C{用户确认?}
    C -->|否| D[保持关闭]
    C -->|是| E[开启 + 可选调整采样间隔]
    E --> F[返回 Feed 继续刷]
    F --> G[后台开始索引 + 播放采样]
```

**隐私 Sheet 必含：** 仅本机处理、非 Face ID、可随时删除数据、AI 文案标注 `[ai]`。

**默认：** 功能 **关闭**；采样间隔 **4 秒**；AI 昵称 **开**（设备支持时）。

### 8.2 日常刷视频（Happy Path）

1. 用户竖滑 Feed，焦点视频正常播放（与现有一致）。
2. 每隔 N 秒，App 静默检测人脸 → 写入/合并 Person。
3. 新建 Person 时 **立即** 显示规则占位名（如「海边爱笑的小伙伴」+ `[ai]`）。
4. 若设备支持，后台升级为 AI 昵称（平滑替换，仍带 `[ai]`）。
5. 右侧偏上出现该视频 **已确认** 人员的圆形头像（见 §9.2 展示策略）。
6. 用户无需操作即可获得「可玩感」；若愿意，可进设置确认或改成「爸爸」。

### 8.3 纠错（Trust Path）

| 用户意图 | 路径 | 系统响应 |
|----------|------|----------|
| 某张脸不是这个人 | 人员详情 → 选中脸 →「移出」 | 脸解除关联；可新建 Person |
| 两个人被合成一个 | 人员详情 →「拆分」或列表「合并两人」 | 重建 centroid |
| 名称不对 | 人员详情 → 编辑名称 | 用户名称覆盖 AI；去掉 `[ai]` |
| 彻底不用 | 设置 → 关闭 / 删除全部数据 | 停止索引； wipe 本地库 |

**产品原则：** 纠错路径 ≤ 3 次点击；宁可多「待确认」，不可难撤销。

---

## 9. 功能规格

### 9.1 人脸发现与存储

| 项 | 规格 |
|----|------|
| 播放采样 | 焦点视频每 **4s**（可配 2～10s）抽 1 帧 |
| 后台全库索引 | 见 **§9.1.1**；MVP 交付，设置开关 **默认开** |
| 质量门槛 | `faceCaptureQuality ≥ 0.35`；脸宽 ≥ 画面 6% |
| 单视频检测 | 同脸去重；检测事件可多次，**入库 portrait 受每人 9 张配额约束** |
| 持久化 | **正方形头像图**（原帧质量，见 §9.8）+ embedding（SQLite） |

**验收标准：**

- [ ] 开启人员库且 **后台索引开** 时，未播放过的视频在 Catalog 刷新后 **24h 内** 开始被索引（进度可在设置查看，Phase 2 可选 UI）
- [ ] 关闭「后台全库索引」后，**仅**保留播放采样，不再排队扫未播放视频
- [ ] 快滑切换视频时，播放无明显掉帧（主观 + Instruments 无线程阻塞主线程）

#### 9.1.1 后台全库索引（MVP 含）

**决策（D3）：** MVP **包含** `BackgroundFaceIndexer`；用户在设置中可关闭，**默认开启**。

| 项 | 规格 |
|----|------|
| 设置键 | `face_background_indexing_enabled` |
| 默认 | **开**（仅在总开关「启用人脸识别」为开时生效） |
| 触发 | `ContentCatalog.reload()` 后对新/未索引视频入队；App 启动后 drain 队列 |
| 策略 | 每视频均匀 **8～12** 帧（与播放采样同人脸流水线） |
| 优先级 | **低于** 当前焦点视频播放采样；utility / background QoS |
| 与播放关系 | 后台索引 **不暂停** 播放；二者并行时 **播放采样优先** |
| 关闭后 | 清空待索引队列（可选保留已完成状态）；不再扫未播放视频 |
| Phase 2 增强 | `BGProcessingTask`（充电 + 息屏加速补扫） |

```mermaid
flowchart LR
    Master[启用人脸识别] -->|关| Stop[停止一切索引]
    Master -->|开| BG{后台全库索引}
    BG -->|开 默认| Queue[BackgroundFaceIndexer 队列]
    BG -->|关| PlayOnly[仅播放采样]
    Queue --> Low[低优先级抽帧]
    Play[焦点视频播放采样] --> High[高优先级]
    High -.->|抢占| Low
```

**用户文案（设置 Footer）：**  
「开启后，将在手机空闲时扫描库中尚未播放的视频，便于尽快发现更多人物。可能增加耗电。」

**验收标准（补充）：**

- [ ] 总开关关 → 后台索引不运行（无论子开关状态）
- [ ] 总开关开 + 后台索引开（默认）→ Catalog 中未索引视频自动入队
- [ ] 总开关开 + 后台索引关 → 仅当前播放视频采样
- [ ] 含清晰正脸的视频：播放采样下 **30s 内** 管理页可见 portrait；后台索引下未播放视频按队列逐步出现

#### 9.1.2 人体 / 背影兜底（Phase 2 · P2）

**问题：** 当前 MVP 仅 `VNDetectFaceRectanglesRequest`。**不露脸、背影、侧身、远景小人** 等「人在但脸不可见」的片段 **不会** 进入人员库，易被误判为无人物空镜，甚至落入 [视觉索引扩展 · 主体实验库](visual-library-extension.md)（错误）。

**决策：** 背影、侧影等仍属 **「人员出镜」**，应留在 **同一 `person_library.sqlite`**，通过 **人体检测** 兜底；**不** 单独建库，**不** 与宠物 / 主体混存。

| 项 | 规格 |
|----|------|
| 设置键 | `person_body_detection_enabled`（建议子开关，默认 **关** 或 **开** 待 UX 评审） |
| 生效条件 | 人员库总开关开；本帧 **未** 检测到人脸 |
| API | `VNDetectHumanRectanglesRequest`，**Revision 2**，`upperBodyOnly = false`（全身框） |
| 数据 | 现有 `FaceRecord` 增加 `appearanceKind`：`face` \| `body` |
| Crop | 以人体框为中心正方形外扩（同 §9.8 策略，expansion 可略大） |
| Embedding | 人体 crop → `VNGenerateImageFeaturePrintRequest` |
| 质量分 | 人体框宽 ≥ 画面 **8%**；Laplacian 锐度；**无** `faceCaptureQuality` |
| 聚类 | 与现网相同质心流程；**人体 embedding 跨视频认人弱于人脸** |
| 阈值 | 建议比人脸 **更严**（如 0.30），宁可 `proposed` 多分 |
| Feed | MVP **不** 用人体图作 Feed 头像；仅管理页 / 按人筛选（Phase 2 可选） |

**人员库内检测顺序：**

```mermaid
flowchart LR
    Frame[采样帧] --> Face{有人脸?}
    Face -->|是| IngestFace[ingest · appearanceKind=face]
    Face -->|否| Body{人体开关开 且 有人体?}
    Body -->|是| IngestBody[ingest · appearanceKind=body]
    Body -->|否| Done[本帧人员库结束]
```

**与跨库级联的关系**（见 [visual-library-extension §4](visual-library-extension.md#41-级联规则normative)）：

1. 人脸 → 人员库，本帧结束。  
2. 无人脸但有人体 → **仍进人员库**，本帧结束；**宠物库、主体库不得 ingest**。  
3. 无人脸且无人体 → 才轮到宠物 / 主体实验库。

**同一人：正脸 + 背影 的关联策略：**

| 策略 | 阶段 | 说明 |
|------|------|------|
| 跨视频 FeaturePrint 匹配 | P2 | 准确度 **低**；人体簇与人脸簇可能分裂为两个 Person |
| 同视频时间邻近启发式 | P2 可选 | 同一 `mediaItemID`、前后 N 秒内仅 1 个 Person 有脸 → 背影挂同一 `personID`（proposed） |
| 用户 merge / 拆分 | P2 | **主要信任手段** |

**管理页 UX：**

- 脸图网格角标：**「面部」** / **「人体 · 未识别面部」**  
- 人员详情：统计「N 张面部 · M 张人体」  
- 待确认 inbox：人体条目默认 **proposed**；确认后是否进质心 **待决 D9**

**验收标准：**

- [ ] 仅背影的测试视频：开启人体检测后，管理页出现 `appearanceKind = body` 记录  
- [ ] 同一帧有人脸时 **不** 再跑人体检测（或跑了但不 ingest 人体，避免重复）  
- [ ] 背影帧 **不** 出现在主体实验库  
- [ ] 关闭人体子开关后，行为与现网 0.4 人脸-only 一致  

!!! note "为何不用 VNClassifyImage 标 person"
    整图分类可能含 `person` 标签，但 **无框、无法 crop、无法关联 Person**；背影场景应使用 **HumanRectangles** 结构化检测。

---

### 9.2 人员合并与状态

| 相似度 | 系统行为 | 用户可见状态 |
|--------|----------|--------------|
| 高 | 归入 Person，更新 centroid | `proposed`（**MVP 推荐**） |
| 中 | 不自动合并 | 待确认 inbox（Phase 2） |
| 低 | 新建 Person | 新占位名 |

| 状态 | Feed 右侧默认 | 人员列表 |
|------|---------------|----------|
| `confirmed` | ✅ 展示头像 | 正常行 |
| `proposed` | ❌ 不展示（可设置开启） | 带「待确认」badge |
| `unassigned` | ❌ | 仅管理页「未归类脸图」 |

**验收标准：**

- [ ] 合并后每人详情页可见 **≤9 张** 正方形头像图，且为同一人最清晰样本
- [ ] 用户「移出」单张脸后，Feed 头像与计数正确更新

### 9.3 Feed 右侧人员头像栈

**布局（与现有 UI 共存）：**

```text
┌─────────────────────────────┐
│                 (o) (o) +1  │  ← safeArea.top + 12, trailing 16
│                             │
│                      ♡      │  ← 现有收藏，centerY
│                             │
│  视频标题                    │
└─────────────────────────────┘
```

| 规则 | 值 |
|------|-----|
| 最多头像 | 3 |
| 溢出 | 「+N」 |
| 排序 | 本视频置信度 × 出镜时长 |
| 代表图 | 该人在保留的 9 张正方形头像中 **最清晰** 的一张（`aspectFill` 裁圆） |
| 点击 | Phase 1：无；Phase 2：Sheet / seek 到 `bestTimestamp` |
| 空状态 | 不占位、不提示（保持 Deference） |

**iOS UX 要点：**

- 头像 **44pt 可点区域**（Phase 2）；VoiceOver 朗读名称 + 是否 AI 生成
- 动画：新人出现 **fade + scale**，避免跳动遮挡视频
- 与 Dynamic Island / 刘海：约束在 `safeAreaLayoutGuide` 内

### 9.4 命名与 AI 文案

**产品目标：** 每个 Person **立刻有可读称呼**，且 **永不默认**「人物 1 / 名字 2」。

| 优先级 | 来源 | 展示 |
|--------|------|------|
| 1 | 用户编辑 | `爸爸`（无角标） |
| 2 | 规则占位 | `海边爱笑的小伙伴` + **`[ai]` Badge** |
| 3 | 兜底 | `新朋友` + **`[ai]` Badge** |

**简介：** 仅在 **人员详情页** 展示一句 + `[ai]`；Feed 不展示。

**规则约束：** 2～8 字外号；禁止序号与假身份；简介 ≤ 50 字；**每人一种性格**（原型 + 口癖，`PersonPersonalityPolicy`）；基于本地统计（出镜次数、场景标签、视频标题）。

**后端：** `RulePersonAISuggestionBackend` + `PlaceholderNameGenerator`。人物弹幕：`TemplatePersonDanmakuBackend` → `PersonDanmakuTemplates.json` → 内置兜底。

**验收标准：**

- [ ] 新建 Person 200ms 内列表有可读名称（L2）
- [ ] 全 App 无默认「未命名人物 N」文案
- [ ] 用户改名后，Feed / 列表 / VoiceOver 同步更新且无 `[ai]`

### 9.5 设置 · 人员库

| 设置项 | 控件 | 默认 |
|--------|------|------|
| 启用人脸识别 | Toggle | **关** |
| 播放采样间隔 | Picker | 4 秒 |
| **后台全库索引** | Toggle | **开**（依赖总开关；见 §9.1.1） |
| 在 Feed 显示待确认人员 | Toggle | **关** |
| AI 自动生成昵称 | Toggle | 开 |
| AI 自动生成简介 | Toggle | 开 |
| 人员管理 | NavigationLink | — |
| 重建人脸索引 | Button + 确认 Alert | — |
| 删除全部人脸数据 | Destructive + 确认 | — |

### 9.6 人员管理页

**列表行：** 代表头像 · 名称（+ `[ai]` Badge）· 副标题「12 条视频 · 3 待确认」

**详情页：**

| 区块 | 内容 |
|------|------|
| 头部 | 大头像 · 名称 · 简介 `[ai]` · 编辑 |
| **性格** | 原型标签 + 性格摘要 + 3 特质 Chip；`[ai]` Badge；规则生成（`PersonPersonalityPolicy`）；可编辑 |
| 脸图网格 | 该 Person **已保留** 的正方形头像图（**最多 9 张**）；长按多选 |
| 操作 | 确认所选 · 删除 · 移出 · 合并到… |
| 底部 | 查看 TA 的视频（Phase 2） |

### 9.7 人员 ID 与多脸特征（质心）

**结论：** 用 **多张照片（FaceRecord）聚合成一个 Person** 在技术上 **可行**，对跨视频认人 **有必要**；但产品与技术上应称为 **「人员 ID + 特征质心」**，**不是** Apple **Face ID**。

#### 9.7.1 三个概念（勿混淆）

| 概念 | 是什么 | 用户是否感知 | 会否变化 |
|------|--------|--------------|----------|
| **`Person.id`** | 人员档案 UUID，代表「这个人」 | 间接（列表、Feed 头像归属） | **不变**（合并两人时废弃其一） |
| **`FaceRecord`** | 一次检测命中；含 **人脸框** + **正方形头像文件** + embedding | 人员详情「脸图网格」**最多 9 张/人** | 按清晰度 **选举保留**，满额淘汰最差 |
| **`centroidEmbedding`** | 由多张脸 embedding 算出的 **匹配用代表向量** | **不展示** | 随确认 / 删脸 / 移出 **重算** |

```text
  FaceRecord（脸₁）──┐
  FaceRecord（脸₂）──┼──► Person.id（人员档案）
  FaceRecord（脸₃）──┘         │
                               └── centroidEmbedding（质心，仅用于「新脸认人」）
```

- **UI 头像** 来自 `avatarFaceID`（9 张保留图里 **最清晰** 的一张），**不是**人脸框小图，**不是**质心可视化。
- **文案** 使用「人员库 / 人员 ID」，禁用「Face ID 库」「面容 ID 录入」。

#### 9.7.2 为什么需要多脸聚合成一个 Person？

| 若每人只留 1 张脸 | 多脸 + 质心 |
|-------------------|-------------|
| 侧脸、暗光、模糊易 **同一人拆成两人** | 多角度 embedding 平均后 **更稳** |
| 一次误检难以纠正 | 设置里删单张脸 → **重算质心** 即可 |
| 与「脸图网格确认/删除」产品设计矛盾 | **一致**：网格是证据，质心是索引 |

单脸方案仅适合技术 Demo；**MVP 即应采用「全量 FaceRecord + Person 质心」**。

#### 9.7.3 匹配流程（产品视角）

```mermaid
flowchart LR
    New[新检测到一张脸] --> E[生成 embedding]
    E --> C{与各 Person 质心比距离}
    C -->|最近且 ≤ 高阈值| P[归入该 Person · proposed]
    C -->|否则| N[新建 Person + 首张脸作初始质心]
    P --> U[用户确认后 · 质心纳入该脸重算]
```

- **认人比的是** `centroidEmbedding`，不是用户看到的头像像素。
- **新建 Person** 时：第一张脸的 embedding **即** 初始质心（无需等多张）。
- **合并两人**：保留目标 `Person.id`，源 Person 下全部 FaceRecord 改 `personID`，再 **整体重算质心**，删除源 Person。

#### 9.7.4 质心何时更新？

| 事件 | 是否重算 | 参与重算的脸 |
|------|----------|--------------|
| 新脸高置信归入（proposed） | 可选 / Phase 2 | 建议 **仅 confirmed** 参与，避免误检污染 |
| 用户 **确认** 脸归属 | ✅ 必须 | **confirmed** |
| 用户 **删除** 或 **移出** 脸 | ✅ 必须 | 剩余 confirmed；若无则回退 proposed 或首张 |
| 用户 **合并** 两个 Person | ✅ 必须 | 合并后全部 confirmed（或按规则） |
| 用户 **拆分** Person | ✅ 必须 | 两边分别重算 |

!!! note "MVP 建议"
    质心 **仅由 `confirmed` 的 FaceRecord 计算**。`proposed` 脸挂在 Person 下展示于管理页，但不进入质心，直到用户点「确认」。

#### 9.7.5 算法选项（开发）

| 方案 | 说明 | 阶段 |
|------|------|------|
| **Centroid（默认）** | 对 N 个 embedding 归一化后求平均，再归一化 | MVP |
| **Gallery（多原型）** | 保留 quality Top-K  embedding，新脸与 K 个比 **最小距离** | Phase 2 可选（侧脸多、误分仍高时） |

Centroid 实现简单、Person 表只需存一个向量；Gallery 更准但匹配稍慢。人员规模在千级 FaceRecord 内，Centroid 足够。

#### 9.7.6 验收标准（补充）

- [ ] 同一 Person 详情页可看到 **≥2 张** FaceRecord（来自不同视频）时，新视频仍倾向于归入同一人
- [ ] 用户移出某张脸后，下一张新脸匹配结果 **与移出前可不同**（质心已变）
- [ ] 合并两个 Person 后，Feed 头像与视频关联 **无重复 Person 行**
- [ ] 设置与文案中 **不出现 Face ID** 字样

详细公式与伪代码见 [附录 A.2](#附录-a2--person-质心与-facerecord)；头像裁剪见 [§9.8](#98-人物头像图正方形原图画质) 与 [附录 A.3](#附录-a3--正方形头像图裁剪与九张选举)。

### 9.8 人物头像图（正方形 · 原图画质）

**原则：** 存储与展示用的「人物头像」**不是** Vision 人脸框的 tight crop，而是以 **人脸为中心外扩的正方形区域**，尽量保留 **原视频帧分辨率与画质**；同一人多次出现时 **按清晰度选举，最多保留 9 张**。

#### 9.8.1 裁剪规格

| 项 | 规格 |
|----|------|
| 形状 | **正方形**（1∶1） |
| 中心 | 人脸检测框 **几何中心** |
| 边长 | 以人脸框为基准 **外扩**，见 [附录 A.3](#附录-a3--正方形头像图裁剪与九张选举) |
| 画质 | 从 **原始抽帧** 裁剪，**不** 先缩到 128×128；JPEG quality **≥ 0.92** 或 PNG（实现可选） |
| 上限 | 单边最大 **2048px**（4K 源帧等比限制，防单文件过大） |
| 边界 | 正方形的部分超出画面时 **贴边/clamp**，保持最大可用正方形 |

**禁止：** 仅保存「刚好包住下巴额头」的人脸小框作为 Feed / 管理页头像。

```text
原帧 ┌──────────────────┐
     │    ┌─正方形──┐    │  ← 以脸为中心，含头发/肩/部分背景
     │    │  (脸)   │    │
     │    └─────────┘    │
     └──────────────────┘
```

#### 9.8.2 清晰度选举 · 每人最多 9 张

同一人（同一 `Person`）在多条视频、多次采样中会产生多张候选。**持久化 portrait 时：**

```mermaid
flowchart TD
    New[新候选正方形头像] --> Q[计算清晰度分 qualityScore]
    Q --> C{该 Person 已有几张?}
    C -->|< 9| Keep[入库 FaceRecord + 写文件]
    C -->|= 9| Cmp{qualityScore > 当前最差?}
    Cmp -->|是| Repl[淘汰最差一张 · 写入新图]
    Cmp -->|否| Drop[丢弃 portrait · 可选仍更新出镜统计]
    Keep --> Av[刷新 avatarFaceID = 最高分]
    Repl --> Av
```

**清晰度分 `qualityScore`（MVP）：**

```text
qualityScore = faceCaptureQuality × 可选锐度因子（Laplacian variance）
```

| 规则 | 值 |
|------|-----|
| 每人 portrait 上限 | **9** |
| 选举范围 | 该 Person 下全部候选（含 proposed；用户删除后名额释放） |
| Feed 圆头像 | 9 张里 **qualityScore 最高** → `avatarFaceID` |
| 用户手动「设为代表头像」 | 覆盖自动选举，且 **锁定** 不被自动淘汰（Phase 2） |

**与检测频率的关系：** 播放仍可每 N 秒检测；**写入磁盘 portrait** 受 9 张配额与清晰度门槛约束，避免同一人刷屏占空间。

#### 9.8.3 展示差异

| 场景 | 用图 |
|------|------|
| Feed 右侧圆形头像 | 正方形图 **aspectFill** 裁圆 |
| 人员列表行 | 同上，小圆 |
| 人员详情脸图网格 | 正方形缩略图 **最多 9 格**（可 Phase 2 点进全尺寸） |
| embedding 计算 | 仍基于 **人脸框区域** 对齐 crop（与展示正方形 **分离**） |

!!! note "两套 crop"
    - **展示用** `portraitSquarePath`：大正方形、原图画质、最多 9 张/人  
    - **识别用** embedding 输入：小人脸对齐 crop，不必与展示图同一文件  

#### 9.8.4 验收标准

- [ ] 头像图肉眼可见 **肩部/发型上下文**，非「只有五官的小方块」
- [ ] 同一 Person 在库中 portrait 文件数 ≤ 9
- [ ] 新增更清晰样本后，**替换** 而非堆叠第 10 张
- [ ] `avatarFaceID` 对应图片为当前保留集中 **qualityScore 最高**（除非用户锁定）
- [ ] 正方形图短边 ≥ 人脸框短边 × **2.0**（默认外扩系数，见附录 A.3）

---

## 10. 隐私与信任

| 要求 | 实现 |
|------|------|
| 透明 | 首次开启 Sheet + 设置内固定说明 |
| 最小化 | 每人最多 9 张 portrait；2048px 上限；只索引已开启来源 |
| 可控 | 总开关、删数据、关 AI 仅保留检测 |
| 本地 | 无网络上传；文档与 App Store 描述一致 |
| 合规 | 中国区上线前法务审阅生物识别相关表述 |

!!! warning "与 Face ID 区分"
    文案与 UI 中避免使用「Face ID 录入」「面容 ID 库」等表述，应使用 **「人员库」「本地人脸识别」** 等，防止用户误解为系统级身份验证。

---

## 11. 发布计划

### Phase 1 · MVP（P0）— 「能认、能管、能看」

**目标：** 验证 playable 价值；**播放采样 + 后台全库索引（默认开）** 双通道建库。

| 交付 | 优先级 |
|------|--------|
| 播放采样 + 质量过滤 + embedding | P0 |
| **`BackgroundFaceIndexer` + 设置开关（默认开）** | P0 |
| Person 合并（proposed）+ 每人 **≤9** 张 portrait 选举 | P0 |
| Person 质心（多脸聚合成一人，见 §9.7） | P0 |
| **正方形头像图 + 每人最多 9 张选举**（§9.8） | P0 |
| 规则占位名（禁序号） | P0 |
| Feed 右侧头像（仅 confirmed） | P0 |
| 设置：总开关 / 间隔 / **后台索引** / 人员管理 | P0 |

**不含：** AI 昵称、按人筛 Feed、点头像 seek、`BGProcessingTask`（Phase 2）。

### Phase 2 · 完整体验（P1）

| 交付 | 优先级 |
|------|--------|
| `BGProcessingTask` 加速后台补扫 | P1 |
| 索引进度 UI | P1 |
| 合并 / 拆分 / 待确认 inbox | P1 |
| 规则昵称 + 简介 + JSON 模板弹幕 | P1 |
| 按人员刷 Feed · 点头像 seek | P1 |
| FamilyRole 快捷标签（爸爸/妈妈/儿子） | P2 |

### Phase 2.5 · 人体 / 背影（P2）

| 交付 | 优先级 |
|------|--------|
| `VNDetectHumanRectanglesRequest` 兜底（§9.1.2） | P2 |
| `FaceRecord.appearanceKind`（face / body） | P2 |
| 管理页「面部 / 人体」区分与角标 | P2 |
| 同视频脸↔背影时间邻近关联（可选） | P2 |
| 与 [视觉索引扩展](visual-library-extension.md) 级联联调 | P2 |

### Phase 3 · 增强（P2）

- 与 `PlayHistoryStore` 联动优先索引常看视频
- 更高质量 portrait crop 提升规则昵称语境（可选 Vision Classify）
- 本地通知：「有 3 张脸待确认」（可选）

---

## 12. 风险与对策

| 风险 | 影响 | 对策 | 负责人 |
|------|------|------|--------|
| 误把背影当空镜 / 进主体库 | 索引混乱 | §9.1.2 人体检测；跨库级联优先人员 | iOS |
| 人体误合并 / 误拆分 | 信任 | 严阈值；proposed；merge UI | PM + 算法 |
| 误合并家人 | 信任崩溃 | proposed 默认；保守阈值；拆分 UI | PM + 算法 |
| 播放性能 | P0 事故 | 后台队列；降采样；可关采样 | iOS |
| 磁盘膨胀 | 原图画质 × 9 张/人 | 2048px 上限；JPEG 0.92；满 9 淘汰最差；删数据 |
| AI 文案不合适 | 体验 / 合规 | `[ai]` 标注；用户覆盖；Prompt 约束 | PM |
| 功能「看不懂」 | 低采用 | 首次 Sheet；Feed 渐进展示 | 设计 |

---

## 13. 待决事项（Decision Log）

| # | 问题 | 建议 | 状态 |
|---|------|------|------|
| D1 | 高置信是否自动 `confirmed`？ | **否**，MVP 一律 proposed | 建议采纳 |
| D2 | proposed 是否在 Feed 展示？ | **否**，默认关；设置可开 | 建议采纳 |
| D3 | MVP 是否含后台全库索引？ | **是**；设置开关 **默认开** | **已采纳** |
| D4 | `[ai]` 用 Badge 还是后缀？ | **独立 Badge**（secondary 色） | 建议采纳 |
| D5 | embedding 阈值 | 真机标定后写入附录 C | 待开发 |
| D6 | 质心是否含 proposed 脸？ | **否**，MVP 仅 confirmed 参与重算 | 建议采纳 |
| D7 | Phase 2 是否上 Gallery 多原型？ | 视 Centroid 误分率再定 | 待定 |
| D8 | 正方形外扩系数默认 | **2.5 × max(faceW, faceH)**，clamp 到帧内 | 建议采纳 |
| D9 | 人体 `body` 确认后是否进质心？ | **建议否**（MVP 与脸分开；仅 confirmed **face** 进质心）；或 **是** 但权重低于 face | 待定 |
| D10 | 人体检测子开关默认 | **关**（保守，省算力）或 **开**（少漏检） | 待定 |
| D11 | 用户锁定代表头像是否 Phase 1 | **Phase 2** | 建议采纳 |
| D12 | Phase 2 默认 AI 路径 | **规则昵称 + JSON 模板弹幕** | **已采纳** |

---

## 附录 E · 研发计划

实施排期、WBS、验收清单见 **[人员库 · 研发计划 v1.0](person-library-dev-plan.md)**。

---

## 附录 A · 数据模型

<details>
<summary>FaceRecord / Person / 枚举（开发参考）</summary>

```swift
enum AppearanceKind: String, Codable {
    case face   // VNDetectFaceRectangles
    case body   // VNDetectHumanRectangles · Phase 2.5 §9.1.2
}

struct FaceRecord: Identifiable, Codable {
    let id: UUID
    let mediaItemID: String
    let timestamp: TimeInterval
    let faceBoundingBox: NormalizedRect   // 脸框或人体框，Vision 归一化坐标
    let portraitSquarePath: String
    let portraitPixelSize: Int
    let embedding: Data
    let qualityScore: Float
    var appearanceKind: AppearanceKind   // 默认 .face；Phase 2.5 起支持 .body
    var personID: UUID?
    var confirmationStatus: FaceConfirmationStatus
    var isAvatarLocked: Bool
    let createdAt: Date
}

enum PersonPortraitPolicy {
    static let maxPortraitsPerPerson = 9
    static let maxPortraitEdgePixels = 2048
    static let jpegQuality: CGFloat = 0.92
    static let squareExpansionFactor: CGFloat = 2.5
}

enum FaceConfirmationStatus: String, Codable {
    case unassigned, proposed, confirmed
}

struct Person: Identifiable, Codable {
    let id: UUID
    var displayName: String?
    var relationship: FamilyRole?
    var avatarFaceID: UUID?
    var centroidEmbedding: Data
    var aiProfile: PersonAIProfile?
    var createdAt: Date
    var updatedAt: Date
}

struct PersonAIProfile: Codable {
    var suggestedName: String?
    var suggestedBio: String?
    var personalityArchetype: String?   // 性格原型，如「热闹型」
    var personalityTraits: [String]?    // 3 个短特质
    var voiceStyle: String?           // prompt 用说话风格
    var catchphrases: [String]?        // 口癖
    var personalitySummary: String?     // ≤30 字性格摘要
    var generatedAt: Date
    var modelRevision: String?
}
```

展示名逻辑：`displayName` → `aiProfile.suggestedName` → `PlaceholderNameGenerator` → `新朋友`。

</details>

---

## 附录 A.2 · Person 质心与 FaceRecord

<details>
<summary>质心计算、匹配与更新（开发参考）</summary>

### 术语对照

| 文档用语 | 代码字段 | 说明 |
|----------|----------|------|
| 人员 ID | `Person.id` | UUID，稳定标识一个「人」 |
| 单张脸 | `FaceRecord` | 不可省略的原始观测 |
| 特征质心 | `Person.centroidEmbedding` | 匹配索引，非 Apple Face ID |
| 展示头像 | `Person.avatarFaceID` | 9 张保留 portrait 中最清晰者 |
| 展示文件 | `FaceRecord.portraitSquarePath` | 正方形、原图画质，非 tight 人脸框 |

### Centroid 计算

对 Person 下参与计算的 FaceRecord 集合 \(F\)（建议 MVP 仅 `confirmationStatus == .confirmed`）：

```text
1. 对每个 embedding vᵢ ∈ F，先 L2 归一化：vᵢ ← vᵢ / ‖vᵢ‖
2. 质心 c ← (1/|F|) Σ vᵢ
3. 再次归一化：c ← c / ‖c‖
4. 写入 Person.centroidEmbedding
```

**单脸 Person：** \(|F| = 1\) 时，质心等于该 embedding（归一化后）。

**空 confirmed、仅有 proposed：** MVP 可用 **quality 最高的一条 proposed** 作临时质心，或在首次 confirmed 前 **不做跨视频自动合并**（产品更保守）。

### 新脸匹配

```text
输入：新脸 embedding v
对每个 Person 计算 d(p) = 1 - dot(v, centroid_p)   // 余弦距离示例
取 argmin d(p)
  若 d(p) ≤ T_high  → 归入 Person p，status = proposed
  否则              → 新建 Person，centroid = normalize(v)
```

阈值 `T_high` 见 [附录 C](#附录-c--算法与系统能力)，需真机标定。

### Gallery 扩展（Phase 2 可选）

不存单一 `centroid`，另存 `referenceFaceIDs: [UUID]`（Top-K quality）：

```text
d(p) = min over k in references(p) of distance(v, embedding_k)
```

准确率在侧脸、光照差异大时通常优于 Centroid，成本是匹配 O(人数 × K)。

### 更新伪代码

```swift
func recomputeCentroid(personID: UUID) {
    let faces = faceStore.confirmedRecords(for: personID)
    guard let first = faces.first else {
        personStore.clearCentroid(personID)
        return
    }
    if faces.count == 1 {
        personStore.setCentroid(personID, normalize(first.embedding))
        return
    }
    let sum = faces.map(\.embedding).reduce(normalize(first.embedding), +)
    personStore.setCentroid(personID, normalize(sum))
}

func onFaceConfirmed(_ recordID: UUID) {
    faceStore.setStatus(recordID, .confirmed)
    if let pid = faceStore.personID(for: recordID) {
        recomputeCentroid(personID: pid)
        personStore.updateAvatarIfNeeded(personID: pid) // 9 张内 qualityScore 最高
    }
}

func mergePersons(source: UUID, into target: UUID) {
    faceStore.reassignAllRecords(from: source, to: target)
    personStore.delete(source)
    recomputeCentroid(personID: target)
}
```

### 与「保存所有人脸」的关系

| 问题 | 答案 |
|------|------|
| 算质心后还存 FaceRecord 吗？ | **最多 9 条**带 portrait 的 FaceRecord；embedding 可随淘汰删除 |
| portrait 文件存在哪？ | `Caches/person-portraits/{personID}/{id}.jpg` |
| 重建索引会清空质心吗？ | 「重建人脸索引」 wipe 后 **全部重算**；Person 用户命名可配置是否保留 |

### 性能粗估

- 人员 **P** ≈ 50、每人 confirmed 脸 **≤30** → 质心重算毫秒级
- 新脸匹配：暴力扫 P 个质心，P < 500 可接受；更大再考虑索引

</details>

---

## 附录 A.3 · 正方形头像图裁剪与九张选举

<details>
<summary>外扩算法、原图导出、淘汰逻辑（开发参考）</summary>

### 正方形区域计算

输入：抽帧图像 `W×H`，人脸框 `face`（像素坐标，Vision 转换后）

```text
1. cx, cy ← face 中心
2. side ← expansionFactor × max(face.width, face.height)   // 默认 expansionFactor = 2.5
3. side ← max(side, minSide)                                // 可选 minSide，避免脸过小
4. 以 (cx, cy) 为中心构造正方形 [cx - side/2, cy - side/2, side, side]
5. 与 [0, 0, W, H] 求交；若被裁切导致非正方形：
      向帧内可移动方向平移中心，仍保持 side；实在不行则 side ← min(W, H) 贴边取最大内接正方形
6. 从 **原始 CVPixelBuffer / CGImage** 按该区域裁剪（勿先整帧缩小）
7. 若 max(side, side) > 2048：等比缩放到 2048（仅此步缩放，且 long edge = 2048）
8. 写入 JPEG quality 0.92 → portraitSquarePath
```

**默认 `expansionFactor = 2.5`：** 使人脸约占正方形面积约 **15～25%**，含头发、肩、部分环境，符合「头像」而非「证件照特写」。

### embedding 用 crop（与 portrait 分离）

```text
1. 在人脸框基础上做 landmarks 对齐（若有）
2. 缩放到模型输入（如 112×112）→ Core ML
3. 不写入磁盘，或仅 Debug 缓存
```

### 九张选举 `PersonPortraitArchive`

```swift
func considerPortrait(
    candidate: FaceRecord,
    for personID: UUID
) throws {
    var records = faceStore.portraitRecords(for: personID) // 已有 portrait 的 FaceRecord，≤9
    if records.count < PersonPortraitPolicy.maxPortraitsPerPerson {
        try savePortraitFile(candidate)
        records.append(candidate)
    } else if let worst = records.min(by: { $0.qualityScore < $1.qualityScore }),
              !worst.isAvatarLocked,
              candidate.qualityScore > worst.qualityScore {
        try deletePortraitFile(worst)
        faceStore.deleteRecord(worst.id)
        try savePortraitFile(candidate)
    } else {
        return // 不够清晰，不占用 portrait 槽位
    }
    recomputeCentroid(personID: personID)
    personStore.updateAvatarFaceID(personID: personID)
}
```

**`qualityScore`：** `faceCaptureQuality * sharpnessNormalized`（锐度可选 Laplacian variance 归一化到 0…1）。

**淘汰：** 删除 portrait 文件 + 对应 `FaceRecord` 行；若该脸曾参与质心且为 `confirmed`，触发 `recomputeCentroid`。

**出镜统计：** `PersonMediaAppearance` 仍可按视频计数，**不必**为每次检测都保留 portrait。

### 存储粗估

| 假设 | 单张 | 50 人 × 9 张 |
|------|------|----------------|
| 1080p 源，正方形 ~900px，JPEG 0.92 | ~200–400 KB | ~90–180 MB |
| 4K 源，cap 2048px | ~800 KB–1.5 MB | 需监控；依赖 9 张上限 |

</details>

---

## 附录 B · 技术架构

<details>
<summary>模块与播放栈约束</summary>

```mermaid
flowchart TB
    Coordinator[FeedPlaybackCoordinator] --> Sampling[FaceSamplingCoordinator]
    Sampling --> Detect[FaceDetectionService]
    Detect --> Embed[FaceEmbeddingService]
    Embed --> Merge[PersonMergeService]
    Merge --> Stores[PersonStore + FaceIndexStore]
    Catalog[ContentCatalog] --> BG[BackgroundFaceIndexer]
    BG --> Detect
    FeedVC[FeedViewController] --> AvatarUI[PersonAvatarStackView]
```

**硬约束：**

- Feed 不直接操作 `PlayerPool`
- Vision / Core ML 在 utility / background QoS 执行
- 索引失败不影响播放与滑动

| 模块 | 建议路径 |
|------|----------|
| `FaceSamplingCoordinator` | `Media/` |
| `PersonMergeService` | `Domain/` | 相似度匹配 + 质心更新 |
| `PersonCentroidService` | `Domain/` | 质心重算（confirmed 脸集合） |
| `PersonPortraitCropService` | `Media/` | 正方形 portrait 裁剪 + 2048 上限 |
| `PersonPortraitArchive` | `Domain/` | 9 张选举、淘汰、avatar 更新 |
| `PersonStore` / `FaceIndexStore` | `Data/` |
| `PersonAvatarStackView` | `Features/Feed/` |
| `PersonManagementView` | `Features/Settings/` |
| `PlaceholderNameGenerator` | `Domain/` |
| `PersonAISuggestionService` | `Domain/`（Backend：Rule） |
| `PersonDanmakuService` | `Domain/`（模板 Backend · `PersonDanmakuTemplates.json`） |

</details>

---

## 附录 C · 算法与系统能力

<details>
<summary>阈值、索引参数、Apple API 边界</summary>

### 索引参数

| 参数 | 默认值 |
|------|--------|
| `face_sampling_interval_seconds` | 4 |
| `face_background_indexing_enabled` | **true** |
| `face_capture_quality_min` | 0.35 |
| `min_face_width_ratio` | 0.06 |
| `max_portraits_per_person` | **9** |
| `portrait_max_edge_pixels` | **2048** |
| `portrait_jpeg_quality` | **0.92** |
| `portrait_square_expansion_factor` | **2.5** |

### 相似度（待真机标定）

| 档位 | 距离阈值（示例） | 行为 |
|------|------------------|------|
| 高 | ≥ 0.75 | 合并 → proposed |
| 中 | 0.55～0.75 | 不合并 |
| 低 | < 0.55 | 新建 Person |

### 质心策略（见 §9.7 / 附录 A.2）

| 规则 | MVP 默认 |
|------|----------|
| 参与质心计算的脸 | 仅 `confirmed` |
| 新建 Person 初始质心 | 首张脸的 embedding（归一化） |
| 匹配距离 | 新脸 vs 各 Person `centroidEmbedding` |

### Apple API

| 能力 | 可用 | 阶段 |
|------|------|------|
| `VNDetectFaceRectanglesRequest` | ✅ | MVP |
| `VNDetectHumanRectanglesRequest`（Revision 2，全身） | ✅ | Phase 2.5 · §9.1.2 |
| `VNGenerateImageFeaturePrintRequest` | ✅ | MVP（脸/体 crop） |
| `VNClassifyImageRequest` | ✅ | 可选场景标签，辅助规则占位名；[主体库 Classify fallback](visual-library-extension.md#723-命名vnclassifyimage-fallback) |
| Core ML 人脸 embedding | ✅（当前 FeaturePrint 替代） | — |
| Photos 人物 API / Visual Look Up | ❌ 第三方不可用 | — |
| Face ID | ❌ | — |

### 检测能力对照（易混淆）

| 场景 | 应用 API | 入库 |
|------|----------|------|
| 正脸 / 侧脸 | FaceRectangles | 人员 · `face` |
| 背影 / 无脸人体 | HumanRectangles | 人员 · `body` |
| 猫 / 狗 | RecognizeAnimals | [宠物库](visual-library-extension.md) |
| 无人无宠 · 显著区域 | Saliency + FeaturePrint | [主体实验库](visual-library-extension.md) |
| 无人无宠 · 命名 | FM 自主描述 → Classify fallback | 主体库（仅展示，不参与聚类） |

</details>

---

## 附录 D · 相关文档

- [功能说明 — 规划中功能](features.md)
- [架构设计](architecture.md)
- [开发指南 — 路线图](development.md#roadmap)
- [视觉索引扩展 · 宠物与主体（实验）](visual-library-extension.md)
