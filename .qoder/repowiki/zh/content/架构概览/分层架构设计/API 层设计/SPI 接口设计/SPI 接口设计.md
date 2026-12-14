# SPI 接口设计

<cite>
**本文引用的文件**   
- [git.mbt](file://src/api/spi/git.mbt)
- [model.mbt](file://src/api/spi/model.mbt)
- [embedding.mbt](file://src/api/spi/embedding.mbt)
- [run_control.mbt](file://src/api/spi/run_control.mbt)
- [error.mbt](file://src/api/spi/error.mbt)
- [fake_git.mbt](file://src/api/spi/fake_git.mbt)
- [fake_model.mbt](file://src/api/spi/fake_model.mbt)
- [fake_embedding.mbt](file://src/api/spi/fake_embedding.mbt)
- [fake_run_control.mbt](file://src/api/spi/fake_run_control.mbt)
- [M0-contract-spi-000\report.md](file://docs/tasks/M0-contract-spi-000/report.md)
- [M1-contract-spi-002\report.md](file://docs/tasks/M1-contract-spi-002/report.md)
- [system-architecture.md](file://docs/system-architecture.md)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与边界特性](#性能与边界特性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：实现自定义 SPI 的参考路径](#附录实现自定义-spi-的参考路径)

## 引言

`api:spi` 是 MoonWiki 的核心服务提供者接口层。它不直接实现 Git、模型或向量嵌入调用，而是定义一组稳定的扩展边界，使平台适配器、CLI、应用运行器和测试可以替换运行时行为。

本 SPI 层的设计目标包括：

- 明确四类对外契约：`GitAccess`、`ModelProvider`、`EmbeddingProvider`、`ProgressSink` 与 `CancellationToken`。
- 通过构造器校验、`Result` 错误和确定性指纹，保证输入合法、失败可观测、离线回放可复现。
- 使用 `pub(open)` trait 支持跨包实现，同时避免把实验异步运行时暴露为公共 API。
- 提供 `Fake*`、`Recording*`、`Replay*` 等假实现，让 L0 测试无需网络、文件系统、时钟或随机数。
- 以 `.mbti` 生成快照作为契约冻结证据，并通过任务报告记录版本演进。

系统架构文档将 `Session` 的稳定语义与 `services` 的可替换边界描述为 SPI 契约的最终使用者视角；SPI 源码则给出精确的 MoonBit 类型、方法签名和错误语义。

**章节来源**
- [system-architecture.md:314-354](file://docs/system-architecture.md#L314-L354)

## 项目结构

`src/api/spi` 按职责拆分，而不是按语言或平台拆分：

| 文件 | 职责 |
|---|---|
| `git.mbt` | `Source`、`InventoryPolicy`、`SnapshotHandle`、`FileMetadata`、`ManifestStream`、`ReadOutput`、`ChangeCandidates`、`ChurnData` 与 `GitAccess` trait |
| `model.mbt` | `Message`、`Usage`、`FinishReason`、`ModelCapabilities`、`ModelRequest`、`ModelResponse` 与 `ModelProvider` trait |
| `embedding.mbt` | `EmbeddingCapabilities`、`EmbeddingItem`、`EmbeddingBatch`、`EmbeddingVector`、`EmbeddingResponse` 与 `EmbeddingProvider` trait |
| `run_control.mbt` | `RunEvent`、`RunEventPayload`、`CancelRegistration`、`ProgressSink`、`CancellationToken` |
| `error.mbt` | 统一的 `SpiError` 枚举及人类可读诊断 |
| `fake_git.mbt` | 离线 `GitAccess` 双对象 |
| `fake_model.mbt` | 录制与回放的 `ModelProvider` 双对象 |
| `fake_embedding.mbt` | 录制与回放的 `EmbeddingProvider` 双对象 |
| `fake_run_control.mbt` | 取消令牌与进度 sink 的双对象 |

```mermaid
graph TB
Spi["api:spi 契约层"]
Model["core:model@v1"]
Std["标准库"]
Platform["platform 适配器"]
App["应用与 Session"]
Test["测试与夹具"]
Spi --> Model
Spi --> Std
Platform --> Spi
App --> Spi
Test --> Spi
```

**图表来源**
- [git.mbt:1-6](file://src/api/spi/git.mbt#L1-L6)
- [model.mbt:1-5](file://src/api/spi/model.mbt#L1-L5)
- [embedding.mbt:1-5](file://src/api/spi/embedding.mbt#L1-L5)
- [run_control.mbt:1-9](file://src/api/spi/run_control.mbt#L1-L9)

**章节来源**
- [git.mbt:1-6](file://src/api/spi/git.mbt#L1-L6)
- [model.mbt:1-5](file://src/api/spi/model.mbt#L1-L5)
- [embedding.mbt:1-5](file://src/api/spi/embedding.mbt#L1-L5)
- [run_control.mbt:1-9](file://src/api/spi/run_control.mbt#L1-L9)

## 核心组件

### 统一错误模型

所有 SPI 操作都返回 `Result[T, SpiError]`。`SpiError` 是单一错误枚举，覆盖取消、无效参数、路径缺失、快照缺失、提供者错误、回放状态、维度不一致、空批次和 sink 写入失败。

关键约束：

- 取消不是 panic 或 abort。
- 空响应不会掩盖失败。
- 人类可读消息不得携带凭据。
- 错误由调用方决定重试、预算消耗或终止。

**章节来源**
- [error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

### GitAccess：仓库内容边界

`GitAccess` 是仓库内容的扩展边界。它不读取配置、不调用真实 Git、不自行重试。

主要 DTO：

| 类型 | 作用 | 重要约束 |
|---|---|---|
| `Source` | 指定远程 URL 或本地目录 | URL 不得包含 userinfo；`branch`、`tag`、`commit`、`subdir` 可为空 |
| `InventoryPolicy` | include/exclude 模式与文件数、字节上限 | `max_files`、`max_bytes` 必须非负 |
| `SnapshotHandle` | 已准备快照的不透明句柄 | `snapshot_id` 不能为空 |
| `FileMetadata` | 包装 `core:model.FileEntry` | 路径、哈希、大小来自冻结契约 |
| `ManifestStream` | 有界拉取流 | 空批次表示耗尽；限制必须非负 |
| `ReadOutput` | 可能截断的字节输出 | 字节数不得超过 `byte_limit` |
| `ChangeCandidates` | 可选差异候选 | 正确性权威仍是 manifest 与指纹 |
| `ChurnData` | 可选窗口变更数据 | 仅用于优化，不替代最终清单 |

`GitAccess` 的方法契约如下：

| 方法 | 输入 | 返回值 | 语义 |
|---|---|---|---|
| `prepare` | `Source`、`InventoryPolicy`、`CancellationToken` | `SnapshotHandle` 或 `Cancelled` | 准备快照；取消立即失败 |
| `manifest` | `SnapshotHandle` | `ManifestStream` | 打开有界清单流 |
| `read` | `SnapshotHandle`、路径、`byte_limit` | `ReadOutput` | 最多读取 `byte_limit` 字节 |
| `compare` | 前一个与当前快照 | `ChangeCandidates?` | 可用时返回候选差异 |
| `churn` | `SnapshotHandle`、窗口 | `ChurnData?` | 可用时返回窗口内变更 |

`Source::make_git` 会拒绝空 URL、URL authority 中的 userinfo 以及非法 `subdir`。无 scheme 的 URL 不再在冒号处截断 authority，因此 `user:secret@host/repo` 会被拒绝，而 `github.com/x/y.git` 仍可作为远程源接受。

**章节来源**
- [git.mbt:11-28](file://src/api/spi/git.mbt#L11-L28)
- [git.mbt:30-74](file://src/api/spi/git.mbt#L30-L74)
- [git.mbt:127-190](file://src/api/spi/git.mbt#L127-L190)
- [git.mbt:196-257](file://src/api/spi/git.mbt#L196-L257)
- [git.mbt:277-377](file://src/api/spi/git.mbt#L277-L377)
- [git.mbt:388-454](file://src/api/spi/git.mbt#L388-L454)

### ModelProvider：模型补全边界

`ModelProvider` 暴露模型能力与一次补全调用。它没有 `retry` 方法，也没有隐藏重试策略；失败通过 `Err` 上报，由预算或应用层决定是否再次尝试。

关键 DTO：

| 类型 | 作用 | 重要约束 |
|---|---|---|
| `MessageRole` | 消息角色 | 映射为稳定字符串 |
| `Message` | 单条消息 | `content` 不能为空 |
| `Usage` | token 用量 | 三个计数均非负 |
| `FinishReason` | 结束原因 | 包含 `Stop`、`Length`、`ContentFilter`、`ToolCalls`、`Other` |
| `ModelCapabilities` | 声明式能力 | 纯数据，无不变量 |
| `ModelRequest` | 完整请求 | `request_id`、`model`、`messages` 非空；temperature 在 `[0.0, 2.0]` |
| `ModelResponse` | 补全响应 | 文本、结束原因、用量、是否估计值 |

`ModelProvider` 的方法契约如下：

| 方法 | 输入 | 返回值 | 语义 |
|---|---|---|---|
| `capabilities` | 无 | `ModelCapabilities` | 声明 provider 能力 |
| `complete` | `ModelRequest`、`CancellationToken` | `ModelResponse` 或 `Err` | 执行一次补全；取消返回 `Cancelled` |

`ModelRequest::fingerprint` 生成不含时钟和随机数的规范化指纹，供 Replay 在不希望按 `request_id` 匹配时使用。

**章节来源**
- [model.mbt:10-64](file://src/api/spi/model.mbt#L10-L64)
- [model.mbt:70-143](file://src/api/spi/model.mbt#L70-L143)
- [model.mbt:149-333](file://src/api/spi/model.mbt#L149-L333)
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)

### EmbeddingProvider：向量嵌入边界

`EmbeddingProvider` 暴露 embedding 能力与批量嵌入调用。同样没有隐藏重试；空批次返回 `EmptyBatch`，而不是静默成功。

关键 DTO：

| 类型 | 作用 | 重要约束 |
|---|---|---|
| `EmbeddingCapabilities` | 批大小、最大维度、是否支持归一化 | 纯数据 |
| `EmbeddingItem` | 单个条目 | 构造时 trim，结果不能为空 |
| `EmbeddingBatch` | 批量请求 | `request_id`、`model` 非空；`dimensions` 若存在则至少为 1 |
| `EmbeddingVector` | 向量 | 已知维度必须等于 `values.length()` |
| `EmbeddingResponse` | 批量响应 | 向量数量与请求项数一致；已知维度必须一致 |

`EmbeddingProvider` 的方法契约如下：

| 方法 | 输入 | 返回值 | 语义 |
|---|---|---|---|
| `capabilities` | 无 | `EmbeddingCapabilities` | 声明 provider 能力 |
| `embed` | `EmbeddingBatch`、`CancellationToken` | `EmbeddingResponse` 或 `Err` | 执行一次批量嵌入 |

`EmbeddingVector::make` 会在显式维度与数组长度不一致时报 `DimensionMismatch`；`EmbeddingResponse::make` 会检查所有已知维度的向量是否一致。

**章节来源**
- [embedding.mbt:10-107](file://src/api/spi/embedding.mbt#L10-L107)
- [embedding.mbt:132-259](file://src/api/spi/embedding.mbt#L132-L259)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)

### RunControl：进度与取消边界

`RunControl` 相关类型集中在 `run_control.mbt`。它不暴露实验异步运行时；`Session` 只承诺 `RunControl` 含取消令牌和进度 sink。

关键 DTO：

| 类型 | 作用 | 重要约束 |
|---|---|---|
| `RunEventPayload` | 事件负载 | 文本、阶段、用量、指标、错误 |
| `RunEvent` | 单调进度事件 | `kind`、`run_id` 非空；`sequence` 非负 |
| `CancelRegistration` | 取消回调注册句柄 | `dispose` 幂等 |
| `ProgressSink` | 进度 sink 边界 | `emit` 失败必须向上传播 |
| `CancellationToken` | 取消边界 | `cancel` 幂等；`on_cancel` 注册一次性回调 |

`ProgressSink::emit` 返回 `Result[Unit, SpiError]`，因为关键事件（用量、预算、页面终端、验证、错误、运行或阶段终端）写入失败不能被静默丢弃。

`CancellationToken` 的语义是：

- `is_cancelled` 反映当前状态。
- `on_cancel` 注册回调并返回可 `dispose` 的句柄。
- `cancel` 幂等，重复调用不会重复触发回调。
- 已 `dispose` 的回调不再触发。

**章节来源**
- [run_control.mbt:14-84](file://src/api/spi/run_control.mbt#L14-L84)
- [run_control.mbt:90-137](file://src/api/spi/run_control.mbt#L90-L137)

## 架构总览

SPI 位于应用与平台之间。应用通过 `Session` 传入 `services` 和 `RunControl`；平台适配器实现 `GitAccess`、`ModelProvider`、`EmbeddingProvider`；CLI 实现 `ProgressSink`；测试使用假实现。

```mermaid
graph TB
Session["Session 入口"]
Services["services 可替换边界"]
RunControl["RunControl"]
GitAccess["GitAccess"]
ModelProvider["ModelProvider"]
EmbeddingProvider["EmbeddingProvider"]
ProgressSink["ProgressSink"]
CancellationToken["CancellationToken"]
PlatformGit["platform/git"]
PlatformModel["platform/model_*"]
PlatformEmbedding["platform/embedding"]
Fake["Fake / Recording / Replay"]
Session --> Services
Session --> RunControl
Services --> GitAccess
Services --> ModelProvider
Services --> EmbeddingProvider
RunControl --> ProgressSink
RunControl --> CancellationToken
PlatformGit --> GitAccess
PlatformModel --> ModelProvider
PlatformEmbedding --> EmbeddingProvider
Fake --> GitAccess
Fake --> ModelProvider
Fake --> EmbeddingProvider
Fake --> ProgressSink
Fake --> CancellationToken
```

**图表来源**
- [system-architecture.md:314-354](file://docs/system-architecture.md#L314-L354)
- [git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [run_control.mbt:90-137](file://src/api/spi/run_control.mbt#L90-L137)

## 详细组件分析

### GitAccess 契约与实现模式

`GitAccess` 是一个 `pub(open) trait`。`pub(open)` 是为了允许下游 `platform/**` 包实现该 trait；普通 `pub trait` 在 MoonBit 中是只读的，跨包 `impl` 会报 `[4145]`。

```mermaid
classDiagram
class Source {
+url() String?
+local_path() String?
+branch() String?
+tag() String?
+commit() String?
+subdir() String
+is_remote() Bool
+is_local() Bool
}
class InventoryPolicy {
+includes() ArrayView[String]
+exclude() ArrayView[String]
+max_files() Int32
+max_bytes() Int32
+policy_hash() String
}
class SnapshotHandle {
+snapshot_id() String
}
class FileMetadata {
+entry() FileEntry
}
class ManifestStream {
+next_batch(limit) Result[Array[FileMetadata], SpiError]
}
class ReadOutput {
+content() ArrayView[Byte]
+truncated() Bool
+byte_length() Int32
}
class ChangeCandidates {
+added
+removed
+modified
}
class ChurnData {
+window
+changed_paths
+change_count
}
class GitAccess {
<<trait>>
+prepare(source, policy, cancel) Result[SnapshotHandle, SpiError]
+manifest(snapshot) Result[ManifestStream, SpiError]
+read(snapshot, path, byte_limit) Result[ReadOutput, SpiError]
+compare(previous, current) Result[ChangeCandidates?, SpiError]
+churn(snapshot, window) Result[ChurnData?, SpiError]
}
class FakeGitAccess {
+default() Result[FakeGitAccess, SpiError]
+make(files, compare, churn) Result[FakeGitAccess, SpiError]
+prepare(...)
+manifest(...)
+read(...)
+compare(...)
+churn(...)
}
GitAccess <|.. FakeGitAccess : "实现"
SnapshotHandle --> FileMetadata : "清单消费"
FileMetadata --> Source : "由上游 Source 派生"
```

**图表来源**
- [git.mbt:11-28](file://src/api/spi/git.mbt#L11-L28)
- [git.mbt:196-257](file://src/api/spi/git.mbt#L196-L257)
- [git.mbt:277-377](file://src/api/spi/git.mbt#L277-L377)
- [git.mbt:388-454](file://src/api/spi/git.mbt#L388-L454)
- [fake_git.mbt:46-96](file://src/api/spi/fake_git.mbt#L46-L96)
- [fake_git.mbt:117-288](file://src/api/spi/fake_git.mbt#L117-L288)

#### prepare 流程

```mermaid
flowchart TD
Start(["prepare 入口"]) --> CheckCancel["检查取消令牌"]
CheckCancel --> Cancelled{"已取消?"}
Cancelled --> |是| ReturnCancelled["返回 Cancelled"]
Cancelled --> |否| BuildId["生成快照 id"]
BuildId --> ChooseKind{"Source 是本地还是远程?"}
ChooseKind --> |本地| LocalKind["SourceKind.LocalDirectory"]
ChooseKind --> |远程| GitKind["SourceKind.Git"]
LocalKind --> BuildSnapshot["构建 core:model.Snapshot"]
GitKind --> BuildSnapshot
BuildSnapshot --> SaveEntry["保存 FakeGitEntry"]
SaveEntry --> ReturnHandle["返回 SnapshotHandle"]
ReturnCancelled --> End(["退出"])
ReturnHandle --> End
```

**图表来源**
- [fake_git.mbt:117-156](file://src/api/spi/fake_git.mbt#L117-L156)
- [fake_git.mbt:306-351](file://src/api/spi/fake_git.mbt#L306-L351)

#### read 流程

```mermaid
flowchart TD
Start(["read 入口"]) --> ValidateLimit["校验 byte_limit 非负"]
ValidateLimit --> FindEntry["查找快照句柄"]
FindEntry --> NotFound{"快照不存在?"}
NotFound --> |是| ReturnNotFound["返回 SnapshotNotFound"]
NotFound --> |否| SearchFile["按路径搜索文件"]
SearchFile --> FileFound{"找到文件?"}
FileFound --> |否| ReturnPath["返回 PathNotFound"]
FileFound --> |是| Truncate["按 byte_limit 截断"]
Truncate --> ReturnOutput["返回 ReadOutput"]
ReturnNotFound --> End(["退出"])
ReturnPath --> End
ReturnOutput --> End
```

**图表来源**
- [fake_git.mbt:200-232](file://src/api/spi/fake_git.mbt#L200-L232)

**章节来源**
- [git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)
- [fake_git.mbt:117-288](file://src/api/spi/fake_git.mbt#L117-L288)

### ModelProvider 契约与实现模式

`ModelProvider` 同样是 `pub(open) trait`。`complete` 泛型接收任意满足 `CancellationToken` 的类型，从而只暴露取消接口，而不暴露具体 provider 类型。

```mermaid
classDiagram
class Message {
+role() MessageRole
+content() String
+name() String?
}
class Usage {
+input_tokens() Int32
+output_tokens() Int32
+total_tokens() Int32
}
class FinishReason {
+to_string() String
}
class ModelCapabilities {
+max_input_tokens
+max_output_tokens
+context_window
+supports_tools
+supports_structured_output
}
class ModelRequest {
+request_id() String
+model() String
+revision() String?
+schema() String?
+language() String?
+temperature() Double?
+max_output_tokens() Int32?
+messages() ArrayView[Message]
+fingerprint() String
}
class ModelResponse {
+text() String
+finish_reason() FinishReason
+usage() Usage
+usage_estimated() Bool
}
class ModelProvider {
<<trait>>
+capabilities() ModelCapabilities
+complete(request, cancel) Result[ModelResponse, SpiError]
}
class RecordingModelProvider {
+make(caps, scripted)
+recorded_count() Int32
+recorded_requests() ArrayView[ModelRequest]
+scripted_remaining() Int32
+capabilities()
+complete(...)
}
class ReplayModelProvider {
+make(caps)
+add(key, response)
+entry_count() Int32
+capabilities()
+complete(...)
}
ModelProvider <|.. RecordingModelProvider : "实现"
ModelProvider <|.. ReplayModelProvider : "实现"
ModelRequest --> Message : "包含"
ModelResponse --> Usage : "包含"
```

**图表来源**
- [model.mbt:10-64](file://src/api/spi/model.mbt#L10-L64)
- [model.mbt:70-143](file://src/api/spi/model.mbt#L70-L143)
- [model.mbt:149-333](file://src/api/spi/model.mbt#L149-L333)
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)
- [fake_model.mbt:20-106](file://src/api/spi/fake_model.mbt#L20-L106)
- [fake_model.mbt:112-206](file://src/api/spi/fake_model.mbt#L112-L206)

#### complete 调用序列

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Provider as "ModelProvider"
participant Token as "CancellationToken"
participant Recorder as "RecordingModelProvider"
participant Replayer as "ReplayModelProvider"
Caller->>Provider : complete(ModelRequest, cancel)
Provider->>Token : is_cancelled()
Token-->>Provider : true 或 false
alt 已取消
Provider-->>Caller : Err(Cancelled)
else 未取消
alt RecordingModelProvider
Provider->>Recorder : 记录请求
Provider->>Recorder : 取出下一个脚本响应
Recorder-->>Provider : ModelResponse 或 ScriptExhausted
Provider-->>Caller : Ok(ModelResponse) 或 Err(ScriptExhausted)
else ReplayModelProvider
Provider->>Replayer : 按 request_id 查找
Provider->>Replayer : 再按 fingerprint 查找
Replayer-->>Provider : 索引或 -1
alt 命中且未消费
Provider-->>Caller : Ok(已注册响应)
else 未命中
Provider-->>Caller : Err(ReplayMiss)
else 已消费
Provider-->>Caller : Err(ReplayConsumed)
end
end
end
```

**图表来源**
- [fake_model.mbt:82-106](file://src/api/spi/fake_model.mbt#L82-L106)
- [fake_model.mbt:163-193](file://src/api/spi/fake_model.mbt#L163-L193)

**章节来源**
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)
- [fake_model.mbt:20-106](file://src/api/spi/fake_model.mbt#L20-L106)
- [fake_model.mbt:112-206](file://src/api/spi/fake_model.mbt#L112-L206)

### EmbeddingProvider 契约与实现模式

`EmbeddingProvider` 与 `ModelProvider` 的结构相似，但面向批量向量嵌入。

```mermaid
classDiagram
class EmbeddingCapabilities {
+max_batch_size
+max_dimensions
+supports_normalization
}
class EmbeddingItem {
+content() String
}
class EmbeddingBatch {
+request_id() String
+model() String
+revision() String?
+dimensions() Int32?
+items() ArrayView[EmbeddingItem]
+item_count() Int32
+fingerprint() String
}
class EmbeddingVector {
+values() ArrayView[Double]
+dimension() Int32?
}
class EmbeddingResponse {
+request_id() String
+model() String
+vectors() ArrayView[EmbeddingVector]
+usage() Usage
+usage_estimated() Bool
}
class EmbeddingProvider {
<<trait>>
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result[EmbeddingResponse, SpiError]
}
class RecordingEmbeddingProvider {
+make(caps, scripted)
+recorded_count() Int32
+recorded_batches() ArrayView[EmbeddingBatch]
+scripted_remaining() Int32
+capabilities()
+embed(...)
}
class ReplayEmbeddingProvider {
+make(caps)
+add(key, response)
+entry_count() Int32
+capabilities()
+embed(...)
}
EmbeddingProvider <|.. RecordingEmbeddingProvider : "实现"
EmbeddingProvider <|.. ReplayEmbeddingProvider : "实现"
EmbeddingBatch --> EmbeddingItem : "包含"
EmbeddingResponse --> EmbeddingVector : "包含"
```

**图表来源**
- [embedding.mbt:10-107](file://src/api/spi/embedding.mbt#L10-L107)
- [embedding.mbt:132-259](file://src/api/spi/embedding.mbt#L132-L259)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [fake_embedding.mbt:21-111](file://src/api/spi/fake_embedding.mbt#L21-L111)
- [fake_embedding.mbt:117-216](file://src/api/spi/fake_embedding.mbt#L117-L216)

**章节来源**
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [fake_embedding.mbt:21-111](file://src/api/spi/fake_embedding.mbt#L21-L111)
- [fake_embedding.mbt:117-216](file://src/api/spi/fake_embedding.mbt#L117-L216)

### RunControl 契约与实现模式

`ProgressSink` 和 `CancellationToken` 共同构成运行控制边界。

```mermaid
classDiagram
class RunEventPayload {
<<enum>>
Text
Stage
Usage
Metric
Error
}
class RunEvent {
+kind() String
+run_id() String
+sequence() Int32
+payload() RunEventPayload
+timestamp_ns() Int64?
}
class CancelRegistration {
+dispose() Unit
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
class FakeCancellationToken {
+make()
+registered_count() Int32
+is_cancelled()
+cancel()
+on_cancel(...)
}
class RecordingProgressSink {
+make()
+with_failure(at)
+event_count() Int32
+events() ArrayView[RunEvent]
+event_at(i) RunEvent?
+emit(...)
}
ProgressSink <|.. RecordingProgressSink : "实现"
CancellationToken <|.. FakeCancellationToken : "实现"
RunEvent --> RunEventPayload : "包含"
```

**图表来源**
- [run_control.mbt:14-84](file://src/api/spi/run_control.mbt#L14-L84)
- [run_control.mbt:90-137](file://src/api/spi/run_control.mbt#L90-L137)
- [fake_run_control.mbt:15-103](file://src/api/spi/fake_run_control.mbt#L15-L103)
- [fake_run_control.mbt:109-179](file://src/api/spi/fake_run_control.mbt#L109-L179)

#### 取消与进度事件交互

```mermaid
sequenceDiagram
participant App as "应用"
participant Sink as "ProgressSink"
participant Token as "CancellationToken"
participant FakeToken as "FakeCancellationToken"
participant FakeSink as "RecordingProgressSink"
App->>Token : on_cancel(callback)
Token-->>App : CancelRegistration
App->>Sink : emit(RunEvent)
Sink-->>App : Ok 或 Err(Sink)
App->>Token : cancel()
Token->>FakeToken : 标记已取消
FakeToken->>FakeToken : 触发活跃回调
App->>Token : is_cancelled()
Token-->>App : true
App->>Token : dispose()
Token-->>App : 幂等无副作用
```

**图表来源**
- [fake_run_control.mbt:52-103](file://src/api/spi/fake_run_control.mbt#L52-L103)
- [fake_run_control.mbt:160-179](file://src/api/spi/fake_run_control.mbt#L160-L179)

**章节来源**
- [run_control.mbt:90-137](file://src/api/spi/run_control.mbt#L90-L137)
- [fake_run_control.mbt:15-103](file://src/api/spi/fake_run_control.mbt#L15-L103)
- [fake_run_control.mbt:109-179](file://src/api/spi/fake_run_control.mbt#L109-L179)

## 依赖关系分析

SPI 层的依赖方向是单向的：

- `api:spi` 依赖 `core:model@v1` 和标准库。
- `platform/**` 适配器依赖 `api:spi`。
- `app` 与 `cli` 依赖 `api:spi`。
- 测试依赖 `api:spi` 及其假实现。

```mermaid
graph LR
CoreModel["core:model@v1"]
Std["标准库"]
Spi["api:spi"]
PlatformGit["platform/git"]
PlatformModel["platform/model_*"]
PlatformEmbedding["platform/embedding"]
App["app / cli"]
Tests["测试"]
CoreModel --> Spi
Std --> Spi
Spi --> PlatformGit
Spi --> PlatformModel
Spi --> PlatformEmbedding
Spi --> App
Spi --> Tests
```

**图表来源**
- [git.mbt:1-6](file://src/api/spi/git.mbt#L1-L6)
- [model.mbt:1-5](file://src/api/spi/model.mbt#L1-L5)
- [embedding.mbt:1-5](file://src/api/spi/embedding.mbt#L1-L5)
- [M0-contract-spi-000\report.md:33-47](file://docs/tasks/M0-contract-spi-000/report.md#L33-L47)

### 接口间依赖与组合

- `GitAccess` 依赖 `CancellationToken`，但不依赖 `ProgressSink`。
- `ModelProvider` 和 `EmbeddingProvider` 依赖 `CancellationToken`。
- `ProgressSink` 与 `CancellationToken` 是独立边界，由 `Session` 或上层组装。
- `ManifestStream` 是函数持有者，不是 trait 对象，这是工具链对 trait 类型限制的妥协。
- `FileMetadata` 直接包装 `core:model.FileEntry`，避免路径、哈希、大小定义漂移。

**章节来源**
- [git.mbt:320-351](file://src/api/spi/git.mbt#L320-L351)
- [git.mbt:301-318](file://src/api/spi/git.mbt#L301-L318)
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [run_control.mbt:90-137](file://src/api/spi/run_control.mbt#L90-L137)

## 性能与边界特性

SPI 层刻意保持轻量，并把资源边界交给 DTO 与契约：

| 关注点 | 设计选择 |
|---|---|
| 内存 | `ManifestStream` 使用有界拉取；`ReadOutput` 受 `byte_limit` 限制 |
| 取消 | 所有 provider 在真正工作前检查 `CancellationToken` |
| 重试 | SPI 不提供 `retry`；重试属于预算与应用层 |
| 时间 | SPI 不读取时钟；`RunEvent.timestamp_ns` 由调用方注入 |
| 随机数 | `ModelRequest::fingerprint`、`EmbeddingBatch::fingerprint`、`InventoryPolicy::policy_hash` 都不含随机数 |
| 日志 | `SpiError::message` 不包含凭据 |
| 流 | `ManifestStream` 用函数字段模拟拉取流，避免 trait 对象不可作为类型的工具链限制 |

这些选择在 M0 与 M1 的任务报告中被明确记录为契约与工具链约束驱动的设计决策。

**章节来源**
- [git.mbt:320-351](file://src/api/spi/git.mbt#L320-L351)
- [model.mbt:251-283](file://src/api/spi/model.mbt#L251-L283)
- [embedding.mbt:109-126](file://src/api/spi/embedding.mbt#L109-L126)
- [run_control.mbt:1-9](file://src/api/spi/run_control.mbt#L1-L9)
- [M0-contract-spi-000\report.md:49-55](file://docs/tasks/M0-contract-spi-000/report.md#L49-L55)
- [M0-contract-spi-000\report.md:73-79](file://docs/tasks/M0-contract-spi-000/report.md#L73-L79)

## 故障排查指南

| 现象 | 可能原因 | 建议处理方式 |
|---|---|---|
| `Cancelled` | 调用前或调用中取消了 `CancellationToken` | 检查上层取消传播逻辑，不要把它伪装成成功响应 |
| `InvalidSource` | URL 为空、URL 含 userinfo、`subdir` 非法 | 检查 `Source::make_git` 或 `Source::make_local` 的输入 |
| `InvalidArgument` | `byte_limit` 为负、`request_id` 为空、temperature 越界 | 检查构造器校验 |
| `PathNotFound` | snapshot 中存在但路径不存在 | 区分“快照未知”和“路径不存在” |
| `SnapshotNotFound` | `SnapshotHandle.snapshot_id` 不在 provider 内 | 检查 `prepare` 返回值是否被复用 |
| `EmptyBatch` | embedding 批次数为 0 | 在调用 `embed` 前校验 `item_count` |
| `DimensionMismatch` | 向量维度与 `values.length()` 不一致 | 检查 `EmbeddingVector::make` 与 fixture |
| `ReplayMiss` / `ReplayConsumed` | 回放键不匹配或重复播放 | 检查 `request_id` 或 `fingerprint` 注册顺序 |
| `ScriptExhausted` | recording 脚本响应耗尽 | 检查脚本长度与调用次数 |
| `Sink(...)` | `ProgressSink.emit` 写入失败 | 不要静默丢弃；让上层中止或上报 |

**章节来源**
- [error.mbt:10-57](file://src/api/spi/error.mbt#L10-L57)
- [git.mbt:33-74](file://src/api/spi/git.mbt#L33-L74)
- [git.mbt:343-351](file://src/api/spi/git.mbt#L343-L351)
- [model.mbt:165-209](file://src/api/spi/model.mbt#L165-L209)
- [embedding.mbt:55-77](file://src/api/spi/embedding.mbt#L55-L77)
- [embedding.mbt:141-161](file://src/api/spi/embedding.mbt#L141-L161)
- [fake_model.mbt:82-106](file://src/api/spi/fake_model.mbt#L82-L106)
- [fake_embedding.mbt:82-111](file://src/api/spi/fake_embedding.mbt#L82-L111)
- [fake_run_control.mbt:160-179](file://src/api/spi/fake_run_control.mbt#L160-L179)

## 结论

`api:spi` 通过四类 trait 和一组强校验 DTO，把 Git、模型、embedding 和运行控制从应用逻辑中解耦。它遵循以下原则：

1. **契约优先**：`.mbti` 生成文件是签名快照，任务报告记录了 v1 到 v2 的版本演进。
2. **失败可见**：取消、空批次、sink 失败、回放 miss 都通过 `Result` 表达，不制造静默成功。
3. **可替换性**：`pub(open)` trait 允许跨包实现，假实现让 L0 测试完全离线。
4. **可扩展性**：新增可选字段保持 minor 兼容；删除、改义或改变安全默认值需要 major。
5. **组合清晰**：`GitAccess`、`ModelProvider`、`EmbeddingProvider` 共享 `CancellationToken`；`ProgressSink` 独立承载事件持久化。

未来扩展应优先增加可选 DTO 字段或可选 provider 输出，而不是把内部运行时细节提升为 SPI。

## 附录：实现自定义 SPI 的参考路径

### 实现自定义 ModelProvider

推荐步骤：

1. 创建新模块，例如 `platform/model_your_provider/provider.mbt`。
2. 定义一个结构体，保存能力、配置和必要状态。
3. 实现 `capabilities`，返回 `ModelCapabilities`。
4. 实现 `complete`，先检查 `cancel.is_cancelled()`，再调用外部模型 API。
5. 把失败映射为 `SpiError`，不要返回空响应。
6. 添加 `pub impl ModelProvider for YourProvider with fn ...`。
7. 在测试中使用 `RecordingModelProvider` 或 `ReplayModelProvider` 验证调用顺序、取消和错误传播。

参考路径：

- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)
- [fake_model.mbt:20-106](file://src/api/spi/fake_model.mbt#L20-L106)
- [fake_model.mbt:112-206](file://src/api/spi/fake_model.mbt#L112-L206)

### 实现自定义 GitAccess

推荐步骤：

1. 创建 `platform/git/accessor.mbt`。
2. 实现 `prepare`，解析 `Source` 和 `InventoryPolicy`，返回 `SnapshotHandle`。
3. 实现 `manifest`，返回 `ManifestStream`，保证空批次表示耗尽。
4. 实现 `read`，严格限制返回字节数。
5. 可选实现 `compare` 和 `churn`，返回 `None` 表示不可用。
6. 把凭据放在配置层，不要放入 `Source.url`。
7. 使用 `FakeGitAccess::default()` 或 `FakeGitAccess::make(...)` 编写 L0 测试。

参考路径：

- [git.mbt:33-74](file://src/api/spi/git.mbt#L33-L74)
- [git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)
- [fake_git.mbt:46-96](file://src/api/spi/fake_git.mbt#L46-L96)
- [fake_git.mbt:117-288](file://src/api/spi/fake_git.mbt#L117-L288)

### 实现自定义 EmbeddingProvider

推荐步骤：

1. 创建 `platform/embedding/provider.mbt`。
2. 实现 `capabilities`，如实声明 `max_batch_size`、`max_dimensions` 和 `supports_normalization`。
3. 实现 `embed`，先检查取消，再校验批次数，最后调用外部 embedding API。
4. 使用 `EmbeddingBatch::make` 和 `EmbeddingResponse::make` 保证维度一致性。
5. 使用 `RecordingEmbeddingProvider` 或 `ReplayEmbeddingProvider` 验证批量行为。

参考路径：

- [embedding.mbt:55-77](file://src/api/spi/embedding.mbt#L55-L77)
- [embedding.mbt:141-161](file://src/api/spi/embedding.mbt#L141-L161)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [fake_embedding.mbt:21-111](file://src/api/spi/fake_embedding.mbt#L21-L111)
- [fake_embedding.mbt:117-216](file://src/api/spi/fake_embedding.mbt#L117-L216)

### 实现自定义 ProgressSink 与 CancellationToken

推荐步骤：

1. 实现 `CancellationToken`，保证 `cancel` 幂等、`on_cancel` 回调只触发一次、`dispose` 幂等。
2. 实现 `ProgressSink`，保证 `emit` 失败返回 `Err(Sink(...))`。
3. 在 CLI 或平台层把 `RunEvent` 写入日志、指标或持久化存储。
4. 使用 `FakeCancellationToken` 和 `RecordingProgressSink` 验证事件顺序和失败传播。

参考路径：

- [run_control.mbt:90-137](file://src/api/spi/run_control.mbt#L90-L137)
- [fake_run_control.mbt:15-103](file://src/api/spi/fake_run_control.mbt#L15-L103)
- [fake_run_control.mbt:109-179](file://src/api/spi/fake_run_control.mbt#L109-L179)

### 版本兼容性策略

- `api:spi@v1` 定义了四类 SPI 边界和全部 DTO。
- `api:spi@v2` 把五个 trait 改为 `pub(open)`，以支持跨包实现，方法集合和语义未变。
- 新增可选字段保持 minor 兼容。
- 删除字段、改变语义或改变安全默认值需要 major。
- `.mbti` 生成文件应与源码同一提交，并由 `moon info` 重生成。

**章节来源**
- [M0-contract-spi-000\report.md:33-47](file://docs/tasks/M0-contract-spi-000/report.md#L33-L47)
- [M0-contract-spi-000\report.md:87-124](file://docs/tasks/M0-contract-spi-000/report.md#L87-L124)
- [M1-contract-spi-002\report.md:1-89](file://docs/tasks/M1-contract-spi-002/report.md#L1-L89)
- [system-architecture.md:327-332](file://docs/system-architecture.md#L327-L332)