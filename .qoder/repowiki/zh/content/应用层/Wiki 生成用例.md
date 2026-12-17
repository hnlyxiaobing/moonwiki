# Wiki 生成用例

<cite>
**本文引用的文件**   
- [src/mw/main.mbt](file://src/mw/main.mbt)
- [src/cli/main.mbt](file://src/cli/main.mbt)
- [README.md](file://README.md)
- [src/cli/commands.mbt](file://src/cli/commands.mbt)
- [src/app/usecases/generate.mbt](file://src/app/usecases/generate.mbt)
- [src/app/usecases/pipeline.mbt](file://src/app/usecases/pipeline.mbt)
- [src/core/plan/pages.mbt](file://src/core/plan/pages.mbt)
- [src/api/spi/fake_run_control.mbt](file://src/api/spi/fake_run_control.mbt)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与预算控制](#性能与预算控制)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：调用示例与参数说明](#附录调用示例与参数说明)

## 引言

`mw generate` 是 MoonWiki 的冷启动 Wiki 生成入口。它把 Git 仓库或本地源码目录转换为可提交、可评审、可增量更新的 Markdown Wiki，并把证据引用、页面计划、覆盖率、报告与状态文件一起物化到文件系统。

本文聚焦“从仓库扫描到页面生成”的完整执行流程，重点解释以下内容：

- `generate` 命令如何从 CLI 参数进入应用层用例。
- pipeline 管道各阶段的顺序、数据传递和错误传播方式。
- 页面 ID 生成规则与去重策略。
- 预算预留、结算、阈值告警与取消机制。
- 进度事件、NDJSON 输出与退出码判定。
- 常见调用示例与关键参数含义。

该文档既适合需要理解内部实现的开发者，也适合希望掌握参数行为、失败语义和产物结构的运维与使用者。

## 项目结构

MoonWiki 按依赖方向划分为四层：`core` 提供纯领域逻辑；`app` 负责编排；`api` 暴露 SPI 与 Session 门面；`cli` 负责参数、输出与退出码。`src/mw` 是唯一的可执行产品入口，其 `fn main` 直接委托给 `@cli.run_main()`；`src/cli` 则是一个库包，不再承担二进制命名职责。

```mermaid
graph TB
MW["唯一可执行入口<br/>src/mw/main.mbt"] --> CLIMain["CLI 库入口<br/>src/cli/main.mbt"]
CLIMain --> Commands["命令分发<br/>src/cli/commands.mbt"]
Commands --> SESSION["Session 门面<br/>api/session"]
SESSION --> USECASES["用例层<br/>app/usecases"]
USECASES --> PIPELINE["管道原语<br/>app/usecases/pipeline.mbt"]
USECASES --> CORE["核心领域<br/>core/*"]
USECASES --> RUNNER["调度与发布<br/>app/runner"]
SESSION --> SPI["SPI 契约<br/>api/spi"]
SPI --> PLATFORM["平台实现<br/>platform/*"]
```

**图表来源**
- [src/mw/main.mbt:1-8](file://src/mw/main.mbt#L1-L8)
- [src/cli/main.mbt:1-18](file://src/cli/main.mbt#L1-L18)
- [src/cli/commands.mbt:1-6](file://src/cli/commands.mbt#L1-L6)
- [src/app/usecases/pipeline.mbt:1-10](file://src/app/usecases/pipeline.mbt#L1-L10)

`src/mw/main.mbt` 不重复解析参数、不处理标准 I/O，也不持有退出码映射，只调用 `@cli.run_main()`。真正的进程入口位于 `src/cli/main.mbt`：它解析 `argv`，分派到 `run_generate_defaulted`、`run_update_defaulted`、`run_validate_defaulted` 等命令函数，并在最后统一调用 `@env.exit(code)`。因此，`mw generate` 的行为由 `cli` 组装 Session、构造选项、驱动用例并格式化结果。

**本节来源**
- [src/mw/main.mbt:1-8](file://src/mw/main.mbt#L1-L8)
- [src/cli/main.mbt:1-18](file://src/cli/main.mbt#L1-L18)
- [src/cli/main.mbt:21-48](file://src/cli/main.mbt#L21-L48)
- [src/cli/commands.mbt:1-6](file://src/cli/commands.mbt#L1-L6)
- [README.md:23-52](file://README.md#L23-L52)

## 核心组件

`mw generate` 的关键组件包括：

| 组件 | 职责 | 主要位置 |
|---|---|---|
| 可执行入口 | 唯一产品二进制入口，委托给 CLI 库 | [src/mw/main.mbt](file://src/mw/main.mbt) |
| CLI 进程入口 | 解析 argv、分派命令、统一退出码 | [src/cli/main.mbt](file://src/cli/main.mbt) |
| CLI 命令层 | 解析参数、构建 Source、装配 Session、打印摘要、映射退出码 | [src/cli/commands.mbt](file://src/cli/commands.mbt) |
| 生成用例 | 冷启动生成主流程、DAG 驱动、模型尝试、报告与发布事务 | [src/app/usecases/generate.mbt](file://src/app/usecases/generate.mbt) |
| 管道原语 | 快照、清单、图、分块、上下文、模型尝试与预算边界 | [src/app/usecases/pipeline.mbt](file://src/app/usecases/pipeline.mbt) |
| 页面规划 | 自动页数、硬上限、警告与范围收缩 | [src/core/plan/pages.mbt](file://src/core/plan/pages.mbt) |
| 运行控制 | 取消令牌与进度记录，供测试与 JSON 输出复用 | [src/api/spi/fake_run_control.mbt](file://src/api/spi/fake_run_control.mbt) |

`generate` 用例是本次文档的核心。它对外暴露一个带泛型服务的 `generate` 函数，接收 Git 访问、模型提供者、进度 sink、取消令牌与可选扩展类型，返回 `GenerateReport`。

**本节来源**
- [src/mw/main.mbt:1-8](file://src/mw/main.mbt#L1-L8)
- [src/cli/main.mbt:1-18](file://src/cli/main.mbt#L1-L18)
- [src/app/usecases/generate.mbt:29-44](file://src/app/usecases/generate.mbt#L29-L44)
- [src/app/usecases/pipeline.mbt:1-10](file://src/app/usecases/pipeline.mbt#L1-L10)
- [src/core/plan/pages.mbt:1-9](file://src/core/plan/pages.mbt#L1-L9)

## 架构总览

`mw generate` 的执行可以看作一条有向 pipeline：

1. **源准备**：CLI 将 source flag 转为 `Source`，支持远程 Git 分支、标签、提交或本地子目录。
2. **快照构建**：`git.prepare` → 清单流 → `inventory.build_manifest`，得到确定性 `Snapshot`。
3. **图分析**：读取 manifest 文本，构建包图。
4. **页面规划**：根据仓库规模、scope、页数上限与预算限制生成 `PlanResult`。
5. **检索与上下文**：对 eligible 文件分块，构建证据表与上下文包。
6. **DAG 驱动**：按拓扑波次调度页面，每个页面一次模型尝试。
7. **输出门控**：校验大小、链接、Mermaid、证据引用，必要时做一次有界修复。
8. **发布事务**：写入 artifact、manifest、report，最后提交 state。
9. **报告与预算保护**：计算覆盖率、预算阈值警告、结构化报告。

```mermaid
flowchart TD
Start["mw generate"] --> MWMain["src/mw/main.mbt 调用 cli.run_main()"]
MWMain --> Parse["CLI 解析参数与 Source"]
Parse --> Prepare["Git 准备与清单流"]
Prepare --> Snapshot["构建规范快照"]
Snapshot --> Graph["读取 manifest 并分析包图"]
Graph --> Plan["页面规划与页数上限"]
Plan --> DryRun{"dry-run?"}
DryRun --> |是| PlanOnly["返回计划与覆盖率"]
DryRun --> |否| Chunks["分块与证据上下文"]
Chunks --> DAG["构建调度器与 DAG"]
DAG --> Drive["拓扑波次驱动页面"]
Drive --> Model["预算预留后调用模型"]
Model --> Gate["输出安全门控与引用校验"]
Gate --> Publish["写入产物并提交状态"]
Publish --> Report["覆盖率、预算警告与报告"]
Report --> Exit["@env.exit 映射退出码"]
```

**图表来源**
- [src/mw/main.mbt:1-8](file://src/mw/main.mbt#L1-L8)
- [src/cli/main.mbt:1-18](file://src/cli/main.mbt#L1-L18)
- [src/cli/commands.mbt:377-498](file://src/cli/commands.mbt#L377-L498)
- [src/app/usecases/generate.mbt:53-142](file://src/app/usecases/generate.mbt#L53-L142)
- [src/app/usecases/pipeline.mbt:63-187](file://src/app/usecases/pipeline.mbt#L63-L187)
- [src/app/usecases/pipeline.mbt:257-321](file://src/app/usecases/pipeline.mbt#L257-L321)
- [src/app/usecases/generate.mbt:167-473](file://src/app/usecases/generate.mbt#L167-L473)

## 详细组件分析

### CLI 到 Session 的生成入口

CLI 层不持有业务规则，主要负责：

- 把 `GenerateFlags` 转换为 `GenerateOptions`。
- 校验 `--max-tokens`、`--max-cost`、`--max-pages`、`--scope`、`--allow-large-repo` 等约束。
- 通过 Session 门面调用 `session.generate(opts, rc)`。
- 根据 `partial`、警告、计划页数与 `--allow-partial` 判定退出码。
- 在 `--json` 模式下输出 NDJSON，否则输出人类可读摘要。

`run_generate` 会先打印页数上限与 scope 降级警告，再构建选项，然后调用 Session。若成功，则统计 accepted 与 failed 页面，并在 JSON 模式输出结构化行。

```mermaid
sequenceDiagram
participant User as "用户"
participant MW as "唯一可执行入口 src/mw"
participant CLIMain as "CLI 库入口 src/cli/main"
participant CLI as "CLI 命令层"
participant Session as "Session 门面"
participant UseCase as "generate 用例"
participant Pipeline as "pipeline 原语"
participant Runner as "调度与发布"
User->>MW : "mw generate <source> [flags]"
MW->>CLIMain : "@cli.run_main()"
CLIMain->>CLI : "run_generate_defaulted(argv)"
CLI->>CLI : "解析 flags 并构建 Source"
CLI->>Session : "generate(GenerateOptions, RunControl)"
Session->>UseCase : "generate(services, options, cancel)"
UseCase->>Pipeline : "prepare / snapshot / graph / plan"
Pipeline-->>UseCase : "Snapshot / PlanResult"
UseCase->>Runner : "Scheduler + DAG"
UseCase->>Pipeline : "chunks / evidence / context"
UseCase->>UseCase : "拓扑驱动页面"
UseCase->>Pipeline : "model_attempt"
Pipeline-->>UseCase : "ModelResponse"
UseCase->>UseCase : "输出门控与渲染"
UseCase->>Runner : "PublishTransaction"
Runner-->>UseCase : "phase / committed spend"
UseCase-->>CLI : "GenerateReport"
CLI-->>CLIMain : "CliOutcome"
CLIMain-->>User : "摘要、warnings 或 NDJSON"
CLIMain->>CLIMain : "@env.exit(mapped_code)"
```

**图表来源**
- [src/mw/main.mbt:1-8](file://src/mw/main.mbt#L1-L8)
- [src/cli/main.mbt:1-18](file://src/cli/main.mbt#L1-L18)
- [src/cli/main.mbt:21-48](file://src/cli/main.mbt#L21-L48)
- [src/cli/commands.mbt:621-693](file://src/cli/commands.mbt#L621-L693)
- [src/app/usecases/generate.mbt:29-473](file://src/app/usecases/generate.mbt#L29-L473)
- [src/app/usecases/pipeline.mbt:327-379](file://src/app/usecases/pipeline.mbt#L327-L379)

**本节来源**
- [src/mw/main.mbt:1-8](file://src/mw/main.mbt#L1-L8)
- [src/cli/main.mbt:1-18](file://src/cli/main.mbt#L1-L18)
- [src/cli/main.mbt:21-48](file://src/cli/main.mbt#L21-L48)
- [src/cli/commands.mbt:377-498](file://src/cli/commands.mbt#L377-L498)
- [src/cli/commands.mbt:621-693](file://src/cli/commands.mbt#L621-L693)

### Pipeline 管道阶段

`generate` 注释中明确列出了 pipeline 顺序：

1. `source/trust -> git.prepare -> manifest stream -> inventory.build_manifest`
2. `graph.analyze -> plan.plan`
3. `[dry-run short-circuit]`
4. `retrieval chunk/index -> context evidence selection`
5. `runner Scheduler DAG drive`
6. `per-page: BudgetLedger.reserve -> ModelProvider.complete -> settle/cancel -> document validate`
7. `reporting coverage/report -> runner PublishTransaction`

#### 快照阶段

`collect_raw_files` 通过 `git.manifest` 分批收集元数据，再把 `FileEntry` 转为 `RawFileEntry`。随后 `build_canonical_snapshot` 把 SPI policy 翻译为 core `InventoryPolicy`，并调用 `inventory.build_manifest` 得到权威 `Snapshot`。

这个快照是后续图、计划、检索、变更比较的唯一权威输入，而不是直接依赖 git diff 或 commit identity。

#### 图与清单阶段

`collect_manifest_texts` 遍历 snapshot 中 eligible 条目，识别 manifest 文件名，读取内容并解码为 UTF-8。单个 manifest 读取失败不会中断整个图构建。`build_graph` 使用 `GraphInput::make` 校验快照与 manifest 配对，再调用 `graph.analyze`。

#### 检索与上下文阶段

`read_chunks_tracked` 遍历 eligible 文件，读取正文、解码、构造 `ChunkInput` 并分块。读取失败、chunk 构造失败或分块失败都计入 skipped，不会中止生成。当前 generate/update/index-rebuild 路径不构建内存 BM25 索引；BM25 只在 `search` 中按需构建。

上下文包通过 `build_context_pack_checked` 构建，包含证据表、白名单、敏感信息扫描与选择策略。敏感发现以 category、evidence id、path、offset 形式记录为 warning，不会把敏感内容送入模型请求。

**本节来源**
- [src/app/usecases/pipeline.mbt:63-187](file://src/app/usecases/pipeline.mbt#L63-L187)
- [src/app/usecases/pipeline.mbt:193-241](file://src/app/usecases/pipeline.mbt#L193-L241)
- [src/app/usecases/pipeline.mbt:257-321](file://src/app/usecases/pipeline.mbt#L257-L321)
- [src/app/usecases/generate.mbt:144-166](file://src/app/usecases/generate.mbt#L144-L166)

### 页面 ID 生成与去重策略

页面 ID 由 `canonical_page_id` 决定：

- 如果 package root 为空字符串，即仓库根只有一个包，则使用固定 ID `overview`。
- 否则直接使用 package root 字符串作为 page id。

这种设计避免空字符串成为无效 page id，同时保持非根包的既有 page id 不变，从而保证 golden output 不被破坏。

去重发生在多个层面：

| 场景 | 去重方式 |
|---|---|
| 报告中的页面身份 | 所有 planned、written、failed、preserved、manual 数组先经 `canonical_ids` 归一，再用线性唯一追加合并 |
| 模型尝试 reserve id | 基础 id 为 `run_id + ":" + node_id.id()`，每次 attempt 追加 `:attempt-n`，使重试独立计费 |
| 证据项 | 证据由 chunk id、路径、行号与内容哈希构成，空文本 chunk 被跳过 |
| 已接受来源 | `accepted_sources` 使用线性插入去重，避免 frontmatter 中出现重复路径 |

```mermaid
flowchart TD
Root["package_root"] --> Check{"是否为空字符串?"}
Check --> |是| Overview["page_id = overview"]
Check --> |否| Keep["page_id = package_root"]
Overview --> Dedup["报告与状态中的 canonical_ids 去重"]
Keep --> Dedup
Dedup --> Stable["稳定用于 state.json、report.json 与增量匹配"]
```

**图表来源**
- [src/app/usecases/generate.mbt:480-502](file://src/app/usecases/generate.mbt#L480-L502)
- [src/app/usecases/generate.mbt:1355-1363](file://src/app/usecases/generate.mbt#L1355-L1363)

**本节来源**
- [src/app/usecases/generate.mbt:480-502](file://src/app/usecases/generate.mbt#L480-L502)
- [src/app/usecases/generate.mbt:1294-1363](file://src/app/usecases/generate.mbt#L1294-L1363)

### 预算控制、进度跟踪与取消机制

#### 预算控制

预算遵循“先预留最坏情况，结束后结算实际值”的规则：

- 每次模型尝试前调用 `ledger.reserve(reserve_id, worst_tokens, worst_cost)`。
- 调用成功后调用 `model.complete(request, cancel)`。
- 成功时按 token 数估算 cost 并调用 `ledger.settle(reserve_id, tokens, cost)`。
- 失败或取消时调用 `ledger.cancel(reserve_id)`，防止预算泄漏。
- 重试由外部 retry 逻辑驱动，每次 attempt 都是独立的 reserve/settle 周期，但共用同一个 repository budget。

运行时还会检查是否达到 80% 阈值：

- `budget_threshold_reached` 使用整数运算，避免大数乘法溢出。
- `budget_threshold_warnings` 分别对 `--max-tokens` 与 `--max-cost` 生成确定性 warning。
- 这些 warning 加入 `warnings`，最终进入 `report.json` 与 stderr。

当所有计划页面都失败且没有成功页面时，`generate` 返回 `Spi(Provider)`，对应 exit code 7，而不是 partial success。

#### 进度跟踪

进度事件通过 `emit_progress` 发送，失败会被静默降级，因为进度失败不应中断 pipeline。`run_event` 构造 `RunEvent`，携带 kind、run_id、seq 与 text。

CLI 层支持两种 RunControl：

- 默认控制：使用 `RecordingProgressSink`，便于 L0 测试断言事件。
- JSON 控制：使用 `JsonProgressSink`，把每个 `RunEvent` 序列化为 stdout 上的 NDJSON 一行。

#### 取消机制

取消令牌贯穿 pipeline：

- `check_cancel` 在关键阶段检查 `cancel.is_cancelled()`，返回 `Cancelled`。
- `model_attempt` 在 reserve 前检查取消。
- `generate` 的 DAG 驱动循环在每批 ready 节点前后检查取消，并调用 `scheduler.dag().cancel_all()`。
- 取消后设置 `cancelled_run = true`，影响 `partial` 判定。

```mermaid
flowchart TD
Start["模型尝试开始"] --> CancelCheck{"取消令牌已触发?"}
CancelCheck --> |是| CancelErr["返回 Cancelled"]
CancelCheck --> |否| Reserve["BudgetLedger.reserve"]
Reserve --> ReserveOk{"预留成功?"}
ReserveOk --> |否| ReserveErr["返回预算错误"]
ReserveOk --> |是| Call["ModelProvider.complete"]
Call --> CallOk{"调用成功?"}
CallOk --> |否| CancelReserve["ledger.cancel 释放预留"]
CancelReserve --> ProviderErr["返回 Provider 错误"]
CallOk --> |是| Settle["按 token 估算 cost 并 settle"]
Settle --> Return["返回 ModelResponse"]
```

**图表来源**
- [src/app/usecases/pipeline.mbt:327-379](file://src/app/usecases/pipeline.mbt#L327-379)
- [src/app/usecases/generate.mbt:193-271](file://src/app/usecases/generate.mbt#L193-271)
- [src/app/usecases/generate.mbt:1202-1246](file://src/app/usecases/generate.mbt#L1202-1246)

**本节来源**
- [src/app/usecases/pipeline.mbt:15-40](file://src/app/usecases/pipeline.mbt#L15-L40)
- [src/app/usecases/pipeline.mbt:327-379](file://src/app/usecases/pipeline.mbt#L327-379)
- [src/app/usecases/generate.mbt:193-271](file://src/app/usecases/generate.mbt#L193-271)
- [src/app/usecases/generate.mbt:435-448](file://src/app/usecases/generate.mbt#L435-448)
- [src/api/spi/fake_run_control.mbt:1-10](file://src/api/spi/fake_run_control.mbt#L1-L10)

### 页面输出门控与渲染

模型响应进入 `process_page_output` 后，会尝试解析严格 PageIr JSON：

- 若解析成功，则渲染 Markdown，并校验链接与证据引用。
- 若解析失败，则当作普通 Markdown，仅校验链接。
- 无论哪种分支，原始 provider JSON 都不会直接发布；PageIr 分支会把 trimmed body 作为 sidecar 记录。

`output_withhold_reason` 执行严格门控：

- 超过 `MAX_GENERATED_PAGE_CHARS` 的输出被拒绝。
- 原始 HTML、图片语法、未终止或未解析的 Mermaid fence 被拒绝。
- 以 `{` 开头的 JSON 必须能解析为合法 PageIr，且证据引用必须通过白名单校验。

`prepare_model_output` 在拒绝前允许一次有界修复：

- 只对 `unsafe-markup` 尝试 `sanitize_model_markdown`。
- 修复次数有限制，修复后再次走同一严格门控。
- 修复后的 body 会携带 `sanitized_reason`，用于诊断但不回显负载。

```mermaid
flowchart TD
Body["模型响应体"] --> Size{"是否超过单页字符上限?"}
Size --> |是| Withhold["拒绝并记录 oversized-output"]
Size --> |否| Links["校验链接"]
Links --> Unsafe{"是否存在 unsafe markup?"}
Unsafe --> |是| Repair{"是否可修复?"}
Repair --> |否| Withhold
Repair --> |是| Fix["有界修复并重新校验"]
Fix --> FixOk{"修复后仍安全?"}
FixOk --> |否| Withhold
FixOk --> |是| Sanitized["标记 sanitized_reason"]
Unsafe --> |否| JsonCheck{"是否像 JSON?"}
JsonCheck --> |是| IrParse["解析 PageIr 并校验引用"]
IrParse --> IrOk{"引用有效?"}
IrOk --> |否| Withhold
IrOk --> |是| Render["渲染 Markdown"]
JsonCheck --> |否| Render
Render --> Done["生成 ProcessedPage"]
```

**图表来源**
- [src/app/usecases/generate.mbt:855-888](file://src/app/usecases/generate.mbt#L855-L888)
- [src/app/usecases/generate.mbt:935-975](file://src/app/usecases/generate.mbt#L935-L975)
- [src/app/usecases/generate.mbt:1100-1130](file://src/app/usecases/generate.mbt#L1100-L1130)

**本节来源**
- [src/app/usecases/generate.mbt:855-888](file://src/app/usecases/generate.mbt#L855-L888)
- [src/app/usecases/generate.mbt:935-975](file://src/app/usecases/generate.mbt#L935-L975)
- [src/app/usecases/generate.mbt:1100-1130](file://src/app/usecases/generate.mbt#L1100-L1130)

### 发布事务与状态提交

发布事务在 `accepted_count > 0` 时执行：

1. 把所有成功页面的 page id 加入 artifact。
2. 调用 `emit_artifacts` 写出产物。
3. 绑定 manifest blob 与 report blob。
4. 若 ledger 无 pending reserve，则调用 `commit_state`。
5. 若仍有 pending reserve，则改为 `partial_publish` 并记录 warning。

`commit_state` 会再次检查 `is_idle`，确保没有 in-flight budget。即使 settled spend 不为零，只要没有 pending reserve，state 仍可提交。

**本节来源**
- [src/app/usecases/generate.mbt:388-433](file://src/app/usecases/generate.mbt#L388-L433)

### 报告与覆盖率

`build_report` 汇总以下信息：

- planned、written、failed 页面 id。
- 结构化 page outcomes，优先级为 manual > preserved > failed > generated > pending。
- phase timing、usage、validation summary、coverage input。
- pricing provenance，记录价格表来源与更新时间。
- cost_capped 与 partial 标志。

覆盖率基于 snapshot 中所有 eligible 条目构建，full generate 不跳过任何 eligible 文件。

**本节来源**
- [src/app/usecases/generate.mbt:1182-1200](file://src/app/usecases/generate.mbt#L1182-1200)
- [src/app/usecases/generate.mbt:1294-1456](file://src/app/usecases/generate.mbt#L1294-L1456)

## 依赖关系分析

`generate` 用例依赖以下子系统：

```mermaid
graph LR
Generate["generate 用例"] --> Pipeline["pipeline 原语"]
Generate --> Plan["core/plan"]
Generate --> Retrieval["core/retrieval"]
Generate --> Context["core/context"]
Generate --> Document["core/document"]
Generate --> Reporting["core/reporting"]
Generate --> Runner["app/runner"]
Pipeline --> GitAccess["spi.GitAccess"]
Pipeline --> ModelProvider["spi.ModelProvider"]
Pipeline --> ProgressSink["spi.ProgressSink"]
Pipeline --> CancellationToken["spi.CancellationToken"]
```

**图表来源**
- [src/app/usecases/generate.mbt:29-44](file://src/app/usecases/generate.mbt#L29-L44)
- [src/app/usecases/pipeline.mbt:1-10](file://src/app/usecases/pipeline.mbt#L1-L10)

依赖方向保持单向：`core` 不访问文件系统、网络、时钟或随机源；`app` 只做编排并通过注入 SPI；`platform` 实现 SPI；`cli` 只调用 api。

**本节来源**
- [README.md:23-52](file://README.md#L23-L52)
- [src/app/usecases/pipeline.mbt:1-10](file://src/app/usecases/pipeline.mbt#L1-L10)

## 性能与预算控制

### 最小必要工作

性能开发计划指出，冷启动 generate 的必要数据流应为：

- 一次 source/snapshot 准备。
- 一次 manifest 元数据枚举。
- 图分析与页面计划。
- 每个所需文件的内容最多读取一次。
- 每个文件最多分块一次。
- evidence/context。
- P 次必要的模型 attempt。
- 一次索引序列化。
- 每个发布产物一次语义归一化、摘要和事务写入。

BM25 不是 generate 的必要工作；当前持久化的是 chunks 与 manifest，`search` 在内存中构建 BM25。

### 预算与成本

- `--max-tokens` 始终可用，不需要价格表。
- `--max-cost` 需要用户维护的价格表；缺失时会返回 exit 2，并提示初始化价格表。
- 预算阈值警告在达到 80% 时生成，不会因时间戳或事件顺序变化而改变。
- 全部页面失败时返回 exit 7；超出 token 或 cost 上限时返回 exit 5。

### 页数上限

`effective_page_cap` 根据 eligible 文件数量自动选择页数：

| 条件 | 自动页数 |
|---|---|
| 不超过 500 个 eligible 文件 | 10 |
| 不超过 5,000 个 eligible 文件 | 18 |
| 超过 5,000 个 eligible 文件 | 25 |

所有取值都会被 30 页硬上限钳制。若计划页数少于 6 页，会生成 “content may be insufficient” 警告。

**本节来源**
- [src/core/plan/pages.mbt:10-85](file://src/core/plan/pages.mbt#L10-L85)
- [src/core/plan/pages.mbt:93-111](file://src/core/plan/pages.mbt#L93-L111)
- [src/cli/commands.mbt:419-465](file://src/cli/commands.mbt#L419-L465)
- [src/app/usecases/generate.mbt:1202-1246](file://src/app/usecases/generate.mbt#L1202-1246)

## 故障排查指南

| 现象 | 可能原因 | 排查建议 |
|---|---|---|
| 立即返回 exit 2 | 缺少 source、`--max-cost` 缺少价格表、`--max-pages` 非法 | 检查 CLI 参数与 `mw config pricing init` |
| exit 3 | 仓库访问失败、网络或 Token 问题 | 检查 `--source-token-env`、代理、CA 与远程地址 |
| exit 4 | 超出仓库限制或 Monorepo 未加 `--allow-partial` | 调整 inventory policy 或显式允许部分运行 |
| exit 5 | 超出 token 或 cost 上限 | 查看 “budget exhausted” 与 “budget warning” |
| exit 6 | 链接、Mermaid 或引用校验失败 | 使用 `mw validate` 并检查 `.moonwiki/state.json` |
| exit 7 | 所有模型尝试失败 | 查看 warnings 中最后一个 model cause |
| exit 8 | 内部错误 | 检查日志、snapshot 与 plan 一致性 |

常见问题定位点：

- 若 `partial` 为 true，检查是否有 cancelled run、failed pages 或 cost_capped。
- 若 publish phase 不是最终状态，检查 ledger 是否仍有 pending reserve。
- 若页面被 withheld，检查 oversized-output、unsafe-markup、malformed-json 或 invalid-references。
- 若增量更新无模型调用，确认 snapshot fingerprint 与 change report 的 no_change 标志。

**本节来源**
- [src/cli/commands.mbt:621-693](file://src/cli/commands.mbt#L621-L693)
- [src/app/usecases/generate.mbt:358-379](file://src/app/usecases/generate.mbt#L358-L379)
- [src/app/usecases/generate.mbt:935-975](file://src/app/usecases/generate.mbt#L935-L975)
- [src/app/usecases/generate.mbt:388-433](file://src/app/usecases/generate.mbt#L388-L433)

## 结论

`mw generate` 是一个以确定性控制面为核心的 Wiki 生成流程。仓库扫描、快照、图、计划、检索、上下文、DAG 调度、模型尝试、输出门控、发布事务与报告共同构成一条可审计、可恢复、可退化的 pipeline。

关键设计要点包括：

- `src/mw` 是唯一可执行产品入口，`src/cli` 是库包，进程入口与退出码统一由 `src/cli/main.mbt` 管理。
- 快照是权威输入，增量正确性由 manifest 与指纹决定。
- 页面 ID 对仓库根进行特殊映射，报告与状态统一去重。
- 每次模型尝试都有独立的 reserve/settle 周期，重试共享仓库预算。
- 取消令牌贯穿 pipeline，失败与取消都会传播到 DAG。
- 输出门控优先拒绝，仅在 unsafe-markup 时做一次有界修复。
- 预算阈值警告与结构化报告让成本与风险可观测。

对于使用者，最重要的是理解 `--dry-run`、`--max-tokens`、`--max-cost`、`--max-pages`、`--scope` 与 `--allow-partial` 的组合语义；对于开发者，最重要的是保持 core 纯函数、app 只编排、SPI 冻结、platform 只实现契约的依赖方向。

## 附录：调用示例与参数说明

### 常用调用示例

| 场景 | 命令 | 说明 |
|---|---|---|
| 一次性生成 | `mw generate https://github.com/owner/repo` | 默认输出到 `wiki/` |
| 指定输出目录 | `mw generate https://github.com/owner/repo --out 'C:\...\wiki'` | 绝对路径时 state 落在父目录 |
| 只看计划 | `mw generate https://github.com/owner/repo --dry-run` | 不调用模型，不推进发布事务 |
| 增量更新 | `mw update https://github.com/owner/repo` | 无变化时 0 次模型调用 |
| 校验 Wiki | `mw validate` | 链接、Mermaid、frontmatter 与引用 |
| 搜索索引 | `mw search "parse toml"` | 本地 BM25 检索 |
| 管理配置 | `mw config --user list` | 查看用户级可信配置 |

### 关键参数

| 参数 | 作用 | 注意事项 |
|---|---|---|
| `--out` | 输出目录，默认 `wiki` | 绝对路径会影响 state 位置 |
| `--lang` | 语言，默认中文 | 影响 prompt 与报告 |
| `--dry-run` | 只输出计划与覆盖率 | 不写产物、不调用模型 |
| `--allow-partial` | 允许部分运行 | 失败较多时仍需显式允许 |
| `--max-tokens` | token 硬上限 | 不需要价格表 |
| `--max-cost` | 成本硬上限 | 需要价格表，否则 exit 2 |
| `--max-pages` | 页数上限，支持 `auto` | 最终被 30 页硬上限钳制 |
| `--scope` | `auto`、`all`、`changed`、`packages:<glob>` | `all` 需 `--allow-large-repo` |
| `--include` / `--exclude` | inventory 过滤规则 | CLI 值可放宽默认 include |
| `--packages` / `--exclude-packages` | 强制纳入或排除包 | 排除优先 |
| `--token-env` | 模型凭据环境变量名 | 只有显式给出时才回退 git 凭据 |
| `--source-token-env` | 远程 git 凭据环境变量名 | 仅作用于远程 git |

### 退出码速查

| 退出码 | 含义 |
|---|---|
| 0 | 成功 |
| 2 | 参数或配置错误 |
| 3 | 仓库访问失败 |
| 4 | 超出仓库限制或 scope 收缩 |
| 5 | 超出 token 或 cost 上限 |
| 6 | 校验失败 |
| 7 | 模型调用失败且无法重试 |
| 8 | 内部错误 |

**本节来源**
- [README.md:96-221](file://README.md#L96-L221)
- [src/cli/commands.mbt:870-907](file://src/cli/commands.mbt#L870-L907)
- [src/cli/commands.mbt:419-498](file://src/cli/commands.mbt#L419-L498)