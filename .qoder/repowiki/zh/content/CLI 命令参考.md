# CLI 命令参考

<cite>
**本文引用的文件**   
- [README.md](file://README.md)
- [product-spec.md](file://docs/product-spec.md)
- [operations-and-release.md](file://docs/operations-and-release.md)
- [main.mbt](file://src/cli/main.mbt)
- [commands.mbt](file://src/cli/commands.mbt)
- [args.mbt](file://src/cli/args.mbt)
- [exit_codes.mbt](file://src/cli/exit_codes.mbt)
- [project_config.mbt](file://src/cli/project_config.mbt)
- [user_config.mbt](file://src/cli/user_config.mbt)
- [progress.mbt](file://src/cli/progress.mbt)
- [warnings.mbt](file://src/cli/warnings.mbt)
- [persist.mbt](file://src/cli/persist.mbt)
- [output_format.mbt](file://src/core/document/output_format.mbt)
- [generate.mbt](file://src/app/usecases/generate.mbt)
- [update.mbt](file://src/app/usecases/update.mbt)
- [eval_main.mbt](file://src/eval/main.mbt)
- [eval_judge.mbt](file://src/eval/judge.mbt)
</cite>

## 更新摘要

本次更新把已合并的仓库清单策略、索引重建状态持久化与离线评测输出上限变化纳入现有参考：`validate` 与 `search` 现在通过 `build_repo_inventory_policy` 读取 `.moonwiki.toml` 中的 `include`、`exclude`、`max_files`、`max_size_mib`，并只收窄内置限制；`index rebuild` 与生成流程共享同一套工作区状态读取、协议门控与发布事务路径；L3 judge 响应 token 上限从 512 提升到 2048，新增 `--fixture-file` 支持在 `rubric` 与 `support` 模式下加载真实页面 JSON，但必须配合 `--live`。

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细命令参考](#详细命令参考)
6. [依赖关系分析](#依赖关系分析)
7. [性能与成本注意事项](#性能与成本注意事项)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：常用命令序列](#附录常用命令序列)

## 简介

MoonWiki 的命令行入口名为 `mw`。它接收 Git 仓库地址或本地路径，生成可提交、可评审、可增量更新的 Markdown Wiki，并维护检索索引、运行报告与状态文件。CLI 的职责是解析参数、组装配置、调用会话门面、格式化输出，并把领域错误映射为进程退出码；业务规则集中在 `core`、`app` 和 `api/session` 层。

本参考文档覆盖以下命令：

| 命令 | 作用 |
| --- | --- |
| `mw init` | 初始化 `.moonwiki.toml`、价格表模板与 `.gitignore` 建议 |
| `mw generate <source>` | 生成 Wiki |
| `mw update [path]` | 基于已有状态增量更新 Wiki |
| `mw validate [path]` | 校验链接、Mermaid、frontmatter 与引用 |
| `mw search <query>` | 使用本地 BM25 检索源码 |
| `mw index rebuild [path]` | 仅重建索引，不调用生成模型 |
| `mw config get/set/list` | 管理仓库级可信配置和用户级可信配置 |
| `mw doctor` | 检查 git、模型、Token、磁盘与平台 |
| `mw version` | 打印版本信息 |

**本节来源**
- [README.md:155-167](file://README.md#L155-L167)
- [product-spec.md:270-284](file://docs/product-spec.md#L270-L284)

## 项目结构

CLI 的实现位于 `src/cli`，由四个职责清晰的层次组成：

```mermaid
graph TB
Entry["命令行入口<br/>main.mbt"] --> Parser["参数解析器<br/>args.mbt"]
Parser --> Commands["命令调度器<br/>commands.mbt"]
Commands --> Session["会话门面<br/>api/session"]
Commands --> ProjectConfig["仓库配置<br/>project_config.mbt"]
Commands --> UserConfig["用户配置<br/>user_config.mbt"]
Commands --> ExitCodes["退出码映射<br/>exit_codes.mbt"]
Commands --> Progress["人类进度渲染<br/>progress.mbt"]
Commands --> Warnings["警告过滤与输出<br/>warnings.mbt"]
Commands --> Persist["持久化与发布事务<br/>persist.mbt"]
ProjectConfig --> TrustDomain["信任域白名单<br/>api/session"]
UserConfig --> TrustDomain
Session --> Core["核心领域逻辑<br/>core/*"]
Session --> Platform["平台适配器<br/>platform/*"]
Core --> OutputFormat["页面输出协议<br/>document/output_format.mbt"]
```

**图表来源**
- [main.mbt:1-51](file://src/cli/main.mbt#L1-L51)
- [commands.mbt:1-10](file://src/cli/commands.mbt#L1-L10)
- [args.mbt:1-18](file://src/cli/args.mbt#L1-L18)
- [project_config.mbt:1-17](file://src/cli/project_config.mbt#L1-L17)
- [user_config.mbt:1-18](file://src/cli/user_config.mbt#L1-L18)
- [exit_codes.mbt:1-9](file://src/cli/exit_codes.mbt#L1-L9)
- [progress.mbt:200-258](file://src/cli/progress.mbt#L200-L258)
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)
- [persist.mbt:1-25](file://src/cli/persist.mbt#L1-L25)
- [output_format.mbt:1-55](file://src/core/document/output_format.mbt#L1-L55)

### 入口流程

`main.mbt` 是唯一调用进程退出的位置。它读取 `argv`，交给 `run_cli` 解析并分发到具体命令；所有领域错误最终通过 `exit_codes.mbt` 转换为整数退出码。

```mermaid
flowchart TD
Start["进程启动"] --> ReadArgs["读取 argv"]
ReadArgs --> ParseArgs["解析子命令与标志"]
ParseArgs --> ParseOk{"解析成功？"}
ParseOk --> |否| PrintUsage["打印错误与用法"]
PrintUsage --> Exit2["返回退出码 2"]
ParseOk --> |是| Dispatch["按子命令分发"]
Dispatch --> Version["version / help"]
Dispatch --> Generate["generate"]
Dispatch --> Update["update"]
Dispatch --> Init["init"]
Dispatch --> Validate["validate"]
Dispatch --> Search["search"]
Dispatch --> Index["index"]
Dispatch --> Config["config"]
Dispatch --> Doctor["doctor"]
Version --> Exit0["返回退出码 0"]
Generate --> MapExit["映射 CliOutcome 到退出码"]
Update --> MapExit
Init --> MapExit
Validate --> MapExit
Search --> MapExit
Index --> MapExit
Config --> MapExit
Doctor --> MapExit
```

**图表来源**
- [main.mbt:15-50](file://src/cli/main.mbt#L15-L50)
- [exit_codes.mbt:31-44](file://src/cli/exit_codes.mbt#L31-L44)

**本节来源**
- [main.mbt:1-51](file://src/cli/main.mbt#L1-L51)
- [README.md:23-52](file://README.md#L23-L52)

## 核心组件

### 参数解析层

`args.mbt` 定义所有子命令的标志结构体，包括 `GenerateFlags`、`UpdateFlags`、`ValidateFlags`、`SearchFlags`、`IndexFlags`、`ConfigFlags` 和 `DoctorFlags`。解析函数只做词法扫描，不执行业务规则；范围策略、预算、源链接与输出协议字符串值会在 API 边界转换为领域对象。

关键设计要点：

- 第一个非标志位置参数被当作 `<source>` 或 `<query>`。
- `--json` 与 `--verbose` 可在子命令前全局出现。
- `--help`、`-h`、`help` 返回帮助命令。
- `--version`、`-v`、`version` 返回版本命令。
- 未知子命令返回解析错误，最终映射为退出码 2。
- `--no-progress` 同时出现在 `GenerateFlags` 与 `UpdateFlags` 中，用于关闭人类可读状态通道。
- `--output-format` 同时出现在 `GenerateFlags` 与 `UpdateFlags` 中，默认值为 `json`，其合法取值在 API 边界由 `OutputFormat::parse` 校验。
- `--strict-quality` 同时出现在 `GenerateFlags` 与 `UpdateFlags` 中，用于把完整性软质量与源码引用占比门禁从告警升级为阻断发布。
- `--max-output-tokens` 同时出现在 `GenerateFlags` 与 `UpdateFlags` 中，覆盖契约驱动的单页输出预算；未设置时由 DocKind 字数、语言与 JSON 结构开销派生，并受可信用户配置 `model.max_output_tokens` 约束。

**本节来源**
- [args.mbt:6-221](file://src/cli/args.mbt#L6-L221)
- [args.mbt:263-309](file://src/cli/args.mbt#L263-L309)
- [args.mbt:359-362](file://src/cli/args.mbt#L359-L362)
- [args.mbt:544-550](file://src/cli/args.mbt#L544-L550)
- [args.mbt:658-661](file://src/cli/args.mbt#L658-L661)
- [args.mbt:668-669](file://src/cli/args.mbt#L668-L669)
- [args.mbt:726-727](file://src/cli/args.mbt#L726-L727)
- [args.mbt:794-800](file://src/cli/args.mbt#L794-L800)
- [output_format.mbt:17-29](file://src/core/document/output_format.mbt#L17-L29)

### 命令调度层

`commands.mbt` 把已解析的标志转换为会话选项，驱动 `generate`、`update`、`validate`、`search`、`index`、`config`、`doctor` 等用例，并负责人类可读输出。JSON 模式下，标准输出只包含 NDJSON 行；诊断信息写入标准错误。

该层还承担以下职责：

- 构建远程或本地 `Source`。
- 应用仓库配置与用户配置的默认值。
- 计算页面上限、成本上限与 token 上限。
- 打印生成摘要、更新摘要与警告。
- 将报告字段分类为 `CliOutcome`。
- 在 `--json` 模式下构造带时间戳的 `JsonProgressSink`，在非 JSON 模式下构造 `HumanProgressSink`。
- 在生成完成后统一调用 `print_warnings` 与敏感扫描聚合输出。
- 在 `build_generate_options_for_source` 中调用 `@session.with_output_format(opts, f.output_format)`，把 `json` 或 `markdown` 字符串转换为 `OutputFormat`；未知取值返回 `ArgError`，最终映射为退出码 2。
- 在 `generate_flags_of_update` 中把 `UpdateFlags.output_format` 透传到内部 `GenerateFlags`，使增量更新与初始生成的输出协议保持一致。
- 在 `print_usage` 中输出 `--output-format <json>` 提示，说明默认协议为 `json`，而 Markdown 仅作为 PageJson 的渲染产物存在，不再作为独立输出协议。
- 提供 `build_repo_inventory_policy`，让 `validate` 与 `search` 像 `generate` 与 `update` 一样加载 `.moonwiki.toml` 的可信过滤清单，只收窄 `include`、`exclude`、`max_files` 与 `max_size_mib`。
- 把 `CLI_VERSION` 提升为 `0.2.0`，与 `moon.mod` 及 release 流水线保持一致。

**本节来源**
- [commands.mbt:1-10](file://src/cli/commands.mbt#L1-L10)
- [commands.mbt:230-230](file://src/cli/commands.mbt#L230-L230)
- [commands.mbt:333-359](file://src/cli/commands.mbt#L333-L359)
- [commands.mbt:119-123](file://src/cli/commands.mbt#L119-L123)
- [commands.mbt:173-178](file://src/cli/commands.mbt#L173-L178)
- [commands.mbt:435-545](file://src/cli/commands.mbt#L435-L545)
- [commands.mbt:1000-1040](file://src/cli/commands.mbt#L1000-L1040)
- [commands.mbt:1095-1100](file://src/cli/commands.mbt#L1095-L1100)
- [commands.mbt:1149-1195](file://src/cli/commands.mbt#L1149-L1195)
- [commands.mbt:2286-2295](file://src/cli/commands.mbt#L2286-L2295)
- [commands.mbt:2552-2561](file://src/cli/commands.mbt#L2552-L2561)

### 页面输出协议层

`core/document/output_format.mbt` 定义页面生成协议的选择方式：

| 取值 | 协议 | 状态版本 | 引用检查 |
| --- | --- | --- | --- |
| `json`（默认） | 严格 PageIr JSON | `page-json@1+citation-render@1` | 启用，失败时扣留畸形响应 |
| `markdown` | 已退役的显式降级协议 | `markdown-fallback@1` | 预检阶段即拒绝，不会进入生成流程 |

`OutputFormat::parse` 只接受 `json` 与 `markdown`；其他输入返回 `InvalidOutputFormat`，CLI 层把它包装为 `ArgError`，因此 `--output-format foo` 会返回退出码 2。`protocol_version` 决定工作区状态与页面指纹使用的协议标识；当前 PageJson 指纹组合了 schema 版本与引用渲染契约版本，使旧协议产物无法被误判为相同结果。

**本节来源**
- [output_format.mbt:1-55](file://src/core/document/output_format.mbt#L1-L55)

### 进度与状态反馈层

新增的人类进度渲染器位于 `progress.mbt`，实现 `@spi.ProgressSink`，把底层 `RunEvent` 转换为单行状态文本，并通过 `Stdio.status` 输出。生产环境中该通道仍写入标准错误，但语义独立于警告与错误通道；测试可通过 `capturing_stdio_with_status` 单独断言。

当前支持的事件包括：

| 事件 | 人类可读输出 | JSON 语义 |
| --- | --- | --- |
| `generate.phase.start` | `[phase] started (elapsed E)` | 阶段开始 |
| `generate.phase.done` | `[phase] done (elapsed E)` | 阶段完成 |
| `update.phase.start` | `[phase] started (elapsed E)` | 阶段开始 |
| `update.phase.done` | `[phase] done (elapsed E)` | 阶段完成 |
| `page.start` | `[phase] page k/N: id (elapsed E, remaining R)` | 页面开始处理 |
| `page.done` | `[phase] page k/N: id done in X.Xs (elapsed E, remaining R)` | 页面成功完成 |
| `page.failed` | `[phase] page k/N: id failed (elapsed E, remaining R)` | 页面处理失败 |
| `model.retry` | `[phase] retry page id (attempt N, wait D, class=C, elapsed E)` | 模型重试 |
| `model.failed` | `[phase] page failed: id (attempt N, class=C, elapsed E)` | 模型调用失败 |
| `generate.metric` | 计划、快照、上下文、索引指标 | 数值指标 |
| `update.metric` | 计划、快照、上下文、索引指标 | 数值指标 |
| `index.export.progress` | `[index] exporting index chunks F/T (elapsed E)` | 索引导出进度 |
| `index.export.start` | `[index] exporting index chunks (elapsed E)` | 索引导出开始 |
| `index.export.done` | `[index] index export done (elapsed E)` | 索引导出完成 |

人类通道遵循诚实 ETA 规则：

- 没有已完成页面样本时显示 `remaining: estimating`。
- 没有计划页数时不显示分母 `N`。
- 所有页面完成后不再显示剩余时间。
- 时钟回退时显示 `unknown`，从不输出负数。
- 最近三次页面耗时作为 ETA 样本窗口。
- 页面 ID 超过 48 个字符时进行中间省略截断。
- `--no-progress` 关闭人类状态行，但不影响警告、错误、NDJSON 与终端摘要。
- `--json` 隐含人类通道关闭。

**本节来源**
- [progress.mbt:1-18](file://src/cli/progress.mbt#L1-L18)
- [progress.mbt:200-258](file://src/cli/progress.mbt#L200-L258)
- [progress.mbt:260-424](file://src/cli/progress.mbt#L260-L424)
- [progress.mbt:435-558](file://src/cli/progress.mbt#L435-L558)
- [progress.mbt:574-587](file://src/cli/progress.mbt#L574-L587)

### 警告管理与敏感信息扫描聚合层

`warnings.mbt` 提供统一的警告过滤与输出接口：

| 函数 | 行为 |
| --- | --- |
| `visible_warnings(warnings, verbose)` | 丢弃内部行，按需丢弃仅详细行，去除空白与控制字符，保留首次出现的重复项 |
| `emit_warnings(warnings, verbose, io)` | 每个可操作警告恰好输出一行 `warning: ...` |
| `emit_sensitive_verbose_line(scan, io)` | 仅在 `--verbose` 且存在敏感扫描结果时输出一条计数聚合行 |

警告分类规则如下：

| 类别 | 判断条件 | 默认输出 | `--verbose` 输出 |
| --- | --- | --- | --- |
| `InternalOnly` | 以 `sensitive kind=` 开头，或旧格式中包含 ` evidence=` 且含 ` path=` / ` offset=` | 丢弃 | 丢弃 |
| `VerboseOnly` | 其他仅详细告警 | 丢弃 | 输出 |
| `Actionable` | 其余告警 | 输出 | 输出 |

敏感扫描聚合输出格式为：

```text
sensitive scan: 42 findings sanitized (high_entropy_string=40, access_token=2)
```

该输出不包含证据 ID、文件路径、偏移量或密钥内容。若扫描结果为 `None` 或总数为 0，则不输出任何行。

**本节来源**
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)

### 配置层

#### 仓库级配置

`.moonwiki.toml` 被视为不可信输入。`project_config.mbt` 解析受支持的 TOML 子集，并通过会话门面的信任域扫描拒绝敏感键，例如 provider、base_url、proxy、凭据和 pricing。安全键会被白名单过滤后应用到命令标志，且 CLI 显式参数始终优先。

支持的安全键包括：

| 配置键 | 说明 |
| --- | --- |
| `project.language` | 输出语言 |
| `project.output` | 输出目录 |
| `project.max_pages` | `auto` 或正整数 |
| `repository.include` | 包含 glob |
| `repository.exclude` | 排除 glob |
| `repository.max_files` | 最大文件数 |
| `repository.max_size_mib` | 最大字节数（MiB） |
| `monorepo.scope` | Monorepo 范围策略 |
| `monorepo.allow_partial` | 允许部分范围 |
| `monorepo.max_deep_packages` | 最大包深度 |
| `quality.require_citations` | 是否要求引用 |
| `quality.require_mermaid_check` | 是否要求 Mermaid 校验 |
| `quality.coverage_warn_below` | 覆盖率告警阈值 |

仓库配置只能收窄内置限制，不能放宽。超出安全信封的值会被钳制并输出警告。

**本节来源**
- [project_config.mbt:1-17](file://src/cli/project_config.mbt#L1-L17)
- [project_config.mbt:23-44](file://src/cli/project_config.mbt#L23-L44)
- [project_config.mbt:267-363](file://src/cli/project_config.mbt#L267-L363)
- [project_config.mbt:534-621](file://src/cli/project_config.mbt#L534-L621)
- [project_config.mbt:683-788](file://src/cli/project_config.mbt#L683-L788)
- [project_config.mbt:716-732](file://src/cli/project_config.mbt#L716-L732)

#### 用户级配置

用户级可信配置位于用户主目录下的 `.moonwiki/config.toml`，Windows 对应 `%USERPROFILE%\.moonwiki\config.toml`。它只接受以下五个键：

| 配置键 | 说明 |
| --- | --- |
| `model.provider` | 模型提供商 |
| `model.model` | 模型名称 |
| `model.base_url` | 模型 API 地址 |
| `model.token_env` | 保存 Token 的环境变量名 |
| `model.max_output_tokens` | 声明 provider 的真实输出上限，取值 256..16384 |

优先级顺序为：

1. 命令行显式参数
2. 用户级可信配置
3. 平台推断的 Token 环境变量名
4. 内置默认值

平台会依次探测 `DEEPSEEK_API_KEY`、`OPENAI_API_KEY`、`MOONWIKI_API_KEY`、`ANTHROPIC_API_KEY`、`GEMINI_API_KEY`、`AZURE_OPENAI_API_KEY`。只有命令行显式传入 `--token-env` 时，该变量名才可能回退为远程 Git 凭据；用户级配置或平台推断的名称不会自动复用，避免把模型 API Key 发送给 Git 远端。

`model.max_output_tokens` 是可信能力声明，不是每运行次数的硬配额。它参与契约驱动的单页输出预算推导：当 provider 未声明输出能力时，不再按 2048 硬上限猜测；已知能力与 `--max-output-tokens` 共同约束自适应恢复与有界恢复尝试。写入时由 `mw config --user set model.max_output_tokens <value>` 强制校验为 256..16384 的整数，否则返回退出码 2。

**本节来源**
- [user_config.mbt:1-18](file://src/cli/user_config.mbt#L1-L18)
- [user_config.mbt:20-29](file://src/cli/user_config.mbt#L20-L29)
- [user_config.mbt:74-98](file://src/cli/user_config.mbt#L74-L98)
- [user_config.mbt:127-151](file://src/cli/user_config.mbt#L127-L151)
- [user_config.mbt:150-186](file://src/cli/user_config.mbt#L150-L186)
- [user_config.mbt:188-253](file://src/cli/user_config.mbt#L188-L253)
- [user_config.mbt:222-231](file://src/cli/user_config.mbt#L222-L231)
- [user_config.mbt:264-273](file://src/cli/user_config.mbt#L264-L273)
- [user_config.mbt:306-455](file://src/cli/user_config.mbt#L306-L455)
- [user_config.mbt:456-474](file://src/cli/user_config.mbt#L456-L474)

### 退出码映射层

`exit_codes.mbt` 是唯一把领域错误转换为进程退出码的位置。

| 退出码 | 含义 |
| --- | --- |
| 0 | 成功 |
| 2 | 参数、用法或配置错误 |
| 3 | 仓库访问失败，例如网络、权限、Token、无效源或路径不存在 |
| 4 | 显式范围或页数约束导致 Monorepo 规划收缩且未传 `--allow-partial` |
| 5 | 达到 token 或成本上限，但保留了部分输出 |
| 6 | 严格校验失败，包括引用、链接、Mermaid、文档问题、引用审计、完整性软质量门禁或源码引用占比门禁 |
| 7 | 模型调用失败且无法重试 |
| 8 | 内部错误、取消、会话关闭或其他实现层失败 |

ADR-022 修订了范围收缩与 dry-run 的分类逻辑：

- `classify_generate_outcome_with_policy` 首先接受 `--dry-run` 预览，只要参数与配置正确就返回成功，即使计划发生收缩。
- 非 partial 结果直接返回成功。
- 若警告包含 `budget exhausted`，返回退出码 5。
- 仅当 `plan_included < plan_total`、未传 `--allow-partial`，且收缩不是由自动页数上限触发时，返回退出码 4。
- 自动页数上限触发的收缩属于系统选择，发布已规划子集并记录收缩警告，退出码为 0。

**本节来源**
- [exit_codes.mbt:1-9](file://src/cli/exit_codes.mbt#L1-L9)
- [exit_codes.mbt:10-28](file://src/cli/exit_codes.mbt#L10-L28)
- [exit_codes.mbt:31-44](file://src/cli/exit_codes.mbt#L31-L44)
- [exit_codes.mbt:46-99](file://src/cli/exit_codes.mbt#L46-L99)
- [exit_codes.mbt:101-141](file://src/cli/exit_codes.mbt#L101-L141)
- [exit_codes.mbt:121-154](file://src/cli/exit_codes.mbt#L121-L154)

## 架构总览

```mermaid
sequenceDiagram
participant Shell as "终端"
participant Main as "main.mbt"
participant Args as "args.mbt"
participant Cmd as "commands.mbt"
participant Format as "OutputFormat"
participant Progress as "progress.mbt"
participant Warnings as "warnings.mbt"
participant Persist as "persist.mbt"
participant Session as "api/session"
participant Core as "core/*"
participant Platform as "platform/*"
participant Exit as "exit_codes.mbt"
Shell->>Main : "mw generate https : //github.com/owner/repo --output-format json"
Main->>Args : "parse_args(argv)"
Args-->>Main : "Command.Generate(flags with output_format)"
Main->>Cmd : "run_generate_defaulted(flags, io)"
Cmd->>Format : "with_output_format(opts, flags.output_format)"
Format-->>Cmd : "PageJson 或 Markdown"
Cmd->>Persist : "run_generate_persist_at(...)"
Persist->>Session : "generate(options, run_control)"
Session->>Core : "规划、索引、上下文打包、生成"
Core->>Platform : "Git、模型、嵌入、文件系统"
Platform-->>Core : "快照、响应、文件"
Core-->>Session : "GenerationReport"
Session-->>Persist : "report + artifacts"
Persist->>Warnings : "visible_warnings + emit_warnings"
Persist->>Progress : "status 通道里程碑行"
Persist->>Exit : "classify_generate_outcome(report)"
Exit-->>Main : "退出码"
Main-->>Shell : "NDJSON 或人类可读摘要"
```

**图表来源**
- [main.mbt:23-50](file://src/cli/main.mbt#L23-L50)
- [commands.mbt:435-545](file://src/cli/commands.mbt#L435-L545)
- [commands.mbt:732-841](file://src/cli/commands.mbt#L732-L841)
- [commands.mbt:1104-1147](file://src/cli/commands.mbt#L1104-L1147)
- [persist.mbt:349-387](file://src/cli/persist.mbt#L349-L387)
- [persist.mbt:394-431](file://src/cli/persist.mbt#L394-L431)
- [persist.mbt:494-535](file://src/cli/persist.mbt#L494-L535)
- [persist.mbt:557-794](file://src/cli/persist.mbt#L557-L794)
- [output_format.mbt:17-47](file://src/core/document/output_format.mbt#L17-L47)
- [progress.mbt:260-424](file://src/cli/progress.mbt#L260-L424)
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)
- [exit_codes.mbt:107-128](file://src/cli/exit_codes.mbt#L107-L128)

## 详细命令参考

### `mw version`

打印 MoonWiki CLI 版本。当前实现中版本常量位于命令调度层，已随 v0.2.0 发布同步。

| 项目 | 值 |
| --- | --- |
| 语法 | `mw version` |
| 别名 | `--version`、`-v` |
| 必需参数 | 无 |
| 可选标志 | `--json`、`--verbose` |
| 输出 | 版本文本 |
| 成功退出码 | 0 |
| 失败退出码 | 0 |

**本节来源**
- [main.mbt:32-36](file://src/cli/main.mbt#L32-L36)
- [args.mbt:276-279](file://src/cli/args.mbt#L276-L279)
- [commands.mbt:1144-1146](file://src/cli/commands.mbt#L1144-L1146)
- [commands.mbt:230-230](file://src/cli/commands.mbt#L230-L230)

### `mw help`

显示用法信息。当没有提供子命令时也会返回帮助。

| 项目 | 值 |
| --- | --- |
| 语法 | `mw help` |
| 别名 | `--help`、`-h` |
| 必需参数 | 无 |
| 可选标志 | `--json`、`--verbose` |
| 输出 | 命令与标志说明 |
| 成功退出码 | 0 |

**本节来源**
- [main.mbt:37-40](file://src/cli/main.mbt#L37-L40)
- [args.mbt:276-287](file://src/cli/args.mbt#L276-L287)

### `mw init`

初始化仓库级配置、价格表模板与 `.gitignore` 建议。

| 项目 | 值 |
| --- | --- |
| 语法 | `mw init` |
| 必需参数 | 无 |
| 可选标志 | `--json`、`--verbose` |
| 写入内容 | `.moonwiki.toml`、`.moonwiki/pricing.toml` 模板、`.moonwiki/.gitignore` 建议 |
| 成功退出码 | 0 |
| 失败退出码 | 2、3、8 |

`init` 会创建仓库级配置文件，但不会把凭据值写入任何文件。价格表需要使用者自行填写模型单价。

**本节来源**
- [main.mbt:43-43](file://src/cli/main.mbt#L43-L43)
- [README.md:145-148](file://README.md#L145-L148)
- [README.md:157-167](file://README.md#L157-L167)

### `mw generate <source>`

从 Git 仓库或本地目录生成 Wiki。

#### 基本语法

```text
mw generate <source> [标志]
```

#### 主要参数

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `<source>` | 必需 | Git URL 或本地路径 |
| `--out <dir>` | `wiki` | 输出目录；也支持 Windows 绝对路径 |
| `--lang <zh\|en>` | `zh` | 输出语言 |
| `--output-format <json\|markdown>` | `json` | 页面输出协议；Markdown 仅作为 PageJson 的渲染产物存在，显式传入会在预检阶段返回退出码 2 |
| `--single-file` | 关 | 额外生成 `wiki.md` |
| `--branch` | 默认分支 | 指定远程分支 |
| `--tag` | 默认标签 | 指定远程标签 |
| `--commit` | 默认提交 | 指定远程提交引用 |
| `--subdir <path>` | 无 | 只分析子目录 |
| `--include <glob>` | 无 | 追加包含规则 |
| `--exclude <glob>` | 内置规则 | 追加排除规则 |
| `--max-pages <n\|auto>` | `auto` | 页面数上限；最终封顶 30 |
| `--max-cost <usd>` | 未设置 | 美元硬上限，需价格表 |
| `--max-tokens <n>` | 未设置 | token 硬上限 |
| `--max-output-tokens <n>` | 契约派生 | 覆盖单页输出预算（256..16384）；自动值由 DocKind 字数×语言+JSON结构开销+余量派生，并受可信用户配置 `model.max_output_tokens` 约束 |
| `--min-source-citation-ratio <0..1>` | 0.6 | 源码引用占比质量阈值；0 禁用；仓库配置只能提高到 ≥0.60；默认告警，`--strict-quality` 或 `validate --strict` 才阻断 |
| `--thin-max-files <0..8>` | 1 | thin 包文件阈值 |
| `--thin-max-bytes <4096..65536>` | 4096 | thin 包字节阈值 |
| `--scope <auto\|all\|changed\|packages:<glob>>` | `auto` | Monorepo 范围策略 |
| `--package <glob>` | 无 | 强制纳入包 |
| `--exclude-package <glob>` | 无 | 强制排除包 |
| `--allow-partial` | 关 | 允许部分范围生成 |
| `--allow-large-repo` | 关 | 放宽仓库限制并解锁 `--scope all` |
| `--strict-quality` | 关 | 把完整性软质量与源码引用占比门禁从告警升级为阻断发布（exit 6） |
| `--model <name>` | 用户配置 | 覆盖模型 |
| `--provider <name>` | `openai-compatible` | 模型提供商 |
| `--base-url <url>` | 用户配置 | 模型 API 地址 |
| `--proxy <url>` | 环境变量 | HTTP/HTTPS 代理 |
| `--no-proxy` | 关 | 本次禁用代理 |
| `--ca-bundle <path>` | 环境变量 | 自定义 CA 证书 |
| `--timeout-ms <ms>` | 平台默认 | HTTP 请求超时 |
| `--api-version <ver>` | 空 | 模型 API 版本 |
| `--deployment <name>` | 空 | 模型部署名 |
| `--token-env <ENV>` | 平台推断 | 读取 Token 的环境变量名 |
| `--source-token-env <ENV>` | 回退 `--token-env` | 仅用于远程 Git 凭据 |
| `--embed` | 关 | v0.2 特性被拒绝 |
| `--index <dir>` | `.moonwiki/index` | 索引输出目录 |
| `--source-links <relative\|remote\|none>` | `relative` | 引用链接形式 |
| `--dry-run` | 关 | 只输出计划与成本估算，预览成功时返回退出码 0 |
| `--force` | 关 | 覆盖人工修改页面 |
| `--json` | 关 | 机器可读 NDJSON 输出 |
| `--verbose` | 关 | 详细日志 |
| `--no-progress` | 关 | 关闭人类可读进度状态行 |

#### 行为说明

- `--max-cost` 必须配合 `.moonwiki/pricing.toml` 中对应模型的行；否则返回退出码 2，并提示先初始化价格表或使用 `--max-tokens`。
- `--scope all` 必须配合 `--allow-large-repo`。
- `--max-pages auto` 会根据仓库规模选择 10、18 或 25，最终不超过 30。
- 页面少于 6 页时会输出内容可能不足的警告。
- `--dry-run` 不写产物、不调用模型；即使计划收缩也返回退出码 0，除非参数或配置本身非法。
- JSON 模式输出 NDJSON；人类可读模式输出 `run_id`、`pages`、`chunks_built`、`partial`、`tokens`、`cost_cents` 及警告。
- 人类可读状态行通过 `Stdio.status` 输出，默认写入标准错误，但语义独立于警告与错误。
- `--no-progress` 关闭人类可读状态行，不影响警告、错误、NDJSON 与终端摘要。
- `--json` 隐含关闭人类可读状态通道。
- `--output-format markdown` 不在 CLI 参数边界放行，而是由 `generate` 与 `update` 在获取快照或调用模型之前返回 `InvalidInput`，最终映射为退出码 2。
- `--output-format` 的未知取值会返回 `ArgError`，最终映射为退出码 2。
- `--strict-quality` 把占位/空壳页、字数不足、逐章字数不足、来源数不足、图表数不足以及源码引用占比低于 `--min-source-citation-ratio` 的质量问题从告警升级为阻断发布，返回退出码 6。
- 自动页数上限触发的规划收缩不再返回退出码 4；只有显式 `--max-pages <n>` 导致的收缩且未传 `--allow-partial` 时才返回 4。
- 实际发布路径由 `persist.mbt` 负责：先恢复中断的工作区事务，再读取 `.moonwiki/state.json`，执行协议门控，构建 wiki、`SUMMARY.md`、`report.json`、`coverage.*`、`.moonwiki/scope.json` 与 BM25 索引，最后通过 `publish_artifacts_seam` 原子写入。
- 如果上一次状态使用了已退役的 `prompt_version`，且未传 `--force`，会拒绝继续携带手动编辑；`--force` 会重新生成全部页面。
- 非 dry-run 生成会把 `pricing_source` 与 `pricing_updated_at` 附加到 `report.json`，前提是价格表中存在该模型的定价行。
- 所有页面都因模型失败时，原本成功的 outcome 会被升级为 exit 7。

#### 产物

| 位置 | 内容 |
| --- | --- |
| `wiki/` | 页面、`SUMMARY.md`、`report.json`、`coverage.md`、`coverage.json` |
| `wiki.md` | 仅在 `--single-file` 时生成 |
| `.moonwiki/state.json` | 状态文件 |
| `.moonwiki/scope.json` | 范围与评分 |
| `.moonwiki/index/chunks.jsonl` | chunk 语料 |
| `.moonwiki/index/manifest.json` | 索引清单 |

#### JSON 模式输出

`--json` 模式下，标准输出为 NDJSON 行。生成结束时输出 `run_finished` 事件，包含：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `type` | 字符串 | 固定为 `run_finished` |
| `run_id` | 字符串 | 本次运行标识 |
| `command` | 字符串 | 固定为 `generate` |
| `exit_code` | 整数 | 由 `classify_generate_outcome` 决定 |
| `accepted` | 整数 | 成功生成的页面数 |
| `failed` | 整数 | 失败的页面数 |
| `chunks_built` | 整数 | 构建的 chunk 数量 |
| `partial` | 布尔 | 是否因预算或范围产生部分结果 |
| `committed_tokens` | 整数 | 已提交的 token 数 |
| `committed_cost_cents` | 整数 | 已承诺的成本（美分） |
| `planned_pages` | 整数 | 计划页数 |
| `included_count` | 整数 | 实际纳入范围的文件或包数 |
| `warnings` | 字符串数组 | 经过 `visible_warnings` 过滤后的可操作告警 |

**本节来源**
- [args.mbt:20-96](file://src/cli/args.mbt#L20-L96)
- [args.mbt:135-140](file://src/cli/args.mbt#L135-L140)
- [args.mbt:311-602](file://src/cli/args.mbt#L311-L602)
- [args.mbt:544-550](file://src/cli/args.mbt#L544-L550)
- [args.mbt:668-669](file://src/cli/args.mbt#L668-L669)
- [args.mbt:726-727](file://src/cli/args.mbt#L726-L727)
- [commands.mbt:119-123](file://src/cli/commands.mbt#L119-L123)
- [commands.mbt:435-545](file://src/cli/commands.mbt#L435-L545)
- [commands.mbt:533-592](file://src/cli/commands.mbt#L533-L592)
- [commands.mbt:621-693](file://src/cli/commands.mbt#L621-693)
- [commands.mbt:732-841](file://src/cli/commands.mbt#L732-L841)
- [commands.mbt:1095-1100](file://src/cli/commands.mbt#L1095-L1100)
- [commands.mbt:1104-1147](file://src/cli/commands.mbt#L1104-L1147)
- [persist.mbt:349-387](file://src/cli/persist.mbt#L349-L387)
- [persist.mbt:394-431](file://src/cli/persist.mbt#L394-L431)
- [persist.mbt:494-535](file://src/cli/persist.mbt#L494-L535)
- [persist.mbt:557-794](file://src/cli/persist.mbt#L557-L794)
- [persist.mbt:191-243](file://src/cli/persist.mbt#L191-L243)
- [persist.mbt:249-279](file://src/cli/persist.mbt#L249-L279)
- [output_format.mbt:1-55](file://src/core/document/output_format.mbt#L1-L55)
- [progress.mbt:260-424](file://src/cli/progress.mbt#L260-L424)
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)
- [generate.mbt:45-51](file://src/app/usecases/generate.mbt#L45-L51)
- [generate.mbt:495-529](file://src/app/usecases/generate.mbt#L495-L529)
- [generate.mbt:734-740](file://src/app/usecases/generate.mbt#L734-L740)
- [generate.mbt:1148-1155](file://src/app/usecases/generate.mbt#L1148-L1155)
- [exit_codes.mbt:121-154](file://src/cli/exit_codes.mbt#L121-L154)
- [README.md:180-208](file://README.md#L180-L208)
- [product-spec.md:286-314](file://docs/product-spec.md#L286-L314)
- [operations-and-release.md:56-58](file://docs/operations-and-release.md#L56-L58)

### `mw update [path]`

基于已有状态增量更新 Wiki。

#### 基本语法

```text
mw update [path] [标志]
```

#### 主要参数

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `[path]` | 当前目录 | Git URL 或本地路径 |
| `--snapshot <path>` | 无 | 显式快照路径 |
| `--lang <zh\|en>` | `zh` | 输出语言 |
| `--output-format <json\|markdown>` | `json` | 页面输出协议；Markdown 仅作为 PageJson 的渲染产物存在，显式传入会在预检阶段返回退出码 2 |
| `--model <name>` | 用户配置 | 覆盖模型 |
| `--provider <name>` | `openai-compatible` | 模型提供商 |
| `--base-url <url>` | 用户配置 | 模型 API 地址 |
| `--token-env <ENV>` | 平台推断 | 读取 Token 的环境变量名 |
| `--source-token-env <ENV>` | 回退 `--token-env` | 仅用于远程 Git 凭据 |
| `--proxy <url>` | 环境变量 | HTTP/HTTPS 代理 |
| `--no-proxy` | 关 | 本次禁用代理 |
| `--ca-bundle <path>` | 环境变量 | 自定义 CA 证书 |
| `--timeout-ms <ms>` | 平台默认 | HTTP 请求超时 |
| `--api-version <ver>` | 空 | 模型 API 版本 |
| `--deployment <name>` | 空 | 模型部署名 |
| `--subdir <path>` | 无 | 只分析子目录 |
| `--branch` | 默认分支 | 指定远程分支 |
| `--tag` | 默认标签 | 指定远程标签 |
| `--commit` | 默认提交 | 指定远程提交引用 |
| `--max-tokens <n>` | 未设置 | token 硬上限 |
| `--max-cost <usd>` | 未设置 | 美元硬上限，需价格表 |
| `--max-output-tokens <n>` | 契约派生 | 覆盖单页输出预算（256..16384）；自动值受可信用户配置 `model.max_output_tokens` 与 provider 能力约束 |
| `--min-source-citation-ratio <0..1>` | 0.6 | 源码引用占比质量阈值；默认告警，`--strict-quality` 或 `validate --strict` 才阻断 |
| `--thin-max-files <0..8>` | 1 | thin 包文件阈值 |
| `--thin-max-bytes <4096..65536>` | 4096 | thin 包字节阈值 |
| `--scope <auto\|all\|changed\|packages:<glob>>` | `auto` | Monorepo 范围策略 |
| `--package <glob>` | 无 | 强制纳入包 |
| `--exclude-package <glob>` | 无 | 强制排除包 |
| `--allow-partial` | 关 | 允许部分范围 |
| `--allow-large-repo` | 关 | 放宽仓库限制 |
| `--strict-quality` | 关 | 把完整性软质量与源码引用占比门禁从告警升级为阻断发布（exit 6） |
| `--dry-run` | 关 | 只输出计划与成本估算，预览成功时返回退出码 0 |
| `--force` | 关 | 覆盖人工修改页面 |
| `--json` | 关 | 机器可读 NDJSON 输出 |
| `--verbose` | 关 | 详细日志 |
| `--no-progress` | 关 | 关闭人类可读进度状态行 |

#### 行为说明

- `update` 会先重建索引以获取基线快照，再执行增量更新。
- 无变更时不会产生模型调用。
- JSON 模式输出 `run_id`、`regenerated`、`carried_forward`、`chunks_built`、`partial`、`no_change`、`tokens`、`cost_cents` 及警告。
- 人类可读模式输出 `run_id`、`regenerated`、`carried_forward`、`chunks_built`、`partial`、`no_change` 及警告。
- 人类可读状态行通过 `Stdio.status` 输出，默认写入标准错误，但语义独立于警告与错误。
- `--no-progress` 关闭人类可读状态行，不影响警告、错误、NDJSON 与终端摘要。
- `--json` 隐含关闭人类可读状态通道。
- `--output-format` 通过 `generate_flags_of_update` 透传到内部 `GenerateFlags`，因此增量更新与初始生成共享相同的输出协议、schema、状态版本与引用检查行为。
- `--output-format markdown` 不在 CLI 参数边界放行，而是在 `update` 与 `update_incremental` 中返回 `InvalidInput`，最终映射为退出码 2。
- `--strict-quality` 对增量更新采用与初始生成相同的完整性与源码引用占比门禁语义。
- `--dry-run` 预览同样适用 ADR-022 的退出码规则：参数与配置合法时返回 0，即使计划收缩也不会返回 4。

**本节来源**
- [args.mbt:98-152](file://src/cli/args.mbt#L98-L152)
- [args.mbt:182-185](file://src/cli/args.mbt#L182-L185)
- [args.mbt:604-800](file://src/cli/args.mbt#L604-L800)
- [args.mbt:794-800](file://src/cli/args.mbt#L794-L800)
- [commands.mbt:173-178](file://src/cli/commands.mbt#L173-L178)
- [commands.mbt:695-785](file://src/cli/commands.mbt#L695-L785)
- [commands.mbt:787-800](file://src/cli/commands.mbt#L787-L800)
- [commands.mbt:861-961](file://src/cli/commands.mbt#L861-L961)
- [commands.mbt:1000-1040](file://src/cli/commands.mbt#L1000-L1040)
- [commands.mbt:1061-1115](file://src/cli/commands.mbt#L1061-L1115)
- [update.mbt:41-47](file://src/app/usecases/update.mbt#L41-L47)
- [update.mbt:1596-1602](file://src/app/usecases/update.mbt#L1596-L1602)
- [output_format.mbt:1-55](file://src/core/document/output_format.mbt#L1-L55)
- [progress.mbt:260-424](file://src/cli/progress.mbt#L260-L424)
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)
- [README.md:157-167](file://README.md#L157-L167)

### `mw validate [path]`

校验链接、Mermaid、frontmatter；当存在 PageIr 或 snapshot 时还会校验引用。

| 项目 | 值 |
| --- | --- |
| 语法 | `mw validate [path]` |
| 可选参数 | `[path]`，默认为 wiki 目录 |
| 可选标志 | `--json`、`--verbose`、`--strict`、`--min-source-citation-ratio` |
| 成功退出码 | 0 |
| 校验失败退出码 | 6 |

校验失败时返回退出码 6，并在标准错误输出错误信息。JSON 模式适合在 CI 中做自动化判定。

**更新** `validate` 现在通过 `build_repo_inventory_policy` 读取 `.moonwiki.toml` 中的 `repository.include`、`repository.exclude`、`repository.max_files` 与 `repository.max_size_mib`，并只收窄内置清单限制；随后通过 `session.rebuild_index` 重建零模型快照，再对 wiki 页面执行 frontmatter、links、mermaid、citation audit 与源码引用占比检查。

**本节来源**
- [main.mbt:44-44](file://src/cli/main.mbt#L44-L44)
- [args.mbt:154-165](file://src/cli/args.mbt#L154-L165)
- [commands.mbt:2500-2699](file://src/cli/commands.mbt#L2500-L2699)
- [commands.mbt:2552-2561](file://src/cli/commands.mbt#L2552-L2561)
- [exit_codes.mbt:130-141](file://src/cli/exit_codes.mbt#L130-L141)
- [README.md:157-167](file://README.md#L157-L167)

### `mw search <query>`

使用本地 BM25 检索源码。每次搜索都会从源码重建索引；`--json` 只返回摘要，不包含 path、行号、分数或文本。

| 项目 | 值 |
| --- | --- |
| 语法 | `mw search <query> [source]` |
| 必需参数 | `<query>` |
| 可选参数 | `[source]`，默认为当前目录 |
| 可选标志 | `--limit <n>`、`--json`、`--verbose`、`--subdir <path>` |
| 成功退出码 | 0 |
| 失败退出码 | 2、3、8 |

**更新** `search` 现在通过 `build_repo_inventory_policy` 加载 `.moonwiki.toml` 的可信过滤清单，使 `include`、`exclude`、`max_files` 与 `max_size_mib` 对 BM25 搜索生效；它仍然保持零模型、零网络。

**本节来源**
- [args.mbt:167-177](file://src/cli/args.mbt#L167-L177)
- [main.mbt:45-45](file://src/cli/main.mbt#L45-L45)
- [commands.mbt:2268-2375](file://src/cli/commands.mbt#L2268-L2375)
- [commands.mbt:2286-2295](file://src/cli/commands.mbt#L2286-L2295)
- [README.md:157-167](file://README.md#L157-L167)
- [README.md:210-219](file://README.md#L210-L219)

### `mw index rebuild [path]`

仅重建索引，不调用生成模型。

| 项目 | 值 |
| --- | --- |
| 语法 | `mw index rebuild [path]` |
| 可选参数 | `[path]` |
| 可选标志 | `--json`、`--verbose`、`--subdir <path>`、`--embed`、`--index <dir>` |
| 成功退出码 | 0 |
| 失败退出码 | 2、3、8 |

`--embed` 在当前版本中作为 v0.2 特性被拒绝，而不是静默忽略。

**更新** `index rebuild` 与 `generate` 共享 `persist.mbt` 中的工作区恢复、状态读取、协议门控与发布事务路径；损坏的 `.moonwiki/state.json` 会阻止后续工作，而不是静默覆盖。

**本节来源**
- [args.mbt:179-191](file://src/cli/args.mbt#L179-L191)
- [main.mbt:46-46](file://src/cli/main.mbt#L46-L46)
- [persist.mbt:111-131](file://src/cli/persist.mbt#L111-L131)
- [persist.mbt:191-243](file://src/cli/persist.mbt#L191-L243)
- [README.md:157-167](file://README.md#L157-L167)

### `mw config get/set/list`

管理仓库级配置和用户级可信配置。

#### 仓库级配置

| 动作 | 语法 | 说明 |
| --- | --- | --- |
| list | `mw config list` | 列出仓库级有效配置 |
| get | `mw config get <key>` | 读取仓库级配置项 |
| set | `mw config set <key> <value>` | 写入仓库级配置项 |
| pricing | `mw config pricing <init\|set\|list>` | 管理价格表 |

仓库级配置只接受安全键。写入 provider、base_url、proxy、CA、model、pricing 等敏感键会返回退出码 2。

#### 用户级配置

| 动作 | 语法 | 说明 |
| --- | --- | --- |
| list | `mw config --user list` | 列出用户级配置 |
| get | `mw config --user get <key>` | 读取用户级配置项 |
| set | `mw config --user set <key> <value>` | 写入用户级配置项 |

用户级配置只接受 `model.provider`、`model.model`、`model.base_url`、`model.token_env`、`model.max_output_tokens`。`model.token_env` 必须是环境变量名，不能是 Token 值；`model.max_output_tokens` 必须是 256..16384 的整数。

**本节来源**
- [args.mbt:193-221](file://src/cli/args.mbt#L193-L221)
- [project_config.mbt:783-800](file://src/cli/project_config.mbt#L783-L800)
- [user_config.mbt:306-455](file://src/cli/user_config.mbt#L306-L455)
- [user_config.mbt:456-474](file://src/cli/user_config.mbt#L456-L474)
- [README.md:96-143](file://README.md#L96-L143)

### `mw doctor`

检查 git、模型、Token、磁盘与平台。

| 项目 | 值 |
| --- | --- |
| 语法 | `mw doctor` |
| 可选标志 | `--json`、`--verbose` |
| 成功退出码 | 0 |
| 失败退出码 | 2、3、8 |

**本节来源**
- [args.mbt:216-221](file://src/cli/args.mbt#L216-L221)
- [main.mbt:48-48](file://src/cli/main.mbt#L48-L48)
- [README.md:157-167](file://README.md#L157-L167)

### 离线评测命令 `moonwiki-eval`

`moonwiki-eval` 是独立的离线评测二进制，负责 recording、replay、L3 rubric/support/localization、benchmark、perf、deterministic-shadow 与 generator-ab 模式。

| 项目 | 值 |
| --- | --- |
| 语法 | `moonwiki-eval [--mode run|record|replay|rubric|support|localization|bench|perf|deterministic-shadow|generator-ab] [--fixture NAME] [--fixture-file PATH] [--replay-file PATH] [--runs N] [--live] [--provider NAME] [--model NAME] [--base-url URL] [--token-env NAME] [--timeout-ms N] [--json]` |
| 必需参数 | 无；不同 mode 有不同必填标志 |
| 可选标志 | 见下表 |
| 成功退出码 | 0 |
| 失败退出码 | 1、2 |

#### 重要标志

| 标志 | 说明 |
| --- | --- |
| `--mode` | 评测模式；默认 `run` |
| `--fixture` | 内置 fixture 名称；`rubric` 默认 `rubric-calibration`，`support` 与 `localization` 默认 `support-full` |
| `--fixture-file` | 真实页面 JSON 路径；仅 `rubric` 与 `support` 模式支持，且必须配合 `--live` |
| `--replay-file` | replay 模式必需的录制文件 |
| `--runs` | rubric 模式每页 judge 次数，默认 3，取值 1..100 |
| `--live` | 使用真实 provider 执行 L3 judge；offline tests 与 CI 不使用 |
| `--provider` | live 模式的 provider 名称，默认 `openai-compatible` |
| `--model` | live 模式 judge 模型 |
| `--base-url` | live 模式模型 API 地址 |
| `--token-env` | 持有凭据的环境变量名 |
| `--timeout-ms` | live 请求超时毫秒，默认 300000，取值 1..3600000 |
| `--json` | 报告模式始终输出机器可读 JSON |

#### Judge 输出上限

L3 rubric judge 请求的 `max_output_tokens` 已提升到 2048。judge 输出仍被严格解析为 `{ dimensions, rationale }`，未知字段、缺失维度、非整数等级或越界等级都会返回 `JudgeError`，不会把意外输出记为零分。

**本节来源**
- [eval_main.mbt:1-101](file://src/eval/main.mbt#L1-L101)
- [eval_main.mbt:117-285](file://src/eval/main.mbt#L117-L285)
- [eval_main.mbt:323-505](file://src/eval/main.mbt#L323-L505)
- [eval_main.mbt:515-546](file://src/eval/main.mbt#L515-L546)
- [eval_judge.mbt:22-126](file://src/eval/judge.mbt#L22-L126)
- [eval_judge.mbt:281-319](file://src/eval/judge.mbt#L281-L319)
- [eval_judge.mbt:325-416](file://src/eval/judge.mbt#L325-L416)
- [eval_judge.mbt:448-618](file://src/eval/judge.mbt#L448-L618)
- [eval_judge.mbt:733-800](file://src/eval/judge.mbt#L733-L800)

## 依赖关系分析

```mermaid
graph LR
Args["args.mbt"] --> Main["main.mbt"]
Main --> Commands["commands.mbt"]
Commands --> ExitCodes["exit_codes.mbt"]
Commands --> ProjectConfig["project_config.mbt"]
Commands --> UserConfig["user_config.mbt"]
Commands --> Progress["progress.mbt"]
Commands --> Warnings["warnings.mbt"]
Commands --> Persist["persist.mbt"]
Commands --> OutputFormat["document/output_format.mbt"]
ProjectConfig --> Session["api/session"]
UserConfig --> Session
Commands --> Session
Session --> Core["core/*"]
Session --> Platform["platform/*"]
```

**图表来源**
- [main.mbt:1-51](file://src/cli/main.mbt#L1-L51)
- [commands.mbt:1-10](file://src/cli/commands.mbt#L1-L10)
- [args.mbt:1-18](file://src/cli/args.mbt#L1-L18)
- [project_config.mbt:1-17](file://src/cli/project_config.mbt#L1-L17)
- [user_config.mbt:1-18](file://src/cli/user_config.mbt#L1-L18)
- [exit_codes.mbt:1-9](file://src/cli/exit_codes.mbt#L1-L9)
- [progress.mbt:200-258](file://src/cli/progress.mbt#L200-L258)
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)
- [persist.mbt:1-25](file://src/cli/persist.mbt#L1-L25)
- [output_format.mbt:1-55](file://src/core/document/output_format.mbt#L1-L55)

CLI 层不直接持有业务规则，而是通过 `api/session` 与 `core`、`platform` 交互。配置层通过信任域白名单与钳制逻辑保证仓库配置只能收窄系统限制，不能放宽。输出协议选择属于 CLI 与核心文档层的契约：`args.mbt` 负责词法解析，`commands.mbt` 负责传递，`core/document/output_format.mbt` 负责协议、schema 与状态版本，`progress.mbt` 与 `warnings.mbt` 属于展示层，不参与领域决策。`validate` 与 `search` 现在通过 `build_repo_inventory_policy` 复用仓库清单收窄逻辑，`index rebuild` 与 `generate` 共享 `persist.mbt` 的事务与状态持久化路径。

**本节来源**
- [README.md:23-52](file://README.md#L23-L52)
- [project_config.mbt:1-17](file://src/cli/project_config.mbt#L1-L17)
- [user_config.mbt:1-18](file://src/cli/user_config.mbt#L1-L18)
- [output_format.mbt:1-55](file://src/core/document/output_format.mbt#L1-L55)
- [commands.mbt:333-359](file://src/cli/commands.mbt#L333-L359)
- [commands.mbt:2286-2295](file://src/cli/commands.mbt#L2286-L2295)
- [commands.mbt:2552-2561](file://src/cli/commands.mbt#L2552-L2561)
- [persist.mbt:1-25](file://src/cli/persist.mbt#L1-L25)

## 性能与成本注意事项

- `--dry-run` 只输出页面计划与成本估算，不写产物、不调用模型；预览成功时返回退出码 0。
- `--max-tokens` 不需要价格表即可生效。
- `--max-cost` 需要 `.moonwiki/pricing.toml` 中对应模型的输入与输出单价；缺少价格表时返回退出码 2。
- `--max-pages auto` 会根据仓库规模选择 10、18 或 25，最终封顶 30；自动收缩发布已规划子集并告警，不再返回退出码 4。
- `--max-output-tokens` 覆盖契约驱动的单页输出预算；未设置时由 DocKind 字数、语言与 JSON 结构开销派生，并受可信用户配置 `model.max_output_tokens` 约束。
- `--min-source-citation-ratio` 默认 0.6，0 表示禁用；仓库配置只能提高到 ≥0.60；默认告警，`--strict-quality` 或 `validate --strict` 才阻断。
- `--scope changed` 在无 git-diff 输入时会降级为 `auto`，并显式告警。
- `--allow-large-repo` 只能由命令行显式传入，仓库配置不能放宽仓库限制。
- `report.json` 的 `generated_at` 是确定性占位时间戳，不读取时钟，以保证产物可复现。
- `mw search` 每次从源码重建 BM25 索引；`--json` 只返回摘要。
- 人类可读进度行只在非 JSON 模式且未设置 `--no-progress` 时输出。
- JSON 模式下的 `run_finished` 事件包含过滤后的警告列表，便于脚本解析。
- 敏感扫描聚合行只在 `--verbose` 且存在命中时输出，且不包含证据细节。
- `--output-format markdown` 不再作为独立输出协议；它在 `generate` 与 `update` 中提前返回退出码 2，不会发送模型请求，也不会产生工作区状态。
- `--output-format json` 是默认且推荐的生产协议；它的 schema、state 版本与指纹与 `page-json@1+citation-render@1` 绑定，便于比较不同构建的产物。
- 未知 provider 输出上限不再按 2048 硬上限猜测；可信用户配置中的 `model.max_output_tokens` 应反映 provider 真实能力。
- 每页自适应恢复尝试同样先 reserve/settle 并计入运行 token 总量，默认最多 3 个自适应回合。
- `validate` 与 `search` 现在读取 `.moonwiki.toml` 的 `include`、`exclude`、`max_files`、`max_size_mib`，但只能收窄内置限制。
- `index rebuild` 与 `generate` 共享损坏状态保护、协议门控与发布事务；损坏的 `.moonwiki/state.json` 会停止命令，而不是静默覆盖。
- `moonwiki-eval` 的 L3 rubric judge 输出上限为 2048 tokens；`--fixture-file` 只能在 `rubric` 或 `support` 模式中使用，并且必须配合 `--live`。

**本节来源**
- [commands.mbt:418-498](file://src/cli/commands.mbt#L418-L498)
- [commands.mbt:533-559](file://src/cli/commands.mbt#L533-L559)
- [commands.mbt:732-841](file://src/cli/commands.mbt#L732-L841)
- [commands.mbt:1095-1100](file://src/cli/commands.mbt#L1095-L1100)
- [commands.mbt:1104-1147](file://src/cli/commands.mbt#L1104-L1147)
- [commands.mbt:333-359](file://src/cli/commands.mbt#L333-L359)
- [commands.mbt:2286-2295](file://src/cli/commands.mbt#L2286-L2295)
- [commands.mbt:2552-2561](file://src/cli/commands.mbt#L2552-L2561)
- [output_format.mbt:1-55](file://src/core/document/output_format.mbt#L1-L55)
- [progress.mbt:1-18](file://src/cli/progress.mbt#L1-L18)
- [progress.mbt:513-558](file://src/cli/progress.mbt#L513-L558)
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)
- [project_config.mbt:650-677](file://src/cli/project_config.mbt#L650-L677)
- [user_config.mbt:456-474](file://src/cli/user_config.mbt#L456-L474)
- [exit_codes.mbt:121-154](file://src/cli/exit_codes.mbt#L121-L154)
- [persist.mbt:111-131](file://src/cli/persist.mbt#L111-L131)
- [persist.mbt:191-243](file://src/cli/persist.mbt#L191-L243)
- [eval_main.mbt:70-99](file://src/eval/main.mbt#L70-L99)
- [eval_main.mbt:250-265](file://src/eval/main.mbt#L250-L265)
- [eval_judge.mbt:281-319](file://src/eval/judge.mbt#L281-L319)
- [README.md:180-219](file://README.md#L180-L219)
- [product-spec.md:286-314](file://docs/product-spec.md#L286-L314)
- [operations-and-release.md:56-58](file://docs/operations-and-release.md#L56-L58)

## 故障排查指南

### 常见退出码与处理

| 退出码 | 典型原因 | 建议操作 |
| --- | --- | --- |
| 2 | 缺少 `<source>`、未知标志、`--max-cost` 缺少价格表、`--output-format` 取值非法、显式传入 `--output-format markdown`、写入敏感配置键、`model.max_output_tokens` 超出 256..16384、`--fixture-file` 未配合 `--live` 或使用了不支持的模式 | 检查参数、运行 `mw config pricing init`、改用 `--max-tokens`、使用 `--output-format json`、修正用户级配置 |
| 3 | 网络不可达、权限不足、Token 缺失、无效 Git 源 | 检查 `--source-token-env`、代理、CA、SSH 与 HTTPS 凭据 |
| 4 | 显式 `--max-pages <n>` 或仓库配置导致 Monorepo 规划收缩且未传 `--allow-partial` | 添加 `--allow-partial`、缩小范围，或改用 `--max-pages auto` |
| 5 | 达到 token 或成本上限 | 提高 `--max-tokens`、`--max-cost`，或缩小范围 |
| 6 | 严格校验失败、`--strict-quality` 阻断、`validate --strict` 失败 | 查看警告中的 `[category:code xN]` 诊断，修复引用、链接、Mermaid、frontmatter、完整性或源码引用占比问题 |
| 7 | 模型调用失败且无法重试 | 检查 `--provider`、`--base-url`、`--token-env`、代理与 CA |
| 8 | 内部错误、取消、会话关闭 | 查看 `--verbose` 输出，收集完整错误栈 |

### 输出协议相关排查

| 现象 | 可能原因 | 建议操作 |
| --- | --- | --- |
| `--output-format foo` 返回退出码 2 | 只接受 `json` 与 `markdown` | 改为 `--output-format json` |
| `--output-format markdown` 立即返回退出码 2 | 显式 Markdown 协议已退役，预检阶段拒绝 | 移除该标志，恢复默认 `json` |
| Markdown 模式仍然报告引用失败 | 应使用 `json` 才能启用机器校验 | 默认使用 `json`；`markdown` 不再进入生成流程 |
| 状态文件中 `prompt_version` 不是 `page-json@1+citation-render@1` | 使用了历史状态或旧指纹 | 确认是否需要重新生成；CI 中应固定协议 |
| 同一仓库多次生成的指纹不一致 | 切换了 `--output-format` 或升级了引用渲染契约 | 保持 `--output-format` 稳定，或在比较前显式指定 |
| 期望 strict JSON 却收到普通 Markdown | 显式传入了 `markdown` | 移除 `--output-format markdown`，恢复默认 `json` |

### 范围收缩与 dry-run 排查

| 现象 | 可能原因 | 建议操作 |
| --- | --- | --- |
| 自动页数上限收缩后退出码为 0 | ADR-022 把 auto 收缩视为系统选择 | 查看收缩警告与 `run_finished.partial`；如需完全控制，显式设置 `--max-pages <n>` 并传 `--allow-partial` |
| 显式 `--max-pages <n>` 收缩后退出码为 4 | 用户明确约束了页数但未允许部分结果 | 添加 `--allow-partial`，或降低 `--max-pages` |
| `--dry-run` 返回退出码 0，但计划被收缩 | dry-run 是只读预览 | 根据收缩警告调整范围、包过滤或 `--max-pages` |
| 非 TTY 环境收缩后退出码为 4 | 显式范围或页数约束未传 `--allow-partial` | 在流水线中添加 `--allow-partial`，或显式限定范围 |

### 进度与状态排查

| 现象 | 可能原因 | 建议操作 |
| --- | --- | --- |
| 没有任何进度行 | 使用了 `--json` 或 `--no-progress` | 移除 `--no-progress`，或在脚本中解析 NDJSON |
| ETA 一直显示 `estimating` | 尚未完成首个页面 | 等待首个 `page.done` 或 `page.failed` |
| 页面编号不连续 | 页面按阶段并发调度 | 这是预期行为，应以 `run_finished.accepted` 与 `failed` 为准 |
| 长页面 ID 被截断 | 人类显示上限为 48 个字符 | 查看 JSON 事件中的完整 page id |
| 模型重试频繁 | 网络抖动或配额限制 | 结合 `model.retry` 事件中的 attempt、delay_ms 与 class 排查 |
| 模型调用失败 | 认证、代理、base_url 或配额问题 | 检查 `model.failed` 事件与 `--verbose` 输出 |

### 警告与敏感信息排查

| 现象 | 可能原因 | 建议操作 |
| --- | --- | --- |
| 终端看不到敏感扫描明细 | 明细被归类为 `InternalOnly` | 查看 `report.json.sensitive_scan` 或添加 `--verbose` |
| `--verbose` 仍无敏感扫描行 | 扫描结果为 `None` 或总数为 0 | 确认上游是否附加了敏感扫描摘要 |
| 同一警告出现多次 | 原始警告列表未去重 | CLI 的 `visible_warnings` 已去重；脚本应解析 JSON 而非正则匹配 stderr |
| 预算告警被过滤 | 告警被标记为仅详细或内部 | 使用 `--verbose` 或检查 `run_finished.warnings` |
| 看到 `validation-failed` 警告 | 页面未通过 contract、citation audit、links、mermaid 或 frontmatter 检查 | 查看警告末尾的 `[category:code xN]` 诊断，定位具体校验项 |
| 完整性或源码引用占比告警未阻断 | 默认 `--strict-quality` 为关 | 添加 `--strict-quality` 或 `validate --strict` 以启用阻断 |

### 凭据相关排查

- 私有仓库使用 `--source-token-env`。
- 模型使用 `--token-env` 或用户级 `model.token_env`。
- 只有命令行显式给出的 `--token-env` 才会回退为 Git 凭据。
- 用户级配置或平台推断的变量名不会自动复用，避免把模型 API Key 发给 GitHub。
- 凭据不会进入 URL、命令行、日志、缓存键或报告。

### 配置相关排查

- 仓库级 `.moonwiki.toml` 不接受 provider、base_url、proxy、CA、model、pricing。
- 用户级 `.moonwiki/config.toml` 只接受 `model.provider`、`model.model`、`model.base_url`、`model.token_env`、`model.max_output_tokens`。
- `mw config --user set model.token_env` 的值必须是环境变量名，不能是 Token 值。
- `mw config --user set model.max_output_tokens` 的值必须是 256..16384 的整数，否则返回退出码 2。
- 仓库配置只能收窄内置限制；超出安全信封的值会被钳制并输出警告。
- `model.max_output_tokens` 是可信能力声明，不应设置为远大于 provider 真实输出的值，否则契约驱动的单页预算可能超出模型实际响应容量。
- `validate` 与 `search` 现在读取 `.moonwiki.toml` 的 `include`、`exclude`、`max_files`、`max_size_mib`；这些值不会放宽内置清单。
- `index rebuild` 遇到损坏的 `.moonwiki/state.json` 会停止命令，而不是静默覆盖。

### 离线评测排查

| 现象 | 可能原因 | 建议操作 |
| --- | --- | --- |
| `--fixture-file` 报参数错误 | 未在 `rubric` 或 `support` 模式中使用，或未加 `--live` | 使用 `--mode rubric --fixture-file <path> --live` 或 `--mode support --fixture-file <path> --live` |
| rubric 输出被截断 | judge 输出上限为 2048 tokens | 检查 prompt 长度与 judge 输出 schema；不要假设 judge 可以返回任意长度的 rationale |
| offline rubric 与 live rubric 指纹不同 | live 模式使用 `live` revision，offline 模式使用录制脚本 | 分别比较离线校准结果与 measured_live 结果，不得混用 |
| replay miss 或 script exhausted | judge fingerprint、sample count 或 fixture 发生变化 | 重新录制或更新 fixture，不要复用不匹配的 recording |

**本节来源**
- [exit_codes.mbt:31-99](file://src/cli/exit_codes.mbt#L31-L99)
- [exit_codes.mbt:121-154](file://src/cli/exit_codes.mbt#L121-L154)
- [commands.mbt:418-460](file://src/cli/commands.mbt#L418-L460)
- [commands.mbt:541-544](file://src/cli/commands.mbt#L541-L544)
- [commands.mbt:732-841](file://src/cli/commands.mbt#L732-L841)
- [commands.mbt:1095-1100](file://src/cli/commands.mbt#L1095-L1100)
- [commands.mbt:333-359](file://src/cli/commands.mbt#L333-L359)
- [commands.mbt:2286-2295](file://src/cli/commands.mbt#L2286-L2295)
- [commands.mbt:2552-2561](file://src/cli/commands.mbt#L2552-L2561)
- [output_format.mbt:17-47](file://src/core/document/output_format.mbt#L17-L47)
- [progress.mbt:513-558](file://src/cli/progress.mbt#L513-L558)
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)
- [user_config.mbt:150-186](file://src/cli/user_config.mbt#L150-L186)
- [user_config.mbt:410-433](file://src/cli/user_config.mbt#L410-L433)
- [user_config.mbt:456-474](file://src/cli/user_config.mbt#L456-L474)
- [project_config.mbt:428-470](file://src/cli/project_config.mbt#L428-L470)
- [persist.mbt:111-131](file://src/cli/persist.mbt#L111-L131)
- [persist.mbt:191-243](file://src/cli/persist.mbt#L191-L243)
- [eval_main.mbt:250-265](file://src/eval/main.mbt#L250-L265)
- [eval_judge.mbt:281-319](file://src/eval/judge.mbt#L281-L319)
- [README.md:145-153](file://README.md#L145-L153)

## 结论

MoonWiki CLI 采用清晰的分层设计：`args.mbt` 负责参数解析，`commands.mbt` 负责命令调度与输出，`project_config.mbt` 与 `user_config.mbt` 负责可信配置，`exit_codes.mbt` 集中管理退出码，`persist.mbt` 负责生成与索引重建的持久化与发布事务。`generate` 与 `update` 支持 dry-run、token 与成本上限、Monorepo 范围控制、输出协议选择、JSON 输出与详细日志；`validate`、`search`、`index`、`config`、`doctor`、`version` 覆盖了文档质量、检索、索引、配置与环境自检。

`validate` 与 `search` 现在通过 `build_repo_inventory_policy` 读取 `.moonwiki.toml` 的 `include`、`exclude`、`max_files` 与 `max_size_mib`，并只收窄内置清单限制；`index rebuild` 与 `generate` 共享损坏状态保护、协议门控与发布事务；`CLI_VERSION` 已同步为 `0.2.0`。离线评测方面，L3 rubric judge 的 `max_output_tokens` 提升到 2048，`--fixture-file` 支持在 `rubric` 与 `support` 模式下加载真实页面 JSON，但必须配合 `--live`。

对于生产环境，建议：

1. 使用 `mw init` 初始化仓库配置与价格表模板。
2. 通过 `mw config --user` 保存 provider、model、base_url、token 环境变量名与 `model.max_output_tokens`。
3. 在 `.moonwiki.toml` 中只写入 `include`、`exclude`、`max_files`、`max_size_mib` 等安全键，并记住它们只能收窄内置限制。
4. 在 CI 中先用 `--dry-run` 验证计划与成本。
5. 使用 `--max-tokens` 或 `--max-cost` 保护预算。
6. 显式固定 `--output-format json`，避免默认值在未来发生破坏性变化。
7. 用 `mw validate` 和 `--json` 接入自动化门禁。
8. 根据退出码区分参数错误、仓库访问失败、范围收缩、预算耗尽、校验失败与模型失败。
9. 在长时间运行的生成任务中，优先解析 `--json` 的 `run_finished` 事件；人类可读状态行更适合交互式调试。
10. 使用 `--no-progress` 抑制终端刷屏，但仍保留 JSON 与警告通道。
11. 不要把 `--output-format markdown` 用于任何流水线；它已退役，会立即返回退出码 2。
12. 对完整性要求严格的流水线添加 `--strict-quality`，让字数、章节、来源与图表不足以及源码引用占比不足直接阻断发布。
13. 在可信用户配置中设置 `model.max_output_tokens`，使契约驱动的单页输出预算与 provider 真实能力保持一致。
14. 使用 `moonwiki-eval` 评估 L3 质量时，注意 rubric judge 输出上限为 2048 tokens；`--fixture-file` 只能在 `rubric` 或 `support` 模式中使用，并且必须配合 `--live`。

**本节来源**
- [README.md:155-221](file://README.md#L155-L221)
- [product-spec.md:270-314](file://docs/product-spec.md#L270-L314)
- [operations-and-release.md:40-71](file://docs/operations-and-release.md#L40-L71)
- [commands.mbt:435-545](file://src/cli/commands.mbt#L435-L545)
- [commands.mbt:1000-1040](file://src/cli/commands.mbt#L1000-L1040)
- [commands.mbt:1095-1100](file://src/cli/commands.mbt#L1095-L1100)
- [commands.mbt:333-359](file://src/cli/commands.mbt#L333-L359)
- [commands.mbt:2286-2295](file://src/cli/commands.mbt#L2286-L2295)
- [commands.mbt:2552-2561](file://src/cli/commands.mbt#L2552-L2561)
- [output_format.mbt:1-55](file://src/core/document/output_format.mbt#L1-L55)
- [progress.mbt:260-424](file://src/cli/progress.mbt#L260-L424)
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)
- [exit_codes.mbt:121-154](file://src/cli/exit_codes.mbt#L121-L154)
- [user_config.mbt:456-474](file://src/cli/user_config.mbt#L456-L474)
- [persist.mbt:111-131](file://src/cli/persist.mbt#L111-L131)
- [persist.mbt:191-243](file://src/cli/persist.mbt#L191-L243)
- [eval_main.mbt:70-99](file://src/eval/main.mbt#L70-L99)
- [eval_main.mbt:250-265](file://src/eval/main.mbt#L250-L265)
- [eval_judge.mbt:281-319](file://src/eval/judge.mbt#L281-L319)

## 附录：常用命令序列

### 首次初始化与生成

```text
mw init
mw config --user set model.provider openai-compatible
mw config --user set model.model deepseek-chat
mw config --user set model.base_url https://api.deepseek.com
mw config --user set model.token_env DEEPSEEK_API_KEY
export DEEPSEEK_API_KEY=sk-...
mw generate https://github.com/owner/repo
```

### 声明可信输出能力并查看计划

```text
mw config --user set model.max_output_tokens 8192
mw generate https://github.com/owner/repo --dry-run --json
```

### 交互式生成并观察进度

```text
mw generate https://github.com/owner/repo --json
```

### 抑制人类进度行，仅保留 JSON 与警告

```text
mw generate https://github.com/owner/repo --json --no-progress
```

### 显式选择输出协议

```text
mw generate https://github.com/owner/repo --output-format json --json
```

### 严格质量门禁

```text
mw generate https://github.com/owner/repo --strict-quality --json
mw validate --strict
```

### 增量更新

```text
mw update https://github.com/owner/repo
mw update https://github.com/owner/repo --json
mw update https://github.com/owner/repo --output-format json
```

### 校验与检索

```text
mw validate
mw validate --json
mw search "parse toml"
mw search "parse toml" --json
```

### 索引重建

```text
mw index rebuild
mw index rebuild --json
```

### 配置检查

```text
mw config list
mw config --user list
mw config pricing init
mw config pricing set deepseek-chat <input_usd_per_million> <output_usd_per_million>
```

### CI 门禁示例

```text
mw validate --json
mw generate https://github.com/owner/repo --max-tokens 2000000 --output-format json --json
echo $?
```

### 离线 L3 评测

```text
moonwiki-eval --mode rubric --runs 3
moonwiki-eval --mode rubric --fixture-file fixtures/page.json --live --provider openai-compatible --model gpt-4o-mini --base-url https://api.openai.com/v1 --token-env OPENAI_API_KEY
moonwiki-eval --mode support --fixture-file fixtures/pages.json --live --provider openai-compatible --model gpt-4o-mini --base-url https://api.openai.com/v1 --token-env OPENAI_API_KEY
```

**本节来源**
- [README.md:96-153](file://README.md#L96-L153)
- [README.md:155-221](file://README.md#L155-L221)
- [product-spec.md:316-357](file://docs/product-spec.md#L316-L357)
- [operations-and-release.md:40-71](file://docs/operations-and-release.md#L40-L71)
- [commands.mbt:732-841](file://src/cli/commands.mbt#L732-L841)
- [commands.mbt:1095-1100](file://src/cli/commands.mbt#L1095-L1100)
- [output_format.mbt:1-55](file://src/core/document/output_format.mbt#L1-L55)
- [progress.mbt:574-587](file://src/cli/progress.mbt#L574-L587)
- [warnings.mbt:77-151](file://src/cli/warnings.mbt#L77-L151)
- [eval_main.mbt:70-99](file://src/eval/main.mbt#L70-L99)
- [eval_main.mbt:250-265](file://src/eval/main.mbt#L250-L265)