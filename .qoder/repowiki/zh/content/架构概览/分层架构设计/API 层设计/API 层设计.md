# API 层设计

<cite>
**本文档引用的文件**   
- [src/api/session/lib.mbt](file://src/api/session/lib.mbt)
- [src/api/session/session.mbt](file://src/api/session/session.mbt)
- [src/api/session/facade.mbt](file://src/api/session/facade.mbt)
- [src/api/session/assembly.mbt](file://src/api/session/assembly.mbt)
- [src/api/session/run_control.mbt](file://src/api/session/run_control.mbt)
- [src/api/spi/git.mbt](file://src/api/spi/git.mbt)
- [src/api/spi/model.mbt](file://src/api/spi/model.mbt)
- [src/api/spi/embedding.mbt](file://src/api/spi/embedding.mbt)
- [src/api/spi/run_control.mbt](file://src/api/spi/run_control.mbt)
- [src/api/spi/error.mbt](file://src/api/spi/error.mbt)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与资源特性](#性能与资源特性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：API 使用示例路径](#附录api-使用示例路径)

## 引言

MoonWiki 的 API 层以 `Session` 门面为核心，对外暴露稳定的生成、更新、验证、搜索和索引重建能力。它通过 SPI 接口将 Git 访问、模型调用、向量嵌入以及运行控制等运行时实现解耦，使库调用者可以在不修改业务逻辑的前提下替换平台适配器、测试替身或真实服务。

该设计的关键目标包括：

- 提供单一默认组装根，降低集成复杂度。
- 用 Session 门面封装生命周期、配置注入和错误归一化。
- 用 SPI 接口定义可替换的运行时边界。
- 用 RunControl 表达每运行一次的进度与取消语义。
- 保持向后兼容，避免破坏既有调用方。

## 项目结构

API 层分为两个主要子包：

| 子包 | 职责 | 关键文件 |
|---|---|---|
| `api/session` | Session 门面、默认组装、运行控制、错误类型、工作区事务 | `session.mbt`、`facade.mbt`、`assembly.mbt`、`run_control.mbt`、`error.mbt` |
| `api/spi` | Git、Model、Embedding、RunControl 扩展边界及统一错误 | `git.mbt`、`model.mbt`、`embedding.mbt`、`run_control.mbt`、`error.mbt` |

```mermaid
graph TB
Caller["调用方<br/>CLI / Eval / 自定义应用"] --> SessionFacade["Session 门面<br/>generate / update / validate / search / rebuild_index"]
SessionFacade --> Assembly["默认组装根<br/>open_default / DefaultSession"]
SessionFacade --> Runtime["Session 运行时<br/>配置 + 提供者 + 生命周期"]
Runtime --> GitAccess["GitAccess SPI"]
Runtime --> ModelProvider["ModelProvider SPI"]
Runtime --> EmbeddingProvider["EmbeddingProvider SPI"]
Runtime --> ProgressSink["ProgressSink SPI"]
Runtime --> CancellationToken["CancellationToken SPI"]
GitAccess --> PlatformGit["platform:git 实现"]
ModelProvider --> PlatformModel["platform:model_* 实现"]
EmbeddingProvider --> PlatformEmbedding["platform:embedding 实现"]
```

**图表来源**   
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [src/api/session/session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [src/api/session/facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [src/api/spi/git.mbt:412-455](file://src/api/spi/git.mbt#L412-L455)
- [src/api/spi/model.mbt:339-358](file://src/api/spi/model.mbt#L339-L358)
- [src/api/spi/embedding.mbt:273-292](file://src/api/spi/embedding.mbt#L273-L292)
- [src/api/spi/run_control.mbt:90-138](file://src/api/spi/run_control.mbt#L90-L138)

**章节来源**   
- [src/api/session/lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)

## 核心组件

### Session 门面

Session 是 API 层的唯一默认组装入口和运行时容器。它持有：

- `SessionConfig`：装配时默认模型名、提供者名称、语言，以及可选的网络端点和凭据环境变量名。
- `GitAccess`：数据源快照、清单、读取、差异和变更统计。
- `ModelProvider`：文本补全能力。
- `EmbeddingProvider`：批量向量化能力。
- 关闭标志和当前运行令牌，用于安全终止正在进行的任务。

Session 不提供全局单例；每次调用都显式传入配置和提供者，从而保证可测试性、可替换性和线程外隔离。

**章节来源**   
- [src/api/session/session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)

### 同步门面方法

`facade.mbt` 暴露以下同步门面：

| 方法 | 输入 | 输出 | 是否调用模型 |
|---|---|---|---|
| `generate` | 生成选项、RunControl | 生成报告 | 可能 |
| `update` | 更新选项、RunControl | 更新报告 | 可能 |
| `validate` | 验证选项、RunControl | 验证报告 | 否 |
| `search` | 搜索选项、RunControl | 搜索报告 | 否 |
| `rebuild_index` | 索引选项、RunControl | 索引报告 | 否 |
| `update_incremental` | 增量更新选项、RunControl | 增量更新报告 | 可能 |

每个门面都会检查 Session 是否已关闭、RunControl 中的取消令牌是否已取消，然后创建一次性的运行令牌，绑定到调用方的取消信号，执行用例后清理运行状态。

**章节来源**   
- [src/api/session/facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)

### 默认组装根

`assembly.mbt` 提供 `DefaultSession` 类型和 `Session::open_default`。默认实现使用：

- `platform:git` 的 `GitCliAccess`
- `spi` 中的离线记录型模型提供者
- `spi` 中的离线记录型嵌入提供者

这意味着默认 Session 可以运行零网络操作，例如验证、搜索、重建索引和 dry-run 生成；真正调用模型时需要注入自定义提供者或使用录制脚本。

**章节来源**   
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)

### 运行控制

`RunControl[P, C]` 是每运行一次的进度与取消组合：

- `progress`：实现 `ProgressSink` 的对象。
- `cancel`：实现 `CancellationToken` 的对象。

它不暴露异步运行时类型，只暴露面向同步门面所需的回调式取消和事件投递能力。

**章节来源**   
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

## 架构总览

API 层采用“门面 + SPI”的分层结构：

```mermaid
classDiagram
class Session {
+config : SessionConfig
+git : GitAccess
+model : ModelProvider
+embedding : EmbeddingProvider
+is_closed() Bool
+close() Unit
+config() SessionConfig
+generate(options, rc) Result
+update(options, rc) Result
+validate(options, rc) Result
+search(options, rc) Result
+rebuild_index(options, rc) Result
+update_incremental(options, rc) Result
}
class SessionConfig {
+model_name : String
+provider : String
+language : String
+base_url : String?
+token_env : String?
+make(model_name, provider, language) SessionConfig
+with_network(base_url, token_env) SessionConfig
}
class RunControl {
+progress : ProgressSink
+cancel : CancellationToken
+make(progress, cancel) RunControl
+progress() ProgressSink
+cancel() CancellationToken
}
class GitAccess {
<<trait>>
+prepare(source, policy, cancel) SnapshotHandle
+manifest(snapshot) ManifestStream
+read(snapshot, path, byte_limit) ReadOutput
+compare(previous, current) ChangeCandidates?
+churn(snapshot, window) ChurnData?
}
class ModelProvider {
<<trait>>
+capabilities() ModelCapabilities
+complete(request, cancel) ModelResponse
}
class EmbeddingProvider {
<<trait>>
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) EmbeddingResponse
}
class ProgressSink {
<<trait>>
+emit(event) Result
}
class CancellationToken {
<<trait>>
+is_cancelled() Bool
+on_cancel(callback) CancelRegistration
+cancel() Unit
}
Session --> GitAccess : "持有"
Session --> ModelProvider : "持有"
Session --> EmbeddingProvider : "持有"
Session --> RunControl : "消费"
RunControl --> ProgressSink : "包含"
RunControl --> CancellationToken : "包含"
```

**图表来源**   
- [src/api/session/session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [src/api/session/facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/api/spi/git.mbt:412-455](file://src/api/spi/git.mbt#L412-L455)
- [src/api/spi/model.mbt:339-358](file://src/api/spi/model.mbt#L339-L358)
- [src/api/spi/embedding.mbt:273-292](file://src/api/spi/embedding.mbt#L273-L292)
- [src/api/spi/run_control.mbt:90-138](file://src/api/spi/run_control.mbt#L90-L138)

## 详细组件分析

### GitAccess SPI

`GitAccess` 定义数据源快照的生命周期：

1. `prepare`：根据 `Source` 和 `InventoryPolicy` 准备快照。
2. `manifest`：返回有界拉取流，按批次枚举文件元数据。
3. `read`：读取路径内容，受 `byte_limit` 限制。
4. `compare`：可选地返回两次快照之间的候选变更。
5. `churn`：可选地返回时间窗口内的变更路径。

`Source` 支持远程 URL 和本地目录，但禁止在 URL authority 中携带用户信息；`subdir` 必须通过 `core/model` 的路径校验。`InventoryPolicy` 通过 `max_files` 和 `max_bytes` 限制清单和读取规模。

```mermaid
flowchart TD
Start(["调用 prepare"]) --> ValidateSource["校验 Source<br/>URL / 本地路径 / subdir"]
ValidateSource --> PolicyValid{"策略有效?"}
PolicyValid --> |否| ReturnError["返回 SpiError"]
PolicyValid --> |是| PrepareSnapshot["准备快照并返回 SnapshotHandle"]
PrepareSnapshot --> Manifest["打开 ManifestStream"]
Manifest --> NextBatch["按 limit 拉取 FileMetadata"]
NextBatch --> Exhausted{"是否为空批次?"}
Exhausted --> |是| End(["结束"])
Exhausted --> |否| Read["按需 read(path, byte_limit)"]
Read --> Truncated{"是否被截断?"}
Truncated --> End
```

**图表来源**   
- [src/api/spi/git.mbt:11-74](file://src/api/spi/git.mbt#L11-L74)
- [src/api/spi/git.mbt:196-257](file://src/api/spi/git.mbt#L196-L257)
- [src/api/spi/git.mbt:277-382](file://src/api/spi/git.mbt#L277-L382)
- [src/api/spi/git.mbt:412-455](file://src/api/spi/git.mbt#L412-L455)

**章节来源**   
- [src/api/spi/git.mbt:1-455](file://src/api/spi/git.mbt#L1-L455)

### ModelProvider SPI

`ModelProvider` 定义文本补全契约：

- `capabilities`：声明最大输入、最大输出、上下文窗口、工具支持和结构化输出支持。
- `complete`：执行一次补全，接收 `ModelRequest` 和取消令牌。

`ModelRequest` 包含请求 ID、模型名、版本、Schema、语言、温度、最大输出 token 和消息列表。`ModelResponse` 始终包含文本、结束原因、用量和用量是否估计值。失败不会返回静默的空响应。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Session as "Session 门面"
participant UseCase as "用例层"
participant Provider as "ModelProvider"
participant Sink as "ProgressSink"
Caller->>Session : generate(options, RunControl)
Session->>Session : 检查 Session 是否关闭
Session->>Session : 检查取消令牌
Session->>UseCase : 构造 Services 并执行 generate
UseCase->>Provider : complete(ModelRequest, CancellationToken)
Provider-->>UseCase : ModelResponse 或 SpiError
UseCase->>Sink : emit(Usage / Stage / Error)
Sink-->>UseCase : Result
UseCase-->>Session : 报告或错误
Session-->>Caller : GenerateReport 或 SessionError
```

**图表来源**   
- [src/api/session/facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [src/api/spi/model.mbt:149-358](file://src/api/spi/model.mbt#L149-L358)
- [src/api/spi/run_control.mbt:90-138](file://src/api/spi/run_control.mbt#L90-L138)

**章节来源**   
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)

### EmbeddingProvider SPI

`EmbeddingProvider` 定义批量嵌入契约：

- `capabilities`：声明最大批次大小、最大维度、是否支持归一化。
- `embed`：对 `EmbeddingBatch` 执行向量化，返回 `EmbeddingResponse`。

`EmbeddingItem` 会在构造时裁剪空白；`EmbeddingVector` 允许维度未知，但已知维度必须一致；`EmbeddingResponse` 要求向量数量与请求项数匹配。

**章节来源**   
- [src/api/spi/embedding.mbt:1-292](file://src/api/spi/embedding.mbt#L1-L292)

### RunControl 与取消传播

`RunControl` 把每运行一次的进度和取消从调用方传入 Session 门面。门面内部会创建一个一次性运行令牌，并将调用方的取消信号绑定到该令牌。这样：

- 调用方取消会中断当前运行。
- `Session::close` 也会取消当前运行。
- 运行结束后，运行令牌会被清空，避免跨调用泄漏。

```mermaid
stateDiagram-v2
[*] --> Opened
Opened --> Running : "调用 generate / update / validate / search / rebuild_index"
Running --> Completed : "用例成功完成"
Running --> Cancelled : "取消令牌触发"
Running --> Closed : "Session : : close"
Completed --> Opened : "继续接受新运行"
Cancelled --> Opened : "继续接受新运行"
Closed --> [*]
```

**图表来源**   
- [src/api/session/session.mbt:101-135](file://src/api/session/session.mbt#L101-L135)
- [src/api/session/facade.mbt:17-234](file://src/api/session/facade.mbt#L17-L234)
- [src/api/spi/run_control.mbt:102-138](file://src/api/spi/run_control.mbt#L102-L138)

**章节来源**   
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)

### 错误模型

SPI 层使用统一的 `SpiError` 表达所有预期失败：

| 错误变体 | 含义 |
|---|---|
| `Cancelled` | 通过取消令牌中止 |
| `InvalidSource` | Source 无效 |
| `InvalidPolicy` | 清单策略无效 |
| `InvalidArgument` | 参数非法 |
| `PathNotFound` | 快照中不存在路径 |
| `SnapshotNotFound` | 快照句柄未知 |
| `Provider` | 提供者侧错误 |
| `ReplayMiss` | 回放未命中 |
| `ReplayConsumed` | 回放条目已被消费 |
| `ScriptExhausted` | 录制脚本无更多响应 |
| `DimensionMismatch` | 嵌入维度不一致 |
| `EmptyBatch` | 嵌入批次为空 |
| `Sink` | 进度写入失败 |

Session 门面会将用例错误包装为 `SessionError`，而 SPI 层本身不 panic，也不隐藏取消或失败。

**章节来源**   
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 依赖关系分析

API 层依赖方向如下：

- `api/session` 依赖 `api/spi` 提供的扩展边界。
- `api/session` 依赖 `app:usecases` 的业务用例。
- `api/session` 的默认组装根依赖 `platform:git` 和 `platform:local`。
- `platform/**` 实现 `api/spi` 中的 trait。
- CLI 和 eval 通过 `api/session` 的公开符号接入，而不是直接依赖 `app`。

```mermaid
graph LR
ApiSession["api:session"] --> ApiSpi["api:spi"]
ApiSession --> UseCases["app:usecases"]
ApiSession --> PlatformGit["platform:git"]
ApiSession --> PlatformLocal["platform:local"]
PlatformModel["platform:model_*"] --> ApiSpi
PlatformEmbedding["platform:embedding"] --> ApiSpi
Cli["cli"] --> ApiSession
Eval["eval"] --> ApiSession
```

**图表来源**   
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [src/api/session/lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [src/api/spi/git.mbt:412-455](file://src/api/spi/git.mbt#L412-L455)
- [src/api/spi/model.mbt:339-358](file://src/api/spi/model.mbt#L339-L358)
- [src/api/spi/embedding.mbt:273-292](file://src/api/spi/embedding.mbt#L273-L292)

**章节来源**   
- [src/api/session/lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)

## 性能与资源特性

API 层在设计上强调可控的资源边界：

- `InventoryPolicy.max_files` 和 `max_bytes` 限制清单和读取规模。
- `ManifestStream.next_batch` 使用有界拉取，避免一次性加载整个清单。
- `GitAccess.read` 返回 `ReadOutput`，明确标记是否被截断。
- `ModelProvider` 和 `EmbeddingProvider` 不内置重试策略，由调用方或上层预算模块决定重试次数。
- `Session::with_sleeper` 注入退避睡眠函数，默认是空操作，便于离线测试快速运行。
- `ProgressSink.emit` 返回 `Result`，关键事件写入失败不会被静默丢弃。

这些特性共同保证 API 层不会隐式放大内存、网络或外部服务压力。

[本节为通用性能说明，不直接分析具体代码行]

## 故障排查指南

常见问题和对应定位方式：

| 现象 | 可能原因 | 排查建议 |
|---|---|---|
| 调用前立即返回取消错误 | 传入的 `RunControl.cancel` 已取消 | 检查调用方是否在构建 RunControl 后立即取消 |
| 生成或更新失败 | 用例层返回 `UseCaseError` | 查看门面包装后的 `SessionError` |
| 模型调用失败 | 提供者返回 `SpiError.Provider` | 检查 `ModelProvider.complete` 的错误分支 |
| 嵌入维度不一致 | 向量维度不统一 | 检查 `EmbeddingResponse` 构造时的维度校验 |
| 进度事件丢失 | `ProgressSink.emit` 返回错误 | 检查 sink 实现是否持久化失败 |
| 默认 Session 无法调用真实模型 | 默认使用离线记录提供者 | 使用 `Session::open` 注入真实提供者，或使用 dry-run |
| 本地 Source 不安全 | `subdir` 路径校验失败 | 使用 `assembly.make_local_source` 进行防御性校验 |

**章节来源**   
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/api/session/facade.mbt:17-234](file://src/api/session/facade.mbt#L17-L234)
- [src/api/session/assembly.mbt:62-87](file://src/api/session/assembly.mbt#L62-L87)

## 结论

MoonWiki 的 API 层通过 Session 门面、SPI 接口和 RunControl 的组合，实现了清晰的职责划分：

- Session 负责生命周期、配置注入、错误包装和默认组装。
- SPI 接口定义 Git、模型、嵌入和运行控制的扩展边界。
- RunControl 表达每运行一次的进度和取消语义。
- 默认组装根提供开箱即用的离线友好环境。
- 调用方可以通过泛型注入替换运行时实现，同时保持 API 稳定。

这种设计既适合 CLI 和 eval 集成，也适合第三方库作为运行时宿主，同时为未来扩展保留明确的 SPI 入口。

[本节为总结性内容，不直接分析具体代码行]

## 附录：API 使用示例路径

以下为推荐的使用路径，避免直接粘贴代码：

| 使用场景 | 参考路径 |
|---|---|
| 创建 Session 配置 | [src/api/session/session.mbt:26-61](file://src/api/session/session.mbt#L26-L61) |
| 打开 Session | [src/api/session/session.mbt:81-99](file://src/api/session/session.mbt#L81-L99) |
| 安装重试退避睡眠 | [src/api/session/session.mbt:101-114](file://src/api/session/session.mbt#L101-L114) |
| 关闭 Session | [src/api/session/session.mbt:123-135](file://src/api/session/session.mbt#L123-L135) |
| 使用默认 Session | [src/api/session/assembly.mbt:41-60](file://src/api/session/assembly.mbt#L41-L60) |
| 构建本地 Source | [src/api/session/assembly.mbt:62-87](file://src/api/session/assembly.mbt#L62-L87) |
| 构建 RunControl | [src/api/session/run_control.mbt:8-20](file://src/api/session/run_control.mbt#L8-L20) |
| 调用生成门面 | [src/api/session/facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51) |
| 调用更新门面 | [src/api/session/facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88) |
| 调用验证门面 | [src/api/session/facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120) |
| 调用搜索门面 | [src/api/session/facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157) |
| 调用重建索引门面 | [src/api/session/facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195) |
| 调用增量更新门面 | [src/api/session/facade.mbt:197-234](file://src/api/session/facade.mbt#L197-L234) |
| 实现 GitAccess | [src/api/spi/git.mbt:412-455](file://src/api/spi/git.mbt#L412-L455) |
| 实现 ModelProvider | [src/api/spi/model.mbt:339-358](file://src/api/spi/model.mbt#L339-L358) |
| 实现 EmbeddingProvider | [src/api/spi/embedding.mbt:273-292](file://src/api/spi/embedding.mbt#L273-L292) |
| 实现 ProgressSink | [src/api/spi/run_control.mbt:90-100](file://src/api/spi/run_control.mbt#L90-L100) |
| 实现 CancellationToken | [src/api/spi/run_control.mbt:124-138](file://src/api/spi/run_control.mbt#L124-L138) |

**章节来源**   
- [src/api/session/session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/api/session/facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [src/api/spi/git.mbt:1-455](file://src/api/spi/git.mbt#L1-L455)
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/api/spi/embedding.mbt:1-292](file://src/api/spi/embedding.mbt#L1-L292)
- [src/api/spi/run_control.mbt:1-138](file://src/api/spi/run_control.mbt#L1-L138)