# 视觉索引扩展 · 宠物库与画面主体（实验）

!!! info "文档状态"
    **PRD 草案 v0.2** · 待评审 · 尚未开发  
    受众：产品 / 设计 / iOS 开发 · 最后更新：2026-06

| 字段 | 内容 |
|------|------|
| 功能代号 | Visual Library Extension（Pet + Subject） |
| 依赖版本 | LocalDouyin ≥ 0.4（人员库 P1 已落地） |
| 平台 | iOS 17+（宠物检测）；主体库 iOS 16+（Saliency + FeaturePrint）；**FM 自主描述需 iOS 26+ & Apple Intelligence** |
| 关联文档 | [人员库 · 产品方案](person-library.md) · [人员库 · 研发计划](person-library-dev-plan.md) · [架构设计](architecture.md) |

---

## 1. 摘要

在现有 **人员库** 之外，新增两套 **完全独立** 的本地视觉索引能力：

| 库 | 检测对象 | 开关 | 定位 |
|----|----------|------|------|
| **宠物库** | 猫、狗 | 独立 Toggle，默认关 | 跨视频聚合「常出现的宠物」，准确度中等，依赖人工合并/拆分 |
| **画面主体库（实验）** | 无人脸且无宠物时的显著画面区域 | 独立 Toggle，默认关 | 试探性聚类（天空、树木、建筑等），方便「试着找相似画面」 |

**一句话价值：** 人员、宠物、画面主体 **分库分开关**；同一采样帧 **级联 fallback**，避免一条检测进多个库；聚类算法与人员库同构，**人工确认** 仍是信任基础。

**核心约束：**

- 与人员库 **分开存储**（独立 SQLite 与 portrait 目录）
- 全部本机处理，不影响播放流畅度
- 主体库明确标注 **实验**，不追求识别准确度

---

## 2. 背景与动机

### 2.1 人员库的边界

人员库已具备：播放采样、后台索引、FeaturePrint 聚类、待确认 inbox、Feed 头像与按人筛选。其检测链路 **当前仅支持人类人脸**（`VNDetectFaceRectanglesRequest`），无法覆盖：

- **背影、侧影、帽檐遮脸** 等「人在但脸不可见」片段（见 [人员库 §9.1.2](person-library.md#912-人体背影兜底phase-2--p2)）
- 家庭视频里的猫狗（见 [视觉索引扩展](visual-library-extension.md)）
- 无人无宠的风景、建筑、固定机位空镜

### 2.2 用户诉求（来自产品讨论）

| 诉求 | 对应能力 |
|------|----------|
| 宠物与人 **分开存、分开开** | 宠物库独立 DB + Toggle |
| 两只狗能否区分 | FeaturePrint 聚类 + 人工 merge/split |
| 无人无宠时仍想「按画面找」 | 主体库 fallback |
| 天空、树、房子都行，效果差也可接受 | 实验库 + 低预期文案 |

### 2.3 设计定位

```text
不是：宠物品种百科、物体检测 SaaS、以图搜图云服务
而是：私人本地视频的「第二、第三索引维度」+ 探索型整理工具
```

---

## 3. 产品原则

| 原则 | 含义 | 在本功能中的体现 |
|------|------|------------------|
| **Isolation（隔离）** | 人与宠与主体互不混库 | 三个 DB 文件；匹配只在同库内进行 |
| **Independent Control（独立控制）** | 各库单独开关 | 三个 Toggle；关宠物不影响人员 |
| **Cascade（级联）** | 一帧一条主路径 | 人员（脸→人体）→ 宠物 → 主体实验库 |
| **Human in the Loop（人工裁定）** | 算法提议，用户确认 | 三库均保留 proposed / confirmed、merge、split |
| **Honest Expectations（诚实预期）** | 实验功能不 oversell | 主体库默认关；设置页与 footer 标明「实验」 |
| **Performance First（播放第一）** | 仍共享一次抽帧 | 主体检测仅在 fallback 时运行 |

---

## 4. 三层索引总览

```mermaid
flowchart TB
    subgraph prefs [VisualLibraryPreferences]
        P[人员库开关]
        Pet[宠物库开关]
        S[主体库开关]
    end

    subgraph frame [单帧处理 共享 CGImage]
        FE[抽帧]
        C1{人员开 且 有人脸?}
        C1b{人员开 且 有人体?}
        C2{宠物开 且 有猫狗?}
        C3{主体开?}
    end

    subgraph stores [独立存储]
        PL[(person_library.sqlite)]
        PetL[(pet_library.sqlite)]
        SL[(subject_library.sqlite)]
    end

    P --> C1
    Pet --> C2
    S --> C3
    FE --> C1
    C1 -->|是| PL
    C1 -->|否| C1b
    C1b -->|是| PL
    C1b -->|否| C2
    C2 -->|是| PetL
    C2 -->|否| C3
    C3 -->|是| SL
```

### 4.1 级联规则（Normative）

对 **每一次播放采样或后台索引抽帧**：

1. 若 **人员库开启** 且检测到 ≥1 张人脸 → 所有人脸 ingest 至 **人员库**（`appearanceKind = face`），**本帧结束**。
2. 否则，若 **人员库开启** 且 **人体检测**（§4.2）命中 ≥1 个人体框 → 所有人体 ingest 至 **人员库**（`appearanceKind = body`），**本帧结束**。
3. 否则，若 **宠物库开启** 且检测到 ≥1 个猫/狗 → 所有动物 ingest 至 **宠物库**，**本帧结束**。
4. 否则，若 **主体库（实验）开启** → 运行显著性 / 整图 + **FM 或 Classify 命名**（见 §7.2、§7.3），ingest 至 **主体库**（每帧最多 1 条候选）。
5. 否则 → 跳过。

!!! note "背影属于人员，不属于主体库"
    **不露脸的人、背影、侧身** 应通过人员库的 **人体检测** 进入 `person_library.sqlite`，**不应**落入主体实验库。主体库仅处理 **既无人脸、也无人体、也无宠物** 的画面。

!!! note "同框不双 ingest（MVP）"
    人狗同框时，MVP **只索引人脸**，本帧宠物被跳过。Phase 2 可选「并行双 ingest」，但 Feed 与管理 UX 复杂度显著上升。

### 4.2 人员库内：人脸 → 人体（与主体库无关）

人体/背影兜底属于 **[人员库 Phase 2 · §9.1.2](person-library.md#912-人体背影兜底phase-2--p2)**，**不**占用宠物库或主体库存储：

| 检测顺序（人员库内部） | API | 说明 |
|------------------------|-----|------|
| 1. 人脸 | `VNDetectFaceRectanglesRequest` | 现有逻辑；聚类准确度最高 |
| 2. 人体 | `VNDetectHumanRectanglesRequest`（Revision 2，`upperBodyOnly = false`） | 仅当本帧 **无人脸** 时运行；含背影、侧身 |

**跨库原则：** 只要人员库判定「帧内有人」（脸或体），**主体库不得 ingest 本帧**。

---

## 5. 用户场景

| # | 当… | 我想… | 以便… |
|---|-----|-------|-------|
| S1 | 本地视频里常出现家里的狗 | 按「旺财」筛视频 | 快速回顾宠物片段 |
| S2 | 两只柯基被合成一个 | 在宠物管理里拆分 | 信任宠物库 |
| S3 | 旅行 vlog 大量空镜 | 把相似天空/海景聚在一起 | 按「画面气质」浏览 |
| S4 | 主体聚类名称不准 | 手动改名为「老家院子那棵树」 | 自己认得即可 |
| S5 | 只想用人脸、不要实验功能 | 只开人员库 | 其他库零开销 |
| S6 | 视频里只有背影 | 仍归入某「人员」而非「天空/树」 | 人员库人体兜底（§4.2） |

---

## 6. 设置与入口

### 6.1 设置页结构（建议）

在现有 **「人员库」** Section 之下，新增两个 **平级 Section**（非嵌套在人员库 Toggle 内）：

```text
▸ 人员库
  [ ] 启用人脸识别
  …（现有项不变）

▸ 宠物库
  [ ] 启用宠物识别                    ← 默认关
  [ 宠物管理 ]
  Footer: 仅识别猫和狗，与人员分开存储。准确度有限，请在管理中合并或拆分。

▸ 画面主体（实验）
  [ ] 启用画面主体索引                ← 默认关
  [ 主体管理 ]
  Footer: 仅在当前帧未识别到人脸、人体和宠物时生效。由 AI 或系统分类辅助命名；结果可能不准确，用于探索相似画面。
```

### 6.2 共享配置 vs 独立配置

| 配置项 | 策略 |
|--------|------|
| 播放采样间隔（2～10 秒） | **三库共享** |
| 后台全库索引 | **共享 Toggle**；内部按各库 enabled 分别写 `index_state` |
| Feed 显示待确认 | **仅人员库**（MVP）；宠物/主体不进 Feed 头像栏 |
| AI 昵称 / 简介 | **仅人员库** |
| 删除全部数据 | **各库独立按钮** |

### 6.3 管理页

| 库 | 入口 | 能力（与人员库对齐） |
|----|------|----------------------|
| 宠物库 | 设置 → 宠物管理 | 列表、待确认、确认、拆分、合并、改名、删脸图 |
| 主体库 | 设置 → 主体管理 | 同上；默认 **全部 proposed**；强调实验 |

### 6.4 Feed 与筛选（分阶段）

| 阶段 | 人员 | 宠物 | 主体（实验） |
|------|------|------|--------------|
| MVP | 右侧头像栏 + 按人筛选 | **无 Feed UI** | **无 Feed UI** |
| Phase 2 | 不变 | 管理页 →「只看这些视频」 | 管理页 →「只看这些视频」 |
| Phase 3（可选） | 不变 | Feed 小入口（爪印） | 仍建议不进主 Feed |

---

## 7. 检测与聚类方案

### 7.1 宠物库

| 环节 | 技术选型 | 说明 |
|------|----------|------|
| 检测 | `VNRecognizeAnimalsRequest` | iOS 17+；输出 `VNAnimalObservation` |
| 种类 | `animalKind` | cat / dog |
| Crop | 以动物框为中心 **正方形外扩** | 复用人员库裁剪逻辑，抽成共享 `SquareCropService` |
| Embedding | `VNGenerateImageFeaturePrintRequest` | 与人员库相同 |
| 质量分 | 框占比 + Laplacian 锐度 + 检测置信度 | 无 `faceCaptureQuality` |
| 聚类 | 质心 + 余弦距离 | **独立** `PetMergeService` |
| 匹配阈值 | 建议 **0.28**（比人员 0.35 更严） | 宁可多分，靠人工合并 |
| 占位名 | 稳定 hash 昵称 | 如「毛茸茸的小伙伴」词表，禁用序号名 |

**两只狗能否分开：**

| 情况 | 自动聚类 |
|------|----------|
| 品种 / 毛色 / 体型差异大 | 较易分成两个 `Pet` |
| 同品种、相近毛色 | **易误合并** → 必须人工拆分 |
| 同一只狗、角度 / 光线变化大 | **易误拆分** → 人工合并 |

### 7.2 画面主体库（实验）

主体库 **不需要** 产品侧预先定义「天空 / 树 / 房」分类表。命名与聚类 **解耦**：

| 环节 | 职责 | 技术 |
|------|------|------|
| **聚类（找相似）** | 哪些帧算「同一类画面」 | `VNGenerateImageFeaturePrintRequest` + 质心 |
| **命名（让人读懂）** | 这一簇大概是什么 | **优先 FM 自主描述**；不可用时 Classify fallback |

#### 7.2.1 触发与区域

| 项 | 规格 |
|----|------|
| 触发 | 本帧 **无人脸、无人体、无猫狗**（§4.1） |
| 显著区域 | `VNGenerateAttentionBasedSaliencyImageRequest` → Top-1 bbox |
| 弱显著 fallback | bbox 占画面 **< 8%** 或 saliency 失败 → **整图** FeaturePrint |
| 每帧上限 | **1 条** SubjectAppearance |

#### 7.2.2 命名：Foundation Models 自主描述（推荐）

当 **Apple Intelligence 可用**（iOS 26+）时，对 crop 或整图发起 **短 prompt**，例如：

```text
用不超过 12 个汉字，说明这一画面最主要的主体是什么。只输出短语，不要解释。
```

**示例输出：** `背对镜头的人`（不应出现——此帧应已被人体检测拦截）、`海边日落`、`院子里的树`、`红色屋顶的房子`

| 项 | 规格 |
|----|------|
| 写入字段 | `SubjectAppearance.aiDescription` |
| 展示 | 管理页列表优先显示；标注 `[ai]` Badge |
| 与聚类关系 | **不参与** 自动 merge；仅帮助用户理解簇 |
| 调用时机 | **后台索引**：仅 fallback 帧；**可选**对用户打开的 Subject 详情再生成 |
| 失败 | 见 §7.2.3 Classify fallback |

!!! warning "FM 不适合全库逐帧主路径"
    Foundation Models 比 Vision 检测 **慢一个数量级**。主体库 **不得** 用 FM 替代 Saliency / FeaturePrint 做批量聚类；FM 只负责 **可读命名**，聚类仍靠 FeaturePrint。

#### 7.2.3 命名：VNClassifyImage fallback

当 FM 不可用（设备、语言、开关、超时）时：

| 项 | 规格 |
|----|------|
| API | `VNClassifyImageRequest` + `hasMinimumPrecision` / `hasMinimumRecall` 过滤 |
| 写入字段 | `SubjectAppearance.semanticLabel`（英文 identifier → App 内中文映射表） |
| 局限 | **固定 ~1000 标签**，整图级、无框；高召回时 **误标**（官方示例：熊→dog） |
| 定位 | **廉价 fallback**，不是「理解主体」的核心 |

占位名示例：`天空 · 片段集 B`（Classify 映射 + Subject.id hash 后缀）。

#### 7.2.4 聚类

| 项 | 规格 |
|----|------|
| Embedding | 显著 crop 或整图 → `VNGenerateImageFeaturePrintRequest` |
| 聚类 | 质心 + 余弦距离；**独立** `SubjectMergeService` |
| 匹配阈值 | 建议 **0.30**（偏严 + 人工合并） |
| 用户改名 | `Subject.displayName` 覆盖 AI / Classify 名 |

**自动聚类预期（诚实）：**

| 主体类型 | FeaturePrint 聚类 | FM 命名可读性 |
|----------|-------------------|---------------|
| 天空 / 海景 / 夜景 | 中等偏上 | 较好 |
| 固定机位、同一建筑 | 中等 | 较好 |
| 树木 / 草地 / 街道 | 较差 | 中等（措辞可能漂移） |
| 探索型「试着找」 | **够用** | 依赖用户改名 |

```mermaid
flowchart LR
    Frame[采样帧] --> Gate{无人无体无宠?}
    Gate -->|否| Skip[跳过主体库]
    Gate -->|是| Sal[Attention Saliency]
    Sal --> Area{区域 ≥ 8%?}
    Area -->|是| Crop[显著 crop]
    Area -->|否| Full[整图]
    Crop --> FP[FeaturePrint 聚类]
    Full --> FP
    FP --> Match[Subject 质心]
    Crop --> Name{FM 可用?}
    Full --> Name
    Name -->|是| FM[FM 短描述 · 仅展示]
    Name -->|否| Cls[VNClassifyImage · fallback]
    FM --> Ingest[proposed ingest]
    Cls --> Ingest
    Match --> Ingest
```

### 7.3 Apple Vision 能力边界与「主体理解」路径

固定分类（`VNClassifyImage`）与 **自主理解主体** 是不同问题：

| 路径 | 要不要预规划分类 | 能否框出主体 | 能否自由描述 | 适合 |
|------|------------------|--------------|--------------|------|
| `VNClassifyImage` | **要**（Apple 固定标签表） | ❌ 整图级 | ❌ 只能从表里选 | 廉价 fallback 命名 |
| Saliency / Subject Lifting | 否 | ✅ 区域（无语义） | ❌ | crop + FeaturePrint |
| FeaturePrint | 否 | — | ❌ | **相似画面聚类** |
| **Foundation Models** | **否** | 可选配合 crop | ✅ 自然语言 | **主体命名** |
| `VNDetectHumanRectangles` | 否 | ✅ 人体框 | 语义=人 | **人员库背影**，非主体库 |
| 系统相册 Visual Look Up | — | — | — | ❌ **第三方不可用** |

**产品结论：**

1. **背影、不露脸的人** → [人员库 §9.1.2](person-library.md#912-人体背影兜底phase-2--p2)，**不是**主体库任务。  
2. **主体库** = FeaturePrint 聚类 + FM（或 Classify）命名；**不追求**与系统相册同级的「看懂一切」。  
3. 用户 **无需** 在 PRD 里维护「天空/树/房」枚举；FM 按帧生成短语，用户可 merge / 改名。

---

## 8. 数据模型与存储

### 8.1 独立数据库文件

```text
Application Support/
├── PersonLibrary/
│   ├── person_library.sqlite
│   └── portraits/
├── PetLibrary/
│   ├── pet_library.sqlite
│   └── portraits/
└── SubjectLibrary/
    ├── subject_library.sqlite
    └── thumbnails/          ← 实验库可限 512px 边长
```

**禁止** 在 `persons` / `face_records` 表上增加 `type` 字段混存三库。

### 8.2 实体对照

| 人员库（已有） | 宠物库 | 主体库（实验） |
|----------------|--------|----------------|
| `Person` | `Pet` | `Subject` |
| `FaceRecord` | `PetAppearance` | `SubjectAppearance` |
| `centroidEmbedding` | 同左 | 同左 |
| `avatarFaceID` | `avatarAppearanceID` | `avatarAppearanceID` |
| `media_appearances` | 同左 | 同左 |
| `index_state` | 各库 **独立** 表 | 各库 **独立** 表 |

### 8.3 宠物库字段补充

```swift
struct PetAppearance {
    // 与 FaceRecord 同构字段 …
    var animalKind: AnimalKind  // .cat | .dog
}

struct Pet {
    var id: UUID
    var displayName: String?
    var centroidEmbedding: Data
    var avatarAppearanceID: UUID?
    // …
}
```

### 8.4 主体库字段补充

```swift
enum SubjectAppearanceSource: String, Codable {
    case salientRegion
    case fullFrame
}

enum SubjectLabelSource: String, Codable {
    case foundationModel   // FM 自主描述
    case classifyImage     // VNClassifyImage fallback
    case userEdited
    case placeholder
}

struct SubjectAppearance {
    // 与 FaceRecord 同构字段 …
    var semanticLabel: String?           // Classify fallback（英文 id 映射后）
    var aiDescription: String?           // FM 自主描述（优先展示）
    var labelSource: SubjectLabelSource
    var sourceKind: SubjectAppearanceSource
}

struct Subject {
    var id: UUID
    var displayName: String?             // 用户可覆盖 semanticLabel
    var centroidEmbedding: Data
    // …
}
```

### 8.5 质心策略（三库一致）

- 质心 **优先由 `confirmed` Appearance 计算**。
- 无 confirmed 时，回退 **quality 最高的 proposed** 作临时质心（与人员库现有逻辑一致）。
- 确认 / 删除 / 合并 / 拆分后 **必须重算**。

### 8.6 Portrait 策略差异

| 库 | 每实体最多图 | 最大边长 | JPEG 质量 |
|----|--------------|----------|-----------|
| 人员 | 9 | 2048px | 0.92 |
| 宠物 | 9 | 2048px | 0.92 |
| 主体（实验） | **6** | **512px** | 0.85 |

---

## 9. 索引流水线

### 9.1 引擎重构方向

将现有 `PersonLibraryEngine` 演进为 **`VisualLibraryEngine`**（或保留 Engine 名，内部模块化）：

```text
VisualLibraryEngine
├── shared: 抽帧、播放采样 Timer、BGProcessingTask、索引队列
├── PersonPipeline    → PersonLibraryStore      （已有）
├── PetPipeline       → PetLibraryStore         （新建）
└── SubjectPipeline   → SubjectLibraryStore     （新建）
```

**单帧入口伪代码：**

```swift
func processFrame(cgImage: CGImage, mediaItem: MediaItem, timestamp: TimeInterval) async {
    if VisualLibraryPreferences.personEnabled {
        let faces = detectFaces(cgImage)
        if !faces.isEmpty {
            await personPipeline.ingest(faces, kind: .face, …)
            return
        }
        let bodies = detectHumanBodies(cgImage)  // upperBodyOnly = false
        if !bodies.isEmpty {
            await personPipeline.ingest(bodies, kind: .body, …)
            return
        }
    }
    if VisualLibraryPreferences.petEnabled {
        let animals = detectAnimals(cgImage)
        if !animals.isEmpty {
            await petPipeline.ingest(animals, …)
            return
        }
    }
    if VisualLibraryPreferences.subjectEnabled {
        if let subject = detectSalientSubject(cgImage) {
            let label = await describeSubject(cgImage, crop: subject.crop)  // FM → Classify
            await subjectPipeline.ingest(subject, label: label, …)
        }
    }
}
```

### 9.2 索引状态

每个库独立 `index_state`：

| 字段 | 说明 |
|------|------|
| `media_item_id` | 主键 |
| `is_indexed` | 该库是否已完成至少一轮后台扫 |
| `last_indexed_at` | 时间戳 |
| `frame_count` | 本轮处理帧数 |

开启「宠物库」后 **不要求** 重扫人员已索引视频的人员数据；宠物库只补自己的 `index_state`。

### 9.3 性能预算

| 项 | 策略 |
|----|------|
| 抽帧 | **每帧只调一次** `AVAssetImageGenerator` |
| 检测顺序 | 人脸 → 动物 → saliency；短路返回 |
| 主体成本 | 仅 fallback 帧执行；有人家庭视频几乎不触发 |
| 队列 | 播放采样仍优先；后台补扫走同一 `IndexingQueue` |
| BGTask | 单 identifier；任务内按 enabled 库顺序 drain |

---

## 10. 人工辅助聚类（三库通用）

| 能力 | 人员 | 宠物 | 主体 |
|------|------|------|------|
| `proposed` 默认 | 是 | 是 | **是（建议全部 proposed）** |
| 单条确认 | ✅ | ✅ | ✅ |
| 批量确认 | ✅ | ✅ | ✅ |
| 拆分 → 新实体 | ✅ | ✅ | ✅ |
| 合并两实体 | ✅ | ✅ | ✅ |
| 用户改名 | ✅ | ✅ | ✅（主体尤其重要） |
| 删除单张图 | ✅ | ✅ | ✅ |
| 清空整库 | ✅ | ✅ | ✅ |

**推荐交互文案：**

- 宠物：「算法可能把两只相似的狗合在一起，点「拆分」纠正。」
- 主体：「这是实验功能，名称仅供参考，请自行改名或合并。」

---

## 11. 隐私与合规

- 三库数据 **均仅存本机**；与人员库相同隐私说明可扩展为「视觉索引（含宠物与画面主体实验）」。
- 首次开启 **宠物库 / 主体库** 可复用 consent Sheet，或合并为一次「视觉索引」说明。
- 文案避免「识别您的宠物身份」「物体识别认证」等表述。

---

## 12. 分阶段交付

### Phase 1 · 宠物库（P0）

| 项 | 内容 |
|----|------|
| 范围 | 独立 DB、Toggle、检测、聚类、管理页、merge/split |
| 不做 | Feed 宠物 UI、PlayHistory 联动 |
| 估算 | 5～7 人日 |

**完成定义：**

- [ ] 开关默认关；开启后播放采样可发现猫狗
- [ ] 两只差异大的狗倾向于两个 `Pet`；管理页可合并
- [ ] 「删除全部宠物数据」不影响人员库
- [ ] 单元测试：PetMergeService、PetCentroidService

### Phase 2 · 画面主体库 MVP（P1）

| 项 | 内容 |
|----|------|
| 范围 | fallback 级联、saliency + 整图、Classify 命名、管理页、按主体筛 Feed |
| 不做 | Feed 主界面曝光、多显著区域 per 帧 |
| 估算 | 4～6 人日 |

**完成定义：**

- [ ] 无人无宠帧可 ingest；纯天空类视频可形成 1～N 个 Subject
- [ ] 管理页可改名、合并、拆分、清空实验数据
- [ ] 设置 footer 含「实验」字样

### Phase 3 · 体验 polish（P2）

- 索引进度按库分列展示
- `VisualFeedFilter` 统一人员 / 宠物 / 主体筛选
- 可选 Feed 宠物入口
- 阈值真机标定写入附录

---

## 13. 验收标准（汇总）

### 13.1 隔离性

- [ ] 三库 **三个 SQLite 文件**；删宠物库不碰人员数据
- [ ] 三库 **三个独立 Toggle**；关宠物库时零宠物检测调用
- [ ] 匹配 **不跨库**（宠物 embedding 不与 Person 质心比较）

### 13.2 级联

- [ ] 有人脸帧 **不** ingest 宠物或主体
- [ ] 无人脸有猫狗帧 **不** ingest 主体
- [ ] 人狗同框 MVP **只** ingest 人脸

### 13.3 宠物库

- [ ] 支持 cat / dog；管理页 merge / split 可用
- [ ] 占位名无「宠物 1、宠物 2」序号

### 13.4 主体库（实验）

- [ ] 设置与关于页可见「实验」提示
- [ ] FM / Classify 标签 **不参与** 自动 merge；聚类仅 FeaturePrint
- [ ] 每帧最多 1 条 SubjectAppearance
- [ ] 有人体框的帧 **不** ingest 主体库

### 13.5 人员库人体兜底（与 [person-library §9.1.2](person-library.md#912-人体背影兜底phase-2--p2) 联调）

- [ ] 背影帧进入 **人员库** `appearanceKind = body`，不进入主体库
- [ ] 管理页可区分「面部 / 人体（未识别面部）」

### 13.6 性能

- [ ] 仅开人员库时，与现网 0.4 行为一致（未开人体子开关时不跑 HumanRectangles）
- [ ] 开主体库后，有人脸或人体视频 **不增加** saliency / FM 调用

---

## 14. 风险与对策

| 风险 | 影响 | 对策 |
|------|------|------|
| 同品种两狗误合并 | 中 | 严阈值 + 待确认 + 拆分 UI |
| 主体库条目爆炸 | 中 | 每帧 1 条；thumbnail 缩小；一键清空 |
| 用户误以为主体库很准 | 高 | 默认关 + 实验文案 + 不进 Feed 主 UI |
| FM 描述措辞漂移 | 中 | 不参与聚类；用户改名；标注 `[ai]` |
| 背影误进主体库 | 高 | 人员库 HumanRectangles 优先（§4.2） |
| 三库代码重复 | 中 | 抽 `ClusterEntity` 协议 + 共享 Crop/Embedding 服务 |
| iOS 17 宠物 API | 低 | 宠物库标注最低 17；主体库仍 16+ |
| 级联漏检同框宠物 | 低 | MVP 接受；Phase 2 文档化「并行 ingest」选项 |

---

## 15. 与人员库 PRD 的关系

| 人员库 PRD | 本扩展 |
|------------|--------|
| [person-library.md](person-library.md) §9.1.2 | **人体/背影兜底**（同一 person DB，级联在宠物/主体之前） |
| [person-library.md](person-library.md) §9 检测流水线 | §7 宠物 / 主体检测；聚类同构 |
| FaceRecord + Person | PetAppearance + Pet；SubjectAppearance + Subject |
| Feed 头像栏 | **仅人员（脸优先；人体可选不展示 Feed）** |
| BGProcessingTask | **共享任务**，分库 drain |
| 附录质心公式 | **三库复用** 同一 Centroid 算法 |

本文件为 **并列扩展 PRD**；人员库 PRD 同步增补 §9.1.2。实现时优先复用 `PersonLibraryStore` / `PersonLibraryVision` 中可抽象模块，避免 fork 三份逻辑。

---

## 附录 A · 偏好键（Preferences Keys）

| Key | 类型 | 默认 |
|-----|------|------|
| `person_library_enabled` | Bool | false（已有） |
| `pet_library_enabled` | Bool | **false** |
| `subject_library_enabled` | Bool | **false** |
| `face_sampling_interval` | Double | 4.0（三库共享） |
| `face_background_indexing_enabled` | Bool | true（三库共享） |

`VisualLibraryPreferences` 建议作为 **统一读取入口**；内部仍可映射到上述 key，兼容现有 `PersonLibraryPreferences` 调用点。

---

## 附录 B · 匹配阈值（初值，待真机标定）

| 库 | 余弦距离阈值 | 策略 |
|----|--------------|------|
| 人员 | 0.35 | 已有 |
| 宠物 | **0.28** | 偏严，多分 |
| 主体（实验） | **0.30** | 偏严 + 人工合并 |

---

## 附录 C · 占位名词表（示例）

**宠物（`PetPlaceholderNameGenerator`）：**

```text
形容词：毛茸茸、活泼、安静、机灵、憨厚、黏人、自由、慢热 …
角色：小伙伴、家庭成员、常客、明星、选手 …
→ 「毛茸茸的小伙伴」（由 Pet.id 稳定 hash，禁止序号）
```

**主体（`SubjectPlaceholderNameGenerator` / FM）：**

```text
优先：Foundation Models 短描述（≤12 字）→ 写入 aiDescription，Badge [ai]
Fallback：VNClassifyImage Top-1 → 中文映射（sky → 天空）+ hash 后缀
用户改名 → labelSource = userEdited
→ FM 示例：「海边日落」；Classify 示例：「天空 · 片段集 B」
```

!!! note
    **不需要** 在 App 内维护「天空 / 树 / 房」完整分类枚举；FM 按帧生成，用户 merge / 改名即可。

---

## 附录 D · 文件与模块规划（实现参考）

| 模块 | 路径建议 | 说明 |
|------|----------|------|
| 偏好 | `Shared/VisualLibraryPreferences.swift` | 三开关 + 兼容人员库 key |
| 宠物 Domain | `Domain/PetLibrary/` | Models + Services |
| 主体 Domain | `Domain/SubjectLibrary/` | Models + Services |
| 宠物 Data | `Data/PetLibrary/` | Database + Store |
| 主体 Data | `Data/SubjectLibrary/` | Database + Store |
| 检测 | `Media/VisualLibrary/` | Animal / Subject / HumanBody detection |
| AI 命名 | `Domain/SubjectLibrary/SubjectDescriptionService.swift` | FM + Classify fallback |
| 引擎 | `Media/VisualLibrary/VisualLibraryEngine.swift` | 级联 + 共享抽帧 |
| 设置 | `Features/Settings/PetLibrarySettingsView.swift` 等 | 两 Section + 管理页 |
| 筛选 | `Shared/VisualFeedFilter.swift` | Phase 2 |

---

*实施排期与 WBS 可在 [人员库 · 研发计划](person-library-dev-plan.md) 基础上另增「视觉索引扩展 · 研发计划」文档。*
