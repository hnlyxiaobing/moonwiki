# Session 门面设计

<cite>
**本文引用的文件**
- [facade.mbt](file://src/api/session/facade.mbt)
- [lib.mbt](file://src/api/session/lib.mbt)
- [assembly.mbt](file://src/api/session/assembly.mbt)
- [session.mbt](file://src/api/session/session.mbt)
- [state.mbt](file://src/api/session/state.mbt)
- [run_control.mbt](file://src/api/session/run_control.mbt)
- [error.mbt](file://src/api/session/error.mbt)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考虑](#性能考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：使用示例与最佳实践](#附录使用示例与最佳实践)

## 引言
本文件聚焦 `api:session` 包中 Session 门面模式的设计与实现，说明其作为 API 层统一入口的职责边界、同步门面方法（`generate`、`update`、`validate`、`search`、`rebuild_index`）的调用流程、`SessionConfig` 配置对象设计、默认装配入口 `Session::open_default`、生命周期管理（初始化、运行控制、资源清理）、错误处理与异常传播策略，并给出 Wiki 生成与更新操作的正确使用方式。

## 项目结构
`api:session` 采用“按职责拆分模块”的组织方式，公共符号通过包级入口集中暴露，便于下游（CLI、评估工具）以单一导入路径获取完整表面。

```mermaid
graph TB
A["src/api/session/lib.mbt<br/>包级入口说明"] --> B["session.mbt<br/>Session 类型与生命周期"]
A --> C["facade.mbt<br/>同步门面方法"]
A --> D["assembly.mbt<br/>默认装配与 open_default"]
A --> E["run_control.mbt<br/>RunControl 每运行控制"]
A --> F["error.mbt<br/>SessionError 错误面"]
A --> G["state.mbt<br/>工作区状态持久化契约"]
```

**图表来源**
- [lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)
- [state.mbt:1-80](file://src/api/session/state.mbt#L1-L80)

**章节来源**
- [lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)

## 核心组件
- `Session[G, M, E]`：持有配置与三个注入提供者（Git、模型、Embedding），并通过共享可变单元保存关闭标志和当前运行的取消令牌，避免全局单例。
- `SessionConfig`：记录装配时选择的模型名、提供程序、语言以及可选的网络端点与凭据环境变量名；不存储凭据值。
- `RunControl[P, C]`：每次运行传入的进度接收器与取消令牌，使调用方可观察事件或取消单次运行而不销毁 Session。
- 同步门面：`generate`、`update`、`validate`、`search`、`rebuild_index`、`update_incremental`，复用 Session 提供的提供者，为每次运行创建独立的取消令牌，并在完成后清理。
- 默认装配：`DefaultSession` 类型别名与 `Session::open_default`，将平台 Git 访问与 SPI 假实现装配为可立即使用的 Session。
- 错误面：`SessionError` 统一封装关闭拒绝、用例失败与装配边界输入校验失败。

**章节来源**
- [session.mbt:14-142](file://src/api/session/session.mbt#L14-L142)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)

## 架构总览
Session 门面位于 API 层，向上暴露稳定的同步方法，向下复用应用用例层（`app:usecases`）与 SPI 抽象（`@spi.*`）。每次门面调用都遵循统一的“检查—绑定取消—构造服务—执行业务—清理”的流程。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Facade as "Session 门面"
participant RC as "RunControl"
participant UC as "app : usecases"
participant Providers as "SPI 提供者(Git/Model/Embedding)"
Caller->>Facade : "generate/update/validate/search/rebuild_index(...)"
Facade->>Facade : "检查 Session 是否关闭"
Facade->>RC : "读取取消令牌"
alt 已取消
Facade-->>Caller : "返回 UseCase(Cancelled)"
else 未取消
Facade->>Facade : "创建运行期取消令牌并注册回调"
Facade->>UC : "构造 Services 并执行业务"
UC->>Providers : "按需调用 Git/Model/Embedding"
Providers-->>UC : "结果"
UC-->>Facade : "报告或错误"
Facade->>Facade : "释放回调并清理运行令牌"
Facade-->>Caller : "返回 Result"
end
```

**图表来源**
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)
- [facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)
- [facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

## 详细组件分析

### Session 类型与生命周期
`Session` 是门面模式的运行时载体，负责：
- 持有 `SessionConfig` 与三个泛型提供者。
- 维护关闭标志与当前运行期的取消令牌。
- 提供 `open`、`with_sleeper`、`is_closed`、`close`、`config` 等生命周期方法。
- 保证 `close` 幂等，并在关闭时取消进行中的运行。

```mermaid
classDiagram
class Session {
+config : SessionConfig
+git : G
+model : M
+embedding : E
+closed : Array[Bool]
+run_token : Array[FakeCancellationToken?]
+sleeper : Array[(Int64)->Unit]
+open(config, git, model, embedding) Session
+with_sleeper(sleeper) Session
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
+make(model_name, provider, language) SessionConfig
+with_network(base_url, token_env) SessionConfig
}
class RunControl {
+progress : P
+cancel : C
+make(progress, cancel) RunControl
+progress() P
+cancel() C
}
Session --> SessionConfig : "持有"
Session --> RunControl : "门面方法消费"
```

**图表来源**
- [session.mbt:14-142](file://src/api/session/session.mbt#L14-L142)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

**章节来源**
- [session.mbt:14-142](file://src/api/session/session.mbt#L14-L142)

### 同步门面方法
所有同步门面方法遵循相同模板：
1. 若 Session 已关闭，直接返回 `Closed`。
2. 若传入的 `RunControl.cancel` 已取消，返回 `UseCase(Cancelled)`。
3. 创建本次运行的取消令牌，写入 Session 的运行令牌槽位。
4. 将外部取消信号桥接到本次运行令牌。
5. 基于 Session 的提供者构造 `Services`，并注入 sleeper。
6. 调用用例层对应函数，捕获用例错误并包装为 `UseCase`。
7. 释放回调、清空运行令牌，返回结果。

```mermaid
flowchart TD
Start(["进入门面方法"]) --> CheckClosed{"Session 已关闭?"}
CheckClosed --> |是| ErrClosed["返回 Closed"]
CheckClosed --> |否| CheckCancel{"RunControl 已取消?"}
CheckCancel --> |是| ErrCancelled["返回 UseCase(Cancelled)"]
CheckCancel --> |否| CreateToken["创建运行期取消令牌"]
CreateToken --> BindCancel["注册外部取消到运行令牌"]
BindCancel --> BuildServices["构造 Services(复用 Session 提供者)"]
BuildServices --> RunUseCase["调用用例层函数"]
RunUseCase --> Cleanup["释放回调并清空运行令牌"]
Cleanup --> ReturnResult["返回 Result"]
ErrClosed --> End(["结束"])
ErrCancelled --> End
ReturnResult --> End
```

**图表来源**
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)
- [facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)
- [facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)

各门面方法的职责要点：
- `generate`：冷启动全量 Wiki 生成；支持 `dry_run` 仅返回计划与覆盖率，不调用模型。
- `update`：增量更新，仅重新生成被清单或指纹失效的页面；`dry_run` 短路。
- `validate`：校验生成的 Wiki 页面结构与内部链接；零模型、零网络。
- `search`：对快照分块索引执行 BM25 检索；每次调用重建索引；零模型、零网络。
- `rebuild_index`：从当前快照重建 BM25 索引与清单；不推进发布状态；零网络。
- `update_incremental`：基于持久化工作区状态的增量更新，保留手动编辑（除非强制覆盖）。

**章节来源**
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)
- [facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)
- [facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)
- [facade.mbt:197-234](file://src/api/session/facade.mbt#L197-L234)

### 默认装配与 Session::open_default
默认装配根将平台 Git 访问与 SPI 假实现装配为具体 `Session`：
- `DefaultSession` 类型别名固定了 Git、模型与 Embedding 的具体类型。
- `Session::open_default` 构建 `SessionConfig`，装配 Git CLI 访问与离线记录式模型/Embedding 提供者，再调用 `Session::open`。
- 默认装配下，模型与 Embedding 为离线假实现；生成需要 `dry_run` 或通过 `Session::open` 注入真实提供者。

```mermaid
sequenceDiagram
participant App as "调用方"
participant Assembly as "assembly.mbt"
participant Session as "Session : : open"
participant Config as "SessionConfig"
App->>Assembly : "open_default(model_name, provider, language)"
Assembly->>Config : "make(model_name, provider, language)"
Assembly->>Session : "open(Config, GitCliAccess : : system(), RecordingModelProvider, RecordingEmbeddingProvider)"
Session-->>App : "DefaultSession"
```

**图表来源**
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [session.mbt:81-99](file://src/api/session/session.mbt#L81-L99)

**章节来源**
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [session.mbt:81-99](file://src/api/session/session.mbt#L81-L99)

### 配置对象 SessionConfig
`SessionConfig` 记录装配时的默认选择：
- 必填字段：`model_name`、`provider`、`language`。
- 可选字段：`base_url`（可信提供程序端点）、`token_env`（凭据环境变量名，非凭据值）。
- 提供 `make` 与 `with_network` 两种构造方式，保持向后兼容的同时支持扩展。

```mermaid
classDiagram
class SessionConfig {
+model_name : String
+provider : String
+language : String
+base_url : String?
+token_env : String?
+make(model_name, provider, language) SessionConfig
+with_network(base_url, token_env) SessionConfig
}
```

**图表来源**
- [session.mbt:14-61](file://src/api/session/session.mbt#L14-L61)

**章节来源**
- [session.mbt:14-61](file://src/api/session/session.mbt#L14-L61)

### 运行控制 RunControl
`RunControl` 将每次运行的进度与取消能力聚合为一个对象：
- `progress`：进度接收器，供用例层上报事件。
- `cancel`：取消令牌，允许调用方在运行期间中断任务。
- 门面方法通过 `RunControl` 传递这些跨层能力，而不在 Session 上暴露异步运行时类型。

**章节来源**
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

### 错误处理与异常传播
门面层的错误面由 `SessionError` 定义：
- `Closed(String)`：在已关闭的 Session 上发起操作被拒绝。
- `UseCase(@usecases.UseCaseError)`：包装用例层错误，保持下游无需直接依赖 `app:usecases`。
- `InvalidInput(String)`：装配边界输入校验失败（如路径安全、空值）。

门面方法将用例层错误统一包装为 `UseCase`，并在关闭或已取消的情况下提前返回相应错误。CLI 可通过 `kind()` 映射退出码。

```mermaid
flowchart TD
Call(["门面调用"]) --> CheckClosed{"Session 关闭?"}
CheckClosed --> |是| E1["Err(Closed)"]
CheckClosed --> |否| CheckCancel{"取消令牌已取消?"}
CheckCancel --> |是| E2["Err(UseCase(Cancelled))"]
CheckCancel --> |否| Run["执行业务"]
Run --> Ok{"成功?"}
Ok --> |是| R1["Ok(Report)"]
Ok --> |否| Wrap["Err(UseCase(UseCaseError))"]
```

**图表来源**
- [error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)
- [facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)
- [facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)

**章节来源**
- [error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)
- [facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)
- [facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)

## 依赖关系分析
- 门面层依赖用例层（`app:usecases`）完成业务编排，但通过 `SessionError` 屏蔽下游对用例包的直接依赖。
- 门面层通过 SPI 抽象（`@spi.GitAccess`、`@spi.ModelProvider`、`@spi.EmbeddingProvider`、`@spi.ProgressSink`、`@spi.CancellationToken`）解耦平台实现。
- 默认装配将平台 Git 访问与 SPI 假实现装配为具体 Session，确保开箱即用且离线可用。

```mermaid
graph LR
Facade["facade.mbt"] --> UC["app:usecases"]
Facade --> SPI["@spi.*"]
Assembly["assembly.mbt"] --> SPI
Assembly --> Session["session.mbt"]
Session --> Config["SessionConfig"]
Session --> RC["RunControl"]
Error["error.mbt"] --> Facade
```

**图表来源**
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)

**章节来源**
- [facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)

## 性能考虑
- 门面方法复用 Session 持有的提供者，避免每次调用重复创建运行时。
- 每次运行创建独立的取消令牌，避免跨调用污染。
- `search` 与 `rebuild_index` 明确声明零模型、零网络，适合高频检索与索引重建场景。
- `update` 与 `update_incremental` 利用清单/指纹与工作区状态，仅重新生成失效页面，减少不必要的模型调用。
- Sleeper 注入用于重试退避，默认无操作以保证离线测试快速确定；生产装配可替换为阻塞睡眠。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南
- 遇到 `Closed`：确认是否在 `close()` 之后继续调用门面方法；应在不再使用时尽早关闭 Session。
- 遇到 `UseCase(Cancelled)`：检查 `RunControl.cancel` 是否已被取消；可在调用前检查 `is_cancelled()`。
- 遇到 `InvalidInput`：检查装配边界的输入（如子目录路径）是否符合安全规范；可使用 `make_local_source` 进行防御性校验。
- 工作区状态损坏：根据 `WorkspaceStateError` 的诊断信息决定是否需要显式重建；不要静默覆盖。

**章节来源**
- [error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)
- [assembly.mbt:62-87](file://src/api/session/assembly.mbt#L62-L87)
- [state.mbt:78-156](file://src/api/session/state.mbt#L78-L156)

## 结论
Session 门面通过统一的同步接口、严格的关闭与取消检查、以及清晰的错误包装，为上层提供了稳定、可组合、可取消的 Wiki 生成与检索能力。`SessionConfig` 与 `Session::open_default` 降低了默认装配成本，同时保留了通过 `Session::open` 注入真实提供者的灵活性。配合 `RunControl`，调用方可以在不破坏 Session 的前提下观察进度与取消运行。

[本节为总结性内容，不直接分析具体文件]

## 附录：使用示例与最佳实践

### 典型用法：Wiki 生成与更新
- 冷启动生成：
  - 通过 `Session::open_default` 创建默认 Session。
  - 构造 `GenerateOptions`，如需离线则设置 `dry_run`。
  - 构造 `RunControl`，传入进度接收器与取消令牌。
  - 调用 `Session::generate`，处理返回的报告或错误。
- 增量更新：
  - 复用同一 Session。
  - 构造 `UpdateOptions`，必要时设置 `dry_run`。
  - 调用 `Session::update`，处理返回的报告或错误。
- 验证与检索：
  - 调用 `Session::validate` 校验页面结构与链接。
  - 调用 `Session::search` 执行 BM25 检索。
  - 调用 `Session::rebuild_index` 重建索引。
- 生命周期：
  - 在不再需要时调用 `Session::close`，确保取消进行中的运行。
  - 若需重试退避，使用 `Session::with_sleeper` 注入实际睡眠。

```mermaid
sequenceDiagram
participant App as "应用代码"
participant Sess as "Session"
participant RC as "RunControl"
participant UC as "用例层"
App->>Sess : "open_default(...) 或 open(...)"
App->>RC : "make(progress, cancel)"
App->>Sess : "generate(options, rc)"
Sess->>UC : "generate(services, options, run_token)"
UC-->>Sess : "报告或错误"
Sess-->>App : "Result"
App->>Sess : "update(options, rc)"
Sess-->>App : "Result"
App->>Sess : "close()"
```

**图表来源**
- [assembly.mbt:41-60](file://src/api/session/assembly.mbt#L41-L60)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [session.mbt:81-135](file://src/api/session/session.mbt#L81-L135)

**章节来源**
- [assembly.mbt:41-60](file://src/api/session/assembly.mbt#L41-L60)
- [facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [session.mbt:81-135](file://src/api/session/session.mbt#L81-L135)