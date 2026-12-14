# Session 协调机制

<cite>
**本文引用的文件**   
- [src/api/session/lib.mbt](file://src/api/session/lib.mbt)
- [src/api/session/session.mbt](file://src/api/session/session.mbt)
- [src/api/session/facade.mbt](file://src/api/session/facade.mbt)
- [src/api/session/assembly.mbt](file://src/api/session/assembly.mbt)
- [src/api/session/run_control.mbt](file://src/api/session/run_control.mbt)
- [src/api/session/state.mbt](file://src/api/session/state.mbt)
- [src/app/usecases/lib.mbt](file://src/app/usecases/lib.mbt)
- [src/app/usecases/dto.mbt](file://src/app/usecases/dto.mbt)
- [src/cli/main.mbt](file://src/cli/main.mbt)
- [src/cli/assembly.mbt](file://src/cli/assembly.mbt)
- [docs/system-architecture.md](file://docs/system-architecture.md)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与并发特性](#性能与并发特性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：使用模式与最佳实践](#附录使用模式与最佳实践)

## 简介

Session 是 MoonWiki 的运行时协调者。它不实现文档生成、检索或平台 I/O，而是持有以下三类内容：

- **配置对象**：模型名称、Provider、语言、可信网络端点和凭据环境变量名。
- **SPI 适配器实例**：Git 访问、模型 Provider、Embedding Provider。
- **生命周期状态**：是否关闭、当前运行令牌、重试退避 sleeper。

每次调用 `generate`、`update`、`validate`、`search`、`rebuild_index` 或 `update_incremental` 时，Session 复用已注入的 Provider，创建一次性的取消令牌和进度通道，驱动 `app/usecases` 用例，并在结束时清理在途令牌。CLI 负责解析参数、组装真实 Provider 并打开 Session；库调用方也可以直接构造 `Session`，从而避免全局单例和重复启动运行时。

## 项目结构

Session 相关代码集中在 `api/session`，并通过 `app/usecases` 与 `cli` 协作。

```mermaid
graph TB
CLI["cli<br/>参数解析与命令调度"] --> API["api/session<br/>Session 门面与装配"]
API --> UC["app/usecases<br/>generate / update / validate / search / index"]
UC --> SPI["公共 SPI<br/>GitAccess / ModelProvider / EmbeddingProvider"]
API --> SPI
API --> STATE["持久化状态 schema<br/>state.json v1"]
CLI --> API
```

**图表来源**   
- [src/cli/main.mbt:15-50](file://src/cli/main.mbt#L15-L50)
- [src/cli/assembly.mbt:319-416](file://src/cli/assembly.mbt#L319-L416)
- [src/api/session/lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [src/api/session/assembly.mbt:1-20](file://src/api/session/assembly.mbt#L1-L20)
- [src/app/usecases/lib.mbt:1-24](file://src/app/usecases/lib.mbt#L1-L24)
- [src/api/session/state.mbt:1-29](file://src/api/session/state.mbt#L1-L29)

### 模块职责

| 模块 | 主要职责 |
|---|---|
| `session.mbt` | `SessionConfig`、`Session[G, M, E]`、`open`、`close`、`is_closed`、`config`、`with_sleeper` |
| `facade.mbt` | `generate`、`update`、`validate`、`search`、`rebuild_index`、`update_incremental` |
| `assembly.mbt` | `DefaultSession`、`open_default`、默认 Provider 能力、本地 Source 安全装配 |
| `run_control.mbt` | 每运行一次的进度 sink 与取消令牌 |
| `dto.mbt` | `Services`、各用例选项与报告 DTO |
| `state.mbt` | `.moonwiki/state.json` v1 schema、严格 JSON 解码、错误诊断 |
| `cli/assembly.mbt` | 从 CLI 标志构建可信 Provider、Git Access 和 Session |
| `main.mbt` | 进程入口、参数分发和退出码映射 |

**章节来源**   
- [src/api/session/lib.mbt:1-20](file://src/api/session/lib.mbt#L1-L20)
- [src/api/session/session.mbt:1-142](file://src/api/session/session.mbt#L1-L142)
- [src/api/session/facade.mbt:1-234](file://src/api/session/facade.mbt#L1-L234)
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [src/app/usecases/dto.mbt:1-91](file://src/app/usecases/dto.mbt#L1-L91)
- [src/cli/assembly.mbt:1-25](file://src/cli/assembly.mbt#L1-L25)
- [src/cli/main.mbt:1-51](file://src/cli/main.mbt#L1-L51)

## 核心组件

### Session 类型与配置

`SessionConfig` 保存装配时的默认选择：

| 字段 | 含义 |
|---|---|
| `model_name` | 本次装配使用的模型名称 |
| `provider` | Provider 名称 |
| `language` | 输出语言 |
| `base_url` | 可信 Provider 端点，可为空 |
| `token_env` | 凭据环境变量名，不是凭据值 |

`Session::make` 提供向后兼容的三参构造器；`with_network` 以增量方式记录网络装配信息。

**章节来源**   
- [src/api/session/session.mbt:14-61](file://src/api/session/session.mbt#L14-L61)

### Session 运行时结构

`Session[G, M, E]` 是泛型运行时容器：

| 字段 | 作用 |
|---|---|
| `config` | 装配期配置 |
| `git` | Git 访问适配器 |
| `model` | 模型 Provider |
| `embedding` | Embedding Provider |
| `closed` | 共享布尔单元，标记 Session 是否关闭 |
| `run_token` | 共享可选取消令牌，指向当前运行 |
| `sleeper` | 共享重试退避延迟函数 |

使用数组单元存储可变状态，是为了让 MoonBit 的值传递语义下，闭包和副作用仍能存活到下一次方法调用。

**章节来源**   
- [src/api/session/session.mbt:63-79](file://src/api/session/session.mbt#L63-L79)

### RunControl：每运行控制面

`RunControl[P, C]` 携带：

- `progress`：进度事件 sink。
- `cancel`：可取消令牌。

它只描述单次运行，不暴露实验性异步运行时类型。

**章节来源**   
- [src/api/session/run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

### Services：用例层服务容器

`Services[G, M, E, P]` 把四个 SPI 和进度 sink 打包，并额外注入 `sleeper`。用例层通过 `Services::make` 和 `Services::with_sleeper` 构造，不直接依赖具体 Provider 类型。

**章节来源**   
- [src/app/usecases/dto.mbt:20-91](file://src/app/usecases/dto.mbt#L20-L91)

## 架构总览

Session 位于入口层与应用层之间：

- `cli` 只依赖 `api/session`。
- `api/session` 依赖 `app/usecases` 和 SPI。
- `app/usecases` 不依赖具体 platform provider。
- platform 适配层实现 SPI，但不反向依赖 session。

```mermaid
graph TB
subgraph "入口层"
MAIN["cli/main.mbt"]
ASSEMBLY["cli/assembly.mbt"]
end
subgraph "会话层"
SESSION["api/session/session.mbt"]
FACADE["api/session/facade.mbt"]
DEFAULT["api/session/assembly.mbt"]
RUNCTRL["api/session/run_control.mbt"]
end
subgraph "应用层"
SERVICES["app/usecases/dto.mbt"]
USECASES["app/usecases/*"]
end
subgraph "平台适配层"
GIT["platform/git"]
MODEL["platform/model_*"]
LOCAL["platform/local"]
end
MAIN --> ASSEMBLY
ASSEMBLY --> DEFAULT
DEFAULT --> SESSION
SESSION --> FACADE
FACADE --> RUNCTRL
FACADE --> SERVICES
SERVICES --> USECASES
USECASES --> GIT
USECASES --> MODEL
USECASES --> LOCAL
```

**图表来源**   
- [src/cli/main.mbt:15-50](file://src/cli/main.mbt#L15-L50)
- [src/cli/assembly.mbt:319-416](file://src/cli/assembly.mbt#L319-L416)
- [src/api/session/assembly.mbt:1-20](file://src/api/session/assembly.mbt#L1-L20)
- [src/api/session/session.mbt:81-114](file://src/api/session/session.mbt#L81-L114)
- [src/api/session/facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [src/app/usecases/dto.mbt:20-91](file://src/app/usecases/dto.mbt#L20-L91)
- [docs/system-architecture.md:124-168](file://docs/system-architecture.md#L124-L168)

## 详细组件分析

### Session 生命周期

#### 打开 Session

`Session::open` 接收配置和三个 Provider，初始化：

- 关闭标志为 `false`。
- 当前运行令牌为 `None`。
- 默认 sleeper 为空操作，使离线测试保持瞬时确定。

`Session::open_default` 则装配 `platform/git` 的 `GitCliAccess` 和两个 Recording SPI fake，适合 dry-run 或零网络路径。

```mermaid
flowchart TD
START(["打开 Session"]) --> OPEN["Session::open(config, git, model, embedding)"]
OPEN --> INIT_CLOSED["关闭标志 = false"]
INIT_CLOSED --> INIT_TOKEN["当前运行令牌 = None"]
INIT_TOKEN --> INIT_SLEEPER["默认重试 sleeper = 空操作"]
INIT_SLEEPER --> READY(["Session 就绪"])
```

**图表来源**   
- [src/api/session/session.mbt:81-99](file://src/api/session/session.mbt#L81-L99)
- [src/api/session/assembly.mbt:41-60](file://src/api/session/assembly.mbt#L41-L60)

#### 安装重试 Sleeper

`Session::with_sleeper` 将真实的阻塞延迟函数写入共享 sleeper 单元。真实 CLI 路径在打开 Session 后调用该接口，使 `app/**` 层仍然不直接读取时钟或阻塞。

**章节来源**   
- [src/api/session/session.mbt:101-114](file://src/api/session/session.mbt#L101-L114)
- [src/cli/assembly.mbt:391-393](file://src/cli/assembly.mbt#L391-L393)
- [src/cli/assembly.mbt:497-498](file://src/cli/assembly.mbt#L497-L498)

#### 关闭 Session

`close` 是幂等的：

1. 若已关闭，直接返回。
2. 将关闭标志置为 `true`。
3. 若存在当前运行令牌，调用其 `cancel()`。

此后所有 facade 方法都会先检查 `is_closed()`，并返回 `SessionError::Closed`。

```mermaid
flowchart TD
CLOSE(["Session::close"]) --> CHECK{"已关闭?"}
CHECK --> |是| RETURN(["直接返回"])
CHECK --> |否| SET["设置关闭标志"]
SET --> TOKEN{"存在运行令牌?"}
TOKEN --> |是| CANCEL["取消当前运行"]
TOKEN --> |否| DONE(["结束"])
CANCEL --> DONE
```

**图表来源**   
- [src/api/session/session.mbt:116-135](file://src/api/session/session.mbt#L116-L135)

### 运行时装配顺序

CLI 的真实装配顺序如下：

1. 解析用户级可信配置和项目仓库白名单配置。
2. 解析价格表，仅用于成本估算。
3. 校验输入目标、source、subdir 和分支标签。
4. 构建 Git Access。
5. 构造 `SessionConfig`，并记录 `base_url` 与 `token_env`。
6. 根据 dry-run 选择离线 Provider 或真实 Model Dispatcher。
7. 打开 Session。
8. 非 dry-run 路径注入真实 sleeper。
9. 执行用例。
10. 调用 `close_session` 释放资源。

```mermaid
sequenceDiagram
participant CLI as "cli/assembly.mbt"
participant API as "api/session"
participant SESSION as "Session"
participant FACADE as "facade.mbt"
participant UC as "app/usecases"
CLI->>API : 构建 GitAccess 与 ProviderSettings
CLI->>SESSION : open(SessionConfig, git, model, embedding)
CLI->>SESSION : with_sleeper(真实延迟函数)
CLI->>FACADE : generate/update/...
FACADE->>SESSION : is_closed()
FACADE->>UC : Services : : make + with_sleeper
UC-->>FACADE : 用例结果
FACADE->>SESSION : 清除当前运行令牌
CLI->>SESSION : close()
```

**图表来源**   
- [src/cli/assembly.mbt:319-416](file://src/cli/assembly.mbt#L319-L416)
- [src/cli/assembly.mbt:424-524](file://src/cli/assembly.mbt#L424-L524)
- [src/api/session/facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [src/app/usecases/dto.mbt:43-91](file://src/app/usecases/dto.mbt#L43-L91)

### Facade 调用流程

每个 facade 方法遵循相同模板：

1. 检查 Session 是否关闭。
2. 检查传入的 `RunControl.cancel` 是否已取消。
3. 创建新的 `FakeCancellationToken`。
4. 写入 `self.run_token`。
5. 注册回调：当外部取消时取消运行令牌。
6. 构造 `Services`，注入 git、model、embedding、progress 和 sleeper。
7. 调用对应用例函数。
8. 释放取消回调。
9. 清空 `run_token`。
10. 将用例错误包装为 `SessionError::UseCase`。

```mermaid
flowchart TD
ENTRY(["Facade 入口"]) --> CLOSED{"Session 已关闭?"}
CLOSED --> |是| ERR_CLOSED["返回 Closed 错误"]
CLOSED --> |否| CANCELLED{"外部取消?"}
CANCELLED --> |是| ERR_CANCEL["返回 UseCase(Cancelled)"]
CANCELLED --> |否| NEW_TOKEN["创建运行令牌"]
NEW_TOKEN --> STORE["写入 run_token"]
STORE --> REG["注册外部取消回调"]
REG --> SERVICES["构造 Services"]
SERVICES --> RUN["调用 app/usecases"]
RUN --> CLEANUP["释放回调并清空 run_token"]
CLEANUP --> RESULT(["返回用例结果或包装错误"])
```

**图表来源**   
- [src/api/session/facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [src/api/session/facade.mbt:53-88](file://src/api/session/facade.mbt#L53-L88)
- [src/api/session/facade.mbt:90-120](file://src/api/session/facade.mbt#L90-L120)
- [src/api/session/facade.mbt:122-157](file://src/api/session/facade.mbt#L122-L157)
- [src/api/session/facade.mbt:159-195](file://src/api/session/facade.mbt#L159-L195)
- [src/api/session/facade.mbt:197-233](file://src/api/session/facade.mbt#L197-L233)

### 配置验证与安全边界

配置验证分为三层：

| 层级 | 验证内容 |
|---|---|
| CLI 层 | 必填 model、base-url、timeout、Azure api-version 等 |
| 信任域层 | 仓库配置只接受安全白名单；provider、base_url、proxy、CA、token-env 来自可信来源 |
| SPI 装配层 | Provider 构造不发起网络；credential 只记录环境变量名 |

`SessionConfig::with_network` 只记录 `base_url` 和 `token_env` 的名称，不保存凭据值。CLI 中 `--token-env` 表示“从哪个环境变量读取凭据”，而不是把凭据本身放入命令行或日志。

**章节来源**   
- [src/cli/assembly.mbt:27-94](file://src/cli/assembly.mbt#L27-L94)
- [src/cli/assembly.mbt:96-125](file://src/cli/assembly.mbt#L96-L125)
- [src/cli/assembly.mbt:156-243](file://src/cli/assembly.mbt#L156-L243)
- [src/api/session/session.mbt:14-61](file://src/api/session/session.mbt#L14-L61)

### 持久化状态与 Session 的关系

Session 本身不直接读写 `.moonwiki/state.json`；但 CLI 的 `update` 路径会在工作区恢复之后，由持久化 runner 读取 state v1，再驱动 Session 的 `update` 或 `update_incremental`。

`state.mbt` 定义：

- schema version。
- prompt version。
- index schema。
- 最大 JSON 嵌套深度。
- 身份 token 长度上限。
- 严格 JSON 解码器。
- 页面 provenance 结构。
- 损坏状态的诊断和重建引导。

**章节来源**   
- [src/api/session/state.mbt:1-29](file://src/api/session/state.mbt#L1-L29)
- [src/api/session/state.mbt:30-156](file://src/api/session/state.mbt#L30-L156)
- [src/api/session/state.mbt:716-783](file://src/api/session/state.mbt#L716-L783)
- [src/cli/assembly.mbt:418-524](file://src/cli/assembly.mbt#L418-L524)

## 依赖关系分析

```mermaid
classDiagram
class Session {
+config : SessionConfig
+git : G
+model : M
+embedding : E
+closed : Array[Bool]
+run_token : Array[FakeCancellationToken?]
+sleeper : Array[(Int64) -> Unit]
+open(config, git, model, embedding)
+with_sleeper(sleeper)
+is_closed() Bool
+close() Unit
+config() SessionConfig
}
class RunControl {
+progress : P
+cancel : C
+make(progress, cancel)
+progress() P
+cancel() C
}
class Services {
+git : G
+model : M
+embedding : E
+progress : P
+sleeper : (Int64) -> Unit
+make(git, model, embedding, progress)
+with_sleeper(sleeper)
+sleep(delay_ms)
}
class SessionConfig {
+model_name : String
+provider : String
+language : String
+base_url : String?
+token_env : String?
+make(model_name, provider, language)
+with_network(base_url, token_env)
}
Session --> SessionConfig : "持有"
Session --> RunControl : "消费"
Session --> Services : "构造"
Services --> Session : "由 facade 注入"
```

**图表来源**   
- [src/api/session/session.mbt:26-142](file://src/api/session/session.mbt#L26-L142)
- [src/api/session/run_control.mbt:8-31](file://src/api/session/run_control.mbt#L8-L31)
- [src/app/usecases/dto.mbt:20-91](file://src/app/usecases/dto.mbt#L20-L91)

### 依赖方向约束

- `core` 不依赖 `app`、`api`、`cli`、`platform`。
- `app` 只依赖 `core` 和注入的能力。
- `cli` 只调用 `api`。
- `api` 是唯一默认装配根。
- `local` 的 FS、Process、HTTP 是内部实现细节，不形成稳定公共 Port。

**章节来源**   
- [docs/system-architecture.md:124-168](file://docs/system-architecture.md#L124-L168)

## 性能与并发特性

### 线程安全保证

Session 的可变状态全部放在数组单元中：

- `closed`：防止对已关闭 Session 启动新工作。
- `run_token`：记录当前运行令牌，供 `close` 取消。
- `sleeper`：允许替换重试延迟函数。

这些单元在 MoonBit 值传递语义下仍可被后续方法修改，因此不需要显式锁来保护 Session 自身字段。

### 并发访问控制

| 场景 | 行为 |
|---|---|
| 同一 workspace 写操作 | 由 OS 锁和工作区事务保护 |
| 不同 workspace | 可并发，但不承诺跨进程共享预算或 Provider 限流 |
| 外部取消 | 通过 `RunControl.cancel` 取消当前运行 |
| `Session::close` | 停止新工作并取消在途运行 |
| 已关闭 Session | 所有 facade 立即返回 `Closed` |

### 资源清理机制

每次 facade 调用结束后：

1. 释放取消回调。
2. 清空 `run_token`。
3. 用例完成后，CLI 调用 `close_session`。
4. `close` 幂等，不会重复取消。

**章节来源**   
- [src/api/session/session.mbt:63-135](file://src/api/session/session.mbt#L63-L135)
- [src/api/session/facade.mbt:17-51](file://src/api/session/facade.mbt#L17-L51)
- [docs/system-architecture.md:203-212](file://docs/system-architecture.md#L203-L212)

## 故障排查指南

### 常见错误来源

| 错误现象 | 可能原因 | 处理建议 |
|---|---|---|
| `SessionError::Closed` | 在 `close` 之后继续调用 facade | 确保 Session 生命周期覆盖整个运行，不要在关闭后复用 |
| `UseCase(Cancelled)` | 外部 `RunControl.cancel` 已触发 | 检查上层取消逻辑或 Ctrl-C 信号 |
| `InvalidInput` | 子目录不安全、state 损坏、配置缺失 | 查看错误消息中的重建引导 |
| `FutureSchemaVersion` | state.json 版本高于当前构建支持 | 升级工具或重建索引与工作区状态 |
| `HashMismatch` | state.json 内容与摘要不一致 | 不要静默覆盖，按重建路径修复 |
| 模型调用失败 | Provider、base_url、token_env 或网络不可用 | 检查 CLI 参数、用户级可信配置和环境变量名 |

### State 损坏的处理策略

`workspace_state_error_to_session` 会把 state 解码错误转换为 `InvalidInput`，并附带重建指导。损坏或未来 major 的 state 不会被静默改写。

**章节来源**   
- [src/api/session/state.mbt:78-156](file://src/api/session/state.mbt#L78-L156)
- [src/api/session/facade.mbt:31-36](file://src/api/session/facade.mbt#L31-L36)
- [src/cli/assembly.mbt:350-357](file://src/cli/assembly.mbt#L350-L357)

## 结论

Session 的核心价值在于把“长生命周期运行时”和“短生命周期运行”解耦：

- 配置、Provider 和 SPI 属于 Session。
- 进度、取消、预算、计划、发布事务属于用例层。
- CLI 负责可信装配和退出码。
- Platform 适配层只实现 SPI。

这种设计避免了全局单例、重复启动运行时和隐式网络调用，同时让库调用方能够注入测试替身、自定义 Provider 和真实 sleep 策略。

## 附录：使用模式与最佳实践

### 推荐用法

1. **CLI 用户**  
   通过 `mw generate`、`mw update`、`mw validate`、`mw search`、`mw index rebuild` 等命令进入，无需手动管理 Session。

2. **库调用方**  
   - 使用 `Session::open` 注入 Git、Model、Embedding。
   - 使用 `Session::with_sleeper` 注入真实重试延迟。
   - 使用 `RunControl::make` 传入进度和取消令牌。
   - 调用 `generate`、`update`、`validate`、`search`、`rebuild_index`、`update_incremental`。
   - 使用完调用 `close`。

3. **dry-run 模式**  
   使用离线 Model 和 Embedding fake，仍可使用真实 Git Access 获取快照。

4. **测试模式**  
   使用 `RecordingModelProvider` 和 `RecordingEmbeddingProvider`，避免真实网络。

### 最佳实践

| 实践 | 原因 |
|---|---|
| 始终调用 `close` | 停止新工作并取消在途运行 |
| 不在已关闭 Session 上调用 facade | 会返回 `Closed` 错误 |
| 把取消令牌交给 `RunControl` | 支持外部中断而不销毁 Session |
| 不在用例层读取时钟 | 通过 `Services::sleep` 注入延迟 |
| 不在仓库配置中放置 provider、base_url、token_env | 会被信任域过滤 |
| 不泄露凭据值 | 只记录环境变量名 |
| 不假设跨进程共享预算 | 每个 Session 拥有独立运行时 |
| 不依赖未实现的默认模型 | 真实运行必须显式指定 model |

**章节来源**   
- [src/api/session/session.mbt:81-142](file://src/api/session/session.mbt#L81-L142)
- [src/api/session/facade.mbt:17-233](file://src/api/session/facade.mbt#L17-L233)
- [src/api/session/assembly.mbt:1-87](file://src/api/session/assembly.mbt#L1-L87)
- [src/app/usecases/dto.mbt:20-91](file://src/app/usecases/dto.mbt#L20-L91)
- [src/cli/assembly.mbt:1-25](file://src/cli/assembly.mbt#L1-L25)
- [docs/system-architecture.md:203-212](file://docs/system-architecture.md#L203-L212)