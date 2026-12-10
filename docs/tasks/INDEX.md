# MoonWiki 任务索引

| 项目 | 内容 |
|---|---|
| 当前阶段 | M1 |
| 当前波次 | W1（并行；任务书 drafted，待用户确认后派发） |
| 更新日期 | 2026-12-10 |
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
| core:inventory@v1 | M1-core-inventory-001 | 已冻结（merged @ fe073e1） | 工具生成的 .mbti、L0 契约测试 67 项、确定性过滤/路径安全策略 |
| core:graph@v1 | M1-core-graph-001 | 已冻结（merged @ 2cfb512） | 工具生成的 .mbti、L0 契约测试 78 项、包识别/依赖边/入口/置信度 |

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

## W1 任务（M1 并行批次，drafted）

状态口径：`drafted → active → merged | blocked`。全部任务仅消费已冻结的 `core:model@v1`，不修改该契约。

### 批次 1（4 并行，路径两两不相交）

| task_id | 标题 | 包 | size | 状态 | 依赖 | requires | provides | 子 Agent |
|---|---|---|---|---|---|---|---|---|
| M1-core-inventory-001 | 确定性文件清单、过滤与路径安全策略 | src/core/inventory | M | merged | 无 | core:model@v1 | core:inventory@v1 | moonbit-core-dev |
| M1-core-graph-001 | 包识别、依赖边、入口与置信度 | src/core/graph | M | merged | 无 | core:model@v1 | core:graph@v1 | moonbit-core-dev |
| M1-core-retrieval-001 | chunk 切分与确定性分词 | src/core/retrieval | M | drafted | 无 | core:model@v1 | none（子集） | moonbit-core-dev |
| M1-core-document-001 | PageIR 严格解析、Markdown 渲染与 frontmatter 生成 | src/core/document | M | drafted | 无 | core:model@v1 | none（子集） | moonbit-core-dev |

### 批次 2（2 并行，待批次 1 全部 merged 后派发）

| task_id | 标题 | 包 | size | 状态 | 依赖 | requires | provides | 子 Agent |
|---|---|---|---|---|---|---|---|---|
| M1-core-retrieval-002 | BM25 索引与 RRF 融合 | src/core/retrieval | M | drafted | M1-core-retrieval-001 | core:model@v1 | core:retrieval@v1 | moonbit-core-dev |
| M1-core-document-002 | 引用/链接/frontmatter/Mermaid 四类校验 | src/core/document | M | drafted | M1-core-document-001 | core:model@v1 | core:document@v1 | moonbit-core-dev |

### W1 拆分与契约冻结说明

- `retrieval`（chunk+分词+BM25+RRF）与 `document`（PageIR+渲染+四类校验）评估超出单任务 M，按 parallel-development-plan §2.4 各拆为两段串行子任务；批次 1 四任务并行的 `paths_write` 两两不相交。
- 每包的两段串行子任务共同构成一个包契约，仅由**第二段**声明 `provides: core:{pkg}@v1`；第一段声明 `provides: none`，避免同一包出现两个契约提供者。`core:retrieval@v1`、`core:document@v1` 在对应第二段合并后登记契约并冻结。
- 冻结后只允许 additive；第二段 `.mbti` 相对第一段基线删除行必须为 0。

