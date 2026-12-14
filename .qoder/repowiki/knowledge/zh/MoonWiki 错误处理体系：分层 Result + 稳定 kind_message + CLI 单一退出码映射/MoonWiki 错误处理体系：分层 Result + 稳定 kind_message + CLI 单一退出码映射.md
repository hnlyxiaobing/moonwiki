---
kind: error_handling
name: MoonWiki 错误处理体系：分层 Result + 稳定 kind/message + CLI 单一退出码映射
category: error_handling
scope:
    - '**'
source_files:
    - src/cli/exit_codes.mbt
    - src/api/spi/error.mbt
    - src/app/runner/error.mbt
    - src/app/usecases/error.mbt
    - src/api/session/error.mbt
    - src/core/change/error.mbt
    - src/core/context/error.mbt
    - src/core/document/error.mbt
    - src/core/graph/error.mbt
    - src/core/inventory/error.mbt
    - src/core/model/error.mbt
    - src/core/reporting/error.mbt
    - src/core/retrieval/errors.mbt
---

## 1. 总体方案

MoonWiki 不使用 panic/recover 作为业务错误传播机制，而是采用 **MoonBit `Result[T, E]` + 每层独立 `enum Error`** 的分层错误模型。每个包在 `error.mbt`（或 `errors.mbt`）中声明自己的错误枚举，提供稳定的 `message()` 与 `kind()` 方法；上层通过显式的 `from_*` 转换函数把下层错误包装进本层的错误类型，最终由 `cli/exit_codes.mbt` 这一唯一位置把领域错误翻译为进程退出码。

## 2. 关键文件与包

- SPI 层：`src/api/spi/error.mbt` — `SpiError`，所有 SPI 操作（GitAccess / ModelProvider / EmbeddingProvider / ProgressSink）的统一错误类型。
- Runner 层：`src/app/runner/error.mbt` — `RunnerError`（BudgetExceeded / ReserveNotFound / Cancelled / DAGError / SchedulerError / PublishError / Spi / Internal / InvalidPolicy）。
- UseCase 层：`src/app/usecases/error.mbt` — `UseCaseError`，聚合 core/runner/spi 等下游错误，并提供 `from_spi/from_runner/from_model/from_inventory/from_graph/from_retrieval/from_context/from_document/from_change/from_reporting` 转换函数。
- Session facade：`src/api/session/error.mbt` — `SessionError`（Closed / UseCase / InvalidInput），是 api:session@v1 的公开错误面。
- Core 各子包：`src/core/{change,context,document,graph,inventory,model,reporting}/error.mbt` 以及 `src/core/retrieval/errors.mbt`，各自定义 `*Error` 枚举并实现 `message()`。
- CLI 出口：`src/cli/exit_codes.mbt` — `CliOutcome` 与 `exit_code_of` / `exit_code_of_session_error` / `exit_code_of_usecase` / `exit_code_of_spi`，是唯一的退出码来源。

## 3. 架构与约定

### 3.1 错误枚举统一形态

每个 `*Error` 枚举都遵循同一模板（见 `core/change/error.mbt`、`core/context/error.mbt`、`core/retrieval/errors.mbt`、`api/spi/error.mbt`、`app/runner/error.mbt`）：

- 使用 `#derive(Eq, Debug)` 使变体可比较，便于 L0 测试断言。
- 每个变体携带一个 `String` payload（或无参），payload 被注释明确标注“从不包含机密”（如 `SessionError::message` 的文档：“Human-readable diagnostic. Never contains secrets.”）。
- 暴露 `pub fn *Error::message(self) -> String`，生成人类可读诊断。
- 对需要机器可读分类的类型（`UseCaseError`、`RunnerError`、`SessionError`、`SpiError`）额外暴露 `pub fn *Error::kind(self) -> String`，返回稳定标签（如 `"InvalidInput"`、`"Cancelled"`、`"Spi"`）。

### 3.2 分层包装与转换

错误自下而上单向包装，禁止跨层直接抛出下层错误：

- `core:*` 包只返回自身的 `*Error`。
- `app:usecases` 通过 `from_*` 函数把 `@spi.SpiError`、`@runner.RunnerError`、`@model.ModelError` 等转换为 `UseCaseError` 变体。例如 `from_runner` 会把 `RunnerError::Cancelled` 提升为 `UseCaseError::Cancelled`、`RunnerError::BudgetExceeded` 提升为 `UseCaseError::BudgetExhausted`、`RunnerError::Spi` 重新包装为 `Spi(Provider(...))`。
- `api:session` 的 `SessionError::UseCase(@usecases.UseCaseError)` 再向上包装 usecase 错误，并在边界处用 `InvalidInput(String)` 表达路径安全/装配校验失败。

### 3.3 结果类型与调用约定

- 所有可失败的公共函数返回 `Result[T, *Error]`，文档中反复声明 “no function in this package panics or aborts on caller-supplied input”（见 `core/context/error.mbt`、`core/retrieval/errors.mbt`、`api/spi/error.mbt`）。
- 调用方使用 `match e { Ok(_) => ..., Err(e) => ... }` 模式匹配，而非 `try!`；`usecases/error.mbt` 的注释说明 `from_*` 的存在正是为了让 Result-returning 调用者免于 `try!`。

### 3.4 退出码映射的唯一性

`src/cli/exit_codes.mbt` 的头部注释明确声明：这是“the ONLY place domain errors are translated to process exit codes (architecture §5.5 red line; product-spec §6.4)”。它定义了 `CliOutcome`（Ok / ArgError / ScopeContracted / BudgetPartial / ValidationIssues / SessionFailed / Internal）和纯函数 `exit_code_of`，并把 `SessionError` → `UseCaseError` → `SpiError` 三级逐级展开映射到 `{0,2,3,4,5,6,7,8}` 共 8 个退出码，且每个代码都有 fixture 覆盖。

## 4. 约定与约束

- **约定：每个包在 `error.mbt`（或 `errors.mbt`）集中声明错误枚举，不分散定义。** 证据：`core/change`、`core/context`、`core/document`、`core/graph`、`core/inventory`、`core/model`、`core/reporting`、`core/retrieval`、`api/spi`、`app/runner`、`app/usecases`、`api/session` 均遵循此命名。
- **约定：错误枚举必须实现 `message()`，需要机器可读分类的还需实现 `kind()`。** 证据：上述所有 `*Error` 均提供这两个方法。
- **约定：payload 字符串不得包含机密信息。** 证据：`SessionError::message`、`SpiError::message` 的文档均写明 “Never contains secrets.”。
- **约定：核心包的公共函数一律返回 `Result`，不在输入校验路径上 panic/abort。** 证据：`core/context/error.mbt`、`core/retrieval/errors.mbt`、`api/spi/error.mbt` 的包级注释。
- **约定：取消与预算耗尽作为一等变体出现在 `UseCaseError` 中，以便管线在两个分支释放预留预算。** 证据：`app/usecases/error.mbt` 头部注释引用 architecture §8.1。
- **约束：进程退出码的映射只能位于 `cli/exit_codes.mbt`，其他位置不得把领域条件映射为数字。** 证据：该文件注释 “The mapping is pure and fully unit-tested… the classifier stays core-import-free and testable without constructing core value objects”，并引用 architecture §5.5 与 product-spec §6.4。
- **约束：`SessionError` 的 `kind()` 标签是稳定的，供 cli 做退出码映射。** 证据：`api/session/error.mbt` 注释 “Stable machine-readable kind for exit-code mapping in cli.”。
- **约束：`RunnerError::Internal` 仅用于内部不变量/契约违反，不应从合法用法中冒泡。** 证据：`app/runner/error.mbt` 注释 “A bug / contract violation inside the runner (should never surface from legitimate usage; used for assertions whose violation must stop the run).”。
- **约束：`CliOutcome::Internal` 表示 entry-layer 内部错误（exit 8），不是领域条件。** 证据：`src/cli/exit_codes.mbt` 注释。

## 5. 未观察到的内容

仓库中未发现 `panic` / `recover` / `@panic` / `@recover` 的使用（grep 结果为 0），也未发现中间件式的全局错误处理器；错误以 `Result` 值形式逐层向上传播，仅在 `cli/main` 入口处统一消费并输出到 stdout/stderr 后调用 `os.exit`。