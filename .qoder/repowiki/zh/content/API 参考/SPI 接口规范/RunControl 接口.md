# RunControl 接口

<cite>
**本文引用的文件**
- [src/api/spi/run_control.mbt](file://src/api/spi/run_control.mbt)
- [src/api/spi/fake_run_control.mbt](file://src/api/spi/fake_run_control.mbt)
- [src/api/session/run_control.mbt](file://src/api/session/run_control.mbt)
- [src/cli/json.mbt](file://src/cli/json.mbt)
- [src/app/usecases/pipeline.mbt](file://src/app/usecases/pipeline.mbt)
- [src/app/usecases/update.mbt](file://src/app/usecases/update.mbt)
- [src/app/usecases/index.mbt](file://src/app/usecases/index.mbt)
- [docs/icr-gitaccess-cancel.md](file://docs/icr-gitaccess-cancel.md)
</cite>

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

- **进度事件**：以 `RunEvent` 和 `ProgressSink` 描述单调递增的运行进度、模型用量、指标、错误和阶段结束等关键事件。
- **取消令牌**：以 `CancellationToken` 和 `CancelRegistration` 表达一次运行的生命周期取消、回调注册与幂等注销。
- **运行控制包**：以 `RunControl[P, C]` 把“本次运行应该向哪里发送进度”和“如何取消本次运行”组合成一个按运行隔离的句柄。

该接口的目标是让 CLI、Web UI、后台服务以及离线评测都能实现自己的进度输出、取消传播和资源监控，同时保证关键事件不会静默丢失、取消语义清晰、状态同步可验证。

## 项目结构

RunControl 相关代码分布在四个职责清晰的层次：

| 层次 | 主要文件 | 职责 |
|---|---|---|
| SPI 契约层 | `src/api/spi/run_control.mbt` | 定义 `RunEvent`、`RunEventPayload`、`ProgressSink`、`CancellationToken`、`CancelRegistration` |
| SPI 假实现层 | `src/api/spi/fake_run_control.mbt` | 提供 `FakeCancellationToken` 和 `RecordingProgressSink`，用于离线测试 |
| Session 适配层 | `src/api/session/run_control.mbt` | 定义按运行隔离的 `RunControl[P, C]` 包 |
| 消费方实现 | `src/cli/json.mbt`、`src/app/usecases/pipeline.mbt` 等 | 实现进度输出、取消检查、预算与资源纪律 |

```mermaid
graph TB
SPI["SPI 契约<br/>src/api/spi/run_control.mbt"]
Fake["SPI 假实现<br/>src/api/spi/fake_run_control.mbt"]
Session["Session 运行控制包<br/>src/api/session/run_control.mbt"]
Pipeline["用例管道<br/>src/app/usecases/pipeline.mbt"]
Update["更新用例<br/>src/app/usecases/update.mbt"]
Index["索引用例<br/>src/app/usecases/index.mbt"]
CLI["CLI NDJSON 输出<br/>src/cli/json.mbt"]
SPI --> Session
SPI --> Pipeline
SPI --> Update
SPI --> Index
SPI --> CLI
Fake --> SPI
Session --> Pipeline
Session --> Update
Session --> Index
CLI --> SPI
```

**图表来源**
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [src/api/spi/fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/cli/json.mbt:1-264](file://src/cli/json.mbt#L1-L264)
- [src/app/usecases/pipeline.mbt:1-396](file://src/app/usecases/pipeline.mbt#L1-L396)

**章节来源**
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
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
CLI["CLI<br/>src/cli/json.mbt"]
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
- [src/cli/json.mbt:1-264](file://src/cli/json.mbt#L1-L264)
- [src/app/usecases/pipeline.mbt:1-396](file://src/app/usecases/pipeline.mbt#L1-L396)

## 详细组件分析

### 进度事件的生命周期

进度事件从领域逻辑产生，经过 `ProgressSink` 到达具体输出。CLI 使用 `JsonProgressSink` 把每个事件序列化为一条 NDJSON 行；测试使用 `RecordingProgressSink` 记录事件并可选择在指定位置注入失败。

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
- [src/cli/json.mbt:103-140](file://src/cli/json.mbt#L103-L140)
- [src/cli/json.mbt:246-264](file://src/cli/json.mbt#L246-L264)
- [src/api/spi/fake_run_control.mbt:159-179](file://src/api/spi/fake_run_control.mbt#L159-L179)

#### CLI 中的进度输出

CLI 的 `--json` 模式要求标准输出只包含 NDJSON 行，诊断和警告走标准错误。`ndjson_of_event` 把 `RunEvent` 转换为 JSON 对象，包含 `kind`、`run_id`、`seq`、`ts` 和 `payload`。

`JsonProgressSink` 同步写出每条事件。同步写意味着慢消费者会产生背压，失败写入会暴露给调用方，关键事件不会被静默丢弃。

**章节来源**
- [src/cli/json.mbt:1-10](file://src/cli/json.mbt#L1-L10)
- [src/cli/json.mbt:103-140](file://src/cli/json.mbt#L103-L140)
- [src/cli/json.mbt:246-264](file://src/cli/json.mbt#L246-L264)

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
- [src/app/usecases/pipeline.mbt:66-99](file://src/app/usecases/pipeline.mbt#L66-L99)
- [src/app/usecases/pipeline.mbt:197-227](file://src/app/usecases/pipeline.mbt#L197-L227)
- [src/app/usecases/pipeline.mbt:257-312](file://src/app/usecases/pipeline.mbt#L257-L312)
- [src/app/usecases/pipeline.mbt:343-379](file://src/app/usecases/pipeline.mbt#L343-L379)

#### 取消与预算的关系

模型尝试遵循“预留、调用、结算或取消预留”的预算纪律。如果模型调用失败或被取消，预留的 token 和成本会被释放，避免账本泄漏。

**章节来源**
- [src/app/usecases/pipeline.mbt:323-379](file://src/app/usecases/pipeline.mbt#L323-L379)

### 状态同步机制

RunControl 的状态同步主要通过三种机制完成：

1. **单调序列号**：`RunEvent.sequence` 在同一 `run_id` 内单调递增，消费者可以据此判断事件顺序。
2. **取消状态查询**：`is_cancelled` 是纯查询，调用方在合适位置轮询，避免强耦合异步通知。
3. **结果传播**：`ProgressSink::emit` 返回 `Result`，关键事件失败时立即向上传播，而不是吞掉错误。

需要注意的是，`pipeline.mbt` 中的 `emit_progress` 对普通进度事件做了降级处理：如果事件构造失败，它会静默忽略。这是为了避免进度问题中断主流程，但关键事件仍应通过 `Result` 路径上报。

**章节来源**
- [src/api/spi/run_control.mbt:27-59](file://src/api/spi/run_control.mbt#L27-L59)
- [src/app/usecases/pipeline.mbt:27-40](file://src/app/usecases/pipeline.mbt#L27-L40)

### 不同运行环境的实现示例

#### CLI 环境

CLI 通过 `JsonProgressSink` 把 `RunEvent` 转为 NDJSON。它不实现业务规则，只做事件呈现。最终摘要如 `generate_finished_json`、`validate_finished_json`、`search_finished_json`、`index_finished_json` 也通过同一通道输出。

**章节来源**
- [src/cli/json.mbt:1-10](file://src/cli/json.mbt#L1-L10)
- [src/cli/json.mbt:103-140](file://src/cli/json.mbt#L103-L140)
- [src/cli/json.mbt:146-240](file://src/cli/json.mbt#L146-L240)
- [src/cli/json.mbt:246-264](file://src/cli/json.mbt#L246-L264)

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
Update["src/app/usecases/update.mbt"]
Index["src/app/usecases/index.mbt"]
CLI["src/cli/json.mbt"]
SPI --> Session
Fake --> SPI
Session --> Pipeline
Session --> Update
Session --> Index
SPI --> Pipeline
SPI --> Update
SPI --> Index
SPI --> CLI
```

**图表来源**
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [src/api/spi/fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/app/usecases/pipeline.mbt:1-396](file://src/app/usecases/pipeline.mbt#L1-L396)
- [src/app/usecases/update.mbt:347-371](file://src/app/usecases/update.mbt#L347-L371)
- [src/app/usecases/index.mbt:55-88](file://src/app/usecases/index.mbt#L55-L88)
- [src/cli/json.mbt:1-264](file://src/cli/json.mbt#L1-L264)

### 取消能力的已知边界

根据 ICR 裁决记录，`api:spi@v2` 的 `GitAccess` 中：

- `prepare(source, policy, cancel)` 已携带取消令牌；
- `manifest(snapshot)` 返回有界拉取流，消费者可在批次间检查取消；
- `read(snapshot, path, byte_limit)` 有字节上限，消费者可在文件循环中检查取消；
- `compare(previous, current)` 和 `churn(snapshot, window)` 不带取消参数。

这意味着 Ctrl-C 在 `compare` 或 `churn` 的底层 git plumbing 调用期间可能无法打断子进程。当前策略是保持 v2 契约冻结，通过 app/platform 层的非契约手段缓解，而不是升级 SPI。

**章节来源**
- [docs/icr-gitaccess-cancel.md:1-20](file://docs/icr-gitaccess-cancel.md#L1-L20)

## 性能与并发考量

### 进度输出的性能影响

`JsonProgressSink` 同步写出 NDJSON。同步写会带来两个特性：

- 慢消费者会产生背压，上游调用会被阻塞；
- 关键事件不会因为异步缓冲而被静默丢弃。

对于 CLI，这通常是期望行为：终端写入慢时应让上游减速，而不是堆积内存。对于 Web UI 或后台服务，建议把 `emit` 包装成非阻塞队列，并在队列满时返回错误或降级日志，避免阻塞主流程。

**章节来源**
- [src/cli/json.mbt:246-264](file://src/cli/json.mbt#L246-L264)

### 取消检查点的开销

取消检查是轻量布尔查询，开销很低。真正需要关注的是检查点的位置：

- 太稀疏：取消后仍执行大量工作；
- 太密集：短任务可能被过度检查。

当前实现把取消检查放在批量 I/O、文件遍历、模型调用等明显耗时操作之前，属于合理折中。

**章节来源**
- [src/app/usecases/pipeline.mbt:15-40](file://src/app/usecases/pipeline.mbt#L15-L40)
- [src/app/usecases/pipeline.mbt:66-99](file://src/app/usecases/pipeline.mbt#L66-L99)
- [src/app/usecases/pipeline.mbt:197-227](file://src/app/usecases/pipeline.mbt#L197-L227)
- [src/app/usecases/pipeline.mbt:257-312](file://src/app/usecases/pipeline.mbt#L257-L312)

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
- [src/app/usecases/pipeline.mbt:323-379](file://src/app/usecases/pipeline.mbt#L323-L379)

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

### 取消不生效

如果取消看起来没有效果，检查：

1. 是否在长循环、I/O 流、模型调用前调用了 `check_cancel`；
2. 是否调用了 `is_cancelled`；
3. 是否误以为 `cancel` 会中断正在执行的系统调用；
4. 是否使用了 `compare` 或 `churn` 这类当前不带取消参数的 API。

**章节来源**
- [src/app/usecases/pipeline.mbt:15-40](file://src/app/usecases/pipeline.mbt#L15-L40)
- [docs/icr-gitaccess-cancel.md:1-20](file://docs/icr-gitaccess-cancel.md#L1-L20)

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
- [src/app/usecases/pipeline.mbt:323-379](file://src/app/usecases/pipeline.mbt#L323-L379)

## 结论

RunControl SPI 用最小且稳定的契约，把运行控制拆分为进度、取消和按运行隔离的控制包。它的关键设计包括：

- 进度事件带单调序列号和结构化负载；
- 进度写入返回 `Result`，关键错误不可静默丢弃；
- 取消令牌支持幂等取消、一次性回调和幂等注销；
- `RunControl[P, C]` 让 Session 与单次运行解耦；
- CLI、测试和平台适配器都可以实现相同边界；
- 取消检查点放在 I/O、流和模型调用附近，而不是依赖全局异步运行时。

对于 Web UI 和后台服务，建议在 `ProgressSink::emit` 中实现非阻塞输出，在 `CancellationToken` 中绑定请求或任务上下文，并通过 `RunEventPayload::Metric` 和 `RunEventPayload::Usage` 上报监控指标。对于调试，应优先使用 `RecordingProgressSink` 记录事件顺序，再切换到生产 sink。