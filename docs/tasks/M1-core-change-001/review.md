# Review: M1-core-change-001

- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（分支相对 merge-base 的 14 个改动文件全部落在 `paths_write`；字面 `main..HEAD` 多出的 7 个文件经核实均为 main 分支侧新增提交，本分支未触碰，详见「白名单审计」与「验收口径裁决」）
- 构建与测试: PASS（`moon check -d` 退出 0；`moon test src/core/change -v` 37/37；`moon run scripts/audit_deps.mbtx --root .` 7 包 0 违规；`moon run scripts/gate.mbtx --task M1-core-change-001 --base main` 输出 `[GATE] PASS`，其中全模块 `moon test` 520/520）

审读范围：`src/core/change/{moon.pkg,error,change_set,page,report,compute,test_support_test,compare_test,page_test,compute_test,pkg.generated.mbti}` 全文；上游 `src/core/model/{path,snapshot}.mbt`、`src/core/graph/{types,package_path}.mbt` 与两包 `.mbti`；`scripts/gate.mbtx`、`docs/system-architecture.md` §5.1/§5.2/§13、`docs/parallel-development-plan.md` §4.3/§4.4、产品规格 §11.1–§11.3。

## 白名单审计

- `git diff --name-status 9c841a6(merge-base)..HEAD`：3 个任务文档为 M，`src/core/change/**` 11 个文件为 A，合计 14 个，全部匹配 `paths_write`（`src/core/change/**`、`docs/tasks/M1-core-change-001/{task.md,checklist.md,report.md}`）。
- `task.md` 的 diff 仅追加 §7 执行记录，未改动既有验收条款；`task.yaml` 相对 merge-base 无改动（不在 paths_write 内，也未越界）。
- 字面 `git diff --name-only main..HEAD` 列出 21 个文件，其中 7 个不在白名单：
  - `docs/tasks/M1-core-change-001/task.yaml`
  - `docs/tasks/M1-core-reporting-001/{task.md,task.yaml}`
  - `docs/tasks/M1-platform-git-001/{task.md,task.yaml}`
  - `docs/tasks/M1-platform-local-001/{task.md,task.yaml}`
  核实：这 7 个文件均不在 merge-base..HEAD 差异中，`git merge-base --is-ancestor 9c841a6 main` 为真，main 已前进到 `e3baab0 chore(tasks): mark W2 tasks dispatched`；差异内容是 main 侧的 `status: drafted → dispatched` 变化，不是本任务改动。
- `scripts/gate.mbtx` 作为唯一门禁实现，按设计以 merge-base 为 diff 基线（源码注释记录 W1 修复），实测 `[PASS] whitelist audit (14 changed files, all within paths_write)`。按并行计划 §4.3「门禁单点，不得各自复写检查项」，本项 PASS。

## 构建与测试（复现 G1）

| 命令 | 结果 |
|---|---|
| `moon check -d` | 退出 0，`Finished. moon: no work to do`（无警告） |
| `moon test src/core/change -v` | `Total tests: 37, passed: 37, failed: 0`，用例分布 37 = compare 8 + page 12 + compute 17 |
| `moon run scripts/audit_deps.mbtx --root .` | 退出 0，`packages=7 violations=0` |
| `moon run scripts/gate.mbtx --task M1-core-change-001 --base main` | 退出 0，`[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`（520/520）、`[PASS] dependency audit`、`[PASS] whitelist audit`、`[GATE] PASS` |

G1 自检与 report.md §4 的记录一致，可复现。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| major | [compute.mbt:45-64](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-change-001/src/core/change/compute.mbt#L45-L64) 与 [compute.mbt:153-163](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-change-001/src/core/change/compute.mbt#L153-L163) | 文件→包映射与 `PackageChanged` 判定只使用新 `PackageGraph` 的节点。若某个包被整体删除（新图中没有任何节点/边引用它），一个仅通过 `depends_on_packages` 声明该包的页面既不会进入 `affected`，也不会产生警告；由于新图永远不再包含该包，该页面会持续不被失效。现有用例只覆盖"包仍存在、包内文件被删除"的情形（`compute_test.mbt:231`），未覆盖整包删除。 | §13-5（状态被永久跳过的风险）、§5.2（依赖/指纹变化应触发页面失效）；任务书 §3「无法解析的依赖保守处理并记录，不静默丢弃」 | 对"声明依赖的包不在图中"增加保守分支：至少产生一条显式 warning 或 `PackageChanged`，并补一条整包删除的 L0 用例；若判定应由上层处理，需在 report.md 偏差中写明并开后续任务 |
| minor | [compute.mbt:85](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-change-001/src/core/change/compute.mbt#L85) 与 [report.mbt:120-125](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-change-001/src/core/change/report.mbt#L120-L125) | `no_change` 仅由"清单空 + 无失效"决定，未包含架构 §5.2 对"0 次调用"要求的"上次完整、无 pending/preserved-stale/placeholder、产物与索引校验通过"。字段名容易被上层误当作 0 次调用的充分条件。 | §5.2（0 次调用的精确定义）、§13-5 | 上层 `app` 组合完整性条件时显式组合；或在字段文档/命名中标明"不代表完整性校验通过" |
| minor | [compute.mbt:98-100](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-change-001/src/core/change/compute.mbt#L98-L100) 与 [compute.mbt:45-54](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-change-001/src/core/change/compute.mbt#L45-L54) | 根包 `""` 被视为包含全部文件，任意文件变更都会让根包进入 `affected`，依赖根包的页面在任何改动下都失效。report.md §5.4 已声明为满足"一个文件属于多个包"的保守行为，不是错误，但会显著削弱根目录有 manifest 仓库的增量收益。 | §5.2 / 产品规格 §11.2「只重建受影响页面」（效率项，非 §13 红线） | 保持现状可以接受；建议在 `PageState` 文档中提示调用方把页面依赖细化到文件/子包，或在后续任务评估根包依赖的粒度 |
| minor | [checklist.md:4](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-change-001/docs/tasks/M1-core-change-001/checklist.md#L4) 与 `docs/tasks/INDEX.md`（缺行） | checklist 把原条目"`git diff --name-only` 与 paths_write 求差集为空"改写为 merge-base 口径；INDEX 尚未登记 `core:change@v1` 契约行与本任务行。二者属于证据/追踪矩阵同步，本任务的 `paths_write` 不允许执行者改 INDEX。 | §13-12（追踪矩阵与实测证据同步） | 主控在合并阶段补 INDEX 契约行与任务状态；checklist 口径变更以本 review 的裁决为准记录，无需执行者回改 |

## 七项红线探针

1. abort/panic 位置：`abort` 仅出现在 [test_support_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-change-001/src/core/change/test_support_test.mbt) 的测试夹具（编译期常量路径/固定 fixture，失败即测试环境错误，不可达生产路径）；生产源码无 `abort`/`panic`/`try!`，预期失败均走 `Result`（`PageState::make`、`compute_changes`）。PASS。
2. 全局可变状态/单例：包内无模块级 `let mut`、无全局缓存、无单例；所有状态为函数局部或不可变值类型。PASS。
3. 凭据进入 URL/日志/缓存：包内无网络、日志、缓存键与 URL 构造，`.mbti` 无 token/api_key/userinfo 字段。PASS（不适用）。
4. 公共 `.mbti` 泄漏 Port/provider/runtime：`pkg.generated.mbti` 仅导出 `ChangeSet`/`PageState`/`ChangeReport` 等值类型与函数，外部类型仅 `@model.*`、`@graph.*` 与 `debug`；无 Port、具体 provider、实验 runtime。PASS。
5. 关键事件丢失：包内无 sink/事件类型；`compute_changes` 唯一失败路径（重复 page id）返回 `Err`，图警告逐条复制进 `ChangeReport::warnings`，未静默丢弃。PASS（不适用 sink 场景）。
6. 警告被忽略/压制：`moon check -d` 退出 0，源码无 `@alert`/suppression 属性，门禁以同一命令复核。PASS。
7. Recording/Replay 严格性：本包不实现 Recording/Replay，无相关 miss/重复消费/脚本耗尽路径。PASS（不适用）。

## 测试期望变更审计与验收口径裁决

- 既有测试断言：`git diff --name-status merge-base..HEAD` 中 `src/**` 全部为 `A`（新增），仓库内没有任何既有 `*_test.mbt` 被修改或删除；不存在用改测试掩盖缺陷。PASS。
- 验收 #6 口径裁决：任务书字面要求 `git diff --name-only main..HEAD` 与 paths_write 差集为空。实测字面差集为 7 个文件，均已核实为 main 侧在分支切出后新增的 `status` 变更（`e3baab0`），本分支相对 merge-base 只改了 14 个白名单内文件；且 `task.yaml` 的相对差异同样是 main 侧将 `drafted` 改为 `dispatched`，非执行者回退。依据并行计划 §4.3「门禁单点」与 `scripts/gate.mbtx` 的 merge-base 设计，本项按 PASS 裁决；建议主控在 G2 前把 main 合入分支，使字面检查也归零。
- checklist 第 4 行由"字面 diff"改写为"merge-base 白名单审计"，属对不可满足字面条目的澄清，不是删除检查项；其事实陈述（14 个文件全在白名单）经复核成立，按本文裁决记录，不构成 blocker。

## zone 映射核对（core/*：§13-2、3、4、5、8）

- §13-2：不接触模型输出，不把字符串解析为路径；只消费上游校验过的 `RepoPath`/`PackagePath`，无 evidence_id 绕过通道。PASS。
- §13-3：无模型/embedding 调用，不涉及预算预留。PASS（不适用）。
- §13-4：增量以旧/新 `Snapshot` 清单的 `path + content_hash` 为唯一依据；`moon.pkg` 仅 import model/graph，无 git/fs/clock/env，未用 commit 或 `git diff` 替代清单。PASS。
- §13-5：见 major 发现（整包删除的页面永不失效风险）；除该边界外，手工修改页仍进入失效集合并带 `manual_edit` 原因，不会被静默跳过。部分通过，风险已按 major 记录。
- §13-8：无新增公共 Port、全局状态、环境开关或插件体系；`.mbti` 仅值类型与纯函数。PASS。
- §13-12：契约版本 `core:change@v1`、公开 API 与实测命令均已写入 report.md；INDEX 登记由主控执行（见 minor）。证据侧 PASS，追踪侧待主控补齐。

## 总结

`core:change@v1` 实现与 37 个同包黑盒 L0 用例可复现通过、白名单与依赖方向合规、七项红线探针无 blocker；仅在"整包删除后仅声明包依赖的页面可能永不失效"这一边界上存在 major 风险，建议作为后续加固项闭环后放行。
