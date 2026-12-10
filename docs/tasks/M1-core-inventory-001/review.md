# Review: M1-core-inventory-001

- 评审人: moonbit-reviewer
- 结论: PASS（无 blocker；1 项 major、5 项 minor 建议后续处理）
- 白名单审计: PASS（`git diff --name-only main..HEAD` 共 16 个文件，全部落在 `paths_write` 内；实现提交 `fe073e1` 为 `src/core/inventory/**` 13 个文件，文档提交 `09db246` 为本任务 3 个文档）
- 构建与测试: PASS

复跑环境：worktree `d:\MoonBit\moonwiki\.worktrees\M1-core-inventory-001`，分支 `task/M1-core-inventory-001`，`main=fee35df`（`merge-base --is-ancestor main HEAD` 通过），`moon 0.1.20261207 (454d7df 2026-12-07)`。

| 命令 | 结果 |
|---|---|
| `moon run scripts/gate.mbtx --task M1-core-inventory-001 --base main` | 退出码 0；`[INFO] isolation: worktree`、`[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`、`[PASS] dependency audit`、`[PASS] whitelist audit (16 changed files, all within paths_write)`、`[GATE] PASS` |
| `moon test src/core/inventory` | 退出码 0；`Total tests: 67, passed: 67, failed: 0` |
| `moon check -d` | 退出码 0；无 error / 无 warning（`no work to do`），警告即错误口径通过 |

G1 自检与 report.md §5 可复现；`checklist.md` 全部勾选且无 TODO/占位；提交后工作树 `git status --porcelain` 为空。

## 白名单与测试期望审计

- 变更清单：`docs/tasks/M1-core-inventory-001/{checklist,report,task}.md` + `src/core/inventory/` 下 13 个文件；与 `paths_write` 求差集为空。
- `task.md` 仅改动 §7 执行记录（另在文件末尾多出一个空行），frontmatter 与 §1–§6 未变。
- 第 8 步测试期望审计：diff 中**没有**修改或删除任何既有断言/夹具；`src/core/model/**` 零改动（`core:model` 的 49 项期望保持原样），新增测试均为本任务新包的黑盒 L0。PASS。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| major | `src/core/inventory/glob.mbt:21-76` | `glob_at` 为朴素递归回溯匹配器，`*` 与 `**` 分支对每个位置递归尝试剩余模式，最坏复杂度为指数级；包内对 pattern 长度、星号数量与路径长度均无上限，也没有可注入的取消令牌。`.moonwiki.toml` 的 include/exclude 允许仓库侧“收窄”（架构 §9.1），因此恶意仓库可构造如 `*a*a*a*a*…*b` 的 exclude 使 `build_manifest` 在 50k 文件上长时间阻塞。属静态复杂度分析结论，未做性能实测。 | §9.3（对抗性场景：资源监督/超时）、§13-11（恶意仓库夹具） | 改为迭代式/带记忆化的线性匹配，或对 pattern 长度与连续星号数设硬上限；若确实要求 pattern 来自受信配置，须在 `matches_glob`/`InventoryPolicy` 文档中写成明确前置条件，并由调用层做超时监督。 |
| minor | `src/core/inventory/manifest.mbt:276-283` | `is_lock_file` 只匹配 `*.lock`、`*.lockb`、`package-lock.json`、`npm-shrinkwrap.json`、`go.sum`，未覆盖 `pnpm-lock.yaml` 这一主流锁文件，产品规格“跳过锁文件”的类别覆盖不完整。 | 产品规格 §5.1（跳过锁文件）；架构 §4.2（inventory 为过滤规则唯一权威） | 补齐 `pnpm-lock.yaml`（及 `pnpm-workspace` 相关锁），并增加对应 L0 用例。 |
| minor | `src/core/inventory/policy.mbt:4-6`、`policy.mbt:9-16` | `SkipCategories` 文档声称调用方可以“builds the record directly”，但类型是 `pub struct`（非 `pub(all)`），字段对外不可见，包外只能使用 `all()`/`none()`，无法按类别粒度配置；文档与真实公共 API 不一致。 | §13-8（公共 API 面与产品需求一致） | 二选一：提供 `SkipCategories::make(binary, build_artifacts, …)`，或把文档改为“仅 all()/none()”；如需直接构造则改 `pub(all) struct`。 |
| minor | `src/core/inventory/policy.mbt:97-99` | 三个上限均用 `Int32`，可表达的最大仓库字节上限约 2 GiB；产品允许 `--allow-large-repo` 放宽（规格 §5.1），大于 2 GiB 的仓库无法在本层表达，而 `RepositoryTooLarge` 的累计值却用 `Int64`，类型不一致。 | 产品规格 §5.1（超限与放宽）、§13-12（契约可演进） | `max_total_bytes` 改用 `Int64`（或明确文档化上限与 CLI 侧降级语义）。 |
| minor | `src/core/inventory/path_safety.mbt:108-134` | 私有的 `compare_code_units` 复制了 `core:model` 的 `RepoPath::compare` 实现（`src/core/model/path.mbt:78-101`）。路径排序语义应单点维护，两份实现存在漂移风险。 | §5.1（路径比较语义为快照不变量）、§13-12（契约单点） | 由 `core:model` 公开规范化比较器并在两处复用，或至少加注释与交叉用例锁定两者一致性。 |
| minor | `src/core/inventory/path_safety.mbt:43-71` | 仅供内部使用的谓词 `is_windows_reserved_name` 被导出为公共 API（见 `pkg.generated.mbti:16`），扩大了契约面，却无独立产品用途；公共面只应有 `check_path_safety` / `check_case_insensitive_collisions`。 | §13-8（不新增非产品所需的公共面） | 改为包内私有；黑盒测试通过 `check_path_safety` 覆盖，或保留导出但纳入 `core:inventory@v1` 契约说明。 |

## §13 条目核对（zone=core：2、3、4、5、8；全部：12）

| 条目 | 结论 | 依据 |
|---|---|---|
| 2（模型绕开 evidence_id 制造路径/行号） | PASS | 本包不消费模型输出；路径经 `RepoPath::parse` + `check_path_safety` 双重校验（`manifest.mbt:33-44`），无 HTML/链接/Mermaid 面。 |
| 3（未预算预留的模型/embedding 尝试） | PASS | 包内无任何模型/embedding/网络调用，`moon.pkg` 仅 import `core/model`；`audit_deps` 0 violations。 |
| 4（用 git diff/commit 代替 manifest/fingerprint） | PASS | 不读取 git；身份字段全部由 `InventoryInput` 显式传入并经 `Snapshot::make` 校验。观察：`manifest_hash`/`snapshot_id` 只校验非空、不回算（任务书 §2 明确禁止实现哈希），未来调用方必须按 §5.1 由排序后条目计算。 |
| 5（preserved/pending/placeholder/失败页永久跳过） | PASS | 所有被过滤条目以 `eligible=false` + 非空 `skip_reason` 保留，无静默丢弃；一致性由 `FileEntry::make` 兜底（`manifest.mbt:85-98`）。 |
| 8（新增非必需公共 Port/全局状态/隐式环境开关） | PASS | 无 Port、无顶层可变状态、无环境变量/时钟/随机源；仅 minor 公共面过宽（见发现）。 |
| 12（契约版本、追踪矩阵、实测证据） | PASS | `provides: core:inventory@v1`；`pkg.generated.mbti` 与源码同一提交；report/checklist 记录实际命令与退出码。`INDEX.md` 按并行纪律由主控更新，执行者未越界。 |

## 七项红线探针

1. **abort / panic 位置**：生产源码（`policy.mbt`、`input.mbt`、`error.mbt`、`glob.mbt`、`path_safety.mbt`、`manifest.mbt`）无 `abort`/`panic`/`try!`，预期失败全部走 `Result`；`abort` 仅出现在测试夹具的不可达分支（`test_support_test.mbt:22,133,144,155`、`policy_test.mbt:16`、`manifest_test.mbt:447`）。PASS。
2. **模块级可变状态/全局单例**：无顶层 `let mut`、无 `Ref`、无单例；所有状态为函数参数或局部值。PASS。
3. **凭据进入 URL/日志/缓存**：包内无 URL、token、api_key、缓存键概念；`InventoryError::message` 只嵌入路径与数值，不含凭据。PASS（观察：错误消息未转义路径中的控制字符，但本包不写日志/报告，且非凭据）。
4. **公共 `.mbti` 泄漏 Port/provider/experimental runtime**：`pkg.generated.mbti` 仅导出 `@model` 类型与 `core/debug`（`#derive(Debug)`），无第 5 类 Port、具体 provider 或 eval 依赖。PASS。
5. **关键事件丢失（sink 失败是否返回错误）**：本包无事件 sink、usage/预算账务；跳过决策全部落盘到 `FileEntry.skip_reason`，不存在丢弃通道。N/A（无 sink，不构成风险）。
6. **警告被忽略/压制**：无 `@warning`、`ignore` 或压制属性；`moon check -d` 复跑 0 warning。PASS。
7. **Recording/Replay 的 miss/重复消费/脚本耗尽**：本包不含 Recording/Replay 任何实现，测试全部为纯 L0。N/A（不适用）。

## 总结

实现与任务书边界、依赖方向、结果错误语义和 L0 覆盖一致，门禁与 67 项测试可独立复现，未发现白名单越界、测试篡改或架构红线违反，结论 PASS；建议在后续任务处理 glob 最坏复杂度（major）与锁文件覆盖、公共面收敛等 minor 项。
