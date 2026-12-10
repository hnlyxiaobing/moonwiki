# M1-core-inventory-001 验收清单 (core:inventory@v1)

- 执行者：`moonbit-core-dev`
- 分支：`task/M1-core-inventory-001`
- worktree：`d:\MoonBit\moonwiki\.worktrees\M1-core-inventory-001`
- 工具链：`moon 0.1.20261207 (454d7df 2026-12-07)`，Windows PowerShell 5
- 实现提交：`fe073e154801f4cb62b6a18a01d80ca93e2af4ef`
- 核对日期：2026-12-10

## §2 职责边界逐项核对

| # | 职责 / 禁止项 | 结果 | 证据 |
|---|---------------|------|------|
| 1 | 核对 `core:model@v1` 冻结契约与 `.mbti` 一致 | pass | `src/core/model/pkg.generated.mbti` 存在；`RepoPath`/`FileEntry`/`Snapshot`/`FileKind`/`Sensitivity`/`SourceKind`/`ModelError` 签名与任务书 §3 一致，见 report.md §1 |
| 2 | `moon.pkg` 仅 import 本仓库 `core/model` 与必要标准库；不 import 上层区 | pass | `src/core/inventory/moon.pkg` 仅 `hnlyxiaobing/moonwiki/src/core/model`；`audit_deps` packages=3 violations=0 |
| 3 | `InventoryPolicy` 显式字段：总字节/文件数/单文件字节/include/exclude/跳过类别/敏感路径 | pass | `policy.mbt`；无环境变量、时钟、随机默认值；默认值仅 `default_safe()` 一处 |
| 4 | 上游输入类型：路径/大小/语言/`FileKind`/`content_hash`/二进制标志/敏感信号 | pass | `input.mbt` 中 `RawFileEntry`、`InventoryInput` |
| 5 | 纯函数 `build_manifest`：过滤、去重、排序、`FileEntry`、`@model.Snapshot::make` | pass | `manifest.mbt`；身份字段由输入提供，仅校验非空与不变量，不实现哈希 |
| 6 | 跳过必带非空 `skip_reason`；eligible 不带原因 | pass | `classify` 固定优先级；`FileEntry::make` 兜底；用例 `every entry obeys the eligible/skip-reason invariant` |
| 7 | 路径安全：保留名、结尾空格/点、大小写冲突；Unicode 规范化限制显式记录 | pass | `path_safety.mbt`；Unicode 规范化冲突在文档标注 `unverified`，见 report.md §4 |
| 8 | 排序用 `RepoPath::compare`；去重按区分大小写语义 | pass | `build_manifest` 排序 + `Snapshot::make` 二次排序；用例 `sorts entries with RepoPath::compare` |
| 9 | 仓库过大/文件过多/单文件过大返回专用 `InventoryError` | pass | `RepositoryTooLarge` / `TooManyFiles` / `FileTooLarge` 三类用例 |
| 10 | 公共类型/函数文档注释；每个公开函数黑盒 L0 测试（`@inventory.` 限定） | pass | 全部公开项带 `///|`；`*_test.mbt` 均以 `@inventory.` 引用；67 项测试 |
| 11 | 不读文件系统/网络/环境变量/时钟/随机源；不计算真实哈希 | pass | 源码无相关 import 或调用；`core/model` 之外无依赖 |
| 12 | 不做 Git plumbing、符号链接解析、内容嗅探、脱敏渲染、PagePlan/检索/渲染 | pass | 包内无相应实现 |
| 13 | 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**` | pass | `git diff --name-only main..HEAD` 仅 `src/core/inventory/**` 与本文档目录 |
| 14 | 不用 panic/abort/try! 处理预期失败 | pass | 生产源码仅 `match`/`Result`；`abort` 仅测试夹具不可达分支 |
| 15 | 不手工编辑 `.mbti` | pass | `pkg.generated.mbti` 由 `moon info` / `moon check` 生成，未手改 |
| 16 | 不削弱 `core:model` 既有测试 | pass | `src/core/model/**` 零改动；全项目 176/176 通过 |

## §5 验收标准逐条核对

| # | 标准 | 结果 | 证据 |
|---|------|------|------|
| 1 | `moon run scripts/gate.mbtx --task M1-core-inventory-001 --base main` → `[GATE] PASS` | pass | `[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`、`[PASS] dependency audit`、`[PASS] whitelist audit (13 changed files)`、`[GATE] PASS`；`[INFO] isolation: worktree` |
| 2 | `moon test src/core/inventory -v` 全部通过，本包用例 ≥ 40 | pass | `Total tests: 67, passed: 67, failed: 0` |
| 3 | `moon info` 生成 `.mbti` 并与源码同一提交；相对基线删除行 = 0 | pass | `pkg.generated.mbti` 与源码同属提交 `fe073e1`；新包首次生成，基线删除行 = 0（新增文件） |
| 4a | 策略构造：0 / 负值 / 文件上限 < 0 返回 `Err` | pass | 6 项 `policy make rejects ...` 用例（0 与负值 × 三类上限） |
| 4b | 二进制/构建产物/依赖目录/锁文件/压缩包/媒体各自命中且非空原因 | pass | `skips binary files`、`skips build output directories`、`skips compiled object suffixes`、`skips dependency directories`、`skips dependency lock files`、`skips archive containers`、`skips media files case-insensitively` |
| 4c | include/exclude 同时命中的确定性裁决 | pass | `exclude wins when include and exclude both match`（exclude 优先） |
| 4d | 仅大小写不同判冲突；完全同路径判重复 | pass | `rejects case-only path collisions`、`collapses exact duplicates ...`、`rejects duplicates with conflicting metadata` |
| 4e | 乱序输入得到 `RepoPath::compare` 稳定顺序 | pass | `sorts entries with RepoPath::compare`、`records skipped entries in sorted path order` |
| 4f | `eligible` / `skip_reason` 一致性 | pass | `every entry obeys the eligible/skip-reason invariant` |
| 4g | 保留名、结尾空格/点、大小写冲突分别被拒 | pass | `path safety rejects ...` 6 项 + `rejects case-only path collisions`；`build_manifest` 集成用例 `reserved Windows name`、`trailing dot` |
| 4h | 仓库字节/文件数/单文件字节三类专用错误 | pass | `repository byte limit yields RepositoryTooLarge`、`file-count limit yields TooManyFiles`、`per-file byte limit yields FileTooLarge` |
| 4i | 空 `snapshot_id`/`manifest_hash`/`policy_hash` 被拒绝且可诊断 | pass | 3 项 `empty ... is rejected by the model guard`，错误消息含字段名 |
| 5 | `moon run scripts/audit_deps.mbtx --root .` 退出 0；无上层区 import | pass | `audit: source=moon_tree root=.`、`audit: packages=3 violations=0`；`.mbti` import 仅 `core/debug` + `src/core/model` |
| 6 | `git diff --name-only main..HEAD` 与 `paths_write` 差集为空 | pass | gate `[PASS] whitelist audit (13 changed files, all within paths_write)`；实现提交已核对 |
| 7 | `checklist.md` 全部勾选；`report.md` 无占位/待补/TODO | pass | 本文件 + report.md；无 TODO/占位实现 |

## 偏差 / unverified（详见 report.md §4）

- **observation**：`api:spi@v1` 已冻结一个同名的 SPI 层 `InventoryPolicy`（4 字段）；本包按任务书 §2.3 提供 `core:inventory@v1` 的权威策略（7 字段）。两者映射留待后续契约任务，未在本任务修改 `api/spi`。
- **decision**：三类限额在过滤之前对上游报告的全部文件判定；过滤只决定 `eligible`，不改变限额判定。
- **decision**：include/exclude 同时命中时 exclude 优先；跳过原因按固定优先级输出。
- **unverified**：Unicode NFC/NFD 规范化冲突未检测（标准库无规范化能力），已在 `check_path_safety` 文档显式记录。
