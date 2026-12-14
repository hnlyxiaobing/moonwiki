# Wiki 生成方法

<cite>
**本文引用的文件**
- [facade.mbt](file://src/api/session/facade.mbt)
- [generate.mbt](file://src/app/usecases/generate.mbt)
- [dto.mbt](file://src/app/usecases/dto.mbt)
- [pkg.generated.mbti](file://src/app/usecases/pkg.generated.mbti)
- [persist.mbt](file://src/cli/persist.mbt)
- [generate_test.mbt](file://src/app/usecases/generate_test.mbt)
- [session_test.mbt](file://src/api/session/session_test.mbt)
- [cli_test.mbt](file://src/cli/cli_test.mbt)
- [wiki-generation-performance-development-plan.md](file://docs/optimization/wiki-generation-performance-development-plan.md)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考虑](#性能考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：调用示例与错误处理](#附录调用示例与错误处理)

## 简介

本文档面向需要调用 MoonWiki Wiki 冷启动生成能力的开发者，重点说明 `Session::generate()` 的完整签名、`GenerateOptions` 参数含义、`GenerateReport` 返回值结构、冷启动工作流程、`dry_run` 模式的作用与使用场景，以及性能与资源管理建议。

`Session::generate()` 是面向外部调用的同步门面函数。它复用已创建的 `Session` 中的 Git、模型和嵌入服务，构造一次运行专用的取消令牌，驱动 `app:usecases.generate` 完成仓库快照、图分析、页面规划、内容生成、覆盖率统计、报告生成与发布事务提交等步骤。当 `options.dry_run` 为真时，流程在计划阶段后短路，返回计划与覆盖率，不调用模型、不构建索引、不推进发布状态。

## 项目结构

Wiki 生成能力由三层组成：

- **API 层**：`src/api/session/facade.mbt` 暴露 `Session::generate()`，负责 Session 生命周期检查、取消令牌绑定、服务组装与错误包装。
- **用例层**：`src/app/usecases/generate.mbt` 实现冷启动生成流水线，包括快照准备、清单收集、图分析、计划、Dry-run 短路、检索分块、上下文证据、调度器 DAG、模型调用、输出处理、覆盖率、发布事务与报告。
- **数据契约层**：`src/app/usecases/dto.mbt` 与 `src/app/usecases/pkg.generated.mbti` 定义 `GenerateOptions`、`GenerateReport`、`GeneratedPage` 等类型。

```mermaid
graph TB
Caller["调用方"] --> Facade["Session::generate<br/>api/session/facade.mbt"]
Facade --> Services["Services<br/>app/usecases"]
Facade --> UseCase["generate<br/>app/usecases/generate.mbt"]
UseCase --> Snapshot["Git 快照与清单"]
UseCase --> Graph["图分析"]
UseCase --> Plan["页面计划"]
UseCase --> DryRun{"dry_run ?"}
DryRun --> |是| ReportDry["返回计划与覆盖率"]
DryRun --> |否| Retrieval["检索分块与证据"]
Retrieval --> Context["上下文打包"]
Context --> Scheduler["调度器 DAG"]
Scheduler --> Model["模型调用"]
Model --> Output["页面输出处理"]
Output --> Coverage["覆盖率"]
Coverage --> Publish["发布事务"]
Publish --> Final["GenerateReport"]
```

**图表来源**
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [generate.mbt:1-474](file://src/app/usecases/generate.mbt#L1-L474)

**章节来源**
- [facade.mbt:1-51](file://src/api/session/facade.mbt#L1-L51)
- [generate.mbt:1-474](file://src/app/usecases/generate.mbt#L1-L474)

## 核心组件

### `Session::generate()` 方法签名

`Session::generate()` 是一个泛型门面函数，其关键特征如下：

- **接收者**：`self : Session[G, M, E]`，其中 `G` 是 Git 访问 SPI，`M` 是模型提供者 SPI，`E` 是嵌入 SPI。
- **输入参数**：
  - `options : @usecases.GenerateOptions`：冷启动生成的全部配置。
  - `rc : RunControl[P, C]`：进度与取消控制，`P` 是进度 Sink，`C` 是取消令牌。
- **返回值**：`Result[@usecases.GenerateReport, SessionError]`。成功时返回 `GenerateReport`；失败时返回 `SessionError`，其中用例层错误会被包装为 `UseCase(...)`。

门面层的职责包括：

1. 检查 Session 是否已关闭，若关闭则返回 `Closed`。
2. 检查调用方传入的取消令牌是否已取消，若已取消则直接返回 `Cancelled`。
3. 创建本次运行的专用取消令牌，并注册回调，使调用方取消或 Session 关闭能传播到本次运行。
4. 使用 Session 持有的 Git、模型、嵌入服务和进度 Sink 构造 `Services`。
5. 调用 `@usecases.generate(services, options, run_token)`。
6. 释放取消回调，清理运行令牌，并将用例层错误转换为 `SessionError::UseCase`。

**章节来源**
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)

### `GenerateOptions` 参数配置

`GenerateOptions` 是冷启动生成的输入对象。所有时间、身份值都由调用方注入，用例层不读取时钟也不生成随机 ID。

| 字段 | 类型 | 作用 |
|---|---|---|
| `run_id` | `String` | 本次运行标识，用于事件、请求 ID、报告与状态关联。 |
| `source` | `@spi.Source` | 仓库来源描述，供 Git 访问 SPI 准备快照。 |
| `inventory_policy` | `@spi.InventoryPolicy` | 清单策略，决定哪些包参与生成。 |
| `model_name` | `String` | 要使用的模型名称。 |
| `provider` | `String` | 模型提供者名称。 |
| `language` | `String` | 生成内容的语言。 |
| `generated_at` | `String` | 生成时间戳，由调用方提供。 |
| `dry_run` | `Bool` | 是否为 Dry-run。为真时只返回计划与覆盖率，不调用模型、不构建索引、不推进发布状态。 |
| `budget` | `@runner.BudgetCaps` | 预算上限，包含最大 token 数与最大成本。 |
| `scope` | `@plan.ScopePolicy` | 范围策略，默认 `Auto`。 |
| `max_pages` | `Int32` | 页面数量上限。`0` 表示自动推导，正数值会被限制到 30 页硬上限。 |
| `bytes_per_token` | `Double` | token 估算字节系数。 |
| `price_per_1k` | `Double` | 每千 token 价格，用于成本估算。 |
| `pricing_source` | `String?` | 产生 `price_per_1k` 的用户维护价格表路径。未应用价格行时为 `None`。 |
| `pricing_updated_at` | `String?` | 价格表的更新时间来源。 |
| `source_link_mode` | `@document.SourceLinkMode` | 源码链接模式。 |
| `source_link_commit` | `String?` | 源码链接对应的提交。 |
| `source_link_remote_base` | `String?` | 源码链接远程基地址。 |

`GenerateOptions::default()` 提供离线安全默认值：无限预算、自动范围、相对源码链接、零定价，使 L0 测试中成本估算确定为零。

**章节来源**
- [dto.mbt:93-161](file://src/app/usecases/dto.mbt#L93-L161)

### `GenerateReport` 返回值结构

`GenerateReport` 是 `generate` 用例的结果聚合对象。

| 字段 | 类型 | 含义 |
|---|---|---|
| `run_id` | `String` | 本次运行标识。 |
| `snapshot` | `@model.Snapshot` | 规范化的仓库快照。 |
| `plan` | `@plan.PlanResult` | 页面计划结果，包含计划页数、包含页数、代价上限等信息。 |
| `pages` | `Array[GeneratedPage]` | 每个页面的生成结果，包括成功页面与占位失败页面。 |
| `coverage` | `@reporting.CoverageSummary` | 覆盖率摘要。 |
| `report` | `@reporting.Report?` | 渲染后的报告。Dry-run 时为 `None`。 |
| `committed_tokens` | `Int64` | 已结算的 token 数。 |
| `committed_cost_cents` | `Int64` | 已结算的成本（美分）。 |
| `publish_phase` | `@runner.PublishPhase` | 发布阶段。Dry-run 保持 `Idle`。 |
| `partial` | `Bool` | 是否为部分成功。可能因取消、页面失败或预算封顶导致。 |
| `chunks_built` | `Int32` | 构建的分块数量。Dry-run 为 0。 |
| `warnings` | `Array[String]` | 警告列表，包括计划警告、敏感信息扫描警告、预算阈值警告及页面级失败原因。 |

`GeneratedPage` 表示单个页面产物：

| 字段 | 类型 | 含义 |
|---|---|---|
| `page_id` | `String` | 规范化页面 ID。根包映射为 `overview`，非根包使用包路径。 |
| `package_root` | `String` | 包根路径。 |
| `markdown` | `String` | 渲染后的 Markdown 正文。 |
| `fingerprint` | `String` | Markdown 的稳定哈希。 |
| `validation_ok` | `Bool` | 文档层校验结果。 |
| `success` | `Bool` | 页面是否成功生成。失败时会写入占位页面。 |
| `ir_json` | `String?` | 模型返回的严格 PageIr JSON。解析为 IR 时存在，否则为 `None`。 |

`GenerateReport` 还提供两个便捷方法：

- `accepted_count()`：统计 `success == true` 的页面数。
- `failed_count()`：统计失败或占位页面数。

**章节来源**
- [dto.mbt:163-224](file://src/app/usecases/dto.mbt#L163-L224)
- [pkg.generated.mbti:206-232](file://src/app/usecases/pkg.generated.mbti#L206-L232)

## 架构总览

`Session::generate()` 的冷启动生成流程可分为以下阶段：

1. **Session 前置检查**：关闭检查、取消检查、运行令牌绑定。
2. **快照准备**：通过 Git SPI 准备仓库，收集原始文件，构建规范快照。
3. **清单与图分析**：收集清单文本，构建包依赖图。
4. **页面计划**：根据快照、图、范围策略、预算与页面上限生成计划。
5. **Dry-run 短路**：若 `dry_run` 为真，计算覆盖率并返回，不调用模型。
6. **检索与上下文**：读取分块，构建证据，构建带敏感信息扫描的上下文包。
7. **调度器 DAG**：基于计划构建有向无环图。
8. **页面生成循环**：按拓扑波次处理就绪页面，预留预算，调用模型，处理输出，记录成功或失败。
9. **覆盖率与发布**：计算覆盖率，添加产物、绑定清单与报告，提交状态。
10. **预算保护与报告**：检查预算阈值，生成最终报告。

```mermaid
flowchart TD
Start["开始"] --> Check["Session 关闭与取消检查"]
Check --> Prepare["Git 快照与清单"]
Prepare --> Graph["图分析"]
Graph --> Plan["页面计划"]
Plan --> DryRun{"dry_run ?"}
DryRun --> |是| CoverageDry["计算覆盖率"]
CoverageDry --> ReturnDry["返回 GenerateReport"]
DryRun --> |否| Chunks["读取分块与证据"]
Chunks --> Context["上下文打包"]
Context --> DAG["构建调度器 DAG"]
DAG --> Loop{"还有就绪页面？"}
Loop --> |是| Attempt["预留预算并调用模型"]
Attempt --> Result{"模型响应？"}
Result --> |成功| Process["输出处理与校验"]
Result --> |失败| Fail["记录失败页面"]
Process --> Next["标记完成并继续"]
Fail --> Next
Next --> Loop
Loop --> |否| Coverage["计算覆盖率"]
Coverage --> Publish["发布事务"]
Publish --> Report["生成报告"]
Report --> End["返回 GenerateReport"]
```

**图表来源**
- [generate.mbt:29-474](file://src/app/usecases/generate.mbt#L29-L474)

**章节来源**
- [generate.mbt:1-474](file://src/app/usecases/generate.mbt#L1-L474)

## 详细组件分析

### `Session::generate()` 门面实现

门面函数是外部调用的唯一入口。它不实现业务逻辑，而是保证：

- Session 可用。
- 取消语义正确。
- 每次调用拥有独立运行令牌。
- 服务实例来自 Session。
- 用例层错误被统一包装。

如果 Session 已关闭，返回 `SessionError::Closed`。如果调用方取消令牌已取消，返回 `SessionError::UseCase(UseCaseError::Cancelled)`。

**章节来源**
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)

### 冷启动生成流水线

`generate` 用例是冷启动的核心。其注释明确列出了流水线顺序：源与信任检查、Git 准备、清单流、库存清单构建、图分析、计划、可选 Dry-run 短路、检索分块与索引、上下文证据选择、调度器 DAG 驱动、每页预算预留、模型调用、结算或取消、文档校验、覆盖率与报告、发布事务。

关键行为包括：

- **预算纪律**：每次模型尝试前预留最坏情况 token 与成本，结束后结算实际值。重试发生在预留之外，因此每次尝试都是独立的预留、调用、结算或取消周期。
- **增量正确性依据**：以 `inventory.build_manifest` 产生的规范快照为准，而不是 git diff 或提交身份。
- **Dry-run 短路**：在计划之后立即判断 `dry_run`，返回计划与覆盖率，`pages` 为空，`report` 为 `None`，`publish_phase` 为 `Idle`，`chunks_built` 为 0。
- **页面生成循环**：按调度器就绪节点处理，支持取消、预算耗尽、模型错误、输出被拒绝等分支。
- **全部失败处理**：若真实运行中所有计划页面都失败，返回 `Spi(Provider(...))`，而不是把“部分成功”误报为成功。
- **发布事务**：只有成功页面才会加入产物组；若没有成功页面，跳过发布。
- **预算阈值警告**：达到预算阈值时追加警告，并进入 `warnings`。

**章节来源**
- [generate.mbt:1-474](file://src/app/usecases/generate.mbt#L1-L474)

### Dry-run 模式

`dry_run` 是调试、预检与离线验证的关键开关。其行为包括：

- 不调用模型。
- 不构建检索分块。
- 不构建 BM25 索引。
- 不推进发布阶段，始终为 `Idle`。
- 返回完整的计划与覆盖率。
- `committed_tokens` 与 `committed_cost_cents` 为 0。
- `chunks_built` 为 0。
- `report` 为 `None`。

CLI 层也遵循“Dry-run 不写”的承诺：它跳过工作区恢复与先前状态读取，避免任何写入。

测试覆盖了 Dry-run 的核心契约：

- 模型调用次数为 0。
- 已结算 token 为 0。
- 报告为 `None`。
- 发布阶段为 `Idle`。
- 分块数为 0。

**章节来源**
- [generate.mbt:121-142](file://src/app/usecases/generate.mbt#L121-L142)
- [persist.mbt:259-280](file://src/cli/persist.mbt#L259-L280)
- [generate_test.mbt:228-243](file://src/app/usecases/generate_test.mbt#L228-L243)
- [cli_test.mbt:321-343](file://src/cli/cli_test.mbt#L321-L343)

### 错误处理与取消语义

`Session::generate()` 的错误来源包括：

- Session 已关闭：`SessionError::Closed`。
- 调用方取消：`SessionError::UseCase(UseCaseError::Cancelled)`。
- Git、清单、图、计划、检索、上下文、文档、变更等 SPI 或 core 层错误：包装为 `SessionError::UseCase`。
- 全部页面失败的真实运行：返回 `Spi(Provider(...))`。
- 预算耗尽：记录警告并继续处理其他页面。
- 模型输出被拒绝：记录警告并写入失败页面。

取消语义贯穿整个流程：

- 门面层在开始前检查取消。
- 页面循环中检查取消并取消剩余 DAG。
- CLI 测试验证预取消会短路到 `Cancelled`，且不触发模型调用。

**章节来源**
- [facade.mbt:31-50](file://src/api/session/facade.mbt#L31-L50)
- [generate.mbt:200-379](file://src/app/usecases/generate.mbt#L200-L379)
- [session_test.mbt:188-202](file://src/api/session/session_test.mbt#L188-L202)

## 依赖关系分析

`Session::generate()` 的依赖方向清晰：

- API 层依赖用例层。
- 用例层依赖 Git SPI、模型 SPI、嵌入 SPI、进度 Sink、取消令牌。
- 用例层依赖计划、检索、上下文、文档、报告、调度器等 core 或 app 子模块。
- CLI 层通过持久化逻辑组装选项并调用 `session.generate()`。

```mermaid
graph LR
CLI["cli/persist.mbt"] --> Session["api/session/facade.mbt"]
Session --> UseCase["app/usecases/generate.mbt"]
UseCase --> Git["Git SPI"]
UseCase --> Model["Model SPI"]
UseCase --> Embedding["Embedding SPI"]
UseCase --> Plan["Plan"]
UseCase --> Retrieval["Retrieval"]
UseCase --> Context["Context"]
UseCase --> Document["Document"]
UseCase --> Reporting["Reporting"]
UseCase --> Runner["Runner"]
```

**图表来源**
- [persist.mbt:259-295](file://src/cli/persist.mbt#L259-L295)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [generate.mbt:29-474](file://src/app/usecases/generate.mbt#L29-L474)

**章节来源**
- [persist.mbt:259-295](file://src/cli/persist.mbt#L259-L295)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [generate.mbt:29-474](file://src/app/usecases/generate.mbt#L29-L474)

## 性能考虑

Wiki 生成是 I/O 与模型调用密集的操作。当前设计强调确定性、可审计性与预算保护，同时明确了最小必要工作边界。

主要性能要点如下：

1. **快照与清单只准备一次**。Git 准备、原始文件收集与规范快照构建在一次运行内复用。
2. **计划阶段决定是否进入模型阶段**。Dry-run 在计划后立即短路，避免后续 I/O 与模型调用。
3. **分块与证据只在真实生成时构建**。Dry-run 的 `chunks_built` 为 0。
4. **预算预留先于模型调用**。每次尝试都先预留最坏情况，再调用模型，结束后结算或取消预留。
5. **页面按 DAG 拓扑波次处理**。依赖失败的页面不会阻塞无关页面，但会形成部分成功。
6. **BM25 不是 generate 的必要工作**。当前持久化的是分块与清单，search 在内存中构建 BM25。
7. **发布事务最后提交**。只有在有成功页面时才添加产物、绑定清单与报告，并提交状态。
8. **预算阈值警告基于已结算用量**。警告进入 `warnings`，不影响确定性。

优化计划指出，最小必要数据流应是一次 source/snapshot 准备、一次 manifest 枚举、一次图分析与页面计划、每个所需文件最多读取一次、每个文件最多分块一次、P 次必要的模型 attempt、一次索引序列化、每个发布产物一次归一化与事务写入。

**章节来源**
- [generate.mbt:1-474](file://src/app/usecases/generate.mbt#L1-L474)
- [wiki-generation-performance-development-plan.md:40-110](file://docs/optimization/wiki-generation-performance-development-plan.md#L40-L110)

## 故障排查指南

常见问题与定位方式如下：

| 现象 | 可能原因 | 排查位置 |
|---|---|---|
| 调用立即返回 `Closed` | Session 已关闭 | `Session::is_closed()` |
| 调用立即返回 `Cancelled` | 调用方取消令牌已取消 | 门面层取消检查 |
| 返回 `Spi(Provider(...))` | 真实运行中所有计划页面都失败 | 全部失败分支 |
| 页面大量失败 | 模型错误、输出被拒绝、预算耗尽 | `warnings` 与 `pages[].success` |
| `partial` 为真 | 取消、页面失败或预算封顶 | `partial` 判定逻辑 |
| Dry-run 未调用模型 | 符合预期 | `dry_run` 短路分支 |
| 发布阶段不是 `Idle` | 正常真实运行已推进 | `publish_phase` |
| 成本估算不确定 | `price_per_1k` 或定价来源未设置 | `pricing_source`、`pricing_updated_at` |

建议优先检查：

- `report.partial`。
- `report.warnings` 的最后一条警告，因为全部失败时它会携带可操作的模型原因。
- `report.pages[].success` 与 `report.failed_count()`。
- `report.committed_tokens` 与 `report.committed_cost_cents`。
- `report.publish_phase`。
- Dry-run 下 `report.report` 应为 `None`，`report.chunks_built` 应为 0。

**章节来源**
- [generate.mbt:358-473](file://src/app/usecases/generate.mbt#L358-L473)
- [dto.mbt:193-224](file://src/app/usecases/dto.mbt#L193-L224)
- [generate_test.mbt:228-243](file://src/app/usecases/generate_test.mbt#L228-L243)

## 结论

`Session::generate()` 提供了稳定、可取消、可审计的 Wiki 冷启动生成入口。`GenerateOptions` 集中了仓库、模型、预算、范围、定价与源码链接等配置；`GenerateReport` 集中返回快照、计划、页面、覆盖率、报告、预算与发布状态。Dry-run 模式适合离线预检、计划验证与成本估算。真实生成遵循快照、图、计划、分块、上下文、DAG、模型、输出、覆盖率、发布与报告的完整流水线，并在预算、取消、失败与输出安全方面做了明确约束。

## 附录：调用示例与错误处理

### 成功场景

典型调用流程如下：

1. 创建 `Session` 并注入 Git、模型、嵌入与进度服务。
2. 构造 `GenerateOptions`，设置 `run_id`、`source`、`inventory_policy`、`model_name`、`provider`、`language`、`generated_at`。
3. 根据需要设置 `budget`、`scope`、`max_pages`、`bytes_per_token`、`price_per_1k`、`pricing_source`、`pricing_updated_at`、`source_link_mode`、`source_link_commit`、`source_link_remote_base`。
4. 构造 `RunControl`，传入进度 Sink 与取消令牌。
5. 调用 `session.generate(options, rc)`。
6. 检查返回值：
   - 若为 `Ok(report)`，读取 `report.plan`、`report.coverage`、`report.pages`、`report.report`、`report.committed_tokens`、`report.committed_cost_cents`、`report.publish_phase`、`report.partial`、`report.chunks_built`、`report.warnings`。
   - 若为 `Err(e)`，根据 `SessionError` 分支处理。

### Dry-run 场景

Dry-run 适合以下场景：

- 验证仓库能否被正确快照与计划。
- 检查页面数量是否超过 `max_pages` 或 30 页硬上限。
- 检查范围策略与预算上限是否合理。
- 离线验证，不产生模型调用与磁盘写入。
- 快速获得覆盖率与警告，而不真正生成内容。

Dry-run 的预期结果包括：

- 模型调用次数为 0。
- `report.report` 为 `None`。
- `report.publish_phase` 为 `Idle`。
- `report.chunks_built` 为 0。
- `report.committed_tokens` 与 `report.committed_cost_cents` 为 0。

### 错误处理建议

- 区分 Session 层错误与用例层错误。
- 对 `Cancelled` 做用户友好提示，不要将其视为模型失败。
- 对 `Spi(Provider(...))` 视为不可重试的全局模型失败。
- 对预算耗尽警告，调整 `budget.max_tokens()` 或 `budget.max_cost_cents()`。
- 对 `partial` 为真的结果，检查 `warnings` 与失败页面。
- 对 Dry-run 结果，忽略 `report.report`，重点关注 `plan` 与 `coverage`。

**章节来源**
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [dto.mbt:93-224](file://src/app/usecases/dto.mbt#L93-L224)
- [generate.mbt:121-474](file://src/app/usecases/generate.mbt#L121-L474)
- [generate_test.mbt:228-243](file://src/app/usecases/generate_test.mbt#L228-L243)
- [cli_test.mbt:321-343](file://src/cli/cli_test.mbt#L321-L343)