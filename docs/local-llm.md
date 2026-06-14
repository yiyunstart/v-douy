# 端侧 LLM · 产品方案（llama.cpp）

!!! info "文档状态"
    **PRD 草案 v0.1** · 规划阶段 · 最后更新：2026-06  
    受众：产品 / 设计 / iOS 开发

| 字段 | 内容 |
|------|------|
| 功能代号 | Local LLM |
| 依赖版本 | LocalDouyin ≥ 0.4（人员库 P1 已落地） |
| 平台 | iOS 16.0+（与 App 最低版本一致） |
| 推理引擎 | **llama.cpp**（Metal 后端） |
| **L1 模型（已定）** | **`Qwen3-4B-Instruct-2507-Q4_K_M` 纯文本** |
| 关联文档 | [人员库 PRD](person-library.md) · [架构设计](architecture.md) · [功能说明](features.md) · [开发指南](development.md) |

---

## 1. 摘要

**端侧 LLM** 在 **不上云** 的前提下，为 LocalDouyin 的「人物互动层」提供 **可读的昵称、简介、弹幕与轻叙事**（**Qwen3-4B 纯文本**）。

**一句话价值：** 刷本地家庭视频时，出镜的人不再只会说模板句——他们会 **记住自己是谁、出现在哪条视频里**，用 llama 生成的口语弹幕陪你一起看。

**核心约束：**

- **索引时生成、播放时只读缓存** — Feed 播放路径 **零 LLM 推理**
- **全部本机** — 不新增网络依赖；模型文件随 App 或首次引导下载
- **可降级** — 模型未就绪 / 推理失败 → 现有规则占位 + JSON 模板（与 PRD 一致）
- **AI 标注** — 所有 LLM 产出带 **`[ai]` Badge**；用户编辑后 Badge 消失（复用人员库规范）

---

## 2. 背景与动机

### 2.1 现状

| 能力 | 当前实现 | 局限 |
|------|----------|------|
| 人员昵称 | `PlaceholderNameGenerator` 规则组合 | 不贴画面、无「人设」 |
| 人员简介 | 出镜次数统计句 | 偏信息性 |
| 人物弹幕 | `PersonDanmakuTemplates.json` 模板随机 | 重复感强、与视频无关 |
| AI 升级路径（原 PRD） | Apple Foundation Models | 本方案 **不采用**；统一走端侧 LLM |

### 2.2 为何选 llama.cpp

| 考量 | 说明 |
|------|------|
| 纯本地 | 与 LocalDouyin「私人影像库」定位一致 |
| iOS 16+ 全覆盖 | 不绑定 Apple Intelligence 设备名单 |
| Metal 加速 | iPhone / iPad 可跑量化小模型 |
| 生态成熟 | GGUF 模型、Swift/ObjC 绑定社区方案多 |
| 与现有栈互补 | Vision / Core ML 负责「看」；LLM 负责「说」 |

!!! note "模型族选择"
    产品对外称 **「端侧 LLM / llama」**；默认权重推荐 **Llama 3.2 3B Instruct（Q4）**。  
    **中文弹幕质量** 默认 **Qwen3-4B-Instruct**（~2.5 GB）；轻量档 **Qwen3-0.6B**（~500 MB）。均经 llama.cpp 加载 GGUF。

---

## 3. 产品原则

| 原则 | 含义 | 在本功能中的体现 |
|------|------|------------------|
| **Performance（性能）** | 播放第一 | LLM 仅在 `utility` / `background` QoS 队列运行 |
| **Privacy（隐私）** | 敏感数据不出设备 | 无 API Key、无上传 portrait |
| **Deference（克制）** | UI 让位于视频 | Feed 不展示长文；弹幕 ≤ 20 字 |
| **User Control（可控）** | 用户可关 | 设置总开关；关后回退模板 |
| **Clarity（清晰）** | 知道是 AI 写的 | 统一 `[ai]` Badge |
| **Graceful Degradation** | 老设备也能用 | 三级降级链（见 §5.3） |

---

## 4. 能力范围

### 4.1 In Scope（分阶段）

#### Phase L1 · 核心互动（P0，首版必做）

| # | 能力 | 说明 | 接点 |
|---|------|------|------|
| L1-1 | **人物 LLM 弹幕** | 按「人物 × 视频」预生成 10～20 条口语弹幕；**语气遵循该人物性格**；播放时随机抽取 | `PersonDanmakuService` |
| L1-2 | **LLM 昵称 + 简介 + 性格** | 每人生成 **一种稳定性格**（原型 + 口癖）；驱动后续所有弹幕与人设文案 | `PersonAISuggestionService` |
| L1-3 | **视频盲盒预告** | 切到新视频时，底部文件名上方闪 1 句 teaser（≤ 18 字） | `FeedViewController` 焦点切换 |
| L1-4 | **设置与降级** | 总开关、模型状态、重新生成；失败回模板 | `SettingsView` |

#### Phase L2 · 叙事增强（P1）

| # | 能力 | 说明 |
|---|------|------|
| L2-1 | **按人筛选专题导语** | 过滤某人时，banner 显示 2 句 LLM 专题文案 |
| L2-2 | **收藏策展语** | 收藏 Tab 顶部专辑名 + 一句话策展 |
| L2-3 | **人声段弹幕增强** | 结合 `AudioAnalysisProfile.speechSegments`，在人声时段 prefer 台词感句子（仍遵守性格） |
| L2-4 | **性格微调 / 重新生成** | 人员详情页可编辑性格摘要或一键「换个人设」 |

#### Phase L3 · 玩法实验（P2）

| # | 能力 | 说明 |
|---|------|------|
| L3-1 | **今日片单日报** | 基于 `PlayHistoryStore` 生成「今天刷到了什么」 |
| L3-2 | **多人同框小剧场** | 2+ 人同视频 → 对话体弹幕 A/B 交替 |
| L3-3 | **跨视频连续剧衔接** | 同人物按时间排序播放时，切视频显示衔接句 |
| L3-4 | **假影评模式** | 假标题 + 烂番茄式短评（底部信息区可切换） |
| L3-5 | **节拍游戏解说** | `RhythmTapOverlayView` 按得分档位播放预生成吐槽/鼓励语 |

### 4.2 Out of Scope（首版不做）

- 云端 API（OpenAI / DeepSeek 等）— 另立「可选插件」文档，不在本方案
- 播放时 **实时** 流式推理
- **边播边 LLM 生成 / 语音解说**（TTS 读缓存亦不在 L1；播放路径零推理）
- 全库逐帧 LLM 描述（仅人物库相关 metadata 触发）

---

## 5. 技术架构

### 5.1 总览

```mermaid
flowchart TB
    subgraph IndexTime["索引阶段（background QoS）"]
        Catalog[ContentCatalog / PersonLibraryEngine]
        Audio[AudioAnalysisCache]
        Vision[VNClassifyImage 可选]
        Prompt[LlamaPromptBuilder]
        Engine[LlamaInferenceEngine]
        Cache[(LLMTextCache SQLite)]
        Catalog --> Prompt
        Audio --> Prompt
        Vision --> Prompt
        Prompt --> Engine
        Engine --> Cache
    end

    subgraph PlaybackTime["播放阶段（主线程只读）"]
        Feed[FeedViewController]
        Danmaku[DanmakuOverlayView]
        AI[PersonAISuggestionService 读缓存]
        Feed --> Cache
        Danmaku --> Cache
        AI --> Cache
    end
```

### 5.2 硬约束

| 约束 | 说明 |
|------|------|
| Feed 零推理 | `FeedViewController` / `DanmakuOverlayView` **不得** 直接调用 `LlamaInferenceEngine` |
| 单例引擎 | 全局 **一个** 推理实例；索引队列串行或低并发（≤1 并发生成） |
| 与播放解耦 | LLM 队列优先级 **低于** 人脸索引与 `AudioAnalysisEngine` |
| 缓存优先 | 同一 `(kind, personID, mediaItemID)` 命中缓存则跳过推理 |
| 包体 | **自装 / 内测：可打包 Qwen3-4B（~2.5 GB）进 Bundle**；上架可选 0.6B 内置 + 4B 可选下载 · 见 [§9.2.3](local-llm.md#923-打包进-app可以与人脸模型同一套路) |

### 5.3 降级链

```text
L1  LLM 生成（modelRevision = llama-3.2-3b-q4 等）
      ↓ 模型未下载 / 推理超时 / OOM
L2  规则占位（PlaceholderNameGenerator / ruleBasedBio）
      ↓
L3  JSON 模板弹幕（PersonDanmakuTemplates.json）
      ↓
L4  内置硬编码兜底句
```

与 [人员库 §9.4 命名优先级](person-library.md#94-命名与-ai-文案) 对齐：**用户编辑始终覆盖 L1～L4**。

---

## 6. 数据与 Prompt

### 6.1 缓存模型 `LLMTextCache`

| 字段 | 类型 | 说明 |
|------|------|------|
| `id` | UUID | 主键 |
| `kind` | enum | `personNickname` / `personBio` / `personDanmaku` / `videoTeaser` / … |
| `personID` | UUID? | 人物相关条目 |
| `mediaItemID` | String? | 视频相关条目 |
| `text` | String | 生成结果 |
| `modelRevision` | String | 如 `llama-3.2-3b-q4-k` |
| `promptHash` | String | 输入变化时失效 |
| `createdAt` | Date | 生成时间 |

**失效策略：** 人物 merge/split、视频删除、`ContentCatalog.reload` prune、用户修改 bio / **性格** → 按 scope 删除相关 cache 行；**性格变更时整人弹幕池作废重生成**。

### 6.2 人物性格（Person Personality · L1 核心）

**产品定义：** 每个 `Person` **仅一种性格**，作为该人物在所有 LLM 文案中的 **稳定「说话方式」**——不是心理测评，而是 **家庭录像里的角色人设**，供弹幕、简介、专题导语共用。

#### 6.2.1 数据模型（扩展 `PersonAIProfile`）

| 字段 | 类型 | 说明 | 展示 |
|------|------|------|------|
| `personalityArchetype` | String | 原型标签，如 `热闹型` / `闷骚型` / `话少型` / `爱吐槽型` | 人员详情 · 性格卡片标题 |
| `personalityTraits` | [String] | 3 个短特质，如 `爱抢镜`、`嘴硬心软` | 详情页标签 |
| `voiceStyle` | String | 1 句说话风格，供 prompt 注入 | **不直接展示**（或详情页小字 + `[ai]`） |
| `catchphrases` | [String] | 3 条口癖，弹幕池加权复用 | 可选展示 |
| `personalitySummary` | String | ≤ 30 字性格摘要 | 详情页 · 性格区块 |

```swift
struct PersonAIProfile: Codable {
    var suggestedName: String?
    var suggestedBio: String?
    // 性格（L1 新增）
    var personalityArchetype: String?
    var personalityTraits: [String]?
    var voiceStyle: String?
    var catchphrases: [String]?
    var personalitySummary: String?
    var generatedAt: Date
    var modelRevision: String?
}
```

**稳定性：** 同一 `personID` 在 **出镜视频 ≥ 2 或累计出镜 ≥ 5 次** 时触发 **一次性** 性格生成；之后 **不随每条新视频漂移**，除非用户点「重新生成性格」或 merge/split 后重算。

**用户控制：**

| 操作 | 行为 |
|------|------|
| 用户编辑 `displayName` | 不影响性格 |
| 用户编辑性格摘要 / 特质 | 覆盖 LLM 字段；去掉对应 `[ai]`；后续弹幕按新性格重生成 |
| 用户点「重新生成性格」 | 清该人性格 + 弹幕 cache，后台重跑 |
| merge 两人 | 保留目标 Person 的性格；或提示「合并后重新生成」 |

#### 6.2.2 生成输入

| 输入 | 用途 |
|------|------|
| 出镜视频数、总出镜次数 | 判断「话多 / 常露面」 |
| 视频标题关键词（户外、生日、运动…） | 贴场景，不当作真实经历断言 |
| Vision 场景标签（可选） | 辅助「爱出去玩 / 宅家型」等轻推断 |
| 已有昵称 / 简介 | 与人设一致 |

**禁止：** 推断疾病、关系真伪、收入、政治立场；不使用「你儿子 / 你老公」等 **未经验证的家庭身份**（除非用户已填 `FamilyRole`）。

#### 6.2.3 规则降级（无 LLM 时）

由 `personID` 稳定 hash 映射到 **内置 8 种原型**之一，并配固定口癖表——保证「每人一种性格」在关 LLM 时仍成立，只是创意较模板化。

| 原型 | 说话风格（摘要） |
|------|------------------|
| 热闹型 | 爱互动、句子短、爱反问 |
| 闷骚型 | 表面淡定、偶尔冷不丁一句 |
| 话少型 | 字少、多省略号、不抢戏 |
| 爱吐槽型 | 轻微调侃、不伤人 |
| 温柔型 | 语气软、爱关心屏幕前的人 |
| 臭美型 | 爱提「这条我状态不错」 |
| 好奇型 | 爱问「你在看啥」 |
| 淡定型 | 像旁白、陈述多感叹少 |

#### 6.2.4 性格如何驱动弹幕

```text
[System]
你是「{name}」，性格：{personalityArchetype}。
说话风格：{voiceStyle}
口癖可参考：{catchphrases 随机一条}

[User]
当前视频：{displayName}，时长 {duration}s，你出现了 {count} 次。
写一句第一人称弹幕，必须符合上述性格，15 字以内。
```

同一性格下，不同视频生成的弹幕 **语气一致、内容不同**——这是相对纯模板最大的体验提升。

### 6.3 Prompt 输入（L1 示例 · 人物弹幕）

| 输入 | 来源 |
|------|------|
| **人物性格** | `PersonAIProfile.personalityArchetype` / `voiceStyle` / `catchphrases` |
| 人物昵称 / bio | `PersonRecord` |
| 视频显示名、时长 | `MediaItem` |
| 该人在本视频出镜次数 | `PersonLibraryStore` |
| 音频特征 | `AudioAnalysisProfile`：是否含人声段、平均响度档位 |
| 场景标签（可选） | `VNClassifyImageRequest` → 中文映射表 |

**System 约束（摘要）：**

```text
你是本地家庭录像里的人物「{name}」，性格：{archetype}，说话风格：{voiceStyle}。
用第一人称写一句口语弹幕。
要求：15 汉字以内；必须符合性格；不要 emoji；不要假身份（医生/明星等）。
```

### 6.4 后端解析顺序

```text
PersonAISuggestionBackend / PersonDanmakuBackend：
  1. LocalLlamaBackend（Qwen3-4B 纯文本，模型已就绪且用户开启）
  2. RuleBasedBackend / TemplateBackend（现有实现）
```

Apple Foundation Models **不在本方案范围内**。

---

## 7. 设置项

入口：**设置 → 端侧 AI**（新 Section，与人员库解耦但联动）

| 设置项 | 控件 | 默认 |
|--------|------|------|
| 启用端侧 LLM | Toggle | **关**（首次下载模型后建议提示开启） |
| LLM 增强人物弹幕 | Toggle | 开（依赖总开关） |
| LLM 生成昵称 / 简介 | Toggle | 开（与人员库 AI 开关联动） |
| 视频盲盒预告 | Toggle | 开 |
| 模型 | Picker | **Qwen3-4B（默认）** / Qwen3-0.6B（轻量） |
| 模型状态 | LabeledContent | 未下载 / 就绪 / 需要更新 |
| 重新生成全部 LLM 文案 | Button + 确认 | — |
| 删除模型文件 | Destructive | — |

**隐私 Sheet 补充句：** 「端侧 AI 使用本机下载的语言模型生成文案，不上传照片或视频。」

---

## 8. UI / UX 要点

### 8.1 人物弹幕（L1-1）

- 行为与现有一致：持续发射、最多 5 条同屏、随响度变化（`danmakuEnergySyncEnabled`）
- **差异：** 文案来自 `LLMTextCache` 池，而非 `PersonDanmakuTemplates.json`
- 模板仍保留：LLM 关闭或池为空时自动回退

### 8.2 视频盲盒预告（L1-3）

- 位置：视频底部文件名 **上方**，半透明条，**2.5s** fade out
- 切视频时若缓存无 teaser，**不阻塞播放**（可后台补生成，下次再看）

### 8.3 `[ai]` Badge

复用人员库规范；弹幕行可在用户名旁加小 `[ai]`（可选，Phase L1 可仅 Settings 说明）。

---

## 9. 模型与性能

### 9.1 推荐模型

!!! tip "格式要求"
    必须下载 **Instruct 版** 的 **GGUF** 文件（`Q4_K_M` 量化），供 **llama.cpp** 加载。  
    不要下 PyTorch / Safetensors；不要下 Base 版（只适合微调，不适合对话）。

#### 首选：Qwen3（千问 3）

| 模型 | 量化 | 文件体积（约） | 适用 iPhone | 说明 |
|------|------|----------------|-------------|------|
| **Qwen3-0.6B-Instruct** | Q4_K_M | **~400–500 MB** | 全系（含旧机） | 最快、最省空间；短弹幕可用，性格/昵称略弱 |
| **Qwen3-4B-Instruct-2507** | Q4_K_M | **~2.5 GB** | **推荐默认**（A15+、6GB+ RAM） | 中文口语、性格一致性最好 |
| Qwen3-4B-Instruct | Q4_K_M | ~2.5–2.8 GB | 同上 | 与 2507 同类，任选 reputable GGUF 源 |
| Qwen3-8B-Instruct | Q4_K_M | **~5.0 GB** | 仅 12GB+ 旗舰 | 质量更高但慢、热、易 OOM；**不建议首版默认** |

**本项目建议默认：`Qwen3-4B-Instruct-2507-Q4_K_M`（~2.5 GB）**；设置里提供 **0.6B 轻量档** 给存储或算力紧张的用户。

#### 9.1.1 真机选型 · iPhone 16 Pro（已验证推荐档）

| 项 | iPhone 16 Pro |
|----|----------------|
| 芯片 | A18 Pro（Metal 推理快） |
| 内存 | **8 GB** |
| **推荐模型** | **`Qwen3-4B-Instruct-2507-Q4_K_M`**（~2.5 GB） |
| 不推荐 | Qwen3-8B（~5 GB）— 与视频解码 / 人脸索引争内存，易 OOM、发热 |

**16 Pro 上粗估性能（4B Q4，后台索引，`ctx=2048`，关闭 thinking）：**

| 任务 | 耗时（约） |
|------|------------|
| 一条弹幕（≤15 字） | 0.5～1.5 s |
| 一人：昵称 + 简介 + 性格 | 3～6 s |
| 一视频 10 条弹幕 | 15～25 s |

开发 PoC 可先用 **Qwen3-0.6B**（~500 MB）拉通管线；**真机体验以 4B 为准**。

### 9.2 模型下载

!!! tip "不用 huggingface-cli"
    **不必单独安装 `huggingface-cli`**。用 **llama.cpp 自带的 `--hf-repo` / `--hf-file`** 即可下载并试跑；与 App 内嵌 llama 用的是同一套 Hugging Face Hub 协议。

#### 9.2.1 方式 A · llama-cli 一键下载（推荐）

**前置：** 本机已编译 llama.cpp，且构建时开启 **`LLAMA_CURL=1`**。

```bash
# 1. 编译（Mac 示例）
git clone https://github.com/ggml-org/llama.cpp
cd llama.cpp
cmake -B build -DLLAMA_CURL=ON
cmake --build build -j

# 2. 下载 + 冒烟（首次运行会自动拉取 GGUF 到本地缓存）
./build/bin/llama-cli \
  --hf-repo unsloth/Qwen3-4B-Instruct-2507-GGUF \
  --hf-file Qwen3-4B-Instruct-2507-Q4_K_M.gguf \
  -p "用一句话介绍你自己" \
  -n 64 \
  -c 2048 \
  --temp 0.7
```

**默认缓存目录（Mac）：** `~/.cache/llama.cpp/`（或 llama 版本对应的 hub 缓存路径）。  
PoC 通过后，把该 `.gguf` **复制进工程** `LocalDouyin/Resources/Models/` 或通过 App「导入模型」放到 Documents，供真机调试。

**轻量档（0.6B，仅开发）：**

```bash
./build/bin/llama-cli \
  --hf-repo leuconoe/Qwen3-0.6B-Instruct-GGUF \
  --hf-file Qwen3-0.6B-Instruct-Q4_K_M.gguf \
  -p "写一句15字以内的中文弹幕" \
  -n 32 -c 1024
```

（不同转换者的 `--hf-file` 文件名可能略有差异，以 Hugging Face 仓库内列出的 `.gguf` 全名为准。）

#### 9.2.2 方式 B · 连不上 huggingface.co 时

`llama-cli --hf-repo` 本质仍访问 Hugging Face Hub。若 **直连超时**，任选其一：

**B1 · HF 国内镜像 + 仍用 llama-cli**

```bash
export HF_ENDPOINT=https://hf-mirror.com

./build/bin/llama-cli \
  --hf-repo unsloth/Qwen3-4B-Instruct-2507-GGUF \
  --hf-file Qwen3-4B-Instruct-2507-Q4_K_M.gguf \
  -p "测试" -n 32 -c 2048
```

**B2 · 浏览器 / 镜像站手动下载 GGUF，再本地加载**

1. 打开 [hf-mirror.com](https://hf-mirror.com/unsloth/Qwen3-4B-Instruct-2507-GGUF) 对应仓库  
2. 下载 **`Qwen3-4B-Instruct-2507-Q4_K_M.gguf`**（约 2.5 GB）  
3. 本地试跑（**无需联网**）：

```bash
./build/bin/llama-cli \
  -m /path/to/Qwen3-4B-Instruct-2507-Q4_K_M.gguf \
  -p "写一句中文弹幕" \
  -n 32 -c 2048
```

4. 真机：AirDrop / Finder 拷入 App 沙盒，或 Xcode → Devices → 下载容器 → 放入 `Documents/Models/`

**B3 · ModelScope（阿里云，可选）**

Qwen 官方权重在 ModelScope 较多；GGUF 需找已转换仓库，或 **在能访问 HF 的机器上下载后拷贝**。App 侧不依赖 ModelScope SDK，只认本地 `.gguf` 文件。

#### 9.2.3 打包进 App（可以，与人脸模型同一套路）

**可以。** 与人脸 ArcFace / InspireFace 一样，把 `.gguf` 放进 **`LocalDouyin/Resources/Models/`**，勾选 Xcode **Copy Bundle Resources**，安装后 **离线即用**，无需再下载、也不依赖 Hugging Face。

```text
LocalDouyin/Resources/Models/
├── ArcFaceMBF.mlpackage          # 已有
├── InspireFacePikachu/           # 已有
└── Qwen3-4B-Instruct-2507-Q4_K_M.gguf   # 新增 · ~2.5 GB
```

**加载路径（实现参考）：**

```swift
Bundle.main.url(
    forResource: "Qwen3-4B-Instruct-2507-Q4_K_M",
    withExtension: "gguf",
    subdirectory: "Models"
)
```

llama.cpp 可对 Bundle 内文件 **mmap** 只读加载；**不必**首启再拷到 Documents（除非后续要做「替换模型」）。

##### 利弊（16 Pro · 4B 约 2.5 GB）

| 优点 | 缺点 |
|------|------|
| 开箱即用，完全离线 | **IPA 增大约 2.5 GB** |
| 不碰 HF / 镜像 / 网络权限 | App Store **蜂窝网络**提示「超大 App」（>200 MB 常见阈值） |
| 与个人本地视频 App 定位一致 | **不要提交进 Git**（用脚本本地准备，见下） |
| 调试、TestFlight、自装极省事 | 若整包 > **4 GB**，OTA 安装可能受阻（需关注总包体） |

**iPhone 16 Pro 自装 / 内测：推荐直接打包 4B** — 8 GB 内存够跑，省去下载链路。

**上架 App Store 给陌生用户：更稳妥的是二选一：**

| 策略 | 包体 | 说明 |
|------|------|------|
| **A · 打包轻量 0.6B**（~500 MB） | +0.5 GB | 内置能用的 LLM；设置里可选 Wi‑Fi 下载 4B |
| **B · 不打包，首启 Wi‑Fi 下载** | IPA 小 | 正式版默认；见 §9.2.5 |
| **C · On-Demand Resources（ODR）** | 主包小 | 系统按需拉「LLM 资源包」；实现成本较高 |

##### Git 与构建脚本（与人脸模型对齐）

**`.gguf` 不进仓库**（体积过大）。扩展 [`scripts/ensure_bundled_models.sh`](../scripts/ensure_bundled_models.sh)：

```bash
# 规划：缺文件时从本地缓存或镜像拷入 Resources/Models/
QWEN_GGUF="$ROOT/LocalDouyin/Resources/Models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
# 来源：Mac 上 llama-cli 已下载的 ~/.cache/llama.cpp/... 或 hf-mirror 手动下载
```

`.gitignore` 增加：`LocalDouyin/Resources/Models/*.gguf`

开发者流程：`./scripts/ensure_bundled_models.sh` → 编译 → 模型随包装进 `.app`。

#### 9.2.4 App 内在线下载（不打包时的正式版）

| 阶段 | 做法 |
|------|------|
| **L0 PoC / 自装** | **打包进 Bundle**（推荐 4B） |
| **上架 / 控包体** | 首启 Wi‑Fi 下载，或仅打包 0.6B |
| **镜像** | App 内 Hub 拉取可设 `HF_ENDPOINT`（`LlamaModelBundle`） |

#### 9.2.5 下载清单（复制即用）

| 用途 | `--hf-repo` | `--hf-file` | 体积 |
|------|-------------|-------------|------|
| **16 Pro 默认** | `unsloth/Qwen3-4B-Instruct-2507-GGUF` | `Qwen3-4B-Instruct-2507-Q4_K_M.gguf` | ~2.5 GB |
| 轻量 / PoC | `leuconoe/Qwen3-0.6B-Instruct-GGUF` | `Qwen3-0.6B-Instruct-Q4_K_M.gguf` | ~500 MB |

**集成注意（生成参数）：**

- llama.cpp 需 **较新版本**（支持 `qwen3` chat template）
- Qwen3 默认带「思考链」；弹幕 / 昵称 / 性格须 **关闭 thinking**（prompt 加 `/no_think` 或 `enable_thinking: false`）
- 运行时内存 ≈ 文件体积 + **0.5～1 GB** KV cache（`ctx=2048`）
- 与 ArcFace / InspireFace **无关** — 那些是人脸 embedding；LLM 是 **额外一个** GGUF 文件

### 9.3 冷启动与首次加载

打包 **~2.5 GB** GGUF 后，用户会关心「第一次打开会不会卡很久」。结论：**mmap 打开文件很快；真正耗时在「把权重交给 Metal + 建上下文」**，但 **不应放在 App 启动或 Feed 首帧路径上**。

#### 9.3.1 加载分两段

| 阶段 | 做什么 | 16 Pro 粗估 | 用户感知 |
|------|--------|-------------|----------|
| **A · 映射文件** | `mmap` Bundle 内 `.gguf` | **< 1 s** | 几乎无感 |
| **B · 初始化推理** | 解析 GGUF、分配 KV、**Metal 上传权重**、首 token 预热 | **约 5～20 s** | 仅首次或进程被杀后 |
| **C · 单条生成** | 已有上下文后的推理 | 0.5～1.5 s/条 | 后台索引时可接受 |

段 B 只在 **进程内第一次** 调用 `llama_load_model` / `llama_init_from_model` 时发生；之后 **单例常驻**，同一次打开 App **不再重复**（除非内存警告卸载）。

#### 9.3.2 产品策略（硬约束）

```text
App 启动 / Feed 首帧     → 禁止加载 LLM
用户打开「端侧 AI」开关   → 可选：后台开始预热（仍不阻塞 Feed）
人员库索引 / LLM 队列    → 此时加载；设置页显示「模型准备中…」
加载完成前               → 弹幕 / 昵称走模板与规则降级（现有链路）
```

| 策略 | 说明 |
|------|------|
| **懒加载** | 第一次需要生成文案时才 `load`；不在 `AppDelegate` 里加载 |
| **后台 QoS** | `utility` / `background` 队列加载，**主线程零等待** |
| **单例常驻** | 加载成功后保持 `LlamaInferenceEngine` 直到 `memoryWarning` |
| **内存警告** | `unload` 权重；下次生成再加载（接受一次性 5～20 s） |
| **状态 UI** | 设置 · 端侧 AI：`未加载` → `加载中（约需数秒）` → `就绪` |
| **首 token 预热** | 加载后跑一条极短 prompt（如「好」），避免第一条业务请求特别慢 |

#### 9.3.3 与「打包进 App」的关系

| 交付方式 | 首次加载 |
|----------|----------|
| **Bundle 内 GGUF** | 无网络等待；只有段 B 的 CPU/GPU 初始化 |
| **首启下载** | 下载时间（Wi‑Fi 数分钟）+ 段 B；更不应在下载完成前阻塞 Feed |

打包 **不会** 比「下载后再加载」更慢；慢的是 **4B 权重初始化本身**，与文件在 Bundle 还是 Documents 无关（mmap 路径一致）。

#### 9.3.4 若仍嫌慢

| 方案 | 效果 |
|------|------|
| 内置 **0.6B** 作快速档，4B 后台再换 | 段 B 可降到 **约 2～5 s** |
| 仅 Wi‑Fi + 充电时加载 4B | 避免蜂窝 / 低电量卡顿 |
| 索引队列在 `load` 完成前先跑人脸 | 与人脸流水线并行，墙钟时间重叠 |

### 9.4 性能预算（真机标定目标）

| 指标 | 目标 |
|------|------|
| 单条弹幕生成 | ≤ 2s（iPhone 16 Pro · 4B Q4） |
| 单人昵称+简介+性格 | ≤ 6s（16 Pro） |
| 单视频 teaser + 10 条弹幕 | ≤ 30s（后台，可拆分任务） |
| 模型冷加载（4B Q4，16 Pro，后台） | ≤ 20 s；超时则降级模板 |
| 播放帧率 | LLM 加载 / 推理时 Feed **不得** 掉帧（不同队列） |
| 内存峰值 | ≤ 3 GB（含 4B 权重 + KV；与视频解码错峰） |

### 9.5 触发时机

| 事件 | 生成任务 |
|------|----------|
| 人员库新 Person 且 **达到性格触发阈值** | 昵称、简介、**性格全套** |
| 性格已存在 + 新视频索引完成 | 该视频 × 该 Person 的弹幕池（带性格 prompt）、video teaser |
| 音频分析完成 | 更新 prompt 中的 speech 特征；可选 regenerate 人声段句子 |
| 用户点击「重新生成」 | 按 scope 清 cache 并入队 |

!!! success "L1 定案（2026-06）"
    **`Qwen3-4B-Instruct-2507` 纯文本**（打包 ~2.5 GB，16 Pro）。  
    性格 / 昵称输入：**出镜统计 + 视频标题 + Vision Classify 标签**（可选）。

---

## 10. 模块与文件布局

| 模块 | 建议路径 | 职责 |
|------|----------|------|
| `LlamaInferenceEngine` | `Media/LLM/` | llama.cpp 封装；纯文本 load / generate / cancel |
| `LlamaModelBundle` | `Media/LLM/` | GGUF 路径；**优先 Bundle** `Resources/Models/*.gguf`，其次 Documents / 在线下载 |
| `LlamaPromptBuilder` | `Domain/LLM/` | 各 kind 的 prompt 组装 |
| `LLMTextCache` | `Data/LLM/` | SQLite 读写、prune、失效 |
| `LLMGenerationCoordinator` | `Media/LLM/` | 后台队列、与 PersonLibrary 挂钩 |
| `PersonAISuggestionBackend` | `Domain/PersonLibrary/` | 协议 + Llama / Rule 实现 |
| `PersonDanmakuBackend` | `Domain/PersonLibrary/` | 协议 + Template / Llama 实现 |
| `LocalLLMSettingsSection` | `Features/Settings/` | SwiftUI 设置区块 |

**修改现有文件（L1）：**

| 文件 | 变更 |
|------|------|
| `PersonDanmakuService.swift` | 委托 `PersonDanmakuBackend` |
| `PersonAISuggestionService.swift` | 委托 `PersonAISuggestionBackend` |
| `FeedViewController.swift` | 读取 video teaser 缓存 |
| `ContentCatalog.swift` | reload 时 prune LLM cache |

---

## 11. 研发计划（概要）

| 里程碑 | 内容 | 工期（估） |
|--------|------|------------|
| **L0** | llama.cpp 集成 PoC；单条 prompt 真机跑通 | 3～4d |
| **L1** | `LLMTextCache` + `LlamaInferenceEngine` + 后台队列 | 4～5d |
| **L2** | 人物弹幕 + 昵称简介 + 设置页 | 4～5d |
| **L3** | 视频 teaser + Feed UI + 降级联调 | 2～3d |
| **L4** | 性能标定、模型 ODR/下载引导、文档 & 验收 | 3～4d |

**L1 阶段合计：** 约 **16～21 人日**（3～4 周，含缓冲）。

详细 WBS 见 [端侧 LLM · 研发计划](local-llm-dev-plan.md)（待 L0 PoC 后细化）。

---

## 12. 风险与对策

| 风险 | 影响 | 对策 |
|------|------|------|
| 模型包体过大 | 下载意愿低 | ODR / 首次 Wi‑Fi 引导；提供 1.5B 轻量选项 |
| 老 iPhone 推理慢 | 索引积压 | 仅 Wi‑Fi + 充电时生成；队列限速 |
| 中文质量不稳 | 弹幕出戏 | 默认 Qwen；Prompt 约束 + 后过滤（长度、敏感词） |
| 发热 / 耗电 | 差评 | 与 `BGProcessingTask` 同策略；用户可关 |
| 幻觉 / 不当文案 | 信任 | `[ai]` 标注；用户覆盖；禁止身份类 prompt |
| llama.cpp 集成成本 | 排期 slip | L0 先 PoC；失败则延长 L2 模板库 |

---

## 13. 验收标准（Phase L1）

- [ ] 设置关闭 LLM 后，弹幕与昵称行为与 **现网一致**（模板 / 规则）
- [ ] 开启 LLM 后，同一 Person 在 **3 条不同视频** 的弹幕 **语气一致**（人工抽检性格原型）
- [ ] 人员详情页展示 **性格卡片**（原型 + 摘要 + `[ai]`）
- [ ] 播放含已索引人物的视频时，弹幕 **来自 LLM 池**（非模板），且 Feed **无卡顿**
- [ ] 模型未下载时，App **不崩溃**；设置页显示「未下载」与引导
- [ ] 用户改名 / 删视频 / merge Person 后，相关 LLM 缓存 **正确失效**
- [ ] 所有 LLM 昵称 / 简介在 UI 上带 **`[ai]` Badge**

---

## 14. 待决事项（Decision Log）

| # | 问题 | 决定 | 状态 |
|---|------|------|------|
| D1 | L1 模型 | **Qwen3-4B 纯文本** | **已采纳** |
| D2 | 模型是否打包进 App？ | 自装 / 内测：**打包 4B**；见 §9.2.3 | 建议采纳 |
| D3 | 加载时机 | 懒加载 + 后台；不阻塞 Feed | 建议采纳 |
| D4 | 边播边 LLM / 实时解说 | **不做**；播放只读缓存 | **已采纳** |

---

## 15. 相关文档

| 文档 | 用途 |
|------|------|
| [人员库 · 产品方案](person-library.md) | 命名优先级、`[ai]` 规范、弹幕现况 |
| [人员库 · 研发计划](person-library-dev-plan.md) | Phase 2 AI 任务调整 |
| [架构设计](architecture.md) | 分层与队列约束 |
| [功能说明](features.md) | 用户可见能力摘要 |
| [开发指南 · 路线图](development.md#roadmap) | 全局排期 |
