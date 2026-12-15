# mw generate 状态反馈与敏感告警治理方案

- 日期：2026-12-14
- 代码基线：`f533f88`（工作区另有 `.qoder/repowiki` 未提交改动，与本文无关）
- 性质：现状审查 + 可落地开发方案（未实施）
- 范围：以 `mw generate` 为主；共享的 `update` / 完成摘要 / 告警与敏感扫描路径同批治理，避免两套行为分叉
- 依据：[product-spec.md](../product-spec.md) §6.4 / §10.2 / §10.3、[system-architecture.md](../system-architecture.md) §5.5、[m4-delivery.md](../m4-delivery.md)、[wiki-generation-performance-development-plan.md](wiki-generation-performance-development-plan.md)

## 1. 结论摘要

用户感知到的两个问题不是同一类缺陷：

1. **长时间无输出**：进度基础设施其实存在（`ProgressSink` / `RunEvent` / `--json` NDJSON），但人类模式默认接的是 `RecordingProgressSink`——事件被记录进内存后丢弃；同时事件词汇表只有 `generate.start` 和成功页的 `page.done`，缺少阶段边界、页面开始、失败页、页面总数和耗时/预计等待反馈。最慢的 `git.prepare`、逐文件读块、上下文扫描、索引重读导出、发布等阶段在人类模式下完全静默。
2. **结束前刷屏的敏感告警**：发送前敏感扫描的逐条命中（`SensitiveFinding::report_line()`）被直接塞进 `report.warnings`，既进入 `report.json` / `run_finished.warnings`，又被 CLI 当作 `warning:` 打印；而且 `print_generate_summary` 内部已经打印一次，调用方又打印一次，人类模式实际**每条告警重复两遍**。单条 finding 携带 `evidence`、`path`、`offset`，对用户不可操作、对安全审计也不需要暴露在终端；其数量随仓库文件/文档内容线性增长，而真正可操作的告警受页面上限（≤30 页）约束，噪声把预算、人工修改保留、范围降级等真告警淹没。

目标不是“多加几行日志”，而是建立三条互不混用的反馈通道：**人类进度状态（stderr 状态通道）**、**机器事件（stdout NDJSON）**、**持久化审计/报告（report.json）**；并把敏感扫描从“用户告警”降级为“安全执行 + 聚合记录 + 默认静默”。

## 2. 第一性原理：长任务 CLI 的反馈契约

### 2.1 用户等待时需要知道的六个事实

一个可能运行数分钟的命令，用户在任意时刻需要能回答：

1. **命令已被接受**：进程没挂、参数/配置已通过校验，正在开始工作；
2. **现在在做什么**：当前阻塞在哪个阶段（拉取仓库、读文件、建图、规划、扫描、调模型、导出索引、发布）；
3. **做到哪了**：已知总量时的 `k/N`（页面、文件、chunk）；不知道总量时至少给出当前对象；
4. **已经等了多久**：从启动开始的已用时间，必须始终可得；
5. **还要多久**：只在有依据时给出近似值；没有样本时明确说“估算中”，不能编造精度；
6. **结果如何、下一步做什么**：成功/部分成功/失败、产物位置、失败原因与可操作建议、退出码。

### 2.2 三条推导

1. **反馈必须由“事件 + 时钟”共同产生，且属于展示层**。`app/**` 不读时钟是正确红线（产物确定性依赖它）。事件只描述“发生了什么”，时间、已用时长、ETA 必须由 CLI 展示层用注入时钟计算，既守红线又可离线确定性测试。
2. **“阻塞调用进行中”的沉默无法靠事后事件消除**。同步模型调用/HTTP 请求期间主流程无法抛事件；必须在进入阻塞前先输出“当前页 + 已用 + 预计”，并决定是否提供运行中 tick（见 §7.2 与门禁 G-TICK）。否则再多的阶段事件也会留下单个模型调用时长的静默窗口。
3. **反馈行必须有因果价值**。一行输出要么改变用户预期（阶段、进度、ETA、告警），要么告诉用户下一步做什么（错误、恢复命令）；否则应聚合、降级或内部化。安全扫描命中属于实现细节与安全审计数据，不是用户当前可执行的动作。

### 2.3 三条反馈通道

| 通道 | 受众 | 内容 | 约束 |
|---|---|---|---|
| 人类状态通道（stderr，`Stdio.status`） | 终端用户 / CI 日志 | 启动行、阶段/页面里程碑、重试、心跳、可操作告警 | 不进 stdout；`--json` 下关闭；`--no-progress` 可关；无 ANSI/光标控制；单行、有界 |
| 机器事件通道（`--json` 的 stdout NDJSON） | 插件 / CI / Agent | 结构化 `RunEvent` + 最后一个 `run_finished` | stdout 只能有 NDJSON；诊断/告警走 stderr；未知事件可忽略；关键事件不可静默丢失 |
| 持久化报告/审计（`report.json` 等产物） | 审阅者 / 审计 / 后续 `update` | 确定性统计、预算告警、敏感扫描**聚合计数** | 不含墙钟时间戳、不含逐条敏感 finding 的路径/偏移；字节可复现 |

### 2.4 告警的价值判据

一条告警应同时满足三个条件才默认展示：**与用户当前决策相关**、**可采取行动或影响对结果的判断**、**数量有界且可解释**。

- 预算 80% 告警、`--max-pages` 被钳制、`--scope changed` 降级、人工修改被保留、配置/价格表信任域告警：**保留为用户告警**，每条只打印一次。
- 单条敏感扫描命中（`kind=... evidence=... path=... offset=...`）：**默认完全过滤**；只保留“扫描已执行、脱敏/跳过发生了多少”的聚合记录；逐条细节不进入终端、不进入 warnings、不进入 `run_finished`。
- 配置来源、价格表来源等诊断：仅 `--verbose` 输出。

## 3. 现状审查

### 3.1 人类模式：进度事件存在但被丢弃

| 位置 | 现状 | 用户可见结果 |
|---|---|---|
| `src/cli/commands.mbt:163-171` `make_control()` | 人类模式返回 `RunControl::make(RecordingProgressSink, FakeCancellationToken)` | 所有 `progress.emit` 只记录进内存数组，运行结束即丢 |
| `src/cli/assembly.mbt:370-374, 394-412` | 真实 `generate`/`update` 非 JSON 路径传 `make_control()` | 人机通道没有任何进度 |
| `src/app/usecases/generate.mbt:48-51` | 仅发出 `generate.start`（payload `Text("snapshot")`，seq 0） | 人类模式不可见；JSON 可见 |
| `src/app/usecases/generate.mbt:200-356` | 只在页面成功时发 `page.done`（341-349）；失败/预算耗尽/输出被扣留/未知节点直接 `continue`（254-270、279-325） | 失败页无终态事件；页面开始、总数无事件 |
| `src/app/usecases/retry.mbt:202-228` | `model.failed` / `model.retry` 携带 `page=... attempt=... delay_ms=... class=...` | 人类模式不可见；`--json` 可见但无人类提示 |
| `src/app/usecases/generate.mbt:53-165` | `git.prepare`、收集文件、建快照、建图、规划、读块、上下文扫描均在无事件情况下串行执行 | 冷启动可能数十秒静默；性能记录显示本仓库 530 文件逐文件 Git 读取约 50 s（见性能方案/交付记录） |
| `src/api/session/index_export.mbt:117-123, 155-217` | `generate` 发布阶段在 `persist.mbt:448` 重新 `export_index`：再 `prepare`、再逐文件 `read`、再分块；只有 `index.export.start/done` | 模型阶段结束后又出现长静默尾段；无文件计数进度 |
| `src/cli/assembly.mbt:319-416`、`src/cli/persist.mbt:239-489` | 配置解析、输出解析、会话装配、recover、读旧 state、构建产物、发布全部无状态输出 | 第一条可见输出往往是最终 summary |

### 3.2 `--json` 事件通道也不完整

- `generate.mbt:507-524` 的 `run_event` 恒传 `timestamp_ns = None`，`index_export.mbt:132-150` 同样；`json.mbt:129-138` 因此输出 `"ts":null`。消费端无法计算耗时或判断进程是否卡住。
- 只有 `generate.start`、成功页 `page.done`、重试/失败事件、`index.export.start/done`；没有阶段、页面开始、失败页、页面总数、索引进度。
- `generate.start` 的 seq 固定 0，`page.done` 从 1 递增；随后 `index.export.*` 又固定 0/1，同一 `run_id` 下事件 `sequence` 不单调，违反 `api/spi/run_control.mbt:28-31` 的“sequence monotonic within the run”语义。
- `persist.mbt:30-66` 的 JSON 模式除了 `run_finished` 外还会把 `report.warnings` 全量打到 stderr，敏感 finding 同时出现在 `report.json`、`run_finished.warnings`、stderr 三处。

### 3.3 完成反馈与重复打印

- `print_generate_summary`（`commands.mbt:569-592`）只输出 `run_id`、`pages`、`chunks_built`、`partial`、可选 `tokens`，末尾调用 `print_warnings`（562-566）。
- `run_generate`（`commands.mbt:683-685`）在 `print_generate_summary` 之后又调用一次 `print_warnings`；`emit_generate_output`（`persist.mbt:62-65`）同样再调用一次。**非 JSON 模式下每条 warning 实际打印两遍**；JSON 模式下 `run_finished.warnings` 再带一份。
- 完成摘要不含已用时间、输出目录、下一步建议；失败页只有数量没有可操作信息（失败原因在 warning 中，但被敏感告警淹没）。
- `build_report` 的 `PhaseTiming::make("generate", 0L)`（`generate.mbt:1408`）与确定性占位 `generated_at` 是既有已文档化边界；不应为了状态反馈破坏产物确定性。

### 3.4 敏感告警链路与放大效应

```text
core:context scan_secret_matches
  -> sanitize_evidence_table 返回 Array[SensitiveFinding]   (安全行为：脱敏/跳过，必须保留)
  -> generate.mbt:622-625 / update.mbt:1634-1641
       把每条 finding.report_line() 变成 warning 字符串
  -> generate.mbt:190-192 并入 warnings
  -> build_report 写入 ReportInput.warnings (generate.mbt:1424-1437)
  -> report.json 的 warnings[] 持久化
  -> report.warnings 返回给 CLI
       -> print_generate_summary / emit_generate_output 调用 print_warnings
       -> 调用方再次 print_warnings（重复 2 次）
       -> --json 的 run_finished.warnings + stderr warning 行
```

- `SensitiveFinding::report_line()`（`safety.mbt:299-310`）格式固定为 `sensitive kind=... evidence=<path#line#L...> path=... offset=...`，不含密钥值，但包含内部证据 id、文件路径、行范围和字符偏移。
- 高熵检测（`safety.mbt:625-701`）对 ≥24 字符、含至少 3 类字符且非纯十六进制/连字符的连续串命中；文档中的哈希、示例 token、URL、base64 片段都会命中，因此在 `docs/m2-batch1-delivery.md` 这类文档上产生大量 finding（例如 `docs/m2-batch1-delivery.md#L65-L109 path=docs/m2-batch1-delivery.md offset=1818`）。
- 数量级错配：行为级告警受 `PAGE_HARD_CAP = 30` 约束，而敏感 finding 数量与仓库所有 chunk/行内容成正比，且每条重复两次，形成刷屏。
- 约束：`classify_generate_outcome`（`exit_codes.mbt:102-128`）依赖 `warnings` 中的 `budget exhausted` 前缀判断退出码 5，因此治理 warnings 时不能破坏该前缀与判定逻辑；`generate.mbt:372-378` / `persist.mbt:303-313` 全失败错误详情也依赖 warnings 内容（后者取 `warnings[0]`，本身也脆弱）。

### 3.5 文档基线中的相关承诺

- `product-spec.md` §10.3：发送前扫描 `.env`、私钥、Token、高熵字符串；命中则跳过或脱敏，**并在报告中记录**；日志默认脱敏。
- `product-spec.md` §6.4 / §10.2：退出码与 80% 预算告警属于契约，不能因降噪改变。
- `system-architecture.md` §5.5：`--json` stdout 仅 NDJSON，诊断/告警走 stderr；进度事件可按页限流合并，usage/预算/页面终态/校验/错误/run 终态不可丢弃；新增事件类型或可选字段属于同 major 兼容扩展。
- `README.md` 已知限制已声明 `generated_at` 确定性占位；报告阶段耗时当前为 0 的偏差也应继续保持显式，不在本次偷偷改成真实耗时。

## 4. 根因分析

| 编号 | 根因 | 证据/后果 |
|---|---|---|
| R1 | **人机进度通道从未实现**：`ProgressSink` 被当作 `--json`/插件专用边界，非 JSON 路径用 `RecordingProgressSink` 占位 | 已有事件被丢弃；默认命令完全看不到进度 |
| R2 | **事件词汇表以“成功终态”为中心**：只在耗时工作完成后发事件，缺少阶段开始/结束、页面开始/失败、总量 | 最慢的阶段（prepare、读块、上下文扫描、索引导出、发布）无事件；失败页无事件 |
| R3 | **没有展示层时钟与 ETA 所有者**：`app/core/api` 不读时钟是正确的，但 CLI 也没有注入时钟/计时/ETA 组件；`RunEvent.timestamp_ns` 恒空 | 无法显示已用时间/预计等待；JSON 事件无时间戳 |
| R4 | **warnings 是语义混合的字符串数组**：同时承载可操作告警、退出码判定输入、逐页错误详情、安全扫描审计记录和 `report.json` 内容；没有类别/可见性/归属 | 无法在边界安全过滤；安全遥测与用户告警混在一起；噪声随仓库规模膨胀 |
| R5 | **终止输出没有单一渲染所有者**：摘要打印 warnings，调用方又打印；`run_generate`、`run_update`、`persist.emit_generate_output` 各自拼装 | stderr 重复打印；JSON 与 stderr 内容双份且规则不一致 |
| R6 | **敏感检测输出粒度与用户需求错配**：安全要求是“扫描并脱敏/跳过并记录”，却被实现成“每条命中都作为用户 warning + 报告原文 + 路径/偏移” | 终端刷屏、告警疲劳、暴露内部证据 id/偏移；真正告警被淹没 |
| R7 | **长尾阶段无进度**：`export_index` 在 `generate` 发布阶段重新全量读仓库，只有 start/done；发布事务与产物构建也无状态 | 即使补了模型页事件，仍会出现“模型结束后又静默几十秒” |

## 5. 目标、非目标与约束

### 5.1 目标

- **G1 启动反馈**：参数/配置校验通过后、任何可能阻塞的 I/O（远程 clone、读旧 state、`git.prepare`、模型调用）之前，向人类状态通道输出第一行启动状态（source 脱敏摘要、out、model/provider、dry-run 标记）。
- **G2 运行中进度与耗时**：阶段开始/结束、页面 `k/N` 开始/完成/失败、重试等待、索引导出进度都有状态行；每行带已用时间；有已完成页样本后给出带 `~` 的剩余估算，无样本时明确 `remaining: estimating`；不伪造精度。
- **G3 完成反馈**：成功/部分成功/失败都有清晰收尾；保留既有 stdout 摘要键，追加 `elapsed`、`output` 与下一步提示；每条可操作告警**恰好打印一次**。
- **G4 降噪与安全内部化**：终端、`run_finished.warnings`、`report.json.warnings` 都不再出现逐条 `sensitive kind=...` 行；扫描/脱敏/跳过行为完全不变；`report.json` 以确定性聚合计数记录敏感扫描结果（见门禁 G-REPORT）；`--verbose` 至多输出一行聚合统计，不含证据 id/路径/偏移/密钥。
- **G5 机器通道兼容**：`--json` stdout 仍只有 NDJSON，新增事件均为既有 `RunEventPayload`（`Stage`/`Metric`/`Text`/`Error`）上的稳定 `kind` 约定，不改 `api:spi@v2` trait/枚举；为事件补齐 CLI 注入的时间戳与单调 `sequence`。
- **G6 契约与产物确定性**：退出码表与分类逻辑不变；`report.json` 除经批准的确定性 `sensitive_scan` 聚合字段外不改；进度/耗时只存在于 stderr 状态与事件，不写进 wiki 页面、state、index。

### 5.2 非目标

- 不改变敏感检测阈值/规则来“减少命中”（安全行为不变；误报调优若需要，单独立项并保留 L4 回归）。
- 不把逐条敏感 finding 写进日志文件或默认终端；不新增遥测/上传。
- 不引入后台 OS 线程、不改变单进程单 event loop 约束、不在 async 上下文调用同步 HTTP。
- 不在本次把 `report.json` 的 `phases` 从确定性 0 改为真实耗时（会破坏确定性哈希/既有偏差声明；如需真实耗时，另立契约裁决）。
- 不实现真实信号取消/断点续跑；不改变模型调用串行策略与并发。
- 不改变 `--json` 的 stdout 结构为其他格式；不删除既有字段。

### 5.3 红线与契约门禁

| 红线/门禁 | 要求 | 未通过时 |
|---|---|---|
| 依赖方向 | `core` 纯函数；`app` 不读时钟不做 I/O；`cli` 只调用 `api:session`/`api:spi`；`platform` 只实现 SPI/内部能力 | 任何时钟/渲染逻辑不得下沉到 app/core |
| `api:spi@v2` | 不新增/修改 trait 方法，不改 `RunEventPayload` 枚举变体；新事件只用既有 payload + 稳定 kind 约定 | 保持既有事件，仅在 app/cli 层复用 payload |
| `api:session@v2` | 只允许 additive（如新增事件/可选参数）；不改既有签名 | 不新增字段，改走 CLI 本地包装 |
| G-REPORT | 是否允许 `core:reporting` 增加 additive `sensitive_scan` 字段与 `ReportInput::with_sensitive_scan`（仿照 `with_pricing`，`ReportInput::make` 签名不变），并更新 JSON/schema 契约测试 | 若拒绝：退化为仅在进度事件/`--verbose` 输出聚合计数，同时提交规格偏差裁决；不得把逐条 finding 塞回 warnings |
| G-TICK | 是否允许 `platform:local` HTTP 事件循环在等待期间触发可选 tick 回调，并经 `api:session` additive 配置透传到 CLI 状态渲染器 | 未通过则不做单次调用内的心跳，保留“进入阻塞前状态行 + 超时有界”的明确限制，验收不宣称心跳 |
| 安全 | 发送前扫描/脱敏/跳过仍先于任何模型请求；输出不含密钥值、路径/偏移级 finding | 驳回改动 |
| 离线测试 | 开发/测试只用离线 L0/L1 与 Recording/Replay，不接真实模型/网络 | 驳回 |

### 5.4 完成定义

一个任务只有在以下条件同时满足才算完成：门禁 `moon run scripts/gate.mbtx` 全绿；新增行为有离线、确定性、可重复的测试；退出码矩阵与既有 AC 测试语义不变（允许为新增输出字段更新断言，但不得削弱安全/失败断言）；`report.json` 的确定性哈希在有/无敏感命中夹具上跨两次运行一致；文档已回填。

## 6. 方案总览

### 6.1 通道分工

```text
app/usecases (无时钟、无 I/O)
  -> 发出既有+新增 RunEvent（Stage/Metric/Text/Error，seq 单调）
       |
       +--> --json: JsonProgressSink（CLI 注入时钟补 ts）-> stdout NDJSON
       |
       +--> 人类模式: HumanProgressSink（CLI 渲染器，注入 now_ms）
                 -> 状态通道 (Stdio.status -> stderr)
       完成时: 单一 TerminalRenderer
                 -> stdout 人读摘要（保留旧键 + elapsed/output/next）
                 -> stderr 可操作 warnings（分类、去重、每条一次）
       报告: report.json（确定性；warnings 只含可操作告警；sensitive_scan 仅聚合计数）
```

### 6.2 事件词汇表（全部使用既有 `RunEventPayload`，不改 SPI 类型）

| kind | payload | 发出位置 | 人类状态用途 |
|---|---|---|---|
| `generate.start`（已有） | `Text("snapshot")` | use case 入口 | 启动提示（若 CLI 未先打印） |
| `generate.phase.start` / `generate.phase.done`（新） | `Stage(phase)`，phase ∈ `source`/`snapshot`/`graph`/`plan`/`context`/`generate`/`publish`/`report` | `generate.mbt` 各阶段边界 | 阶段状态行与耗时 |
| `generate.metric`（新） | `Metric(name, value)`：`eligible_files`、`chunks_total`、`pages_total`、`pages_done`、`pages_failed` | 对应阶段完成/页码变化时 | 总量与 ETA 计算；JSON 机器读取 |
| `page.start`（新） | `Text(page_id)` | 每页模型调用前 | `page k/N: <id>`（进入阻塞前必须已输出） |
| `page.done`（已有） | `Text(page_id)` | 成功页处理完成 | 完成行、样本耗时、ETA 更新 |
| `page.failed`（新） | `Text(page_id)` | 预算耗尽/模型失败/输出被扣留/未知节点等 `continue` 前 | 失败行（原因仅显示安全短类，不打印原始响应） |
| `model.retry` / `model.failed`（已有） | `Text("page=... attempt=... delay_ms=... class=...")` | `retry.mbt` 已有位置 | 重试/最终失败状态行（CLI 解析稳定 key=value） |
| `index.export.start` / `index.export.done`（已有） | `Text("chunks")` | `index_export.mbt` | 索引导出阶段状态 |
| `index.export.progress`（新） | `Metric("files_done", n)` + `Metric("files_total", n)` 或每 10% 一次 | `export_index_blobs` 迭代 | 索引导出长尾进度（按文件计数限流，不逐文件打印） |
| `run_finished`（已有，CLI 最终行） | 现有 JSON 字段 + 可选 `elapsed_ms`（additive） | CLI 终止输出 | 机器最终摘要 |

约束：

- `sequence` 在同一 `run_id` 内全局单调递增。`generate.start` 也使用共享 `seq` 计数器；`index.export.*` 不再硬编码 0/1，由 CLI 侧 sink 兜底重编号或由 session 接收起始 seq（设计评审二选一，验收要求 JSON 中同 run_id 无重复/回退 seq）。
- 事件发送失败仍按既有语义不中止流水线；但 `page.done`/`page.failed`/`model.failed`/`index.export.done`/run 终态等关键事件必须保证由 HumanProgressSink/JsonProgressSink 同步写出。
- 不在事件中携带敏感证据、原始模型响应正文或凭据；`page_id` 已是仓库内包根/页面标识，不含密钥。

### 6.3 状态行格式与显示规范

采用**里程碑行**而非 `\r` 覆盖/spinner：跨 Windows 终端、重定向、CI 日志都稳定，失败时不会留下半行。

- 全部输出英文，与现有 CLI 风格（`run_id:` / `warning:` / `error:`）一致；中文内容只在配置/文档中，避免中英混排与编码差异。
- 行首固定前缀：状态行 `[...]`，告警 `warning: `，错误 `error: `，最终摘要为 `key: value`。
- 每条状态行都包含已用时间 `elapsed <h:mm:ss 或 m:ss>`；页面状态带 `page k/N: <page_id>`；无样本时不出现数字 ETA。
- 不输出 ANSI 颜色/光标控制；单行长度合理截断 page_id（过长时中间省略，避免刷屏；截断只影响展示）。
- 默认非 JSON 模式开启；若 stdout 被重定向也不影响（状态走 stderr）；提供 `--no-progress` 关闭人读状态（告警/错误/摘要仍输出）；`--json` 隐含关闭人类状态（进度只看 NDJSON）。
- 示例（成功、12 页）：

```text
mw generate: starting (source=..., out=wiki, model=deepseek-chat, run_id=moonwiki-cli)
[source] preparing repository snapshot...
[source] snapshot ready in 1.2s (elapsed 0:01)
[plan] 12 pages planned (elapsed 0:03)
[context] 891 chunks ready (elapsed 0:05)
[generate] page 1/12: internal/core (elapsed 0:08, remaining: estimating)
[generate] page 1/12: internal/core done in 12.4s (elapsed 0:21, remaining ~1m48s)
[generate] retry page 3/12: internal/cli (attempt 2/3, wait 2s, class=retryable_timeout)
[generate] page 3/12: internal/cli done in 31.0s (elapsed 0:54, remaining ~2m20s)
[generate] pages complete: 12 accepted, 0 failed (elapsed 2:10)
[publish] writing artifacts (elapsed 2:10)
[index] exporting index chunks 530/530 (elapsed 2:26)
run_id: moonwiki-cli
pages: 12 accepted, 0 failed
chunks_built: 891
partial: false
tokens: 120000 cost_cents: 12
elapsed: 2:28
output: wiki
next: open wiki/SUMMARY.md
warning: content may be insufficient: only 3 pages planned (minimum 6)
```

## 7. 分阶段设计

### 7.1 启动阶段反馈

**问题**：从进程启动到进入首个模型调用前，依次发生配置/用户配置/价格表读取、输出路径解析、git access/model dispatcher 装配、Session open、workspace recover、旧 state 读取、`git.prepare`（远程仓库会 clone/fetch）、manifest/快照/图/规划、读 chunk、敏感扫描；这些大多无输出。

**设计**：

1. 在 `run_generate_cli` 完成参数解析、输出目标解析、`build_source_spec` 成功后，创建一次性的 `HumanProgressSink` 与 `RunStatus`（持有 `started_ms`），并在任何持久化/网络/模型操作之前输出启动行。启动行中的 source 使用脱敏后的展示（远端仅 host/repo 或经现有 URL 脱敏规则；本地只显示路径），绝不回显 URL 中可能携带的凭据、proxy、token 环境变量值。
2. 启动行必须早于 `resolve_generate_trusted_flags` 之后的第一处慢操作（真实路径上主要是 `session.generate` 内的 `git.prepare`、`recover_workspace_seam`/读 state 在它之前，也应在其前输出；配置读取本身是本地小文件，可在其前输出一个最小 `starting` 行，或至少在其后立即输出——验收以“任何阻塞 I/O 前已输出”为准）。
3. `generate.mbt` 在以下边界发出 `generate.phase.start/done`：
   - `source`：`git.prepare` 到取得 handle（远程 clone 期间有开始行）；
   - `snapshot`：`collect_raw_files` + `build_canonical_snapshot`；发 `eligible_files` metric；
   - `graph`：manifest 收集 + `build_graph`；
   - `plan`：`@plan.plan` 后发 `pages_total` metric；`dry-run` 在此收尾并输出摘要；
   - `context`：`read_chunks_tracked` + `build_evidence` + 上下文构造/敏感扫描；发 `chunks_total` metric；
   - `generate`：逐页模型阶段；
   - 其余 CLI 拥有的阶段（`publish`：产物/状态构建与发布事务；`index`：`session.export_index`；`report`/收尾）由 CLI 的状态对象在调用点包裹，同时复用 progress 事件（`index.export.*`）。
4. 启动失败路径（参数/配置/state 损坏/仓库访问失败）在输出 `error:` 前若已有状态行，不回滚、不需特殊清理（里程碑行无光标控制）；不得把错误伪装成进度。

**验收要点**：离线测试用“阻塞钩子”在 `GitAccess::prepare`/首个持久化调用入口检查状态通道已包含启动行；真实本地小仓库首行 ≤ 500 ms 且早于任何模型调用；凭据类值不出现在状态行。

### 7.2 运行中进度与耗时/预计等待

**事件发射点（generate）**：

- 计划完成后发 `pages_total`；进入页面循环前发 `generate.phase.start Stage("generate")`；
- 每页开始时（构造请求/调用模型之前）发 `page.start Text(page_id)`，并按页序号发 `Metric("page_index", i)`（或由 `page.start` 顺序计数；实现取前者，便于未来并发）；
- 成功路径在 `mark_settled` 之后既有 `page.done` 保留；失败分支（预算耗尽、模型错误、输出扣留、未知节点）补发 `page.failed Text(page_id)`；
- `retry.mbt` 的 `model.retry` / `model.failed` 保留；CLI 解析 `page/attempt/delay_ms/class` 输出重试行；`delay_ms` 只在进入 `services.sleep(delay)` 前发出，用户能看到等待原因与时长；
- `pages_done`/`pages_failed` metric 与 `page.done`/`page.failed` 同步更新，供 ETA 与 JSON 消费；
- 不在模型请求期间假定可发事件：先打印 `page.start` 状态行（包含 current page 与 elapsed），这样即使单次调用较慢，用户至少知道卡在哪一页。

**渲染与 ETA（CLI 展示层，不读 app 时钟）**：

- `HumanProgressSink` 实现 `@spi.ProgressSink`，构造时注入 `now_ms : () -> Int64`（生产为 `@env.now()` 毫秒；测试为可推进假时钟）、`emit : (String) -> Unit`（接 `Stdio.status`）、`run_id`/起始时间。
- 状态机：`idle -> running(phase, page_index/total) -> terminal`；每次事件先 `now = now_ms()`，计算 `elapsed = now - started`。
- ETA 规则：
  - `pages_total` 未知或已完成页数 `k == 0`：显示 `remaining: estimating`（或不显示 remaining，但绝不显示数字猜测）；
  - `k >= 1` 且剩余页数 `r > 0`：取最近至多 3 个完成页（成功或失败，含重试墙钟）的平均耗时 `avg`，显示 `remaining ~<format(avg * r)>`；样本包含重试等待，避免低估；显示整数秒，超过 60s 用 `m:ss`；
  - 全部页面结束后不再显示 ETA，只显示 `elapsed`；
  - 时钟回退/样本为 0/耗时无法计算时显示 `remaining: unknown`，不出现负数/NaN；
  - 进入 `publish`/`index` 等后置阶段不估算剩余总时间（只知道阶段开始与已用时间）；`index.export.progress` 给出 `files_done/files_total`，至少让长尾有进展感。
- 重试行要去重/限流：同一页连续重试每次都是独立事件，正常打印；如未来并发/高频重试，按页限流合并（architecture §5.5 允许按页限流合并，但页面终态不可丢）。
- 重试倒计时进度不做（同步 `sleep_blocking` 期间无事件）；已有“wait 2s”告知用户即可。
- **单次调用内心跳（Batch 2，门禁 G-TICK）**：若批准，在 `platform/local/http.mbt` 的 `execute_plan` 现有 `@async.with_task_group` 中、等待 `attempt_with_timeout` 时启动同事件循环 ticker（例如每 5s 调一次可选回调；回调来自 CLI 状态渲染器，经 additive 配置透传并只用于模型 HTTP 请求），输出 `still waiting: page k/N <id> (elapsed ..., remaining ~...)`，限频并去重。未批准则不做，文档明示“单次长调用期间仅在调用前有状态行、超时由 `--timeout-ms` 约束”，不得宣称已消除所有静默窗口。
- 取消/中断：CLI 生产路径目前用 `FakeCancellationToken`（未接真实信号）；本方案只要求状态行在进程被 Ctrl+C 终止时不留半行（里程碑行天然满足），真实取消另立项。

**验收要点**：用假时钟 + 假 provider（延迟钩子）断言状态行序列、`elapsed` 与 ETA 文本；`page.start` 状态行必须在 `ModelProvider::complete` 被调用前已写出（测试在 fake provider 内检查状态缓冲）；失败页与重试均出现对应状态行；JSON 事件序列完整且 `ts` 数字非空、`seq` 单调。

### 7.3 完成状态反馈

**单一终止渲染器**（建议落在 `src/cli/persist.mbt` 或新 `src/cli/summary.mbt`，`run_generate` 兼容路径复用同一逻辑）：

1. 移除 `print_generate_summary` / `print_incremental_update_summary` 内部的 `print_warnings`；终止渲染器只调用一次过滤后的告警输出。删除 `run_generate`（685 行）与 `emit_generate_output`（65 行）的重复 `print_warnings`。JSON 路径的 stderr 告警也经同一过滤器，只输出一次；`run_finished` 携带同一过滤后的 warnings。
2. stdout 人读摘要保留现有键与顺序（`run_id:`、`pages:`、`chunks_built:`、`partial:`、可选 `tokens:`/`cost_cents:`），追加：
   - `elapsed: <m:ss>`（来自 CLI 状态时钟，仅终端展示，不写产物）；
   - `output: <f.out>`（人类可读输出目录；绝对路径安全处理已有 `resolve_output_target`，不回显凭据）；
   - `next: open <out>/SUMMARY.md`、`next: mw validate` 等按结果给 1 行；
   - 既有警告打印顺序调整为：stdout 摘要先完成，stderr 可操作 warnings 后输出（与现有捕获测试兼容；每条恰好一次）。
3. 部分失败/全失败：摘要明确 `failed` 页数；全失败保持 exit 7 并在 stderr 给出 `error:` + 可操作原因（修复 `persist.mbt:304-306` 取 `warnings[0]` 可能取到“<6 页”提示的脆弱点：优先取页面失败原因，保留现有回归断言）。JSON 模式的 `run_finished` 保持最后一行，字段不删；可选 additive `elapsed_ms` 由 CLI 时钟填入。
4. 退出码与分类逻辑完全不动（`classify_generate_outcome` 仍读未过滤的原始 warnings 以识别 `budget exhausted`；展示过滤发生在更外层的渲染器，二者分离）。这一点必须在测试中覆盖 exit 5/4/7。

### 7.4 敏感告警的过滤、降级与内部化（核心）

**原则**：安全扫描与脱敏先于模型请求的行为 100% 不变；改变的是**结果如何被记录与呈现**。

1. **源头分类（app/usecases）**：
   - `build_context_pack_checked_for`（generate/update 共用）不再把 `finding.report_line()` 变成 warning 字符串；改为返回/累积结构化计数（总量 + 按 `SensitiveKind` 分类计数），或把 findings 交给局部 `SensitiveScanSummary` 计算后再丢弃明细。`generate.mbt:190-192` 与 `update.mbt:1640-1641` 不再 `warnings.push`。
   - 保持 `sanitize_evidence_table` 的返回与脱敏/跳过策略不变；任何模型请求前仍先 sanitize（现有 L4 测试继续作为硬护栏）。
   - `GenerateReport.warnings` / `UpdateReport.warnings` 只含可操作告警与失败信息；退出码分类所用 `budget exhausted` 前缀保持原样。
   - 新增内部进度指标事件（`Metric`）：`sensitive_findings_total`、`sensitive_findings_<kind>`（仅数字），供 JSON/verbose 汇总，不携带明细。
2. **报告内部化（core:reporting，受 G-REPORT 门禁）**：
   - 新增确定性 `SensitiveScanSummary`（总量 + 按 kind 计数 + 固定策略标识 `redact_except_private_key_skip`），通过 additive `ReportInput::with_sensitive_scan` 附加，`ReportInput::make` 签名不变（仿照 `with_pricing`）。`report.json` 增加：
     ```json
     "sensitive_scan": {
       "policy": "redact_except_private_key_skip",
       "findings": 42,
       "by_kind": {
         "access_token": 2,
         "dotenv_field": 0,
         "high_entropy_string": 40,
         "private_key_block": 0
       }
     }
     ```
   - 字段键序固定、计数确定，跨运行字节一致；不含任何 `evidence_id/path/offset/密钥`。若 G-REPORT 拒绝，退化方案见 §5.3（仅事件/verbose 聚合 + 规格偏差裁决），不能恢复逐条 warning。
   - `attach_sensitive_scan` 在 `generate.mbt` / `update.mbt` 构建 `ReportInput` 时调用；`hash_payload`/schema 测试按 additive 变更显式更新，并在交付记录中留 diff 证据。注意有敏感命中的 fixture 的 `report.json` 字节会较旧版多出新字段（预期变化），无命中时若字段恒在也会多出零值对象——需一次契约决定并写入测试基线。
3. **用户展示过滤（CLI）**：
   - 新增纯函数 `classify_warning(String) -> WarningClass`（`Actionable | VerboseOnly | InternalOnly`）与 `visible_warnings(warnings, verbose)`：
     - 任何以 `sensitive kind=` 开头（或包含 ` evidence=` 且含 ` path=`/` offset=` 的旧格式行）归为 `InternalOnly`，防御性丢弃——兼容旧数据/旧 report 字符串，不影响安全；
     - 去重（保持首次出现顺序，避免摘要重复）；空白/控制字符行过滤；
     - 其余可操作告警保留原文本与原 `warning: ` 前缀。
   - 默认 stderr：敏感明细 0 行；`--verbose` 额外允许一行聚合：`sensitive scan: 42 findings sanitized (high_entropy_string=40, access_token=2)`（仅计数；不做逐条明细，路径/偏移永不输出）。
   - `--json` 的 `run_finished.warnings` 使用过滤后列表；`report.json.warnings` 源头已不含 finding；`generate_finished_json` 输出同一列表。这样即使未来有人误把 `report_line()` 塞回 warnings，CLI 边界仍兜底。
4. **为什么不是只改 detect 规则**：命中数量与文件内容相关且是安全防线，调阈值会改变安全语义；用户真正需要的是“结果记录在报告中 + 终端不被逐条内部标识刷屏”，所以改粒度与通道而非改扫描。
5. **审计可追溯性**：聚合计数足以证明扫描执行且发生脱敏/跳过；逐条定位信息保留在 `core:context` 的 `SensitiveFinding` API 与测试中，不进入产品日志。若未来需要本地审计文件，必须独立 opt-in、仅写 `.moonwiki/` 私有目录且不提交，不在本次范围。

### 7.5 告警分级与单次渲染规则

| 类别 | 例子 | 默认 | `--verbose` | `report.json.warnings` | `--json` stderr/run_finished.warnings |
|---|---|---|---|---|---|
| Actionable | 预算 80%、page cap 钳制、scope degraded、config/pricing trust warning、人工修改保留、页面失败 | 打印一次 | 打印一次 | 保留 | 保留（过滤后） |
| VerboseOnly | pricing provenance、`config: using user-level trusted config` | 不打印 | 打印 | 视现有契约（保持） | 不打印 |
| InternalOnly | `sensitive kind=...` 逐条 finding | 不打印 | 不打印（仅聚合计数可一行） | 不保留（改为 `sensitive_scan` 聚合） | 不出现 |

规则由 CLI 单一模块（建议 `src/cli/warnings.mbt` 或合并进 `src/cli/progress.mbt`）实现；所有打印点（`print_warnings`、`emit_generate_output`、`run_generate`、update）统一调用 `emit_warnings`，杜绝再次分叉。

### 7.6 `update` / `index` 的一致性

`update` 共享 `build_context_pack_checked_for` 与 `print_incremental_update_summary`，若只改 `generate`，`update` 仍会逐条泄露敏感 finding 且重复打印 warning。本方案要求同批完成：过滤/聚合/去重/单一渲染器对 `update` 同步生效；`update` 的进度事件与状态显示可复用同一 `HumanProgressSink`（事件前缀 `update.*`），作为 Batch 2 或与 generate 同步落地；至少保证 `update` 不再输出敏感明细。`index rebuild` 的 partial 警告保留原样（可操作）。

## 8. 开发实施步骤与涉及模块

### 8.1 任务拆分

| 任务 | 内容 | 涉及模块/文件 | 依赖/门禁 |
|---|---|---|---|
| SF-01 基线复现与测试缝 | 构造含高熵字符串/ token 的离线夹具，记录当前 stderr 双份告警；为 `Stdio` 增加独立 `status` 通道且不破坏现有 `capturing_stdio()` 三元组（新增 `capturing_stdio_with_status()`）；定义可注入 `Clock`（`now_ms : () -> Int64`） | `src/cli/commands.mbt`、`src/cli/json.mbt`、测试辅助、新 `src/cli/progress.mbt`/`warnings.mbt` 雏形 | 无 |
| SF-02 事件补齐（app + session） | 在 `generate.mbt` 发阶段 `Stage`/计数 `Metric`/`page.start`/`page.failed`，共享 `seq`；`retry.mbt` 保持事件文本；`update.mbt` 同步；`index_export.mbt` 发进度计数并修正 seq 起点 | `src/app/usecases/generate.mbt`、`update.mbt`、`pipeline.mbt`、`src/api/session/index_export.mbt` 及对应测试 | `api:spi@v2` 不改；仅用既有 payload |
| SF-03 人类状态渲染器 | 实现 `HumanProgressSink`（阶段/页面/重试/ETA/格式化/截断/无 ANSI）；组装层非 JSON 路径改用它，`--json` 保持 `JsonProgressSink` 并注入时钟补 `ts`；`args.mbt` 增加 `--no-progress` 并进 usage | `src/cli/progress.mbt`、`assembly.mbt`、`args.mbt`、`commands.mbt`、`json.mbt`、`persist.mbt` | 依赖 SF-01/02 |
| SF-04 完成摘要与单次告警渲染 | 移除 summary 内 `print_warnings` 与调用方重复调用；新增 `elapsed/output/next`；统一 `emit_warnings` 走分类/去重；修复全失败详情取 warning 的脆弱选择；保持 stdout 旧键 | `src/cli/commands.mbt`、`persist.mbt`、`warnings.mbt`、`exit_codes.mbt`（不改逻辑，仅回归）、对应测试 | 依赖 SF-01 |
| SF-05 敏感告警内部化 | app 侧将 findings 转为聚合计数、不再入 warnings；`core:reporting` 增加 `SensitiveScanSummary` + `with_sensitive_scan`（additive JSON）；generate/update 附加；CLI 过滤 + `--verbose` 单行聚合；更新 `generate_test`/`update_test`/`reporting` 测试 | `src/app/usecases/generate.mbt`、`update.mbt`、`dto.mbt`（如确需）、`src/core/reporting/report.mbt` 及测试、`src/cli/warnings.mbt`、`persist.mbt`、`commands.mbt` | G-REPORT 裁决；安全 L4 测试必须原样通过 |
| SF-06 发布/索引长尾反馈 | CLI 在 artifact 构建/发布/索引导出周围发状态/阶段事件；`export_index_blobs` 按文件计数限流更新 `index.export.progress`；`persist.mbt` 传递状态对象 | `src/cli/persist.mbt`、`progress.mbt`、`src/api/session/index_export.mbt` | 依赖 SF-02/03 |
| SF-07 单次调用心跳（可选） | 实现 G-TICK：platform HTTP 等待 tick + additive 配置透传 + CLI 每 5s 心跳行；未过门禁则交付文档明示限制 | `src/platform/local/http.mbt`、`src/api/session/assembly_trusted.mbt`/`pkg`、`src/cli/assembly.mbt`、`progress.mbt` | G-TICK；运行时单 event loop 安全测试 |
| SF-08 文档、交付与门禁 | 更新 README（进度/告警行为、已知限制）、product-spec §10.3（聚合记录口径）、system-architecture §5.5（事件词汇/状态通道）、AGENTS 当前状态；写 `generate-status-feedback-delivery.md` 记录门禁与实测；不修改 `docs/tasks/**` | `README.md`、`docs/product-spec.md`、`docs/system-architecture.md`、`docs/optimization/generate-status-feedback-delivery.md` | 全部完成后；`moon run scripts/gate.mbtx` + 隔离 TEMP |

### 8.2 建议提交顺序

1. SF-01 + SF-04（先消灭重复打印、建立测试缝，可独立合并、风险最低）；
2. SF-05（敏感告警内部化；需先拿 G-REPORT 裁决；更新测试基线并附语义 diff）；
3. SF-02 + SF-03 + SF-06（事件与人类状态渲染；无 SPI 变更，离线测试覆盖）；
4. SF-07（仅在 G-TICK 通过后）；
5. SF-08 文档与交付记录，随后跑全量门禁。

每批提交保持可单独回滚；不得把敏感内部化与事件补齐混在一个提交里（前者改报告字节与契约测试，后者只改输出/事件）。

### 8.3 关键接口/结构草案

```moonbit
// cli/progress.mbt（展示层，可注入时钟）
pub struct HumanProgressSink { status : (String) -> Unit, clock : () -> Int64, ... }
impl @spi.ProgressSink for HumanProgressSink with fn emit(self, event) { ... }

// cli/warnings.mbt（纯函数）
pub enum WarningClass { Actionable; VerboseOnly; InternalOnly }
pub fn classify_warning(w : String) -> WarningClass
pub fn visible_warnings(ws : Array[String], verbose : Bool) -> Array[String]

// core/reporting/report.mbt（G-REPORT 通过后）
pub struct SensitiveScanSummary { total : Int32, by_kind : Array[(String, Int32)] }
pub fn ReportInput::with_sensitive_scan(Self, SensitiveScanSummary) -> ReportInput
```

`Stdio` 增加 `status : (String) -> Unit` 后，`real_stdio` 与 `err` 同接 `eprintln`（两者语义分开：`err` 仅告警/错误，`status` 仅进度）；测试只捕获 `status` 数组即可断言进度，不污染既有“stderr 只有一条 warning”的 AC 断言。

## 9. 验收标准

### 9.1 启动/运行/完成

- **启动**：离线阻塞钩子证明第一行状态在 `GitAccess::prepare` / `recover` / 持久化 I/O / 模型调用之前已写入状态通道；本地真实仓库实测首个状态行 ≤ 500 ms；启动行不含 token/proxy/URL 凭据。
- **阶段覆盖**：`generate` 全程存在且顺序正确的阶段开始/结束（source、snapshot、graph、plan、context、generate、publish/index）；`index.export.progress` 在 530 文件夹具上可见且行数有界（例如每 10% 或每 50 文件一条）。
- **页面进度**：每个计划页都有 `page.start` 与 `page.done` 或 `page.failed`；`--json` 中二者成对；失败分支状态行显示失败页且总数一致；重试行包含 page、attempt、wait、class。
- **耗时/ETA**：所有状态行含 `elapsed`；无完成页时显示 `remaining: estimating`，首批完成后显示 `remaining ~...`，全部页面完成后不再显示 ETA；假时钟测试断言格式化值（如 `0:03`、`1m05s`）无负数/NaN。
- **阻塞前反馈**：fake `ModelProvider::complete` 内断言 `page.start` 状态行已经输出；`--no-progress` 后状态通道为空但 stdout 摘要与 warning 不变。
- **完成**：成功/部分/全失败都输出摘要；stdout 旧键保留，新增 `elapsed/output/next`；人类模式每条 warning 在 stderr 恰好出现一次（去重前后计数测试）；`--json` stdout 全部行可被 JSON 解析且仅 `run_finished` 为终态，`warnings` 已过滤；退出码矩阵 0/2/3/4/5/6/7/8 测试全部保持。

### 9.2 敏感告警

- 脏夹具（含 `.env`、私钥、访问令牌、高熵串、`docs/m2-batch1-delivery.md` 类文档）：
  - 模型请求仍收到脱敏/跳过后的证据（既有 L4 测试 + 新增断言）；
  - 终端状态/告警/错误中 `sensitive kind=` 出现次数为 **0**，`evidence=`/`path=`/`offset=` 逐条行次数为 0；
  - `report.json.warnings` 与 `run_finished.warnings` 中敏感 finding 行数为 0；
  - `report.json.sensitive_scan.findings` 等于期望计数，`by_kind` 与夹具一致，两次运行字节一致；记录中不含任何路径/证据 id/偏移/密钥；
  - `--verbose` 最多一行聚合统计，且不含路径/偏移/密钥；
  - 防御性过滤测试：手工往 warnings 注入旧格式 `sensitive kind=...` 字符串，CLI 输出与 JSON warnings 仍过滤掉它。
- 可操作告警（80% 预算、<6 页、scope degraded、manual edit preserved、config/pricing）仍出现且只出现一次；`report.json` 仍含预算告警；exit 5/4/7 语义不变。

### 9.3 门禁与回归

- `moon fmt --check`（项目级、不带路径）→ `moon check --deny-warn` → `moon test` → 依赖审计 → 可选覆盖率棘轮，一键 `moon run scripts/gate.mbtx`（隔离 TEMP）PASS。
- 依赖方向审计通过（新逻辑都在 cli/app/core 允许方向内；无 core 新依赖 I/O/时钟）。
- 离线确定性：重复运行同夹具时 wiki 页面、`.moonwiki/state.json`、`.moonwiki/index/*` 字节不变；`report.json` 仅因经批准的 `sensitive_scan` 字段出现预期稳定 diff；无敏感命中夹具与旧基线 diff 需在交付记录中列出并评审。
- 文档：product-spec/README/architecture 更新与新行为一致；历史交付文档不改写；写交付记录附门禁输出与手工输出样例（脱敏）。

### 9.4 测试矩阵（新增/调整）

| 层 | 文件（建议） | 覆盖 |
|---|---|---|
| core:reporting | `report_test.mbt` / 新增 `sensitive_scan_test.mbt` | `with_sensitive_scan` additive 字段、排序/确定性、旧 `make` 调用兼容 |
| app:usecases | `generate_test.mbt`、`update_test.mbt`、`retry_test.mbt` | 事件序列（阶段/metric/page.start/done/failed）、seq 单调、敏感 findings 不入 warnings、脱敏不变 |
| cli | 新 `progress_test.mbt`、`warnings_test.mbt`，更新 `ac_test.mbt`、`report_budget_test.mbt`、`cli_test.mbt` | 假时钟 ETA/elapsed、状态通道隔离、`page.start` 先于模型调用、JSON ts/seq、去重与单次打印、防御过滤、--no-progress、退出码回归 |
| 手工/真实 | 本地仓库 `mw generate --dry-run` / 离线 fake 真实 CLI 流程 | 首行延迟、长时间状态可见性、脏文档告警为 0、终端/管道输出整洁 |

## 10. 风险与注意事项

1. **契约风险（最高）**：`core:reporting` additive 字段会影响 `report.json` 字节、`report_hash` 与派生 golden；必须先过 G-REPORT 并显式更新契约测试/基线，不能悄悄改。若拒绝，按 §5.3 降级并留偏差记录；绝不可回退为把逐条 finding 放回 warnings。
2. **安全回归风险**：过滤输出时误删/绕过 `sanitize_evidence_table`，或日志中带出原始错误/响应中的敏感值。要求 L4 测试原样保留，新增断言“secret 值不出现在 stderr/status/JSON/report”；`--verbose` 聚合只允许计数。
3. **退出码被降噪破坏**：`classify_generate_outcome` 依赖原始 warnings 的 `budget exhausted` 前缀；展示过滤必须在分类之后/独立，不能把过滤后的数组喂给分类器。全失败错误详情取 warning 的选择要加回归测试。
4. **单线程/Windows 运行时**：心跳（G-TICK）必须在现有 `run_async_main` 事件循环内以 task group 实现，严禁后台 OS 线程或嵌套同步 HTTP（会触发 Windows fail-fast `0xc0000409`）；status 写 stderr 不得抛出/阻塞主流程。未过门禁不做心跳，明确保留单次调用静默窗口。
5. **时钟注入边界**：`@env.now()` 只能在 CLI/展示层调用；app/core/api 仍保持无时钟、确定性。测试用假时钟，不能用 sleep 测 ETA；`timestamp_ns` 单位是纳秒，若用毫秒来源需统一换算并在测试断言。
6. **输出兼容性**：脚本可能解析人类 stdout 的 `key: value`；只追加键不删改旧键；进度只走 stderr 状态通道；`--json` stdout 只能 NDJSON，事件新增可忽略；不要打印 ANSI/Unicode 装饰；状态行截断 page_id 时避免泄露敏感路径。
7. **重复/竞态打印**：逐步移除所有分散的 `print_warnings` 调用，保留单一 `emit_warnings` 入口；注意 `run_generate`（兼容测试路径）与 `persist` 真实路径都要覆盖，否则测试过而真实路径仍重复。
8. **长尾/性能**：`export_index` 进度计数不能引入每文件额外事件风暴（按阈值/百分比限流）；状态输出 O(阶段+页面+重试) 有界，不能让刷屏从敏感告警变成进度刷屏；远程/大仓库首行前不得阻塞在配置之外的重活上。
9. **ETA 误导**：模型延迟方差大、重试未知、后置阶段无样本；严格按 §7.2 规则，无样本只显示 estimating，后置阶段不显示总剩余，文案使用 `~` 与 `remaining: estimating/unknown`，避免用户按精确倒计时采取行动。
10. **文档口径**：`report.json.phases` 仍为确定性 0、`generated_at` 仍为确定性占位，需在 README/交付记录继续声明；新增进度/elapsed 是终端/事件层的瞬时反馈，不是产物字段，避免把两者混为一谈。
11. **测试工程坑位**：遵循 AGENTS 约定——门禁前隔离 `TEMP`，不并发构建/测试；`moon fmt --check` 项目级执行；提交用精确 `git add <files> && git commit --only -- <files>`，禁 `git add -A`/历史改写；不修改 `docs/tasks/**`。

## 11. 待裁决问题（实现前确认）

1. **G-REPORT**：接受 `report.json` 新增确定性 `sensitive_scan` 聚合对象（及 `report_hash`/golden 基线更新）？拒绝时的退化口径是否接受“聚合只进事件/verbose + 偏差记录”？
2. **G-TICK**：是否批准经 `api:session` additive 配置把 HTTP 等待 tick 透传到 CLI（同 event loop），以获得单次模型调用内的心跳？还是把“调用前状态行 + 超时约束”作为 v0.1 可接受边界？
3. **告警语言与 `--no-progress`**：状态/摘要继续统一英文并保留 `--no-progress` 关闭状态输出，是否符合产品对外文案约定？是否同时允许 `--quiet`（本次不默认加）？
4. **敏感聚合字段展示**：默认完全不打印聚合计数、仅 `--verbose` 打印一行计数，是否满足“对用户无价值不暴露”？如需在普通完成摘要显示“已脱敏 N 处”一行，需产品确认。
5. **`sensitive_scan` 字段在零命中时的形态**：始终输出零值对象（schema 统一）还是仅非零时出现（最小 diff）？需与 `report_test` 及插件兼容性一起裁决。
