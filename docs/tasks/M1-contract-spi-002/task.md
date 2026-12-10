---
task_id: M1-contract-spi-002
title: 开放 api:spi 五类 trait 以支持跨包适配器（api:spi@v2）
phase: M1
zone: entry
package: src/api/spi
subagent: moonbit-entry-dev
size: S
status: dispatched
paths_write:
  - src/api/spi/**
  - docs/tasks/M1-contract-spi-002/task.md
  - docs/tasks/M1-contract-spi-002/checklist.md
  - docs/tasks/M1-contract-spi-002/report.md
paths_read:
  - src/core/model/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M0-contract-spi-000/report.md
depends_on: []
requires: core:model@v1
provides: api:spi@v2
---

## 1 目标与背景

`api:spi@v1` 的 5 个 SPI trait（`GitAccess`、`ModelProvider`、`EmbeddingProvider`、`ProgressSink`、`CancellationToken`）声明为 `pub trait`。MoonBit 中该形式为只读，跨包 `impl` 报 `[4145] Cannot implement trait ... because it is readonly`；已在仓库外最小复现，改为 `pub(open) trait` 后 `moon check` 0 error。因此 `src/platform/git` 无法实现 `GitAccess`，未来 model/embedding 适配器同样被阻塞。

本任务是 ICR（并行计划 §3.4）的契约修订任务：仅把 5 个 trait 改为 `pub(open) trait`，签名与语义不变，契约升级为 `api:spi@v2`。

## 2 职责边界

- 做：
  1. 将 `src/api/spi/git.mbt`、`model.mbt`、`embedding.mbt`、`run_control.mbt` 中 5 处 `pub trait` 改为 `pub(open) trait`；不新增、删除或改义任何方法。
  2. 重新生成 `src/api/spi/pkg.generated.mbti`，确认 5 个 trait 显示为 `pub(open) trait`。
  3. 保持既有 60 项 L0 与 Recording/Replay 假实现不变；不得削弱断言。
  4. 在 trait 文档注释中说明「可被下游 platform 适配器实现」，不改变方法语义。
  5. 在 report.md 记录 ICR 依据、受影响任务集与回滚方式。

- 不做：
  - 不修改方法签名、语义、DTO、错误类型或假实现。
  - 不新增公共 Port、方法或 trait。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
  - 不实现任何 provider 或平台适配器。

## 3 输入与依赖

- 上游契约 `core:model@v1`（`api/spi` 既有依赖），以 `.mbti` 为准。
- 缺陷证据：编译器错误 `[4145]`；最小复现（`pub trait` 跨包 impl 失败，`pub(open) trait` 通过）。
- 受影响任务：`M1-platform-git-001`（requires 从 `api:spi@v1` 升至 `api:spi@v2`）；后续 `platform/model_*`、`platform/embedding` 适配器。
- 权威规则：并行计划 §3.4（ICR）、架构 §5.4（SPI 与 provider 适配器不自行重试）、架构 §13-12（契约版本与追踪记录）。

## 4 交付物

1. 4 个源码文件中的 5 处 trait 可见性修改。
2. `moon info` 生成并同提交的 `src/api/spi/pkg.generated.mbti`。
3. `checklist.md`、`report.md`（含 ICR 证据与受影响任务）。
4. `task.md` 仅允许在 §7 追加执行记录。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-contract-spi-002 --base main` → `[GATE] PASS`。
2. `moon test src/api/spi -v` 全部通过；既有 60 项不得减少，0 个测试视为失败。
3. `moon check -d` 退出 0；`moon info` 生成 `.mbti` 并与源码同一提交；5 个 trait 均显示为 `pub(open) trait`，删除行 = 0（仅可见性变化）。
4. `moon run scripts/audit_deps.mbtx --root .` 退出 0；`api/spi` 仍只依赖 `core/model` 与标准库。
5. 契约提供物：report.md 记录 `[4145]` 复现命令与 `pub(open)` 后 0 error 的结果；并声明跨包实现的真实验收由 `M1-platform-git-001` 补 impl 完成。
6. `git diff --name-only main..HEAD`（merge-base 口径）与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无「占位 / 待补 / TODO」，偏差已声明。

## 6 禁止事项

- 禁止修改方法签名、语义、DTO、错误类型或假实现。
- 禁止新增公共 Port、方法或 trait；禁止修改其他包、`moon.mod`、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止手工编辑 `.mbti`；禁止删除或削弱任何既有测试断言。
- 禁止联网、调用真实模型 / embedding API。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。

## 7 执行记录（子 Agent 填写）

- 2026-12-10 `moonbit-entry-dev`：按 ICR 将 `GitAccess` / `ModelProvider` / `EmbeddingProvider` / `ProgressSink` / `CancellationToken` 五处 `pub trait` 改为 `pub(open) trait`（4 个文件，方法签名与语义零变更）；`moon info` 重生成 `.mbti`（5 行替换）；新增黑盒 L0 回归 `trait_open_test.mbt`（5 项，跨包 impl 编译并运行通过，[4145] 守卫）。
- 验收实测：`moon test src/api/spi -v` 65/65（既有 60 + 新增 5）、`moon test` 488/488、`moon check -d` 0、`moon run scripts/audit_deps.mbtx --root .` violations=0、`moon run scripts/gate.mbtx --task M1-contract-spi-002 --base main` → `[GATE] PASS`。详见 `report.md`。
- 受影响任务：`M1-platform-git-001` 的 `requires` 需由 `api:spi@v1` 升至 `api:spi@v2`（该文件不在本任务 `paths_write`，未修改，交由主控）。

