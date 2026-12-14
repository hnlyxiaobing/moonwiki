---
kind: logging_system
name: 日志系统：无专用日志框架，仅使用 println/eprintln 与 Stdio 抽象
category: logging_system
scope:
    - '**'
source_files:
    - src/cli/commands.mbt
    - src/cli/args.mbt
    - src/cli/assembly.mbt
    - src/eval/main.mbt
    - src/app/runner/publish.mbt
    - src/app/runner/matrix_test.mbt
    - src/api/session/accessors.mbt
---

## 1. 使用的系统/方法

仓库中**没有引入任何第三方日志框架或内置的 `log` 模块**。MoonBit 标准库中的 `println` / `eprintln` 是唯一的输出原语。代码中没有出现 `import log`、`module log`、`Logger`、`logger`、`Log.` 等标识符（grep 搜索 `^import .*log|^import .*Log|module log|module Log` 返回 0 匹配）。

因此，本仓库的“日志系统”实际上是一套非常轻量的约定：
- **诊断/帮助文本** → 直接调用 `eprintln(...)` 写入 stderr。
- **结构化/机器可读输出** → 通过 `Stdio` 抽象（`out` / `err` 两个函数指针）注入 sink，由 CLI 层在运行时绑定到 `println` / `eprintln`。
- **运行期事件追踪** → 业务逻辑内部使用 `Array[String]` 作为内存中的 event log（如 `app/runner/publish.mbt` 中的 `self.log.push(...)`），并非持久化日志。

## 2. 关键文件

- `src/cli/commands.mbt`：定义 `Stdio` 结构体（`out : (String) -> Unit`, `err : (String) -> Unit`），提供 `real_stdio()`（绑定 `println`/`eprintln`）和 `capturing_stdio()`（捕获到 `Array[String]` 供测试断言）。这是整个 CLI 层唯一的地方把 stdout/stderr 抽象出来，使命令执行可被黑盒测试验证。
- `src/cli/args.mbt`：解析 `--verbose` 标志（所有子命令 flag struct 都含 `verbose : Bool`），但当前仅用于控制是否打印用户信息（见 `assembly.mbt` 中 `if f.verbose && user.present`），并未驱动任何日志级别开关。
- `src/eval/main.mbt`：`moonwiki-eval` 入口，全部诊断/usage 文本通过 `eprintln` 输出到 stderr；注释明确声明 stdout 只承载机器可读 JSON。
- `src/app/runner/publish.mbt`：使用 `self.log.push("manifest_committed")` 等字符串事件记录发布阶段状态，属于内存事件日志而非 I/O 日志。
- `src/api/session/accessors.mbt`：注释提到 credential masking helper 被 cli logging 使用，说明存在一个凭据脱敏辅助函数，但未见独立的 logger 实现。

## 3. 架构与约定

- **stdout/stderr 分离**：CLI 层通过 `Stdio` 抽象统一输出通道，生产环境用 `real_stdio()` 映射到 `println`/`eprintln`，测试用 `capturing_stdio()` 捕获数组。这保证了 CLI 输出可被断言。
- **无日志级别**：不存在 `log_level`、`LogLevel`、`debug/info/warn/error` 等枚举或配置项。`--verbose` 是一个布尔开关，仅影响少量用户可见信息的打印，不构成分级日志体系。
- **无结构化字段**：日志输出是纯字符串拼接（如 `"partial_publish reason=" + reason`），没有统一的 JSON 字段、时间戳、trace_id 等结构化字段。
- **无集中式初始化**：没有全局 logger 初始化点，也没有配置文件（如 TOML/JSON）来调整日志行为。`DETERMINISTIC_GENERATED_AT` 常量刻意避免读取时钟以保证可重现构建。
- **内存事件日志**：`app/runner` 包内使用 `Array[String]` 作为进程内的 phase transition log（`matrix_test.mbt` 断言 `log.length() >= 4` 且最后一个元素为 `state_committed`），用于测试发布流程的状态机。

## 4. 观察到的约定与约束

- **约定**：诊断/错误/帮助文本一律通过 `eprintln` 输出到 stderr；机器可读输出走 `Stdio::out`；人类可读的诊断走 `Stdio::err`。
- **约定**：CLI 子命令的 flag struct 普遍包含 `verbose : Bool` 字段，但当前语义仅为“是否打印用户信息”，不是日志级别。
- **约束（架构红线）**：`cli` 是唯一负责 error → exit-code 翻译的位置（`src/eval/main.mbt` 注释明确标注 “architecture red line: cli is the sole owner of error -> exit-code translation”），因此错误码映射不应下沉到 core/app 层。
- **约束**：`--json` 模式下 `Stdio::out` 只承载 NDJSON 行，`Stdio::err` 承载所有诊断，这一职责划分在 `commands.mbt` 注释中被显式文档化。
- **约束**：构建产物不依赖实时时钟（`DETERMINISTIC_GENERATED_AT = "1970-01-01T00:00:00Z"`），日志/报告中也不应引入非确定性时间戳。

总结：该仓库未采用任何日志框架，日志能力完全由 MoonBit 标准库的 `println`/`eprintln` 加上 CLI 层的 `Stdio` 抽象构成，没有日志级别、结构化字段或集中式 sink 管理。