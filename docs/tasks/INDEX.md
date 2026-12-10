# MoonWiki 任务索引

| 项目 | 内容 |
|---|---|
| 当前阶段 | M0 |
| 当前波次 | W0（串行契约） |
| 更新日期 | 2026-12-09 |
| 唯一写者 | 主控 Agent |
| 状态口径 | `drafted` → `active` → `merged`；异常为 `blocked` |

> 经用户裁决，W0 串行顺序调整为 **infra → model → spi**，以解决根 `moon.mod` 不存在导致前序任务无法验收的问题。只有 `M0-infra-audit-000` 获得 `moon.mod` 与仓库工具链文件的显式写入例外。任务状态只有在主控完成对应门禁后才变更。

## W0 任务

| task_id | 标题 | 状态 | 依赖 | 子 Agent |
|---|---|---|---|---|
| M0-infra-audit-000 | 建立 moon.mod、依赖审计与 CI 基线 | merged | 无 | moonbit-platform-dev |
| M0-contract-model-000 | 冻结 core:model@v1 快照与证据值对象 | merged | M0-infra-audit-000 | moonbit-core-dev |
| M0-contract-spi-000 | 冻结 api:spi@v1 公共 DTO、四类 SPI 与离线假实现 | merged | M0-contract-model-000 | moonbit-entry-dev |

## 契约登记

| 契约 | 产出任务 | 冻结状态 | 冻结依据 |
|---|---|---|---|
| infra:toolchain@v1 | M0-infra-audit-000 | 已冻结（merged @ 6910642） | moon.mod、A2 PASS/A3 degraded 证据、依赖审计自测、CI 脚手架 |
| core:model@v1 | M0-contract-model-000 | 已冻结（merged @ 45c05c3） | 工具生成的 .mbti、L0 契约测试（49 项）、最小内存样例 |
| api:spi@v1 | M0-contract-spi-000 | 已冻结（merged @ 6245faa，G3 R1 闭环） | 工具生成的 .mbti、L0 契约测试（spi 60 项）、Recording/Replay 假实现 |

## W0 合并队列

1. `M0-infra-audit-000`
2. `M0-contract-model-000`
3. `M0-contract-spi-000`

每项必须依次通过 G1 自检、G3 交叉评审、白名单审计、主控合并及全项目 `moon check` + `moon test`；前一项未置为 `merged`，不得派发后一项。三项全部 merged 后，主控在集成分支再跑一次全量 `moon check` + `moon test`，由用户决定是否进入 W1。

## W0 收尾加固（2026-12-10，主控）

- `.gitattributes` 行尾归一（`mbt/mbti/mbtx/mod/pkg` = LF）+ `_build/` 忽略：根治 `_build/` 与 `.mbti` 假修改噪声。
- `scripts/gate.mbtx`：G1/G3/CI 单点门禁（fmt --check → check --deny-warn → test → 依赖审计 → 白名单差集 → 可选覆盖率棘轮）；CI 已切换到该脚本。
- `moon check --deny-warn` 通过：118 条 `[0025] test_unqualified_package` 按编译器诊断位置机械限定 `@spi.`。
- 基线：覆盖率 `105 uncovered lines / 12 files`；基准见 `docs/tasks/M0-infra-audit-000/report.md §12`（`RepoPath::compare` 75.72 ns、10k `find_entry` 79.78 µs、10k `Snapshot::make` 3.37 ms）。
- 状态机简化为 `drafted → active → merged | blocked`；合并时 INDEX 更新并入 merge 提交；已合并任务分支全部清理。
- W1 前置条件（A3）已解决：`scripts/worktree.mbtx` 提供 `.worktrees/<task-id>` 独立检出 + `task/<task-id>` 分支；`moon` 不发现点目录内包（实测 `moon tree` 3 包不变），worktree 内门禁与测试可独立运行；gate 打印 `[INFO] isolation: worktree|degraded` 作为证据。派发 W1 时必须以 worktree 绝对路径为 cwd。
