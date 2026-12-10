# Review: M1-icr-api-session-v2-001
- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（7 个变更文件全部命中 paths_write，无越界）
- 构建与测试: PASS（gate / check -d / test / audit_deps 全部 exit 0，可复现）

## 入口核对
- cwd = `D:/MoonBit/moonwiki/.worktrees/M1-icr-api-session-v2-001`（任务 worktree 绝对路径）。
- `git log --oneline 97e936a..HEAD` 非空：4 commits（`91c4d9e` M1 重导出、`0358d55` M2 门面+L0、`df1c4f8` 文档、`cc4ffc7` 白名单计数对齐）。
- `git status --porcelain` 为空，工作树干净。

## 白名单审计（diff 对照 paths_write）
`git diff --name-only 97e936a..HEAD` 共 7 文件：

| 变更文件 | 命中 paths_write |
|---|---|
| `src/api/session/facade.mbt` | `src/api/session/**` ✓ |
| `src/api/session/lib.mbt` | `src/api/session/**` ✓ |
| `src/api/session/reexport.mbt`（新增） | `src/api/session/**` ✓ |
| `src/api/session/pkg.generated.mbti` | `src/api/session/**` ✓ |
| `src/api/session/session_test.mbt` | `src/api/session/**` ✓ |
| `docs/tasks/M1-icr-api-session-v2-001/checklist.md` | 精确路径 ✓ |
| `docs/tasks/M1-icr-api-session-v2-001/report.md` | 精确路径 ✓ |

差集为空，无越界。门禁独立复核 `[PASS] whitelist audit (7 changed files, all within paths_write)`，与 report 一致。

## 独立复跑证据（全部在 worktree 内亲自执行，非主检出代跑）
| 命令 | 退出码 | 末行/关键行原文 |
|---|---|---|
| `moon check -d`（干净状态） | 0 | `Finished. moon: no work to do`（零警告，`-d` 唯一口径） |
| `moon test src/api/session -v`（干净状态） | 0 | `test run completed total=14 passed=14 failed=0 skipped=0 unsupported=0`；`Total tests: 14, passed: 14, failed: 0.` |
| `moon run scripts/gate.mbtx --task M1-icr-api-session-v2-001 --base main` | 0 | `[INFO] isolation: worktree (git-dir ...)`；`[PASS] fmt --check`；`[PASS] check --deny-warn`；`[PASS] test`；`[PASS] dependency audit`；`[PASS] whitelist audit (7 changed files, all within paths_write)`；`[GATE] PASS` |
| `moon run scripts/audit_deps.mbtx --root .` | 0 | `audit: packages=15 violations=0` |

G1 自检可复现：report 声称的 `[GATE] PASS` 与 `test total=14 passed=14 failed=0` 原文证据均独立复现，无假阳性。

## DTO 墙打通（本任务核心，独立重建 spike 验证）
执行者声称已用临时 spike 验证"仅 import @session 即可构造 DTO 并读字段"，但该 spike 已删除未入库。按要求**独立重建**：

1. 新建 `src/_z_g3_spike/`，其 `moon.pkg` **只 import** `hnlyxiaobing/moonwiki/src/api/session` 与 `hnlyxiaobing/moonwiki/src/api/spi`，**未 import `@usecases`**。
2. `spike.mbt` 仅引用 `@session.*` / `@spi.*`：构造 `@session.GenerateOptions::default(...)` 并读 `run_id`/`model_name`/`dry_run`；用记录字面量构造 `@session.IndexOptions::{...}` 并读 `run_id`；构造 `@session.UseCaseError::Cancelled` 并调 `kind()`。
3. 跑 `moon check -d`：**exit 0**，关键行 `build succeeded ... location=hnlyxiaobing/moonwiki/src/_z_g3_spike@Source@Check` 与 `@BlackboxTest@Check`，末行 `Finished. moon: ran 35 tasks, now up to date`，`tasks_done=35 tasks_failed=0 success=true`。
4. 验证后**整个 `src/_z_g3_spike/`（含工具链生成的 `pkg.generated.mbti`）已删除**，`git status --porcelain` 为空，干净状态 `moon check -d` 回到 `tasks_done=32` baseline。

结论：DTO 墙确实打通，下游可经 `@session.*` 合规消费而无需 import app。若重导出别名未透明暴露构造器/字段/variant/方法，spike 必在 `moon check -d` 失败——未失败，故核心 blocker 不成立。

## 门面与契约核对
- **v1 门面签名未删改**：`git diff 97e936a..HEAD -- facade.mbt lib.mbt` 仅头部注释（v1→v2 标注、布局表纳入 `reexport.mbt`）与 `rebuild_index` 新增，`generate/update/validate/search` 签名零改动（additive，已冻结 v1 调用方/测试零破坏）。
- **`Session::rebuild_index` 精确镜像 usecases**：usecases `.mbti` 声明 `rebuild_index(Services[G,M,E,P], IndexOptions, C) -> Result[IndexReport, UseCaseError]`，bound 为 `G:GitAccess, M, E, P:ProgressSink, C:CancellationToken`；门面同 bound、同参数（`self, IndexOptions, RunControl[P,C]`）、返回 `Result[IndexReport, SessionError]`，与既有 `search` 门面逐行同构，错误经 `SessionError::UseCase` 包装，未改变预算/状态语义（facade.mbt:172-205）。
- **11 个类型重导出齐全**：`reexport.mbt` 含 `GenerateOptions/GenerateReport/UpdateOptions/UpdateReport/ValidateOptions/ValidateReport/SearchOptions/SearchReport/IndexOptions/IndexReport/UseCaseError` 共 11 个 `pub type` 透明别名；`pkg.generated.mbti` 对应 11 行 `pub using @usecases {type X}`，无缺漏、无超出。
- **`.mbti` 未手改**：`git diff --numstat` = `23 0`（增 23 / 删 0），删除行=0；干净工作树下 `moon check -d` 未改动 `.mbti`，与源码一致。
- **L0 新增 5 条真实有效**（`session_test.mbt:342/379/395/406/417`，全 pass）：DTO 构造读字段、rebuild_index happy（`chunk_count>0`/`files_eligible>0`/`!partial`）、空 run_id→`InvalidInput`、闭 Session→`Closed`、预取消→`Cancelled` 且 `model.recorded_count()==0`。断言非空非恒真。
- **返回 Result 的函数未用 `try!`**：`rebuild_index` 用显式 `match`（facade.mbt:201-204）。

## 测试期望变更审计
`session_test.mbt` diff 为**纯新增**（仅 `+` 行，无 `-` 行），未修改或删除任何既有断言/夹具期望。无掩盖缺陷的改测试行为。

## 架构 §13 核对（zone=entry → 条目 1、8、9、10、12；全部 → 12）
| §13 条目 | 结论 | 依据 |
|---|---|---|
| 1 仓库内容引入可信配置/网络目标/输出路径/秘密 | PASS | 纯 DTO 重导出 + 门面透传，未引入任何新通道 |
| 8 新增非产品所需公共 Port/全局状态/隐式环境开关/插件体系 | PASS | 新增符号仅限 ICR 要求的 11 个类型别名 + `rebuild_index` 门面；无新 Port trait、无全局可变状态、无 env 开关 |
| 9 丢失关键事件 | PASS | `rebuild_index` 透传 `rc.progress` 至 `Services`，闭 Session/预取消短路在 provider 接触前，错误经 `SessionError` 包装不吞掉；与 `search` 同构 |
| 10 定位有效率当语义正确率 / 单次竞品数据当业界平均 | PASS | 本次变更无性能/正确率宣称 |
| 12 更新契约版本/追踪矩阵/实测证据 | PASS（按约定） | 契约版本 `api:session@v1→@v2` 已记录于源码注释（facade/lib）、`task.yaml provides`、report；`INDEX.md` 契约表按任务书约定在合并后更新（`paths_write` 显式不含 INDEX.md，report 已声明），实测证据齐全 |

## 依赖方向审查
- `src/api/session` 本就 import `@usecases`（api 依赖 app，合规）；`reexport.mbt` 未新增依赖边。
- 未 import cli/eval，未 import 具体 provider（仅用 `@spi` trait，`open_default` 的 `@git.GitCliAccess` 为 v1 既有，未变）。
- 未触碰 core/app runner/spi/platform 的任何冻结契约。

## 七项红线探针
| # | 探针 | 结论 |
|---|---|---|
| 1 | abort/panic 只在测试或不可达分支；预期失败走 Result | PASS：`abort` 仅出现在 `session_test.mbt` 的 match 兜底；门面返回 `Result` |
| 2 | 模块级可变状态 / 全局单例 | PASS：`reexport.mbt` 纯类型别名；`rebuild_index` 只用 `self` 实例状态，无新增全局 |
| 3 | 凭据进入 URL/日志/缓存 | PASS：无网络/日志/缓存键相关改动 |
| 4 | 公共 `.mbti` 泄漏第 5 类 Port / 具体 provider / 实验 runtime | PASS：`.mbti` 新增项为 DTO 类型别名 + 门面方法，均为值类型/门面，非 Port；未超出 v1 既有的 provider 暴露面 |
| 5 | 关键事件丢失（sink 失败是否返回错误） | PASS：错误经 `SessionError::UseCase` 透传，不静默 |
| 6 | 警告被忽略或压制（`moon check -d` 唯一口径） | PASS：`moon check -d` exit 0 零警告 |
| 7 | Recording/Replay 的 miss/重复消费/脚本耗尽显式失败 | N/A：本次未触碰 recording/replay 逻辑 |

## 发现
无 blocker / major / minor。所有架构条目与红线探针通过，核心 DTO 墙经独立 spike 实证打通，G1 自检可复现。

## 总结
纯 additive 升版（`api:session@v1→@v2`）：11 个 usecases DTO/错误类型经 `pub type` 透明别名重导出至 `@session.*`，`rebuild_index` 门面精确镜像 usecases 并与 `search` 同构，5 条 L0 黑盒用例真实有效且全 pass。v1 门面签名与既有测试零破坏，白名单无越界，`.mbti` 删除行=0 且工具生成。最关键的 DTO 墙由独立重建的 throwaway spike（仅 import `@session`+`@spi`，不 import `@usecases`）实证通过 `moon check -d`，验证后已删除且工作树干净。门禁、测试、检查、依赖审计全部 exit 0 可复现。裁决：**PASS**，可交回主控合并。
