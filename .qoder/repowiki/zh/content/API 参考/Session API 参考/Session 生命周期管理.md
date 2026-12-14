# Session 生命周期管理

<cite>
**本文档引用的文件**   
- [lib.mbt](file://src/api/session/lib.mbt)
- [session.mbt](file://src/api/session/session.mbt)
- [assembly.mbt](file://src/api/session/assembly.mbt)
- [facade.mbt](file://src/api/session/facade.mbt)
- [state.mbt](file://src/api/session/state.mbt)
- [model.mbt](file://src/api/spi/model.mbt)
- [embedding.mbt](file://src/api/spi/embedding.mbt)
- [git.mbt](file://src/api/spi/git.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考量](#性能考量)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介

本文档聚焦 `api:session` 包中的 Session 生命周期管理，说明 Session 的创建、配置、初始化、运行与销毁过程，并解释 `SessionConfig` 的配置选项以及 Git、模型、嵌入等依赖注入方式。文档还梳理 Session 的状态转换和生命周期约束，给出默认配置与自定义配置的完整使用路径，并说明资源清理的最佳实践。

Session 是显式拥有配置和三个注入提供者的运行时对象：Git 访问、模型提供者和嵌入提供者。它不持有全局单例；每个 Session 通过共享数组单元保存关闭标志和进行中的取消令牌，因此多个 Session 之间不会互相干扰，且按值传递 self 时的修改也能保留。

Session 的生命周期由以下阶段组成：

- 创建：通过 `Session::open` 或 `Session::open_default` 构造。
- 配置：通过 `SessionConfig` 指定模型名称、提供者、语言，以及可选的网络端点和凭据环境变量名。
- 初始化：在打开时仅保存配置和提供者，不发起网络请求。
- 运行：通过 facade 方法执行生成、更新、校验、搜索、重建索引等操作。
- 销毁：调用 `close` 停止接受新任务并取消进行中的运行；`close` 是幂等的。

## 项目结构

`api:session` 包采用按职责拆分模块的方式组织代码：

- `lib.mbt` 声明公共表面，将错误、运行控制、Session 生命周期、facade、默认装配和类型重导出集中暴露给下游。
- `session.mbt` 定义 `SessionConfig` 和 `Session` 类型及其生命周期方法。
- `assembly.mbt` 提供默认装配根，把平台 Git 实现和 SPI 假实现组合为 `DefaultSession`。
- `facade.mbt` 提供同步 facade，复用 Session 的提供者，为每次运行创建取消令牌并驱动用例。
- `state.mbt` 定义持久化工作区状态模式、严格 JSON 读写和错误诊断。
- `spi/model.mbt`、`spi/embedding.mbt`、`spi/git.mbt` 定义扩展边界和数据传输对象。

```mermaid
graph TB
Lib["lib.mbt<br/>公共表面"] --> SessionModule["session.mbt<br/>Session 与 SessionConfig"]
Lib --> AssemblyModule["assembly.mbt<br/>默认装配"]
Lib --> FacadeModule["facade.mbt<br/>同步 facade"]
Lib --> StateModule["state.mbt<br/>工作区状态模式"]
SessionModule --> ModelSpi["spi/model.mbt<br/>ModelProvider"]
SessionModule --> EmbeddingSpi["spi/embedding.mbt<br/>EmbeddingProvider"]
SessionModule --> GitSpi["spi/git.mbt<br/>GitAccess"]
FacadeModule --> UseCases["app/usecases<br/>用例服务"]
AssemblyModule --> PlatformGit["platform/git<br/>GitCliAccess"]
```

**图表来源**   
- [lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [session.mbt:26-79](file://src/api/session/session.mbt#L26-L79)
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [state.mbt:1-156](file://src/api/session/state.mbt#L1-L156)
- [model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [embedding.mbt:269-292](file://src/api/spi/embedding.mbt#L269-L292)
- [git.mbt:409-455](file://src/api/spi/git.mbt#L409-L455)

**章节来源**   
- [lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [state.mbt:1-156](file://src/api/session/state.mbt#L1-L156)

## 核心组件

### SessionConfig 配置项

`SessionConfig` 记录 Session 打开时使用的默认模型、提供者、语言，以及可选的网络端点和凭据环境变量名。这些字段用于装配期选择，而不是存储凭据值。

| 配置项 | 类型 | 含义 | 默认值 |
|---|---|---|---|
| `model_name` | `String` | 模型名称 | 必填 |
| `provider` | `String` | 提供者标识 | 必填 |
| `language` | `String` | 语言 | 必填 |
| `base_url` | `String?` | 可信提供者端点 | `None` |
| `token_env` | `String?` | 凭据环境变量名 | `None` |

`SessionConfig::make` 提供三参数构造器，保持向后兼容；`SessionConfig::with_network` 以增量方式追加网络信息。

**章节来源**   
- [session.mbt:26-61](file://src/api/session/session.mbt#L26-L61)

### Session 类型与生命周期字段

`Session[G, M, E]` 泛型持有配置和三个提供者，并通过共享数组单元保存关闭标志、进行中的取消令牌和重试退避睡眠器。

| 字段 | 类型 | 作用 |
|---|---|---|
| `config` | `SessionConfig` | 装配期默认配置 |
| `git` | `G` | Git 访问提供者 |
| `model` | `M` | 模型提供者 |
| `embedding` | `E` | 嵌入提供者 |
| `closed` | `Array[Bool]` | 关闭标志 |
| `run_token` | `Array[@spi.FakeCancellationToken?]` | 进行中的运行令牌 |
| `sleeper` | `Array[(Int64) -> Unit]` | 重试退避睡眠器 |

**章节来源**   
- [session.mbt:63-79](file://src/api/session/session.mbt#L63-L79)

### 默认装配与 DefaultSession

`assembly.mbt` 定义 `DefaultSession`，它是 `Session[GitCliAccess, RecordingModelProvider, RecordingEmbeddingProvider]` 的具体类型。`Session::open_default` 组装 Git CLI 访问、离线模型记录和嵌入记录提供者，并使用 `SessionConfig::make` 写入模型名称、提供者和语言。

默认装配的优势是：

- 无需网络即可运行 dry run、校验、搜索和重建索引。
- 真实模型调用会返回脚本耗尽错误，便于测试和调试。
- 调用方仍可通过 `Session::open` 注入自定义提供者。

**章节来源**   
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)

## 架构总览

Session 的生命周期围绕“创建、配置、运行、销毁”四个阶段展开。facade 方法复用 Session 的提供者，为每次运行创建取消令牌，并将调用方的取消信号与运行令牌关联。Session 关闭后，所有 facade 方法都会拒绝新操作。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Session as "Session"
participant Facade as "facade 方法"
participant RunControl as "RunControl"
participant Services as "usecases.Services"
participant Provider as "Git / Model / Embedding"
Caller->>Session : open_default(model_name, provider, language)
Session-->>Caller : DefaultSession
Caller->>Facade : generate/update/validate/search/rebuild_index(options, rc)
Facade->>Session : is_closed()
alt 已关闭
Facade-->>Caller : Err(Closed)
else 未关闭
Facade->>RunControl : cancel.is_cancelled()
alt 已取消
Facade-->>Caller : Err(UseCase(Cancelled))
else 未取消
Facade->>Session : 设置 run_token
Facade->>Services : make(git, model, embedding, progress)
Facade->>Services : with_sleeper(sleeper)
Facade->>Provider : 执行业务用例
Provider-->>Facade : Result
Facade->>Session : 清除 run_token
Facade-->>Caller : Result
end
end
Caller->>Session : close()
Session->>Session : 标记 closed 并取消 run_token
```

**图表来源**   
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)
- [facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)
- [facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)
- [session.mbt:81-135](file://src/api/session/session.mbt#L81-L135)

## 详细组件分析

### Session 创建与初始化

`Session::open` 接收配置和三个提供者，初始化关闭标志、运行令牌和睡眠器。默认睡眠器是一个空操作，使离线测试快速且确定；真实装配会在根节点注入阻塞睡眠。

`Session::open_default` 是默认装配入口，适合不需要网络调用的场景。若需要真实模型或嵌入能力，应使用 `Session::open` 并注入自定义提供者。

```mermaid
flowchart TD
Start(["开始"]) --> ChooseOpen{"选择打开方式"}
ChooseOpen --> |默认装配| OpenDefault["Session::open_default"]
ChooseOpen --> |自定义装配| OpenCustom["Session::open"]
OpenDefault --> BuildConfig["构建 SessionConfig"]
BuildConfig --> AssembleProviders["组装 Git + 模型 + 嵌入提供者"]
AssembleProviders --> CreateSession["Session::open(config, git, model, embedding)"]
OpenCustom --> CreateSession
CreateSession --> InitState["初始化 closed、run_token、sleeper"]
InitState --> Ready(["Session 就绪"])
```

**图表来源**   
- [assembly.mbt:41-60](file://src/api/session/assembly.mbt#L41-L60)
- [session.mbt:81-99](file://src/api/session/session.mbt#L81-L99)

**章节来源**   
- [assembly.mbt:41-60](file://src/api/session/assembly.mbt#L41-L60)
- [session.mbt:81-99](file://src/api/session/session.mbt#L81-L99)

### Session 配置与依赖注入

`SessionConfig` 支持通过 `with_network` 追加可信端点和凭据环境变量名。依赖注入通过泛型参数完成：

- `G : @spi.GitAccess`：Git 访问适配器。
- `M : @spi.ModelProvider`：模型提供者。
- `E`：嵌入提供者。

`ModelProvider` 和 `EmbeddingProvider` 是扩展边界，不包含重试逻辑；失败作为 `Err` 返回，由调用方决定重试策略。`GitAccess` 提供快照准备、清单流、读取、可选比较和变更统计。

```mermaid
classDiagram
class Session {
+config : SessionConfig
+git : G
+model : M
+embedding : E
+is_closed() Bool
+close() Unit
+config() SessionConfig
}
class SessionConfig {
+model_name : String
+provider : String
+language : String
+base_url : String?
+token_env : String?
}
class ModelProvider {
+capabilities() ModelCapabilities
+complete(request, cancel) Result
}
class EmbeddingProvider {
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result
}
class GitAccess {
+prepare(source, policy, cancel) Result
+manifest(snapshot) Result
+read(snapshot, path, byte_limit) Result
+compare(previous, current) Result
+churn(snapshot, window) Result
}
Session --> SessionConfig : "持有"
Session --> ModelProvider : "注入"
Session --> EmbeddingProvider : "注入"
Session --> GitAccess : "注入"
```

**图表来源**   
- [session.mbt:26-79](file://src/api/session/session.mbt#L26-L79)
- [model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [embedding.mbt:269-292](file://src/api/spi/embedding.mbt#L269-L292)
- [git.mbt:409-455](file://src/api/spi/git.mbt#L409-L455)

**章节来源**   
- [session.mbt:26-79](file://src/api/session/session.mbt#L26-L79)
- [model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [embedding.mbt:269-292](file://src/api/spi/embedding.mbt#L269-L292)
- [git.mbt:409-455](file://src/api/spi/git.mbt#L409-L455)

### Session 运行流程与取消语义

每个 facade 方法遵循统一流程：

1. 检查 Session 是否关闭。
2. 检查调用方取消令牌是否已取消。
3. 创建新的运行取消令牌。
4. 将调用方取消注册到运行令牌。
5. 构建 `usecases.Services` 并注入睡眠器。
6. 执行业务用例。
7. 释放取消注册并清除运行令牌。
8. 将用例错误包装为 `SessionError`。

```mermaid
flowchart TD
Entry(["facade 入口"]) --> CheckClosed{"Session 已关闭?"}
CheckClosed --> |是| ReturnClosed["返回 Err(Closed)"]
CheckClosed --> |否| CheckCancel{"调用方取消?"}
CheckCancel --> |是| ReturnCancelled["返回 Err(UseCase(Cancelled))"]
CheckCancel --> |否| CreateToken["创建运行取消令牌"]
CreateToken --> RegisterCancel["注册调用方取消"]
RegisterCancel --> BuildServices["构建 Services 并注入睡眠器"]
BuildServices --> Execute["执行业务用例"]
Execute --> Cleanup["释放注册并清除运行令牌"]
Cleanup --> MapResult{"结果成功?"}
MapResult --> |是| ReturnOk["返回成功结果"]
MapResult --> |否| MapError["包装为 SessionError"]
MapError --> ReturnError["返回错误"]
```

**图表来源**   
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)
- [facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)
- [facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)

**章节来源**   
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)
- [facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)
- [facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)

### Session 状态转换与生命周期约束

Session 的状态转换如下：

- 初始：`closed = false`，`run_token = None`。
- 运行中：`run_token` 被设置为当前运行的取消令牌。
- 关闭：`closed = true`，并取消进行中的 `run_token`。
- 关闭后：所有 facade 方法立即返回 `Err(Closed)`。

生命周期约束包括：

- `close` 是幂等的。
- 关闭后的 Session 不接受新操作。
- 运行令牌在每次 facade 调用结束时被清除。
- 取消令牌由调用方和 Session 共同管理。

```mermaid
stateDiagram-v2
[*] --> 已创建
已创建 --> 运行中 : "facade 方法开始"
运行中 --> 已完成 : "facade 方法成功结束"
运行中 --> 已取消 : "调用方取消或 Session : : close"
运行中 --> 已关闭 : "Session : : close"
已完成 --> 已关闭 : "Session : : close"
已取消 --> 已关闭 : "Session : : close"
已关闭 --> 已关闭 : "再次 close 或 facade 调用"
```

**图表来源**   
- [session.mbt:116-135](file://src/api/session/session.mbt#L116-L135)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)

**章节来源**   
- [session.mbt:116-135](file://src/api/session/session.mbt#L116-L135)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)

### 资源清理与最佳实践

资源清理的关键点：

- 始终调用 `Session::close` 释放进行中的运行令牌。
- 避免在关闭后的 Session 上继续调用 facade 方法。
- 使用 `RunControl` 将调用方取消与运行令牌关联。
- 在异步或长耗时场景中，优先使用 `update_incremental` 以减少不必要的模型调用。
- 对于离线测试，使用默认装配和空睡眠器保证确定性。

推荐实践：

- 短生命周期任务：创建 Session → 执行一次操作 → 立即关闭。
- 长生命周期服务：创建 Session → 复用多次 → 进程退出前关闭。
- 自定义提供者：通过 `Session::open` 注入，避免依赖默认离线提供者。

**章节来源**   
- [session.mbt:116-135](file://src/api/session/session.mbt#L116-L135)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)

## 依赖关系分析

Session 依赖三个 SPI 接口：Git 访问、模型提供者和嵌入提供者。默认装配将平台 Git 实现与 SPI 假实现组合。facade 方法通过 `usecases.Services` 复用这些提供者，并在每次运行时注入进度和取消信号。

```mermaid
graph TB
Session["Session"] --> GitAccess["GitAccess"]
Session --> ModelProvider["ModelProvider"]
Session --> EmbeddingProvider["EmbeddingProvider"]
Facade["facade 方法"] --> Session
Facade --> Services["usecases.Services"]
Services --> GitAccess
Services --> ModelProvider
Services --> EmbeddingProvider
Assembly["assembly.mbt"] --> Session
Assembly --> PlatformGit["platform/git"]
Assembly --> FakeModel["spi.RecordingModelProvider"]
Assembly --> FakeEmbedding["spi.RecordingEmbeddingProvider"]
```

**图表来源**   
- [session.mbt:63-79](file://src/api/session/session.mbt#L63-L79)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [git.mbt:409-455](file://src/api/spi/git.mbt#L409-L455)
- [model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [embedding.mbt:269-292](file://src/api/spi/embedding.mbt#L269-L292)

**章节来源**   
- [session.mbt:63-79](file://src/api/session/session.mbt#L63-L79)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)

## 性能考量

- 默认睡眠器为空操作，使离线测试快速且可预测。
- 真实装配注入阻塞睡眠，配合重试策略避免频繁重试。
- facade 方法复用 Session 提供者，避免每次调用重新初始化。
- 取消令牌在每次 facade 调用结束后被清除，防止泄漏。
- 持久化状态使用确定性 JSON 和 FNV-1a 摘要，避免时间戳和随机值影响缓存命中。

**章节来源**   
- [session.mbt:74-79](file://src/api/session/session.mbt#L74-L79)
- [session.mbt:101-114](file://src/api/session/session.mbt#L101-L114)
- [state.mbt:24-28](file://src/api/session/state.mbt#L24-L28)

## 故障排查指南

常见错误和处理方式：

- `Err(Closed)`：Session 已关闭，检查是否在 `close` 之后继续调用。
- `Err(UseCase(Cancelled))`：调用方取消令牌已触发，检查上层取消逻辑。
- 工作区状态损坏：解码失败或哈希不匹配时，需显式重建状态。
- 模型脚本耗尽：默认装配的离线模型在未录制响应时会报错，需切换到真实提供者或启用 dry run。

状态错误映射到会话错误时，总是建议重建，因为不可用状态不应被静默覆盖。

**章节来源**   
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [state.mbt:138-156](file://src/api/session/state.mbt#L138-L156)
- [assembly.mbt:1-10](file://src/api/session/assembly.mbt#L1-L10)

## 结论

Session 生命周期管理通过显式创建、配置、运行和销毁四阶段实现。`SessionConfig` 提供装配期默认配置，`Session::open` 和 `Session::open_default` 分别支持自定义和默认装配。facade 方法统一处理关闭检查、取消传播、服务构建和结果映射。`close` 幂等且会取消进行中的运行，确保资源安全释放。正确管理 Session 实例可以避免资源泄漏、重复网络和无效调用，提升系统稳定性和可测试性。