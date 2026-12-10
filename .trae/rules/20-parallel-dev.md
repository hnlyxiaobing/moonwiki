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
- 合并由主控串行执行：executor 先提交并在 worktree 跑 `moon run scripts/gate.mbtx --task {task_id} --base main`（含白名单审计）→ 主控在 worktree 绝对路径亲自复跑同一命令 → merge → 集成分支全量门禁（不带 `--task`）→ 通过才允许下一任务入队。
- 合并前主检出 `git status --porcelain` 必须为空；不为空先查明来源，禁止 `git stash` 绕过。合并后若全量门禁失败，立即 `git reset --hard HEAD@{1}` 并把该任务置 `blocked`。
- 合并簿记：不单独提交"派发"状态；派发证据为任务分支名与 `task.md §7`。合并时用 `git merge --no-ff --no-commit`，把 INDEX 状态更新与 `taskcodec status <id> merged` 并入同一次合并提交。
- 自动化脚本用 MoonBit 编写（`.mbtx`），与项目工具链一致。
- 仓库卫生豁免：主控可直接修改 `.gitattributes`、`.gitignore`、`scripts/**`、`.github/workflows/**` 以修复门禁与噪声根因，改后需在 INDEX 记录；其余 `paths_write` 纪律不变。

## 工作树隔离

- 并行任务必须在独立 worktree 中执行：`moon run scripts/worktree.mbtx add <task-id>`，目录为 `<repo>/.worktrees/<task-id>`，分支 `task/<task-id>`。
- 派发消息必须给出 worktree 绝对路径，并要求所有命令以该路径为 cwd；文件读写一律用绝对路径，禁止在主检出直接改源码。
- cwd 已是 worktree 绝对路径时直接执行 `git`/`moon`；不要再叠加 `git -C .worktrees/<id>` 这类相对路径（W3 实测因此报 `cannot change to`）。
- 每个任务在 worktree 内先跑 `moon run scripts/gate.mbtx --task <task-id> --base main`，再交回主控；主控合并后执行 `remove <task-id> --delete-branch`。
- 禁止在 `.worktrees/**` 内再创建 worktree；`.worktrees/` 已在 `.gitignore`。
- 若无法创建 worktree，任务串行执行并在 report 标 `degraded`；gate 的 `[INFO] isolation:` 行是判定依据。

## 粒度与状态

- 一个任务只写一个包；L 级任务必须拆分；跨包修改一律拆为串行契约任务。
- 状态机：`drafted → dispatched → merged | blocked`（taskcodec 的 `allowed_status` 无 `active`，暂以 `dispatched` 承载派发与执行中）；状态变更由主控统一写入，且必须绑定到分支或合并提交。
