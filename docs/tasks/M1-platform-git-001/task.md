---
task_id: M1-platform-git-001
title: 实现 GitAccess 本地/bare 快照、plumbing 与 diff/churn
phase: M1
zone: platform
package: src/platform/git
subagent: moonbit-platform-dev
size: L
status: merged
paths_write:
  - src/platform/git/**
  - docs/tasks/M1-platform-git-001/task.md
  - docs/tasks/M1-platform-git-001/checklist.md
  - docs/tasks/M1-platform-git-001/report.md
paths_read:
  - src/core/model/**
  - src/api/spi/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M0-contract-spi-000/report.md
depends_on: []
requires:
  - api:spi@v2
  - core:model@v1
provides: platform:git@v1
---

## 1 目标与背景

在 `src/platform/git` 实现 `platform:git@v1`：实现 `api:spi` 的 `GitAccess`（`prepare` / `manifest` / `read` / `compare` / `churn`），用于 bare / 本地快照读取与 git plumbing；解析 `diff --name-status` 与 churn 统计；错误映射到 `SpiError`；取消传播；不自行重试。对应架构 §4.1（平台适配区）、§5.1（快照与证据）、§6（核心流程）、产品规格 §5.1、§11.1、§12。

**out of scope（unverified，留 L2）**：远程鉴权、真实网络 `clone` / `fetch`。本任务不联网，远程 `Source` 必须返回明确错误。

## 2 职责边界

- 做：
  1. 核对 `api:spi@v1`、`core:model@v1` 已冻结且实现与 `.mbti` 一致；不一致置 `blocked` 走 ICR。
  2. 创建 `src/platform/git/moon.pkg`，import `hnlyxiaobing/moonwiki/src/api/spi`、`hnlyxiaobing/moonwiki/src/core/model` 与必要标准库；不 import `app` / `cli` / 根 `api` / `eval`。
  3. 定义适配器类型并 `impl GitAccess`：
     - `prepare`：仅接受本地路径与 bare 仓库；用 `rev-parse` / `ls-tree -r` / `cat-file` 读取对象并构造 `SnapshotHandle` 与 manifest；`Source::is_remote` 返回明确 `SpiError`，绝不发起网络。
     - `manifest`：分批返回 `FileMetadata`，遵守 `InventoryPolicy` 的 includes / exclude / max_files / max_bytes；超限返回错误。
     - `read`：按 `SnapshotHandle` + 路径 + 字节上限读取；截断时 `truncated = true`；拒绝越界与非法路径。
     - `compare`：解析 `git diff --name-status` 为 `ChangeCandidates`（added / removed / modified）。
     - `churn`：按窗口统计变更路径与次数。
  4. 进程执行抽象：定义包内命令执行器函数类型并注入；真实实现调用系统 `git`，L0 测试使用脚本化假执行器，不依赖开发机真实 git 状态。
  5. 错误映射：非零退出、输出不可解析、对象缺失等映射为 `SpiError`；不 panic。
  6. 取消传播：在每个 plumbing 调用前后检查注入的 `CancellationToken`；取消返回 `SpiError::Cancelled`。
  7. 安全：凭据只经内存注入，绝不进入 argv / URL / 日志 / 缓存键；错误与警告中的 URL userinfo 必须脱敏。
  8. 所有公开类型与函数写文档注释；同包黑盒 L0 测试（`@git.` 限定）。

- 不做：
  - 不实现远程 clone / fetch / 鉴权、不发起任何网络请求（out of scope，unverified）。
  - 不自行重试；不实现 provider / 模型 / embedding。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
  - 不新增公共 Port；只实现已冻结的 `GitAccess`。
  - 不把注入式命令执行器上升为公共 SPI。

## 3 输入与依赖

- 上游契约 `api:spi@v2`：`GitAccess`、`Source`、`InventoryPolicy`、`SnapshotHandle`、`ManifestStream`、`FileMetadata`、`ReadOutput`、`ChangeCandidates`、`ChurnData`、`SpiError`、`CancellationToken`，以 `.mbti` 为准。
- 上游契约 `core:model@v1`：`RepoPath`、`FileEntry`、`Snapshot`、`FileKind`、`Sensitivity`，以 `.mbti` 为准。
- 权威规则：架构 §4.1、§5.1、§6；产品规格 §5.1、§11.1、§12；架构 §13-1（信任域）、§13-7（缓存键与权限）、§13-11（Windows / 锁 / rename 夹具）。
- 平台适配器纪律：不自行重试、不绕过预算与事件（架构 §5.4）；只有 4 类公共 SPI 是对外契约。

## 4 交付物

1. `src/platform/git/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码（适配器、plumbing 解析、diff/churn 解析、错误映射、安全脱敏）。
3. 同包黑盒 `*_test.mbt`（`@git.` 限定），覆盖全部公开函数与下述不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/platform/git/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，记录两个里程碑的提交、命令、退出码、用例数与偏差。
6. `task.md` 仅允许在 §7 追加执行记录。

### 里程碑（size L，同一分支按序提交）

1. M1：本地 / bare snapshot 与 `rev-parse` / `ls-tree` / `cat-file` plumbing，`prepare` / `manifest` / `read` 与注入式命令执行器；首个可编译 L0 测试通过 `moon check -d`。
2. M2：`compare` / `churn`、取消传播、凭据与 argv 安全用例；最终 `.mbti` 相对 M1 删除行 = 0。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-platform-git-001 --base main` → `[GATE] PASS`。
2. `moon test src/platform/git -v` 全部通过；本包用例数 ≥ 25，0 个测试视为失败。
3. `moon check -d` 退出 0；`moon info` 生成 `src/platform/git/pkg.generated.mbti` 并与源码同一提交；最终 `.mbti` 相对 M1 删除行 = 0。
4. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 仅 `core`、`api/spi`、`platform` 与标准库。
5. 契约提供物：公开 API 清单（`GitAccess` 五个方法 + 构造入口 + 不变量）写入 report.md，且每条不变量至少一个 L0 用例——
   - `GitAccess` 五个方法均有实现与用例；
   - 本地快照 manifest 与 `Snapshot` 条目一致（path / size / content_hash）；
   - 非法、越界、绝对路径被拒绝；
   - `read` 截断标记与字节上限正确；
   - `diff --name-status` 正确解析 added / removed / modified；
   - churn 计数与窗口稳定；
   - 取消在 plumbing 各阶段可观察，返回 `Cancelled`；
   - 凭据不出现在 argv、错误或警告文本中；
   - 远程 `Source` 返回明确错误且不联网。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无「占位 / 待补 / TODO」，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止联网、禁止远程 clone / fetch / 鉴权、禁止调用真实模型 / embedding API。
- 禁止自行重试；禁止绕过 `CancellationToken`。
- 禁止新增公共 Port、修改 `api:spi@v1` 签名或把命令执行器上升为公共 SPI。
- 禁止凭据写入 argv / URL / 日志 / 缓存键。
- 禁止手工编辑 `.mbti`；禁止删除或改义已冻结契约的公开符号。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言。

## 7 执行记录（子 Agent 填写）

- 2026-12-10 契约核对：`api:spi@v1`、`core:model@v1` 存在且 `.mbti` 与描述一致。
- 2026-12-10 **blocked（ICR）**：`api/spi` 五个 trait 为 `pub trait`（跨包只读），
  `pub impl @spi.GitAccess for GitCliAccess` 触发 `[4145] Cannot implement trait ... because it is readonly`。
  最小两包复现确认；`pub(open) trait` 可解。未修改冻结契约，证据与请求见 report.md §1.1。
- 2026-12-10 M1 提交 `5f08d97`：注入式 runner（脚本化 + native stub）、`prepare`/`manifest`/`read`、
  policy 过滤与上限、取消传播、URL 脱敏；44 个 L0 用例，`moon check -d` 通过。trait impl 按 blocker 暂缺。
- 2026-12-10 M2：`compare`/`churn` 解析与窗口校验、平台差异夹具；全部 54 个 L0 用例通过，
  `.mbti` 相对 M1 删除行 0，`moon run scripts/gate.mbtx --task M1-platform-git-001 --base main` → `[GATE] PASS`。
- 2026-12-10 **blocked 解除**：ICR `M1-contract-spi-002`（`1f22ea7`）将五类 trait 改为
  `pub(open) trait`；main 经 merge `7acbbd9` 合入本分支，`requires` 更新为 `api:spi@v2`。
  本包补 `pub impl @spi.GitAccess for GitCliAccess`（5 个方法纯转发），新增
  `spi_trait_test.mbt` 经 trait bound 调用全部 5 个方法；55 个 L0 用例、
  `moon check -d` 与 `moon run scripts/gate.mbtx --task M1-platform-git-001 --base main` 全部通过。
  其余 4 类 SPI trait 属其它适配器，本包不实现（见 report.md §5.1）。
- 2026-12-10 **G3 第 1 轮 3 major 闭环**：manifest 指纹纳入 `FileKind`（`mh2-` 前缀，新增仅 kind 变化用例）；
  子进程环境改为 `git_environment_policy()` + C 端过滤父环境（补 `CREATE_UNICODE_ENVIRONMENT`，
  新增真实子进程毒值用例）；`read`/`compare`/`churn` 取消缺口在 report.md §5 第 9 条显式声明（unverified，
  需 ICR，未改 `api/spi`）。修复若干 minor；64 个 L0 用例、`moon check -d`、gate 全部通过。
