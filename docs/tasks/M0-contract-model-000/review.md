# Review: M0-contract-model-000
- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（差集为空，无越界文件）
- 构建与测试: PASS（5 项 G1 命令退出码均为 0，测试数与报告一致）

## 1. 评审范围与基线

- 评审对象分支：`task/M0-contract-model-000`（HEAD = d498c0d），基线集成分支 = `main`。
- 交付变更范围 = `git diff main..task/M0-contract-model-000`，共 15 个文件、+1799/-7。
- 执行者：moonbit-core-dev（与评审者不同，无利益冲突）。
- zone = core，按 parallel-development-plan §4.4 映射必查架构文档 §13 条目：2、3、4、5、8，及全部任务必查 12。

## 2. 白名单审计（paths_write 差集）

`paths_write` = `src/core/model/**` / `target/m0-w0-spikes/**` / `docs/tasks/M0-contract-model-000/{task,checklist,report}.md`。

`git diff main..task/M0-contract-model-000 --name-only` 实际变更清单（15 项）：

```
docs/tasks/M0-contract-model-000/checklist.md
docs/tasks/M0-contract-model-000/report.md
docs/tasks/M0-contract-model-000/task.md
src/core/model/{enums,error,evidence,evidence_test,moon.pkg,path,path_test,pkg.generated,sample,sample_test,snapshot,snapshot_test}.{mbt,mbti}
```

核对结论：

| 检查项 | 结果 | 证据 |
|---|---|---|
| 差集是否非空（越界） | 否，全部落在白名单内 | `git diff --name-only` 输出 |
| 最终 diff 是否含 `target/m0-w0-spikes/**` | 否（spike 已在提交前删除，report §4 声明） | diff 清单无该路径 |
| 最终 diff 是否含 `_build/`、`scripts/_build/` | 否（未跟踪、未暂存、未提交） | `git status --short` 仅 `?? _build/`、`?? scripts/_build/` |
| 最终 diff 是否含 `moon.mod` | 否 | `git diff main..task -- moon.mod` 为空 |
| `task.md` 是否仅 §7 被追加 | 是，frontmatter 与 §1–§6 无改动 | `git diff main..task -- task.md` 仅填充 §7 占位 bullet |
| `*.generated.mbti` 是否工具生成、无手工编辑 | 是 | 头行 `// Generated using moon info, DON'T EDIT IT`；复跑 `moon check` 后 `git status` 对该文件无 diff（内容与工具重生成完全一致） |

## 3. 构建与测试复跑（G1 可复现核对）

在当前任务分支工作树（`d:\MoonBit\moonwiki`）复跑，结果与 report.md §5 一致：

| 命令 | 退出码 | 关键输出 | 与报告一致 |
|---|---|---|---|
| `moon check` | 0 | 无 Error/Warning；`pkg.generated.mbti` 重生成后无 diff | 是 |
| `moon test src/core/model -v` | 0 | `Total tests: 49, passed: 49, failed: 0.` | 是（49/0） |
| `moon test`（全项目） | 0 | `test run completed total=49 passed=49 failed=0 skipped=0 unsupported=0` | 是（49/0） |
| `moon run scripts/audit_deps.mbtx --root .` | 0 | `audit: packages=1 violations=0` | 是 |
| `moon build --target native` | 0 | 构建成功，1 task | 是 |
| `moon fmt --check`（验收 §5.2 补充核对） | 0 | 无 unformatted，源码无格式化漂移 | 是 |

测试计数：path 15 + evidence 7 + snapshot 22 + sample 5 = 49，与报告一致，0 失败、0 跳过。

## 4. 架构文档 §13 逐条核对（zone=core：2/3/4/5/8/12）

逐条依据 `docs/system-architecture.md` §13 原文核对，不凭印象；不适用条目写明理由。

| §13 条目 | 原文要点 | 核对结论 | 证据（文件:行） |
|---|---|---|---|
| 2 | 是否允许模型绕开 `evidence_id` 直接制造路径、行号、HTML、链接或 Mermaid 指令？ | PASS | `Evidence::make` 强制 `evidence_id` 非空（`evidence.mbt:30-32`）；`RepoPath` 仅能经 `parse` 构造（`path.mbt:20-54`）；行号经 `make` 校验（`evidence.mbt:33-38`）。本包是被动数据契约，不引入模型直造通道；`evidence_id` 白名单映射与跨页去重明确委托 context/document 层（task §2.11，`evidence.mbt:6-8` 文档注释），未削弱。 |
| 3 | 是否任何模型/embedding 尝试未经预算预留？ | 不适用/本任务范围外 | 本包为纯值对象，零模型/embedding 调用（`moon.pkg` 仅一行注释、源码零 import，`audit_deps packages=1`）；无 `BudgetLedger` 可触发，report §7 声明未调用真实 API。不存在“未经预留的尝试”。 |
| 4 | 是否用 Git diff 或 commit 代替 manifest/fingerprint 做最终正确性判断？ | PASS | 本包仅保存 `manifest_hash` 字段（`snapshot.mbt:129`），不实现也不声称实现增量判定；task §6 明确禁止用 git diff/commit 替代，report 未作此宣称。 |
| 5 | 是否可能让 preserved、pending、placeholder 或失败页永久跳过？ | 不适用/本任务范围外 | 页面状态机（preserved/pending/placeholder/失败页）属 context/document/change 层，不在 `core/model` 职责内。`FileEntry` 的 `eligible`/`skip_reason` 是单次 inventory 分类（`snapshot.mbt:37-50`），且 ineligible 强制非空原因、禁止静默排除，不构成“永久跳过”通道。 |
| 8 | 是否新增并非产品所需的公共 Port、全局状态、隐式环境开关或通用插件体系？ | PASS | 未新增公共 FS/Process/HTTP/Clock/Rng Port、全局可变单例、隐式环境开关或通用插件接口。仅交付值对象（`pub` 只读，字段私有）、纯函数与固定内存样例；`moon.pkg` 零依赖声明，源码零 `import`（Grep `^import |app|api|cli|platform|eval` 无匹配）。 |
| 12 | 是否更新契约版本、追踪矩阵和实测证据？ | PASS | 契约版本 `provides: core:model@v1` 声明于 task.md frontmatter；`.mbti` 为冻结接口已纳入版本控制；追踪记录 task.md §7 + report.md + checklist.md 已由执行者更新并记录实际命令/退出码/测试数；实测证据见 report §5，已由本评审复跑一致。共享注册表（`INDEX.md`、架构文档）为主控专属资源，本任务未越界修改（diff 无相关路径），符合 parallel-development-plan 写者纪律。 |

其余 §13 条目（1、6、7、9、10、11）不属本任务 zone 映射必查范围，且本任务为纯值对象契约、无网络/缓存/事件/跨平台原子性/定位有效率相关行为，均不适用 / 本任务范围外，无违反迹象。

## 5. 冻结契约核对（.mbti 公共 surface 与 task.md §2 一致性）

`src/core/model/pkg.generated.mbti` 完整包含 `provides: core:model@v1` 的公共 surface，且与 task.md §2 字段语义一致：

- 类型齐全：`RepoPath`、`SourceKind`、`FileKind`、`Sensitivity`、`Snapshot`、`FileEntry`、`Evidence`、`ModelError` 均出现在 `.mbti`（`pkg.generated.mbti:21-134`）。
- 公开构造器与访问器齐全：`RepoPath::parse/to_string/compare`、`FileEntry::make` + 8 访问器、`Snapshot::make` + 8 访问器 + `entries/find_entry/entry_count/check_evidence`、`Evidence::make` + 6 访问器、`ModelError::message`。
- 私有辅助未导出：`compare_code_units`、`is_drive_letter_prefix` 不在 `.mbti` 中（符合非公共 API 预期）。
- 字段语义一致：`Snapshot` 七字段（`snapshot_id`/`commit?`/`source_kind`/`subdir`/`inventory_policy_hash`/`manifest_hash`/`entries`）、`FileEntry` 八字段、`Evidence` 六字段，与 task.md §2.6 逐条对应。
- 不变量未削弱（源码强制 + L0 覆盖）：
  - 路径校验拒绝空/绝对/盘符/UNC/反斜杠/NUL/空段/`.`/`..`（`path.mbt:20-53`），保留原始大小写、区分大小写比较（`path.mbt:71-101`）。
  - 快照条目按路径字典序稳定排序 + 区分大小写去重，复制输入数组避免篡改调用方（`snapshot.mbt:168-177`）。
  - `LocalDirectory` 的 `commit` 必须为 `None`（`snapshot.mbt:160-167`）。
  - `subdir` 为空或合法 `RepoPath`；身份/hash 字段非空（`snapshot.mbt:145-159`）。
  - `FileEntry` size≥0、content_hash 非空、ineligible 必须非空 skip_reason、eligible 不得带 reason（`snapshot.mbt:31-50`）。
  - `Evidence` 1-based 闭区间，拒 0/负/反向，各字段非空（`evidence.mbt:30-44`）。
  - 证据关联校验：路径存在 + eligible + content_hash 匹配（`snapshot.mbt:252-267`）。
  - `entries()` 返回 `ArrayView`（`clamped_view`），不暴露可原地篡改的可变数组（`snapshot.mbt:235-237`）。
  - 样例纯字面量构造，无 IO/时钟/随机/环境（`sample.mbt` 全文），可重复构造等价值（`sample_test.mbt:47`）。

## 6. 测试与红线合规核对

- L0 覆盖：49 项黑盒测试覆盖 task §5.8/§5.9/§5.10/§5.11 全部要求夹具（路径 11 类、快照 8 类、证据 8 类、样例确定性）。测试体为真实双向断言：成功路径校验字段值，失败路径对意外 `Ok` 断言失败并校验错误信息子串，非空跑、非占位。
- 期望失败全部用 `Result[T, ModelError]`，无 `panic`/`abort`（Grep 仅命中文档注释中的 “never panics” 字样，无实际调用）。
- 无 TODO、无 `...` 空实现、无 skip、无 `unverified` 结论（Grep `TODO|skip|unverified|placeholder` 在源码无命中；命中的 `skip` 均为 `skip_reason` 字段/变量名）。
- 依赖方向：core 包不 import 上层区（app/api/cli/platform/eval），不访问文件系统/网络/环境/时钟/随机源——`audit_deps violations=0` 实证。

## 7. 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| — | — | 无 blocker / major / minor 发现 | — | — |

## 8. 总结

任务 M0-contract-model-000 交付的 `core:model@v1` 契约完整冻结、白名单零越界、G1 五项命令（含补充 fmt 检查）全部可复现且与报告一致，架构 §13 映射条目（2/3/4/5/8/12）逐条核对通过，不变量未削弱且 L0 全覆盖。结论 PASS，无退回修复项。
