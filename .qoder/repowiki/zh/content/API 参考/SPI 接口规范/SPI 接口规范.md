# SPI 接口规范

<cite>
**本文引用的文件**   
- [src/api/spi/model.mbt](file://src/api/spi/model.mbt)
- [src/api/spi/git.mbt](file://src/api/spi/git.mbt)
- [src/api/spi/embedding.mbt](file://src/api/spi/embedding.mbt)
- [src/api/spi/run_control.mbt](file://src/api/spi/run_control.mbt)
- [src/api/spi/error.mbt](file://src/api/spi/error.mbt)
- [src/api/spi/fake_model.mbt](file://src/api/spi/fake_model.mbt)
- [src/api/spi/fake_git.mbt](file://src/api/spi/fake_git.mbt)
- [src/api/spi/fake_embedding.mbt](file://src/api/spi/fake_embedding.mbt)
- [src/api/spi/fake_run_control.mbt](file://src/api/spi/fake_run_control.mbt)
- [src/api/session/assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt)
- [src/cli/commands.mbt](file://src/cli/commands.mbt)
</cite>

## 目录

1. [文档目标与适用范围](#文档目标与适用范围)
2. [SPI 包整体结构](#spi-包整体结构)
3. [错误模型与版本兼容性](#错误模型与版本兼容性)
4. [ModelProvider 接口契约](#modelprovider-接口契约)
5. [GitAccess 接口契约](#gitaccess-接口契约)
6. [EmbeddingProvider 接口契约](#embeddingprovider-接口契约)
7. [RunControl、ProgressSink 与 CancellationToken 契约](#runcontrolprogresssink-与-cancellationtoken-契约)
8. [核心接口关系图](#核心接口关系图)
9. [实现要求与最佳实践](#实现要求与最佳实践)
10. [测试策略与假实现使用指南](#测试策略与假实现使用指南)
11. [常见问题与排错建议](#常见问题与排错建议)
12. [结论](#结论)

## 文档目标与适用范围

本文档定义 MoonWiki 的 SPI（Service Provider Interface）接口规范，重点覆盖以下扩展边界：

- `ModelProvider`：模型补全扩展点。
- `GitAccess`：仓库快照、清单、读取、差异和变更统计扩展点。
- `EmbeddingProvider`：文本嵌入向量扩展点。
- `RunControl`、`ProgressSink`、`CancellationToken`：运行进度、取消与事件上报扩展点。

本文面向三类读者：

- 需要实现自定义提供商的平台开发者。
- 需要在应用层组装、注入和替换这些接口的集成开发者。
- 需要编写 L0 离线测试或回放测试的测试工程师。

所有方法签名、参数约束、返回值类型和异常处理要求均以 `src/api/spi` 中的公开契约为准；平台实现位于 `src/platform/**`，测试替身位于 `src/api/spi/fake_*.mbt`。

## SPI 包整体结构

`src/api/spi` 是纯契约包，不依赖根级 `api`、`app`、`cli`、`platform` 或 `eval`。它只依赖 `core:model@v1` 和必要标准库，因此可以安全地作为跨层扩展边界。

| 文件 | 职责 |
|---|---|
| [model.mbt](file://src/api/spi/model.mbt) | 消息、用量、完成原因、能力声明、`ModelRequest`、`ModelResponse` 与 `ModelProvider` 接口。 |
| [git.mbt](file://src/api/spi/git.mbt) | 数据源、清单策略、快照句柄、文件元数据、流式清单、读取结果与 `GitAccess` 接口。 |
| [embedding.mbt](file://src/api/spi/embedding.mbt) | 嵌入能力、批请求、向量、响应与 `EmbeddingProvider` 接口。 |
| [run_control.mbt](file://src/api/spi/run_control.mbt) | 运行事件、进度接收器、取消注册与取消令牌接口。 |
| [error.mbt](file://src/api/spi/error.mbt) | 统一错误类型 `SpiError` 及其人类可读诊断。 |
| `fake_*.mbt` | 离线测试替身，用于记录、回放、固定快照和可注入失败的测试场景。 |

```mermaid
graph TB
Model["ModelProvider<br/>模型补全"] --> Error["SpiError<br/>统一错误"]
Git["GitAccess<br/>仓库访问"] --> Error
Embedding["EmbeddingProvider<br/>嵌入服务"] --> Error
RunControl["RunControl<br/>运行控制"] --> Error
ProgressSink["ProgressSink<br/>进度接收器"] --> Error
CancellationToken["CancellationToken<br/>取消令牌"] --> Error
Model --> DataModel["core:model<br/>FileEntry / Snapshot"]
Git --> DataModel
```

**图表来源**  
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)
- [git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [run_control.mbt:90-137](file://src/api/spi/run_control.mbt#L90-L137)
- [error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

**本节来源**  
- [model.mbt:1-5](file://src/api/spi/model.mbt#L1-L5)
- [git.mbt:1-6](file://src/api/spi/git.mbt#L1-L6)
- [embedding.mbt:1-5](file://src/api/spi/embedding.mbt#L1-L5)
- [run_control.mbt:1-9](file://src/api/spi/run_control.mbt#L1-L9)

## 错误模型与版本兼容性

### 统一错误类型

所有 SPI 操作的预期失败都通过 `Result[T, SpiError]` 表达。SPI 包不会因取消、回放未命中、越界读取或 sink 写入失败而 panic。

| 错误变体 | 含义 |
|---|---|
| `Cancelled` | 操作被传入的 `CancellationToken` 取消。 |
| `InvalidSource` | `Source` 无效，例如 URL 为空、URL 包含 userinfo、subdir 非法。 |
| `InvalidPolicy` | `InventoryPolicy` 无效，例如负的文件数或字节上限。 |
| `InvalidArgument` | 通用参数非法，例如空 ID、负 byte limit、空消息内容。 |
| `PathNotFound` | 快照中不存在请求路径。 |
| `SnapshotNotFound` | 提供者不认识该快照句柄。 |
| `Provider` | 其他提供者侧失败。 |
| `ReplayMiss` | 回放没有匹配条目。 |
| `ReplayConsumed` | 同一回放条目被重复消费。 |
| `ScriptExhausted` | 录制脚本已耗尽。 |
| `DimensionMismatch` | 嵌入向量维度不一致。 |
| `EmptyBatch` | 嵌入批请求为空。 |
| `Sink` | 进度接收器写入失败。 |

每个错误都提供稳定的人类可读诊断，且不应包含密钥、凭据或敏感网络目标。

### 版本兼容性说明

- SPI 接口以 `api:spi@v2` 形式暴露，并通过 `pub(open)` trait 允许下游 `platform/**` 包实现。
- 接口方法集合和语义在 v2 中被冻结；新增方法应视为破坏性变更，不能在不升级 SPI 版本的前提下直接加入。
- DTO 字段语义同样受契约约束，尤其是 `Source`、`ModelRequest`、`EmbeddingBatch`、`RunEvent` 等关键对象。
- 未知 `RunEventPayload.kind` 必须被消费者忽略，而不是崩溃，从而支持未来扩展。

**本节来源**  
- [error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)
- [git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [run_control.mbt:14-39](file://src/api/spi/run_control.mbt#L14-L39)

## ModelProvider 接口契约

### 设计目标

`ModelProvider` 是模型补全扩展边界。它不暴露重试方法，也不隐藏重试策略；调用方负责预算和重试决策。一次失败的 `complete` 必须返回 `Err`，不能返回静默的空成功响应。

### 核心数据结构

| 名称 | 类型 | 约束 |
|---|---|---|
| `MessageRole` | 枚举 | 支持 `System`、`User`、`Assistant`、`Tool`。 |
| `Message` | 结构体 | `content` 非空；`name` 可选。 |
| `Usage` | 结构体 | `input_tokens`、`output_tokens`、`total_tokens` 均大于等于零。 |
| `FinishReason` | 枚举 | 支持 `Stop`、`Length`、`ContentFilter`、`ToolCalls`、`Other`。 |
| `ModelCapabilities` | 结构体 | 描述最大输入 token、最大输出 token、上下文窗口、是否支持工具与结构化输出。 |
| `ModelRequest` | 结构体 | 包含 request id、模型、可选 revision/schema/language/temperature/max_output_tokens 和消息列表。 |
| `ModelResponse` | 结构体 | 包含文本、完成原因、用量和用量是否估计。 |

### 构造校验要点

- `Message::make` 拒绝空内容。
- `Usage::make` 拒绝负 token 计数。
- `ModelRequest::make` 拒绝空 request id、空 model、空 messages，并校验 temperature 必须在 `[0.0, 2.0]`，`max_output_tokens` 必须大于等于零。
- `ModelResponse::make` 接受文本、完成原因、用量和估计标记，但不得用错误伪造空成功响应。

### 接口方法

| 方法 | 参数 | 返回值 | 行为要求 |
|---|---|---|---|
| `capabilities` | 无 | `ModelCapabilities` | 声明当前提供商或模型的能力。 |
| `complete` | `request : ModelRequest`、`cancel : T where T : CancellationToken` | `Result[ModelResponse, SpiError]` | 执行一次补全；检查取消令牌；失败返回 `Err`；不重试。 |

### 取消与回放指纹

- `complete` 必须检查 `cancel.is_cancelled()`，并在已取消时返回 `Err(Cancelled)`。
- `ModelRequest::fingerprint` 生成确定性规范化指纹，不包含时钟或随机值，用于 Replay 按完整请求匹配。

```mermaid
flowchart TD
Start["调用 complete(request, cancel)"] --> CheckCancel{"取消令牌已取消?"}
CheckCancel --> |是| ReturnCancelled["返回 Err(Cancelled)"]
CheckCancel --> |否| ValidateRequest["校验请求参数"]
ValidateRequest --> Valid{"参数合法?"}
Valid --> |否| ReturnInvalid["返回 InvalidArgument"]
Valid --> |是| CallProvider["调用底层模型 API"]
CallProvider --> Success{"调用成功?"}
Success --> |是| BuildResponse["构建 ModelResponse"]
Success --> |否| ReturnProviderError["返回 Provider 或具体 SpiError"]
BuildResponse --> End["返回 Ok(ModelResponse)"]
ReturnProviderError --> End
ReturnInvalid --> End
ReturnCancelled --> End
```

**图表来源**  
- [model.mbt:166-209](file://src/api/spi/model.mbt#L166-L209)
- [model.mbt:251-283](file://src/api/spi/model.mbt#L251-L283)
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)

**本节来源**  
- [model.mbt:10-64](file://src/api/spi/model.mbt#L10-L64)
- [model.mbt:70-143](file://src/api/spi/model.mbt#L70-L143)
- [model.mbt:149-249](file://src/api/spi/model.mbt#L149-L249)
- [model.mbt:285-357](file://src/api/spi/model.mbt#L285-L357)

## GitAccess 接口契约

### 设计目标

`GitAccess` 是仓库访问扩展边界。实现必须支持有界清单流和受限读取，不得一次性返回无界数组，也不得读取超出 `byte_limit` 的内容。

### Source 数据源

`Source` 表示仓库内容来源，可以是远程 URL 或本地目录，二者只能有一个生效。

| 字段 | 类型 | 约束 |
|---|---|---|
| `url` | `String?` | 远程 URL；禁止 userinfo。 |
| `local_path` | `String?` | 本地目录路径；不能为空。 |
| `branch` | `String?` | 可选分支。 |
| `tag` | `String?` | 可选标签。 |
| `commit` | `String?` | 可选提交。 |
| `subdir` | `String` | 子目录范围；空字符串表示仓库根。 |

`Source::make_git` 会拒绝空 URL、URL authority 中的 userinfo 以及非法 subdir。`Source::make_local` 会拒绝空本地路径和非法 subdir。

### 清单策略

`InventoryPolicy` 控制快照如何被清点：

| 字段 | 类型 | 约束 |
|---|---|---|
| `includes` | `Array[String]` | 包含模式。 |
| `exclude` | `Array[String]` | 排除模式。 |
| `max_files` | `Int32` | 最大文件数，必须大于等于零。 |
| `max_bytes` | `Int32` | 最大字节数，必须大于等于零。 |

`policy_hash` 提供确定性策略标识，但不属于密码学哈希。

### 快照与清单流

| 名称 | 作用 |
|---|---|
| `SnapshotHandle` | 指向已准备快照的不透明句柄。 |
| `FileMetadata` | 包装 `core/model.FileEntry`，避免 path/hash/size 定义漂移。 |
| `ManifestStream` | 有界拉取流，通过 `next_batch(limit)` 分批获取清单。 |
| `ReadOutput` | 读取结果，包含内容、是否截断和字节长度。 |

`ManifestStream::next_batch` 要求 `limit >= 0`；空数组表示流已耗尽。`read` 必须保证返回内容不超过 `byte_limit`。

### 接口方法

| 方法 | 参数 | 返回值 | 行为要求 |
|---|---|---|---|
| `prepare` | `source : Source`、`policy : InventoryPolicy`、`cancel : T where T : CancellationToken` | `Result[SnapshotHandle, SpiError]` | 准备快照；取消发生在准备前或准备中应返回 `Err(Cancelled)`。 |
| `manifest` | `snapshot : SnapshotHandle` | `Result[ManifestStream, SpiError]` | 打开有界清单流。 |
| `read` | `snapshot : SnapshotHandle`、`path : String`、`byte_limit : Int32` | `Result[ReadOutput, SpiError]` | 读取至多 `byte_limit` 字节；未知路径返回 `PathNotFound`；负限制返回 `InvalidArgument`。 |
| `compare` | `previous : SnapshotHandle`、`current : SnapshotHandle` | `Result[ChangeCandidates?, SpiError]` | 可选差异；不支持时返回 `None`。 |
| `churn` | `snapshot : SnapshotHandle`、`window : String` | `Result[ChurnData?, SpiError]` | 可选变更统计；不支持时返回 `None`。 |

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Git as "GitAccess"
participant Stream as "ManifestStream"
participant Storage as "快照存储"
Caller->>Git : prepare(source, policy, cancel)
Git->>Storage : 准备快照
Storage-->>Git : SnapshotHandle
Git-->>Caller : Ok(SnapshotHandle)
Caller->>Git : manifest(snapshot)
Git->>Stream : 创建拉取流
Stream-->>Caller : ManifestStream
loop 直到空批次
Caller->>Stream : next_batch(limit)
Stream-->>Caller : Array[FileMetadata]
end
Caller->>Git : read(snapshot, path, byte_limit)
Git->>Storage : 读取文件
Storage-->>Git : ReadOutput
Git-->>Caller : Ok(ReadOutput)
```

**图表来源**  
- [git.mbt:30-74](file://src/api/spi/git.mbt#L30-L74)
- [git.mbt:200-257](file://src/api/spi/git.mbt#L200-L257)
- [git.mbt:277-382](file://src/api/spi/git.mbt#L277-L382)
- [git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)

**本节来源**  
- [git.mbt:10-125](file://src/api/spi/git.mbt#L10-L125)
- [git.mbt:127-190](file://src/api/spi/git.mbt#L127-L190)
- [git.mbt:196-257](file://src/api/spi/git.mbt#L196-L257)
- [git.mbt:277-382](file://src/api/spi/git.mbt#L277-L382)
- [git.mbt:384-454](file://src/api/spi/git.mbt#L384-L454)

## EmbeddingProvider 接口契约

### 设计目标

`EmbeddingProvider` 是嵌入服务扩展边界。它不提供重试方法，也不隐藏重试策略；空批请求必须返回 `Err(EmptyBatch)`，而不是静默空成功。

### 核心数据结构

| 名称 | 类型 | 约束 |
|---|---|---|
| `EmbeddingCapabilities` | 结构体 | 最大批量大小、最大维度、是否支持归一化。 |
| `EmbeddingItem` | 结构体 | 内容会被 trim；trim 后仍为空则拒绝。 |
| `EmbeddingBatch` | 结构体 | 包含 request id、模型、可选 revision、可选 dimensions 和内容项数组。 |
| `EmbeddingVector` | 结构体 | values 为浮点数组；dimension 可为 None，存在时必须等于 values 长度。 |
| `EmbeddingResponse` | 结构体 | vectors 长度等于请求项数；已知维度必须一致；usage 和 usage_estimated 始终存在。 |

### 构造校验要点

- `EmbeddingItem::make` 拒绝空内容。
- `EmbeddingBatch::make` 拒绝空 request id、空 model，并要求 `dimensions >= 1`。
- `EmbeddingVector::make` 在 dimension 存在时校验其等于 values 长度。
- `EmbeddingResponse::make` 校验所有已知维度一致。
- `embed` 对空批返回 `EmptyBatch`。

### 接口方法

| 方法 | 参数 | 返回值 | 行为要求 |
|---|---|---|---|
| `capabilities` | 无 | `EmbeddingCapabilities` | 声明提供商或模型能力。 |
| `embed` | `batch : EmbeddingBatch`、`cancel : T where T : CancellationToken` | `Result[EmbeddingResponse, SpiError]` | 执行一次批量嵌入；检查取消令牌；空批返回 `EmptyBatch`；失败返回 `Err`。 |

`EmbeddingBatch::fingerprint` 生成确定性规范化指纹，用于 Replay 匹配完整请求。

```mermaid
flowchart TD
Start["调用 embed(batch, cancel)"] --> CheckCancel{"取消令牌已取消?"}
CheckCancel --> |是| ReturnCancelled["返回 Err(Cancelled)"]
CheckCancel --> |否| CheckEmpty{"批是否为空?"}
CheckEmpty --> |是| ReturnEmpty["返回 Err(EmptyBatch)"]
CheckEmpty --> |否| ValidateBatch["校验 batch 参数"]
ValidateBatch --> Valid{"参数合法?"}
Valid --> |否| ReturnInvalid["返回 InvalidArgument"]
Valid --> |是| CallEmbedding["调用嵌入服务"]
CallEmbedding --> Success{"调用成功?"}
Success --> |是| BuildResponse["构建 EmbeddingResponse"]
Success --> |否| ReturnProviderError["返回 Provider 或具体 SpiError"]
BuildResponse --> End["返回 Ok(EmbeddingResponse)"]
ReturnProviderError --> End
ReturnInvalid --> End
ReturnCancelled --> End
ReturnEmpty --> End
```

**图表来源**  
- [embedding.mbt:20-34](file://src/api/spi/embedding.mbt#L20-L34)
- [embedding.mbt:42-77](file://src/api/spi/embedding.mbt#L42-L77)
- [embedding.mbt:132-173](file://src/api/spi/embedding.mbt#L132-L173)
- [embedding.mbt:175-259](file://src/api/spi/embedding.mbt#L175-L259)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)

**本节来源**  
- [embedding.mbt:10-127](file://src/api/spi/embedding.mbt#L10-L127)
- [embedding.mbt:129-267](file://src/api/spi/embedding.mbt#L129-L267)
- [embedding.mbt:269-291](file://src/api/spi/embedding.mbt#L269-L291)

## RunControl、ProgressSink 与 CancellationToken 契约

### 设计目标

`RunControl` 不是单一 trait，而是由 `ProgressSink`、`CancellationToken` 和 `RunEvent` 共同组成的运行控制边界。时间戳必须由调用方注入，SPI 包本身不读取时钟。

### RunEvent 与 RunEventPayload

| 名称 | 类型 | 说明 |
|---|---|---|
| `RunEventPayload` | 枚举 | 支持 `Text`、`Stage`、`Usage`、`Metric`、`Error`。 |
| `RunEvent` | 结构体 | 包含稳定 `kind`、`run_id`、单调 `sequence`、payload 和可选 `timestamp_ns`。 |

`RunEvent::make` 拒绝空 kind、空 run_id 和负 sequence。

### ProgressSink

`ProgressSink::emit` 返回 `Result[Unit, SpiError]`。关键事件写入失败必须向调用方暴露，不能被静默丢弃。CLI 的 JSON 输出就是基于这一契约实现的同步写入，以保证用量、预算和终端事件不被丢失。

### CancellationToken

`CancellationToken` 提供三个方法：

| 方法 | 返回值 | 行为要求 |
|---|---|---|
| `is_cancelled` | `Bool` | 查询当前取消状态。 |
| `on_cancel` | `CancelRegistration` | 注册回调；返回可注销句柄。 |
| `cancel` | `Unit` | 触发取消；幂等，不重复触发回调。 |

`CancelRegistration::dispose` 也是幂等的，第二次调用应为 no-op。

```mermaid
classDiagram
class ProgressSink {
+emit(event) Result[Unit, SpiError]
}
class CancellationToken {
+is_cancelled() Bool
+on_cancel(callback) CancelRegistration
+cancel() Unit
}
class CancelRegistration {
+dispose() Unit
}
class RunEvent {
+kind() String
+run_id() String
+sequence() Int32
+payload() RunEventPayload
+timestamp_ns() Int64?
}
class RecordingProgressSink {
+emit(event) Result[Unit, SpiError]
}
class FakeCancellationToken {
+is_cancelled() Bool
+on_cancel(callback) CancelRegistration
+cancel() Unit
}
ProgressSink <|.. RecordingProgressSink
CancellationToken <|.. FakeCancellationToken
ProgressSink --> RunEvent : "发送"
CancellationToken --> CancelRegistration : "返回"
```

**图表来源**  
- [run_control.mbt:14-84](file://src/api/spi/run_control.mbt#L14-L84)
- [run_control.mbt:90-137](file://src/api/spi/run_control.mbt#L90-L137)
- [fake_run_control.mbt:15-103](file://src/api/spi/fake_run_control.mbt#L15-L103)
- [fake_run_control.mbt:105-179](file://src/api/spi/fake_run_control.mbt#L105-L179)

**本节来源**  
- [run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)
- [cli/commands.mbt:913-936](file://src/cli/commands.mbt#L913-L936)

## 核心接口关系图

下图展示 SPI 接口与其主要依赖、实现者和测试替身的关系。

```mermaid
graph TB
subgraph "SPI 契约"
ModelProvider["ModelProvider"]
GitAccess["GitAccess"]
EmbeddingProvider["EmbeddingProvider"]
ProgressSink["ProgressSink"]
CancellationToken["CancellationToken"]
SpiError["SpiError"]
end
subgraph "平台实现"
OpenAi["OpenAI 适配器"]
Anthropic["Anthropic 适配器"]
Gemini["Gemini 适配器"]
Ollama["Ollama 适配器"]
Azure["Azure 适配器"]
GitPlatform["Git 平台实现"]
end
subgraph "测试替身"
RecordingModel["RecordingModelProvider"]
ReplayModel["ReplayModelProvider"]
FakeGit["FakeGitAccess"]
RecordingEmbedding["RecordingEmbeddingProvider"]
ReplayEmbedding["ReplayEmbeddingProvider"]
FakeToken["FakeCancellationToken"]
RecordingSink["RecordingProgressSink"]
end
ModelProvider --> SpiError
GitAccess --> SpiError
EmbeddingProvider --> SpiError
ProgressSink --> SpiError
CancellationToken --> SpiError
OpenAi --> ModelProvider
Anthropic --> ModelProvider
Gemini --> ModelProvider
Ollama --> ModelProvider
Azure --> ModelProvider
GitPlatform --> GitAccess
RecordingModel --> ModelProvider
ReplayModel --> ModelProvider
FakeGit --> GitAccess
RecordingEmbedding --> EmbeddingProvider
ReplayEmbedding --> EmbeddingProvider
FakeToken --> CancellationToken
RecordingSink --> ProgressSink
```

**图表来源**  
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)
- [git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [run_control.mbt:90-137](file://src/api/spi/run_control.mbt#L90-L137)
- [fake_model.mbt:20-106](file://src/api/spi/fake_model.mbt#L20-L106)
- [fake_git.mbt:46-288](file://src/api/spi/fake_git.mbt#L46-L288)
- [fake_embedding.mbt:21-111](file://src/api/spi/fake_embedding.mbt#L21-L111)
- [fake_run_control.mbt:15-179](file://src/api/spi/fake_run_control.mbt#L15-L179)
- [session/assembly_trusted.mbt:219-241](file://src/api/session/assembly_trusted.mbt#L219-L241)

## 实现要求与最佳实践

### 通用实现要求

1. **不要重试**：`ModelProvider`、`EmbeddingProvider` 和 `GitAccess` 都不应内置重试逻辑。重试应由调用方根据预算、错误类型和取消状态决定。
2. **显式错误**：所有预期外部失败必须返回 `Result[T, SpiError]`，不得使用 panic 或静默降级。
3. **尊重取消令牌**：`complete`、`embed`、`prepare` 等方法应在进入耗时工作前检查 `is_cancelled()`，并在取消时返回 `Err(Cancelled)`。
4. **不读取时钟**：`RunEvent.timestamp_ns` 必须由调用方注入；SPI 包不生成时间戳。
5. **不泄露凭据**：DTO 中不得包含 API Key、Token、代理密码或仓库驱动的网络目标。
6. **保持向后兼容**：新增公共字段或方法前应评估 v2 契约影响；未知事件 kind 必须被消费者忽略。

### ModelProvider 实现建议

- 将 `ModelCapabilities` 与实际支持的模型、部署或网关能力对齐。
- 将 `ModelRequest.fingerprint` 用于离线录制与回放匹配。
- 如果底层 HTTP 调用失败，应映射为 `SpiError::Provider` 或其他更具体的错误，而不是返回空文本。
- 若需要多提供商调度，可在上层使用枚举分发，而不是把具体提供商类型暴露到 SPI 表面。

### GitAccess 实现建议

- `prepare` 应尽早检查取消令牌，避免长时间准备过程无法中断。
- `manifest` 必须返回有界流，不能一次性加载整个仓库。
- `read` 必须严格遵循 `byte_limit`，超长内容应设置 `truncated = true`。
- `compare` 和 `churn` 是可选能力；不支持时应返回 `None`，而不是抛错。
- `Source` 的 URL 必须拒绝 userinfo，凭据应通过可信配置注入。

### EmbeddingProvider 实现建议

- 空批请求必须返回 `EmptyBatch`。
- 向量维度未知时使用 `None`，不得编造 0 维。
- 响应中所有已知维度必须一致。
- `EmbeddingBatch.fingerprint` 可用于批量请求的回放匹配。

### RunControl 实现建议

- `ProgressSink.emit` 失败必须向上返回 `Err(Sink(...))`，以便调用方中止流程。
- `CancellationToken.cancel` 必须幂等。
- `CancelRegistration.dispose` 必须幂等。
- CLI 的 JSON 输出应同步写入，确保关键事件不被异步缓冲丢弃。

**本节来源**  
- [model.mbt:339-357](file://src/api/spi/model.mbt#L339-L357)
- [git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)
- [error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 测试策略与假实现使用指南

### 测试分层策略

| 层级 | 目标 | 推荐替身 |
|---|---|---|
| L0 离线测试 | 验证契约、参数校验、错误路径和取消传播 | `RecordingModelProvider`、`ReplayModelProvider`、`FakeGitAccess`、`RecordingEmbeddingProvider`、`ReplayEmbeddingProvider`、`FakeCancellationToken`、`RecordingProgressSink` |
| 平台集成测试 | 验证真实 Git、HTTP、命令执行和网络行为 | 平台自有测试夹具与真实环境 |
| 端到端测试 | 验证 CLI、Session、JSON 输出和退出码 | CLI 控制器与真实或半真实 provider |

### ModelProvider 测试策略

- 使用 `RecordingModelProvider` 验证请求顺序、记录数量和脚本耗尽错误。
- 使用 `ReplayModelProvider` 验证按 `request_id` 或 `fingerprint` 匹配，以及 `ReplayMiss`、`ReplayConsumed`。
- 验证取消令牌在真正调用底层 API 前即可返回 `Cancelled`。

### GitAccess 测试策略

- 使用 `FakeGitAccess::default` 快速覆盖 README、源码和文档三种文件。
- 使用 `FakeGitAccess::make` 自定义文件集、compare 和 churn 输出。
- 验证 `byte_limit` 截断、未知路径、未知快照句柄和流式清单耗尽。
- 验证 `prepare` 在取消时返回 `Cancelled`。

### EmbeddingProvider 测试策略

- 使用 `RecordingEmbeddingProvider` 验证批记录、脚本耗尽和空批错误。
- 使用 `ReplayEmbeddingProvider` 验证按 `request_id` 或 `fingerprint` 回放。
- 验证向量维度一致性由 DTO 构造器保证。

### RunControl 测试策略

- 使用 `FakeCancellationToken` 验证取消幂等、回调注册与注销。
- 使用 `RecordingProgressSink` 验证事件顺序、事件数量、索引访问和注入失败。
- 验证 sink 失败最终表现为 `Err(Sink(...))`，而不是静默丢弃。

```mermaid
flowchart TD
TestStart["开始测试"] --> ChooseProvider{"选择测试替身"}
ChooseProvider --> |模型| UseModelFake["Recording 或 Replay 模型"]
ChooseProvider --> |Git| UseGitFake["FakeGitAccess"]
ChooseProvider --> |嵌入| UseEmbeddingFake["Recording 或 Replay 嵌入"]
ChooseProvider --> |运行控制| UseRunControlFake["FakeCancellationToken 与 RecordingProgressSink"]
UseModelFake --> AssertContract["断言契约、错误与取消"]
UseGitFake --> AssertContract
UseEmbeddingFake --> AssertContract
UseRunControlFake --> AssertContract
AssertContract --> TestEnd["测试结束"]
```

**图表来源**  
- [fake_model.mbt:20-106](file://src/api/spi/fake_model.mbt#L20-L106)
- [fake_model.mbt:112-205](file://src/api/spi/fake_model.mbt#L112-L205)
- [fake_git.mbt:46-288](file://src/api/spi/fake_git.mbt#L46-L288)
- [fake_embedding.mbt:21-111](file://src/api/spi/fake_embedding.mbt#L21-L111)
- [fake_embedding.mbt:117-215](file://src/api/spi/fake_embedding.mbt#L117-L215)
- [fake_run_control.mbt:15-179](file://src/api/spi/fake_run_control.mbt#L15-L179)

**本节来源**  
- [fake_model.mbt:1-206](file://src/api/spi/fake_model.mbt#L1-L206)
- [fake_git.mbt:1-390](file://src/api/spi/fake_git.mbt#L1-L390)
- [fake_embedding.mbt:1-216](file://src/api/spi/fake_embedding.mbt#L1-L216)
- [fake_run_control.mbt:1-179](file://src/api/spi/fake_run_control.mbt#L1-L179)

## 常见问题与排错建议

| 问题 | 可能原因 | 解决方式 |
|---|---|---|
| `complete` 返回空成功响应 | 实现把网络错误降级为空文本 | 改为返回 `Err(SpiError)`，让调用方决定是否重试。 |
| `embed` 静默返回空向量 | 空批请求未显式报错 | 返回 `Err(EmptyBatch)`。 |
| `read` 返回超过限制的内容 | 未严格执行 `byte_limit` | 截断内容并设置 `truncated = true`。 |
| `manifest` 一次性返回全部文件 | 使用了无界数组而非流 | 改用 `ManifestStream::make` 和 `next_batch`。 |
| 取消后仍继续调用底层 API | 未在 `complete`、`embed`、`prepare` 中检查取消令牌 | 在进入耗时工作前调用 `is_cancelled()`。 |
| 回放重复消费 | 未标记已消费条目 | 首次匹配成功后标记 `consumed`，再次访问返回 `ReplayConsumed`。 |
| 事件写入失败被忽略 | sink 写入未返回错误 | 让 `emit` 返回 `Err(Sink(...))`，调用方据此中止。 |
| 时间戳出现在 SPI 内部 | SPI 包自行读取了时钟 | 时间戳必须由调用方注入。 |
| URL 携带用户名密码 | `Source` 构造未校验 userinfo | 使用 `Source::make_git`，它会拒绝 userinfo。 |
| 嵌入向量维度不一致 | 构造 `EmbeddingVector` 或 `EmbeddingResponse` 时维度不匹配 | 让 `EmbeddingVector::make` 和 `EmbeddingResponse::make` 校验维度。 |

**本节来源**  
- [model.mbt:166-209](file://src/api/spi/model.mbt#L166-L209)
- [git.mbt:30-74](file://src/api/spi/git.mbt#L30-L74)
- [git.mbt:340-351](file://src/api/spi/git.mbt#L340-L351)
- [embedding.mbt:55-77](file://src/api/spi/embedding.mbt#L55-L77)
- [embedding.mbt:141-161](file://src/api/spi/embedding.mbt#L141-L161)
- [run_control.mbt:41-59](file://src/api/spi/run_control.mbt#L41-L59)
- [error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 结论

SPI 接口规范的核心目标是把模型、Git、嵌入和运行控制的可替换部分从业务逻辑中剥离出来，形成稳定、可测试、可扩展的扩展边界。

关键原则包括：

- 所有外部失败使用 `Result[T, SpiError]` 表达。
- 模型和嵌入接口不提供重试方法。
- Git 接口强制有界清单流和字节限制。
- 运行控制接口强调幂等取消、可注销回调和不可丢弃的关键事件。
- 测试替身提供离线、确定性和可注入失败的测试基础。

实现者应优先遵守契约校验、取消传播和错误可见性；调用方应负责重试、预算、超时和高层编排。这样既能保证不同平台提供商之间的可替换性，也能保证系统在失败场景下具备明确、可观测的行为。