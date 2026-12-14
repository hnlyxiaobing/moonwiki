# SPI 错误处理

<cite>
**本文引用的文件**
- [src/api/spi/error.mbt](file://src/api/spi/error.mbt)
- [src/api/spi/pkg.generated.mbti](file://src/api/spi/pkg.generated.mbti)
- [src/app/usecases/error.mbt](file://src/app/usecases/error.mbt)
- [src/app/runner/error.mbt](file://src/app/runner/error.mbt)
- [src/cli/exit_codes.mbt](file://src/cli/exit_codes.mbt)
- [src/platform/git/git_access.mbt](file://src/platform/git/git_access.mbt)
- [docs/tasks/M0-contract-spi-000/task.md](file://docs/tasks/M0-contract-spi-000/task.md)
- [docs/tasks/M0-contract-spi-000/review.md](file://docs/tasks/M0-contract-spi-000/review.md)
- [docs/tasks/M1-contract-spi-002/review.md](file://docs/tasks/M1-contract-spi-002/review.md)
- [docs/icr-gitaccess-cancel.md](file://docs/icr-gitaccess-cancel.md)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与可靠性考量](#性能与可靠性考量)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：错误分类与退出码速查](#附录错误分类与退出码速查)

## 引言

SPI 错误处理围绕单一错误类型 `SpiError` 展开。所有外部可插拔接口，包括 Git、模型、嵌入和进度事件写入，都通过 `Result[T, SpiError]` 表达预期失败；生产代码不在 SPI 层使用 `abort`、`panic` 或空成功响应掩盖问题。

本文说明以下目标：

- 解释 `SpiError` 各变体的错误场景与分类原则。
- 说明错误消息的格式化规范和安全要求。
- 描述错误从 SPI 到用例、运行器、会话门面和 CLI 的传播路径。
- 总结取消、降级、重试边界、日志记录与诊断建议。
- 给出最佳实践和常见陷阱，帮助调用方正确消费 SPI 错误。

## 项目结构

SPI 错误定义位于 `src/api/spi`，并通过生成的公共契约暴露给平台适配器和应用层。上层错误封装分别位于用例层、运行器层和 CLI 层。

```mermaid
graph TB
spi_error["SPI 错误定义<br/>src/api/spi/error.mbt"]
spi_public["SPI 公共契约<br/>src/api/spi/pkg.generated.mbti"]
git_provider["Git 提供者实现<br/>src/platform/git/git_access.mbt"]
usecase_error["用例错误封装<br/>src/app/usecases/error.mbt"]
runner_error["运行器错误封装<br/>src/app/runner/error.mbt"]
cli_exit["CLI 退出码映射<br/>src/cli/exit_codes.mbt"]
spi_error --> spi_public
git_provider --> spi_public
spi_public --> usecase_error
spi_public --> runner_error
usecase_error --> cli_exit
runner_error --> cli_exit
```

**图表来源**
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/api/spi/pkg.generated.mbti:354-370](file://src/api/spi/pkg.generated.mbti#L354-L370)
- [src/platform/git/git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)
- [src/app/usecases/error.mbt:9-43](file://src/app/usecases/error.mbt#L9-L43)
- [src/app/runner/error.mbt:1-36](file://src/app/runner/error.mbt#L1-L36)
- [src/cli/exit_codes.mbt:83-99](file://src/cli/exit_codes.mbt#L83-L99)

**章节来源**
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/api/spi/pkg.generated.mbti:354-370](file://src/api/spi/pkg.generated.mbti#L354-L370)
- [src/app/usecases/error.mbt:9-43](file://src/app/usecases/error.mbt#L9-L43)
- [src/app/runner/error.mbt:1-36](file://src/app/runner/error.mbt#L1-L36)
- [src/cli/exit_codes.mbt:83-99](file://src/cli/exit_codes.mbt#L83-L99)

## 核心组件

### SpiError 枚举

`SpiError` 是 SPI 层的统一错误类型。它覆盖取消、参数非法、快照缺失、提供者失败、回放异常、嵌入维度不一致、空批次以及进度事件写入失败等场景。

| 错误变体 | 典型场景 | 用户可见信息特征 | 建议处理方式 |
|---|---|---|---|
| `Cancelled` | 调用方通过取消令牌主动中断操作 | 简洁提示“已取消” | 快速返回，释放资源，不视为业务失败 |
| `InvalidSource` | 源为空、URL 包含用户信息、子目录无效 | 以“invalid source”开头并附带原因 | 修正输入后重试，不重试网络 |
| `InvalidPolicy` | 策略限制为负数或不符合约束 | 以“invalid policy”开头并附带原因 | 修正策略配置 |
| `InvalidArgument` | 字节限制为负、ID 为空等通用参数错误 | 以“invalid argument”开头并附带原因 | 修正调用参数 |
| `PathNotFound` | 快照中不存在请求路径 | 以“path not found”开头并附带路径 | 检查快照版本或路径 |
| `SnapshotNotFound` | 快照句柄对提供者未知 | 以“snapshot not found”开头并附带句柄 | 重新准备快照或检查句柄传递 |
| `Provider` | Git、模型、嵌入等提供者侧失败 | 以“provider error”开头并附带诊断 | 按下游错误分类决定重试或降级 |
| `ReplayMiss` | 回放脚本没有匹配条目 | 以“replay miss”开头并附带键 | 回放测试时补充脚本或修正键 |
| `ReplayConsumed` | 同一回放条目被重复消费 | 以“replay already consumed”开头并附带键 | 修正测试逻辑，避免重复播放 |
| `ScriptExhausted` | 录制脚本无更多响应可返回 | 以“script exhausted”开头并附带原因 | 扩展录制脚本或调整测试数据 |
| `DimensionMismatch` | 嵌入向量维度不一致 | 以“dimension mismatch”开头并附带原因 | 检查模型能力与批量维度 |
| `EmptyBatch` | 嵌入批量为空 | “empty embedding batch” | 过滤空请求或修正上游数据 |
| `Sink` | 进度事件无法持久化 | 以“progress sink error”开头并附带原因 | 记录诊断，必要时降级事件输出 |

**章节来源**
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/api/spi/pkg.generated.mbti:354-370](file://src/api/spi/pkg.generated.mbti#L354-L370)

### 错误消息与安全规范

`SpiError::message` 提供稳定的人类可读诊断。规范要求如下：

- 消息不包含凭据、密钥、令牌或其他敏感信息。
- 消息以稳定的前缀区分错误类别。
- 具体细节放在冒号或空格之后，便于日志检索和告警规则匹配。
- 平台适配器在构造 `Provider` 错误前应进行脱敏和清理。

Git 提供者将命令失败转换为 `SpiError::Provider`，并对标准错误输出执行用户信息脱敏和诊断清洗。

**章节来源**
- [src/api/spi/error.mbt:39-58](file://src/api/spi/error.mbt#L39-L58)
- [src/platform/git/git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)

## 架构总览

SPI 错误沿“SPI → 运行器/用例 → 会话门面 → CLI”的路径传播。每一层只向上包装一次，避免泄露底层提供者类型。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Spi as "SPI 接口"
participant Provider as "Git / 模型 / 嵌入 / Sink"
participant UseCase as "用例层"
participant Runner as "运行器层"
participant Cli as "CLI 退出码"
Caller->>Spi : 发起 SPI 调用
Spi->>Provider : 执行外部操作
Provider-->>Spi : 返回 Result 或 SpiError
Spi-->>UseCase : 返回 Result 或 SpiError
UseCase->>UseCase : from_spi 封装为 UseCaseError
UseCase-->>Runner : 继续编排或返回错误
Runner->>Runner : from_spi 封装为 RunnerError
Runner-->>Cli : 返回会话错误
Cli->>Cli : 映射为进程退出码
Cli-->>Caller : 退出码 + 人类可读消息
```

**图表来源**
- [src/api/spi/pkg.generated.mbti:392-412](file://src/api/spi/pkg.generated.mbti#L392-L412)
- [src/app/usecases/error.mbt:92-97](file://src/app/usecases/error.mbt#L92-L97)
- [src/app/runner/error.mbt:72-76](file://src/app/runner/error.mbt#L72-L76)
- [src/cli/exit_codes.mbt:83-99](file://src/cli/exit_codes.mbt#L83-L99)

## 详细组件分析

### SpiError 分类原则

错误分类遵循“先判断调用方输入，再判断运行时状态，最后归类为提供者失败”的原则：

1. **调用方可控的错误优先显式表达。**  
   例如 `InvalidSource`、`InvalidPolicy`、`InvalidArgument`、`EmptyBatch`、`DimensionMismatch`。这类错误不应触发网络重试。

2. **运行时状态错误应保留上下文。**  
   例如 `PathNotFound`、`SnapshotNotFound`、`ReplayMiss`、`ReplayConsumed`、`ScriptExhausted`。它们通常由快照、回放或录制脚本状态引起。

3. **外部系统失败归入 `Provider`。**  
   Git 命令失败、模型 API 失败、嵌入服务失败等，统一进入 `Provider(String)`，并在上层根据消息或结构化标签做决策。

4. **取消和监控失败单独分类。**  
   `Cancelled` 表示调用方主动中断；`Sink` 表示进度事件写入失败，属于可观测性基础设施错误。

```mermaid
flowchart TD
Start(["SPI 调用失败"]) --> InputCheck{"是否来自调用方输入？"}
InputCheck --> |是| ClientError["InvalidSource / InvalidPolicy / InvalidArgument / EmptyBatch"]
InputCheck --> |否| RuntimeCheck{"是否来自运行时状态？"}
RuntimeCheck --> |是| StateError["PathNotFound / SnapshotNotFound / ReplayMiss / ReplayConsumed / ScriptExhausted / DimensionMismatch"]
RuntimeCheck --> |否| ExternalCheck{"是否来自外部提供者？"}
ExternalCheck --> |是| ProviderError["Provider"]
ExternalCheck --> |否| CancelOrSink{"是否为取消或 Sink 失败？"}
CancelOrSink --> |取消| Cancelled["Cancelled"]
CancelOrSink --> |Sink 失败| SinkError["Sink"]
```

**图表来源**
- [src/api/spi/error.mbt:10-37](file://src/api/spi/error.mbt#L10-L37)

**章节来源**
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

### 错误传播机制

#### 用例层封装

用例层通过 `from_spi` 把 `SpiError` 转换为 `UseCaseError`。其中 `Cancelled` 被提升为用例级取消，其他 SPI 错误被包装为 `Spi(UseCaseError)`。这样，上层只需处理 `UseCaseError`，而不必直接依赖 SPI 内部类型。

```mermaid
flowchart TD
SpiErr["SpiError"] --> FromSpi["from_spi"]
FromSpi --> Cancelled["UseCaseError::Cancelled"]
FromSpi --> SpiWrapper["UseCaseError::Spi(SpiError)"]
```

**图表来源**
- [src/app/usecases/error.mbt:92-97](file://src/app/usecases/error.mbt#L92-L97)

**章节来源**
- [src/app/usecases/error.mbt:9-43](file://src/app/usecases/error.mbt#L9-L43)
- [src/app/usecases/error.mbt:92-97](file://src/app/usecases/error.mbt#L92-L97)

#### 运行器层封装

运行器层通过 `RunnerError::from_spi` 把 SPI 错误转换为运行器错误。当前实现把 SPI 错误文本作为 `RunnerError::Spi` 的消息保存，从而保持人类可读的诊断信息。

**章节来源**
- [src/app/runner/error.mbt:26-36](file://src/app/runner/error.mbt#L26-L36)
- [src/app/runner/error.mbt:72-76](file://src/app/runner/error.mbt#L72-L76)

#### CLI 退出码映射

CLI 是唯一将领域错误映射为进程退出码的位置。`exit_code_of_spi` 把 `SpiError` 的不同变体映射为不同退出码：

| SpiError 变体 | 推荐退出码 | 语义 |
|---|---:|---|
| `InvalidArgument` | 2 | 参数非法 |
| `InvalidPolicy` | 2 | 策略非法 |
| `EmptyBatch` | 2 | 空请求 |
| `InvalidSource` | 3 | 源配置错误 |
| `PathNotFound` | 3 | 快照内路径缺失 |
| `SnapshotNotFound` | 3 | 快照句柄无效 |
| `Provider` | 7 | 外部提供者失败 |
| `ScriptExhausted` | 7 | 回放脚本耗尽 |
| `ReplayMiss` | 7 | 回放未命中 |
| `ReplayConsumed` | 7 | 回放重复消费 |
| `DimensionMismatch` | 7 | 嵌入维度不一致 |
| `Cancelled` | 8 | 调用方取消 |
| `Sink` | 8 | 事件写入失败 |

**章节来源**
- [src/cli/exit_codes.mbt:83-99](file://src/cli/exit_codes.mbt#L83-L99)

### 错误恢复策略与降级处理

#### 取消优先

取消是最优先的中断信号。当取消令牌触发时，SPI 调用应尽快返回 `Cancelled`，而不是继续等待外部系统。

#### 提供者失败的降级

Git 比较失败属于可选增强能力。文档指出，当 compare 不可信或失败时，系统应按全量分析降级，而不是把错误当作致命失败。当前部分调用点仍把 `compare` 的 `SpiError` 视为致命错误，属于已知偏差，后续任务计划将其降级为警告。

#### 重试边界

SPI 层本身不自行重试。重试应由上层编排者控制，并遵守预算、退避、最大尝试次数和取消令牌。禁止 provider 或假实现自行重试。

#### 事件写入失败

`ProgressSink::emit` 返回 `Result[Unit, SpiError]`。如果事件写入失败，应返回 `Sink` 错误，而不是静默丢弃事件。CLI 将 `Sink` 映射为较高严重程度的退出码，以便运维人员识别可观测性基础设施问题。

**章节来源**
- [docs/icr-gitaccess-cancel.md:35-54](file://docs/icr-gitaccess-cancel.md#L35-L54)
- [docs/tasks/M0-contract-spi-000/task.md:98-106](file://docs/tasks/M0-contract-spi-000/task.md#L98-L106)
- [docs/tasks/M1-contract-spi-002/review.md:47-57](file://docs/tasks/M1-contract-spi-002/review.md#L47-L57)

### 用户友好的错误提示

用户友好提示应满足以下条件：

- 使用 `SpiError::message` 或更上层的 `UseCaseError::message`、`RunnerError::message`。
- 不要拼接原始堆栈、凭据、完整 URL 或敏感查询。
- 对 `Provider` 错误，先展示稳定前缀，再展示脱敏后的下游诊断。
- 对 `Cancelled`，明确告知“已取消”，避免让用户误判为系统故障。
- 对 `Sink` 错误，提示“进度事件写入失败”，并引导查看日志或可观测性后端。

**章节来源**
- [src/api/spi/error.mbt:39-58](file://src/api/spi/error.mbt#L39-L58)
- [src/app/usecases/error.mbt:45-65](file://src/app/usecases/error.mbt#L45-L65)
- [src/app/runner/error.mbt:55-69](file://src/app/runner/error.mbt#L55-L69)

## 依赖关系分析

SPI 错误类型被多个层引用，但引用方向单向向下：

- `pkg.generated.mbti` 导出 `SpiError` 及 SPI trait。
- Git 提供者实现返回 `SpiError`。
- 用例层通过 `from_spi` 封装 SPI 错误。
- 运行器层通过 `from_spi` 封装 SPI 错误。
- CLI 层直接读取 `SpiError` 以生成退出码。

```mermaid
graph LR
SpiError["SpiError"]
PkgGenerated["pkg.generated.mbti"]
GitAccess["git_access.mbt"]
UseCases["usecases/error.mbt"]
Runner["runner/error.mbt"]
Cli["cli/exit_codes.mbt"]
SpiError --> PkgGenerated
PkgGenerated --> GitAccess
PkgGenerated --> UseCases
PkgGenerated --> Runner
PkgGenerated --> Cli
```

**图表来源**
- [src/api/spi/pkg.generated.mbti:354-370](file://src/api/spi/pkg.generated.mbti#L354-L370)
- [src/platform/git/git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)
- [src/app/usecases/error.mbt:92-97](file://src/app/usecases/error.mbt#L92-L97)
- [src/app/runner/error.mbt:72-76](file://src/app/runner/error.mbt#L72-L76)
- [src/cli/exit_codes.mbt:83-99](file://src/cli/exit_codes.mbt#L83-L99)

**章节来源**
- [src/api/spi/pkg.generated.mbti:354-370](file://src/api/spi/pkg.generated.mbti#L354-L370)
- [src/app/usecases/error.mbt:92-97](file://src/app/usecases/error.mbt#L92-L97)
- [src/app/runner/error.mbt:72-76](file://src/app/runner/error.mbt#L72-L76)
- [src/cli/exit_codes.mbt:83-99](file://src/cli/exit_codes.mbt#L83-L99)

## 性能与可靠性考量

- **避免在 SPI 层重试。** 重试会干扰预算、取消和幂等性。重试应由上层编排者统一管理。
- **优先检查取消令牌。** 长时间外部调用应在关键节点检查取消，避免浪费资源。
- **限制单次读取大小。** Git 读取支持字节限制，防止大文件导致内存压力。
- **批量嵌入需校验维度。** 维度不一致应尽早返回 `DimensionMismatch`，避免进入下游模型。
- **Sink 失败不应阻塞主流程太久。** 若事件写入不可用，应记录诊断并按策略降级，而不是无限重试。
- **退出码保持稳定。** CLI 退出码映射是单一事实来源，新增错误分支时应同步更新映射和测试。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南

### 常见问题定位步骤

1. **确认退出码。**  
   - 退出码 2：参数或策略非法。  
   - 退出码 3：源、路径或快照句柄问题。  
   - 退出码 5：预算耗尽。  
   - 退出码 6：验证问题。  
   - 退出码 7：外部提供者或回放相关失败。  
   - 退出码 8：取消、内部错误或 Sink 失败。

2. **读取错误消息。**  
   使用 `SpiError::message`、`UseCaseError::message` 或 `RunnerError::message` 获取人类可读信息。

3. **区分调用方错误与提供者错误。**  
   - 若为 `Invalid*`、`PathNotFound`、`SnapshotNotFound`，优先检查输入和快照。  
   - 若为 `Provider`，检查 Git 命令输出、模型 API 状态和网络连通性。

4. **检查回放与录制脚本。**  
   `ReplayMiss`、`ReplayConsumed`、`ScriptExhausted` 通常出现在测试或回放场景中，应核对脚本键、顺序和剩余条目。

5. **检查取消令牌。**  
   若出现 `Cancelled`，确认调用方是否正确设置超时、取消按钮或父级取消信号。

6. **检查事件写入。**  
   若出现 `Sink`，检查日志后端、磁盘空间、权限和写入函数返回值。

**章节来源**
- [src/cli/exit_codes.mbt:83-99](file://src/cli/exit_codes.mbt#L83-L99)
- [src/api/spi/error.mbt:39-58](file://src/api/spi/error.mbt#L39-L58)
- [docs/tasks/M1-entry-cli-001/review.md:64-64](file://docs/tasks/M1-entry-cli-001/review.md#L64-L64)

## 结论

SPI 错误处理的核心是“单一错误类型、清晰分类、安全消息、分层封装、稳定退出码”。`SpiError` 覆盖调用方输入、运行时状态、外部提供者和可观测性基础设施四类问题。上层通过 `from_spi` 逐步封装，避免泄露底层提供者类型。CLI 集中映射退出码，使自动化脚本和 CI 能够可靠判断结果。

最佳实践包括：

- 始终返回 `Result[T, SpiError]`，不使用 panic 或空成功掩盖失败。
- 对调用方输入错误立即返回，不触发网络重试。
- 对提供者失败使用 `Provider`，并在上层按语义分类。
- 对取消优先短路，不继续等待外部系统。
- 对 Sink 失败返回错误，不静默丢弃事件。
- 对用户提示使用稳定消息，不输出凭据。
- 新增错误分支时同步更新 CLI 退出码映射和测试。

## 附录：错误分类与退出码速查

| 错误类别 | 代表变体 | 典型退出码 | 主要处理建议 |
|---|---|---:|---|
| 调用方输入错误 | `InvalidArgument`、`InvalidPolicy`、`EmptyBatch` | 2 | 修正参数或策略 |
| 快照与源错误 | `InvalidSource`、`PathNotFound`、`SnapshotNotFound` | 3 | 检查源、路径和快照句柄 |
| 外部提供者错误 | `Provider`、`ScriptExhausted`、`ReplayMiss`、`ReplayConsumed`、`DimensionMismatch` | 7 | 检查下游系统、回放脚本和模型能力 |
| 取消 | `Cancelled` | 8 | 快速返回并释放资源 |
| 可观测性失败 | `Sink` | 8 | 检查事件写入后端 |

**章节来源**
- [src/cli/exit_codes.mbt:83-99](file://src/cli/exit_codes.mbt#L83-L99)
- [src/api/spi/error.mbt:10-37](file://src/api/spi/error.mbt#L10-L37)