# Review: M1-app-usecases-001
- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（18 个变更文件全部落在 `paths_write` 内，差集为空）
- 构建与测试: PASS（`moon run scripts/gate.mbtx --task M1-app-usecases-001 --base main` 末行 `[GATE] PASS`；`moon check -d` 退出码 0 零警告；`moon test src/app/usecases -v` 17/17 通过，与 report.md 证据一致，可复现）

## 复现证据（worktree 绝对路径下亲自执行）

- `git log --oneline main..HEAD`：3 个 commit，非空。
- `git status --porcelain`：空（干净工作树）。
- `git diff --name-status main..HEAD`：`src/app/usecases/**` 全部为新增（`A`），仅 `checklist.md`/`report.md` 为修改（`M`），无越界文件。
- 门禁子项：`[PASS] fmt --check` / `[PASS] check --deny-warn` / `[PASS] test` / `[PASS] dependency audit` / `[PASS] whitelist audit (18 changed files, all within paths_write)` / `[GATE] PASS`。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| major | src/app/usecases/generate.mbt:306-317 | `generate` 缺少 `update` 已有的 `success_count == 0` 守卫（对照 update.mbt:315）。当全部页面失败时，`add_artifact` 从未被调用，`publish.emit_artifacts()` 因空集被 runner 拒绝（publish.mbt:171-173），`generate` 直接 `return Err(from_runner(e))`，在 `build_report`（generate.mbt:341）之前提前返回，导致调用方拿不到 partial 报告（snapshot/plan/coverage/warnings 全部丢失）。该全失败路径无 L0 覆盖，且与 `update` 的优雅降级行为不一致。 | §13-5 / §6.1（失败页记录因提前 Err 对调用方不可见，违背 partial 运行不丢失结果的精神） | 镜像 `update` 的 `success_count == 0` 守卫：0 成功时跳过 publish（phase 保持 Idle）并返回 `partial=true` 的报告；补一个 L0 用例断言全失败→`Ok` 报告且 `publish_phase == Idle`、`partial == true`。 |
| major | src/app/usecases/generate.mbt:299-305；update.mbt:320-323 | ICR 绕行：向 `PublishTransaction` 注入一个结构上空闲的 unlimited ledger（`publish_ledger`），使其 `commit_state` 的 `is_idle()` 守卫恒真；真实不变式改用 `ledger.pending_count() != 0` 手工重判（generate.mbt:327 / update.mbt:342）。当前行为正确（干净运行提交、有在途预留→partial），但实质上绕过了冻结契约 `PublishTransaction` 自带的预算守卫；一旦 runner `is_idle` 修复，这套双账本 + 手工守卫会变成误导性死代码。已在 report.md §5 声明，但需作为可追踪的清理项固定。 | §13-12（契约/追踪：绕行须显式追踪并在 ICR 修复后移除） | 在 runner 任务正式立项修复 `BudgetLedger::is_idle`（仅检查 `pending_count()==0`，与 publish.mbt:212-214 文档一致）；修复后把真实 `ledger` 传给 `PublishTransaction`，删除 `publish_ledger` 与手工 `pending_count` 守卫，并保留回归测试断言真实花费运行可 `StateCommitted`。 |
| minor | src/app/usecases/pipeline.mbt:30-40 | `emit_progress` 对 `ProgressSink::emit` 的错误静默吞掉（`let _ = sink.emit(e)`）。这与 §6.1“进度失败不得中止流水线”一致，属刻意设计；但意味着进度事件流不是可靠审计源。 | §13-9（关键事件不丢失：进度事件为 best-effort，需确保无下游把它当正确性依据） | 保持现状（符合 §6.1），但在 `Services`/`ProgressSink` 文档中明确进度为 best-effort，不得用于账务或发布正确性判定。 |

## 七项红线探针结论（逐项）

1. **abort/panic**：仅出现在 `*_test.mbt` 夹具的不可达分支（generate_test.mbt / update_test.mbt / facades_test.mbt）；生产代码零 `abort`。所有公共函数返回 `Result`，无 `try!`（error.mbt:89 仅为注释）。PASS。
2. **模块级可变状态/全局单例**：仅 `config.mbt:12` 的 `let forbidden_repo_keys`（不可变常量数组，非 `mut`，未对外暴露）；其余 `mut` 均为函数内局部变量。PASS。
3. **凭据进入 URL/日志/缓存**：用例层不持有凭据；`validate_config` 校验 repo 禁带 `base_url/api_key_env/proxy/pricing`；错误信息注释明确“Never contains secrets”。PASS。
4. **公共 `.mbti` 泄漏**：`pkg.generated.mbti` 仅 import `core/*` + `app/runner` + `api/spi` + `moonbitlang/core/debug`；公共面只暴露 4 类 SPI trait（GitAccess/ModelProvider/ProgressSink/CancellationToken）与 DTO，无具体 provider、无第 5 类 Port、无实验 runtime。PASS。
5. **关键事件丢失**：进度事件 best-effort（见上表 minor，符合 §6.1）；发布事务关键事件由 runner 以 `Result` 返回，未被压制。PASS（带 minor 提示）。
6. **警告被忽略/压制**：`moon check -d`（警告即错误）零警告通过，无 `-w` 等压制手段。PASS。
7. **Recording/Replay 严格性**：miss/重复/脚本耗尽的显式失败属于冻结的 `api:spi` 假实现职责，不在本任务 `paths_write` 内；本任务测试用 `RecordingModelProvider` 脚本（8 响应）驱动默认 fixture（规划 2 页），确定性通过，未触发耗尽。PASS（委托 spi，不属本任务变更）。

## 测试期望变更审计（第 8 步）

`git diff --name-status main..HEAD` 显示 `src/app/usecases/**` 全部为新增（`A`），`checklist.md`/`report.md` 为任务产物修改。**无任何既有测试断言被修改或删除**——本任务为全新包，不存在“改测试掩盖缺陷”的可能。PASS。

## ICR 核实（report.md §5）

执行者声明：`app:runner@v1` 的 `BudgetLedger::is_idle()` 实现要求 `committed_tokens==0 && committed_cost_cents==0`，比文档描述（无 pending 预留）更严，导致真实花费运行 `commit_state` 失败，区内绕行未改 runner。

- **(a) 声明属实**：读 `src/app/runner/budget.mbt:174-178`，`is_idle` 实现确为 `reserves.length()==0 && committed_tokens[0]==0 && committed_cost_cents[0]==0`；`src/app/runner/publish.mbt:237` 在 `commit_state` 中调用该守卫。而 `publish.mbt:212-214` 文档仅写“checks the ledger is idle (no pending reserves)”，确实漏述 committed 总量为零的要求。任何结算了真实模型花费的运行都会因此在 `commit_state` 失败。**属实**。
- **(b) 绕行合规性**：绕行位于 `generate.mbt:299-338` 与 `update.mbt:320-354`，均在 `paths_write`（`src/app/usecases/**`）内；`git diff` 确认未修改 `src/app/runner`、未删改任何冻结契约。**合规**。
- **(c) 是否 blocker**：**不构成 blocker**。绕行行为正确（干净运行→`StateCommitted`，有在途预留→`PartialPublished`，真实账本驱动 reserve/settle 并喂给报告），预算纪律未被削弱，且已在 report.md §5 与代码注释声明、经 L0 测试覆盖（generate_test.mbt:142 断言真实花费运行达 `StateCommitted`）。降级为 major 技术债（见上表），要求 runner ICR 修复后移除绕行。

## 总结

七个用例门面（generate/update/validate/search/index/config/doctor）+ 公共 DTO/错误 + 包内原语 + 17 个 L0 用例全部交付；白名单、门禁、`moon check -d`、`moon test` 均在 worktree 绝对路径下复现通过；依赖方向合规（仅 core + app/runner + api/spi），七项红线探针无致命问题；ICR 声明属实且绕行合规不构成 blocker。发现 2 个 major（generate 全失败路径丢失报告、ICR 绕行需追踪清理）与 1 个 minor，不阻塞交付，建议下一轮修复。
