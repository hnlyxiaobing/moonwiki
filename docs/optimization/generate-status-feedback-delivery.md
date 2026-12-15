# mw generate 状态反馈与敏感告警治理 — 交付记录

- 日期：2026-12-14
- 代码基线：`f533f88`（方案文档 `generate-status-feedback-plan.md` 同基线）
- 性质：方案落地实施记录（SF-01 ~ SF-06 + SF-08；SF-07 未做，见裁决）
- 门禁：`moon run scripts/gate.mbtx`（隔离 TEMP）**PASS**；`moon fmt --check` / `moon check --deny-warn` / `moon test` / 依赖审计全绿；`moon test` **1580 passed**（基线 1566 + 新增 14，其中 4 项既有断言按方案授权更新）

## 1. 待裁决问题的处理（方案 §11）

| 裁决项 | 处理 | 依据 |
|---|---|---|
| G-REPORT | **批准**：`core:reporting` 增加确定性 `sensitive_scan` 聚合对象（additive，`with_sensitive_scan`，`ReportInput::make` 签名不变）；契约测试按 additive 变更显式更新 | 用户未逐项裁决，按方案 §5.3 推荐路径推进；零命中时真实运行恒输出零值对象（§11.5 选"schema 统一"），未运行扫描的报告（no-change/dry-run）序列化 `"sensitive_scan":null`（与 `"pricing":null` 惯例一致，诚实区分"扫过零命中"与"没扫"） |
| G-TICK | **不批准**：单次模型调用心跳未实现（SF-07 跳过） | 可选批次；保留"进入阻塞前状态行（`page.start` 先于模型调用）+ `--timeout-ms` 约束"边界，验收不宣称消除单次调用内静默窗口 |
| 告警语言 / `--no-progress` | 状态/摘要统一英文；新增 `--no-progress`（generate/update）；未加 `--quiet` | 方案 §6.3 默认 |
| 敏感聚合展示 | 默认不打印，仅 `--verbose` 输出一行计数 | 方案 §7.4.3 |

## 2. 逐批次交付内容

### SF-01 测试缝（基础设施）

- `Stdio` 增加独立 `status` 通道（生产与 `err` 同接 stderr、语义分离）；新增 `capturing_stdio_with_status()` 四元组捕获。既有 `capturing_stdio()` 三元组签名不变，其 `status` 吞掉进度行，历史"stderr 只有一条 warning"类 AC 断言不受污染。
- 新增 `src/cli/progress.mbt`：可注入 `RunClock`（生产接 `stub.c` 新增的 `moonwiki_cli_now_ms` 单调时钟——app/core 仍零时钟，产物确定性不变；测试用 `fake_clock` 推进）；ETA/elapsed/截断/重试文本解析等纯格式化函数。
- 新增 `src/cli/warnings.mbt`：`WarningClass { Actionable | VerboseOnly | InternalOnly }`、`classify_warning`、`visible_warnings`（过滤 + 去重保首现）、`emit_warnings`（唯一 stderr 告警出口）、`emit_sensitive_verbose_line`（--verbose 单行计数）。

### SF-04 完成摘要与单次告警渲染

- `print_generate_summary` / `print_update_summary` / `print_incremental_update_summary` 不再内部打印 warnings；删除 `run_generate` / `run_update` / `emit_generate_output` / update persist 的重复调用。所有路径统一走 `print_warnings -> emit_warnings` 单点，每条可操作告警**恰好一次**。
- 摘要追加 `elapsed: <m:ss>`（可选时钟）、`output: <dir>` 与按结果一行 `next:`（dry-run / 失败页 / 打开 SUMMARY.md）；旧 stdout 键与顺序不变。
- `--json` 的 `run_finished.warnings` 与 stderr 使用同一过滤后列表；退出码分类仍读**原始** warnings（`budget exhausted` 前缀判定不变，exit 5/4/7 回归保持）。
- 修复全失败详情取 `warnings[0]` 的脆弱点：generate persist 与 update persist 均改为取**最后一条**（页面失败原因在 plan 警告之后追加），回归测试语义保持。

### SF-05 敏感告警内部化

- `core:reporting`：新增 `SensitiveScanSummary`（`SENSITIVE_SCAN_POLICY = "redact_except_private_key_skip"` 固定策略、total + 按 kind 计数、构造时排序/去重/一致性校验）；`ReportInput::with_sensitive_scan` additive；`to_json` 在 `pricing` 之后追加 `"sensitive_scan"` 成员；`hash_payload` 纳入该成员（计数是内容语义，不是配置 provenance）。
- `app:usecases`：`build_context_pack_checked_for` 返回 `(ContextPack, SensitiveScanStats)`；generate / update（含增量与旧路径）不再把 `finding.report_line()` 塞进 warnings，改为聚合计数 + 数值 Metric 事件（`sensitive_findings_total` / `sensitive_findings_<kind>`），并附加到 `report.json`。**扫描/脱敏/跳过行为 100% 不变**（L4 安全测试原样通过）。
- `api:session`：additive 访问器 `generate_sensitive_scan` / `incremental_sensitive_scan`（返回纯计数原语，cli 无需 import core:reporting，依赖审计通过）。
- CLI：防御性过滤（`sensitive kind=` 前缀及含 `evidence=`+`path=/offset=` 的旧格式行一律 InternalOnly）+ `--verbose` 单行聚合（仅计数，无路径/偏移/密钥）。
- `report.json` 字节预期变化：真实运行恒多出 `sensitive_scan` 成员（有命中为计数、零命中为零值对象）；无命中夹具相对旧基线的 diff 即此一个成员，属于本次经裁决的契约变更。

### SF-02 事件补齐（app + session）

- `generate` 全阶段事件：`generate.phase.start/done`（source/snapshot/graph/plan/context/generate，Stage payload）；`generate.metric`（`eligible_files`、`chunks_total`、`pages_total`）；`page.start`（每页模型调用**之前**，Text(page_id)）；失败分支（预算耗尽 / provider 错误 / 输出扣留 / 未知节点）补发 `page.failed`；既有 `page.done` 保留。
- `update` / `update_incremental` 同步：`page.start` / `page.failed`、`update.metric` 敏感聚合指标；既有 `update.page.done` 不变。
- 全部事件使用共享 `seq` 计数器，同一 run 内输入序严格单调；`retry.mbt` 的 `model.retry` / `model.failed` 文本不变（CLI 解析稳定 key=value）。
- `index_export`：本地 seq 计数器；新增 `index.export.progress` Metric（`files_done`/`files_total`，每 50 文件限流 + 收尾一条），长尾不再静默。
- `api:spi@v2` 零改动：全部事件使用既有 `RunEventPayload` 变体 + 稳定 kind；`api:session@v2` 仅 additive。

### SF-03 人类状态渲染器

- `HumanProgressSink`（`@spi.ProgressSink` 实现，包内 impl）：里程碑行渲染（阶段、页面 k/N、重试 page/attempt/wait/class、索引导出计数），全部行带 `elapsed`；ETA 严格按方案 §7.2——无完成页样本显示 `remaining: estimating`，样本取最近 3 页（含重试墙钟）均值 × 剩余页数，全部完成后不再显示；无 ANSI/光标控制，page_id 超 48 字符中间省略（仅展示）。
- 装配层：非 JSON 且未 `--no-progress` 时走 `make_human_control(io.status, RunClock::real())`；`--json` 走 `JsonProgressSink` 并注入时钟——每个事件携带 `ts`（ns，由注入 ms 时钟换算）并在 sink 内防御性重编号 `seq`（同 run 永无重复/回退，`index.export.*` 不再回退到 0/1）；离线测试 sink 不带时钟，`ts` 保持 `null`（既有 NDJSON 断言不受影响）。
- `args.mbt`：`--no-progress` 进 generate/update 解析与 usage 文案。

### SF-06 发布/索引长尾反馈

- persist runner（clocked 变体 `run_generate_persist_at_clocked` / `run_update_persist_at_clocked`）：启动行（G1，先于 recover/读 state/remote clone/模型调用，source 经 `display_source` 去 userinfo 脱敏）；`[workspace] preparing workspace`、`[publish] writing artifacts` 阶段行；旧签名保持并委托（clock=None 时无 elapsed 行，离线测试确定性不变）。
- 索引导出长尾由 SF-02 的 `index.export.progress` 承载（50 文件限流，O(1) 事件量级）。

### SF-08 文档与交付

- `docs/product-spec.md` §10.3：聚合记录口径。
- `docs/system-architecture.md` §5.5：三分通道 + 事件词汇 + 单点告警渲染契约。
- `README.md`：新增"进度与告警反馈"章节；测试计数刷新（1538 → 1580）。
- `AGENTS.md`：当前状态补一行交付引用。
- 本文件。

## 3. 新增/调整测试

| 层 | 文件 | 覆盖 |
|---|---|---|
| core:reporting | `sensitive_scan_test.mbt`（新增 4 项） | additive 成员字节确定性与 kind 排序、计数参与 report_hash、零值对象 vs `null` 语义、构造校验（求和/负数/重复标签） |
| app:usecases | `generate_test.mbt`（新增 1 项） | §6.2 事件词汇：阶段开/闭配对、`page.start` 先于页面终态、seq 严格单调、`page.failed` 与失败页一致、敏感聚合 Metric、warnings 无逐条 finding |
| app:usecases | `retry_test.mbt`（改写 1 项） | sink 失败点改为按 `model.retry` kind 动态注入（`FailOnRetrySink`），事件词汇扩展后不再依赖固定下标 |
| app:usecases | `update_test.mbt` / `generate_test.mbt`（更新 2 项） | 敏感 finding 不入 warnings、聚合计数与 by_kind 正确、请求不含密钥（既有 L4 断言保留） |
| cli | `progress_test.mbt`（新增 5 项） | status 通道与 err 隔离、假时钟 elapsed/ETA 文本（estimating → ~Ns → 完成后无 ETA）、重试/失败行 key=value 解析、索引导出计数渲染 + 敏感指标静默、persist 人类路径启动行首行 + 摘要 elapsed/output/next |
| cli | `warnings_test.mbt`（新增 4 项） | 分类三分、旧格式防御过滤、去重单次渲染、--verbose 聚合行仅计数 |

## 4. 手工冒烟证据（真实 CLI，脱敏）

临时 git 仓库（5 文件）`mw generate . --dry-run --lang en`：

```text
mw generate: starting (source=., out=wiki, model=<user-configured>, run_id=moonwiki-cli) (elapsed 0:00)
[source] started (elapsed 0:00)
[source] done (elapsed 0:00)
[snapshot] started (elapsed 0:00)
[snapshot] eligible files: 5 (elapsed 0:00)
...
[plan] 1 pages planned (elapsed 0:00)
[plan] done (elapsed 0:00)
warning: plan includes 1 page(s); content may be insufficient (product-spec 5.2 recommends at least 6)
```

stdout 摘要（新增键以 + 标注）：

```text
run_id: moonwiki-cli
pages: 0 accepted, 0 failed
chunks_built: 0
partial: false
elapsed: 0:00        (+)
output: wiki         (+)
next: re-run without --dry-run to write files   (+)
```

`--no-progress`：状态通道为空（仅 1 行计划告警）。`--json`：stdout 全部为可解析 NDJSON，`seq` 严格单调、`ts` 为注入时钟的非空数值，`generate.phase.*` / `generate.metric` / `page.*` 事件齐备。

## 5. 已知边界与偏差（不得宣称已闭环）

- **G-TICK 未实现**：单次模型调用内部无心跳；静默窗口由调用前 `page.start` 行 + `--timeout-ms` 约束。
- `update` 未接全量 phase 事件（`update.phase.start/done`）：只补了页面级与敏感聚合事件（方案 §7.6 允许作为 Batch 2）；人类通道下 update 的阶段可见性弱于 generate。
- `report.json.phases` 仍为确定性 0、`generated_at` 仍为占位；`elapsed` 只存在于终端摘要/状态行/事件，绝不写入产物。
- `sensitive_scan` 参与了 `report_hash` 与 JSON 字节：所有既有 golden/哈希类断言如涉及 report.json 需按本裁决重算（本次测试套件已全部更新并通过；无敏感命中夹具的 diff = 一个零值对象成员）。
- CLI-owned 阶段行（workspace/publish）依赖注入时钟：离线默认 runner（不带 clock）不输出这些行，仅生产与 clocked 测试变体输出。
- 真实大仓库（3000+ 文件）下的索引导出速率、远程 clone 场景的首行延迟（≤500 ms 目标）未实测——离线证据为假时钟 + 小仓库冒烟；`unverified` 口径与 M4 清单一致。

## 6. 提交清单（建议按方案 §8.2 拆分提交）

- `src/cli/{progress,warnings}.mbt`（新增）+ 对应 `_test.mbt`
- `src/cli/{commands,persist,assembly,json,args}.mbt`、`src/cli/stub.c`
- `src/app/usecases/{generate,update,pipeline}.mbt`
- `src/api/session/{index_export,accessors}.mbt`
- `src/core/reporting/report.mbt` + `sensitive_scan_test.mbt`
- `README.md`、`docs/product-spec.md`、`docs/system-architecture.md`、`AGENTS.md`、本文件

提交时遵循 AGENTS 约定：精确 `git add <files>`，禁 `git add -A`；敏感内部化（改 report 字节）与事件/展示改动建议分开提交以便回滚。
