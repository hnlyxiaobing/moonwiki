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
| core:retrieval@v1 | M1-core-retrieval-002 | 已冻结（merged @ 97630b8） | 工具生成的 .mbti、L0 契约测试 111 项、chunk/分词/BM25/RRF |
| core:document@v1 | M1-core-document-002 | 已冻结（merged @ 860f6e0，G3 R1 major 闭环） | 工具生成的 .mbti、L0 契约测试 118 项、引用/链接/frontmatter/Mermaid 校验 |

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
| M1-core-retrieval-001 | chunk 切分与确定性分词 | src/core/retrieval | M | merged | 无 | core:model@v1 | none（子集） | moonbit-core-dev |
| M1-core-document-001 | PageIR 严格解析、Markdown 渲染与 frontmatter 生成 | src/core/document | M | merged | 无 | core:model@v1 | none（子集） | moonbit-core-dev |

### 批次 2（2 并行，待批次 1 全部 merged 后派发）

| task_id | 标题 | 包 | size | 状态 | 依赖 | requires | provides | 子 Agent |
|---|---|---|---|---|---|---|---|---|
| M1-core-retrieval-002 | BM25 索引与 RRF 融合 | src/core/retrieval | M | merged | M1-core-retrieval-001 | core:model@v1 | core:retrieval@v1 | moonbit-core-dev |
| M1-core-document-002 | 引用/链接/frontmatter/Mermaid 四类校验 | src/core/document | M | merged | M1-core-document-001 | core:model@v1 | core:document@v1 | moonbit-core-dev |

### W1 拆分与契约冻结说明

- `retrieval`（chunk+分词+BM25+RRF）与 `document`（PageIR+渲染+四类校验）评估超出单任务 M，按 parallel-development-plan §2.4 各拆为两段串行子任务；批次 1 四任务并行的 `paths_write` 两两不相交。
- 每包的两段串行子任务共同构成一个包契约，仅由**第二段**声明 `provides: core:{pkg}@v1`；第一段声明 `provides: none`，避免同一包出现两个契约提供者。`core:retrieval@v1`、`core:document@v1` 在对应第二段合并后登记契约并冻结。
- 冻结后只允许 additive；第二段 `.mbti` 相对第一段基线删除行必须为 0。

### W1 剩余风险与后续加固（2026-12-10，用户裁决：先合并）

批次 1 的 G3 结论均为 PASS（document-001 经 2 轮：BLOCKED→修复→PASS）。以下 major/minor 不阻断合并，已列入后续加固任务，须在 W2 依赖相关契约前处理：

| 包 | 级别 | 问题 | 处置 |
|---|---|---|---|
| inventory | major | `glob` 递归回溯最坏指数级，pattern/路径无长度上限、无取消注入（§9.3/§13-11） | W2 前加固：长度上限 + 非回溯匹配或取消注入 |
| inventory | minor | 漏 `pnpm-lock.yaml`；`max_total_bytes` Int32 限制 >2GiB；重复 `compare_code_units`；`is_windows_reserved_name` 不必要导出 | 随加固任务 |
| graph | major | 入口识别父包误取子包/`node_modules`；Cargo `{version,path}` 取错串；`[workspace.dependencies]` 伪边；`[dependencies.b]` 点号表解析错误 | W2 前加固：解析与入口归属 + L0 用例 |
| graph | minor | 单行 JSON 依赖丢边、warning 凭据回显、workspace 自指、Maven `dependencyManagement` 偏高、pyproject 启发式 | 随加固任务 |
| retrieval | minor | chunk `end_line` 未与文本交叉校验；大小写折叠仅 ASCII；heading 不跳过 fenced code | 纳入 `M1-core-retrieval-002` 冻结前 |
| document | minor | block 错误不带路径；`InvalidEvidenceId` 消息不区分空/控制字符；深度 64/65 边界用例缺失；`page_id` 未做路径形态校验 | 纳入 `M1-core-document-002` 冻结前 |

批次 1 仅 inventory/graph 冻结包契约（`core:inventory@v1`、`core:graph@v1`）；retrieval/document 的包契约分别在 002 合并后登记。

批次 2 处置结果：retrieval-001 的 3 项 minor（`end_line` 交叉校验、fenced code、ASCII 折叠口径）已在 retrieval-002 落实；document-001 的 4 项 minor 已在 document-002 落实（heading 块路径受 payload 类型限制仍为已声明偏差）。document-002 第 1 轮 major（裸 `>` 误判 raw HTML）与 userinfo 凭据项已修复，第 2 轮 G3 PASS；剩余 minor 见各任务 review.md。

