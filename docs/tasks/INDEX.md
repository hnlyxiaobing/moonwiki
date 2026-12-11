# MoonWiki 任务索引

| 项目 | 内容 |
|---|---|
| 当前阶段 | M1 |
| 当前批次 | W4 已完成（5 任务全 merged；出口覆盖率阈值 1050，用户裁决；实测 1010 uncovered / 97 files，test 956）；暂停，待 W5 派发 |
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
| api:spi@v1 | M0-contract-spi-000 | 已被 api:spi@v2 取代（原 merged @ 6245faa） | 工具生成的 .mbti、L0 契约测试（spi 60 项）、Recording/Replay 假实现 |
| api:spi@v2 | M1-contract-spi-002 | 已冻结（merged @ 6c977ec） | 5 个 SPI trait 改为 pub(open)、既有 60 项 + 跨包 impl 守卫 5 项、Recording/Replay 假实现 |
| core:inventory@v1 | M1-core-inventory-001 | 已冻结（merged @ fe073e1） | 工具生成的 .mbti、L0 契约测试 67 项、确定性过滤/路径安全策略 |
| core:graph@v1 | M1-core-graph-001 | 已冻结（merged @ 2cfb512） | 工具生成的 .mbti、L0 契约测试 78 项、包识别/依赖边/入口/置信度 |
| core:retrieval@v1 | M1-core-retrieval-002 | 已冻结（merged @ 97630b8） | 工具生成的 .mbti、L0 契约测试 111 项、chunk/分词/BM25/RRF |
| core:document@v1 | M1-core-document-002 | 已冻结（merged @ 860f6e0，G3 R1 major 闭环） | 工具生成的 .mbti、L0 契约测试 118 项、引用/链接/frontmatter/Mermaid 校验 |
| core:change@v1 | M1-core-change-001 | 已冻结（merged @ 2ec531a） | 工具生成的 .mbti、L0 契约测试 37 项、清单比较/影响传播/人工修改判定 |
| core:context@v1 | M1-core-context-001 | 已冻结（merged @ 3299f6f） | 工具生成的 .mbti、L0 契约测试 33 项、证据表/context 打包/版本化 prompt |
| core:plan@v1 | M1-core-plan-001 | 已冻结（merged @ f1be760） | 工具生成的 .mbti、L0 契约测试 33 项、scope + pages + 预算 + 单调收缩 |
| app:runner@v1 | M1-app-runner-001 | 已冻结（merged @ 2e0e51e） | 工具生成的 .mbti、L0 契约测试 58 项、BudgetLedger/DAG/Scheduler/PublishTransaction |
| platform:local@v1 | M1-platform-local-001 | 已冻结（merged @ 398389f） | 工具生成的 .mbti、L0 契约测试 83 项、路径安全/原子写/锁/journal/进程/HTTP 配置 |
| platform:git@v1 | M1-platform-git-001 | 已冻结（merged @ 40cd609） | 工具生成的 .mbti、L0 契约测试 64 项、本地/bare 快照、plumbing、diff/churn、子进程环境净化 |
| core:reporting@v1 | M1-core-reporting-001 | 已冻结（merged @ f4852b2） | 工具生成的 .mbti、L0 契约测试 82 项、report.json 契约/覆盖率汇总/确定性序列化/manifest |
| app:usecases@v1 | M1-app-usecases-001 | 已冻结（merged @ 92e9d38，W4 批1） | 工具生成的 .mbti、L0 测试 17 项、7 用例门面编排 + 公共 DTO/错误；仅依赖 core + runner + 注入 spi，不 import 具体 provider |
| api:session@v1 | M1-entry-api-session-001 | 已冻结（merged @ c55b484，W4 批2；已被 v2 取代，见 M1-icr-api-session-v2-001） | 工具生成的 .mbti、L0 测试 9 项、Session 生命周期 + 同步门面 + 默认组装根；显式持有 provider 无全局单例，close 幂等，取消传播；仅依赖 usecases + spi + platform，不 import cli/eval |
| api:session@v2 | M1-icr-api-session-v2-001 | 已冻结（merged @ 422b323，W4 ICR） | v1 全部内容 + `pub type` 重导出 11 个 DTO/UseCaseError + `Session::rebuild_index` 门面；下游可经 `@session.*` 合规消费，无需 import app；纯 additive，v1 调用方零破坏 |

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

## W1 任务（M1 并行批次，已完成）

状态口径：`drafted → active → merged | blocked`。全部任务仅消费已冻结的 `core:model@v1`，不修改该契约。

### 批次 1（4 并行，路径两两不相交）

| task_id | 标题 | 包 | size | 状态 | 依赖 | requires | provides | 子 Agent |
|---|---|---|---|---|---|---|---|---|
| M1-core-inventory-001 | 确定性文件清单、过滤与路径安全策略 | src/core/inventory | M | merged | 无 | core:model@v1 | core:inventory@v1 | moonbit-core-dev |
| M1-core-graph-001 | 包识别、依赖边、入口与置信度 | src/core/graph | M | merged | 无 | core:model@v1 | core:graph@v1 | moonbit-core-dev |
| M1-core-retrieval-001 | chunk 切分与确定性分词 | src/core/retrieval | M | merged | 无 | core:model@v1 | none（子集） | moonbit-core-dev |
| M1-core-document-001 | PageIR 严格解析、Markdown 渲染与 frontmatter 生成 | src/core/document | M | merged | 无 | core:model@v1 | none（子集） | moonbit-core-dev |

### 批次 2（2 并行，已合并）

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

## W1 批次报告（2026-12-10）

### DoD 核对

- [x] 全部 W1 任务 merged（6/6）
- [x] main 上 `moon run scripts/gate.mbtx --coverage-max 321` → `[GATE] PASS`
- [x] 新契约已登记：`core:inventory@v1 @ fe073e1`、`core:graph@v1 @ 2cfb512`、`core:retrieval@v1 @ 97630b8`、`core:document@v1 @ 860f6e0`
- [x] 所有 worktree 已 remove，`task/M1-*` 分支已删
- [x] INDEX 状态、依赖、子 Agent 与事实一致
- [x] 未实测项单列（见下）

### 逐任务交付

| task_id | 交付 | 新增公共 API（摘要） | .mbti | 测试 | G1/G3/G2 |
|---|---|---|---|---|---|
| inventory-001 | 过滤/清单/路径安全 | `InventoryPolicy`、`RawFileEntry`、`build_manifest`、`ManifestResult` | 新增，同提交，删除 0 | 67 | PASS / PASS / PASS |
| graph-001 | 包识别/依赖边/入口/置信度 | `PackageGraph`、`analyze`、`PackageNode`、`DependencyEdge` | 新增，同提交，删除 0 | 78 | PASS / PASS / PASS |
| retrieval-001 | chunk/分词 | `Chunk`、`chunk_file`、`tokenize` | 新增，同提交，删除 0 | 61 | PASS / PASS / PASS |
| retrieval-002 | BM25/RRF | `Bm25Index`、`build_index`、`search`、`fuse` | additive，删除 0 | 111（包） | PASS / PASS / PASS |
| document-001 | PageIR/渲染/frontmatter | `PageIr`、严格 JSON 解析、`render_frontmatter` | 新增，同提交，删除 0 | 56（2 轮闭环） | PASS / PASS(2 轮) / PASS |
| document-002 | 引用/链接/frontmatter/Mermaid 校验 | `ValidationReport`、`LinkResolver`、四类校验 | additive，删除 0 | 118（包） | PASS / PASS(2 轮) / PASS |

合并提交：inventory `978be81`、graph `c0426c6`、retrieval-001 `2e097ad`、document-001 `a3ee86c`、retrieval-002 `626abe0`、document-002 `37a6b28`。

### 门禁与覆盖率证据

- 全项目测试：433 passed / 0 failed（document-002 复审时在 worktree 复跑；main 出口门禁 `[PASS] test`）。
- W1 出口门禁：`moon run scripts/gate.mbtx --coverage-max 321` → `[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`、`[PASS] dependency audit`、`[SKIP] whitelist (no --task)`、`[PASS] coverage (321 uncovered lines, baseline 321)`、`[GATE] PASS`。
- 覆盖率基线由 105 调整为 **321**（用户裁决）；新增包约 220 行未覆盖，集中于 JSON/清单方言/校验的错误与防御分支，逐文件统计见本轮记录；未删测试、未写空测试。

### 未实测 / unverified

- A1「3–4 并行安全」仍为 unverified；本批次实测中，批次 1 四并行、批次 2 两并行均完成，但仅为本次本机证据，不构成并发上限保证。
- L2 真实 provider、真实网络、企业代理/CA、CI 远端未执行（并行期仅 L0/L1 离线）。
- 跨平台（三平台构建/路径/锁/rename）未实测；覆盖率数值来自当前 Windows 工具链（moon 0.1.20261207）。
- 覆盖率阈值 321 为本次实测值，其他机器可能因工具链差异而不同。

### 剩余风险（后续加固）

- `inventory`：`glob` 递归回溯最坏指数级、无 pattern/路径长度上限与取消注入。
- `graph`：依赖/入口解析 4 项 major（父包误取子包入口、Cargo `{version,path}`、`[workspace.dependencies]` 伪边、`[dependencies.b]` 点号表）。
- 上述须在 W2 依赖 `core:inventory@v1` / `core:graph@v1` 前以加固任务修复并补 L0；其余 minor 见各任务 review.md。

## W2 任务（M1 并行批次 2）

状态口径：`drafted → dispatched → merged | blocked`。taskcodec 当前仅接受 `dispatched`，尚不接受 `active`，本批次以 `dispatched` 承载执行中状态；该偏差在批次报告中声明。

| task_id | 标题 | 包 | size | 状态 | 依赖 | requires | provides | 子 Agent |
|---|---|---|---|---|---|---|---|---|
| M1-core-change-001 | 实现清单比较、影响传播与人工修改判定 | src/core/change | M | merged | 无 | core:model@v1, core:graph@v1 | core:change@v1 | moonbit-core-dev |
| M1-core-reporting-001 | 实现 report.json 契约、覆盖率汇总与确定性序列化 | src/core/reporting | M | merged | 无 | core:model@v1 | core:reporting@v1 | moonbit-core-dev |
| M1-platform-git-001 | 实现 GitAccess 本地/bare 快照、plumbing 与 diff/churn | src/platform/git | L | merged | 无 | api:spi@v2, core:model@v1 | platform:git@v1 | moonbit-platform-dev |
| M1-platform-local-001 | 实现本地 FS 原子写、路径安全、进程/锁/journal 与 HTTP-TLS 配置 | src/platform/local | L | merged | 无 | none | platform:local@v1 | moonbit-platform-dev |
| M1-contract-spi-002 | 开放 api:spi 五类 trait 以支持跨包适配器 | src/api/spi | S | merged | 无 | core:model@v1 | api:spi@v2 | moonbit-entry-dev |

### W2 契约修订（ICR）

- 缺陷：`api:spi@v1` 的 5 个 SPI trait 声明为只读 `pub trait`，跨包 `impl` 报 `[4145] Cannot implement trait ... because it is readonly`；仓库外最小复现确认 `pub(open) trait` 可解。
- 经用户授权创建 `M1-contract-spi-002`（provides `api:spi@v2`），已 merged；`M1-platform-git-001` 的 requires 已升至 `api:spi@v2`，补 5 个转发 `impl` 后再走 G1/G3/G2。
- 影响面：`platform/git` 及后续所有 model/embedding provider 适配器。

### W2 已知风险（合并后跟踪）

- `core:change@v1`：整包被删除时，仅通过 `depends_on_packages` 声明该包的页面不会进入 affected（G3 major，见该任务 review.md）；需补保守分支与 L0。
- `platform:local@v1`：进程输出落盘不保护磁盘、无 timeout/kill；OS 跨进程锁仅有同进程双 handle 互斥证据；两者标 `unverified`，留 L2。
- `core:reporting@v1`：裸 token 作 username、百分号编码 userinfo、`;` 分隔或百分号编码 query 键仍可能绕过凭据检测（G3 第 2 轮 minor）；需在后续硬化。
- `platform:git@v1`：`read`/`compare`/`churn` 不响应取消（冻结 SPI 缺口，需 ICR 扩展 token）；POSIX stub、真实系统 git 全路径、远程 clone/fetch/鉴权标 `unverified`，留 L2。
- 状态口径：`active` 尚未被 taskcodec 接受，本批次以 `dispatched` 承载执行中状态；建议后续以独立脚本任务修正 codec。

### W2 出口门禁

- `moon run scripts/gate.mbtx --coverage-max 500` → `[GATE] PASS`；`moon test` 754/754；`moon coverage analyze` 486 uncovered lines（阈值 500，用户裁决）。

## 任务治理硬化（P0/P1，2026-12-10，用户批准）

### Task-as-Code（P1）

- 机械字段唯一来源：`docs/tasks/<task-id>/task.yaml`（`task_id/title/phase/zone/package/subagent/size/status/paths_write/paths_read/depends_on/requires/provides/acceptance`）。散文仍在 `task.md`；两者冲突时以 `task.yaml` 为准并重新生成校对。
- 单点实现：`scripts/taskcodec.mbtx`，子命令 `validate / render / prompt / index / preflight / queue / selftest`。
- 试点：W1 六任务已转换 task.yaml；`validate` PASS（6 文件）、`queue` 给出依赖序、`selftest` 全部检查 PASS。
- 派发前固定顺序：task.yaml 与 task.md 提交到 main → `moon run scripts/taskcodec.mbtx preflight <task-id>` 全 PASS → `moon run scripts/worktree.mbtx add <task-id>`。preflight 检查 task.yaml 合法、task.md 已提交且在 base 上存在、无未提交改动、分支/工作树目录空闲、`requires` 已在 INDEX 登记冻结。
- 合并队列由 `taskcodec queue` 机械给出；白名单仍由 gate 单点审计。
- 状态同步用 `moon run scripts/taskcodec.mbtx status <task-id> <status>`，只改 task.yaml 与 task.md 的 `status:` 行；INDEX 仍由主控在合并提交中更新。

### gate.mbtx（P0）

- 白名单 diff 基改为 `git merge-base <base> HEAD`：任务分支不再因 main 前进而混入他人提交（W1 中 4 个 G3 被迫等齐的根因）。
- `docs/tasks/<task-id>/review.md` 隐式允许：评审者产物不属于执行者白名单，不再需要外挂主检出。
- 新增 `--json`：保留原逐行输出，另追加一行机读汇总，CI 可解析。

### 契约粒度裁决（W2+ 生效，W1 不回改）

- 一个 domain 包 = 一个 `core:{domain}@v1`；`retrieval`/`document` 不拆子包，不再使用 `provides: none` 两段式。
- 规模 L 的任务在同一分支以里程碑提交（M1/M2）完成：一个 `task_id`、一个 `provides`、一次终审。`task.yaml` 用 `milestones` 列出 ≥2 个里程碑，`taskcodec validate` 强制校验。
- 仅当某子集出现 ≥2 个独立下游消费者或独立发布节奏时，才升级为子包，并由父包 additive re-export。
- 依据：W1 实测两段式拆分带来额外契约簿记与 001/002 合并等待，而两个子集并未被独立消费。

### 实测证据（本机，moon 0.1.20261207）

- `moon run scripts/taskcodec.mbtx selftest` → ALL PASS。
- `moon run scripts/taskcodec.mbtx validate` → `[PASS] validate (6 task.yaml files)`。
- `moon run scripts/taskcodec.mbtx preflight M1-core-retrieval-002` → 8/8 PASS（含 requires 冻结校验）。
- `moon run scripts/taskcodec.mbtx queue` → 6 项依赖序输出。
- `moon run scripts/gate.mbtx` → `[GATE] PASS`（fmt/check/test/依赖审计）。
- `moon run scripts/gate.mbtx --json` → `{"tool":"gate","gate":"PASS",...}`。

### 门禁假阳性修复（W4 前，2026-12-10）

- W3 实测缺陷：在主检出运行 `gate.mbtx --task <id>` 时 `merge-base(main, HEAD) = HEAD`，白名单 diff 为空，仍输出 `[PASS] ... 0 changed files` 与 `[GATE] PASS`——假阳性；同分支在 worktree 内实跑立刻暴露 fmt 失败。
- 修复：`--task` 下 `changed == 0` 判 FAIL；工作树不干净判 FAIL（新增 `clean tree` 步骤）；`run_step` 同时捕获 stderr，成功时不再回灌 moon 日志（仅失败时打印尾部）。
- 派发模板（`taskcodec prompt --kind dispatch`）新增交付封包条款：里程碑即提交、交付前 `git status --porcelain` 为空、提交前 `moon fmt`、gate 末行 `[GATE] PASS` 才交回，并把 `[GATE] PASS` 与 `test total=` 写入 report.md。
- 同步更新 `.trae/rules/00-moonwiki-redlines.md`、`20-parallel-dev.md` 与四个开发 agent 定义；评审者新增空分支/脏树入口核对。
- 验证：`taskcodec selftest` ALL PASS；主检出代跑 `--task` 由 PASS 变为 FAIL；脏树 `--task` 为 FAIL；全仓 gate PASS。

## W3 任务（M1 并行批次 3）

状态口径：`drafted → dispatched → merged | blocked`。本批次同样以 `dispatched` 承载执行中状态（taskcodec 仍不接受 `active`）。

| task_id | 标题 | 包 | size | 状态 | 依赖 | requires | provides | 子 Agent |
|---|---|---|---|---|---|---|---|---|
| M1-core-plan-001 | 实现统一单调规划器（scope + pages + token 预算） | src/core/plan | M | merged | 无 | core:model@v1, core:inventory@v1, core:graph@v1 | core:plan@v1 | moonbit-core-dev |
| M1-core-context-001 | 实现证据表、上下文打包与版本化 prompt | src/core/context | M | merged | 无 | core:model@v1, core:retrieval@v1, core:document@v1, core:reporting@v1 | core:context@v1 | moonbit-core-dev |
| M1-app-runner-001 | 实现 DAG 调度、预算账本、取消传播与发布事务骨架 | src/app/runner | M | merged | M1-core-plan-001, M1-core-context-001 | core:model@v1, core:change@v1, core:reporting@v1, core:plan@v1, core:context@v1, api:spi@v2 | app:runner@v1 | moonbit-app-dev |

### W3 调度形态

- 真实并行度为 2：plan 与 context 的 `paths_write` 两两不相交，可并行；runner 的 `requires` 含 `core:plan@v1` / `core:context@v1`，preflight 强制要求两者已在 INDEX 登记冻结，故 runner 必须在二者合并后串行派发。
- 这是并行计划的真实形态（并行度 = requires 契约已就绪的子任务数），非纪律偏差。

### W3 出口门禁

- `moon run scripts/gate.mbtx --coverage-max 600` → `[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`（878/878）、`[PASS] dependency audit`（12 packages / 0 violations）、`[SKIP] whitelist (no --task)`、`[PASS] coverage (597 uncovered lines, baseline 600)`、`[GATE] PASS`。
- 覆盖率阈值由 W2 的 500 上调至 **600**（用户裁决）；实测 597 uncovered / 72 files，增量为 W3 新增三包（plan/context/runner，约 85 源文件）的错误与防御分支；未删测试、未写空测试。
- 三任务合并提交：plan `f1be760`、context `3299f6f`、runner `2e0e51e`；合并后 main 全量 gate PASS，runner worktree 与 `task/M1-app-runner-001` 分支已清理。

### W3 交付摘要

| task_id | 交付 | 主要公共 API | .mbti | 测试 | G1/G3/G2 |
|---|---|---|---|---|---|
| core-plan-001 | scope + pages + token 预算 + 单调收缩 | `PlanInput`、`Plan`、`plan`、预算与收缩策略 | 新增，同提交，删除 0 | 33 | PASS / PASS / PASS |
| core-context-001 | 证据表、context 打包、版本化 prompt | `EvidenceTable`、`ContextBundle`、`pack_context`、prompt 版本化 | 新增，同提交，删除 0 | 33 | PASS / PASS / PASS |
| app-runner-001 | DAG、预算账本、调度器、发布事务 | `BudgetCaps`、`BudgetLedger`、`DAG`、`Scheduler`、`PublishTransaction`、`RunnerError` | 新增，同提交，删除 0 | 58 | PASS / PASS(1 轮) / PASS |

### W3 已知风险（合并后跟踪，均不阻塞）

- `app:runner@v1`：G3 记录 6 项 minor——`NodeId::make` catch-all 错误静默兜底、`NodeId::make_unchecked` 对外暴露、`DAGNode.is_cancelled` 语义双重、`SchedulerEventFeed::emit` 返回 Unit（关键事件 sink 失败不可观测）、`BudgetLedger` 经 Array 引用共享未注释、report.md 偏差声明不准确。详见 `docs/tasks/M1-app-runner-001/review.md`。
- `core:plan@v1` / `core:context@v1` 的剩余 minor 见各任务 review.md。
- 执行者漏跑 `moon fmt`，由主控补提 `fix(app/runner): moon fmt`（`4e6f069`）后 gate 转绿；执行者声称“gate/audit_deps 未执行”已由主控亲测推翻（两项均 PASS）。该偏差按“子 agent 报告不可信、主控必复核”处理，已在本批次沉淀。

### W3 未实测 / unverified

- 真实 model / embedding provider 连、真实网络、企业代理与 CA 链未执行（W3 仅 L0 离线）。
- 跨平台（三平台构建、路径/锁/rename 语义）未实测；覆盖率数值来自当前 Windows 工具链。
- runner 发布事务三阶段的真实进程崩溃恢复未实测；`reserve → settle` 的并发争用在单进程夹具下验证，跨进程未验证。
- 远程 git（clone/fetch/鉴权）、子进程全环境净化仍为 `unverified`（承自 W2）。

## W4 任务（M1 入口组装批次）

状态口径：`drafted → dispatched → merged | blocked`。本批次真实并行度 1→1→2：usecases（app 层）→ session（api 组装根，依赖 usecases）→ {cli, eval} 并行（均依赖 session），对应架构 §4.1 编译器可见依赖序。cli 核对契约时发现 api:session@v1 不可合规消费（DTO 未重导出 + 缺 rebuild_index 门面），按 ICR 流程新增 M1-icr-api-session-v2-001 升 v2 后重派 cli。taskcodec `queue` 已证明：usecases → session → icr(session v2) → cli → eval。

| task_id | 标题 | 包 | size | 状态 | 依赖 | requires | provides | 子 Agent |
|---|---|---|---|---|---|---|---|---|
| M1-app-usecases-001 | 应用用例编排门面（generate/update/validate/search/index/config/doctor） | src/app/usecases | L | merged | 无 | core:*@v1, app:runner@v1, api:spi@v2 | app:usecases@v1 | moonbit-app-dev |
| M1-entry-api-session-001 | Session 运行时与默认组装根 | src/api/session | L | merged | M1-app-usecases-001 | app:usecases@v1, api:spi@v2, platform:local@v1, platform:git@v1 | api:session@v1 | moonbit-entry-dev |
| M1-icr-api-session-v2-001 | ICR：api/session 重导出 usecases DTO 并补 rebuild_index 门面（升 api:session@v2） | src/api/session | M | merged | M1-entry-api-session-001 | app:usecases@v1, api:spi@v2, platform:local@v1, platform:git@v1 | api:session@v2 | moonbit-entry-dev |
| M1-entry-cli-001 | CLI 命令分发、参数解析与退出码映射 | src/cli | L | merged | M1-entry-api-session-001, M1-icr-api-session-v2-001 | api:session@v2 | none | moonbit-entry-dev |
| M1-eval-001 | 离线评测二进制（Recording/Replay 驱动 Session） | src/eval | M | merged | M1-entry-api-session-001 | api:session@v1 | none | moonbit-entry-dev |

### W4 已知风险（合并后跟踪，均不阻塞）

- `app:usecases@v1` G3 记录 2 项 major：(1) `generate.mbt` 全失败时缺 `success_count==0` 守卫，空集被 publish 拒绝导致提前 return、丢失 partial 报告且无 L0；(2) ICR 绕行向 PublishTransaction 注入结构上空闲账本绕过预算守卫，待 `app:runner@v1` `is_idle` 修复后移除双账本与手工 `pending_count()` 守卫。1 项 minor 见该任务 review.md。
- `[ICR] app:runner@v1` `BudgetLedger::is_idle()` 契约过严：实现要求 `committed_tokens==0 && committed_cost_cents==0`，而文档描述为无 pending 预留；导致结算了真实模型花费的运行 publish 失败。usecases 区内绕行未改 runner；待后续 runner 修复任务裁决（仅检查 `pending_count()==0`）。本批次不连真实模型，L0 不受影响。
- `M1-eval-001` G3 记录 1 项 major（本批次豁免）：`src/eval` 直 `import app/usecases`，根因是 `Session` 公共签名引用 `@usecases.*` DTO 而 session 未重导出；`audit_deps` Eval 分支返回 None 故门禁合规。该分层债务的解锁条件 `M1-icr-api-session-v2-001` 已 merged @ 422b323（升 v2 重导出 DTO），v2 打通后 eval/cli 现均可改为仅 import `@session`，但该清理不属 W4 范围，留作后续小任务跟踪。4 项 minor 见该任务 review.md；其中 report.md 原声称"两次请求共享同一指纹、指纹不含消息体"与二进制实测不符（实测 `key0_eq_key1=False`、指纹含 system/user），已在 G2 合并时据实更正，断言与实现未动。

### W4 出口门禁

- `moon run scripts/gate.mbtx --coverage-max 1050` → `[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`（956/956）、`[PASS] dependency audit`、`[SKIP] whitelist (no --task)`、`[PASS] coverage (1010 uncovered lines, baseline 1050)`、`[GATE] PASS`。
- 覆盖率阈值由 W3 的 600 上调至 **1050**（用户裁决）；实测 1010 uncovered / 97 files，增量为 W4 新增 5 包（app/usecases、api/session、api/session v2 ICR、eval、cli）的错误与防御分支；未删测试、未写空测试。
- 五任务合并提交：usecases `92e9d38`、session `c55b484`、eval `8f1aaa9`、ICR(session v2) `422b323`、cli `30f427e`；每次合并后 main 全量 gate 即时复跑 PASS；所有 worktree 与 `task/*` 分支已清理，main 干净（仅主检出）。
- 流程偏差：cli 初派核对契约时发现 `api:session@v1` 不可合规消费（DTO 未重导出 + 缺 `rebuild_index` 门面），按 ICR 流程新增 `M1-icr-api-session-v2-001` 升 v2 后重派 cli；期间 origin 前进 3 提交（模块重命名 `moonwiki/moonwiki`→`hnlyxiaobing/moonwiki` 等），session 分支经合 main + 同步前缀修复（`0494b61`）后并入。均已沉淀，不影响交付。

### W4 交付摘要

| task_id | 交付 | 主要公共 API | .mbti | 包内测试 | G1/G3/G2 |
|---|---|---|---|---|---|
| M1-app-usecases-001 | 7 用例门面编排（generate/update/validate/search/index/config/doctor）+ 公共 DTO/错误 | DTO（`GenerateOptions` 等）、`UseCaseError`、7 个用例函数 | 工具生成，同提交，删除 0 | 17 | PASS / PASS(2 major,1 minor) / PASS |
| M1-entry-api-session-001 | Session 运行时、同步门面、默认组装根 | `Session` 生命周期 + generate/update/validate/search 门面 | 工具生成，同提交，删除 0 | 9 | PASS / PASS(0 blocker,4 minor) / PASS |
| M1-icr-api-session-v2-001 | ICR：`pub type` 重导出 11 个 DTO/UseCaseError + `Session::rebuild_index` 门面（升 api:session@v2） | 11 个 `pub type` 重导出 + `rebuild_index`（纯 additive，v1 零破坏） | 工具生成，+23/删除 0 | 14 | PASS / PASS(0 问题) / PASS |
| M1-entry-cli-001 | 命令分发、参数解析、退出码映射（仅 cli）、`--json` NDJSON 事件流 | 无 provides（可执行包 `pkgtype executable`）；DTO 经 `@session.*` 消费，不 import app | 工具生成，同提交，删除 0 | 40 | PASS / PASS(3 minor) / PASS |
| M1-eval-001 | 离线评测二进制（Recording/Replay 驱动 Session） | 无 provides（可执行包）；run/record/replay 三模式 | 工具生成，同提交，删除 0 | 7 | PASS / PASS(1 major 豁免,4 minor) / PASS |

> 全模块测试总数 956（W4 开局 878，净增 78）。`api:session@v1` 已被 `@v2` 取代但保留冻结行供追溯；cli/eval provides 为 none，不进契约表。每个任务的 G1 均由主控在 worktree 绝对路径亲自复跑（`isolation: worktree`），G3 均由非作者的新 moonbit-reviewer 执行。

### W4 未实测 / unverified

- 真实 model / embedding provider 连接、真实网络、企业代理与 CA 链未执行（W4 仅 L0 离线；provider 适配归 M2，本批次不派发、不声称覆盖）。
- 跨平台（三平台构建、路径/锁/rename 语义）未实测；覆盖率数值来自当前 Windows 工具链。
- 崩溃恢复（runner 发布事务三阶段真实进程崩溃）、`reserve → settle` 跨进程争用未实测（承自 W3）。
- 远程 git（clone/fetch/鉴权）、子进程全环境净化仍为 `unverified`（承自 W2）。
- cli 二进制的真实端到端（连真实模型生成 wiki）未实测；本次仅离线 fake provider 验证退出码、NDJSON 形态与凭据红线。
- eval 的 rubric judge / 断言支持度归 L3/M4，未实现（非偏差）；eval 直 import app/usecases 的分层债务清理（改用 `@session.*`）已由 v2 解锁但不属 W4 范围，留后续小任务。


