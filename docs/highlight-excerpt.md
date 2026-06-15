# 高能节选 · 多段随机

!!! info "实现状态"
    **Phase 1～2 已落地**（2026-06）。多段随机、段级已播记录、设置 UI、Prewarm/Alignment 与 `HighlightExcerptSessionCache` 均已接线。  
    **Phase 3 未做：** 候选列表写入 profile、播放页「换一段」、`analysisRevision` 失效链。

相关：[功能说明 — 高能节选](features.md) · [分析结果持久化缓存](analysis-cache.md)

---

## 1. 目标

| 目标 | 说明 |
|------|------|
| **多段候选** | 一条长视频可有多个可选 10 秒高能窗口 |
| **随机 + 未播优先** | 每次进入该视频，在 **本周期未播过的段** 里随机选一段 |
| **不总是一样的** | 避免反复刷到同一条时 always seek 到同一秒 |
| **可配置** | 候选数量、间隔、重置策略等均在 **设置 → 播放 → 高能节选** 调整 |
| **播完仍切条** | 默认：当前 10 秒播满 → **自动下一条视频**（与 today 一致）；多样化发生在 **下次再见到同一条** 时 |

---

## 2. 当前实现

<a id="current-behavior"></a>

```mermaid
flowchart LR
    Profile[AudioAnalysisProfile]
    Cand[candidateHighlightWindows Top-K]
    Pick[HighlightExcerptPicker]
    Seg[HighlightExcerptSegmentStore]
    Sess[HighlightExcerptSessionCache]
    Ctrl[HighlightExcerptController]

    Profile --> Cand --> Pick
    Seg --> Pick
    Pick --> Sess --> Ctrl
    Ctrl -->|播满| Seg
```

| 项 | 当前行为 |
|----|----------|
| 选段 | `candidateHighlightWindows` + `HighlightExcerptPicker` 随机未播段；关「多段随机」时回退 `bestHighlightWindow` |
| 缓存 | `AudioAnalysisCache` 持久化 profile；`HighlightExcerptSegmentStore` 记已播 `windowID` |
| 同 session 对齐 | `HighlightExcerptSessionCache` 固定本次 pick，避免 PlayerPool 重复随机 |
| 已播记录 | `PlayHistoryStore` 仍表视频级；段级由 `segments/{id}.json` 负责 |
| `highEnergySegments` | 仍只供 overlay 打点，不参与 ⚡ seek |

---

## 2.1 历史（单段固定窗口）

实现多段随机前，每条视频固定 **1 段** 最高分窗口：

| 项 | 旧行为 |
|----|--------|
| 选段 | `bestHighlightWindow()` 滑动 10s，取得分最高 1 段 |
| 缓存 | 同一视频每次同一 `start` |

---

## 3. 目标行为

### 3.1 用户可见流程

```mermaid
sequenceDiagram
    participant User
    participant Feed
    participant Pick as 节选选取
    participant Store as SegmentStore
    participant Player

    User->>Feed: 滑到视频 A（第 1 次）
    Pick->>Store: 读已播 windowID
    Pick->>Pick: 从未播候选中随机
    Pick->>Player: seek 段 #2
    Player->>Player: 播约 10s
    Player->>Feed: 切下一条
    Pick->>Store: mark 段 #2 已播

    User->>Feed: 再次滑到视频 A（第 2 次）
    Pick->>Pick: 段 #2 已播，在 #1/#3/#4 中随机
    Pick->>Player: seek 段 #3
```

### 3.2 与「同一条内连播多段」的边界

| 模式 | 默认 | 说明 |
|------|------|------|
| **跨次多样化** | ✅ 默认 | 每次 **焦点进入** 该视频选新段；10s 后仍 **切下一条** |
| **同条连播多段** | ❌ 不在 v1 | 10s 后不切视频、继续同条下一段；若需要可另加设置项 |

---

## 4. 设置项（均可配置）

入口：**设置 → 播放 → 高能节选**（`HighlightExcerptSettingsSection`）。

### 4.1 已有 / 保留

| 设置 | 存储键 | 默认 | 说明 |
|------|----------------|------|------|
| **高能节选** | `highlight_excerpt_enabled` | 关 | 总开关；播放页 ⚡ 可快捷切换 |
| **节选策略** | `highlight_excerpt_strategy` | 节拍 + 响度 | `loudest` / `beatAndLoudness`；影响候选打分 |

### 4.2 新增（多段随机）

| 设置 | 存储键 | 默认 | 范围 | 说明 |
|------|----------------|------|------|------|
| **多段随机** | `highlight_excerpt_multi_segment_enabled` | 开 | 开/关 | 关：回退为 today 单段 `bestHighlightWindow` |
| **节选时长** | `highlight_excerpt_duration` | `10` | 5～30 秒 | 每段播放长度（today 固定 10） |
| **最多候选段数** | `highlight_excerpt_max_candidates` | `5` | 1～10 | 每条视频最多识别几个可选窗口 |
| **段间最小间隔** | `highlight_excerpt_min_gap` | `8` | 0～30 秒 | 两段 **起点** 至少隔开多少秒，避免重叠片段 |
| **最低得分比例** | `highlight_excerpt_min_score_ratio` | `0.55` | 0.3～0.9 | 低于「最高分 × 比例」的窗口不进入候选 |
| **段播完后** | `highlight_excerpt_exhaust_policy` | 重置再随机 | 见下表 | 所有候选都播过时的行为 |
| **未播段权重** | `highlight_excerpt_unplayed_weight` | `3` | 1～5 | 仅在「允许重复」策略下使用；默认策略下只在未播集合里抽 |

**段播完后（`exhaust_policy`）：**

| 值 | UI 文案 | 行为 |
|----|---------|------|
| `resetAndRandom` | 重置已播段并重新随机（推荐） | 清空该视频 segment 记录，再在全部候选里随机 |
| `pickBestRemaining` | 选剩余最高分 | 不重置；若仍无未播则选最高分（兜底） |
| `playFromStart` | 从开头播放 10 秒 | 不 seek 高能，固定 0～duration |

修改 **节选策略 / 节选时长 / 最多候选 / 最低得分** 时：建议 **清空该视频**（或全局）segment 已播记录，并视情况使 `AudioAnalysisProfile` 候选缓存失效。

### 4.3 设置页 UI 草图

```text
高能节选                    [Toggle]
节选策略                    最响优先 | 节拍+响度
多段随机                    [Toggle]
节选时长                    10 秒        (Stepper 5…30)
最多候选段数                5            (Stepper 1…10)
段间最小间隔                8 秒
最低得分比例                55 %
段播完后                    重置再随机 ▼
── 说明 ──
每条视频播放约 N 秒高能片段后自动切下一条。
再次遇到同一条时，优先随机未播过的片段。
```

---

## 5. 候选段算法

### 5.1 不用 `highEnergySegments` 直接当候选

`highEnergySegments` 为 **变长区间**（响度 ≥ 峰值 72%），与固定 **N 秒窗口** 不对齐。  
采用与 today 相同的 **滑动窗口打分**，再 **Top-K + 最小间隔** 去重。

### 5.2 `candidateHighlightWindows`

扩展 `HighlightExcerptWindowSelector`（**已实现**）：

```swift
struct ScoredHighlightWindow: Equatable, Sendable {
    let windowID: String          // 如 "12000-22000" (startMs-endMs)
    let start: TimeInterval
    let end: TimeInterval
    let score: Float
}

extension AudioAnalysisProfile {
    func candidateHighlightWindows(
        duration windowDuration: TimeInterval,
        strategy: HighlightExcerptSelectionStrategy,
        maxCount: Int,
        minGap: TimeInterval,
        minScoreRatio: Float
    ) -> [ScoredHighlightWindow]
}
```

```text
1. 对每个可滑动起点计算 window score（与 bestHighlightWindow 相同公式）
2. 按 score 降序排序
3. 贪心选取：
   - 与已选段 start 间隔 < minGap 的跳过
   - score < bestScore * minScoreRatio 的停止
   - 最多 maxCount 个
4. 若结果为空或视频过短 → 回退为 1 段（0…min(N, videoDuration)）
```

### 5.3 随机选取

```swift
func pickRandomUnplayedWindow(
    mediaItemID: String,
    candidates: [ScoredHighlightWindow],
    store: HighlightExcerptSegmentStore,
    exhaustPolicy: HighlightExcerptExhaustPolicy,
    unplayedWeight: Double
) -> ScoredHighlightWindow?
```

```text
unplayed = candidates.filter { !store.contains(mediaItemID, $0.windowID) }

if unplayed.isEmpty:
    switch exhaustPolicy:
        resetAndRandom → store.clear(mediaItemID); unplayed = candidates
        pickBestRemaining → return candidates.first
        playFromStart → return fixed window (0, min(duration, excerptDuration))

return weightedRandom(unplayed, weights: score)   // 或均匀随机
```

---

## 6. 段级已播记录

### 6.1 `HighlightExcerptSegmentStore`（新建）

| 项 | 说明 |
|----|------|
| 磁盘路径 | `Caches/MediaAnalysis/segments/{mediaItemID}.json`（见 [媒体分析存储](media-analysis-store.md)） |
| 与视频级关系 | `PlayHistoryStore` 仍表示「整条看过」；SegmentStore 表示「哪几段 ⚡ 播过」 |

| API | 时机 |
|-----|------|
| `playedWindowIDs(for:)` | `activate` 选段前 |
| `markPlayed(mediaItemID, windowID)` | 节选 **播满** 触发 `onExcerptFinished`；或手动 seek 后播满该窗口 |
| `clear(for:)` | exhaust 重置；删视频；策略变更（可选） |
| `prune(validMediaItemIDs:)` | `ContentCatalog.reload()` |

**不计已播：** 只看了几秒就滑走；暂停未播满。

### 6.2 失效

| 事件 | 动作 |
|------|------|
| 视频 id 不在 catalog | `prune` |
| `deleteMediaItem` | 清除该 id segment 记录 |
| 节选策略 / 时长 / maxCandidates / minScoreRatio 变更 | 建议清除 **全部** segment 记录 |
| `AudioAnalysisProfile` 重分析（duration 或 buckets 变） | 清除该视频 segment；windowID 可能对不上 |

可选：profile 内增加 `analysisRevision`，写入 segment store，不一致则清空该条。

---

## 7. 模块改动

```mermaid
flowchart TB
    Prefs[HighlightExcerptPreferences]
    Profile[AudioAnalysisProfile]
    Sel[HighlightExcerptWindowSelector]
    SegStore[HighlightExcerptSegmentStore]
    Pick[pickRandomUnplayedWindow]
    Ctrl[HighlightExcerptController]
    Prewarm[HighlightExcerptAnalysisPrewarm]
    Align[HighlightExcerptPlaybackAlignment]

    Prefs --> Sel
    Prefs --> Pick
    Profile --> Sel --> Pick
    SegStore --> Pick
    Pick --> Ctrl
    Pick --> Align
    Profile --> Prewarm
    Ctrl -->|播满| SegStore
```

| 文件 | 变更 |
|------|------|
| `HighlightExcerptPreferences.swift` | 新增设置键、默认值、`preferencesDidChange` |
| `HighlightExcerptSettingsSection.swift` | 多段相关控件 |
| `HighlightExcerptWindowSelector.swift` | `candidateHighlightWindows` |
| `HighlightExcerptSegmentStore.swift` | **已实现** |
| `HighlightExcerptController.swift` | `activate` 走 pick + markPlayed |
| `HighlightExcerptAnalysisPrewarm.swift` | 预热 profile；对齐走 SessionCache / Picker |
| `HighlightExcerptPlaybackAlignment.swift` | seek 对齐本次 window |
| `ContentCatalog.swift` | 经 `MediaAnalysisStore.reconcile` / `remove` 清理 segment |
| `HighlightExcerptWindowSelectorTests.swift` | Top-K、minGap、pick 逻辑单测 |

**`AudioAnalysisCache`：** 结构可不变；候选段运行时从 profile 计算（轻量）。可选 Phase 2：把 `candidateWindows` 缓存进 profile 扩展字段。

---

## 8. 边界情况

| 情况 | 行为 |
|------|------|
| 短视频 &lt; 节选时长 | 单段 `0…duration`，随机无意义 |
| 能量平坦 | 候选 1～2 段，多样性有限 |
| **多段随机** 关闭 | 与 today 完全一致：`bestHighlightWindow` |
| 仅 1 个候选 | 每次相同 start（合理） |
| 用户手动 seek | `handleManualSeek` 更新当前 window；播满后 mark 该 `windowID` |
| 收藏 Tab / 重复进入 | 每次 `activate` 重新 pick（同一 session 滑走再滑回也算新一次进入） |

---

## 9. 分阶段实现

### Phase 1

- [x] `HighlightExcerptPreferences` 新键 + 设置 UI
- [x] `candidateHighlightWindows` + 单测
- [x] `HighlightExcerptSegmentStore`
- [x] `HighlightExcerptController` 集成 pick + markPlayed
- [x] `multi_segment_enabled == false` 时走旧路径

**验收：** 30s+ 测试片，同一条连续进入 5 次，至少 3 次 `start` 不同；段耗尽后重置再随机。

### Phase 2

- [x] `HighlightExcerptPlaybackAlignment` / Prewarm 与 pick 一致
- [x] 策略变更时清 segment store
- [ ] `analysisRevision` 失效链

### Phase 3（可选）

- [ ] 候选列表写入 profile 持久化
- [ ] 播放页「换一段」按钮（强制重 pick，不 mark 当前段）

---

## 10. 相关文档与代码

| 文档 | 内容 |
|------|------|
| [功能说明](features.md) | 用户面向能力列表 |
| [分析结果持久化缓存](analysis-cache.md) | `AudioAnalysisCache`、预分析 |
| [媒体分析存储与扩展路线](media-analysis-store.md) | manifest、`segments/` 路径 |

| 代码 | 路径 |
|------|------|
| 选段 | `LocalDouyin/Media/Audio/HighlightExcerptWindowSelector.swift` |
| 随机选取 | `LocalDouyin/Media/Audio/HighlightExcerptPicker.swift` |
| 段级已播 | `LocalDouyin/Data/MediaAnalysis/HighlightExcerptSegmentStore.swift` |
| Session 对齐 | `LocalDouyin/Media/Audio/HighlightExcerptSessionCache.swift` |
| 播放控制 | `LocalDouyin/Playback/HighlightExcerptController.swift` |
| 设置 | `LocalDouyin/Features/Settings/HighlightExcerptSettingsSection.swift` |
| 偏好 | `LocalDouyin/Shared/HighlightExcerptPreferences.swift` |
