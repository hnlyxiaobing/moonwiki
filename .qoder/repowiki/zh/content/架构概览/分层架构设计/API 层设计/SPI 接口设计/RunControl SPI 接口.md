# RunControl SPI 接口

<cite>
**本文引用的文件**   
- [src/api/spi/run_control.mbt](file://src/api/spi/run_control.mbt)
- [src/api/spi/fake_run_control.mbt](file://src/api/spi/fake_run_control.mbt)
- [src/api/session/run_control.mbt](file://src/api/session/run_control.mbt)
- [src/api/session/facade.mbt](file://src/api/session/facade.mbt)
- [src/app/runner/dag.mbt](file://src/app/runner/dag.mbt)
- [src/app/runner/scheduler.mbt](file://src/app/runner/scheduler.mbt)
- [src/app/usecases/generate.mbt](file://src/app/usecases/generate.mbt)
- [src/app/usecases/update.mbt](file://src/app/usecases/update.mbt)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [关键组件详解](#关键组件详解)
6. [依赖关系分析](#依赖关系分析)
7. [性能与并发注意事项](#性能与并发注意事项)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：集成示例与测试实践](#附录：集成示例与测试实践)

## 引言

RunControl SPI 是 MoonWiki 中“任务运行控制”的扩展边界。它把三类能力解耦为可替换、可测试、可观察的契约：

- **进度报告**：通过 `ProgressSink` 暴露结构化事件，使 CLI、日志系统、指标采集和 UI 能够订阅一次运行的进展。
- **取消传播**：通过 `CancellationToken` 提供幂等取消、状态查询和一次性回调注册，让上层调用者、Session 关闭逻辑和 DAG 调度器形成统一的取消语义。
- **每次运行绑定**：通过 `RunControl[P, C]` 把“进度 sink”和“取消令牌”打包成一次运行的上下文，避免 Session 持有长期可变状态，也避免把实验性异步类型泄漏到公共 API。

该 SPI 不读取时钟；事件中的时间戳由调用方注入，因此实现可以完全离线、可重复、可确定性测试。

## 项目结构

RunControl 相关代码分布在三个层次：

| 层次 | 职责 | 主要文件 |
|---|---|---|
| SPI 契约层 | 定义 `RunEventPayload`、`RunEvent`、`ProgressSink`、`CancellationToken`、`CancelRegistration` | [src/api/spi/run_control.mbt](file://src/api/spi/run_control.mbt) |
| 测试替身层 | 提供无网络、无时钟的 `FakeCancellationToken` 与 `RecordingProgressSink` | [src/api/spi/fake_run_control.mbt](file://src/api/spi/fake_run_control.mbt) |
| 会话装配层 | 将每次运行的进度 sink 与取消令牌组合为 `RunControl`，并透传给门面与用例 | [src/api/session/run_control.mbt](file://src/api/session/run_control.mbt)、[src/api/session/facade.mbt](file://src/api/session/facade.mbt) |
| 调度执行层 | 消费取消令牌驱动 DAG，并在页面完成时上报进度事件 | [src/app/runner/dag.mbt](file://src/app/runner/dag.mbt)、[src/app/runner/scheduler.mbt](file://src/app/runner/scheduler.mbt)、[src/app/usecases/generate.mbt](file://src/app/usecases/generate.mbt)、[src/app/usecases/update.mbt](file://src/app/usecases/update.mbt) |

```mermaid
graph TB
SPI["SPI 契约<br/>run_control.mbt"]
Fake["测试替身<br/>fake_run_control.mbt"]
Session["会话 RunControl<br/>session/run_control.mbt"]
Facade["会话门面<br/>session/facade.mbt"]
Scheduler["调度器<br/>app/runner/scheduler.mbt"]
DAG["DAG 核心<br/>app/runner/dag.mbt"]
Generate["生成用例<br/>app/usecases/generate.mbt"]
Update["更新用例<br/>app/usecases/update.mbt"]
SPI --> Session
SPI --> Facade
SPI --> Scheduler
SPI --> Generate
SPI --> Update
Fake --> Facade
Fake --> Generate
Fake --> Update
Session --> Facade
Facade --> Scheduler
Scheduler --> DAG
Generate --> Scheduler
Update --> Scheduler
```

**图表来源** 
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [src/api/spi/fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/api/session/facade.mbt:1-15](file://src/api/session/facade.mbt#L1-L15)
- [src/app/runner/scheduler.mbt:1-339](file://src/app/runner/scheduler.mbt#L1-L339)
- [src/app/runner/dag.mbt:1-403](file://src/app/runner/dag.mbt#L1-L403)
- [src/app/usecases/generate.mbt:184-225](file://src/app/usecases/generate.mbt#L184-L225)
- [src/app/usecases/update.mbt:197-230](file://src/app/usecases/update.mbt#L197-L230)

**章节来源**
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [src/api/spi/fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/api/session/facade.mbt:1-15](file://src/api/session/facade.mbt#L1-L15)
- [src/app/runner/scheduler.mbt:1-339](file://src/app/runner/scheduler.mbt#L1-L339)
- [src/app/runner/dag.mbt:1-403](file://src/app/runner/dag.mbt#L1-L403)
- [src/app/usecases/generate.mbt:184-225](file://src/app/usecases/generate.mbt#L184-L225)
- [src/app/usecases/update.mbt:197-230](file://src/app/usecases/update.mbt#L197-L230)

## 核心组件

### RunEvent 与 RunEventPayload

`RunEvent` 是一次运行中的单调进度事件。关键字段包括：

| 字段 | 含义 | 设计要点 |
|---|---|---|
| `kind` | 稳定字符串标识 | 空值会被拒绝，保证下游能按 kind 路由 |
| `run_id` | 运行作用域 | 空值会被拒绝，便于多运行并行时区分事件 |
| `sequence` | 单调序号 | 非负整数，用于排序和重试场景下的顺序一致性 |
| `payload` | 结构化负载 | 支持文本、阶段、用量、指标、错误等已知变体 |
| `timestamp_ns` | 可选时间戳 | 由调用方注入；本包不读取时钟 |

`RunEventPayload` 使用枚举表达常见事件类型，同时保留未知 `kind` 的前向兼容语义：消费者应忽略不理解的事件，而不是崩溃。

**章节来源**
- [src/api/spi/run_control.mbt:14-84](file://src/api/spi/run_control.mbt#L14-L84)

### ProgressSink：进度写入边界

`ProgressSink` 只暴露一个方法：

- `emit(event)` 返回 `Result[Unit, SpiError]`。

这个返回值不是装饰性的。SPI 注释明确要求：当关键事件（用量、预算、页面终态、校验、错误、运行或阶段终态）写入失败时，必须作为错误向上返回，而不能静默丢弃。这样调用方可以在 sink 不可用时中止运行，而不是产生“看起来成功但丢失了终止信息”的结果。

**章节来源**
- [src/api/spi/run_control.mbt:86-100](file://src/api/spi/run_control.mbt#L86-L100)

### CancellationToken：取消边界

`CancellationToken` 定义了取消语义的三个操作：

| 方法 | 语义 |
|---|---|
| `is_cancelled()` | 查询当前是否已取消 |
| `on_cancel(callback)` | 注册取消回调，返回 `CancelRegistration` |
| `cancel()` | 触发取消；要求幂等，不应重复触发回调 |

`CancelRegistration` 是一个具体持有者，用于注销回调。其 `dispose()` 必须是幂等的：第二次调用应为空操作。这一约束对测试替身和真实实现都同样重要，因为取消可能从多个路径触发。

**章节来源**
- [src/api/spi/run_control.mbt:102-138](file://src/api/spi/run_control.mbt#L102-L138)

### RunControl：每次运行的上下文

`RunControl[P, C]` 是一个泛型结构体，包含：

- `progress : P`：本次运行的进度 sink。
- `cancel : C`：本次运行的取消令牌。

它刻意不暴露实验性异步运行时类型。Session 持有长期 provider，而 `RunControl` 只在单次运行生命周期内有效，从而允许用户取消某次运行而不销毁整个 Session。

**章节来源**
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

## 架构总览

RunControl SPI 在系统中承担“外部行为边界”的角色。它位于领域逻辑与外部系统之间，使以下方向的能力可以独立演进：

- 上游 CLI 或评估程序可以注入自己的 sink 和 token。
- 平台适配器可以实现真实的取消源，例如进程信号、HTTP 请求取消、超时通道。
- 应用用例可以消费取消信号，配合 DAG 调度器实现优雅中断。
- 测试可以用 fake 实现验证取消幂等、回调注销、sink 失败传播等行为。

```mermaid
classDiagram
class RunEvent {
+String kind
+String run_id
+Int32 sequence
+RunEventPayload payload
+Int64? timestamp_ns
}
class RunEventPayload {
+Text(String)
+Stage(String)
+Usage(Usage)
+Metric(String, Double)
+Error(String)
}
class ProgressSink {
<<trait>>
+emit(event) Result[Unit, SpiError]
}
class CancellationToken {
<<trait>>
+is_cancelled() Bool
+on_cancel(callback) CancelRegistration
+cancel() Unit
}
class CancelRegistration {
+dispose() Unit
}
class RunControl {
+progress : P
+cancel : C
}
class FakeCancellationToken {
+make() FakeCancellationToken
+is_cancelled() Bool
+cancel() Unit
+on_cancel(callback) CancelRegistration
+registered_count() Int32
}
class RecordingProgressSink {
+make() RecordingProgressSink
+with_failure(at) RecordingProgressSink
+event_count() Int32
+events() ArrayView[RunEvent]
+event_at(i) RunEvent?
+emit(event) Result[Unit, SpiError]
}
RunEvent --> RunEventPayload : "包含"
ProgressSink --> RunEvent : "接收"
CancellationToken --> CancelRegistration : "返回"
RunControl --> ProgressSink : "持有"
RunControl --> CancellationToken : "持有"
FakeCancellationToken ..|> CancellationToken : "实现"
RecordingProgressSink ..|> ProgressSink : "实现"
```

**图表来源** 
- [src/api/spi/run_control.mbt:14-138](file://src/api/spi/run_control.mbt#L14-L138)
- [src/api/spi/fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)
- [src/api/session/run_control.mbt:8-31](file://src/api/session/run_control.mbt#L8-L31)

## 关键组件详解

### 进度报告流程

进度事件的生命周期如下：

1. 调用方创建 `RunControl`，其中包含 `ProgressSink` 和 `CancellationToken`。
2. 用例驱动 DAG 调度器，准备就绪节点后执行页面生成或更新。
3. 页面完成后，用例构造 `RunEvent`，并通过 `ProgressSink::emit` 上报。
4. 如果 sink 写入失败，调用方应把错误视为运行失败的一部分，而不是忽略。
5. 最终运行结束时，应上报终态事件，确保用量、预算、结果等关键信息不被丢弃。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Session as "会话门面"
participant UseCase as "用例"
participant Scheduler as "调度器"
participant Sink as "ProgressSink"
Caller->>Session : "传入 RunControl"
Session->>UseCase : "传递 progress 与 cancel"
UseCase->>Scheduler : "构建并刷新 DAG"
Scheduler-->>UseCase : "返回就绪节点"
UseCase->>UseCase : "执行页面任务"
UseCase->>Sink : "emit(RunEvent)"
Sink-->>UseCase : "Result[Unit, SpiError]"
UseCase->>UseCase : "处理 sink 失败并决定是否中止"
UseCase->>Scheduler : "标记节点完成或取消"
UseCase->>Sink : "上报终态事件"
```

**图表来源** 
- [src/api/session/facade.mbt:1-15](file://src/api/session/facade.mbt#L1-L15)
- [src/app/usecases/generate.mbt:184-225](file://src/app/usecases/generate.mbt#L184-L225)
- [src/app/usecases/update.mbt:197-230](file://src/app/usecases/update.mbt#L197-L230)
- [src/api/spi/run_control.mbt:86-100](file://src/api/spi/run_control.mbt#L86-L100)

### 取消传播与 DAG 协作

取消传播遵循“快速检查 + 级联取消”的原则：

- 用例循环中多次检查 `cancel.is_cancelled()`。
- 一旦检测到取消，调用 `scheduler.dag().cancel_all()`。
- DAG 内部会把取消标记传播到所有后继节点。
- 下一次 `ready_nodes()` 不再返回被取消的节点。
- 外层循环因 `cancelled_run` 标志退出。

这种设计避免了等待下游任务自行感知父级取消，从而缩短取消延迟。

```mermaid
flowchart TD
Start["进入调度循环"] --> CheckCancel["检查取消令牌"]
CheckCancel --> IsCancelled{"已取消?"}
IsCancelled --> |否| Refresh["刷新就绪节点"]
IsCancelled --> |是| CancelAll["取消全部节点"]
CancelAll --> SetFlag["设置已取消标志"]
SetFlag --> Exit["退出调度循环"]
Refresh --> ReadyCheck{"有就绪节点?"}
ReadyCheck --> |否| Exit
ReadyCheck --> |是| ProcessNode["处理单个节点"]
ProcessNode --> CheckCancel
```

**图表来源** 
- [src/app/usecases/generate.mbt:184-225](file://src/app/usecases/generate.mbt#L184-L225)
- [src/app/usecases/update.mbt:197-230](file://src/app/usecases/update.mbt#L197-L230)
- [src/app/runner/dag.mbt:219-255](file://src/app/runner/dag.mbt#L219-L255)
- [src/app/runner/dag.mbt:257-319](file://src/app/runner/dag.mbt#L257-L319)

### 状态同步与终态保证

DAG 用“settled”表示节点已完成。实现上，`mark_settled` 把节点标记为“不再阻塞后继”，这与取消共享同一表示，但语义不同：

- 取消：上游主动中断。
- settled：任务正常完成或被跳过，但仍需让后继继续推进。

因此，页面生成成功后应先标记 settled，再上报终态事件。若先上报终态事件，UI 可能看到“完成”但后续节点仍被阻塞；若先标记 settled，则拓扑状态与用户可见状态更一致。

**章节来源**
- [src/app/runner/dag.mbt:309-319](file://src/app/runner/dag.mbt#L309-L319)
- [src/app/usecases/update.mbt:347-370](file://src/app/usecases/update.mbt#L347-L370)
- [src/app/usecases/update.mbt:1763-1777](file://src/app/usecases/update.mbt#L1763-L1777)

### 并发控制与资源管理

RunControl SPI 本身不包含线程原语，但它明确了并发边界：

| 关注点 | 设计约定 |
|---|---|
| 取消幂等 | `cancel()` 不应重复触发回调 |
| 注销幂等 | `CancelRegistration::dispose()` 应安全重复调用 |
| 事件顺序 | `sequence` 单调递增，便于重放、去重和排序 |
| 关键事件失败 | `emit` 返回错误，禁止静默丢弃 |
| 工作区写锁 | 调度器通过 `WorkspaceWriteLock` 保证一次运行内串行化写操作 |
| 事件缓冲 | L0 使用有界事件队列，溢出时丢弃最旧事件 |

`WorkspaceWriteLock` 是单槽位锁，用于声明“一个工作区同一时间只能有一个活跃发布”。虽然 L0 中调度器本身由运行串行调用，但显式锁能让架构规则成为可检查的契约。

**章节来源**
- [src/api/spi/run_control.mbt:102-138](file://src/api/spi/run_control.mbt#L102-L138)
- [src/app/runner/scheduler.mbt:17-54](file://src/app/runner/scheduler.mbt#L17-L54)
- [src/app/runner/scheduler.mbt:99-156](file://src/app/runner/scheduler.mbt#L99-L156)

## 依赖关系分析

RunControl SPI 的依赖方向清晰且单向：

- `api:spi` 不依赖 `api:session`、`app:runner`、`app:usecases`。
- `api:session` 依赖 `api:spi`，并把 `RunControl` 注入门面。
- `app:runner` 依赖 `api:spi`，消费 `CancellationToken`。
- `app:usecases` 依赖 `api:spi`，在 DAG 循环中检查取消并上报进度。

```mermaid
graph LR
SPI["api:spi<br/>run_control"] --> SESSION["api:session<br/>facade"]
SPI --> RUNNER["app:runner<br/>scheduler / dag"]
SPI --> USECASES["app:usecases<br/>generate / update"]
SESSION --> USECASES
USECASES --> RUNNER
```

**图表来源** 
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [src/api/session/facade.mbt:1-15](file://src/api/session/facade.mbt#L1-L15)
- [src/app/runner/scheduler.mbt:1-339](file://src/app/runner/scheduler.mbt#L1-L339)
- [src/app/usecases/generate.mbt:184-225](file://src/app/usecases/generate.mbt#L184-L225)
- [src/app/usecases/update.mbt:197-230](file://src/app/usecases/update.mbt#L197-L230)

**章节来源**
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [src/api/session/facade.mbt:1-15](file://src/api/session/facade.mbt#L1-L15)
- [src/app/runner/scheduler.mbt:1-339](file://src/app/runner/scheduler.mbt#L1-L339)
- [src/app/usecases/generate.mbt:184-225](file://src/app/usecases/generate.mbt#L184-L225)
- [src/app/usecases/update.mbt:197-230](file://src/app/usecases/update.mbt#L197-L230)

## 性能与并发注意事项

### 事件写入成本

`ProgressSink::emit` 可能被高频调用。建议：

- 批量写入：UI 或日志层内部做节流，而不是每个事件都落盘。
- 非阻塞输出：CLI 的 JSON sink 应尽快返回，避免阻塞任务执行。
- 失败即中止：关键事件失败时应立即返回错误，不要吞掉终态事件。

### 取消检查频率

DAG 循环在每个就绪节点前后检查取消。这是有意的设计：取消延迟与“每批就绪节点数量”成正比，而不是与“单个任务耗时”成正比。对于长时间 I/O 的任务，应在任务内部也定期检查 `is_cancelled()`。

### DAG 拓扑计算

DAG 在每次结构变化后重新计算拓扑顺序。Kahn 算法的实现会排序就绪集合，以保证确定性。对于典型 runner 规模，该开销可接受；但如果未来节点数量显著增长，应考虑增量排序或批次提交。

### 有界事件缓冲

调度器的 L0 事件队列是有界的。容量满时会丢弃最旧事件。生产实现应根据 UI 滚动窗口、NDJSON 流控和磁盘 IO 调整容量，并监控背压。

**章节来源**
- [src/app/runner/scheduler.mbt:99-156](file://src/app/runner/scheduler.mbt#L99-L156)
- [src/app/runner/dag.mbt:321-403](file://src/app/runner/dag.mbt#L321-L403)
- [src/app/usecases/generate.mbt:184-225](file://src/app/usecases/generate.mbt#L184-L225)
- [src/app/usecases/update.mbt:197-230](file://src/app/usecases/update.mbt#L197-L230)

## 故障排查指南

### 进度事件未到达 UI

排查顺序：

1. 确认 `RunControl::progress` 已被正确传入门面。
2. 确认 `emit` 返回的是 `Ok`。
3. 确认 sink 没有静默丢弃事件。
4. 确认终态事件在运行结束前被上报。
5. 如果使用 `RecordingProgressSink`，检查 `event_count()` 和 `events()`。

**章节来源**
- [src/api/spi/fake_run_control.mbt:109-179](file://src/api/spi/fake_run_control.mbt#L109-L179)
- [src/api/spi/run_control.mbt:86-100](file://src/api/spi/run_control.mbt#L86-L100)

### 取消无效

排查顺序：

1. 确认使用的是同一个 `CancellationToken`。
2. 确认 `cancel()` 被调用。
3. 确认用例循环中检查了 `is_cancelled()`。
4. 确认 DAG 调用了 `cancel_all()` 或 `cancel_node()`。
5. 确认 `on_cancel` 注册的回调未被提前 `dispose()`。

**章节来源**
- [src/api/spi/fake_run_control.mbt:15-103](file://src/api/spi/fake_run_control.mbt#L15-L103)
- [src/app/runner/dag.mbt:219-255](file://src/app/runner/dag.mbt#L219-L255)
- [src/app/usecases/generate.mbt:184-225](file://src/app/usecases/generate.mbt#L184-L225)

### 事件顺序错乱

排查顺序：

1. 确认 `sequence` 在每次运行中单调递增。
2. 确认重试不会重置全局序列。
3. 确认并发 sink 实现内部做了序列化。
4. 确认 UI 按 `sequence` 排序后再渲染。

**章节来源**
- [src/api/spi/run_control.mbt:27-59](file://src/api/spi/run_control.mbt#L27-L59)
- [src/app/usecases/generate.mbt:193-205](file://src/app/usecases/generate.mbt#L193-L205)
- [src/app/usecases/update.mbt:197-210](file://src/app/usecases/update.mbt#L197-L210)

### 关键事件丢失

SPI 明确禁止静默丢弃关键事件。如果 sink 返回错误，调用方应：

- 记录错误原因。
- 中止运行。
- 返回错误给上层。
- 不在 UI 中显示“成功完成”。

**章节来源**
- [src/api/spi/run_control.mbt:1-9](file://src/api/spi/run_control.mbt#L1-L9)
- [src/api/spi/run_control.mbt:86-100](file://src/api/spi/run_control.mbt#L86-L100)

## 结论

RunControl SPI 以最小契约提供了最大可扩展性：

- `RunEvent` 和 `RunEventPayload` 定义了向前兼容的结构化事件模型。
- `ProgressSink` 通过 `Result` 返回值强制关键事件失败可见。
- `CancellationToken` 通过幂等取消和一次性回调注册，统一了取消语义。
- `RunControl` 把每次运行的上下文与长期 Session 解耦。
- DAG 与用例通过取消检查和 settled 标记，实现优雅中断和状态同步。
- fake 实现让取消、注销、sink 失败等边界条件可以被可靠测试。

这套设计适合 CLI、Web UI、后台任务和评估框架共同复用，也适合未来引入真正的异步运行时和跨线程取消。

## 附录：集成示例与测试实践

### 自定义 RunControl 的实现思路

实现一个自定义 RunControl 时，建议遵循以下步骤：

1. 定义自己的 `ProgressSink` 实现，负责把 `RunEvent` 转换为 UI 消息、日志行或指标。
2. 定义自己的 `CancellationToken` 实现，封装外部取消源。
3. 在每次运行开始时创建新的 `RunControl`。
4. 把 `RunControl` 传入门面或用例。
5. 在运行结束时上报终态事件。
6. 在 sink 失败时中止运行，而不是继续执行。

参考路径：

- 契约定义：[src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- 每次运行绑定：[src/api/session/run_control.mbt:8-31](file://src/api/session/run_control.mbt#L8-L31)
- 门面注入方式：[src/api/session/facade.mbt:1-15](file://src/api/session/facade.mbt#L1-L15)

### 使用 fake_run_control 进行测试

`FakeCancellationToken` 适合验证：

- 初始状态未取消。
- `cancel()` 幂等。
- `on_cancel` 回调只触发一次。
- `dispose()` 后回调不再触发。
- `dispose()` 本身幂等。
- 已注册回调数量可观测。

`RecordingProgressSink` 适合验证：

- 事件按 emit 顺序记录。
- 指定索引的事件可读取。
- 注入的 sink 失败返回 `Err(Sink(...))`。
- 失败事件仍然被记录，便于断言顺序。

参考路径：

- 取消令牌测试替身：[src/api/spi/fake_run_control.mbt:15-103](file://src/api/spi/fake_run_control.mbt#L15-L103)
- 进度 sink 测试替身：[src/api/spi/fake_run_control.mbt:109-179](file://src/api/spi/fake_run_control.mbt#L109-L179)

### 与 DAG 调度器集成的最佳实践

1. 在调度循环开头检查取消。
2. 在取出就绪节点后再次检查取消。
3. 页面完成后先标记 settled，再上报终态事件。
4. 取消时调用 `cancel_all()`，让 DAG 自动传播到后继。
5. 对长时间任务，在任务内部也检查 `is_cancelled()`。
6. 对重试逻辑，保持 `sequence` 单调递增，避免事件回退。

参考路径：

- DAG 取消与就绪判断：[src/app/runner/dag.mbt:219-319](file://src/app/runner/dag.mbt#L219-L319)
- 生成用例调度循环：[src/app/usecases/generate.mbt:184-225](file://src/app/usecases/generate.mbt#L184-L225)
- 更新用例调度循环：[src/app/usecases/update.mbt:197-230](file://src/app/usecases/update.mbt#L197-L230)

### 用户体验优化建议

- **即时反馈**：在页面开始、完成、失败时分别上报事件，让用户看到细粒度进展。
- **稳定顺序**：使用 `sequence` 保证 UI 渲染顺序与执行顺序一致。
- **可取消**：提供明确的取消入口，并在 UI 中反映取消状态。
- **容错展示**：sink 失败时显示“运行异常”而不是“完成”。
- **节流渲染**：UI 层对高频事件做合并或节流，避免界面卡顿。
- **终态明确**：无论成功、失败还是取消，都应上报终态事件，避免 UI 停留在进行中。