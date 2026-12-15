# RunControl 接口

<cite>
**本文引用的文件**
- [src/api/spi/run_control.mbt](file://src/api/spi/run_control.mbt)
- [src/api/spi/fake_run_control.mbt](file://src/api/spi/fake_run_control.mbt)
- [src/api/session/run_control.mbt](file://src/api/session/run_control.mbt)
- [src/cli/json.mbt](file://src/cli/json.mbt)
- [src/cli/progress.mbt](file://src/cli/progress.mbt)
- [src/cli/warnings.mbt](file://src/cli/warnings.mbt)
- [src/app/usecases/pipeline.mbt](file://src/app/usecases/pipeline.mbt)
- [src/app/usecases/generate.mbt](file://src/app/usecases/generate.mbt)
- [docs/optimization/generate-status-feedback-plan.md](file://docs/optimization/generate-status-feedback-plan.md)
- [docs/optimization/generate-status-feedback-delivery.md](file://docs/optimization/generate-status-feedback-delivery.md)
</cite>

## 更新摘要

RunControl SPI 的文档已根据“增强进度报告能力、结构化状态反馈、JSON 事件流和长运行操作错误处理”的实际落地代码更新：

- `RunEventPayload` 仍保持文本、阶段、用量、指标和错误五种负载，但应用层现在通过共享单调序列计数器发出大量新增 `generate.phase.*`、`page.start/done/failed`、`generate.metric`、`update.*`、`index.export.progress` 等稳定 `kind`。
- CLI 不再只实现 `JsonProgressSink`；人类模式使用 `HumanProgressSink` 把事件渲染为带 `elapsed`、ETA、页面 k/N 和重试信息的里程碑行，并通过独立 `Stdio.status` 通道输出。
- `--json` 路径由 `JsonProgressSink` 注入纳秒时间戳并防御性重编号 `seq`，使同一 `run_id` 内 NDJSON 的 `ts` 非空、`seq` 严格单调。
- 取消语义、`CancellationToken`、`CancelRegistration` 与 `RunControl[P, C]` 包契约未发生破坏性变化，但取消检查点被显式放在快照收集、清单读取、分块读取和模型尝试等关键位置。
- 告警与敏感扫描从逐条 warning 降级为聚合计数，CLI 提供 `WarningClass`、`visible_warnings`、`emit_warnings` 和 `emit_sensitive_verbose_line`，保证可操作告警恰好打印一次。

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与并发考量](#性能与并发考量)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 引言

RunControl SPI 是 MoonBit Wiki 生成与索引流程中“运行控制”的契约边界。它把三类能力解耦为可替换、可测试、可审计的接口：

- **进度事件**：以 `RunEvent` 和 `RunEventPayload` 描述单调递增的运行进度、模型用量、指标、错误、阶段边界和页面生命周期；`ProgressSink` 负责把这些事件交给具体运行时。
- **取消令牌**：以 `CancellationToken` 和 `CancelRegistration` 表达一次运行的生命周期取消、回调注册与幂等注销。
- **运行控制包**：以 `RunControl[P, C]` 把“本次运行应该向哪里发送进度”和“如何取消本次运行”组合成一个按运行隔离的句柄。

当前仓库已经实现了两条消费路径：`--json` 模式下通过 `JsonProgressSink` 输出结构化 NDJSON 事件流，人类模式下通过 `HumanProgressSink` 输出带耗时、ETA 和页面进度的里程碑行。两者都遵守同一个 SPI，因此 CLI、Web UI、后台服务以及离线评测可以各自实现自己的进度输出、取消传播和资源监控，同时保证关键事件不会静默丢失、取消语义清晰、状态同步可验证。

## 项目结构

RunControl 相关代码分布在四个职责清晰的层次：

| 层次 | 主要文件 | 职责 |
|---|---|---|
| SPI 契约层 | `src/api/spi/run_control.mbt` | 定义 `RunEvent`、`RunEventPayload`、`ProgressSink`、`CancellationToken`、`CancelRegistration` |
| SPI 假实现层 | `src/api/spi/fake_run_control.mbt` | 提供 `FakeCancellationToken` 和 `RecordingProgressSink`，用于离线测试 |
| Session 适配层 | `src/api/session/run_control.mbt` | 定义按运行隔离的 `RunControl[P, C]` 包 |
| CLI 与用例实现 | `src/cli/json.mbt`、`src/cli/progress.mbt`、`src/cli/warnings.mbt`、`src/app/usecases/pipeline.mbt`、`src/app/usecases/generate.mbt` | 实现 JSON 事件流、人类状态渲染、告警分类、取消检查点和结构化进度事件 |

```mermaid
graph TB
SPI["SPI 契约<br/>src/api/spi/run_control.mbt"]
Fake["SPI 假实现<br/>src/api/spi/fake_run_control.mbt"]
Session["Session 运行控制包<br/>src/api/session/run_control.mbt"]
Pipeline["共享管道<br/>src/app/usecases/pipeline.mbt"]
Generate["生成用例<br/>src/app/usecases/generate.mbt"]
JsonSink["JSON 事件流<br/>src/cli/json.mbt"]
HumanSink["人类状态渲染器<br/>src/cli/progress.mbt"]
Warnings["告警分类与单点输出<br/>src/cli/warnings.mbt"]
SPI --> Session
SPI --> Pipeline
SPI --> Generate
SPI --> JsonSink
SPI --> HumanSink
Fake --> SPI
Session --> Pipeline
Session --> Generate
Pipeline --> JsonSink
Pipeline --> HumanSink
Pipeline --> Warnings
```

**图表来源**
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [src/api/spi/fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/cli/json.mbt:1-329](file://src/cli/json.mbt#L1-L329)
- [src/cli/progress.mbt:1-635](file://src/cli/progress.mbt#L1-L635)
- [src/cli/warnings.mbt:1-152](file://src/cli/warnings.mbt#L1-L152)
- [src/app/usecases/pipeline.mbt:1-578](file://src/app/usecases/pipeline.mbt#L1-L578)
- [src/app/usecases/generate.mbt:1-200](file://src/app/usecases/generate.mbt#L1-L200)

**章节来源**
- [src/api/spi/run_control.mbt:1-138](file://src/api/sppi/run_control.mbt#L1-L138)
- [src/api/spi/fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

## 核心组件

### 进度事件模型

`RunEvent` 是一次运行中的单调进度事件。它包含稳定字符串标识的 `kind`、限定运行范围的 `run_id`、运行内单调递增的 `sequence`、结构化负载 `payload`，以及由调用方注入的时间戳 `timestamp_ns`。

`RunEvent::make` 负责输入校验：

- `kind` 不能为空；
- `run_id` 不能为空；
- `sequence` 必须大于等于零。

校验失败时返回 `InvalidArgument`，而不是构造出非法事件。时间戳由调用方决定：可以传入真实纳秒时间，也可以传空值。

`RunEventPayload` 支持文本、阶段、模型用量、指标和错误五种负载。未知 `kind` 会被保留，使消费者可以忽略不理解的事件而不崩溃，从而保持向前兼容。

**章节来源**
- [src/api/spi/run_control.mbt:14-84](file://src/api/spi/run_control.mbt#L14-L84)

### 进度接收器

`ProgressSink` 是一个开放 trait，允许下游 `cli`、`platform` 等适配器实现。其唯一方法是 `emit`，返回 `Result[Unit, SpiError]`。

这个返回值设计很关键：如果关键事件写入失败，调用方能够观察到错误并中止运行，而不是静默丢弃用量、预算、页面终态或错误事件。

**章节来源**
- [src/api/spi/run_control.mbt:90-100](file://src/api/spi/run_control.mbt#L90-L100)

### 取消令牌与注销句柄

`CancellationToken` 表示一次运行的取消边界，包含三个方法：

- `is_cancelled`：查询当前是否已取消；
- `on_cancel`：注册一个在取消时触发一次的回调，返回 `CancelRegistration`；
- `cancel`：触发取消。

`CancelRegistration` 是 `on_cancel` 返回的注销句柄。`dispose` 会移除对应回调，并且是幂等的：重复调用不会产生副作用。

取消语义要求：

- `cancel` 是幂等的，第二次调用不重新触发回调；
- `is_cancelled` 反映当前状态；
- 已 `dispose` 的回调不再触发；
- 取消后注册的回调行为由具体实现决定，但契约强调“取消时触发一次”。

**章节来源**
- [src/api/spi/run_control.mbt:102-137](file://src/api/spi/run_control.mbt#L102-L137)

### 按运行控制的包

`RunControl[P, C]` 是一个泛型结构体，把某个运行需要的进度接收器和取消令牌打包在一起。字段对 `cli`、`eval` 等调用方可见，trait 约束则放在消费它的门面方法上。

这样设计的目的是：

- Session 持有长期存在的 provider；
- 进度 sink 和取消令牌按运行传递；
- 调用方可以在不销毁 Session 的情况下观察单个运行、取消单个运行。

**章节来源**
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

## 架构总览

RunControl SPI 处于领域逻辑与外部运行时之间。领域层通过 `api:spi@v2` 边界访问 Git、模型、嵌入和进度/取消能力；CLI 和平台层提供具体实现。

```mermaid
graph TB
subgraph "调用方"
CLI["CLI<br/>src/cli/json.mbt / src/cli/progress.mbt / src/cli/warnings.mbt"]
Web["Web UI 或后台服务<br/>未在本仓库直接实现"]
Test["离线测试<br/>src/api/spi/fake_run_control.mbt"]
end
subgraph "SPI 契约"
RunControlType["RunControl<br/>src/api/session/run_control.mbt"]
ProgressSink["ProgressSink"]
CancellationToken["CancellationToken"]
RunEvent["RunEvent / RunEventPayload"]
end
subgraph "领域与运行层"
UseCases["用例门面<br/>generate / update / validate / search / index"]
Pipeline["共享管道<br/>src/app/usecases/pipeline.mbt"]
Runner["DAG 调度器与预算账本"]
end
CLI --> ProgressSink
Web --> ProgressSink
Test --> ProgressSink
Test --> CancellationToken
RunControlType --> UseCases
UseCases --> Pipeline
Pipeline --> ProgressSink
Pipeline --> CancellationToken
Pipeline --> Runner
```

**图表来源**
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/cli/json.mbt:1-329](file://src/cli/json.mbt#L1-L329)
- [src/cli/progress.mbt:1-635](file://src/cli/progress.mbt#L1-L635)
- [src/app/usecases/pipeline.mbt:1-578](file://src/app/usecases/pipeline.mbt#L1-L578)

## 详细组件分析

### 进度事件的生命周期

进度事件从领域逻辑产生，经过 `ProgressSink` 到达具体输出。CLI 使用 `JsonProgressSink` 把每个事件序列化为一条 NDJSON 行；人类模式使用 `HumanProgressSink` 渲染里程碑行；测试使用 `RecordingProgressSink` 记录事件并可选择在指定位置注入失败。

```mermaid
flowchart TD
Start["领域逻辑产生 RunEvent"] --> Validate["RunEvent::make 校验 kind、run_id、sequence"]
Validate --> Valid{"校验通过？"}
Valid --> |否| Error["返回 InvalidArgument"]
Valid --> |是| Emit["sink.emit(event)"]
Emit --> SinkOK{"写入成功？"}
SinkOK --> |是| Next["继续后续步骤"]
SinkOK --> |否| Propagate["向上返回 Err(Sink(...))"]
Propagate --> Abort["调用方可中止运行"]
Next --> End["运行继续"]
Error --> End
Abort --> End
```

**图表来源**
- [src/api/spi/run_control.mbt:42-59](file://src/api/spi/run_control.mbt#L42-L59)
- [src/api/spi/run_control.mbt:90-100](file://src/api/spi/run_control.mbt#L90-L100)
- [src/cli/json.mbt:103-159](file://src/cli/json.mbt#L103-L159)
- [src/cli/json.mbt:305-328](file://src/cli/json.mbt#L305-L328)
- [src/cli/progress.mbt:260-424](file://src/cli/progress.mbt#L260-L424)
- [src/api/spi/fake_run_control.mbt:159-179](file://src/api/spi/fake_run_control.mbt#L159-L179)

#### CLI 中的 JSON 事件流

CLI 的 `--json` 模式要求标准输出只包含 NDJSON 行，诊断和警告走标准错误。`ndjson_of_event` 把 `RunEvent` 转换为 JSON 对象，包含 `kind`、`run_id`、`seq`、`ts` 和 `payload`。

`JsonProgressSink` 同步写出每条事件，并在内部做防御性序列号重编号：如果收到重复或回退的 `sequence`，就把它提升到 `last_seq + 1`。生产构建还会把毫秒时钟换算成纳秒时间戳，使 `ts` 不再是恒定的 `null`。

**章节来源**
- [src/cli/json.mbt:1-10](file://src/cli/json.mbt#L1-L10)
- [src/cli/json.mbt:103-159](file://src/cli/json.mbt#L103-L159)
- [src/cli/json.mbt:281-328](file://src/cli/json.mbt#L281-L328)

#### 人类模式中的结构化状态反馈

`HumanProgressSink` 是 `ProgressSink` 的人类可读实现。它维护当前阶段、计划页数、当前页序号、已完成页数、最近最多三个页面耗时样本和索引导出总数，并把事件渲染为带 `elapsed`、ETA 和页面 k/N 的里程碑行。

它识别的稳定事件包括：

- `generate.phase.start` / `generate.phase.done` 与 `update.phase.start` / `update.phase.done`；
- `generate.metric` / `update.metric`，例如 `pages_total`、`eligible_files`、`chunks_total`、`files_total`、`files_done`；
- `index.export.start`、`index.export.done`、`index.export.progress`；
- `page.start`、`page.done`、`page.failed` 及其 `update.*` 变体；
- `model.retry` 和 `model.failed`，解析稳定的 `key=value` 文本。

ETA 遵循诚实规则：没有完成页样本时显示 `remaining: estimating`，有样本且仍有剩余页面时显示基于最近三个页面的近似剩余时间，全部完成后不再显示 ETA。

**章节来源**
- [src/cli/progress.mbt:203-258](file://src/cli/progress.mbt#L203-L258)
- [src/cli/progress.mbt:260-424](file://src/cli/progress.mbt#L260-L424)
- [src/cli/progress.mbt:436-558](file://src/cli/progress.mbt#L436-L558)
- [src/cli/progress.mbt:574-587](file://src/cli/progress.mbt#L574-L587)

#### 告警分类与单点输出

`warnings.mbt` 把 warning 分为 `Actionable`、`VerboseOnly` 和 `InternalOnly` 三类。敏感扫描逐条命中、空白行和控制字符行归为 `InternalOnly`；`pricing:` 和 `config:` 诊断归为 `VerboseOnly`；其余可操作告警归为 `Actionable`。

`visible_warnings` 执行过滤、去重并保持首次出现顺序；`emit_warnings` 是唯一向 stderr 输出告警的入口；`emit_sensitive_verbose_line` 在 `--verbose` 下输出一行仅含计数的敏感扫描汇总，不携带证据 id、路径、偏移或密钥。

**章节来源**
- [src/cli/warnings.mbt:1-152](file://src/cli/warnings.mbt#L1-L152)

#### 测试中的进度记录

`RecordingProgressSink` 记录所有收到的事件，并提供 `event_count`、`events`、`event_at` 等观测方法。`with_failure(at)` 可以让第 `at` 次 `emit` 返回 `Err(Sink(...))`，而失败事件仍然被记录，便于断言顺序和错误传播。

**章节来源**
- [src/api/spi/fake_run_control.mbt:105-179](file://src/api/spi/fake_run_control.mbt#L105-L179)

### 取消令牌的生命周期管理

取消令牌的生命周期围绕“查询、注册、触发、注销”四个动作展开。

```mermaid
stateDiagram-v2
[*] --> 活跃
活跃 --> 已取消 : "cancel()"
已取消 --> 已取消 : "cancel() 再次调用"
活跃 --> 活跃 : "is_cancelled() 返回 false"
已取消 --> 已取消 : "is_cancelled() 返回 true"
活跃 --> 活跃 : "on_cancel(callback)"
已取消 --> 已取消 : "on_cancel(callback) 触发一次"
活跃 --> 活跃 : "registration.dispose()"
已取消 --> 已取消 : "registration.dispose() 幂等"
```

**图表来源**
- [src/api/spi/run_control.mbt:102-137](file://src/api/spi/run_control.mbt#L102-L137)
- [src/api/spi/fake_run_control.mbt:15-103](file://src/api/spi/fake_run_control.mbt#L15-L103)

#### 取消检查点

领域管道在每个可能耗时的循环前调用取消检查。例如：

- 收集原始文件时，批次读取前后检查取消；
- 收集清单文本时，遍历快照条目前检查取消；
- 读取分块时，每个文件处理前检查取消；
- 模型尝试前检查取消。

这种设计不是把所有工作放进异步任务，而是把取消作为显式检查点，让长循环、I/O 流和模型调用都能及时响应。

**章节来源**
- [src/app/usecases/pipeline.mbt:15-40](file://src/app/usecases/pipeline.mbt#L15-L40)
- [src/app/usecases/pipeline.mbt:248-281](file://src/app/usecases/pipeline.mbt#L248-L281)
- [src/app/usecases/pipeline.mbt:379-409](file://src/app/usecases/pipeline.mbt#L379-L409)
- [src/app/usecases/pipeline.mbt:439-494](file://src/app/usecases/pipeline.mbt#L439-L494)
- [src/app/usecases/pipeline.mbt:525-561](file://src/app/usecases/pipeline.mbt#L525-L561)

#### 取消与预算的关系

模型尝试遵循“预留、调用、结算或取消预留”的预算纪律。如果模型调用失败或被取消，预留的 token 和成本会被释放，避免账本泄漏。

**章节来源**
- [src/app/usecases/pipeline.mbt:525-561](file://src/app/usecases/pipeline.mbt#L525-L561)

### 状态同步机制

RunControl 的状态同步主要通过三种机制完成：

1. **单调序列号**：`RunEvent.sequence` 在同一 `run_id` 内单调递增。生成用例使用共享可变 `seq` 数组，阶段、指标、页面开始、页面终态、重试和失败事件都从同一计数器分配。
2. **取消状态查询**：`is_cancelled` 是纯查询，调用方在合适位置轮询，避免强耦合异步通知。
3. **结果传播**：`ProgressSink::emit` 返回 `Result`，关键事件失败时立即向上传播，而不是吞掉错误。

需要注意的是，`pipeline.mbt` 中的 `emit_progress` 对普通进度事件做了降级处理：如果事件构造失败，它会静默忽略。这是为了避免进度问题中断主流程，但关键事件仍应通过 `Result` 路径上报。

**章节来源**
- [src/api/spi/run_control.mbt:27-59](file://src/api/spi/run_control.mbt#L27-L59)
- [src/app/usecases/pipeline.mbt:27-40](file://src/app/usecases/pipeline.mbt#L27-L40)
- [src/app/usecases/generate.mbt:48-58](file://src/app/usecases/generate.mbt#L48-L58)

### 不同运行环境的实现示例

#### CLI 环境

CLI 同时提供两种进度输出：

- `--json` 模式使用 `JsonProgressSink`，把 `RunEvent` 转为 NDJSON，并注入纳秒时间戳、防御性重编号 `seq`；
- 人类模式使用 `HumanProgressSink`，把事件渲染为带 `elapsed`、ETA、页面 k/N 和重试信息的里程碑行，输出到 `Stdio.status`；
- 告警统一通过 `emit_warnings` 输出，敏感扫描详情默认不进入终端，`--verbose` 下只输出聚合计数。

最终摘要如 `generate_finished_json`、`validate_finished_json`、`search_finished_json`、`index_finished_json` 也通过同一 JSON 通道输出。

**章节来源**
- [src/cli/json.mbt:1-10](file://src/cli/json.mbt#L1-L10)
- [src/cli/json.mbt:103-159](file://src/cli/json.mbt#L103-L159)
- [src/cli/json.mbt:165-259](file://src/cli/json.mbt#L165-L259)
- [src/cli/json.mbt:281-328](file://src/cli/json.mbt#L281-L328)
- [src/cli/progress.mbt:203-424](file://src/cli/progress.mbt#L203-L424)
- [src/cli/progress.mbt:574-587](file://src/cli/progress.mbt#L574-L587)
- [src/cli/warnings.mbt:106-152](file://src/cli/warnings.mbt#L106-L152)

#### Web UI 或后台服务

当前仓库没有直接给出 Web UI 的具体实现文件。按照 SPI 契约，Web UI 或后台服务可以实现 `ProgressSink` 和 `CancellationToken`，把进度事件转发到 WebSocket、SSE 或内部队列，并把取消信号传播到 HTTP 请求上下文或后台任务。

由于 `ProgressSink` 和 `CancellationToken` 都是 `pub(open)` trait，下游平台适配器可以实现它们，因此 Web 层不需要修改 SPI 契约即可接入。

**章节来源**
- [src/api/spi/run_control.mbt:90-100](file://src/api/spi/run_control.mbt#L90-L100)
- [src/api/spi/run_control.mbt:124-137](file://src/api/spi/run_control.mbt#L124-L137)

#### 离线测试环境

`FakeCancellationToken` 和 `RecordingProgressSink` 构成完整的离线双端。前者支持手动 `cancel`、回调计数、幂等 dispose；后者支持记录事件、按索引注入失败。

**章节来源**
- [src/api/spi/fake_run_control.mbt:1-103](file://src/api/spi/fake_run_control.mbt#L1-L103)
- [src/api/spi/fake_run_control.mbt:105-179](file://src/api/spi/fake_run_control.mbt#L105-L179)

## 依赖关系分析

RunControl SPI 的依赖方向是单向的：契约层不依赖 CLI、平台或应用层。应用层通过类型参数和 trait bound 消费 SPI，而不是反向引用。

```mermaid
graph LR
SPI["src/api/spi/run_control.mbt"]
Fake["src/api/spi/fake_run_control.mbt"]
Session["src/api/session/run_control.mbt"]
Pipeline["src/app/usecases/pipeline.mbt"]
Generate["src/app/usecases/generate.mbt"]
JsonSink["src/cli/json.mbt"]
HumanSink["src/cli/progress.mbt"]
Warnings["src/cli/warnings.mbt"]
SPI --> Session
Fake --> SPI
Session --> Pipeline
Session --> Generate
SPI --> Pipeline
SPI --> Generate
SPI --> JsonSink
SPI --> HumanSink
SPI --> Warnings
```

**图表来源**
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [src/api/spi/fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/app/usecases/pipeline.mbt:1-578](file://src/app/usecases/pipeline.mbt#L1-L578)
- [src/app/usecases/generate.mbt:1-200](file://src/app/usecases/generate.mbt#L1-L200)
- [src/cli/json.mbt:1-329](file://src/cli/json.mbt#L1-L329)
- [src/cli/progress.mbt:1-635](file://src/cli/progress.mbt#L1-L635)
- [src/cli/warnings.mbt:1-152](file://src/cli/warnings.mbt#L1-L152)

## 性能与并发考量

### 进度输出的性能影响

`JsonProgressSink` 同步写出 NDJSON。同步写会带来两个特性：

- 慢消费者会产生背压，上游调用会被阻塞；
- 关键事件不会因为异步缓冲而被静默丢弃。

对于 CLI，这通常是期望行为：终端写入慢时应让上游减速，而不是堆积内存。对于 Web UI 或后台服务，建议把 `emit` 包装成非阻塞队列，并在队列满时返回错误或降级日志，避免阻塞主流程。

**章节来源**
- [src/cli/json.mbt:281-328](file://src/cli/json.mbt#L281-L328)

### 人类状态渲染器的开销

`HumanProgressSink` 每次 `emit` 都会读取注入时钟、计算 `elapsed`、维护最多三个页面耗时样本，并按事件 `kind` 分支渲染一行状态。它是每运行一次的新实例，状态完全来自事件流，不缓存跨运行数据。

ETA 计算只涉及最近三个样本的求平均，复杂度恒定；页面标签超过 48 个字符时会中间省略，避免单行过长。

**章节来源**
- [src/cli/progress.mbt:203-258](file://src/cli/progress.mbt#L203-L258)
- [src/cli/progress.mbt:260-424](file://src/cli/progress.mbt#L260-L424)
- [src/cli/progress.mbt:490-558](file://src/cli/progress.mbt#L490-L558)

### 取消检查点的开销

取消检查是轻量布尔查询，开销很低。真正需要关注的是检查点的位置：

- 太稀疏：取消后仍执行大量工作；
- 太密集：短任务可能被过度检查。

当前实现把取消检查放在批量 I/O、文件遍历、模型调用等明显耗时操作之前，属于合理折中。

**章节来源**
- [src/app/usecases/pipeline.mbt:15-40](file://src/app/usecases/pipeline.mbt#L15-L40)
- [src/app/usecases/pipeline.mbt:248-281](file://src/app/usecases/pipeline.mbt#L248-L281)
- [src/app/usecases/pipeline.mbt:379-409](file://src/app/usecases/pipeline.mbt#L379-L409)
- [src/app/usecases/pipeline.mbt:439-494](file://src/app/usecases/pipeline.mbt#L439-L494)

### 并发控制建议

RunControl SPI 本身不引入全局可变状态，也没有暴露实验异步运行时。并发控制应由调用方负责：

- 每个运行创建独立的 `RunControl`；
- 每个运行拥有独立的 `CancellationToken`；
- 多个运行不应共享同一个取消令牌；
- 进度 sink 如果是单写者，应避免跨线程竞争；如果是多写者，应在 sink 内部加锁或串行化。

**章节来源**
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/api/spi/run_control.mbt:1-10](file://src/api/spi/run_control.mbt#L1-L10)

### 资源限制

RunControl 本身不直接限制 CPU、内存或网络带宽，但它提供了承载这些限制的扩展点：

- `RunEventPayload::Usage` 可报告模型用量；
- `RunEventPayload::Metric` 可报告自定义指标；
- `RunEventPayload::Error` 可报告资源级错误；
- `CancellationToken` 可用于优雅关闭长时间运行的 I/O 或模型调用。

预算和 token 限制的实际实现位于 runner 和 usecase 层，RunControl 负责把这些信息以事件形式暴露出去。

**章节来源**
- [src/api/spi/run_control.mbt:18-25](file://src/api/spi/run_control.mbt#L18-L25)
- [src/app/usecases/pipeline.mbt:525-561](file://src/app/usecases/pipeline.mbt#L525-L561)

## 故障排查指南

### 进度事件丢失

如果用户报告进度缺失，优先检查以下三点：

1. `RunEvent::make` 是否因 `kind`、`run_id` 或 `sequence` 非法而返回错误；
2. `sink.emit` 是否返回 `Err(Sink(...))`；
3. 调用方是否忽略了 `emit` 的返回值。

SPI 注释明确要求：关键事件的 sink 写入失败必须作为 `Err` 暴露，以便调用方中止运行。

**章节来源**
- [src/api/spi/run_control.mbt:1-10](file://src/api/spi/run_control.mbt#L1-L10)
- [src/api/spi/run_control.mbt:42-59](file://src/api/spi/run_control.mbt#L42-L59)
- [src/api/spi/run_control.mbt:90-100](file://src/api/spi/run_control.mbt#L90-L100)

### JSON 事件缺少时间戳或序列号回退

如果 `--json` 输出中 `ts` 仍是 `null`，检查 `JsonProgressSink` 是否通过 `make_clocked` 注入时钟；如果 `seq` 出现重复或回退，说明上游事件未按共享 `seq` 计数器单调递增，或者 `index.export.*` 等旧路径硬编码了固定序列。

`JsonProgressSink` 会在 sink 内部把回退序列提升到 `last_seq + 1`，因此 NDJSON 最终仍单调，但上游事件构造顺序仍需修复。

**章节来源**
- [src/cli/json.mbt:281-328](file://src/cli/json.mbt#L281-L328)
- [src/app/usecases/generate.mbt:48-58](file://src/app/usecases/generate.mbt#L48-L58)

### 取消不生效

如果取消看起来没有效果，检查：

1. 是否在长循环、I/O 流、模型调用前调用了 `check_cancel`；
2. 是否调用了 `is_cancelled`；
3. 是否误以为 `cancel` 会中断正在执行的系统调用；
4. 是否使用了当前不带取消参数的 API。

**章节来源**
- [src/app/usecases/pipeline.mbt:15-40](file://src/app/usecases/pipeline.mbt#L15-L40)
- [src/app/usecases/pipeline.mbt:525-561](file://src/app/usecases/pipeline.mbt#L525-L561)

### 回调重复触发或不再触发

如果 `on_cancel` 回调行为异常，检查：

1. `cancel` 是否被多次调用；
2. `dispose` 是否被多次调用；
3. 回调是否被提前 `dispose`；
4. 是否期望已注销的回调仍能触发。

`FakeCancellationToken` 的实现明确保证：`cancel` 幂等、`dispose` 幂等、已注销回调不触发。

**章节来源**
- [src/api/spi/fake_run_control.mbt:15-103](file://src/api/spi/fake_run_control.mbt#L15-L103)

### 预算泄漏

如果模型调用失败后被取消，预留的 token 和成本必须释放。`model_attempt` 在错误分支调用 `ledger.cancel(reserve_id)`，在成功分支调用 `ledger.settle(reserve_id, tokens, cost)`。

排查时应确认：

1. 错误路径是否调用了 `cancel`；
2. 成功路径是否调用了 `settle`；
3. 重试逻辑是否为每次尝试使用唯一的 `reserve_id`。

**章节来源**
- [src/app/usecases/pipeline.mbt:525-561](file://src/app/usecases/pipeline.mbt#L525-L561)

### 人类模式无进度或 ETA 不正确

如果人类模式没有进度，检查装配层是否使用 `make_human_control` 而非 `RecordingProgressSink`，以及是否启用了 `--no-progress`。如果 ETA 一直显示 `estimating`，说明尚未收到任何 `page.done` 或 `page.failed` 样本；如果 ETA 显示负数或 NaN，应检查 `RunClock` 是否回退。

**章节来源**
- [src/cli/progress.mbt:260-424](file://src/cli/progress.mbt#L260-L424)
- [src/cli/progress.mbt:490-558](file://src/cli/progress.mbt#L490-L558)
- [src/cli/progress.mbt:574-587](file://src/cli/progress.mbt#L574-L587)

### 告警重复打印或敏感详情泄露

如果告警重复打印，检查是否有多处调用 `print_warnings` 而没有统一走 `emit_warnings`。如果终端出现 `sensitive kind=` 或 `evidence=`、`path=`、`offset=` 行，说明敏感 finding 仍被塞入 warnings；`classify_warning` 和 `visible_warnings` 应将其归为 `InternalOnly` 并过滤。

**章节来源**
- [src/cli/warnings.mbt:44-75](file://src/cli/warnings.mbt#L44-L75)
- [src/cli/warnings.mbt:77-117](file://src/cli/warnings.mbt#L77-L117)
- [src/cli/warnings.mbt:119-152](file://src/cli/warnings.mbt#L119-L152)

## 结论

RunControl SPI 用最小且稳定的契约，把运行控制拆分为进度、取消和按运行隔离的控制包。当前仓库的实际实现已经显著增强了进度报告能力：

- 进度事件带单调序列号和结构化负载，`RunEventPayload` 仍保持文本、阶段、用量、指标和错误五种变体；
- 应用层通过共享 `seq` 计数器发出阶段边界、页面生命周期、指标和索引导出进度；
- 进度写入返回 `Result`，关键错误不可静默丢弃；
- 取消令牌支持幂等取消、一次性回调和幂等注销；
- `RunControl[P, C]` 让 Session 与单次运行解耦；
- CLI 同时提供 `JsonProgressSink` 的 NDJSON 事件流和 `HumanProgressSink` 的结构化状态反馈；
- 告警分类、去重和单点输出保证可操作告警恰好打印一次，敏感扫描详情降级为聚合计数；
- 取消检查点放在 I/O、流和模型调用附近，而不是依赖全局异步运行时。

对于 Web UI 和后台服务，建议在 `ProgressSink::emit` 中实现非阻塞输出，在 `CancellationToken` 中绑定请求或任务上下文，并通过 `RunEventPayload::Metric` 和 `RunEventPayload::Usage` 上报监控指标。对于调试，应优先使用 `RecordingProgressSink` 记录事件顺序，再切换到生产 sink。