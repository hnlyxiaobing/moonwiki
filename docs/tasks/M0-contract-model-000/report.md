# M0-contract-model-000 执行报告

执行者：moonbit-core-dev
分支：`task/M0-contract-model-000`（从 main HEAD `5737d3be16f5b0c68d1cd687f40908f1f3435c90` 切出，未合并、未推送）
日期：2026-12-09
工作目录：`D:\MoonBit\moonwiki`（主工作树，非独立 worktree）

## 1. 上游契约核对（§5.1）

- `M0-infra-audit-000` 已合并入 main。其 `docs/tasks/M0-infra-audit-000/report.md` **§3 末行明确 `结论（A2 = PASS）`**：新增包目录及相互 import 无需登记到根 `moon.mod`，`moon tree --json` 可提供依赖证据。
- `moon.mod`（根，name=`hnlyxiaobing/moonwiki`）与 `scripts/audit_deps.mbtx` 均存在。
- 工具链版本（与 infra 报告一致）：
  - `moon 0.1.20261207 (454d7df 2026-12-07)`
  - `moonc v1.0.0-rc2+ca74ebe6d (2026-12-04)`
- 未发现 `requires: infra:toolchain@v1` 缺陷，未触发 ICR。

## 2. 交付物清单

`src/core/model/`：

| 文件 | 内容 |
|------|------|
| `moon.pkg` | 包声明（纯值对象，无内部 import） |
| `enums.mbt` | `SourceKind`、`FileKind`、`Sensitivity`（`pub(all)`） |
| `error.mbt` | `ModelError` 枚举（20 变体）+ `message()` |
| `path.mbt` | `RepoPath`（`pub` 只读）+ `parse`/`to_string`/`compare`；私有 `compare_code_units`、`is_drive_letter_prefix` |
| `evidence.mbt` | `Evidence`（`pub` 只读）+ `make` + 6 访问器 |
| `snapshot.mbt` | `FileEntry`、`Snapshot`（`pub` 只读）+ `make` + 访问器 + `entries`/`find_entry`/`entry_count`/`check_evidence` |
| `sample.mbt` | 固定内存样例 `sample_entries`/`sample_snapshot`/`sample_snapshot_local`/`sample_evidence` |
| `pkg.generated.mbti` | `moon check` 工具生成，纳入版本控制，未手工编辑 |
| `path_test.mbt` | 15 项黑盒 L0 |
| `evidence_test.mbt` | 7 项黑盒 L0 |
| `snapshot_test.mbt` | 22 项黑盒 L0 |
| `sample_test.mbt` | 5 项黑盒 L0 |

`docs/tasks/M0-contract-model-000/`：`checklist.md`、`report.md`（本文件），以及对 `task.md` §7 的执行记录追加。

## 3. `.mbti` 冻结接口审阅

`src/core/model/pkg.generated.mbti` 由 `moon check` 生成（头行 `// Generated using moon info, DON'T EDIT IT`），非空，包含：

- `pub(all) enum FileKind { Source, Documentation, Config, Manifest, Test, Other }`
- `pub(all) enum SourceKind { Git, LocalDirectory }`
- `pub(all) enum Sensitivity { Unknown, Normal, Sensitive }`
- `pub enum ModelError { ...20 变体... }` + `pub fn ModelError::message(Self) -> String`
- `pub struct RepoPath` + `parse`/`to_string`/`compare`（字段 `path` 私有，外部不可直接构造）
- `pub struct FileEntry` + `make` + 8 访问器
- `pub struct Snapshot` + `make` + 8 访问器 + `entries()->ArrayView[FileEntry]` + `find_entry` + `entry_count` + `check_evidence`
- `pub struct Evidence` + `make` + 6 访问器

私有辅助 `compare_code_units`、`is_drive_letter_prefix` 未出现在 `.mbti`，符合预期（非公共 API）。

## 4. 关键决策与工具链事实

以下事实通过一次性 spike（`target/m0-w0-spikes/mcval`，已在提交前删除）发现并在真实包验证：

1. **可见性模型**：本工具链中 `pub` 类型/枚举对外部是**只读**的（`[4036] Cannot create values of the read-only type`），外部无法构造变体或字段。要让下游/测试能构造枚举变体，必须用 `pub(all)`。因此：
   - `SourceKind`/`FileKind`/`Sensitivity` 用 `pub(all) enum`（无不变量，下游需构造它们传给构造器）；
   - `RepoPath`/`FileEntry`/`Snapshot`/`Evidence`/`ModelError` 保持 `pub`（字段私有，只能经 `make`/`parse` 构造，从而强制不变量；外部可调用访问器与 `==`/`message()`）。
2. **struct 字面量语法**：必须写 `Type::{ field: value }`，`::` 不可省略（否则 `[3002] Unexpected '{' after Type, missing '::'`）。
3. **无错误传播操作符**：`?`/`!` 均不可用（`[3002]`）；用显式 `match f() { Ok(v) => v, Err(e) => return Err(e) }`。
4. **断言**：`assert!`/`assert_eq!` 已移除，`assert` 是保留字（`[0035]`）；用 prelude 的 `assert_true(cond, msg?: StringView)`。
5. **`String::compare` 非字典序**：实测它**按长度优先**（`"z".compare("aa") == -1`）。路径排序需要常规大小写敏感字典序，故 `RepoPath::compare` 自实现 `compare_code_units`：逐 code unit 比较，前缀短者优先。已在文档注释中说明此偏离原因。
6. **黑盒测试**：`*_test.mbt` 中用 `@model.<Name>` 引用包；只读类型通过 `parse`/`make` 获取值后匹配，错误断言通过 `e.message()` 子串匹配。

## 5. G1 自检命令结果（§5）

所有命令 `cwd = D:\MoonBit\moonwiki`：

| # | 命令 | 退出码 | 关键输出 | 结论 |
|---|------|--------|----------|------|
| 5.2 | `moon fmt` | 0 | 无 unformatted | PASS |
| 5.2 | `moon fmt --check` | 0 | 无 unformatted | PASS |
| 5.3 | `moon check`（全项目） | 0 | 无 Error / 无 Warning | PASS |
| 5.4 | `moon test src/core/model -v` | 0 | `Total tests: 49, passed: 49, failed: 0.` | PASS |
| 5.5 | `moon test`（全项目） | 0 | `test run completed total=49 passed=49 failed=0` | PASS |
| 5.6 | `moon run scripts/audit_deps.mbtx --root .` | 0 | `audit: packages=1 violations=0` | PASS |
| 5.7 | `moon build --target native` | 0 | 构建成功 | PASS |

测试计数：path 15 + evidence 7 + snapshot 22 + sample 5 = **49**，全部通过，0 失败。

## 6. 偏差说明

- 无功能性偏差：§2 全部职责与 §5 全部验收均 PASS。
- `_build/` 与 `scripts/_build/` 未被 `.gitignore` 覆盖（禁止修改 `.gitignore`）：通过**仅 `git add` 白名单文件**、不暂存构建产物解决；提交前清理。最终提交不含这些目录。
- `moon.mod` 在运行 `moon` 命令时被工具链触发行尾符差异（无实质内容改动，`git diff` 为空）：已 `git restore moon.mod` 还原，提交不含 `moon.mod` 改动。
- `moon build --target native` 仅证明本包可由发行目标编译，**不据此宣称三平台已验证**（Windows 本地）。
- CI 远端未实际触发（与 infra 报告一致），本地验收已通过。

## 7. 安全与红线合规

- 无 `panic`/`abort`；所有预期失败以 `Result[T, ModelError]` 表达；`ModelError` 可比较（`Eq`）、可诊断（`message()`）。
- 包内不访问文件系统、网络、环境变量、时钟或随机源；时间与随机性一律由参数注入（本包不生成 ID/hash）。
- 不 import `app`/`api`/`cli`/`platform`/`eval`（`audit_deps` violations=0）。
- 未新增公共 FS/Process/HTTP/Clock/Rng Port、全局可变单例或通用插件接口。
- `entries()` 返回 `ArrayView`（`clamped_view`），不暴露可原地篡改的可变数组。
- 未修改 `moon.mod`、`docs/tasks/INDEX.md`、其他任务文件、`.trae/**`、`.gitignore`；`task.md` 仅在 §7 追加执行记录。
- 未调用真实模型/embedding API，全部 L0 离线。

## 8. 最终状态

- 源码 + 同包黑盒 L0 测试随本任务交付，无"测试后补"。
- `moon check` 零错误；无 TODO、无占位实现、无 skip、无 `unverified` 结论。
- 工作分支：`task/M0-contract-model-000`，HEAD 留在该分支，不自行合并、不更新任务状态（由主控统一写入）。
