# API 参考

<cite>
**本文引用的文件**   
- [README.md](file://README.md)
- [lib.mbt](file://src/api/session/lib.mbt)
- [session.mbt](file://src/api/session/session.mbt)
- [facade.mbt](file://src/api/session/facade.mbt)
- [run_control.mbt](file://src/api/session/run_control.mbt)
- [assembly.mbt](file://src/api/session/assembly.mbt)
- [error.mbt](file://src/api/session/error.mbt)
- [git.mbt](file://src/api/spi/git.mbt)
- [model.mbt](file://src/api/spi/model.mbt)
- [embedding.mbt](file://src/api/spi/embedding.mbt)
- [run_control_spi.mbt](file://src/api/spi/run_control.mbt)
- [spi_error.mbt](file://src/api/spi/error.mbt)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与扩展性考虑](#性能与扩展性考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：接口版本与兼容性](#附录接口版本与兼容性)

## 简介
本参考文档聚焦 MoonWiki 的公共编程接口，覆盖以下范围：
- Session API 的所有公共方法、参数、返回值与错误处理。
- SPI 接口契约：GitAccess、ModelProvider、EmbeddingProvider、RunControl（ProgressSink / CancellationToken）。
- 接口版本、兼容性与扩展开发最佳实践。
- 集成示例路径与常见问题解决方案。

MoonWiki 将 Git 仓库转换为可评审、可增量更新的 Markdown Wiki，并通过 `api:session` 暴露稳定的 Session 门面与 `api:spi` 冻结的 SPI 边界；平台适配器位于 `platform/**`，仅实现 SPI，不反向依赖应用层。

**章节来源**
- [README.md:23-52](file://README.md#L23-L52)

## 项目结构
`api` 包是唯一的默认组装根与公共 SPI 边界：
- `api/session`：Session 门面、生命周期、可信组装、事务化发布与恢复入口。
- `api/spi`：冻结的 SPI 契约与离线假实现（Recording/Replay），供 platform 适配器实现。

```mermaid
graph TB
subgraph "API 层"
S["Session 门面<br/>generate/update/validate/search/rebuild_index"]
RC["RunControl<br/>per-run 进度与取消"]
E["SessionError<br/>Closed/UseCase/InvalidInput"]
end
subgraph "SPI 契约"
GA["GitAccess<br/>prepare/manifest/read/compare/churn"]
MP["ModelProvider<br/>capabilities/complete"]
EP["EmbeddingProvider<br/>capabilities/embed"]
PS["ProgressSink<br/>emit(RunEvent)"]
CT["CancellationToken<br/>is_cancelled/on_cancel/cancel"]
end
subgraph "平台适配"
PG["platform:git"]
PM["platform:model_*"]
PE["platform:embedding"]
end
S --> RC
S --> E
S --> GA
S --> MP
S --> EP
RC --> PS
RC --> CT
PG --> GA
PM --> MP
PE --> EP
```

**图表来源**
- [lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [git.mbt:410-455](file://src/api/spi/git.mbt#L410-L455)
- [model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [embedding.mbt:269-292](file://src/api/spi/embedding.mbt#L269-L292)
- [run_control_spi.mbt:86-138](file://src/api/spi/run_control.mbt#L86-L138)

**章节来源**
- [README.md:23-52](file://README.md#L23-L52)
- [lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)

## 核心组件
- Session：持有配置与三个注入提供者（Git/Model/Embedding），提供冷启动生成、增量更新、校验、检索与索引重建等同步门面。
- RunControl：每次运行携带 ProgressSink 与 CancellationToken，支持观察进度与取消单次运行而不销毁 Session。
- SPI：GitAccess、ModelProvider、EmbeddingProvider、ProgressSink、CancellationToken 构成扩展边界。
- 错误体系：SessionError 面向 CLI 映射；SpiError 统一表达 SPI 侧所有预期失败。

**章节来源**
- [session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [error.mbt:1-37](file://src/api/session/error.mbt#L1-L37)
- [spi_error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 架构总览
Session 门面复用已注入的提供者，为每次调用创建独立的取消令牌，并将调用方的取消信号桥接到运行期；关闭 Session 会取消进行中的运行。所有外部失败通过 Result 显式返回，禁止静默成功或 panic。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Facade as "Session 门面"
participant UseCases as "app : usecases"
participant Providers as "Git/Model/Embedding"
participant Sink as "ProgressSink"
Caller->>Facade : generate/update/validate/search/rebuild_index(options, RunControl)
Facade->>Facade : 检查 Session 是否关闭
Facade->>Facade : 检查 RunControl.cancel 是否已取消
Facade->>Facade : 创建 per-run 取消令牌并注册回调
Facade->>UseCases : 构造 Services 并执行业务用例
UseCases->>Providers : 调用具体提供者
Providers-->>UseCases : Result[数据|SpiError]
UseCases-->>Facade : Result[报告|UseCaseError]
Facade-->>Caller : Result[报告|SessionError]
Note over Facade,Sink : 关键事件写入失败应向上抛出，避免静默丢弃
```

**图表来源**
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [run_control_spi.mbt:86-138](file://src/api/spi/run_control.mbt#L86-L138)

## 详细组件分析

### Session 门面 API
Session 提供以下公共同步方法（签名以类型与约束为准）：
- Session::generate(options, rc) -> Result[GenerateReport, SessionError]
- Session::update(options, rc) -> Result[UpdateReport, SessionError]
- Session::validate(options, rc) -> Result[ValidateReport, SessionError]
- Session::search(options, rc) -> Result[SearchReport, SessionError]
- Session::rebuild_index(options, rc) -> Result[IndexReport, SessionError]
- Session::update_incremental(options, rc) -> Result[IncrementalUpdateReport, SessionError]

通用行为：
- 若 Session 已关闭，立即返回 Err(Closed)。
- 若 RunControl.cancel 已取消，返回 Err(UseCase(Cancelled))。
- 为每次调用创建 per-run 取消令牌，并将调用方取消桥接进来。
- 使用已注入的 Git/Model/Embedding 提供者执行用例，最终将 UseCaseError 包装为 SessionError::UseCase。

参数与返回值要点：
- options 来自 app:usecases@v1 DTO（如 GenerateOptions、UpdateOptions 等）。
- rc 为 RunControl[P, C]，P 需实现 ProgressSink，C 需实现 CancellationToken。
- 返回值均为 Result[Report, SessionError]，其中 Report 由 usecases 定义。

错误处理：
- SessionError 包含 Closed、UseCase、InvalidInput 三类，CLI 通过 kind 映射退出码。
- 内部失败一律通过 Result 返回，不会 panic。

```mermaid
flowchart TD
Start(["进入 Session::Xxx"]) --> CheckClosed{"Session 已关闭?"}
CheckClosed --> |是| ReturnClosed["返回 Err(Closed)"]
CheckClosed --> |否| CheckCancel{"RunControl.cancel 已取消?"}
CheckCancel --> |是| ReturnCancelled["返回 Err(UseCase(Cancelled))"]
CheckCancel --> |否| CreateToken["创建 per-run 取消令牌"]
CreateToken --> Bridge["注册调用方取消到运行令牌"]
Bridge --> BuildServices["构造 Services(含进度 sink)"]
BuildServices --> RunUseCase["执行业务用例"]
RunUseCase --> WrapErr{"用例返回错误?"}
WrapErr --> |是| WrapUseCase["包装为 SessionError::UseCase"]
WrapErr --> |否| Ok["返回报告"]
WrapUseCase --> End(["结束"])
Ok --> End
ReturnClosed --> End
ReturnCancelled --> End
```

**图表来源**
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [error.mbt:1-37](file://src/api/session/error.mbt#L1-L37)

**章节来源**
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [error.mbt:1-37](file://src/api/session/error.mbt#L1-L37)

### Session 生命周期与装配
- SessionConfig：保存模型名、provider、语言，以及可选的 base_url 与 token_env（仅变量名，非凭据值）。
- Session::open(config, git, model, embedding)：无全局状态、无网络；闭标志与运行令牌保存在数组单元中，保证 by-value self 传递后仍有效。
- Session::with_sleeper(sleeper)：注入重试退避睡眠器；默认 no-op，真实装配时替换为阻塞睡眠。
- Session::close()：幂等关闭，取消进行中的运行；再次 close 无副作用。
- Session::config()：读取装配时的配置。
- DefaultSession：默认装配为 platform:git + spi Recording fakes，dry_run 与零模型操作无需网络。

```mermaid
classDiagram
class Session {
- config : SessionConfig
- git : G
- model : M
- embedding : E
- closed : Array[Bool]
- run_token : Array[FakeCancellationToken?]
- sleeper : Array[(Int64)->Unit]
+ open(config, git, model, embedding) Session
+ with_sleeper(sleeper) Session
+ is_closed() Bool
+ close() Unit
+ config() SessionConfig
}
class SessionConfig {
+ model_name : String
+ provider : String
+ language : String
+ base_url : String?
+ token_env : String?
+ make(model_name, provider, language) SessionConfig
+ with_network(base_url, token_env) SessionConfig
}
class DefaultSession {
}
Session --> SessionConfig : "持有"
DefaultSession --|> Session : "特化类型"
```

**图表来源**
- [session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [assembly.mbt:1-86](file://src/api/session/assembly.mbt#L1-L86)

**章节来源**
- [session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [assembly.mbt:1-86](file://src/api/session/assembly.mbt#L1-L86)

### SPI：GitAccess
职责与契约：
- Source：远程 url 或本地 local_path，带 branch/tag/commit/subdir；url 拒绝 userinfo，subdir 经 RepoPath 校验。
- InventoryPolicy：include/exclude glob 与 max_files/max_bytes 上限，策略哈希用于快照指纹。
- SnapshotHandle：准备后的快照句柄。
- FileMetadata：包装 core/model.FileEntry，path/hash/size 单一来源。
- ManifestStream：有界拉取流，next_batch(limit) 返回至多 limit 条；空数组表示耗尽。
- ReadOutput：最多 byte_limit 字节及 truncated 标记。
- ChangeCandidates / ChurnData：可选的 compare/churn 输出。

方法：
- prepare(source, policy, cancel) -> Result[SnapshotHandle, SpiError]
- manifest(snapshot) -> Result[ManifestStream, SpiError]
- read(snapshot, path, byte_limit) -> Result[ReadOutput, SpiError]
- compare(previous, current) -> Result[ChangeCandidates?, SpiError]
- churn(snapshot, window) -> Result[ChurnData?, SpiError]

约束：
- 不得重试、不得读时钟、不得自行访问配置。
- manifest 必须是有界批次或自定义 pull stream，read 必须遵守 byte_limit。

```mermaid
classDiagram
class GitAccess {
<<trait>>
+prepare(source, policy, cancel) Result[SnapshotHandle, SpiError]
+manifest(snapshot) Result[ManifestStream, SpiError]
+read(snapshot, path, byte_limit) Result[ReadOutput, SpiError]
+compare(previous, current) Result[ChangeCandidates?, SpiError]
+churn(snapshot, window) Result[ChurnData?, SpiError]
}
class Source {
+make_git(url, branch, tag, commit, subdir) Result[Source, SpiError]
+make_local(local_path, subdir) Result[Source, SpiError]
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
+make(includes, exclude, max_files, max_bytes) Result[InventoryPolicy, SpiError]
+includes() ArrayView[String]
+exclude() ArrayView[String]
+max_files() Int32
+max_bytes() Int32
+policy_hash() String
}
class SnapshotHandle {
+make(snapshot_id) Result[SnapshotHandle, SpiError]
+snapshot_id() String
}
class FileMetadata {
+from_entry(entry) FileMetadata
+entry() FileEntry
}
class ManifestStream {
+make(next_fn) ManifestStream
+next_batch(limit) Result[Array[FileMetadata], SpiError]
}
class ReadOutput {
+make(content, truncated) ReadOutput
+content() ArrayView[Byte]
+truncated() Bool
+byte_length() Int32
}
GitAccess --> Source : "使用"
GitAccess --> InventoryPolicy : "使用"
GitAccess --> SnapshotHandle : "返回/接受"
GitAccess --> FileMetadata : "流式返回"
GitAccess --> ManifestStream : "返回"
GitAccess --> ReadOutput : "返回"
```

**图表来源**
- [git.mbt:1-455](file://src/api/spi/git.mbt#L1-L455)

**章节来源**
- [git.mbt:1-455](file://src/api/spi/git.mbt#L1-L455)

### SPI：ModelProvider
DTO：
- MessageRole / Message：消息角色与内容，name 可选；content 非空。
- Usage：input/output/total tokens，均 >= 0。
- FinishReason：Stop/Length/ContentFilter/ToolCalls/Other。
- ModelCapabilities：max_input_tokens、max_output_tokens、context_window、supports_tools、supports_structured_output。
- ModelRequest：request_id、model、revision、schema、language、temperature、max_output_tokens、messages；fingerprint 用于 Replay 匹配。
- ModelResponse：text、finish_reason、usage、usage_estimated；即使 Length 也必须有响应，不能伪造空成功。

方法：
- capabilities() -> ModelCapabilities
- complete(request, cancel) -> Result[ModelResponse, SpiError]

约束：
- 不提供 retry 方法，也不隐藏重试策略；失败即 Err，由上层预算决定重试。
- complete 检查取消令牌，取消时返回 Err(Cancelled)，不返回伪造响应。

```mermaid
classDiagram
class ModelProvider {
<<trait>>
+capabilities() ModelCapabilities
+complete(request, cancel) Result[ModelResponse, SpiError]
}
class ModelRequest {
+make(...) Result[ModelRequest, SpiError]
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
+make(text, finish_reason, usage, usage_estimated) ModelResponse
+text() String
+finish_reason() FinishReason
+usage() Usage
+usage_estimated() Bool
}
ModelProvider --> ModelRequest : "接收"
ModelProvider --> ModelResponse : "返回"
```

**图表来源**
- [model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)

**章节来源**
- [model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)

### SPI：EmbeddingProvider
DTO：
- EmbeddingCapabilities：max_batch_size、max_dimensions、supports_normalization。
- EmbeddingItem：content 经过 trim 且非空。
- EmbeddingBatch：request_id、model、revision、dimensions（>=1 或 None）、items；fingerprint 用于 Replay。
- EmbeddingVector：values 与 dimension（None 表示未知，绝不伪造 0）；维度不一致时报错。
- EmbeddingResponse：request_id、model、vectors、usage、usage_estimated；已知维度必须一致。

方法：
- capabilities() -> EmbeddingCapabilities
- embed(batch, cancel) -> Result[EmbeddingResponse, SpiError]

约束：
- 不提供 retry；embed 检查取消令牌，取消时返回 Err(Cancelled)；空批返回 EmptyBatch。

```mermaid
classDiagram
class EmbeddingProvider {
<<trait>>
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result[EmbeddingResponse, SpiError]
}
class EmbeddingBatch {
+make(...) Result[EmbeddingBatch, SpiError]
+request_id() String
+model() String
+revision() String?
+dimensions() Int32?
+items() ArrayView[EmbeddingItem]
+item_count() Int32
+fingerprint() String
}
class EmbeddingResponse {
+make(...) Result[EmbeddingResponse, SpiError]
+request_id() String
+model() String
+vectors() ArrayView[EmbeddingVector]
+usage() Usage
+usage_estimated() Bool
}
EmbeddingProvider --> EmbeddingBatch : "接收"
EmbeddingProvider --> EmbeddingResponse : "返回"
```

**图表来源**
- [embedding.mbt:1-292](file://src/api/spi/embedding.mbt#L1-L292)

**章节来源**
- [embedding.mbt:1-292](file://src/api/spi/embedding.mbt#L1-L292)

### SPI：RunControl（ProgressSink / CancellationToken）
- RunEventPayload：Text/Stage/Usage/Metric/Error。
- RunEvent：kind、run_id、sequence、payload、timestamp_ns（由调用方注入）。
- ProgressSink.emit(event) -> Result[Unit, SpiError]：关键事件写入失败必须向上传播。
- CancellationToken：is_cancelled()、on_cancel(callback) -> CancelRegistration、cancel()；幂等取消与一次性回调。

```mermaid
classDiagram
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
class RunEvent {
+make(kind, run_id, sequence, payload, timestamp_ns) Result[RunEvent, SpiError]
+kind() String
+run_id() String
+sequence() Int32
+payload() RunEventPayload
+timestamp_ns() Int64?
}
ProgressSink --> RunEvent : "发送"
CancellationToken --> CancelRegistration : "返回"
```

**图表来源**
- [run_control_spi.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)

**章节来源**
- [run_control_spi.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)

### 错误体系与 CLI 映射
- SessionError：Closed(String)、UseCase(@usecases.UseCaseError)、InvalidInput(String)。
- SessionError::message()：人类可读诊断，不含秘密。
- SessionError::kind()：稳定机器可读标签，供 cli 映射退出码。

SpiError：统一表达 SPI 侧所有预期失败，包括 Cancelled、InvalidSource、InvalidPolicy、InvalidArgument、PathNotFound、SnapshotNotFound、Provider、ReplayMiss、ReplayConsumed、ScriptExhausted、DimensionMismatch、EmptyBatch、Sink。

**章节来源**
- [error.mbt:1-37](file://src/api/session/error.mbt#L1-L37)
- [spi_error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 依赖关系分析
- api/session 依赖 app:usecases@v1 的 DTO 与错误类型，但不直接 import app 业务逻辑（通过 reexport 暴露必要 DTO）。
- api/spi 只依赖 core/model 与标准库，禁止 import api/app/cli/platform/eval。
- platform/** 仅实现 SPI，不反向依赖 app/cli。

```mermaid
graph LR
Core["core/*"] --> SPI["api:spi"]
SPI --> Session["api:session"]
Session --> Usecases["app:usecases@v1"]
Platform["platform/*"] --> SPI
CLI["cli/*"] --> Session
```

**图表来源**
- [README.md:23-52](file://README.md#L23-L52)
- [lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)

**章节来源**
- [README.md:23-52](file://README.md#L23-L52)
- [lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)

## 性能与扩展性考虑
- 取消传播：每调用创建 per-run 取消令牌，并在 Session::close 时取消进行中的运行，避免资源泄漏。
- 进度回传：ProgressSink.emit 返回 Result，关键事件失败立即上抛，避免静默丢弃用量/预算/终端事件。
- 有界 I/O：GitAccess.manifest 采用有界批次或自定义 pull stream；read 严格遵循 byte_limit。
- 预算与重试：ModelProvider/EmbeddingProvider 不提供 retry；调用方（runner/budget）负责预算与重试策略。
- 默认装配：DefaultSession 使用 Recording fakes，dry_run 与零模型操作无需网络，便于快速验证与测试。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南
常见错误与定位：
- SessionError::Closed：在已关闭 Session 上发起操作；确保在 close 前完成所有调用或在 finally 中正确释放。
- SessionError::UseCase：底层用例失败；查看 UseCaseError 的 kind/message 定位具体阶段。
- SessionError::InvalidInput：装配边界输入校验失败（路径安全、空值等）；检查 Source 与 subdir 合法性。
- SpiError::Cancelled：取消令牌触发；检查调用方取消逻辑与 on_cancel 注册。
- SpiError::InvalidSource/InvalidPolicy/InvalidArgument：构造 DTO 时参数非法；核对 URL userinfo、subdir、limit 等。
- SpiError::PathNotFound/SnapshotNotFound：快照或路径不存在；确认 prepare 成功且 snapshot_id 有效。
- SpiError::ReplayMiss/ReplayConsumed/ScriptExhausted：Recording/Replay 脚本未命中或重复消费；核对 request_id 或规范化指纹。
- SpiError::DimensionMismatch：Embedding 向量维度不一致；确保 providers 返回一致维度或留空。
- SpiError::EmptyBatch：Embedding 批为空；确保 items 非空。
- SpiError::Sink：进度写入失败；检查 ProgressSink 实现与持久化通道。

**章节来源**
- [error.mbt:1-37](file://src/api/session/error.mbt#L1-L37)
- [spi_error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 结论
- Session API 提供清晰、幂等、可取消的同步门面，适合命令行与库调用。
- SPI 契约冻结了 Git/Model/Embedding/RunControl 的扩展边界，平台适配器只需实现这些 trait。
- 错误体系稳定且可诊断，便于 CLI 映射退出码与上层重试/预算决策。
- 扩展开发应遵循“无隐式重试、有界 I/O、显式错误、幂等取消”的原则，并通过 Recording/Replay 假实现进行离线验证。

[本节为总结，不直接分析具体文件]

## 附录：接口版本与兼容性
- api:session@v2：Session 门面新增 update_incremental 等方法；generate/update/validate/search 保持 v1 语义不变。
- api:spi@v2：ModelProvider、EmbeddingProvider、GitAccess、ProgressSink、CancellationToken 的方法集与语义保持不变；trait 声明为 pub(open) 以便 platform/** 实现。
- 向前兼容：RunEvent 的 unknown kind/payload 会被消费者忽略；DTO 构造器对非法输入返回明确错误而非 panic。
- 版本迁移建议：
  - 升级 Session API 时优先使用 RunControl 传入 per-run 进度与取消。
  - 实现 SPI 时严格遵守“无重试、有界 I/O、显式错误”的契约。
  - 使用 DefaultSession 进行 dry_run 与零模型操作验证，再切换到真实 provider。

**章节来源**
- [lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [embedding.mbt:269-292](file://src/api/spi/embedding.mbt#L269-L292)
- [git.mbt:410-455](file://src/api/spi/git.mbt#L410-L455)
- [run_control_spi.mbt:86-138](file://src/api/spi/run_control.mbt#L86-L138)