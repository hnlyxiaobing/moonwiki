---
task_id: M1-core-change-001
title: 实现清单比较、影响传播与人工修改判定
phase: M1
zone: core
package: src/core/change
subagent: moonbit-core-dev
size: M
status: merged
paths_write:
  - src/core/change/**
  - docs/tasks/M1-core-change-001/task.md
  - docs/tasks/M1-core-change-001/checklist.md
  - docs/tasks/M1-core-change-001/report.md
paths_read:
  - src/core/model/**
  - src/core/graph/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M1-core-graph-001/report.md
depends_on: []
requires:
  - core:model@v1
  - core:graph@v1
provides: core:change@v1
---

## 1 目标与背景

在 `src/core/change` 实现 `core:change@v1`：面向 `Snapshot` 清单与 `PackageGraph` 依赖边，计算文件级增量（新增/删除/修改）、把变更传播为页面失效集合、并识别人工修改页面。对应产品规格 §11.1–§11.3（状态文件、更新策略、缓存）、架构 §5.1（快照与证据）、§5.2（页面计划与生成指纹）。

本包是**纯函数**包：不读文件、不读 git diff/commit、不读时钟/环境/随机。manifest 与生成指纹是增量正确性的最终依据（架构 §13-4）；git 变更只作为提示信号，不得替代清单比较。

## 2 职责边界

- 做：
  1. 核对 `core:model@v1`、`core:graph@v1` 已冻结且实现与 `.mbti` 一致；不一致置 `blocked` 走 ICR。
  2. 创建 `src/core/change/moon.pkg`，仅 import `hnlyxiaobing/moonwiki/src/core/model`、`hnlyxiaobing/moonwiki/src/core/graph` 与必要标准库。
  3. 清单比较：以 `RepoPath` + `content_hash` 为键，输出 `added` / `removed` / `modified`；同内容不同路径不误判为修改；输出按 `RepoPath::compare` 稳定排序。
  4. 影响传播：以 `PackageGraph` 的 `DependencyEdge` 构建**反向**依赖（谁依赖谁），把变更文件映射到受影响包，再经调用方注入的「页面 → 依赖文件 / 依赖包」映射得到受影响页面；遍历必须确定性且对环安全（去重 + 访问集）。
  5. 人工修改判定：页面当前内容哈希 ≠ 上次生成哈希 → 标记为人工修改；只输出判定与默认处置建议（保留 / 可覆盖），不自行执行保留或覆盖。
  6. 页面失效集合：输出受影响 `page_id` 与失效原因（文件变更、依赖包变更、人工修改、计划/指纹变化），按 `page_id` 稳定排序；同一页面多条原因合并为一条并保留去重后的原因集合。
  7. 无变更快速路径：返回空失效集合与 `no_change` 信号，不产生伪失效。
  8. 所有公开类型与函数写文档注释；同包黑盒 L0 测试（`@change.` 限定）。

- 不做：
  - 不读文件系统 / git / 网络 / 环境变量 / 时钟 / 随机；不调用 `git diff` 或 commit 判定正确性。
  - 不实现页面生成、预算、评分、检索、文档校验、报告序列化。
  - 不依赖 `core/document`、`core/plan` 或任何未冻结契约。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约 `core:model@v1`：`Snapshot`、`FileEntry`、`RepoPath`、`FileKind`、`ModelError`，以 `.mbti` 为准。
- 上游契约 `core:graph@v1`：`PackageGraph`、`PackageNode`、`DependencyEdge`、`PackagePath`，以 `.mbti` 为准。
- 页面级输入（本包自有类型，由调用方注入）：`page_id`、页面依赖文件集合、页面依赖包集合、上次生成内容哈希、当前内容哈希、可选计划/指纹哈希。
- 权威规则：产品规格 §11.1–§11.3；架构 §5.1、§5.2、§13-4。
- 已知背景：`core:graph@v1` 的 W1 剩余 major 仍记录在 INDEX「剩余风险」，本包只消费图结构信号，不得把图解析缺陷扩散为页面正确性假设；遇到无法解析的依赖按「未知依赖」保守处理并记录，不静默丢弃。

## 4 交付物

1. `src/core/change/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码（类型/错误、清单比较、图传播、页面失效）。
3. 同包黑盒 `*_test.mbt`（`@change.` 限定），覆盖全部公开函数与下述不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/core/change/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，记录实际命令、退出码、用例数与偏差。
6. `task.md` 仅允许在 §7 追加执行记录。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-change-001 --base main` → `[GATE] PASS`。
2. `moon test src/core/change -v` 全部通过；本包用例数 ≥ 30，0 个测试视为失败。
3. `moon check -d` 退出 0；`moon info` 生成 `src/core/change/pkg.generated.mbti` 并与源码同一提交；本包为新增契约，删除行 = 0。
4. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval`。
5. 契约提供物：公开 API 清单（类型、函数、不变量）写入 report.md，且每条不变量至少一个 L0 用例——
   - 新增 / 删除 / 修改按 `path + content_hash` 正确分类；同哈希不同路径不算修改；
   - 输出按 `RepoPath::compare` 稳定排序；同一输入重复调用 `Eq` 相等；
   - 依赖边（含反向）传播到直接与间接页面；依赖环不导致无限递归或重复失效；
   - 一个文件属于多个包时，所有依赖这些包的页面都失效；
   - 当前哈希 ≠ 上次生成哈希 → 人工修改标记；相等 → 未修改；
   - 无变更 → 空失效集合 + `no_change`；不得出现伪失效；
   - 计划/指纹变化可独立触发页面失效。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无「占位 / 待补 / TODO」，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止读取文件系统 / 网络 / 环境变量 / 时钟 / 随机源；禁止用 git diff 或 commit 替代 manifest/fingerprint。
- 禁止调用真实模型 / embedding API；禁止联网。
- 禁止手工编辑 `.mbti`；禁止删除或改义 `core:model@v1`、`core:graph@v1` 既有公开符号。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言。
- 禁止新增公共 Port、全局可变状态或环境开关。

## 7 执行记录（子 Agent 填写）

- 分支：`task/M1-core-change-001`；工作树：`.worktrees/M1-core-change-001`
- 上游契约：`core:model@v1`、`core:graph@v1` 已核对且与 `.mbti` 一致，未修改
- 实现：`src/core/change/`（`moon.pkg`、`error` / `change_set` / `page` / `report` /
  `compute`、37 个同包黑盒 L0 用例、`moon info` 生成的 `.mbti`）
- 验收：`moon check -d` 退出 0；`moon test src/core/change -v` 37/37；`moon test`
  520/520；`moon run scripts/audit_deps.mbtx --root .` 退出 0（7 包 0 违规）；
  `moon run scripts/gate.mbtx --task M1-core-change-001 --base main` 为 `[GATE] PASS`
- 未合并、未更新任务状态、未修改 `INDEX.md` / `moon.mod` / 其他任务文件 / `.trae/**`

