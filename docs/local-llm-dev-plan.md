# 端侧 LLM · 研发计划

!!! info "文档状态"
    **研发计划 v0.1** · 对应 [端侧 LLM PRD v0.1](local-llm.md)  
    受众：iOS 开发 / 测试 · **L0 PoC 通过后再细化估时**

| 字段 | 内容 |
|------|------|
| 功能代号 | Local LLM |
| PRD | [local-llm.md](local-llm.md) |
| 目标版本 | LocalDouyin **0.5.0**（Phase L1） |
| 平台 | iOS 16.0+ |
| 推理引擎 | llama.cpp + Metal |

---

## 1. 目标与交付边界

### 1.1 Phase L1 必须交付

| # | 交付物 | PRD 引用 |
|---|--------|----------|
| 1 | llama.cpp Metal PoC + `LlamaInferenceEngine` 单例 | §5、§10 |
| 2 | `LLMTextCache` SQLite + prune / 失效 | §6.1 |
| 3 | `PersonDanmakuBackend`：Template + Llama 双实现 | §4.1 L1-1 |
| 4 | `PersonAISuggestionBackend`：Rule + Llama | §6.4 |
| 5 | 视频盲盒 teaser 缓存 + Feed UI | §4.1 L1-3、§8.2 |
| 6 | 设置 · 端侧 AI Section + 模型下载状态 | §7 |
| 7 | 三级降级链联调 | §5.3 |
| 8 | L1 验收清单全部通过 | §13 |

### 1.2 Phase L1 明确不做

- Foundation Models 实现（仅预留 `PersonAISuggestionBackend` 协议位）
- Phase L2 / L3 叙事与玩法功能
- 云端 API
- 播放时流式推理

---

## 2. 里程碑总览

```mermaid
gantt
    title 端侧 LLM Phase L1（估算）
    dateFormat  YYYY-MM-DD
    section L0 PoC
    llama.cpp 集成与真机推理     :l0a, 2026-06-20, 4d
    section L1 基础设施
    LLMTextCache + 队列          :l1a, after l0a, 5d
    section L2 业务接入
    弹幕 + 昵称简介 Backend      :l2a, after l1a, 5d
    section L3 体验
    Teaser UI + 设置页           :l3a, after l2a, 3d
    section L4 发布
    性能标定与验收               :l4a, after l3a, 4d
```

| 里程碑 | 名称 | 工期（估） | 出口标准 |
|--------|------|------------|----------|
| **L0** | PoC | 3～4 天 | 真机加载 GGUF，单 prompt 返回中文短句 |
| **L1** | 基础设施 | 4～5 天 | Cache 可读写；后台队列可串行 generate |
| **L2** | 业务接入 | 4～5 天 | 人员库索引完成后自动入队生成 |
| **L3** | 体验 | 2～3 天 | Feed teaser + 设置页可演示 |
| **L4** | 发布 | 3～4 天 | L1 验收通过；文档同步 |

**合计：** 约 **16～21 人日**。

---

## 3. 工作分解（WBS）

### L0 · llama.cpp PoC

| ID | 任务 | 产出 | 估时 |
|----|------|------|------|
| L0-1 | 选型 Swift 绑定 / SPM / XCFramework 集成方式 | `ThirdParty/llama/` 或 SPM dep | 1d |
| L0-2 | Metal 后端编译配置（Debug/Release） | Xcode build 通过 | 1d |
| L0-3 | Mac 上 **llama-cli `--hf-repo`** 拉取 Qwen3-4B GGUF；镜像见 [local-llm §9.2](local-llm.md#92-模型下载) | `LlamaModelBundle.swift` | 0.5d |
| L0-4 | `generate(prompt:maxTokens:)` 异步 API | `LlamaInferenceEngine.swift` | 1d |
| L0-5 | 真机冒烟：Qwen2.5-1.5B Q4 中文弹幕句 | PoC 报告 | 0.5d |

**L0 出口：** 在 **iPhone 16 Pro**（或最低支持设备）上 1 条 prompt ≤ 2s（4B Q4），或记录失败原因并调整模型档位。

### 模型文件（开发机）

无需 `huggingface-cli`。Mac 上：

```bash
export HF_ENDPOINT=https://hf-mirror.com   # 直连 HF 失败时

./llama-cli \
  --hf-repo unsloth/Qwen3-4B-Instruct-2507-GGUF \
  --hf-file Qwen3-4B-Instruct-2507-Q4_K_M.gguf \
  -p "测试" -n 32 -c 2048
```

详见 [端侧 LLM · 模型下载](local-llm.md#92-模型下载)。

### L1 · 缓存与队列

| ID | 任务 | 产出 | 估时 |
|----|------|------|------|
| L1-1 | `LLMTextCache` 表结构 + CRUD | `Data/LLM/` | 1d |
| L1-2 | `promptHash` 失效与 Catalog prune | `ContentCatalog` hook | 0.5d |
| L1-3 | `LlamaPromptBuilder`（danmaku / nickname / teaser） | `Domain/LLM/` | 1d |
| L1-4 | `LLMGenerationCoordinator` 串行队列 | `Media/LLM/` | 1d |
| L1-5 | 挂钩 `PersonLibraryEngine` 索引完成事件 | 入队 generate | 1d |
| L1-6 | 挂钩 `AudioAnalysisCache` 完成（可选 enrich） | prompt 补充 speech 特征 | 0.5d |

### L2 · Backend 接入

| ID | 任务 | 产出 | 估时 |
|----|------|------|------|
| L2-1 | `PersonDanmakuBackend` 协议 + Template 实现 | 重构现有 Service | 1d |
| L2-2 | `LlamaPersonDanmakuBackend` | 读 cache / 批量预生成 | 1.5d |
| L2-3 | `PersonAISuggestionBackend` 协议 + Rule 实现 | 重构现有 Service | 0.5d |
| L2-4 | `PersonAISuggestionBackend` + **性格生成** prompt | nickname + bio + personality | 2d |
| L2-5 | Vision Classify 标签 → 中文映射（可选） | 提升 nickname 贴题 | 1d |

### L3 · UI

| ID | 任务 | 产出 | 估时 |
|----|------|------|------|
| L3-1 | `LocalLLMSettingsSection` | SwiftUI Form | 1d |
| L3-2 | 模型下载 / ODR 引导 UI | 状态 LabeledContent | 1d |
| L3-3 | Feed video teaser 条 | `FeedViewController` | 1d |

### L4 · 集成与发布

| ID | 任务 | 产出 | 估时 |
|----|------|------|------|
| L4-1 | 性能 profiling（索引 + 播放同屏） | Instruments 报告 | 1d |
| L4-2 | 降级与边界测试（无模型 / OOM / 删视频） | 测试用例 | 1d |
| L4-3 | 更新 `features.md` / `architecture.md` / `modules.md` | 文档 | 0.5d |
| L4-4 | L1 验收清单勾选 | 发布 | 1d |

---

## 4. 依赖关系

```mermaid
flowchart LR
    L0[L0 PoC] --> L1[L1 Cache]
    L1 --> L2[L2 Backend]
    L2 --> L3[L3 UI]
    L3 --> L4[L4 发布]
    PL[人员库 P1 已落地] --> L1
    AA[音频分析缓存] --> L1
```

**前置：** 人员库 P1（`PersonLibraryStore`、弹幕 overlay）已可用。

---

## 5. 测试要点

| 场景 | 预期 |
|------|------|
| LLM 关 | 与现网模板 / 规则一致 |
| 模型未下载 | 设置显示引导；播放正常 |
| 索引 100 条视频 + 5 Person | 后台生成不阻塞 Feed 滑动 |
| 用户改名 | 昵称 cache 失效；Badge 消失 |
| merge Person | 旧 personID cache 迁移或删除 |
| 低内存警告 | 引擎 cancel；队列暂停 |

---

## 6. 相关文档

| 文档 | 用途 |
|------|------|
| [端侧 LLM · 产品方案](local-llm.md) | PRD、Prompt、验收 |
| [人员库 · 研发计划](person-library-dev-plan.md) | Phase 2 AI 任务调整 |
| [架构设计](architecture.md) | 队列与分层约束 |
| [开发指南](development.md) | 代码规范 |
