# Session API 参考

<cite>
**本文引用的文件**   
- [src/api/session/lib.mbt](file://src/api/session/lib.mbt)
- [src/api/session/session.mbt](file://src/api/session/session.mbt)
- [src/api/session/facade.mbt](file://src/api/session/facade.mbt)
- [src/api/session/run_control.mbt](file://src/api/session/run_control.mbt)
- [src/api/session/error.mbt](file://src/api/session/error.mbt)
- [src/api/session/assembly.mbt](file://src/api/session/assembly.mbt)
- [src/api/session/state.mbt](file://src/api/session/state.mbt)
- [src/api/session/workspace_txn.mbt](file://src/api/session/workspace_txn.mbt)
- [src/api/session/accessors.mbt](file://src/api/session/accessors.mbt)
- [src/core/reporting/report.mbt](file://src/core/reporting/report.mbt)
- [src/app/usecases/generate.mbt](file://src/app/usecases/generate.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与使用建议](#性能与使用建议)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介

Session API 是 MoonWiki 的对外入口层，负责管理一次 Wiki 生成、增量更新、校验、检索和索引重建的生命周期。它把“配置”“运行时提供者”“进度与取消”“工作区状态”“发布事务”等职责组合在一起，同时提供同步调用面，避免上层直接依赖异步运行时。

本参考文档聚焦以下目标：

- 说明 `Session` 生命周期、`SessionConfig` 配置项和关闭语义。
- 记录 `generate()`、`update()`、`validate()`、`search()`、`rebuild_index()` 等核心方法的参数、返回值和错误处理。
- 解释 `RunControl` 如何承载每次运行的进度回调和取消令牌。
- 说明持久化状态、恢复策略和发布事务的关系。
- 展示如何通过报告访问器检查每页证据选择结果，包括 `evidence_ids`、`top_k` 和 `budget_chars`。
- 给出初始化、执行操作和处理异常的最佳实践。
- 对比同步接口与异步实现的使用差异。

## 项目结构

`api:session` 包按职责拆分到多个模块：

| 模块 | 主要职责 |
|---|---|
| `lib.mbt` | 声明公共表面，说明每个公开符号所在模块。 |
| `session.mbt` | `SessionConfig`、`Session` 类型、打开、关闭、配置读取和运行令牌。 |
| `facade.mbt` | `generate()`、`update()`、`validate()`、`search()`、`rebuild_index()`、`update_incremental()` 等同步门面。 |
| `run_control.mbt` | 每次运行的进度和取消控制对象。 |
| `error.mbt` | `SessionError` 及其可读消息和机器可读分类。 |
| `assembly.mbt` | 默认装配根，提供 `DefaultSession`、`open_default()` 和本地 Source 构建。 |
| `state.mbt` | 工作区状态 schema v1、严格 JSON 解码、错误映射和页面元数据。 |
| `workspace_txn.mbt` | 发布事务、崩溃恢复观察、提交报告和安全校验。 |
| `accessors.mbt` | 面向 CLI 和外部调用的纯访问器，暴露计划顺序、报告摘要、选项变更器和产物构造方法。 |

```mermaid
graph TB
Lib["lib.mbt<br/>公共表面声明"] --> Session["session.mbt<br/>Session 与 SessionConfig"]
Lib --> Facade["facade.mbt<br/>同步门面方法"]
Lib --> RunControl["run_control.mbt<br/>RunControl"]
Lib --> Error["error.mbt<br/>SessionError"]
Lib --> Assembly["assembly.mbt<br/>默认装配"]
Lib --> State["state.mbt<br/>工作区状态 schema"]
Lib --> Txn["workspace_txn.mbt<br/>发布事务与恢复"]
Lib --> Accessors["accessors.mbt<br/>报告与选项访问器"]
Facade --> Session
Facade --> RunControl
Facade --> Error
Assembly --> Session
Txn --> Error
Txn --> State
Accessors --> Facade
Accessors --> State
```

**图表来源**
- [src/api/session/lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [src/api/session/session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [src/api/session/facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/api/session/error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [src/api/session/state.mbt:1-157](file://src/api/session/state.mbt#L1-L157)
- [src/api/session/workspace_txn.mbt:1-200](file://src/api/session/workspace_txn.mbt#L1-L200)
- [src/api/session/accessors.mbt:1-22](file://src/api/session/accessors.mbt#L1-L22)

**章节来源**
- [src/api/session/lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)

## 核心组件

### Session 与 SessionConfig

`SessionConfig` 保存会话级别的模型名称、提供者、语言和可选的网络端点信息。它不是凭据本身，而是装配时选择的记录，便于诊断和下游代码了解默认选择。

`Session` 持有配置和三个注入提供者：Git、模型和嵌入。它还维护一个关闭标志和一个当前运行的取消令牌。关闭是幂等的；一旦关闭，任何新操作都会返回 `Closed` 错误。

关键行为包括：

- `Session::open()` 不发起网络，也不创建全局单例。
- `Session::with_sleeper()` 可注入重试退避延迟函数。
- `Session::is_closed()` 用于在门面方法中提前拒绝已关闭会话。
- `Session::close()` 会标记关闭并取消进行中的运行令牌。
- `Session::config()` 返回打开时的配置。

```mermaid
classDiagram
class SessionConfig {
+String model_name
+String provider
+String language
+String? base_url
+String? token_env
+make(model_name, provider, language) SessionConfig
+with_network(base_url, token_env) SessionConfig
}
class Session {
-SessionConfig config
-git
-model
-embedding
-closed
-run_token
-sleeper
+open(config, git, model, embedding) Session
+with_sleeper(sleeper) Session
+is_closed() Bool
+close() Unit
+config() SessionConfig
}
class DefaultSession {
}
SessionConfig <.. Session : "持有"
DefaultSession ..|> Session : "具体类型"
```

**图表来源**
- [src/api/session/session.mbt:26-142](file://src/api/session/session.mbt#L26-L142)
- [src/api/session/assembly.mbt:12-60](file://src/api/session/assembly.mbt#L12-L60)

**章节来源**
- [src/api/session/session.mbt:14-142](file://src/api/session/session.mbt#L14-L142)
- [src/api/session/assembly.mbt:12-60](file://src/api/session/assembly.mbt#L12-L60)

### RunControl：进度与取消

`RunControl` 是每次运行的控制对象，包含进度接收器和取消令牌。它不暴露实验性异步运行时类型，只暴露 `progress` 和 `cancel`。

典型用法是：

1. 构造 `RunControl`。
2. 把取消令牌传给门面方法。
3. 在取消回调中停止 UI、日志或外部任务。
4. 门面方法内部会把调用方取消转发给运行级取消令牌。

```mermaid
classDiagram
class RunControl {
+progress
+cancel
+make(progress, cancel) RunControl
+progress() P
+cancel() C
}
```

**图表来源**
- [src/api/session/run_control.mbt:8-31](file://src/api/session/run_control.mbt#L8-L31)

**章节来源**
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

### 错误模型

`SessionError` 是 Session 层的统一错误类型，包含三类错误：

| 错误类型 | 含义 | 典型场景 |
|---|---|---|
| `Closed` | 会话已关闭，拒绝新操作 | 调用 `close()` 后继续调用门面方法 |
| `UseCase` | 底层用例失败，包装 `app:usecases` 错误 | 模型调用失败、计划失败、发布失败 |
| `InvalidInput` | 装配边界输入校验失败 | 路径不安全、空值、发布目标重复 |

`SessionError` 提供人类可读消息和稳定的机器可读分类，便于 CLI 映射退出码。

**章节来源**
- [src/api/session/error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)

## 架构总览

Session 门面是同步调用面，但内部可以驱动异步实现。门面方法遵循统一流程：

1. 检查会话是否关闭。
2. 检查调用方取消令牌是否已取消。
3. 创建运行级取消令牌。
4. 把调用方取消注册到运行级令牌。
5. 组装服务并调用用例。
6. 清理取消注册并清除运行令牌。
7. 把用例结果或错误转换为 `SessionError`。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Facade as "Session 门面"
participant Cancel as "取消令牌"
participant UseCase as "用例实现"
participant Providers as "Git / Model / Embedding"
Caller->>Facade : "调用 generate / update / validate / search / rebuild_index"
Facade->>Facade : "检查 is_closed()"
Facade->>Cancel : "检查 is_cancelled()"
Facade->>Facade : "创建运行级取消令牌"
Facade->>Cancel : "注册 on_cancel"
Facade->>UseCase : "传入 Services 与运行令牌"
UseCase->>Providers : "按需访问 Git / Model / Embedding"
UseCase-->>Facade : "返回结果或 UseCaseError"
Facade-->>Caller : "Result[Report, SessionError]"
```

**图表来源**
- [src/api/session/facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [src/api/session/session.mbt:63-142](file://src/api/session/session.mbt#L63-L142)
- [src/api/session/run_control.mbt:8-31](file://src/api/session/run_control.mbt#L8-L31)

## 详细组件分析

### 同步门面方法

所有门面方法都共享相同的守卫逻辑：先判断会话状态和取消状态，再创建运行令牌、注册取消、调用用例并转换错误。不同方法的区别在于用例约束和返回报告类型。

| 方法 | 用例 | 主要约束 | 返回值 | 网络与模型调用 |
|---|---|---|---|---|
| `Session::generate()` | 冷启动生成 | Git、Model | `GenerateReport` | 可能调用模型和网络 |
| `Session::update()` | 增量更新 | Git、Model | `UpdateReport` | 可能调用模型和网络 |
| `Session::validate()` | 校验生成内容 | 仅进度与取消 | `ValidateReport` | 零模型、零网络 |
| `Session::search()` | BM25 检索 | Git | `SearchReport` | 零模型、零网络 |
| `Session::rebuild_index()` | 重建检索索引 | Git | `IndexReport` | 零模型、零网络 |
| `Session::update_incremental()` | 基于持久状态的增量更新 | Git、Model | `IncrementalUpdateReport` | 可能调用模型和网络 |

#### generate()

`generate()` 执行完整冷启动 Wiki 生成。它复用 `Session` 中已注入的提供者，而不是为每次调用重新创建运行时。`options.dry_run` 可返回计划和覆盖率而不真正调用模型。

调用流程如下：

```mermaid
flowchart TD
Start["进入 Session::generate()"] --> CheckClosed{"会话已关闭？"}
CheckClosed --> |是| ReturnClosed["返回 Closed 错误"]
CheckClosed --> |否| CheckCancel{"调用方已取消？"}
CheckCancel --> |是| ReturnCancelled["返回 UseCase(Cancelled)"]
CheckCancel --> |否| CreateToken["创建运行级取消令牌"]
CreateToken --> Register["注册调用方取消到运行令牌"]
Register --> BuildServices["组装 Services"]
BuildServices --> CallUseCase["调用用例 generate()"]
CallUseCase --> Cleanup["清理取消注册并清除运行令牌"]
Cleanup --> MapResult{"用例成功？"}
MapResult --> |是| ReturnOk["返回 GenerateReport"]
MapResult --> |否| ReturnErr["返回 UseCase(UseCaseError)"]
```

**图表来源**
- [src/api/session/facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)

**章节来源**
- [src/api/session/facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)

#### update()

`update()` 执行增量更新。只有清单或指纹失效的页面会被重新生成。`options.base.dry_run` 可在调用模型前短路。

它与 `generate()` 的主要差异是输入选项、用例和返回报告类型，但生命周期、取消和错误处理保持一致。

**章节来源**
- [src/api/session/facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)

#### validate()

`validate()` 校验生成的 Wiki 页面，包括 Markdown 结构和内部链接。当提供快照和证据时，还会校验引用。该方法不调用模型，也不发起网络。

**章节来源**
- [src/api/session/facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)

#### search()

`search()` 对快照的分块索引执行 BM25 检索。每次调用都会从当前快照重建索引，不调用模型，也不发起网络。

**章节来源**
- [src/api/session/facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)

#### rebuild_index()

`rebuild_index()` 从当前快照重建 BM25 分块索引和清单。它不会调用模型，也不会推进页面生成的发布状态。

**章节来源**
- [src/api/session/facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)

#### update_incremental()

`update_incremental()` 是基于持久工作区状态证明的增量更新。只有依赖哈希或生成指纹变化的页面会被重新生成，其他页面保持原样。除非设置强制选项，否则手动编辑会被保留。

**章节来源**
- [src/api/session/facade.mbt:197-234](file://src/api/session/facade.mbt#L197-L234)

### 报告访问器与证据状态

`accessors.mbt` 是 Session 层与 CLI 之间的纯访问层。它不直接导入业务核心，而是通过类型别名和薄封装暴露用例 DTO、报告摘要、预算与范围选项变更器、Mermaid 校验、凭证掩码、定价表和环境诊断能力。

对于生成报告，调用方应优先使用这些访问器，而不是直接解析内部结构。例如：

- `plan_page_ids(report)` 返回计划顺序中的页面 ID，导航顺序由计划决定，而不是 DAG 完成顺序。
- `generate_snapshot_commit(report)` 返回快照提交，本地目录返回 `None`。
- `report_json(report)` 返回 `core:reporting` 渲染的 `report.json` 字符串；dry run 返回 `None`。
- `generate_sensitive_scan(report)` 返回敏感扫描总数和按类别计数；dry run 返回 `None`。
- `coverage_artifacts(options, report)` 生成 `wiki/coverage.json`、`wiki/coverage.md` 和 `.moonwiki/scope.json`。
- `incremental_report_json(report)` 返回增量更新的 `report.json`。

**更新** 生成报告现在还可以暴露每页证据选择结果。用例在生成成功后为每页构造 `PageEvidence`，并把所选证据 ID、实际使用的 top-K 上限和字符预算写入报告。调用方可通过 `GenerateReport.pages().evidence()` 获取该列表，再通过每条记录的访问器读取证据 ID、top-K 和字符预算。

证据记录具有以下特性：

| 字段 | 类型 | 含义 |
|---|---|---|
| `page_id` | `String` | 页面稳定标识。 |
| `evidence_ids` | `Array[String]` | 页面上下文包实际包含的证据 ID，已排序并去重。 |
| `top_k` | `Int32` | 页面选择器的 top-K 上限；未记录时为 `0`。 |
| `budget_chars` | `Int32` | 页面选择器的字符预算；未记录时为 `0`。 |

`PageEvidence::make()` 会校验页面 ID 形状和证据 ID 文本，并对证据 ID 排序去重。`PageEvidence::with_budget()` 要求 `top_k` 和 `budget_chars` 均为正数，否则返回报告错误。`PageReport::with_page_evidence()` 会按页面 ID 排序并拒绝重复页面。

用例只在成功生成的页面中附加证据记录；失败页面没有产出，因此不产生对应证据条目。如果页面的 `evidence_top_k` 和 `evidence_budget_chars` 都为正，则把实际预算写入证据记录；否则保留默认值。

```mermaid
flowchart TD
Generate["用例 generate()"] --> Success{"页面生成成功？"}
Success --> |否| Skip["跳过该页面证据"]
Success --> |是| Make["构造 PageEvidence(page_id, evidence_ids)"]
Make --> Budget{"top_k 和 budget_chars 为正？"}
Budget --> |是| Attach["with_budget(top_k, budget_chars)"]
Budget --> |否| Keep["保留默认预算"]
Attach --> Append["加入 PageReport.evidence"]
Keep --> Append
Append --> Report["GenerateReport 暴露 pages().evidence()"]
```

**图表来源**
- [src/app/usecases/generate.mbt:2064-2095](file://src/app/usecases/generate.mbt#L2064-L2095)
- [src/core/reporting/report.mbt:351-429](file://src/core/reporting/report.mbt#L351-L429)
- [src/core/reporting/report.mbt:508-533](file://src/core/reporting/report.mbt#L508-L533)

**章节来源**
- [src/api/session/accessors.mbt:23-125](file://src/api/session/accessors.mbt#L23-L125)
- [src/api/session/accessors.mbt:295-471](file://src/api/session/accessors.mbt#L295-L471)
- [src/api/session/accessors.mbt:550-597](file://src/api/session/accessors.mbt#L550-L597)
- [src/api/session/accessors.mbt:625-859](file://src/api/session/accessors.mbt#L625-L859)
- [src/core/reporting/report.mbt:351-429](file://src/core/reporting/report.mbt#L351-L429)
- [src/core/reporting/report.mbt:508-533](file://src/core/reporting/report.mbt#L508-L533)
- [src/app/usecases/generate.mbt:2064-2095](file://src/app/usecases/generate.mbt#L2064-L2095)

### 默认装配与本地 Source

`assembly.mbt` 提供默认装配根。默认会话使用平台 Git 访问和离线 SPI 假实现。如果未提供脚本响应，真实模型调用会暴露资源耗尽错误，因此默认会话适合 `dry_run` 以及零模型操作。

`make_local_source()` 在装配边界构建安全的本地 Source：先做路径规范化与安全校验，再把结果交给 SPI 的 `Source::make_local`。

**章节来源**
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)

### 工作区状态 schema v1

`state.mbt` 定义持久化工作区状态的 schema v1。它负责：

- 定义状态文件相对路径。
- 定义受支持的 schema 主版本。
- 定义页面协议版本和索引 schema 版本。
- 定义严格 JSON 解析器。
- 定义状态错误类型和人类可读消息。
- 定义页面、依赖和状态结构。
- 把状态错误映射到会话错误，要求显式重建。

状态文件是提交产物，必须具有确定性键顺序、排序后的页面和依赖、LF 换行、无绝对路径、无时间戳、无运行 ID、无令牌。未知字段在解码时被忽略，但未知主版本会报错，不会静默重写。

```mermaid
erDiagram
WORKSPACE_STATE {
int32 schema_version
string? commit
string snapshot_id
string? last_complete_commit
bool complete
string plan_hash
string generation_policy_hash
string prompt_version
int32 index_schema
}
WORKSPACE_STATE_PAGE {
string page_id
enum status
string? source_commit
string? last_generated_hash
string? observed_hash
string? generation_fingerprint
bool pending_regeneration
string? summary_hash
}
WORKSPACE_STATE_DEPENDENCY {
string path
string hash
}
WORKSPACE_STATE ||--o{ WORKSPACE_STATE_PAGE : "包含"
WORKSPACE_STATE_PAGE ||--o{ WORKSPACE_STATE_DEPENDENCY : "声明"
```

**图表来源**
- [src/api/session/state.mbt:719-783](file://src/api/session/state.mbt#L719-L783)

**章节来源**
- [src/api/session/state.mbt:1-157](file://src/api/session/state.mbt#L1-L157)
- [src/api/session/state.mbt:719-783](file://src/api/session/state.mbt#L719-L783)

### 发布事务与崩溃恢复

`workspace_txn.mbt` 负责两件事：

1. 恢复工作区：观察发布日志，应用纯恢复策略，并通过持久事务执行恢复。
2. 提交生成产物：通过事务目录、暂存区、备份区和日志完成原子发布。

发布事务保证：

- 旧版本始终完整，或在新版本不可用时保留现场。
- 被杀死的进程不会留下半写文件。
- 下次恢复或发布会完成或回滚未完成的事务。
- 终端标记最后应用，例如生成发布的 `.moonwiki/state.json`。

恢复过程分为观察、规划、执行三个阶段：

```mermaid
flowchart TD
Observe["观察发布日志和工作区"] --> Plan["根据证据计算恢复策略"]
Plan --> Execute["在工作区锁下执行恢复"]
Execute --> Report["生成 WorkspaceRecovery 视图"]
Report --> Warnings{"存在警告？"}
Warnings --> |是| Surface["向调用方输出警告"]
Warnings --> |否| Done["恢复完成"]
```

**图表来源**
- [src/api/session/workspace_txn.mbt:1-60](file://src/api/session/workspace_txn.mbt#L1-L60)
- [src/api/session/workspace_txn.mbt:623-660](file://src/api/session/workspace_txn.mbt#L623-L660)
- [src/api/session/workspace_txn.mbt:750-800](file://src/api/session/workspace_txn.mbt#L750-L800)

**章节来源**
- [src/api/session/workspace_txn.mbt:1-200](file://src/api/session/workspace_txn.mbt#L1-L200)
- [src/api/session/workspace_txn.mbt:623-660](file://src/api/session/workspace_txn.mbt#L623-L660)
- [src/api/session/workspace_txn.mbt:750-800](file://src/api/session/workspace_txn.mbt#L750-L800)

## 依赖关系分析

Session 门面依赖用例层、SPI 提供者和平台层。它的泛型设计让调用方可以注入 Git、模型和嵌入适配器，也可以替换为测试假实现。

```mermaid
graph TB
Session["Session[G, M, E]"] --> Facade["facade.mbt"]
Facade --> UseCases["app:usecases"]
Facade --> Spi["spi.GitAccess / spi.ModelProvider / spi.EmbeddingProvider"]
Facade --> RunControl["RunControl[P, C]"]
Facade --> Error["SessionError"]
Assembly["assembly.mbt"] --> Session
Assembly --> Git["platform:git"]
Assembly --> Local["platform:local"]
Txn["workspace_txn.mbt"] --> Local
Txn --> Runner["app:runner"]
State["state.mbt"] --> Runner
Accessors["accessors.mbt"] --> UseCases
Accessors --> Reporting["core:reporting"]
```

**图表来源**
- [src/api/session/facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [src/api/session/workspace_txn.mbt:1-60](file://src/api/session/workspace_txn.mbt#L1-L60)
- [src/api/session/state.mbt:1-29](file://src/api/session/state.mbt#L1-L29)
- [src/api/session/accessors.mbt:1-22](file://src/api/session/accessors.mbt#L1-L22)

**章节来源**
- [src/api/session/facade.mbt:1-16](file://src/api/session/facade.mbt#L1-L16)
- [src/api/session/assembly.mbt:1-11](file://src/api/session/assembly.mbt#L1-L11)

## 性能与使用建议

### 初始化建议

- 优先使用 `Session::open_default()` 快速获得默认会话。
- 需要真实模型或嵌入能力时，通过 `Session::open()` 注入自定义提供者。
- 需要重试退避延迟时，使用 `Session::with_sleeper()` 注入阻塞睡眠函数。
- 不要为每次调用创建新的 `Session`；应复用会话以复用提供者。

### 取消与并发

- 每次调用都应构造独立的 `RunControl`。
- 如果调用方取消，门面方法会在用例开始前短路，或在运行期间转发取消。
- 调用 `Session::close()` 会停止接受新工作并取消进行中的运行。
- 不要在已关闭的 `Session` 上继续调用门面方法。

### 零模型操作

`validate()`、`search()` 和 `rebuild_index()` 不调用模型，也不发起网络。它们适合在 CI、预检和索引维护中使用。

### 增量更新

- 使用 `update()` 进行基于清单和指纹的增量更新。
- 使用 `update_incremental()` 基于持久状态证明进行更细粒度的增量更新。
- 如果工作区状态损坏或无法识别，应提示用户显式重建。

### 发布与事务

- 生成发布以状态文件作为终端标记。
- 索引重建以索引清单作为终端标记，且不修改页面生成状态。
- 发布失败时应查看 `GenerationPublishReport` 中的恢复结果和警告。

### 证据结果检查

生成完成后，可通过 `GenerateReport.pages().evidence()` 检查每页证据选择结果：

1. 遍历 `pages().evidence()`。
2. 使用 `page_id()` 匹配目标页面。
3. 使用 `evidence_ids()` 检查所选证据 ID。
4. 使用 `top_k()` 检查实际使用的 top-K 上限。
5. 使用 `budget_chars()` 检查实际使用的字符预算。
6. 如果某页没有证据记录，说明该页未成功生成或未附加证据。
7. 如果 `top_k()` 或 `budget_chars()` 为 `0`，说明用例没有记录有效预算。

证据 ID 列表已排序并去重；`top_k` 和 `budget_chars` 在未记录时返回 `0`。调用方不应假设所有页面都有非零预算，而应根据返回值决定是否记录告警或调试信息。

**章节来源**
- [src/core/reporting/report.mbt:351-429](file://src/core/reporting/report.mbt#L351-L429)
- [src/app/usecases/generate.mbt:2064-2095](file://src/app/usecases/generate.mbt#L2064-L2095)

## 故障排查指南

### 常见错误与处理

| 错误 | 原因 | 建议处理方式 |
|---|---|---|
| `SessionError.Closed` | 在 `close()` 之后继续调用 | 检查 `is_closed()`，或在使用前确保会话未关闭 |
| `SessionError.InvalidInput` | 路径不安全、空值、发布目标重复、状态目标不在制品中 | 检查输入路径、去重、确认状态目标属于制品列表 |
| `SessionError.UseCase` | 底层用例失败 | 查看包装的 `UseCaseError` 消息和分类 |
| 工作区状态损坏 | JSON 无效、schema 版本不受支持、哈希不匹配 | 提示用户显式重建，不要静默覆盖 |
| 发布事务中断 | 进程被杀死或 IO 失败 | 下次运行会自动恢复；检查 `WorkspaceRecoveryOutcome` |

### 状态错误诊断

状态解码器不会 panic，也不会重写无法理解的文件。它会返回明确的错误类型，例如无效 JSON、缺少 schema 版本、未来 schema 版本、无效字段或哈希不匹配。这些错误最终会映射为 `InvalidInput`，并要求用户显式重建。

### 恢复诊断

恢复过程会记录观察到的里程碑、证据、计划动作、实际结果和警告。如果计划动作与实际事务结果不一致，会输出警告，并以事务结果为准。

### 证据结果诊断

如果生成报告缺少预期页面的证据记录，应先确认页面是否成功生成。失败页面不会出现在 `pages().evidence()` 中。如果证据记录存在但 `top_k()` 或 `budget_chars()` 为 `0`，说明用例没有记录有效预算。如果 `evidence_ids()` 为空，说明页面上下文包没有选中任何证据 ID。

**章节来源**
- [src/api/session/error.mbt:1-38](file://src/api/session/error.mbt#L1-L38)
- [src/api/session/state.mbt:78-157](file://src/api/session/state.mbt#L78-L157)
- [src/api/session/workspace_txn.mbt:100-200](file://src/api/session/workspace_txn.mbt#L100-L200)
- [src/api/session/workspace_txn.mbt:481-660](file://src/api/session/workspace_txn.mbt#L481-L660)
- [src/core/reporting/report.mbt:351-429](file://src/core/reporting/report.mbt#L351-L429)

## 结论

Session API 通过 `Session`、`RunControl`、`SessionError`、默认装配、工作区状态、发布事务和报告访问器，提供了完整的 Wiki 生成与检索生命周期管理。门面方法统一了关闭检查、取消传播、运行令牌管理和错误转换，使同步调用面既安全又易于理解。

最佳实践包括：

- 复用 `Session`，避免重复创建提供者。
- 为每次运行构造独立 `RunControl`。
- 在关闭会话前等待进行中的运行结束。
- 对零模型操作优先使用 `validate()`、`search()` 和 `rebuild_index()`。
- 对增量场景使用 `update()` 或 `update_incremental()`。
- 对发布失败和状态损坏采用显式重建策略。
- 通过 `SessionError` 的分类和消息区分用户输入错误、用例错误和会话生命周期错误。
- 通过 `accessors.mbt` 访问报告、选项和产物，而不是直接依赖内部结构。
- 通过 `GenerateReport.pages().evidence()` 检查每页的 `evidence_ids`、`top_k` 和 `budget_chars`，并根据是否为 `0` 调整诊断逻辑。