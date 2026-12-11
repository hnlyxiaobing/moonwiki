# MoonWiki DSH 化开发方案（替代 Trae 并行方案）

| 项目 | 内容 |
|---|---|
| 文档版本 | v1.0（已批准，实施中） |
| 日期 | 2026-12-11 |
| 状态 | 已批准并进入实施后段；`moonwiki-dev` 技能、DSH 任务板与 `AGENTS.md` 已落地；M2 第一批次已完成（见 §8 与 [m2-batch1-delivery.md](m2-batch1-delivery.md)）；废弃文档/脚本/配置已清理（`.trae/`、`taskcodec.mbtx`、`worktree.mbtx`、`parallel-development-plan.md` 已删除，`gate.mbtx` 已简化为纯全量门禁） |
| 上游依据 | [system-architecture.md](system-architecture.md) v2.0、[product-spec.md](product-spec.md) v1.0 |
| 被替代文档 | ~~[parallel-development-plan.md](parallel-development-plan.md)~~ v1.1（Trae 多子 Agent 方案）——已于 2026-12-11 删除，由本文档取代 |
| 当前工程状态 | M0–M1（W0–W4）已合并；**M2 第一批次已完成**（956 → 1338 tests）；**M3 主体批次已完成**（`aa379f4` → `67c1456`，23 提交 / 75 文件，`moon run scripts/gate.mbtx` PASS，`moon test` **1509 passed**，2026-12-11）；真实网络 L2 与 L3 真实 judge 校准已执行（证据见 [m2-l2-evidence.md](m2-l2-evidence.md) / [m2-l3-evidence.md](m2-l3-evidence.md)），真实故障/代理/CA/真实页面质量分仍 `unverified`；M3 余项见 [m3-delivery.md](m3-delivery.md) §7 |

> 目标：**10 倍开发效率**。本文档不承诺未实测的增益数字；"10x" 是目标设定，正文给出的是「消除占比最大的非产品开销与串行瓶颈」的具体路径，效率提升必须以本机实测修正。
> 本文只定义"怎样组织开发"，不改变 `system-architecture.md` 的任何技术结论；二者冲突时以架构文档为准。

---

## 0. 结论摘要

1. **trae 方案的工程质量高，但流程成本过高**：它为 Trae 平台缺少的能力（共享文件系统、原生任务板、调度 API、按需技能）手搓了整套编排层，导致"治理"开销逼近产品代码本身。
2. **10x 的杠杆点不是"多开并行任务"，而是删掉那层编排**：用 DSH 原生能力（共享工作区、`team_task_*` 任务板、`subagent`/`workflow` 并行编排、`skill`、`create_goal`、`schedule_*`）替换 trae 的 `worktree`/`taskcodec`/`gate --task` 白名单 diff/合并队列/手工 INDEX，让主控从"文员"回到"工程师"。
3. **保留 trae 的真本事**：架构红线、契约冻结、依赖方向机械审计、单一门禁、开发期零真实模型调用——这些是机器可校验的工程不变量，不是流程装饰。
4. **worktree 决策：完全移除**。靠「一任务一包写域 + git 单分支高频提交 + 门禁回归棘轮」补偿失去的物理回滚隔离（用户已裁决）。

---

## 1. 第一性原理：效率模型

多智能体开发的墙钟效率可建模为：

```text
吞吐 = 并行有效产出 / 墙钟时间
损耗 = Σ(每任务簿记开销) + Σ(串行瓶颈等待)
```

trae 方案在两处损耗上都重度超配。三个来自仓库现状的可量化证据：

| 证据 | 数字 | 含义 |
|---|---|---|
| 编排脚本体积 vs 产品代码 | `scripts/*.mbtx` 合计约 82 KB（`taskcodec.mbtx`≈45 KB、`gate.mbtx`≈14 KB、`audit_deps.mbtx`≈18 KB、`worktree.mbtx`≈6 KB），而 `src/` 产品代码 44,238 行 | 任务治理引擎≈产品体量 |
| 非产品提交占比 | `parallel-development-plan.md` §3.5 自记：「W0 实测 21 个提交仅 4 个承载产品代码」 | 约 80% 提交是簿记 |
| 每批次人工阻塞 | 覆盖率阈值 321→500→600→1050，每次批次由「用户裁决」 | 每批次一次人为决策点 |

结论：把上述三处开销消掉，同等工程量下墙钟时间可大幅压缩；这不等价于"并行度 ×N"，而是"计划性并行 + 近零簿记 + 机器裁判 + 单点瓶颈消除"。

---

## 2. 优点保留清单（trae 的真本事）

| 优点 | 出处 | DSH 化后的保留形式 |
|---|---|---|
| 三依赖区 + 依赖方向红线（core 不 import app/api/cli/platform） | 架构 §4.1、`.trae/rules/00-*` | 编译期机械校验，保留 `audit_deps` |
| 信任域划分（仓库配置不得提供 model/network/api_key_env/proxy/pricing） | 架构 §9.1 | 保留为项目技能红线 |
| `evidence_id` 白名单映射（引用不可被模型伪造） | 架构 §5.1 | 架构真源，不重复注入 |
| `BudgetLedger.reserve/settle`、重试归 runner、provider 不自重试 | 架构 §8.1 | 保留为技能契约 |
| manifest/fingerprint 作为增量最终依据（不以 git diff 代判） | 架构 §6.2 | 架构真源 |
| 契约冻结：编译核对的 `.mbti` + L0 契约测试 + 假实现，下游不阻塞 | `parallel-development-plan` §2.5 | 映射为 DSH 任务依赖 `blocked_by` |
| 单一门禁（一份 gate、不自建、不复写检查） | `scripts/gate.mbtx` | 保留并简化 |
| 开发期零真实模型调用、诚实标注 `unverified` | `.trae/rules/00-*` | 保留 |

---

## 3. 缺点与成本黑洞（待消除）

| 缺点 | 根因（Trae 平台缺口） | 后果 |
|---|---|---|
| 每任务 5–6 件套产物（task.md + task.yaml + checklist.md + report.md + review.md + INDEX.md） | 无结构化任务对象，靠「提示词协议 + 手工清单」 | 约 80% 提交非产品 |
| `taskcodec.mbtx` 45 KB 任务书编解码器 | 无任务板 | 流程引擎≈产品体量 |
| worktree 隔离 + merge-base diff + 白名单差集 + 干净树 dance | 无共享文件系统，只能 git worktree | 磁盘/首编译成本 + 大量 git 纪律 |
| 单主控串行 DAG + 派发 + 合并 + INDEX + 评审调度 | 无调度 API | 单点上下文过载 + 串行瓶颈 |
| 每批次人工裁决覆盖率阈值 | 无自动化回归基线 | 每批次一次人为阻塞 |
| §5.2.1 派发/评审提示词模板当"编排" | 无调度器 | 迂回、脆弱、无法版本演进 |

---

## 4. Trae 能力 → DSH 能力映射（核心转向）

| trae 手搓 | DSH 原生 | 净效果 |
|---|---|---|
| `worktree.mbtx` 物理隔离 + merge 队列 + 白名单 diff | 共享文件系统（所有子 agent 同目录、改动即刻可见）+ `write_scopes` 约定 | 删掉整套 worktree/merge 机制 |
| `taskcodec.mbtx` + task.yaml + INDEX.md | `team_task_*`（原生任务板：subject/description/owner/revision/`blocked_by`/`write_scopes`） | 删掉 45 KB 编解码器 + 手工看板 |
| 主控按提示词模板派发 | `subagent` / `subagent_fork` / `workflow`（并行委派 + 分阶段编排） | 主控从文员回到工程师 |
| `.trae/rules/` 六文件 + 32K 预算 | `skill`（按需加载；已有 `moonbit-orientation`/`moonbit-refactoring`/`moonbit-spec-test-development` 等） | 11 个角色/规则文件 → 1 个项目技能 |
| 无周期/长任务机制 | `create_goal`（跨轮持续目标）+ `schedule_*`（夜间 L2 / 覆盖率周期任务） | 长任务与周期门禁免人工 |

**最大结构性变化**：DSH 的"集群"共享同一工作区，**没有"合并"这一步**。trae 的合并队列（主控串行 merge → 全量 gate → 下一任务）整个消失——这是它最大的串行瓶颈。

---

## 5. 目标开发方案

### 5.1 三条原则

1. **机器检查替代人工纪律**：依赖方向、fmt/check/test、覆盖率，全部由 `gate` + `audit_deps` 机械判定；"子 agent 报告不可信"的正确解法是让机器当裁判，而非主控重跑一遍。
2. **契约先行、一任务一包、写域不相交**：保留 trae 的隔离洞察，用 `write_scopes`（一包）实现，不用 worktree。
3. **编排走 DSH 原生、知识走 skill、真源留在架构文档**：流程不写代码。

### 5.2 角色与技能收敛

- **删除** `moonbit-core-dev/app-dev/platform-dev/entry-dev` 四个角色定义文件——它们只有约 20 行硬边界差异，全部浓缩进一个项目技能 `moonwiki-dev`。
- 派发用**自包含 subagent prompt**，把该任务的具体契约快照（`requires` 契约、`paths_write`、验收命令）内联进去，子 agent 不必回头读 6 份文档 + 架构全文。
- 评审者保留为**独立 subagent**（与作者强制分离），评审可与实现**并发**进行、异步产出 `review.md`，不卡在合并前的串行 G3。

### 5.3 任务与产物收敛

| 现在（6 件套） | 改为（2 件套） |
|---|---|
| task.md + task.yaml + checklist.md + report.md + review.md + INDEX.md | 一个 `team_task`（description 承载契约 + 验收），完成时附 gate 输出；评审者另刷一份 `review.md` |

### 5.4 流程

```mermaid
flowchart LR
  USER[用户/M2 目标] --> G[create_goal 长目标]
  G --> BOARD[team_task 任务板 + blocked_by 依赖]
  BOARD --> DISPATCH[主控按依赖就绪度 fan-out]
  DISPATCH --> SUB[subagent 并行实现, 各写一包]
  SUB --> GATE[gate: fmt/check/test/审计/覆盖率(绝对阈值)]
  GATE --> REV[独立 subagent 异步 review.md]
  REV --> DONE[主控收口, 推进依赖解锁]
  DONE -->|无退化| NEXT[下一批次]
  GATE -->|退化| FIX[定位到包回退重做]
```

### 5.5 门禁与退出条件（自动化）

- 覆盖率从「每批次人工裁决阈值」改为**绝对 uncovered 上限棘轮**：`--coverage-max N`，uncovered 行数超 N 即 FAIL，无人 advisory。
- 依赖方向（`audit_deps`）与 `gate` 的 fmt/check/test 是共享文件系统下并行写不坏的唯一机械防线，**一个都不能省**。

### 5.6 并发与写域

- 并行度 = 依赖（`blocked_by`）已就绪的包任务数，不再是"提示词约定 3–4"。
- 写域：一任务一包；`moon.mod` 与共享 surface 保持单写者；包级 `.mbti` 只由该包任务再生。
- 高危集成（L2 真实 provider、跨平台锁/rename、真实网络）不并行，串行执行。

---

## 6. 配置变更清单（已完成）

### 6.1 已删除 / 退役

| 目标 | 替代 |
|---|---|
| ~~`.trae/`（5 agents + 6 rules）~~ | DSH `skill` + 单一项目技能 `moonwiki-dev` | ✅ 已删除（2026-12-11） |
| ~~`scripts/taskcodec.mbtx`（45 KB）~~ | `team_task_*` 任务板 | ✅ 已删除（2026-12-11） |
| ~~`scripts/worktree.mbtx`~~ | 共享文件系统 + `write_scopes`（用户已裁决完全移除） | ✅ 已删除（2026-12-11） |
| `docs/tasks/` 每任务 task.yaml | team_task description | 保留冻结归档，不追改 |
| `docs/tasks/INDEX.md` 手工看板 | `team_task_list` 动态板 | 保留冻结归档，不追改 |
| checklist.md + report.md 双文件 | gate 输出即证据 | 保留冻结归档，不追改 |

### 6.2 保留 / 已改造

| 目标 | 处置 | 状态 |
|---|---|---|
| `scripts/gate.mbtx` | 保留为唯一门禁；去掉 `--task` 的 worktree/白名单 diff 逻辑，改纯「全量 fmt/check/test/审计 + 覆盖率绝对阈值（`--coverage-max N`）」 | ✅ 已简化（2026-12-11） |
| `scripts/audit_deps.mbtx` | 保留（依赖方向是真实机器不变量），可并入 gate | ✅ 已清理 `.trae` 死条目 |
| `docs/system-architecture.md`、`docs/product-spec.md` | 保留为技术真源（技能引用，不再当 rules 逐条注入） | 保留 |
| ~~`docs/parallel-development-plan.md`~~ | 已删除，由本文档取代 | ✅ 已删除（2026-12-11） |

### 6.3 已落地 / 已新增

1. `moonwiki-dev` 项目技能（依赖方向红线 + 评审清单 + 交付门禁），已落盘于 `<git根>/.dsh/skills/moonwiki-dev/SKILL.md`（见 §10「DSH 技能系统实测确认」）。
2. `docs/dsh-development-plan.md`（即本文档）。
3. 用 `team_task` 建 M2 任务板骨架 + `blocked_by` 依赖。
4. （可选）`AGENTS.md` 作为所有 subagent 的速读入口。

---

## 7. 风险与护栏

移除 worktree 后失去"物理回滚隔离"，须以三条护栏补偿，否则 10x 变 10 倍返工：

1. **写域纪律**：一任务一包（`write_scopes`），`moon.mod` 与共享 surface 单写者；包级 `.mbti` 只由该包任务再生。
2. **git 仍是安全网**：单分支、高频提交；`gate` 失败即回滚，保留可回退历史。
3. **机器裁判不缺席**：`audit_deps` + `gate` 的依赖方向 / 覆盖率棘轮检查不可省——这是共享文件系统下并行写坏的唯一机械防线。

---

## 8. 迁移路径（M1 完成态 → M2 第一批次，已完成）

当前真实关键路径是 **M2：把 `moonwiki generate` 端到端跑通**（真实 provider 适配 + HTTP/TLS + 重试 + 全链路 wiring）。`evidence 表 / PageIR / DAG / 预算 / 发布事务` 的核心已在 M1 落了不少，剩余的是"集成 + 验证"型工作——并行度天然偏低，恰是"低簿记、快速迭代"最能兑现效率之处。

迁移分四步，前三步已全部落地：

1. **方案确认**（已完成）：用户逐项确认 §6 变更清单；废弃文档/脚本/配置已清理（见 §6）。
2. **骨架落地**（已完成）：`moonwiki-dev` 技能落盘 + DSH 任务板（M2 目标 + 任务 + 依赖）+ `AGENTS.md`；`gate` 已切换为纯全量门禁。
3. **并行推进 M2 第一批次**（已完成，2026-12-11）：按 DSH 原生批次派发 ——
   - 批次 A（串行）：`platform/local` 同步 HTTP/TLS/代理/CA 客户端 + 跨包错误分类钩子；
   - 批次 B（并行）：5 个 model provider + embedding 适配器（另含凭据面/Port 硬化）；
   - 批次 C：远程 git clone/fetch/askpass/进程监督；
   - 批次 D：runner 重试/预算/取消 + `is_idle` ICR 裁决 → CLI 端到端 AC-1/2/3/5/6/7/10、L3 评测、跨平台与崩溃恢复原语 → 恢复接线、根 manifest page id 修复。
   - 结果：15 个任务全部 completed，`moon run scripts/gate.mbtx` PASS，`moon test` 956 → **1338 passed**；详见 [m2-batch1-delivery.md](m2-batch1-delivery.md)。
4. **M2 余项 / M3（已完成主体 + 真实验收，2026-12-11）**：真实网络 L2 与 L3 真实 judge 已执行（用户授权）；`.moonwiki/state.json` v1、`update` 增量与 AC-4、变更/恢复/故障矩阵已完成；剩余 unverified 与偏差见 [m3-delivery.md](m3-delivery.md)。


---

## 9. 未决问题与待验证假设

| 编号 | 问题 | 处置 |
|---|---|---|
| H1 | ~~`moonwiki-dev` 技能在 DSH 中的确切定义/落盘方式~~ **已确认** | 见 §10；路径 `<git根>/.dsh/skills/moonwiki-dev/SKILL.md` |
| H2 | ~~共享文件系统下并行写同一 `.mbti` 是否会产生非确定性再生成~~ **已实测** | 批次 B 的 6 个并行 agent 分别再生各自包的 `.mbti`：无内容冲突；真实问题出现在**共享 git index**（一次提交误带他包暂存文件，推送前由当事 agent 修正）。处置：统一 `git add <scope>` + `git commit --only -- <scope>`，禁 `git add -A`，提交后 `git show --name-only` 复核 |
| H3 | "覆盖率绝对阈值"在跨机器工具链差异下的稳定性（`--coverage-max N` 的 N 是绝对 uncovered 行数，覆盖率工具升级会整体平移该值） | 以「当前本机实测 uncovered 行数」定 N；跨机差异在 CI 上显式标注，不宣称跨机可比 |
| H4 | ~~无 worktree 后，主控如何机械判定"子 agent 写域越界"~~ **已验证** | 每个提交用 `git show --name-only --format="" <sha>` 逐项核对写域；批次收口由主控跑全仓 gate 并检查 `git diff --name-only <baseline>..HEAD` 是否越界。实测有效；另发现 scoped `moon fmt` 与项目级行宽判定不同，已把「提交前项目级 `moon fmt --check`」写入任务书与技能 |

## 10. DSH 技能系统实测确认（2026-12-11，`dsh-doc` + 安装包源码核实）

以下为对运行中 DSH 安装（Desktop profile，`version` 以 `DSH_INSTALL_DIR/package.json` 为准）的实证结论，供实施直接使用，不再视为假设：

1. **项目级技能根目录**：本地文件系统提供者按优先级扫描多个根，其中**项目技能**放在 `<项目根>/.dsh/skills`（rank 100，最高优先）与 `<项目根>/.agents/skills`（rank 200）。**项目根 = 最近的含 `.git` 的祖先目录**（无 git 根则回退到 cwd）。moonwiki 根为 `D:\MoonBit\moonwiki`（已确认含 `.git`），故项目技能落盘为 `D:\MoonBit\moonwiki\.dsh\skills\`。`includeDefaultRoots` 默认开启，无需额外配置。
2. **技能文件格式**：两种形态——目录 bundle `<name>/SKILL.md`，或扁平 Markdown `<name>.md`；不支持 `**/SKILL.md` 递归发现。推荐目录 bundle（可附带 references 资源）。
3. **技能名**：必须为 kebab-case，校验正则 `/^[a-z0-9]+(?:-[a-z0-9]+)*$/`（小写字母/数字/连字符）。`moonwiki-dev` 合法。
4. **必需 frontmatter**：`name`（kebab-case，须与目录/文件名一致）与 `description`；缺任一则整文件被忽略并告警。可选：`whenToUse`、`disable-model-invocation`、`user-invocable`。**禁用 camelCase 旧键**（`disableModelInvocation` 等会抛错）。`description` 即模型目录（`<available_skills>`）中展示的摘要，长度由 `catalogDescriptionMaxLength` 约束（默认 500）。
5. **热发现**：Chokidar 监视技能根；对模型侧 `write`/`edit` 命中技能路径即同步失效并重发布目录。新增技能无需重启会话，下一次模型 pre-step 即可见；缺失的根会从最近存在的祖先逐段跟随直至可挂载。
6. **作用域**：项目技能经文件系统提供者进入全局层，根 agent（`lead`）与所有 subagent 均可加载（`ctx.skills.list` 按 cwd 选择项目根）。加载通过 `skill({ name })`，仅在 `isModelInvocable` 允许时返回 `SKILL.md` 正文。
7. **资源**：`resourceBase` 为技能目录；显式引用的 references/脚本按需解析，加载结果不枚举目录。与现有 bundled 技能（如 `dsh-doc`）同一结构。

> 上述结论来自运行中安装的 `dsh-skill-filesystem` 包源码与 `dsh-doc` 技能文档，非记忆推断。若 DSH 版本升级改变此语义，以升级后文档为准。

> 本方案不承诺未实测效率增益；所有"10x"表述均为目标设定。落地后须按本机实测量化修正，并沿用架构文档"不宣称未实测结论、无法验证标注 `unverified`"的纪律。

---

## 附：与 parallel-development-plan.md 的关系

本文档**取代** `parallel-development-plan.md` 作为开发组织方式的唯一权威，该文件已于 2026-12-11 删除（历史任务归档 `docs/tasks/` 中仍保留对它的引用，作为冻结记录，不追改）。其研究结论中关于 Trae 平台能力的部分不再适用；关于任务粒度、契约冻结、依赖区红线、质量门禁中"可机械校验"的实质内容已吸收进本文 §2，其余（worktree、合并队列、提示词模板派发、手工 INDEX、覆盖率人工裁决）予以废除。架构文档 `system-architecture.md` 仍是技术结论的最高权威。