# MoonWiki 并行开发实现方案（基于 Trae 多子 Agent 协作）

| 项目 | 内容 |
|---|---|
| 文档版本 | v1.1（v1.0 基础上新增 §5.2.1 主控提示词模板：派发模板与评审模板） |
| 状态 | 方案设计稿，待按 §5.7 假设清单逐项验证后落地 |
| 日期 | 2026-12-09 |
| 上游依据 | [系统架构](system-architecture.md) v2.0 |
| 配套产物 | `.trae/agents/` 五个角色定义；`.trae/rules/` 六条规则草案 |
| 研究范围 | Trae 平台并行能力调研；任务书规范；冲突规避；质量保障；实现方案与可行性 |

> 证据等级标注约定：**[P0]** Trae 官方文档证实；**[设计]** 本方案的设计决策；**[A#]** 待实测假设；**[G#]** 官方未证实的能力缺口。
> 本方案不承诺未实测的效率增益；文中引用的第三方数字均已标注来源等级，不进入设计推导。
> Subagent frontmatter 字段、工具标识符与规则生效方式已于 2026-12-09 按官方文档逐项核实[S2][S6]，不再作为假设项。

---

## 0. 结论摘要（对应 5 项研究任务）

| 任务 | 结论 |
|---|---|
| 1. Trae 并行能力 | **原生支持主控拉起多子 Agent 并分配独立任务**[P0]：内置 Agent/SOLO 可调用自定义智能体与 Subagent（独立上下文），SOLO 任务面板支持同项目多任务并行，工作树提供每任务物理隔离。缺口：并发上限、程序化调度 API、合并队列语义均无官方文档证实 |
| 2. 任务书规范 | 以 `docs/tasks/{task-id}/` 为项目自有载体（task.md + checklist.md + report.md），`.trae/agents/` 定义子 Agent 角色，YAML frontmatter 表达路径白名单与依赖契约，粒度判据强制"一任务一包" |
| 3. 冲突规避 | 三层防护：路径白名单（文件级）→ 工作树（进程级）→ 主控合并队列（集成级）；共享资源单写者注册表；接口变更走 ICR 串行通道 |
| 4. 质量保障 | 四级门禁（自检→交叉评审→合并校验→阶段门禁），复用架构文档 §8.4 L0–L4 测试分层与 §13 十二条评审清单；评审者与作者强制分离 |
| 5. 实现方案与可行性 | 可行，但**编排靠"提示词协议 + 清单校验"，不靠 API 调度**（因为 G2/G3 缺口）；建议并行度上限 3–4 并以 M1 波次实测量化修正。方案对架构红线零违背 |

---

## 1. Trae 平台并行能力调研

### 1.1 能力矩阵

| 能力问题 | 结论 | 证据 |
|---|---|---|
| 主控会话能否拉起多个子 Agent | 能。内置 `Agent`/SOLO Agent 为主控，可调用自定义智能体与 Subagent；Subagent 以 Markdown + YAML frontmatter（`name`/`description`/`model`/`tools`/`disallowedTools`/`mcpServers`）定义，拥有独立上下文窗口，主控可同时保有多个子智能体 | [P0][S1][S2][S3] |
| 能否为不同子 Agent 分配独立开发任务 | 能。两条路径：(a) 主控按 Subagent `description` 语义匹配自动委派；(b) 主控在提示词中显式指名子智能体。任务绑定靠提示词与 Subagent 定义，平台无结构化任务对象 | [P0][S2][S3] |
| 是否真正并行执行 | 是，但**并行/串行由模型按依赖关系自主决策**，不是确定性调度器；SOLO 任务面板支持同项目多独立任务并行 | [P0][S4][S7][S8] |
| 冲突隔离原生手段 | 工作树（Worktree）：每任务独立目录 + 独立分支（基于 `git worktree`），支持 AI 自动合并、手动合并、AI 解决冲突；仅限本地 Code 模式任务 | [P0][S5] |
| 规则约束机制 | 项目规则 `.trae/rules/` + 全局规则；生效方式 `alwaysApply`/`globs`/`description`/`@Rule`；全部规则总大小 ≤32K 字节，目录最多 3 层嵌套 | [P0][S6] |
| 结构化任务文档载体 | SOLO Spec 模式生成 `spec.md`/`tasks.md`/`checklist.md`（`.trae/specs/`），可版本控制 | [P0][S7] |
| 子 Agent 工具权限 | 已核实：`tools` 为逗号分隔白名单（省略=全部工具，`""`=无工具）；`disallowedTools` 优先级更高；可用工具为 `Bash`/`Edit`/`Write`/`Read`/`Glob`/`Grep`/`WebSearch`/`WebFetch`/`Skill`/`TodoWrite`/`LSP`/`mcp__*` | [P0][S2] |
| 子 Agent 并发上限 | 官方文档未给出。第三方称"顶级订阅可运行 20 个并发云端任务"[unverified]，不采信 | [G1] |
| 程序化调度 API（创建任务/查询状态/依赖编排） | 官方文档未证实存在；编排只能通过提示词协议 | [G2] |
| 合并队列 / 文件锁语义 | 官方文档未描述多任务写同一分支时的排队或加锁语义；工作树隔离是唯一官方手段 | [G3] |

### 1.2 能力缺口及其影响

| 缺口 | 对本方案的影响 | 应对 |
|---|---|---|
| [G1] 并发上限不明 | 无法声明安全并行度 | 起步上限 3–4 个并行子任务 [设计]（与产品自身"默认模型并发 4"同量级，仅作起点），M1 实测后修正 [A1] |
| [G2] 无调度 API | "调度逻辑"只能表现为主控提示词协议 + 人工/主控核对清单，不能写成伪代码 API 调用 | §5.2 的调度逻辑以"主控必须执行的核对动作"表述，每一步产物可验证 |
| [G3] 合并语义不明 | 多任务同时改同一分支的行为未定义 | 强制合并队列 [设计]：任何合并必须经主控串行执行并通过合并门禁；不依赖平台隐式合并行为 |

### 1.3 调研结论

Trae 的并行能力是"模型自主决策 + 人工可约束"型，而非"确定性编排引擎"型。因此本方案的设计原则：**把平台不确定的部分（并行度、委派时机）收窄到可控集合，把确定的部分（路径白名单、合并门禁、评审分工）写成可校验的协议产物**。

---

## 2. 开发任务书编写规范

### 2.1 物理载体与目录约定

| 载体 | 路径 | 写者 | 说明 |
|---|---|---|---|
| 子 Agent 角色定义 | `.trae/agents/{role}.md` | 主控 | Trae 原生 Subagent 格式，必须放此才能被识别 [P0][S2] |
| 任务书 | `docs/tasks/{task-id}/task.md` | 冻结后主控只改 frontmatter 状态；子 Agent 只写 §7 执行记录 | 项目自有、可 review、可追溯 |
| 自检清单 | `docs/tasks/{task-id}/checklist.md` | 执行该任务的子 Agent | 执行中逐项勾选 |
| 交付报告 | `docs/tasks/{task-id}/report.md` | 执行该任务的子 Agent | 交付时生成 |
| 评审结论 | `docs/tasks/{task-id}/review.md` | 评审子 Agent | 交叉校验产物 |
| 任务索引 | `docs/tasks/INDEX.md` | **仅主控** | 状态看板，单写者避免索引冲突 |
| 开发规则 | `.trae/rules/*.md` | 主控 | 见 §4.1，遵守 ≤32K 与 ≤3 层嵌套 [P0][S6] |

命名规则：`task_id = {阶段}-{区/包}-{序号}`，如 `M1-core-graph-001`。`INDEX.md` 每行一条：`task_id | 标题 | 状态 | 依赖 | 子 Agent`。

### 2.2 子 Agent 角色定义

| 角色 | 职责 | 关键 frontmatter 约束（已按 [P0][S2] 落地） |
|---|---|---|
| `moonbit-core-dev` | 实现 `src/core/*` 纯领域包 | `disallowedTools: WebSearch, WebFetch`（无联网） |
| `moonbit-app-dev` | 实现 `src/app/usecases`、`src/app/runner` | 同上，限 app 包 |
| `moonbit-platform-dev` | 实现 `src/platform/*` 适配器 | 允许 `Bash`（构建验证）；限 platform 包 |
| `moonbit-entry-dev` | 实现 `src/cli`、`src/api`、`src/eval` | 同上 |
| `moonbit-reviewer` | 交叉评审，不改源码 | `tools: Read, Glob, Grep, Bash, TodoWrite, Write`（无 `Edit`，无法改已有文件）；仅允许创建 `docs/tasks/{task-id}/review.md`，G2 白名单审计兜底 |

主控使用内置 Agent/SOLO，不单独定义 [P0][S1]。所有角色的 `description` 必须包含包路径关键词，保证主控语义委派命中正确角色 [P0][S2]。四个开发角色省略 `model` 字段，继承主控当前选择的模型 [P0][S2]。

### 2.3 任务书模板与字段定义

```markdown
---
task_id: M1-core-graph-001        # 全局唯一，阶段-包-序号
title: 实现包识别与模块图（降级口径）
phase: M1                          # 对应架构文档 §10 阶段
zone: core                         # core | app | platform | entry | contract
package: src/core/graph            # 本任务唯一的包归属
subagent: moonbit-core-dev         # 指派角色
size: M                            # S | M；L 禁止（见 2.4）
status: drafted                    # drafted|dispatched|in-progress|review|merged|blocked
paths_write:                       # 唯一允许写入的路径（文件级隔离依据）
  - src/core/graph/**
paths_read:                        # 允许只读访问
  - src/core/model/**
  - docs/system-architecture.md
depends_on:                        # 前置任务 task_id；空=可立即派发
  - M0-contract-model-000
requires: core:model@v1            # 依赖的已冻结契约（Snapshot、FileEntry）
provides: core:graph@v1            # 本任务冻结交付的契约（ModuleGraph、置信度）
---

## 1 目标与背景
（为何做、对应架构文档哪一节，如 §4.2 graph 包职责）

## 2 职责边界
- 做：（明确清单）
- 不做：（显式排除项，防越界，如"不做模糊匹配调参，阈值以产品规格 §5.6 为准"）

## 3 输入与依赖
（依赖契约的字段清单、上游任务、参考文档）

## 4 交付物
（源码文件、L0 测试文件、checklist/report 填写完毕）

## 5 验收标准（必须全部是可执行命令或可核对产物）
1. `moon check` 零错误
2. `moon test` 本包全部通过，公共函数均有 L0 用例
3. 依赖审计通过：本包 import 不含 app/api/cli/platform
4. report.md 已填写且验收项逐条对应

## 6 禁止事项
（架构红线中与本任务相关的条目，如：不得引入环境变量读取；不得 import 上层区）

## 7 执行记录（子 Agent 填写）
（开始时间、关键决策、偏差说明、自检结果）
```

字段设计依据：`paths_write`/`paths_read` 直接支撑 §3.2 文件隔离；`requires`/`provides` 契约化依赖使主控可机械构建 DAG；验收标准全部可执行，避免"代码完成 ≠ 阶段完成"问题（架构文档 §10 明确禁止）。

### 2.4 任务拆分粒度判据

| 判据 | 规则 |
|---|---|
| 包边界 | 一个任务只写一个包（`src/{pkg}` 目录），跨包修改 = 契约变更，必须拆为独立串行契约任务 |
| 规模 | S：单包内新增/修改 ≤ ~300 行且不动公共契约；M：单包完整实现含测试；**L 禁止作为并行任务**，必须拆分 |
| 契约影响 | 修改 `requires`/`provides` 中已冻结契约的任务 = 契约任务，串行执行（见 §3.4） |
| 可验收 | 每个任务的验收标准必须能在合并门禁（§4.3）机械核对 |
| 拆分方向 | 按架构包布局拆（§4.2），不按"功能特性"横向拆——包边界就是架构既定的依赖隔离边界 |

### 2.5 依赖表达与冻结机制

- 依赖关系只通过 `depends_on`（任务级）与 `requires`/`provides`（契约级）表达，主控据此构建 DAG 并分层派发。
- **契约冻结**：每个契约（如 `core:model@v1`）由一个串行契约任务产出，冻结后并行任务只能消费、不能修改。冻结产物包括：类型/签名定义（以实现核对后的 `.mbti` 为准，对齐架构文档 §5.4 原则）+ L0 契约测试 + 最小假实现（测试替身）。
- 并行任务发现契约缺陷时不得自行修改，走 ICR（§3.4）。

### 2.6 示例任务书（摘要）

见 §2.3 模板中 frontmatter 即取自 `M1-core-graph-001` 真实示例；正文按模板 §1–§7 填写，验收标准第 3 条的依赖审计脚本属 M0 基础设施任务 `M0-infra-audit-000` 的交付物 [A2]。

---

## 3. 冲突规避方案

### 3.1 冲突场景分类

| 场景 | 触发条件 | 防线 |
|---|---|---|
| C1 多任务改同一源码文件 | 任务拆分越过包边界 | 路径白名单（§3.2）+ 一任务一包（§2.4） |
| C2 多任务改共享文件 | `moon.mod`、`docs/system-architecture.md`、`.trae/**`、`INDEX.md` | 共享资源注册表 + 单写者（§3.2） |
| C3 并行任务的合并冲突 | 两个已冻结契约间的胶水代码、相邻包 | 工作树隔离 + 主控合并队列（§3.3/§3.5） |
| C4 依赖不同步 | 子任务基于未冻结或中途变更的契约开发 | 契约冻结 + ICR（§3.4） |
| C5 开发机共享资源 | 端口/全局缓存等 | 并行开发期 L0/L1 全部离线（假实现），无共享运行时资源 [设计]；真实 provider 测试推迟到 L2 串行执行 |

### 3.2 文件级隔离：路径白名单与共享资源注册表

1. **路径白名单**：每个任务仅允许写 `paths_write` 声明的路径。强制手段：(a) 任务书 frontmatter 为审计依据；(b) 各 zone 的 `.trae/rules` 用 `globs` 注入对应约束 [P0][S6]；(c) 合并门禁做白名单审计（diff 触及白名单外路径 → 拒绝合并）。
2. **共享资源注册表**（只读清单，写者唯一）：

| 资源 | 唯一写者 | 说明 |
|---|---|---|
| `moon.mod` | 仅 M0 基础设施任务 [A2] | MoonBit 按目录发现包，新增包目录通常无需改 `moon.mod`；M0 spike 验证 |
| 各包 `moon.pkg` | 仅该包所属任务 | 并行任务永不触碰他包的 `moon.pkg` |
| `docs/system-architecture.md`、`docs/product-spec.md` | 仅主控（经用户确认） | 架构基线在并行期间冻结 |
| `docs/tasks/**`（task.md 冻结区、INDEX.md、review.md） | 按文件写者表（§2.1） | 单文件单写者 |
| `.trae/rules/**`、`.trae/agents/**` | 仅主控 | 规则总预算 32K [P0][S6]，改动必须主控统一评估 |

3. **白名单审计实现** [A2]：合并前 `git diff --name-only {integration}..{task-branch}` 与 `paths_write` 求差集，非空即拒绝。这是纯脚本可机械执行的检查，不依赖平台能力。

### 3.3 进程级隔离：工作树（2026-12-10 实测落地）

- 机制：`scripts/worktree.mbtx` 提供每任务独立检出与分支：
  - `moon run scripts/worktree.mbtx add <task-id> [--base main]` → `<repo>/.worktrees/<task-id>` + 分支 `task/<task-id>`；
  - `list`；`remove <task-id> [--delete-branch]`（合并后清理）。
- 目录选择依据（实测）：`.worktrees` 为点目录，`moon tree --package` 在主模块中不发现它（dot-dir 被跳过），因此仓库内嵌套不会产生重复包；worktree 内 `moon check -d`、`moon test`、门禁均可独立运行，并与主检出共享同一对象库，分支可直接被主控合并。
- 门禁兼容：worktree 内运行 `moon run scripts/gate.mbtx --task <id> --base main`；主控也可在主检出用 `--root .worktrees/<id>` 复跑同一门禁，无需切换目录。
- 隔离状态可观测：gate 打印 `[INFO] isolation: worktree|degraded`（比较 `--git-dir` 与 `--git-common-dir`），作为 A3 的运行时证据。
- 局限：每个 worktree 有独立 `_build`（磁盘与首次编译成本）；worktree 不隔离端口、锁文件与外部进程，L2 真实网络测试仍须串行。
- 降级协议：若环境无法创建 worktree，该任务串行执行并在 report 标 `degraded`，不得声称已隔离。

### 3.4 依赖同步与接口变更请求（ICR）

- 并行任务只消费冻结契约；冻结契约以契约测试 + 假实现（stub）形式存在，下游任务不等待上游完整实现即可开发测试 [设计]（对齐架构文档"评测通过公共 Session 注入 Recording/Replay Provider"的思路，§8.4）。
- **ICR 流程**：子 Agent 发现契约缺陷 → 置 `status: blocked` 并在 report.md 写明缺陷证据 → 主控验证 → 契约任务串行修订 + 冻结版本升级（如 `@v2`）→ 主控评估受影响任务集并重派。ICR 期间相关任务挂起，不阻塞无关波次。
- 跨波次同步点：每波次全部合并后，主控在集成分支跑一次 L1 确定性套件（§4.3 G3 门禁），通过才派发下一波次。

### 3.5 合并校验机制（合并队列）

所有合并由主控**串行**执行，禁止依赖平台隐式合并行为 [G3]：

0. 门禁单点实现：`moon run scripts/gate.mbtx --task {task_id} --base main`（fmt --check → check --deny-warn → test → 依赖审计 → 白名单差集）。G1、G3 与 CI 共用该脚本，不得各自复写检查项。波次出口追加 `--coverage-max {baseline}` 棘轮。
1. 白名单审计（§3.2 第 3 条），由上述脚本机械执行；差集非空即拒绝。
2. 工作树/分支与集成分支 `git merge --no-commit`，把 INDEX 状态更新并入同一次合并提交（不再为"派发/merged"单独提交）。
3. 通过合并门禁（§4.3 G2 全量校验）后才允许下一任务入队。
4. 合并后立即在集成分支验证，失败则回滚该次合并并置任务 `blocked`。

> 2026-12-10 修订：W0 实测显示 21 个提交中仅 4 个承载产品代码，簿记占比过高；且 `_build/`、`.mbti` 行尾、`[0025]` 隐式导入警告三类噪声反复触发手工清理，已分别由 `.gitignore`、`.gitattributes`、测试显式限定根治。状态机同步简化为 `drafted → active → merged | blocked`。

---

## 4. 质量保障体系

### 4.1 代码规范约束

| 层面 | 规则 | 载体 |
|---|---|---|
| 依赖区红线 | `core` 不 import `app`/`api`/`cli`/`platform`，不访问 OS/网络/环境变量/时钟；`app` 不 import 具体 provider；`cli` 只调用 `api` | `alwaysApply` 全局规则 + L0 依赖审计脚本 [A2] |
| Zone 约束 | 各 zone 专属规则（如 core 纯函数、platform 适配器不自行重试——对齐架构 §5.4 "provider 适配器不自行重试，避免绕过预算和事件"） | `globs` 规则（如 `globs: src/core/**`）[P0][S6] |
| 语言规范 | 以 `moon check`/`moon fmt` 与工具链输出为准；公共 API 提供 `.mbti` 接口文件；期望失败用 `Result` 不用 panic；遵循 moonbit-agent-guide 惯例 | M0 阶段实测固化 [A4]，写入 rules |
| 注释 | 公共契约（Session API、4 类 SPI、冻结契约）必须有文档注释；包内部最小化注释 | rules + 评审清单 |
| 规则预算 | 所有 rules 总量 ≤32K、≤3 层嵌套 [P0][S6]；超预算时优先保留红线规则，细节移入任务书 | 主控维护 |

### 4.2 测试要求（复用架构文档 §8.4）

| 层 | 并行开发期要求 | 执行时机 |
|---|---|---|
| L0 | 每个交付包：公共函数全覆盖；schema/路径/信任域/IR/Mermaid 安全子集相关逻辑必须有夹具测试 | 子 Agent 自检 + 合并门禁，每次合并 |
| L1 | 计划/索引确定性、预算、崩溃恢复、并发锁；用假实现（Recording/Replay），零网络 | 波次同步点（集成分支） |
| L2 | 真实 provider 端到端、代理/CA、资源与性能 | 每夜/发布前，**串行**执行（避免并行测试互相干扰与成本失控） |
| L3/L4 | rubric judge、断言支持度；kill/磁盘满/429/恶意仓库 | 阶段门禁（M 档出口），人工参与 |

并行开发硬约束：**任何子 Agent 不得在并行任务内调用真实模型 API**（成本不可撤回原则的推广——预算纪律同样适用于开发期）；真实模型行为验证统一收敛到 L2/L3。

### 4.3 质量门禁节点（四级）

| 门禁 | 节点 | 执行者 | 内容 |
|---|---|---|---|
| G1 自检 | 子 Agent 交付前 | 执行子 Agent | 任务书 §5 验收标准逐条执行，结果写入 checklist/report；首选 `moon run scripts/gate.mbtx --task {task_id}` |
| G2 合并校验 | 每次合并 | 主控 | `moon run scripts/gate.mbtx --task {task_id} --base main`（含 fmt/check --deny-warn/test/依赖审计/白名单），再跑一次原生构建 |
| G3 交叉评审 | G2 之前 | `moonbit-reviewer`（非作者） | 按 §4.4 清单评审，产出 review.md：blocker/major/minor 分级；blocker 存在则退回修复（上限 2 轮，仍失败升级主控） |
| G4 阶段门禁 | M0–M5 每阶段出口 | 主控 + 用户 | 架构文档 §10 对应阶段门禁原文执行（如 M1：L0/L1 通过、同输入哈希稳定、断网通过） |

顺序：G1 → G3 → G2 →（入合并队列）→ 波次同步点 L1 → G4（阶段末）。G1/G3 使用的提示词模板见 §5.2.1（派发模板承载 G1 要求，评审模板承载 G3 要求）。

### 4.4 交叉校验规则（复用架构文档 §13 十二条）

评审者按任务 zone 映射清单条目：

| 任务 zone | 必查条目（架构文档 §13 编号） |
|---|---|
| core/* | 2（evidence_id 不可绕过）、3（预算预留不缺席）、4（manifest/fingerprint 是最终依据）、5（状态不永久跳过）、8（无新增公共 Port/全局状态） |
| app/* | 3、5、6（state 不早于产物提交）、9（关键事件不丢失）、11（Windows/锁/429 夹具） |
| platform/* | 1（不新增信任域通道）、7（缓存键完整与权限）、11 |
| entry（cli/api/eval） | 1、8、9、10（不得用定位率冒充语义正确率）、12（契约版本更新） |
| 全部 | 12（追踪矩阵与实测证据同步更新） |

评审纪律：评审者与作者不得为同一任务的同一次交付；评审意见必须指向具体文件与架构文档条目，不接受"整体看没问题"；评审结论进 review.md 并由主控归档到 INDEX.md。

### 4.5 交付物质量标准汇总

| 交付物类型 | 标准 |
|---|---|
| 源码 | `moon check` 零错误；`moon fmt` 通过；依赖审计通过；无 TODO/占位实现（占位必须显式列入 report.md 偏差说明） |
| 测试 | 对应 §4.2 层级全覆盖；测试随源码同任务交付，禁止"测试后补任务" |
| 任务书/文档 | frontmatter 完整、验收标准可执行、状态与 INDEX.md 一致 |
| 评审产物 | review.md 分级结论明确，blocker 必须闭环 |

---

## 5. 完整实现方案

### 5.1 角色与总体流程

```mermaid
flowchart TB
  USER[用户] --> M[主控 Agent 内置 Agent/SOLO]
  M -->|G2/G4 门禁与合并队列| INT[集成分支 main/dev]
  M -->|按 DAG 波次派发任务书| SUB
  subgraph SUB[并行子 Agent，上限 3-4]
    R1[moonbit-core-dev]
    R2[moonbit-app-dev]
    R3[moonbit-platform-dev]
    R4[moonbit-entry-dev]
    RV[moonbit-reviewer]
  end
  SUB -->|report.md + checklist.md| M
  RV -->|review.md| M
  INT -->|G4 阶段门禁| USER
```

### 5.2 主控 Agent 调度逻辑

由于 [G2] 无调度 API，调度逻辑落地为**主控必须逐步执行的核对协议**（每步有可验证产物）：

1. **建 DAG**：读取 `docs/tasks/**` frontmatter，按 `depends_on` 拓扑分层；校验无环、无未冻结契约依赖（引用 `requires` 不在任何已冻结 `provides` 中 → 派发前必须先派契约任务）。产物：`INDEX.md` 波次标注。
2. **派发**：当前波次取前 N 个任务（N ≤ 并行上限 3–4 [A1]），逐个以提示词显式指名子 Agent 并给出任务书路径；提示词使用 §5.2.1 派发模板。产物：INDEX.md 状态置 `dispatched`。
3. **收集与评审**：子 Agent 交付后主控核对 report.md 与 G1 自检完整性 → 转 `review` → 指派 reviewer 执行 G3。
4. **合并**：review 无 blocker → 进入 §3.5 合并队列 → G2 通过置 `merged`，否则 `blocked` 并记录原因。
5. **波次推进**：当前波次全部 `merged` → 集成分支跑 L1 → 通过则派发下一波次。
6. **异常处理**：

| 异常 | 动作 |
|---|---|
| 子 Agent 越界写文件 | 合并时白名单审计拦截；越界改动丢弃，任务退回 |
| ICR | §3.4 流程；受影响任务挂起，无关波次继续 |
| blocker 两轮未修复 | 升级主控重构任务书或拆任务 |
| 并行任务全部 blocked | 停止派发，向用户报告根因 |

### 5.2.1 主控提示词模板（派发与评审）

主控调度依赖两类固定提示词模板。模板是主控与子 Agent 之间的契约：子 Agent 收到的指令与本文档 §2/§3/§4 条款一一对应，主控不得在派发时随意删改条款，只能按任务实际值填充 `{task_id}` 与 `{subagent}`。若某任务确需偏离模板条款（如共享资源豁免），豁免依据必须预先写在任务书 frontmatter 或经用户确认，并在派发消息中显式声明。

#### 派发模板（主控 → 执行子 Agent，每任务一条消息）

```text
使用 {subagent} 子智能体执行任务 {task_id}。
1. 读取 docs/tasks/{task_id}/task.md 全文，确认 zone、package、paths_write、requires、provides 与验收标准。
2. 若 requires 契约在当前分支不存在或与任务书描述不符：置 blocked，在 report.md 写明证据，走 ICR（§3.4），不得猜测契约。
3. 只写 paths_write 白名单内的路径；禁改 moon.mod、docs/tasks/INDEX.md、其他任务文件、.trae/**，
   除非共享资源注册表（§3.2）或任务书 frontmatter 显式豁免（豁免须在派发消息中显式声明）。
4. 按任务书 §2 职责边界实现，执行中逐项填写 checklist.md。
5. 完成后执行任务书 §5 全部验收命令，如实填写 report.md（含偏差说明）。
6. 交付后将分支交回主控；不自行合并、不更新任务状态、不调用真实模型 API 或外部网络
   （仅 L0/L1 离线测试，见 §4.2）。
```

#### 评审模板（主控 → moonbit-reviewer，每任务一条消息）

```text
使用 moonbit-reviewer 子智能体评审任务 {task_id}。
1. 读取 docs/tasks/{task_id}/ 下的 task.md、report.md、checklist.md 与交付变更。
2. 执行：白名单审计（git diff --name-only 对照 paths_write，求差集非空即拒绝）
   → 复跑 moon check 与相关包 moon test 核对 G1 可复现
   → 按 zone 映射核对架构文档 §13 对应条目（映射表见本文档 §4.4）。
3. 只写 docs/tasks/{task_id}/review.md，结论 PASS 或 BLOCKED，
   发现按 blocker/major/minor 分级，每条意见必须指向具体文件与架构条目编号。
4. blocker 存在则退回修复（上限 2 轮，仍失败升级主控，见 §4.3 G3）。
```

模板落盘后，各波次主控会话的提示词只需引用"按 parallel-development-plan.md §5.2.1 模板派发/评审"，无需内联模板正文；文档为唯一权威源，提示词内联副本与文档不一致时以文档为准。

### 5.3 子 Agent 任务领取与执行流程

Trae 无"任务领取"机制 [G2]，领取语义由派发协议实现：

1. **接收**：子 Agent 从主控提示词获得任务书路径，读取 task.md 全文与 `paths_read` 内的契约定义。
2. **确认**：若 `requires` 契约在当前集成分支不存在或与任务书描述不符 → 置 `blocked`，走 ICR，不得猜测契约。
3. **执行**：仅写 `paths_write`；执行中逐项填写 checklist.md；发现契约缺陷立即停止扩展实现并报告。
4. **自检（G1）**：执行任务书 §5 全部验收命令，结果如实写入 report.md（含偏差说明）。
5. **交付**：将分支/工作树交回主控，状态由主控更新；子 Agent 不自行合并、不更新 INDEX.md。

### 5.4 冲突检测与解决流程

| 阶段 | 检测 | 解决 |
|---|---|---|
| 派发前 | DAG 校验 + 波次内路径白名单两两不相交校验 | 重拆任务（L 拆 S/M、跨包拆契约任务） |
| 执行中 | 子 Agent 自查越界（工作树物理隔离兜底） | 立即停止 + ICR |
| 合并时 | 白名单审计 → git merge 冲突 | 非重叠机械合并；重叠按"契约 > 调用方"裁决；裁决不了则回退重做 |
| 合并后 | G2 全量校验失败 | 回滚该次合并，任务置 `blocked`，定位到具体任务 |

### 5.5 M1 阶段波次调度示例（确定性底座）

| 波次 | 任务 | 并行性 | 说明 |
|---|---|---|---|
| W0 串行契约 | `M0-contract-model-000`（core/model 值对象）、`M0-contract-spi-000`（api DTO + 4 类 SPI 签名 + 假实现）、`M0-infra-audit-000`（moon.mod、依赖审计脚本、rules、CI） | 串行 | 冻结 `core:model@v1`、`api:spi@v1` |
| W1 并行×4 批次 | core/inventory、core/graph、core/retrieval、core/document | 4 并行（批次1） | 均仅依赖 `core:model@v1` |
| W2 并行 | core/change、core/reporting、platform/local、platform/git | 4 并行（批次2，受 [A1] 上限约束排队） | platform 消费 `api:spi@v1` |
| W3 并行 | core/plan（依赖 inventory+graph）、core/context（依赖 retrieval+document）、app/runner 骨架 | 3 并行 | |
| W4 串行为主 | app/usecases、api/Session 骨架 → cli、eval | 2 并行 | |
| 同步点 | 集成分支 L1：计划/索引确定性、同输入哈希稳定、断网通过 | — | 对应 M1 门禁 [P0 架构§10] |

该示例验证了方案的核心性质：波次划分完全由架构包依赖推导，路径白名单天然两两不相交，契约先行消除等待。

### 5.6 可行性论证

| 论点 | 依据 |
|---|---|
| 机制可行性 | 每个机制都映射到已证实的平台能力（子 Agent [S2]、任务面板 [S4]、工作树 [S5]、rules [S6]）或纯项目内手段（白名单审计脚本、合并队列协议），不依赖未证实能力 [G1–G3 均有缓解项] |
| 与架构一致性 | 任务拆分以架构 §4.2 包布局为粒度；依赖区红线（§4.1）成为可机械审计的 L0 检查；门禁复用 §8.4/§10/§13 原文，未引入任何放宽 |
| 冲突可控性 | 波次内白名单两两不相交是派发前校验项（§5.4），使执行期同文件写入在结构上不可能，而非依赖事后合并 |
| 质量不降级 | G1–G4 四级门禁中 G2/G3 与单线开发相比是**增强**项（新增交叉评审与依赖审计）；测试分层与真实模型隔离（§4.2）防止并行引入成本与不可复现风险 |
| 收益边界 | 方案提升的是"多包并行实现"的吞吐；契约任务与合并队列是串行瓶颈，属设计代价而非缺陷——与架构"确定性控制面串行、内容面并行"的同构原则一致 |

### 5.7 假设清单与验证方法（落地前置条件）

| 编号 | 假设 | 验证方法 | 影响面 |
|---|---|---|---|
| A1 | 并行子任务 3–4 个为安全上限 | M1 W1 批次实测：任务完成质量、上下文丢失率、IDE 资源占用 | 并行度参数 |
| A2 | 新增包目录无需改 `moon.mod`；依赖审计可用脚本/测试实现 | M0 spike：创建两个包互相 import，验证审计脚本能否用 `moon` 输出或源码扫描检出 | §3.2/§4.3 |
| A3 | 工作树内 MoonBit 工具链构建正常；不满足时降级协议有效 | M0 spike 在 worktree 目录执行 `moon check`/`moon test` | §3.3 |
| A4 | MoonBit 规范规则可稳定表达于 ≤32K rules 预算 | M0 起草 rules 并核对字节数 [P0 上限][S6] | §4.1 |
| A5 | Trae Spec 模式产物（`.trae/specs/`）与本方案任务书体系可并存不冲突 | M0 实测一次 /Plan /Spec 流程，确认目录互不覆盖 | §2.1 |

### 5.8 风险与缓解

| 风险 | 等级 | 缓解 |
|---|---|---|
| 模型自主决策导致主控未按协议派发（[G2] 的软约束本质） | 中 | 每步核对产物（INDEX.md 状态、审计脚本结果）机械可查；用户在波次同步点抽查 |
| AI 自动合并引入语义错误（[G3]） | 中 | 合并队列强制 G2 全量校验后置；契约文件合并仅限主控+人工 |
| rules 32K 预算不足 | 低 | 红线规则优先；细节下沉任务书 |
| 子 Agent 上下文漂移（长任务偏离任务书） | 中 | 任务书粒度上限（S/M）；checklist 逐项勾选；reviewer 按架构条目评审 |
| 并行测试互相干扰 | 低 | 并行期仅 L0/L1 离线；L2+ 串行 |

---

## Sources

- [S1] [Trae 内置 Agent 文档](https://docs.trae.ai/ide/built-in-agent)
- [S2] [Trae Subagents 文档](https://docs.trae.ai/ide/subagents)
- [S3] [Trae 自定义智能体文档](https://docs.trae.ai/ide/agent)
- [S4] [Trae 任务管理文档（同项目多任务并行）](https://docs.trae.cn/ide/task-management)
- [S5] [Trae 工作树（Worktree）文档](https://docs.trae.cn/work_worktree)
- [S6] [Trae 项目规则文档（32K/嵌套限制）](https://docs.trae.cn/ide_rules.md)
- [S7] [Trae SOLO Coder / Spec 模式文档](https://docs.trae.ai/ide/solo-coder)
- [S8] [Trae 官方问答：并行与串行由模型按依赖决策](https://forum.trae.cn/t/topic/603721)
- [S9] [Trae SOLO GA 官方博客](https://www.trae.ai/blog/product_solo_1112)
- [S10] [第三方分析：Trae SOLO 并发任务描述（unverified，不进入设计推导）](https://api.treerouter.ai/en/blog/trae-solo-autonomous-ai-development)
- [S11] [社区实践帖（P3 参考，不作为量化依据）](https://forum.trae.cn/t/topic/1139)
- [S12] [Trae 官网首页（营销口径，仅交叉参考）](https://www.trae.cn/)
- [S13] [Trae 双模式说明](https://docs.trae.ai/ide/solo)
- [S14] [MoonWiki 系统架构文档 v2.0（本地）](./system-architecture.md)
