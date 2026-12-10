# Review: M1-core-plan-001
- 评审人: moonbit-reviewer
- 结论: **BLOCKED**
- 白名单审计: **PASS**（变更文件全部在 `src/core/plan/**`，无越界）
- 构建与测试: **FAIL**（gate.mbtx fmt --check 失败）

## 门禁执行摘要

| 命令 | 退出码 | 结果 |
|---|---|---|
| `moon run scripts/gate.mbtx --task M1-core-plan-001 --base main` | 1 | **FAIL** — `fmt --check` 失败，src/core/plan 下全部 .mbt 文件格式不规范 |
| `moon check -d` | 0 | PASS |
| `moon test src/core/plan -v` | 0 | PASS（32 passed, 0 failed，≥25 达标） |
| `moon run scripts/audit_deps.mbtx --root .` | 0 | PASS（violations=0） |
| `moon info` → pkg.generated.mbti | — | 已生成（134 行，未手工编辑） |

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| **blocker** | src/core/plan/*.mbt（全部 8 个生产 .mbt + 5 个测试 .mbt） | `moon fmt --check` 失败，所有源文件与 moon fmt 自动格式化输出不一致。gate.mbtx fmt 步骤报错 `[FAIL] fmt --check (exit -1)`。具体差异包括 `///|` 文档注释换行（如 `test_support_test.mbt` 中 `///\| Build a ScopeResult ...` 被期望拆为 `///\|` + 空行 + `/// ...`）、右括号位置、表达式换行等。任务书 §5 第 1 条明确要求 gate 必须 `[GATE] PASS`。 | §13-6（噪声归零要求） | 执行 `moon fmt src/core/plan` 并重新提交，确保所有文件符合 moon fmt 输出。 |
| **blocker** | 跨包 | report.md 未填写（§3 验收命令与实测结果为空表），checklist.md 全部未勾选。执行者未完成自检即提交。任务书 §5 第 7 条要求 checklist 全部勾选、report 有实测命令与结果。 | §13-12（契约版本、追踪矩阵、实测证据缺失） | 执行者需回填 report.md 的实测命令/退出码/用例数，完成 checklist 勾选。 |
| **major** | src/core/plan/shrink.mbt:101-108, 135-149, 150-171 | **Scope 排除页面的 exclude_reason 被 shrink 覆写**。shrinkable 集合仅按 `priority_rank() > 2` 过滤，不检查 `pages[i].included()`。因此 scope 排除的 ReferencedPackage（原本 included=false, exclude_reason="excluded by scope policy"）会被纳入 shrinkable，在预算超限时被标记 `removed[idx]=true`。构建结果时第 156-164 行用 `reason_text`（如 "token budget exceeded; removed low-priority pages"）覆写其 `exclude_reason`，下游无法区分"scope 排除"与"shrink 移除"。建议 shrinkable 条件改为 `priority_rank() > 2 && pages[i].included()`。 | §13-5（失败页永久跳过风险的变体：exclude_reason 语义被破坏可能误导诊断） | 在 shrinkable 收集时加入 `pages[i].included()` 守卫，确保 shrink 只触碰 `included=true` 的页面。 |
| **minor** | src/core/plan/plan.mbt:121-152 | 页面排序时先构建 `order : Array[Int32] = [0,1,...,n-1]` 再 sort_by，但 MoonBit 闭包可以直接 sort `pages` 数组本身。间接索引数组增加了 `all_plan`、`plan_depth`、`sorted_pages`、`sorted_depths` 四个并行数组的复杂度，引入索引错位风险。 | §13-6（简洁性原则） | 改为对 `pages` 数组直接 sort_by，同时维护深度的数组。 |
| **minor** | src/core/plan/plan.mbt:37-45 | 空 snapshot（`entry_count() == 0`）直接返回空计划 Full，与空 graph 守卫逻辑一致且合理，但任务书 §5 验收第 5 条"空包图、空清单、scope 显式选包全部不存在时返回空计划且不 panic"——"scope 显式选包全部不存在"的场景虽被测试覆盖（plan_test "IncludeList with non-existent roots"），但实际走的是 `in_scope` 为空然后正常构建空计划的路径，并未单独守卫。非缺陷，但如果未来 shrink 逻辑变更，空 in_scope 进入 shrink 可能产生意外（当前 shrinkable 会从空 included 页面开始）。 | §13-5 | 可在 scope 后增加 `if in_scope.length() == 0` 的显式 guard，让语义更清晰。 |
| **info** | src/core/plan/types.mbt:55-61 | 默认预算值（1M token, 10000 cents=$100, 500 页）硬编码为常量。虽然符合纯函数要求（无全局状态），但如果需要根据模型规格动态调整默认值，当前设计需要在上层做适配。任务书允许"无预算输入时走默认上限"，这满足要求。 | — | 可接受。若未来需要 per-model 默认值，考虑在 PlanInput 层或 runner 层注入。 |

## 七项红线探针

| # | 探针 | 结论 | 说明 |
|---|---|---|---|
| 1 | abort/panic 仅测试或不可达分支 | **PASS** | 全部 18 处 abort 都在 `*_test.mbt` 中，生产代码（.mbt 非 _test）无 abort/panic。预期失败走 `String?`（shrink 返回 reason 或 None），不 panic。 |
| 2 | 模块级可变状态或全局单例 | **PASS** | 无 `let mut` 模块级变量，无 `var`，无 `global`。所有状态均为函数内局部变量。 |
| 3 | 凭据进入 URL/日志/缓存 | **PASS（不适用）** | plan 包不处理凭据、token、api_key 等。仅模型名（String）传入用于透传。 |
| 4 | 公共 .mbti 泄漏 Port/provider/实验 runtime | **PASS** | pkg.generated.mbti 仅暴露 core 类型（ScopePolicy、PageKind、PagePlan、PlanOutcome、PlanResult、PlanInput、BudgetLimit），无 SPI/Port/provider。 |
| 5 | 关键事件丢失 | **不适用** | plan 包不涉及事件流、sink 或报告系统。 |
| 6 | 警告忽略/压制 | **PASS（moon check -d 通过），但 **fmt 不通过** | moon check -d 退出 0 无警告。但 gate fmt 步骤失败，属于 gate 整体 FAIL 的一部分。 |
| 7 | Recording/Replay miss/重复消费/脚本耗尽 | **不适用** | plan 包不涉及 recording/replay。 |

## 测试期望变更审计

1. `git diff --name-only main...HEAD -- "*_test.mbt"` 仅新增本包 5 个测试文件（budget_test.mbt、plan_test.mbt、scope_test.mbt、shrink_test.mbt、test_support_test.mbt），**未修改任何其他包的既有测试文件**。
2. 全部 32 个用例为新增 L0 黑盒测试，覆盖：空输入守卫、scope 三策略、预算默认上限、Full/Partial 区分、收缩顺序优先级、稳定性、重复调用确定性、token/cost 估算乘数、收缩豁免 Architecture/Entry 等场景。
3. 无修改/删除既有断言或夹具期望的情况。
4. 未发现掩盖问题的占位实现。

**审计结论：PASS**

## 依赖方向审查

- `src/core/plan/moon.pkg` 仅 import `"hnlyxiaobing/moonwiki/src/core/model"` 和 `"hnlyxiaobing/moonwiki/src/core/graph"` —— 符合 core zone 约束，不 import app/api/cli/platform/eval/retrieval/document。
- `audit_deps.mbtx` 实测 violations=0。
- **结论：PASS**

## 任务书验收标准逐条核对

| # | 验收标准 | 状态 | 备注 |
|---|---|---|---|
| 1 | `gate.mbtx` → PASS | **FAIL** | fmt --check 失败 |
| 2 | `moon test src/core/plan -v` 全通过，用例 ≥ 25 | **PASS** | 32 passed, 32 ≥ 25 |
| 3 | `moon check -d` 退出 0；.mbti 与源码同提交 | **PASS（check 通过，.mbti 存在）** | 但 fmt 不通过导致 gate 失败 |
| 4 | `audit_deps` 退出 0；import 不含 app/api/cli/platform/eval | **PASS** | violations=0 |
| 5 | 公共 API 不变量覆盖 | **PASS（基本），但存在 exclude_reason 覆写 bug** | 见 major 问题 |
| 6 | `git diff --name-only` 与 paths_write 求差集为空 | **PASS** | 13 个文件全在 src/core/plan/** |
| 7 | checklist 全部勾选；report 无占位/TODO | **FAIL** | checklist 全未勾选，report 为空 |

## 总结

**实现整体质量良好**：纯函数设计正确、依赖方向合规、测试覆盖充分（32 用例，黑盒 L0）、moon check -d 和 audit_deps 都通过。生产代码无 abort、无模块级可变状态、无凭据泄漏风险、无 SPI 泄漏。

**但两个 blocker 必须在合并前解决**：(1) fmt --check 失败导致 gate.mbtx 无法通过——执行 `moon fmt src/core/plan` 即可修复；(2) report.md/checklist.md 未填写。此外 shrink 中 scope 排除页面的 exclude_reason 会被覆写为 shrink reason（major bug），建议在 shrinkable 收集时加入 `pages[i].included()` 守卫。
