---
task_id: M1-core-inventory-001
title: 实现确定性文件清单、过滤策略与路径安全策略
phase: M1
zone: core
package: src/core/inventory
subagent: moonbit-core-dev
size: M
status: drafted
paths_write:
  - src/core/inventory/**
  - docs/tasks/M1-core-inventory-001/task.md
  - docs/tasks/M1-core-inventory-001/checklist.md
  - docs/tasks/M1-core-inventory-001/report.md
paths_read:
  - src/core/model/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M0-infra-audit-000/report.md
depends_on: []
requires: core:model@v1
provides: core:inventory@v1
---

## 1 目标与背景

在 `src/core/inventory` 实现 `core:inventory@v1`：把上游提供的原始文件元数据按**显式、确定性、可解释**的过滤策略整理为 `Snapshot`/`FileEntry` 清单，并实现路径写出安全策略。对应架构 §4.2（inventory：过滤规则、文件清单、路径与敏感信息策略）、§5.1（快照与证据不变量）、§8.2，产品规格 §5.1（输入安全限制默认值）。

本包是纯函数区：不读文件系统、网络、环境变量与时钟；所有输入由调用方显式传入，同输入必须同输出。过滤策略、限额与路径安全规则是唯一的权威，不得在别处维护第二套默认值。

## 2 职责边界

- 做：
  1. 核对 `core:model@v1` 已冻结且实现与 `src/core/model/pkg.generated.mbti` 一致；不一致立即置 `blocked` 并在 report.md 写明证据，走 ICR。
  2. 创建 `src/core/inventory/moon.pkg`，仅 import `hnlyxiaobing/moonwiki/src/core/model` 与必要的标准库；不得 import `app`、`api`、`cli`、`platform`、`eval`。
  3. 定义 `InventoryPolicy`：仓库总字节上限、文件数上限、单文件字节上限、include/exclude 规则、跳过类别（二进制/构建产物/依赖目录/锁文件/压缩包/媒体文件）、敏感路径规则。全部为显式字段，禁止环境变量、时钟、随机默认值。
  4. 定义上游输入类型（如 `RawFileEntry`/`InventoryInput`）：路径、字节大小、语言、`FileKind`、`content_hash`、二进制判定标志、敏感信号。二进制判定与内容哈希由上游提供，本包不做内容嗅探。
  5. 纯函数 `build_manifest(policy, input) -> Result[ManifestResult, InventoryError]`：按策略过滤、去重、排序，生成带 `eligible`/`skip_reason` 的 `FileEntry`，再经 `@model.Snapshot::make` 组装 `Snapshot`。身份字段（`snapshot_id`、`manifest_hash`、`policy_hash`、`commit?`、`source_kind`、`subdir`）由输入提供，本包只校验非空与不变量，不实现加密哈希。
  6. 过滤规则必须产生非空 `skip_reason`；`eligible=true` 不得携带跳过原因，遵循 `FileEntry` 不变量。
  7. 路径安全策略（纯函数）：拒绝模型层已禁形态之外的写出冲突——Windows 保留名（CON/PRN/AUX/NUL/COM1-9/LPT1-9 及其带扩展名形式）、结尾空格或点、大小写不敏感冲突（同一清单内仅大小写不同的两条路径视为冲突）。若标准库不提供 Unicode 规范化，必须显式记录该限制为 `unverified`，不得静默通过。
  8. 排序使用 `RepoPath::compare`，保证清单按路径字典序稳定；去重按区分大小写语义。
  9. 超限（仓库过大/文件过多/单文件过大）返回可诊断 `InventoryError`，不自行决定“允许大仓库”——该开关属于 CLI 层。
  10. 为所有公开类型与函数写文档注释；为所有公开函数提供黑盒 L0 测试（测试内引用本包符号一律写 `@inventory.`）。
- 不做：
  - 不读文件系统、网络、环境变量、时钟、随机源；不计算真实内容哈希、manifest 哈希或 snapshot ID。
  - 不实现 Git plumbing、符号链接/reparse point 解析、二进制内容嗅探、敏感信息脱敏渲染。
  - 不实现 PagePlan、选包评分、检索、上下文、渲染、报告。
  - 不修改 `moon.mod`、其他包、`docs/tasks/INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约：`core:model@v1`（`RepoPath`、`FileEntry`、`Snapshot`、`FileKind`、`Sensitivity`、`SourceKind`、`ModelError`），以 `src/core/model/pkg.generated.mbti` 为准。
- 权威规则来源：产品规格 §5.1 安全限制默认值（1 GiB / 50,000 文件 / 单文件 2 MiB，跳过二进制、构建产物、依赖目录、锁文件、压缩包、媒体）；架构 §5.1 快照不变量；架构 §9.2/§9.3 路径与内容安全。
- 本任务无外部模块依赖；只用标准库与本包源码。
- 精确 MoonBit 类型名、构造器参数与可见性以最终 `.mbti` 为准，但不得削弱上述不变量。

## 4 交付物

1. `src/core/inventory/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码：策略、路径安全、清单构建、错误；不得堆成无边界大文件。
3. 同包黑盒 `*_test.mbt`，覆盖全部公开函数与下述不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/core/inventory/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，逐项对应 §2、§5，记录实际命令、退出码、用例数与偏差。
6. 本任务 `task.md` 仅允许在 §7 追加执行记录；不得修改 frontmatter 或 §1–§6。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-inventory-001 --base main` → `[GATE] PASS`（含 fmt --check、check --deny-warn、test、依赖审计、白名单差集）。
2. `moon test src/core/inventory -v` 全部通过；本包用例数 ≥ 40，0 个测试视为失败。
3. `moon info` 生成 `src/core/inventory/pkg.generated.mbti` 并与源码同一提交；相对基线 `.mbti` 删除行 = 0（新增包首次为新文件）。
4. 契约提供物：下列公开 API 均存在文档注释，且每条不变量都有对应 L0 用例——
   - 策略构造/校验：非法上限（0、负值、文件上限小于 0）返回 `Err`；
   - 过滤：二进制/构建产物/依赖目录/锁文件/压缩包/媒体扩展各自命中并给出非空 `skip_reason`；
   - include/exclude 同时命中时的确定性裁决；
   - 去重：仅大小写不同的两条路径判为冲突；完全同路径判为重复；
   - 排序：乱序输入得到 `RepoPath::compare` 稳定顺序；
   - `eligible`/`skip_reason` 一致性；
   - 路径安全：Windows 保留名、结尾空格/点、大小写冲突分别被拒；
   - 超限：仓库字节、文件数、单文件字节三类分别返回专用错误；
   - 身份字段：空 `snapshot_id`/`manifest_hash`/`policy_hash` 被 `Snapshot::make` 拒绝且可诊断。
5. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval`。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无“占位/待补/TODO”，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`docs/tasks/INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止 import 上层区或直接访问文件系统、网络、环境变量、时钟、随机源；测试同样不得访问真实外部资源。
- 禁止调用真实模型/embedding API 或发起网络请求。
- 禁止手工编辑 `.mbti`；禁止删除或改义 `core:model@v1` 的既有公开符号。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`，仅夹具不可达分支可用 `abort`。
- 禁止削弱或删除任何既有测试断言（`core:model` 的 49 项测试期望即契约）。
- 禁止在本任务内实现哈希算法、Git 读取或二进制嗅探。

## 7 执行记录（子 Agent 填写）

- 开始时间：2026-12-10
- 实际执行目录 / worktree：`d:\MoonBit\moonwiki\.worktrees\M1-core-inventory-001`（分支 `task/M1-core-inventory-001`，`[INFO] isolation: worktree`）
- `core:model@v1` 核对结果：通过。`pkg.generated.mbti` 中 `RepoPath`/`FileEntry`/`Snapshot`/`FileKind`/`Sensitivity`/`SourceKind`/`ModelError` 与任务书 §3 一致，未修改 `core/model`，未触发 ICR。
- 关键决策：限额在过滤前对全部上游文件判定；跳过原因固定优先级（敏感→二进制→构建产物→依赖目录→锁文件→压缩包→媒体→exclude→include）；exclude 优先于 include；完全同路径同元数据折叠、同路径异元数据报错、仅大小写不同报冲突；身份字段由输入提供且只经 `Snapshot::make` 校验；产品规格默认值仅存在于 `default_safe()`。
- `.mbti` 核对：`moon info` 生成，与源码同一提交；新增包首次生成，基线删除行 = 0；未手改。
- 偏差说明：`api:spi@v1` 已冻结同名 SPI `InventoryPolicy`，与 `core:inventory@v1` 权威策略的映射留待后续契约任务（本任务未改 `api/spi`）；Unicode NFC/NFD 规范化冲突未检测，已标 `unverified`（见 `check_path_safety` 文档与 report.md §4）。
- G1 自检结果：`moon check -d` 0 错误；`moon test src/core/inventory -v` 67/67；全项目 `moon test` 176/176；`audit_deps` packages=3 violations=0；`scripts/gate.mbtx --task M1-core-inventory-001 --base main` → `[GATE] PASS`（含 fmt/check/test/依赖审计/白名单）。实现提交：`fe073e154801f4cb62b6a18a01d80ca93e2af4ef`。

