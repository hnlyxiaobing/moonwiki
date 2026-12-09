---
alwaysApply: false
globs: docs/tasks/**
---

# 并行开发纪律（docs/tasks/**）

依据 [parallel-development-plan.md](/docs/parallel-development-plan.md)。涉及任务书、派发、评审与合并时遵守。

## 角色与写者

- 任务书 `docs/tasks/{task-id}/task.md` 冻结后，主控只改 frontmatter 状态；执行子 Agent 只写 §7 执行记录、`checklist.md`、`report.md`。
- `docs/tasks/INDEX.md`、`.trae/rules/**`、`.trae/agents/**`、`moon.mod`、`docs/system-architecture.md` 为共享注册表资源，只有唯一写者（主控或指定基础设施任务）；其他任何 Agent 不得修改。
- 评审者（moonbit-reviewer）只写 `docs/tasks/{task-id}/review.md`，且不得是该任务作者。

## 执行纪律

- 子 Agent 只写任务书 `paths_write` 白名单内的路径；触及白名单外路径的改动在合并审计中一律拒绝。
- 执行前核对 `requires` 冻结契约真实存在；不符则置 `blocked` 走 ICR，不得猜测或自行修改契约。
- 验收标准必须是可执行命令或可核对产物；执行后如实填写 report.md（含偏差说明），不留未声明占位。
- 并行任务内禁止调用真实模型 API 或外部网络；开发期只用 L0/L1 离线测试与 Recording/Replay 假实现。
- 合并由主控串行执行：白名单审计 → merge → 全量 `moon check` + `moon test` → 通过才允许下一任务入队。
- 自动化脚本用 MoonBit 编写（`.mbtx`），与项目工具链一致。

## 粒度与状态

- 一个任务只写一个包；L 级任务必须拆分；跨包修改一律拆为串行契约任务。
- 状态机：`drafted → dispatched → in-progress → review → merged | blocked`；状态变更由主控统一写入。
