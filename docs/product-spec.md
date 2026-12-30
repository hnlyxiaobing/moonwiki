# MoonWiki 产品说明书

| 项目 | 内容 |
|---|---|
| 产品名称 | MoonWiki |
| 文档版本 | v1.36（受控基线，替代 v1.35） |
| 更新日期 | 2026-12-30 |
| 变更依据 | ADR-001～ADR-079（见 [decisions.md](decisions.md)；受控版本沿革与历史细节查 Git 历史） |
| 产品形态 | MoonBit 原生 CLI + VS Code 插件（v0.2） |
| 核心输入 | Git 仓库 URL 或本地目录（Git 仓库 / 非 Git 本地目录确定性快照） |
| 核心输出 | 可提交、可增量更新、引用可校验的 Markdown Wiki + BM25 检索索引 |
| 明确不做 | 问答聊天、Web UI、在线托管、PR 评论机器人、代码修改 |

> **文档职责与真源（ADR-021）**：本文定义产品目标、范围、用户可见契约与验收口径；架构不变量、安全边界与接口契约见 [system-architecture.md](system-architecture.md) v2.36；现行生成实现见 [wiki-generation-design.md](wiki-generation-design.md)；当前状态、已验证证据、已知限制与 `unverified` 清单只维护在 [project-status.md](project-status.md)；运行、配置与发布操作细节以 [operations-and-release.md](operations-and-release.md) 为准。本文不重复完整 CLI 参数表与配置默认值，避免与实现漂移。
>
> **事实纪律**：已实现的能力写为契约，未实现或未验证的能力明确标记为“目标 / 未实现 / unverified”；不得把目标写成现状。基线文档采用受控变更：改变规范级条款必须先形成 ADR，并在同一变更中升版本、同步对应条款；历史版本在 Git 历史中可查。

---

## 0. 一句话定义

**MoonWiki 是一个用 MoonBit 实现的命令行工具：输入一个代码仓库，输出一套结构清晰、引用可核查、可持续更新的 Markdown Wiki，并同时产出可供 IDE / Agent 使用的检索索引。**

它不试图成为“另一个 DeepWiki 聊天站”，而是成为**仓库文档的生成与维护工具**：结果落在文件系统里，可以提交、评审、diff、CI 和 IDE 集成。

---

## 1. 背景与问题

### 1.1 用户问题

- 阅读陌生仓库的成本高：入口、模块边界、调用链、配置方式散落在代码与零散文档中。
- 现有 AI 文档工具多以在线问答为中心，输出不可维护、不可评审、不可离线使用。
- 自动生成文档经常缺少可核查引用，读者无法判断内容是事实还是模型猜测。
- 大仓库生成慢、成本不可控，质量随语言与规模明显下降。
- 团队内网仓库、私有仓库无法使用托管式产品。

### 1.2 机会

公开基准显示仓库级文档生成仍有提升空间：deepwiki-open 在 CodeWikiBench 上平均约 50.05/100，官方 DeepWiki 约 64.06，CodeWiki 约 68.79（数据口径与边界见 [system-architecture.md](system-architecture.md) §2）。以引用可核查为核心、质量目标 70+、成本可控、可本地运行的 CLI 产品有差异化空间。

### 1.3 产品问题陈述

> 开发者需要一个可离线、可私有部署的命令行工具，把任意 Git 仓库转换为一套可提交、可增量更新、引用可验证的 Markdown Wiki；生成过程要可控成本、可解释覆盖范围，并产出可被其他工具复用的检索索引。

---

## 2. 产品定位

### 2.1 目标用户与核心任务

| 优先级 | 用户 | 核心任务 |
|---|---|---|
| P0 | 个人开发者 | 快速读懂陌生开源仓库，生成可放进笔记或仓库的 Wiki |
| P0 | 团队开发者 | 给内部仓库补一套可评审、可持续更新的架构与模块文档 |
| P1 | 开源维护者 | 为项目自动生成基础 Wiki，减少重复写作 |
| P1 | Agent / 工具链开发者 | 复用 MoonWiki 的检索索引做代码检索、IDE 辅助或 MCP 工具 |

### 2.2 用户价值

- **读得快**：先结构、后细节；系统图与模块图帮助建立心智模型。
- **信得过**：事实结论带文件与行号引用；推断内容显式标注；模型不得自由编造定位。
- **管得住**：单次运行成本/token 上限、生成前预估、生成后报告。
- **留得下**：Markdown 文件可提交、可 review、可 diff。
- **跟得上**：`update` 只重算受影响部分，无变化 0 次模型调用。
- **接得入**：导出 BM25 索引（预构建倒排 + 公共 JSONL），供 IDE 插件与 Agent 使用。

### 2.3 与 deepwiki-open 的差异

| 维度 | deepwiki-open | MoonWiki |
|---|---|---|
| 产品形态 | Web 应用 + 后端服务 | CLI + VS Code 插件（v0.2） |
| 核心交付 | 在线 Wiki + 聊天 | 可提交的 Markdown 文件 |
| 问答 | 内置 RAG 聊天 | 不做问答，导出检索索引 |
| 向量库 | FAISS + 本地 pickle | 默认 BM25；embedding/hybrid 推迟 v0.2（ADR-001） |
| 页面数 | 固定 4–6 / 8–12 页 | 确定性规划，auto 档位 10/18/25 页，硬上限 30 |
| 引用 | 页面级引用 | 文件 + 行号，`evidence_id` 白名单 + 渲染后审计 |
| 更新 | 手动重新生成 | `update` 增量 + 人工修改保护 |
| 成本 | 无硬上限 | 预估 + 单次运行硬上限 |
| 部署 | Docker / 前后端 | 单二进制（Windows/Linux x86_64、macOS arm64） |

---

## 3. 产品目标与非目标

### 3.1 产品目标（v0.1）

1. 一条命令把公开或私有 Git 仓库生成多页 Markdown Wiki；支持本地 Git 仓库与非 Git 本地目录确定性快照。
2. 支持单文件输出（`--single-file` 生成 `wiki.md`）。
3. 所有事实性结论带可验证的文件/行号引用；模型只返回 `evidence_id`，系统渲染与审计引用。
4. 系统模板与系统图确定页内骨架；Mermaid 经安全子集校验，不输出坏图。
5. 输出覆盖率报告、范围说明与生成报告（时间信息、token、成本、模型等；报告确定性边界见 §8.5）。
6. 支持 `update`：以 manifest / 生成指纹 / 内容哈希为正确性依据，保护人工修改；无变化 0 次模型调用。
7. 导出可移植检索索引：v0.1 默认并仅提供 BM25（含预构建倒排索引与 CJK 分词）；embedding/hybrid 推迟 v0.2。
8. 支持中文/英文，默认中文。
9. 单二进制跨平台运行，允许调用系统 `git`；平台矩阵见 §6.6。
10. 为 VS Code 插件与库调用者提供稳定 CLI / 库契约。

### 3.2 明确非目标（v0.1）

- 不做聊天问答、不做 RAG Chat。
- 不做 Web UI、在线 Wiki 托管、PR 评论机器人、自动提交 PR。
- 不修改被分析的源代码。
- 不内置向量数据库服务（Milvus/Qdrant 等）或常驻服务。
- 不做联合 Wiki；v0.3 提供独立成员工作区的只读聚合检索/覆盖率（**已实现**，ADR-067；联合 Wiki 仍不做，不写工作区状态、不生成联合 Wiki、不改 state v1、不伪造全局 commit）。
- 不做账号体系、团队权限、云端同步。
- 不承诺生成内容 100% 正确；承诺“可验证、可追溯、可人工复核”。

---

## 4. 用户故事

| 编号 | 用户故事 | 验收要点 | 状态 |
|---|---|---|---|
| US-1 | 生成公开仓库 Wiki | 输出 `SUMMARY.md`、多页页面、至少 1 张有效 Mermaid 图（有适用内容时）、`report.json`、`coverage.md/json`；引用审计通过 | 离线实现；真实模型/仓库质量 `unverified` |
| US-2 | 生成私有仓库 Wiki | 支持 token 环境变量注入；日志脱敏；凭据不出现在 URL/argv/日志/缓存/报告 | 离线实现；真实私有远程链路 `unverified` |
| US-3 | 单文件输出 | `--single-file` 生成 `wiki.md`，包含目录、全部已接受页面、Mermaid 与引用链接 | 已实现（离线验证） |
| US-4 | 增量更新 | 无代码变化 0 次模型调用；只重算受影响页面；人工修改默认保留并标记需复核 | 离线实现；真实模型下更新耗时 ≤2 分钟 `unverified` |
| US-5 | 生成前预估成本 | `--dry-run` 输出页面计划与估算；`--max-tokens`/`--max-cost` 触发时优雅停止并保留已完成页面（exit 5） | 已实现；`--max-cost` 需用户价格表 |
| US-6 | 导出检索索引 | 索引包含 chunk 内容、路径、起止行、标题路径、内容哈希；`mw search` 可自检，优先使用预构建 BM25 | 已实现（离线验证） |
| US-7 | VS Code 内生成与更新 | 插件只 spawn 本地 `mw`，支持选择仓库/语言/输出目录，展示进度与可读错误 | 已实现（0.2.2 仓库内薄插件；官方 VS Code 1.151.1 真实 Extension Host 验收通过；ADR-073/074 新增只读检索与离线 VSIX 打包，已安装于 VS Code 1.151.1/Qoder CN/Trae CN 且官方 VS Code 已安装 VSIX Host 激活/搜索通过；Marketplace 未上架） |

---

## 5. 产品范围

### 5.1 输入范围

| 输入类型 | v0.1 状态 | 说明 |
|---|---|---|
| GitHub / GitLab / Gitee 公开与私有仓库 | 支持 | 仅 HTTPS Git URL（通用支持 GitHub/GitLab/Gitee，无 host 白名单）；私有仓库通过环境变量提供 Token（`--source-token-env` / `--source-username`，用户名默认 `x-access-token`、仅 CLI）；`ssh://`/`git@`/`git://`/`http://` 在 CLI source 构造处明确拒绝（exit 2，SSH 需另行设计） |
| 本地 Git 仓库 | 支持 | 相对/绝对本地路径；解析当前 HEAD 为 commit，frontmatter/state/report/index manifest 记录该 commit（ADR-031）；`--branch`/`--tag`/`--commit` 仅对 remote URL 生效 |
| 非 Git 本地目录 | 支持 | 降级为确定性内容快照：无 commit，`snapshot_id="local-"+manifest_fingerprint`，frontmatter `commit: "local-directory-no-commit"`；不支持 revision 选择器 |
| 分支 / Tag / Commit | 支持（仅 remote URL） | `--branch` / `--tag` / `--commit`；本地路径（含 Git 仓库）始终快照工作区当前 HEAD，忽略修订选择器（ADR-031） |
| 子目录 | 支持 | `--subdir` |
| 多包 monorepo | 支持（范围收缩） | 自动选包、显式纳入/排除、预算与可见性；见 §5.6 |
| 非 Git 压缩包 / 任意 URL | 不支持 | 后续评估 |

**默认安全限制（可配置，仓库配置只能收窄）**：

- 仓库总大小上限 1 GiB；文件数上限 50,000；两者在过滤/分类之前对全部上报文件生效。
- 单文件读取上限 2 MiB：只约束分类后保留为 eligible 的文件读取；被跳过或排除的文件从不读取，不因其大小拒绝整仓（ADR-025）。
- 跳过二进制、构建产物、依赖目录、锁文件、压缩包、媒体文件；`tests/test` 目录不作为证据跳过，是否排除测试/fixture/归档由白名单配置决定；`.github/.dsh/.trae/.qoder` 等 VCS/IDE/Agent 工具元数据目录按 tooling 跳过，不作为证据（ADR-025）。
- 超过仓库总大小/文件数上限或 eligible 文件超过单文件读取上限：拒绝并给出明确提示；`--allow-large-repo`（仅 CLI 可放宽）只放宽仓库级限额，不放宽单文件读取上限。
- 符号链接 / Windows reparse point 不跟随；路径做规范化、保留名与大小写冲突检查。

### 5.2 输出范围

默认输出到当前工作目录的 `wiki/`（`--out` 可指定相对路径；嵌套相对路径按实际目录深度计算引用前缀）：

```text
wiki/
  SUMMARY.md                    # 嵌套导航
  overview/overview.md          # 根概览页
  architecture/<pkg>/<slug>.md  # 架构页（--structure-coverage legacy 默认；complete opt-in 为根清单仓库补独立 Architecture 页）
  layers|flows|api|modules/<pkg>/<slug>.md
  modules/<pkg>/<seg>/...       # 厚包拆分子页
  index/other-modules/...       # 被排除包的系统合成“其他模块索引”页
  <signal-kind>/...             # 有信号时生成的 Config/Ops/Testing/Glossary/Faq/Coverage/Index 页
  coverage.md / coverage.json   # 覆盖率与范围说明
  report.json                   # 生成报告
  wiki.md                       # 仅 --single-file
.moonwiki/
  state.json                    # schema v1：provenance、指纹、citation_policy、commit_reason 等
  scope.json                    # 范围、评分、deep/thin/listed/excluded 与原因
  ir/<...>.json                 # 模板化后的 PageIr 侧车（validate 使用）
  index/chunks.jsonl            # 公共索引契约（schema v1）
  index/manifest.json
  index/bm25/{manifest.json,docs.jsonl,postings.jsonl}  # 预构建 BM25（私有确定性格式）
  txn/                          # 发布事务 journal/staging/backup/lock（运行期）
```

**当前不生成的产物**：`mkdocs.yml` 与 `vectors.sqlite`（v0.2 可选向量索引，ADR-001）。`.moonwiki/cache/` 仅为历史逻辑命名；git bare 缓存与模型响应缓存均放置在用户 OS 缓存目录（不写入仓库），模型响应缓存的实现状态与安全约束见 §11.3。

**提交建议**：

- `wiki/` 与 `.moonwiki/state.json` 默认建议提交；`.moonwiki/ir/` 建议一并提交，便于其他机器/CI 复跑 `mw validate`（含 `--strict`）。
- `.moonwiki/index/` 可选提交，便于 CI 复用；`.moonwiki/cache/` 与临时文件不提交。
- CLI 不自动执行 `git add` / `git commit`。

### 5.3 Wiki 内容结构

规划器产出 13 种 `DocKind`：`Overview / Architecture / Layer / Module / Flow / Api / Config / Ops / Testing / Glossary / Faq / Coverage / Index`。

- 页面集合与顺序由确定性规划器决定；模型只写已确定页面的正文。唯一例外是显式 `--planning llm`（ADR-023）：模型只能对系统生成的候选知识单元做 include/merge_into/omit 选择，系统校验/规范化后按确定性规则展开、补齐系统页与索引并执行预算/页数收缩；模型不得给路径、页 ID、HTML、标题或改变优先级免疫。
- 页面模板固定 H1、TOC、必需章节集合与顺序；模型多出的 H2 收进页末“补充说明”附录；占位/空壳页（占位占比 >25%）会被契约阻断；字数/逐章字数/来源数/图表数不足属于完整性软质量，默认记录警告并发布可信页面，`--strict-quality` 才阻断（ADR-022）。
- 系统图（C2）由系统按真实证据构造并注入锚定章节：Architecture→架构概览、Module/Layer→定位与职责、Flow→流程概述、Api→接口概览；模型图仅作补充且必须带 `evidence_id`。
- 文档信号页（Config/Ops/Testing/Glossary/Faq/Coverage/Index）在存在对应信号时生成，不承诺每个仓库都生成固定页数的“术语表/FAQ”。
- **页面数策略**：默认 `--planning deterministic` 下 `--max-pages auto` 按 eligible 文件数取 10（≤500）/ 18（≤5,000）/ 25（>5,000），硬上限 30。显式 `--planning llm`（ADR-023，opt-in）时，auto 不再使用文件数档位：系统用硬上限 30 约束模型对候选知识单元的选择（显式 `--max-pages <n>` 仍硬约束且夹到 30）；被接受计划持久化到 `.moonwiki/plan.json` 供结构未变的后续运行复用（不含内容大小/价格/预算，仅结构哈希+模型/prompt 版本+决策）；模型失败/截断/无效/预算不足时回退确定性计划并告警（仅取消中止）；`--dry-run` 与无模型调用场景永不调用规划模型（有匹配持久计划时可只读复用预览）。`--max-pages <n>` 可覆盖；少于 6 页输出“内容可能不足”警告。auto 上限触发的规划收缩属于系统选择：发布已规划子集并记录收缩警告/部分报告，不再因未传 `--allow-partial` 退出 4；显式上限收缩仍需 `--allow-partial`；`--dry-run` 预览始终退出 0（参数/配置错误除外）。
- **混合生成模式（ADR-033，Phase 0–5 已离线实现；默认仍为 `llm`）**：提供 additive `--generator deterministic|hybrid|llm`（默认 `llm` 不变，`--generator llm` 为 kill switch）。`deterministic` 由确定性事实/块编译器生成页面（零模型调用/零网络）；`hybrid` 以确定性层提供结构、事实、引用与逐槽位回退，LLM 只填充受限叙事槽位（每页一次多槽位调用，失败/截断槽位回退确定性底座并记录 `slot_fallback`，回退率达预注册阈值自动降级为确定性并写 warning）；三种模式共用同一 PageIr、模板、渲染、引用审计、契约与发布事务，不新增第二套块 schema，不旁路任何校验；无解析器语言只产通用事实、不伪造符号。非 `llm` 报告 additive 输出 `generation` 与 `pages[].slot_fallback`（不入 report_hash），state additive 写出 `generator`/`slot_schema_version`（llm 字节/哈希不变）。质量优先于性能与成本；任何默认模式切换、协议 token/state schema/发布字节变化或质量/性能/成本宣称均须另有 ADR、受控基线同步与实测证据；真实模型下混合模式的质量/成本/墙钟收益与默认切换须以预注册实测与独立 ADR 证明，当前未批准切换（默认仍 `llm`；证据与未验证项见 `project-status.md`）。
- **页面结构覆盖补偿（ADR-072，opt-in，默认 legacy 不变）**：additive CLI `--structure-coverage legacy|complete`（仅 CLI，不进入 `.moonwiki.toml`/可信配置键）；`complete` 确定性补齐缺失的 Overview（当前无 Overview、无 root package 页且存在 in-scope Product 包）、独立 Architecture（存在仓库/工作区根目标，独立 section_path 不覆盖 overview，走系统图/引用审计/契约）与 Flow（存在 Entry 根，按 root 字典序取第一个）；补偿页纳入 `--max-pages`/shrink/预算（Overview priority 2 免疫但计页数，Architecture/Flow priority 3 可收缩）、不重复计入 `package_visibility`/scope 统计、不造空壳、<6 页 advisory 保留；`section_path` 唯一化并作合成页身份（DAG key `section:<section_path>`），state v1 不新增字段，旧 state 通过 explicit/缺失页路径识别新增、旧合成页在切回 legacy 时列 orphan 且保留文件，人工编辑保护与 `--force` 语义沿用；默认不切换，是否默认开启等待用户决策。
- 已知限制：根清单仓库默认（legacy）不额外产出独立 Architecture 页（`--structure-coverage complete` opt-in 补齐）；厚包拆页阈值为确定性常量（12/3/4096/2/4，取前 4 组），按一级子目录而非符号簇拆分；thin 阈值可配置（`planner.thin_max_files` 0..8 默认 1、`planner.thin_max_bytes` 4096..65536 默认 4096）；详见 [project-status.md](project-status.md) §5。

### 5.4 检索索引范围

采用方案 B：**默认 BM25，可选 embedding，混合检索**；v0.1 只交付 BM25（ADR-001）。

- 默认不调用 embedding，零额外成本、完全离线、确定性。
- `.moonwiki/index/chunks.jsonl` + `manifest.json` 为公共契约（schema v1，字段见 §8.4）；`index/bm25/` 为私有确定性预构建倒排索引，随发布事务原子写入；公开/内部产物边界、schema v1 additive 规则与机器可读字段模式见 [artifact-contracts.md](artifact-contracts.md) 与 [schemas/artifacts.schema.json](schemas/artifacts.schema.json)（ADR-070）。
- `mw search` 优先加载预构建索引，不读取源码；缺失/损坏/不兼容时输出 warning 并回退内存重建；`--json` 保留摘要并 additive 输出 `hit_details`（含查询时推导的 `symbol`；不改磁盘索引）。
- 查询打分默认使用查询时确定性 `field_code` 字段加权（路径 BM25 1.0 + 测试/fixture 先验 0.5 + heading 0.5 + 精确路径 6.0 + 精确符号/声明 4.0 + 精确短语 4.0）；历史 `baseline`/`path-code` 诊断 profile 保留，索引字节与 `content_digest` 不变（ADR-076）。
- CJK 默认单字 + 相邻 bigram 分词（可与索引策略一同恢复）；不引入外部词典/网络依赖。
- `--embed` 在 v0.1 确定性拒绝（exit 2），不产生虚假 hybrid 声明；embedding/hybrid、RRF、`vectors.sqlite` 归入 v0.2（ADR-001），并需满足 ADR-001 的前置清单后再评估。
- 不提供常驻服务；索引是本地文件。

### 5.5 VS Code 插件范围（v0.2）

- 命令：`MoonWiki: Generate Wiki`、`Update Wiki`、`Open Wiki`、`Show Coverage Report`、`Set Model / API Key`、`Search Repository`（`moonwiki.search`，ADR-073）。
- 能力：选择工作区或输入仓库 URL；选择语言、输出目录；流式展示 CLI 进度与错误；完成后打开 `wiki/SUMMARY.md`；只读本地检索（`mw search <query> --json --limit 10`，零模型、不要求/不注入 API Key）解析 `hit_details`（含 additive `symbol`/`heading_path`/`snippet`）并在工作区边界内打开源文件跳转到 `start_line`，无命中/错误/取消可读提示。
- 不做：插件内聊天、插件内编辑 Wiki（用 VS Code 原生编辑）、云端同步。
- 约束：插件只 spawn CLI，不读取内部 state，不复制业务逻辑；检索命令为薄封装（`shell:false`、`windowsHide:true`、不读取 `.moonwiki/state.json`、不复制搜索/索引逻辑）。
- 分发：可离线生成确定性 VSIX（`node packaging/package_vsix.js`，零 npm 依赖；`extension.vsixmanifest`/`[Content_Types].xml`/`extension/**`，含 Apache-2.0 `LICENSE.txt`，排除测试）；可在真实 VS Code/类 VS Code 编辑器本地安装；Marketplace/Open VSX 上架仍属外部动作未执行（ADR-074）。

### 5.6 Monorepo 与范围收缩

#### 设计原则（第一性原理）

1. **读者价值不均匀**：入口、共享库、公共 API、核心运行时比边缘脚本更值得深入。
2. **成本超线性**：页面数与上下文增长带来 token、时间与失败率超线性增长，必须有硬预算。
3. **静默遗漏比显式排除更糟**：宁可“薄页面 + 明确说明”，也不能让用户误以为已覆盖全仓库。
4. **选择必须确定、可解释、可覆盖**：同 commit、同配置得到相同结果；每个排除项有原因；用户可强制覆盖。

#### 触发与收缩

- 规划器在检测到多包、页面计划超过 `--max-pages`/auto 档位或显式过滤时进行单调收缩；优先保留概览、架构、入口与“其他模块索引”的可见性，优先牺牲厚包子页（priority 13）→文档信号页（6–12）→普通包页（5/4/3），同 priority 依次按六因子分低者、深度深者、路径反字典序删除（`priority≤2` 的 Architecture/Entry/合成索引页免疫删除），缩减原因必须记录。在 `--planning llm` 下模型选择只决定哪些候选包争取深页，不改变上述确定性顺序/免疫集合；未被选择/被合并的 product 包由其他模块索引保持可见性 100%。
- 显式范围/页数约束导致收缩且未传 `--allow-partial` 时 exit 4，并提示 `--dry-run` 或 `--allow-partial`；auto 页数上限导致的系统收缩发布已规划子集并告警、exit 0；`--dry-run` 只读预览（含显式上限收缩）exit 0；`--scope all` 需要同时传 `--allow-large-repo`。
- planner 成本预算收缩（ADR-052 已落地离线机制）：各页按 `estimate_cost_micros(tokens, price_per_1k)` 向上取整微美元估算并累计，与 `max_cost_cents×10_000` 微美元上限比较触发收缩（消除逐页向上取整美分的进位放大；`max_cost_cents<=0` 不限成本，超出 Int64 微美元表示上限时夹紧防溢出）；缺价格行时页微美元成本为 0、不触发 planner 成本收缩，显式 `--max-cost` 无价格行仍 exit 2。运行期 `BudgetLedger` 逐 attempt 美分 `reserve`/`settle` 与 `report.json` `estimated_cost_micros`（逐 attempt 美分进位×10,000）口径不变；真实模型 token/成本收益仍 `unverified`。

#### 包识别

- 清单文件：`package.json`、`Cargo.toml`、`go.mod`、`pyproject.toml`、`pom.xml`、`build.gradle(.kts)`、`*.csproj`、`moon.mod`、`moon.mod.json`、`moon.pkg`、`composer.json`、`Gemfile`、`mix.exs`。
- 依赖边识别（ADR-069，M1 补齐，保守子集）：`pyproject.toml` 解析 PEP 621 `[project].dependencies`/`[project.optional-dependencies]` 与 `[tool.poetry.dependencies]`（外部依赖计数、本地相对 path 边、重复去重/自依赖 neutral、坏语法 `malformed_manifest`；绝对路径与 `file://` 忽略；不解析 poetry group/PEP 735/三引号等）；Gradle 仅解析 settings `include` 与 `project(':...')`/`project(path: '...')` 内部模块引用（`settings.gradle(.kts)` 文本补充收集但不成为包根；`projectDir`/复杂 Groovy/Kotlin DSL/字符串 GAV 依赖保守跳过，不伪造边）；`moon.mod` 解析 `import { "module@version" }` 内部边/外部计数（旧 `deps {}` 与 `moon.mod.json` `deps` 不解析）；`requirements.txt`/`Pipfile`/`setup.py`/`poetry.lock` 不在本轮范围。
- 工作区标记：`pnpm-workspace.yaml`、`lerna.json`、`nx.json`、`turbo.json`、`go.work`、Cargo `[workspace]`。
- 识别深度 ≤4；跳过 `node_modules`、`vendor`、`dist`、构建产物。
- 无法识别包时降级为“顶层目录”作为范围单位，并在报告中标注低置信度。

#### 选包评分（ADR-052 已落地）

```text
score = 0.30 * fan_in + 0.20 * entrypoint + 0.15 * public_api
      + 0.15 * doc_gap + 0.10 * size + 0.10 * churn
```

- 六因子均取整数百分比 `0..=100`（纯整数计算、无浮点进入产物）：`fan_in` 为包图入度相对最大包入度百分比（向下取整并夹 `0..100`）；`entrypoint` 为包图节点含入口（`entry`）得 100 否则 0；`public_api` 为包内 eligible `Source` 中公共文件占比（相对包根目录段小写后非 `internal`/`private`，文件名小写后不以 `_`/`test_` 开头且不含 `_test.`；无 Source 得 0）；`doc_gap` 为 `100 - doc_bytes×100/(src_bytes+doc_bytes)`（eligible `Source` 与 `Documentation` 字节，分母 ≤0 得 0，夹 `0..100`）；`size` 为包内 eligible 字节相对最大包图节点字节百分比；`churn` 为包 churn 计数相对最大值百分比（同 root 累加、负值夹 0、按包路径排序规范化，置换不变且不修改调用方数组；经 `PlanInput::with_churn_counts` 传入，默认 planner/CLI 管线未接 git 历史，默认 `churn=0`）。
- 纯整数基点结果：`score_bps = 30*fan_in + 20*entrypoint + 15*public_api + 15*doc_gap + 10*size + 10*churn`（权重和 100 直接乘百分比即得 `0..=10000` 基点），写入 `PagePlan.scope_score_bps`（拆页子页承父页分，合成 `other-modules` 索引页为 0）。
- `scope.json` 保持 schema v1 与 `scores` 元素结构 `{"package":"...","score_basis_points":N}` 不变，跳过拆页子页与合成索引页后按包路径字典序输出并拒重复。被收缩页写 `exclude_reason` 并置 `partial`，token/成本触发置 `token_or_cost_capped`（`cost_capped` 语义与 `report_hash` 字段列表不变）。

#### 预算分配与可见性

| 规则 | 值/行为 |
|---|---|
| 固定页面 | 概览、架构、入口等由规划器保留；不保证每个仓库生成固定数量的文档信号页 |
| 深度包 | 每包 1 页；满足厚包阈值时按一级子目录拆分子页（确定性常量，见 §5.3） |
| 微型包合并 | 满足 thin 阈值（`thin_max_files` / `thin_max_bytes`）的包并入父页，仍计入可见性 |
| 排除包可见性 | 生成 1 个系统合成“其他模块索引”页，列出路径、清单描述、README 摘要与纳入命令 |
| 硬上限 | 30 页；达到上限时减少深度页/子页，不静默删除“其他模块索引”可见性；若免疫页与索引仍超限则省略并告警 |
| 可见性指标 | `package_visibility = (deep + thin + listed) / recognized`，目标 100%；收缩时 `report.json` 输出 `scope_contracted/deep_packages/thin_packages/listed_packages`，`coverage.md/json` 输出范围说明与纳入命令 |

#### 交互与输出

- 范围策略：`--scope auto`（默认）、`--scope all`（需 `--allow-large-repo`）、`--scope changed`（state 驱动增量，`generate`/`update` 共用；缺可信 state 或无法可靠映射时 exit 2，不静默退化）、`--scope packages:<glob>`；`--package <glob>` / `--exclude-package <glob>` 可重复（排除优先）；`--allow-partial` 允许非交互部分范围生成。
- `.moonwiki/scope.json`：选中/排除包、评分、原因、预算与页面分配；`report.json` 与 `coverage.md/json` 记录范围与可见性；`update` 复用 state/manifest 与当前规划结果，被排除包通过“其他模块索引”保持可见。

### 5.7 库 API

MoonWiki 同时提供 MoonBit 库 API，CLI 是库的第一个消费者；精确签名以 `src/api/session/pkg.generated.mbti` 为准。

- 安装：`moon add hnlyxiaobing/moonwiki`。
- 核心能力：`Session::open` / `generate` / `update` / `update_incremental` / `validate` / `search` / `export_index` / `rebuild_index` / `close`。
- 可替换边界（4 类公共 SPI）：`GitAccess`、`ModelProvider`、`EmbeddingProvider`（接口已声明，v0.1 未启用）、`ProgressSink / CancellationToken`。
- 约束：无全局单例、无隐式网络请求；所有输出路径显式传入；库 API 遵循语义化版本（`api:spi@v2` 冻结，`api:session@v2` 只允许 additive）；新增可选字段保持 minor 兼容。

---

## 6. CLI 规格

### 6.1 命令总览

| 命令 | 作用 |
|---|---|
| `mw init` | 写 `.moonwiki.toml`（安全模板）、`.moonwiki/pricing.toml` 与 `.moonwiki/.gitignore`（已存在则跳过）；`--ci <template>`（**已实现，ADR-066**）additive 生成 CI 模板且不改无参数行为：`github`→`.github/workflows/moonwiki-validate.yml`、`gitlab`→`.gitlab-ci.yml` 为离线校验模板（PR/push 或 MR/push，零凭据，按 `CLI_VERSION` 下载并校验 Release 归档 SHA256SUMS 后运行 `mw --version` 与 `mw validate --strict --out wiki`）；`github-refresh`→`.github/workflows/moonwiki-update.yml`、`gitlab-refresh`→`.gitlab/ci/moonwiki-update.yml` 为 opt-in 刷新模板（schedule、显式 `--provider/--model/--base-url` 占位值、模型凭据只经 CI secret/protected variable→环境变量名 `--token-env MOONWIKI_TOKEN`、job token 经临时 `GIT_ASKPASS`（700、trap 清理）与 `GIT_TERMINAL_PROMPT=0` 推送，提交 `wiki/`、`.moonwiki/state.json` 与 `.moonwiki/ir/` 并 `[skip ci]`，token 不进 URL/argv/`.git/config`）；未知模板/标志 exit 2，已存在文件绝不覆盖并报告 skipped |
| `mw generate <source>` | 生成 Wiki；`--dry-run` 只输出页面计划与估算，不调用模型 |
| `mw update <source>` | 基于 `.moonwiki/state.json` 的增量更新；输出固定为当前目录 `wiki/` |
| `mw validate [source]` | 校验链接、Mermaid、frontmatter、引用、渲染引用审计、页面契约与源码引用占比门禁（`--strict` 额外严格条件）；存在 state 时检测人工编辑/pending（exit 6，stderr `error: manual-edit` 并提示 `mw update --force`） |
| `mw search <query> [source]` | 本地 BM25 检索；优先预构建索引，仓库配置收窄时绕过预构建从源重建，外层 manifest `complete=false` 标 `partial`+告警；查询时确定性 `field_code` 字段/精确匹配加权（ADR-076）；`--json` 输出摘要与 `hit_details`（含查询时 `symbol`） |
| `mw index rebuild [source]` | 仅重建索引（chunks + manifest + bm25），不调用模型、不推进页面状态 |
| `mw config list/get/set` | 管理仓库安全配置；`--user` 读写用户级可信配置；`config pricing init/set/list` 管理价格表 |
| `mw doctor` | 离线环境检查：git 仓库、配置信任域、价格表、凭据环境变量存在性（含用户级 `model.token_env` 与推断的 `DEEPSEEK_API_KEY` 等，只看存在不读值）、工作区可写性探针（清理新建探针目录）与平台（不检查磁盘容量/模型连通性） |
| `mw mcp [source]` | **已实现（ADR-065）**：只读 stdio MCP Server（JSON-RPC 2.0 换行分隔、UTF-8、stdout 仅协议响应逐行 flush、诊断走 stderr、EOF exit 0）；`--subdir <path>`、`--out <dir>`（默认 `wiki`）、`--index <dir>`（默认 `.moonwiki/index`）；仅本地源（远程 URL exit 2）、未知/model/provider/token/proxy 标志 exit 2；方法 `initialize`（协商 `2024-11-05`/`2025-03-26`/`2025-06-18`，未知/缺省回最新，`capabilities.tools`+`serverInfo{name:"moonwiki",version:CLI_VERSION}`）、通知不回包、`ping`、`tools/list`、`tools/call`；错误 -32700/-32600/-32601/-32602，工具执行失败 `result.isError=true`；不支持批量数组（-32600）；三工具：`search {query,limit?}`（1..50 默认 10，结果与 `mw search --json` `hit_details` 一致+`index_source`/`index_chunk_count`/`partial`/`warnings`）、`read {path,start_line?,end_line?}`（仅索引源码路径或 `<out>/` 下 `.md`/`.json`；默认 120 行/上限 400 行/文件 ≤2 MiB/输出 ≤512 KiB；拒绝绝对路径、`..`、反斜杠、`.moonwiki/**`、`.git/**` 与未索引路径；读取前 realpath 规范化并拒绝 symlink/junction/前缀兄弟逃逸，2 MiB 限制在 UTF-8 解码前有界读取）、`coverage {}`（`<out>/coverage.json` 标量摘要+`source`）；`--workspace <path>`（ADR-067，已实现）与位置 source/`--subdir`/`--out`/`--index` 互斥（exit 2）：`search` 跨成员聚合（hits 带 `member`）、`coverage` 返回聚合摘要（无可聚合成员 `isError`）、`read` 必带 `member` 且按成员索引 chunks+`<out>/` 白名单限制路径，`tools/list` 的 read schema 在 workspace 模式要求 `member`，单仓模式行为不变；零模型、零网络、零写文件、零缓存、不读 `.moonwiki/` 内部 state、不新增可信配置键 |
| `mw workspace search <query>` / `mw workspace coverage` | **已实现（ADR-067）**：只读跨成员聚合检索/覆盖率；`--workspace <path>` 指工作区目录（默认 `.`，读 `.moonwiki-workspace.toml`）或清单文件；清单不可信（仅 `[[member]]` 的 `id`/`path` 与可选 `out`（默认 `wiki`）/`index`（默认 `.moonwiki/index`），未知键与 provider/model/base_url/token/凭据/proxy/pricing 等信任域键忽略并按 key 名告警，重复 id/越界/绝对路径/远程 URL/坏 TOML/缺键 exit 2）；成员仓库仍各自保有 `wiki/` 与 `.moonwiki/index` 且 `.moonwiki.toml` 按其自身安全白名单收窄；`search` 逐成员复用 `Session::search` 后按 score 降序、member id/path/start_line 升序合并，`--limit` 默认 10（1..50），`--json` 输出 `run_finished` NDJSON（`run_id="moonwiki-workspace"`，`hit_details` 带 `member` 且其余字段与 `mw search --json` 一致，含 `members`/`missing_members`/`failed_members`/`degraded_members`/`partial`/`warnings`），缺成员目录列 `missing_members`、缺索引列 `degraded_members`、缺 wiki 产物告警并标 partial，不整体失败；`coverage` 聚合各成员 `<out>/coverage.json` 计数并重算比例，显式列 `included_members`/`missing_members` 与口径，目标比例分母固定 `eligible_code`（ADR-042，`eligible_supported_code` 仅信息字段绝不作分母），缺 `eligible_code` 省略该比例并告警，无可聚合成员 exit 2；不做联合 Wiki、不改 state v1、不伪造全局 commit、不读成员内部 state、不写任何成员产物、不支持远程成员克隆/跨仓增量更新 |
| `mw version` | 版本信息 |

> 完整参数、默认值、配置键与运维说明统一维护在 [operations-and-release.md](operations-and-release.md) §3；本节只列产品契约级参数。CLI 是唯一将领域错误映射为退出码的位置。

### 6.2 `generate` 关键参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `<source>` | 必需 | Git URL 或本地路径（Git 仓库 / 非 Git 本地目录） |
| `--out <dir>` | `wiki` | 输出目录；支持嵌套相对路径；绝对/仓库外路径仅配合 `--source-links none`（否则默认 relative 在调用模型前 exit 2） |
| `--lang <zh\|en>` | `zh` | 输出语言；显式进入提示词 style constraint 与必需章节标题（中文 canonical / 非 zh 用已接受英文 canonical），不只作为请求元数据 |
| `--output-format <json>` | `json` | 唯一发布协议；`markdown` 已退役，传入 exit 2（模型 0 调用、无产物） |
| `--single-file` | 关 | 额外生成 `wiki.md`；state additive 记录 `single_file`，后续 `update` 会同步重写 `wiki.md`（未启用时省略字段） |
| `--branch` / `--tag` / `--commit` | 默认分支 | 仅对 remote URL 指定版本；本地路径（Git 或非 Git）始终使用工作区当前 HEAD 并忽略修订选择器（ADR-031） |
| `--subdir <path>` | 无 | 只分析子目录 |
| `--include` / `--exclude <glob>` | 内置规则 | 追加 inventory 过滤（仅 `generate` CLI） |
| `--max-pages <n\|auto>` | `auto` | 页面硬上限（≤30）；deterministic auto 按规模取 10/18/25；llm 模式 auto 用 30 硬上限约束模型选择（ADR-023）；auto 收缩发布子集+告警（exit 0），显式上限收缩需 `--allow-partial` |
| `--planning <deterministic\|llm>` | `deterministic` | 规划模式（ADR-023）：llm 做一次有界编辑规划调用（仅候选 unit_id 选择，候选按上下文窗口≤60、输出≤2048）；失败/截断/无效/预算不足回退确定性并告警；dry-run/无模型不调用；规划用量计入预算与报告 |
| `--generator <llm\|hybrid\|deterministic>` | `llm` | 生成器模式（ADR-033）：`llm` 整页 PageJson 基线；`hybrid` 确定性底座+受限叙事槽位（每次多槽位调用、失败隔离、预注册自动降级）；`deterministic` 零模型零网络并放宽模型/provider 预检；三模式共用校验/发布门禁，`--generator llm` 可回滚 |
| `--structure-coverage <legacy\|complete>` | `legacy` | opt-in 页面结构覆盖补偿（ADR-072，仅 CLI）：`complete` 确定性补齐缺失 Overview/独立 Architecture/Entry Flow（纳入 max_pages/shrink/预算、可见性去重、section_path 唯一身份、state v1 迁移与 orphan/人工编辑规则），不进仓库/可信配置；默认保持 legacy |
| `--replan` | 关 | 忽略 `.moonwiki/plan.json`，强制重跑编辑规划（配合 `--planning llm`） |
| `--max-cost <usd>` / `--max-tokens <n>` | 未设置 | 单次运行硬上限；`--max-cost` 需有效价格表（缺表 exit 2） |
| `--max-output-tokens <n>` | 契约派生 | 覆盖单页输出预算（256..16384）；自动值由 DocKind 字数×语言+JSON结构开销+余量派生并受已声明 provider 上限约束；能力由可信用户配置 `model.max_output_tokens` 声明 |
| `--strict-quality` | 关 | 完整性软质量与源码引用占比门禁阻断发布（exit 6）；默认仅告警并发布可信页面 |
| `--scope <auto\|all\|changed\|packages:glob>` | `auto` | 范围策略；`all` 需 `--allow-large-repo`；`changed` 需可信旧 state |
| `--package` / `--exclude-package <glob>` | 无 | 强制纳入/排除包，可重复（排除优先） |
| `--allow-partial` | 关 | 非交互环境允许部分范围生成 |
| `--allow-large-repo` | 关 | 允许超过默认仓库限制或 `--scope all`（仅 CLI） |
| `--model` / `--provider` / `--base-url` | 用户配置 | 模型覆盖；provider 支持 openai-compatible / anthropic / gemini / ollama / azure |
| `--token-env <ENV>` / `--source-token-env <ENV>` | 按平台推断 / 显式 | 模型 / 源凭据环境变量名；只有显式 `--token-env` 才可回退为 git 凭据 |
| `--source-username <name>` | `x-access-token` | 远程 HTTPS git 凭据用户名；仅 CLI 传入，不写入仓库/用户级配置、不新增可信配置键；经既有 `RemoteCredential` 同规则校验，空值/非法字符 exit 2；仅通用 HTTPS Git URL（无 host 白名单），`ssh://`/`git@`/`git://`/`http://` 前置 exit 2 |
| `--proxy` / `--no-proxy` / `--ca-bundle` | 环境或配置 | 代理与自定义 CA（当前用户级配置不保存网络键）：识别 `HTTP_PROXY`/`HTTPS_PROXY`/`ALL_PROXY`/`NO_PROXY`（大小写均支持、小写优先，loopback 默认直连），`--proxy/--no-proxy` 覆盖环境；`--ca-bundle`/`MOONWIKI_CA_BUNDLE` 将自定义 CA 与系统 PEM 根合并追加（不替换；系统根导出不可用时仅保留自定义路径） |
| `--allow-insecure-http` | 关 | 显式允许对非 loopback 明文 `http://` 发送 bearer 凭据；默认拒绝（exit 2）；loopback `http://` 始终允许；带凭据的明文请求在 stderr 告警 |
| `--source-links <relative\|remote\|none>` | `relative` | 引用链接形式；`remote` 需显式 `--source-base <http(s) URL>` 与已解析 commit |
| `--min-source-citation-ratio <0..1>` | 0.6 | 源码引用占比质量阈值；0 禁用；仓库配置只能提高到 ≥0.60；默认告警，`--strict-quality`/`validate --strict` 才阻断 |
| `--thin-max-files` / `--thin-max-bytes` | 1 / 4096 | thin 包阈值（0..8 / 4096..65536） |
| `--index <dir>` | `.moonwiki/index` | 索引输出目录 |
| `--embed` | 关 | v0.1 确定性拒绝（exit 2，ADR-001） |
| `--dry-run` / `--force` / `--no-cache` / `--json` / `--no-progress` / `--verbose` | 关闭 | 计划预估 / 覆盖人工修改与旧协议门 / 传入后同时关闭用户级模型响应缓存与确定性编译缓存（缓存默认开启，命中不重复计费）/ NDJSON 机器输出 / 关闭状态行 / 详细日志 |
| `--timeout-ms` / `--api-version` / `--deployment` | 默认 300000 / 默认 | 响应/头/生成超时（ms，1..600000）；优先级 CLI > 用户配置 `model.response_timeout_ms` > 默认 300000；连接/TLS 超时默认 15000 且不超过响应超时；非法值/越界 exit 2；启动行输出 effective timeout 与模型画像 |
| `--concurrency <n>` | 1（串行） | opt-in 模型页并发：仅 `--generator llm`；1 保持串行且字节/事件顺序不变，2..4 启用原生隔离 worker，>4 夹到 4，非法/≤0 exit 2；父进程保持计划/DAG/预算账本/事件/发布权威，单页失败隔离，取消/崩溃/超时/无 usage 记 unknown；可随时回退 `--concurrency 1`（ADR-029/038） |
| `--reasoning-effort <level>` | 模型画像校准值（`glm-5.3-flash` 为 `low`）或省略 | `generate`/`update` 显式 OpenAI 兼容推理强度：`none`/`minimal`/`low`/`medium`/`high`，其他取值 exit 2；显式 CLI > 校准模型画像默认；仅 OpenAI 兼容 provider 发送，其他 provider 忽略；不进仓库配置/六个可信 `model.*` 键（ADR-043/047） |

### 6.3 使用示例

```bash
# 初始化安全配置模板与价格表模板
mw init

# 配置用户级可信模型（只保存凭据变量名）
mw config set --user model.provider openai-compatible
mw config set --user model.model deepseek-chat
mw config set --user model.base_url https://api.deepseek.com
mw config set --user model.token_env DEEPSEEK_API_KEY
export DEEPSEEK_API_KEY=***

# 公开仓库，默认中文，多页输出
mw generate https://github.com/owner/repo

# 本地目录 / 非 Git 本地目录（确定性快照，无 commit）
mw generate ./local-repo

# 先看页面计划与估算，不调用模型
mw generate https://github.com/owner/repo --dry-run

# Monorepo：自动选包，非交互环境允许部分覆盖
mw generate https://gitlab.com/org/mono --scope auto --allow-partial

# 只生成指定包，输出英文，限制 12 页
mw generate https://gitlab.com/org/mono --scope packages:"packages/api/**" --lang en --max-pages 12

# 单文件输出
mw generate . --single-file

# 代码变更后增量更新 / 真实增量范围
mw update .
mw generate . --scope changed

# 校验与严格校验
mw validate
mw validate --strict --min-source-citation-ratio 0.6

# 预构建索引搜索
mw search "请求如何进入 handler" --json

# 只读 MCP stdio Server（search/read/coverage；零模型零网络零写文件）
mw mcp
```

### 6.4 退出码

| 退出码 | 含义 |
|---|---|
| 0 | 成功 |
| 2 | 参数或配置错误（含 `--scope all` 缺 `--allow-large-repo`、`--scope changed` 缺可信旧 state、绝对/外部 `--out` 与 relative 冲突、`--embed`、`--output-format markdown`、旧协议 state 有人工修改且未 `--force`、`--source-links remote` 缺 base/commit、非法阈值、`--max-cost` 缺价格表、doctor blocking；`mw mcp` 未知标志/远程源/非法 `--out`/`--index`（ADR-065）；`mw init --ci` 未知模板/未知标志（ADR-066）；`mw mcp --workspace` 与位置 source/`--subdir`/`--out`/`--index` 冲突（ADR-067）；workspace 清单重复 id/path、越界/绝对路径、远程 URL、坏 TOML、缺必需键、空清单，`workspace search --limit` 非法，workspace coverage 无可聚合成员（ADR-067）；非 HTTPS 远程源协议（`ssh://`/`git@`/`git://`/`http://`）与非法/空 `--source-username`（ADR-069）） |
| 3 | 仓库访问失败（网络、权限、Token；含大部分 inventory 错误；本地 git plumbing 失败与未提交 HEAD/unborn HEAD 统一归此，不再报 exit 7） |
| 4 | 超出仓库限制，或显式范围/页数约束导致 Monorepo 规划收缩且未传 `--allow-partial`（auto 页数上限收缩与 `--dry-run` 预览不返回 4） |
| 5 | 超出成本/token 上限，已保留部分输出 |
| 6 | 严格校验失败（引用/渲染引用审计/链接/Mermaid/frontmatter/硬页面契约，或 `--strict-quality` 的完整性/源码占比门禁、`validate --strict`、validate 检测到 state 人工编辑/pending）；默认完整性/源码占比问题仅警告并发布（exit 0） |
| 7 | 模型调用失败且无法重试（含全部页面失败/全部被扣留）；非 Git 本地目录不再走 exit 7 |
| 8 | 内部错误（含发布事务锁被占用、取消、状态损坏、恢复要求全量重建 `FullRebuildRequired` fail-closed（保留现场/state）等） |

### 6.5 配置文件与信任域

信任优先级不是简单的“CLI > 环境 > 仓库 > 默认”，而是**先判断来源是否有权修改该字段**（ADR-006 / architecture §9.1）：

| 来源 | 允许设置 | 说明 |
|---|---|---|
| CLI flags | 全部参数，优先级最高 | 仓库配置不能放宽安全默认值 |
| 用户级可信配置 `~/.moonwiki/config.toml`（Windows `%USERPROFILE%\.moonwiki\config.toml`） | 仅 `model.provider` / `model.model` / `model.base_url` / `model.token_env` / `model.max_output_tokens` / `model.response_timeout_ms` | 由 `mw config [list\|get\|set] --user` 读写；只保存 token 环境变量名，拒绝 `sk-` 前缀或含空格值，不保存凭据值；`model.max_output_tokens` 声明 provider 真实输出上限（256..16384）；`model.response_timeout_ms` 声明响应/生成超时（1..600000 ms，默认 300000；显式 `--timeout-ms` 优先） |
| 仓库内 `.moonwiki.toml`（不可信输入） | 安全白名单键（见下） | `provider`/`model`/`base_url`/`api_key_env`/proxy/CA/pricing 等禁止键被忽略并告警；`mw config set` 写入被拒绝（exit 2）；严格 TOML 子集解析（单/双引号、完整转义、类型化数组、类型不符 `valid=false`+告警）；配置仍从当前工作目录 `./.moonwiki.toml` 读取，当 `<source>/.moonwiki.toml` 同时存在并会被忽略时 stderr 告警并说明生效文件 |
| 工作区清单 `.moonwiki-workspace.toml`（**已实现，ADR-067**；不可信输入） | 仅 `[[member]]` 的 `id`/`path` 与可选 `out`/`index` 安全键 | 与仓库 `.moonwiki.toml` 同信任级别；provider/model/base_url/token/凭据/网络/价格键被忽略并按 key 名告警且不回显值；重复 id/path、越界/绝对/远程路径、坏 TOML、缺键、空清单 exit 2；不引入新可信配置键，可信配置仍仅六个 `model.*` 键（ADR-067） |
| 用户维护价格表 `.moonwiki/pricing.toml`（独立可信文件，可显式 `--pricing-path`） | `[models."<model>"]` 的 `input_usd_per_million` / `output_usd_per_million` | 由 `mw config pricing init/set/list` 管理；仓库 `.moonwiki.toml` 中的 pricing 键永不接受 |
| 环境变量 | `model.token_env` 指定的模型凭据；`--token-env` / `--source-token-env` 指定的源凭据 | 只在内存使用，不进入 URL、argv、日志、缓存键或报告 |

仓库配置白名单（`mw config set` 可写；仓库只能收窄安全范围或提高质量门槛）：

- `project.language`、`project.output`、`project.max_pages`
- `repository.include`、`repository.exclude`、`repository.max_files`、`repository.max_size_mib`（只能收窄上限）
- `monorepo.scope`、`monorepo.allow_partial`、`monorepo.max_deep_packages`（仓库侧 `scope=all` 被忽略并告警）
- `quality.require_citations`、`quality.require_mermaid_check`（不能由仓库关闭）、`quality.coverage_warn_below`、`quality.min_source_citation_ratio`（只能提高到 ≥0.60）
- `filters.exclude_tests`、`filters.exclude_fixtures`、`filters.exclude_archives`（默认 false，只能追加排除）
- `planner.thin_max_files`（0..8，默认 1）、`planner.thin_max_bytes`（4096..65536，默认 4096）

仓库安全配置示例（不包含模型/网络/凭据/价格键）：

```toml
[project]
language = "zh"
output = "wiki"
max_pages = "auto"

[repository]
include = []
exclude = ["vendor/**", "dist/**", "node_modules/**"]
max_size_mib = 1024
max_files = 50000

[monorepo]
scope = "auto"
max_deep_packages = 8
allow_partial = false

[quality]
require_citations = true
require_mermaid_check = true
coverage_warn_below = 0.9
min_source_citation_ratio = 0.6

[planner]
thin_max_files = 1
thin_max_bytes = 4096
```

价格表模板（独立文件，用户按账单维护；MoonWiki 不内置、不保证任何模型价格）：

```toml
[models."<model-name>"]
input_usd_per_million = 0.0
output_usd_per_million = 0.0
```

- 未配置价格表时，`report.json` 仍记录 token，但不输出美元金额；传 `--max-cost` 且缺对应模型价格行时 exit 2。
- 仓库配置的完整键/值域与优先级实现以 [operations-and-release.md](operations-and-release.md) §2 与源码为准；CLI 显式值优先。

### 6.6 分发与安装

- 预编译单二进制平台：**Windows x86_64、Linux x86_64、macOS arm64**；macOS Intel（x86_64）因官方 MoonBit 工具链暂不支持 `Darwin x86_64` 不提供产物（ADR-007），待上游支持后恢复。
- 发布归档附 `SHA256SUMS`，由 `scripts/release.mbtx` 构建/校验/干净环境验证；不做代码签名/notarization，不声明 bit-for-bit 可复现构建。
- Mooncakes 全局安装：`moon install hnlyxiaobing/moonwiki/src/mw`（唯一产品可执行入口 `src/mw`，产物名 `mw`）。
- 作为库依赖：`moon add hnlyxiaobing/moonwiki`。
- 包管理器分发（Homebrew / Scoop / Winget）为 v0.2 评估项；不自动上传发布，`moon publish` / tag / GitHub Release 需人工授权（发布状态见 project-status）。

---

## 7. 生成流水线

```text
解析输入（远程 URL / 本地 Git / 非 Git 本地目录，可带 subdir）
  → 快照与清单（过滤、路径安全、敏感路径识别、哈希）
  → 包图（清单识别、依赖边、入口、角色分类）
  → 页面计划（范围/页数上限、可选的 ADR-023 编辑规划候选选择、DocKind、树布局、厚包拆页、thin、排除包索引）
  → 页面上下文（按页作用域选择证据 + 结构排序 + 多样性 + 系统图锚点入池）
  → 模型生成（唯一 PageJson 协议；系统合成页不调用模型）
  → 模板/渲染（固定页内结构 + 系统图注入 + 系统 frontmatter 与引用链接）
  → 校验门禁（links / references / mermaid / frontmatter / contract）
  → 渲染引用审计（validate_rendered_citations）
  → 源码引用占比门禁（聚合判定）
  → 发布事务（页面、IR 侧车、导航/索引、report/coverage/scope、索引与 BM25；state 最后提交）
```

### 7.1 关键设计

1. **确定性控制面**：页面集合、顺序、树路径、模板章节、系统图数据来源与预算由代码决定；模型只写已确定章节的正文。ADR-023 的 `--planning llm` 只允许模型对系统候选 unit 做 include/merge/omit 提议，校验/展开/收缩/索引/可见性仍由代码决定并可回退确定性。
2. **证据与引用白名单**：模型只能引用系统提供的 `evidence_id`；系统映射真实路径/行号并渲染可核对引用，写前与产物级双重审计。
3. **证据作用域与分层摘要**：按页作用域选择证据限流 BM25 打分；跨页合成摘要只使用系统可验证的结构化信息（ADR-018），不传播模型自由正文。
4. **成本前置与预算账目**：`--dry-run` 估算；每次模型尝试先 `reserve(worst_case)` 后 `settle(actual)`；失败/取消无 usage 记 `unknown`，不静默当 0；per-run ledger 无全局单例。
5. **失败可恢复与明确扣留**：单页失败不拖垮任务；违反契约/引用审计/截断的页面扣留为占位并记录诊断；不发布坏引用或坏图。
6. **事务化发布**：staging + journal + temp/fsync/rename + 恢复备份，最后写 state terminal marker；有限保证无半文件、可恢复、最终自洽，不宣称跨平台多文件原子可见性。
7. **增量正确性**：manifest / generation_fingerprint / 内容哈希是最终依据，`git diff` 仅作加速；无变化 0 次模型调用的严格定义见 §11.2。
8. **提示词与解析契约同源（ADR-024）**：10 种 block 的 closed key set 由唯一字段表同时驱动严格解析器与提示词字段指南；`paragraph` 只接受 `type,text`，恢复入口仅把精确“paragraph + 非空合法 evidence_ids 字符串数组”规范化为 `claim(fact)` 并记 `schema-normalized` warning；`--lang` 进入 style constraint 与章节标题；`malformed-json` 输出固定类别 + schema 字段名的内容无关诊断并用于定向修正。

---

## 8. 输出契约

### 8.1 页面 frontmatter

系统为每个发布页面注入固定 9 字段：`title`、`slug`、`order`、`generated_at`、`commit`、`model`、`language`、`confidence`、`sources`。

- 模型不能覆盖 frontmatter；`sources` 由实际接受的 evidence 去重排序生成。
- `commit`：有 commit（remote 解析后的 commit 或本地 Git 仓库解析的 HEAD）写 commit；非 Git 本地目录/无 commit 快照写 `local-directory-no-commit`（不伪造 commit，ADR-015/ADR-031）。
- `generated_at`：为保证产物确定性，当前固定为 `1970-01-01T00:00:00Z` 占位（不是实际生成时间；真实耗时只在终端状态行/运行事件中呈现）。

### 8.2 引用规范

- 事实性结论必须来源于已接受的 `evidence_id`；模型不得直接制造路径、行号、HTML、`javascript:` 链接或远程图片。
- 页面正文由系统渲染为可核对引用：`[path:Lstart-Lend](href)`；每个带证据的 block 都有可见来源行（`claim`/`callout` 行内引用；mermaid/table/code/list/citation 输出对应来源行），页首/节末来源为聚合副本。
- `href` 模式：`relative`（默认，按实际 `--out` 深度计算相对前缀）、`remote`（需已解析 commit 与显式可信 `--source-base`；不自动读取仓库 origin）、`none`（保留 `path:Lx-Ly` 文本）。
- 每页至少引用 5 个不同源文件；页面可用证据池天然不足 5 个时按可用数豁免并记录，不为数量伪造引用。
- 无法确认的内容必须显式标注（如 `claim.kind=inference`，渲染为推断说明）。
- 渲染后引用审计检查 4 类 blocking code：`citation_missing`、`citation_line_missing`、`citation_mismatch`、`citation_id_leaked`；`mw validate` 与 `--strict` 复跑同一契约。生成路径在渲染前先做纯函数白名单裸引用归一化（`normalize_whitelisted_bare_citations`：只把白名单内裸 `evidence_id`/裸 `#L` 锚点改写为标准 Markdown 引用并合并 `evidence_ids`，非白名单/不可解析 token 不改写、继续由未放宽的审计拦截；`mw validate` 只审计不归一化）；证据池选择在 `top_k`/`max_chars` 预算内以确定性多样性补足源码路径证据（`ensure_source_code_diversity`），门禁阈值不变。
- 源码引用占比质量阈值：默认 60%，仅聚合包身份页（Overview/Architecture/Layer/Module/Flow/Api），文档信号页/纯文档作用域/有效引用 <10 豁免；阈值可由 CLI `--min-source-citation-ratio` 设置，仓库配置只能提高到 ≥0.60；未达阈值默认在 generate/update 记录 `quality warning: citation_source_ratio_low ...` 并发布已接受页面，`--strict-quality` 才 exit 6 不发布，`validate --strict` 同口径 exit 6；不得伪造引用达标。
- 信任与完整性分级（ADR-022）：引用/证据审计、链接、Mermaid、frontmatter、页面结构/占位空壳为硬门禁（逐页扣留）；字数/逐章字数/来源数/图表数不足为完整性软质量（默认警告并发布，`--strict-quality` 阻断）。`FinishReason::Length` 与非法/阻断输出最多做有界自适应恢复（升级或 compact、每页 3 回合内最多两次定向修正，ADR-059），仍失败才扣留。
- compact 有效完整性契约（ADR-027）：当授予的输出预算低于完整页面契约的 token 需求（compact）时，提示词、生成门禁与 `mw validate --strict` 共用同一确定性有效字数下限：`min(完整下限, max(预算扣除结构开销后可容纳的正文字数, 完整下限 × 50%))`（中文 Architecture 在 8192 预算下为 5792 chars；en Architecture 与中文 Module 在 8192 下仍为完整 8000/4000 chars）。实际生效的 compact 下限仅在确实降低合同时持久化到 `.moonwiki/state.json` 逐页 `compact_min_chars`；旧 state/完整预算仍按完整契约判定，信任硬门禁不变。
- 契约对齐与受限恢复（ADR-024）：块字段契约单一真源（提示词、`PAGE_IR_SCHEMA`、严格解析器一致）；严格入口仍拒绝任何未知字段，恢复入口仅将“`paragraph` 且额外字段恰为非空合法字符串数组 `evidence_ids`、`text` 合法”确定性规范化为 `claim(kind=fact)`（保留 text/ids，记 `schema-normalized` warning，仍走白名单校验），空/非法 ids 或其他额外字段仍拒绝；解析诊断只含固定类别 + schema 字段名，不回显模型文本。ADR-022 的预算估算系数、unknown 回退、compact/advisory 与长度阈值均不变（复跑后再评估是否另立校准）。

### 8.3 Mermaid 规范

- 图必须放在 `mermaid` block/```mermaid 代码块中；v0.1 支持五类图：`flowchart`、`sequenceDiagram`、`classDiagram`、`stateDiagram`、`erDiagram`。
- 使用安全 AST 与确定性序列化；禁止 `click`、`init` 指令、回调、`href`、任意 HTML。
- 系统图（C2）由系统依赖/文件图构造并绑定真实 chunk 证据，注入固定锚定章节；Architecture 缺少带证据系统图会被 `contract_missing_system_diagram` 阻断；模型图保留为补充图且必须带 `evidence_id`。
- 校验失败：仅 Mermaid 源非法时做一次单图降级（文字 callout + warning），其余契约不满足则扣留页面；不输出坏图。
- 发出的图必须通过内部安全子集校验（目标 100%）；官方 `mermaid.parse` 对拍作为 CI 验证方案，真实模型输出上的误报/漏报仍 `unverified`。

### 8.4 检索索引契约（schema v1）

`chunks.jsonl` 每行至少包含：

```json
{
  "schema_version": 1,
  "id": "src/auth/login.ts#L42-L78",
  "path": "src/auth/login.ts",
  "start_line": 42,
  "end_line": 78,
  "language": "typescript",
  "kind": "code",
  "heading_path": ["Authentication", "Login"],
  "content_hash": "sha256:...",
  "text": "..."
}
```

`manifest.json` 至少包含：`schema_version`、`repo_url`（去凭据）、`commit`（或无 commit 原因）、`generated_at`、`file_count`、`chunk_count`、`languages`、`index_mode`（v0.1 为 `bm25`）、`complete`、`bm25_index`（版本/完整性/文件）、`skipped_files/skipped_reasons`、`commit_reason`。

- 兼容性承诺：schema v1 内新增字段不破坏旧消费者；破坏性变更升级 major；公开字段契约与机器可读 schema 见 [artifact-contracts.md](artifact-contracts.md) 与 [schemas/artifacts.schema.json](schemas/artifacts.schema.json)（ADR-070）；内部 BM25 保持私有确定性物理格式（format_version 1），不迁移 SQLite/外部检索库。
- 预构建 BM25（私有物理格式，可演进）：`index/bm25/manifest.json` 记录格式/版本/token policy/完整性摘要/`complete`，`docs.jsonl` 与 `postings.jsonl` 确定性排序、无时间戳/随机；随发布事务原子写入。
- `mw search` 优先预构建索引，缺失/损坏/不兼容时 warning 并回退内存重建；`--json` 保留摘要（`hits` 数值、`index_chunk_count`、`partial`）并 additive 输出 `hit_details`（id/path/行号/score/heading_path/snippet/text/content_hash/symbol）、`index_source`、`warnings`。`symbol` 在查询时由 `heading_path`/文本按既有 `Chunk::symbol` 规则推导（`symbol_from_parts`），不改 `chunks.jsonl`/`manifest.json`/`bm25` 格式字节或 `content_digest`，无需重建索引；查询时默认使用确定性 `field_code` 字段/精确匹配加权排序（路径/标题/精确路径/符号声明/精确短语；历史 `baseline`/`path-code` profile 仅诊断保留，索引字节不变，ADR-076）；workspace/MCP `hit_details` 同步同源字段。
- `index rebuild` 只重建 chunks/manifest/bm25，不调用模型、不推进页面状态；`--embed` 在 v0.1 被拒绝。

### 8.5 报告契约

`report.json` 至少包含：

- `schema_version`、工具版本、模型、provider、语言、commit/snapshot/commit_reason；
- 页面计划与实际页面结果（`page_outcomes`、evidence 摘要、失败/扣留原因）；additive `pages.manual_edit_preserved` 记录人工修改被保留的 page id（排序去重，非空时出现；ADR-032）；非 `llm` 生成器 additive 输出 `generation`（`generator`/`slot_schema_version`/`deterministic_fact_ratio_bps`/`pages.{generated,slot_fallback,failed,pending}`）与 `pages[].slot_fallback`（排序去重 id，非空时出现；均不入 report_hash，llm 报告字节不变；ADR-033）；
- 各阶段计时语义（ADR-028）：`report.json` 是确定性内容产物，不含墙钟时间/阶段耗时；真实耗时与逐次调用延迟由带 CLI 注入 `ts` 的事件流及 ledger v2（performance/attempts）提供，`generated_at` 保持确定性占位；
- token 用量与估算费用、`usage_accounting`（committed/estimated/unknown 及 unknown 尝试统计）；
- 校验结果（links/references/mermaid/frontmatter/contract 与审计计数）、警告与错误/警告分组；
- 覆盖率（eligible/analyzed/skipped/skipped_reasons/uncovered/indexed/documented）及 ADR-028 显式比例 `analyzed_ratio_bps`（analyzed/eligible，代码文件覆盖率）、`indexed_ratio_bps`（indexed/eligible）、`documented_ratio_bps`（documented/eligible，对应 `quality.coverage_warn_below`）；分母均为 eligible，不得混用；
- 范围与可见性（`scope_contracted`、`deep_packages/thin_packages/listed_packages`、`package_visibility`）；
- 源码引用占比门禁（`citation_quality.gate`）、符号/引用图统计（`symbols`）、敏感扫描聚合（`sensitive_scan`）、`legacy_layout_detected`、`partial`/`cost_capped`。
- ADR-023 additive `editorial_planning`（仅 `--planning llm` 时出现，deterministic 报告字节/hash 不变；不计入 `report_hash`）：`outcome`（accepted/fallback/reused/skipped）、prompt/structure/proposal 哈希、候选/展示/选择/合并/省略/拒绝计数、`fallback_reason`、advisory `suggested_page_count` 与 planner input/output token 用量；不含模型原文/路径。

确定性约束：JSON/JSONL 使用 UTF-8、LF、稳定键序与稳定集合顺序；报告哈希不包含时间戳、run ID、事件顺序或估算费用；报告不包含凭据；逐条敏感命中明细不进入报告/终端/事件，仅保留聚合计数。**当前未在报告中携带真实生成时间/阶段耗时**（ADR-028：这是确定性产物语义而非缺陷；真实耗时只在事件流与 ledger v2 中，见 §8.1 与 project-status）。

---

## 9. 质量与成功标准

### 9.1 成功标准：选择“超越”档

主基准：**10 万行代码仓库、冷启动全量生成**。

| 指标 | 目标 |
|---|---|
| 全量生成时间 | p50 ≤ 10 分钟；p95 ≤ 15 分钟 |
| 页面数 | 10–18 页 |
| 文档质量分（CodeWikiBench 口径） | ≥ 70 / 100 |
| 单仓库成本 | ≤ $3（按用户维护的价格表计算） |
| 增量更新时间（变更 ≤5%） | ≤ 2 分钟 |
| 无变更重跑 | 0 次生成模型调用（严格定义见 §11.2） |
| 引用定位有效率 | 100%（路径、行号、快照、证据 ID 有效；实现已做产物级审计） |
| 断言支持度 | 独立 judge + 人工抽样判断证据是否支持文字；单独报告，不被定位率替代（2026-12-23 真实 judge S/M/L 抽样 0.971–1.0；2026-12-25 R3 `support-judge-v2`：S deepseek 0.9810 / GLM `low` 0.9481（非劣过，margin 0.05）、M deepseek 0.9880 / GLM `low` 1.0（非劣过）；R4：S 0.9882/0.9516、M 0.9870/0.9741（均非劣过）；**人工抽样未执行，仍 `unverified`**） |
| Mermaid 校验通过率 | 发出的图内部校验 100% |
| 正文证据引用覆盖率（指标定义，非 ≥90% 承载项） | `analyzed / eligible`（`analyzed_ratio_bps`）保持原定义：被至少一个成功页 evidence 引用的 eligible 文件比例；另报 indexed/documented/package_visibility，不得混用口径（ADR-042） |
| 代码图分析覆盖率（≥90% 目标承载项，ADR-042） | 目标：`graph_analyzed / eligible_code ≥ 90%`（`eligible_code` 为代码类 eligible 文件；**不得用已支持语言子集 `eligible_supported_code` 充当达标分母**）。同时公开 `eligible` / `eligible_code` / `eligible_supported_code` 三个分母计数与既有 `graph_analyzed_ratio_bps`（后者分母仍为全 `eligible`，含非代码文件）；新增字段 `eligible_code`/`eligible_supported_code`/`graph_analyzed_code_ratio_bps` 已 additive 落地于 `coverage.json` 与 `coverage.md`（不进 `report.json` 哈希负载与 `report_hash`，未附加时不输出）；离线 deterministic 与大仓复验已达标（S pinia 98.85%、M supabase-js 95.43%、typer 99.08%、etcd 94.13%、dubbo 99.90%、vite 99.43%、solid 96.96%、trpc 98.90%、moby 98.38%），R3 真实模型 S 98.85%/M 95.43%；L 真实模型与更多语言大仓仍 `unverified`（ADR-042/048/057）；符号支持族为 MoonBit/JS/TS/Go/Python/Java/Vue SFC（`.vue` 仅 `<script>`/`<script setup>` 块，ADR-051/053 子集不改变 `eligible_code` 分母定义） |

辅助规模档位（工程约束）：

| 规模 | 全量时间 | 页面数 | 质量分 | 成本 |
|---|---|---|---|---|
| 1 万行 | ≤2 分钟 | 6–10 | ≥70 | ≤$0.50 |
| 10 万行 | ≤10 分钟 | 10–18 | ≥70 | ≤$3 |
| 50 万行 | ≤30 分钟 | 15–25 | ≥68 | ≤$8 |
| 100 万行以上 | 允许显式范围收缩 | 15–25 | ≥65 | ≤$10 |

> **验证状态（必须如实表述）**：2026-12-23 已执行授权 Phase 2 真实模型/网络单样本（S/M/L、L3 judge、AC-1/4、最小 G-MODEL）并记入 ledger，但上述目标**未全部达标**：S/M/L 墙钟（619.5/1677.4/3977.6s）、M 9 页/L 11 页、M strict validate（source ratio 4975bps）与 analyzed/eligible 覆盖率（27.84%/19.52%/9.34%）未达；其中 27.84%/19.52%/9.34% 是旧 `analyzed/eligible`（正文证据引用）口径的历史实测，按 ADR-042 保留为历史证据、不与新 `graph_analyzed/eligible_code` 目标直接等同比较。2026-12-25 R3 授权 S/M 四臂复测（ledger 80–83，1,052,091/2,000,000 tokens）`--summarize` exit 3、58/59 硬门过：S/M rubric 77.22/75.68/79.0/73.64、support 非劣全过（0.9481 vs 0.9810；1.0 vs 0.9880）、源码占比 82.37%/72.48%/84.70%/74.81%、coverage `graph_analyzed/eligible_code` 9885/9543 bps、四轮 `cost_capped=false`；唯一失败为 S GLM `packages/size-check` failed_pages=1（invalid-references 后修复回合 malformed-json，单次修复上限，ADR-059 改为 3 回合内最多两次定向修正）。R4（2026-12-25，ADR-059 修复后，后续 5M 授权支出，ledger 84–87，1,085,525/2,000,000 tokens）`--summarize` **exit 0、59/59 硬门全过**：S rubric 78.25/78.25、support 0.9882/0.9516、源码占比 8243/8077 bps、coverage 9885 bps；M rubric 74.7727/77.5、support 0.9870/0.9741、源码 7406/7182 bps、coverage 9543 bps；accepted 10/10/11/11、failed 0、`cost_capped=false`；墙钟 R3 S 112.8/440.8s、M 115.5/375.8s，R4 S 267.2/366.2s、M 250.5/375.4s（S GLM 均超 120s 观察目标）；成本仅价格表估算（`cost_status=estimated`），真实账单、人工抽样、repowiki 对比、AC-2/5/10 真实环境与扩展 G-MODEL 仍 `unverified`。离线契约/门禁/基准与真实复跑是不同证据层级，不得用离线结果或有限样本宣称全面达标。详见 [project-status.md](project-status.md) §4/§6。

### 9.2 基准方法

固定基准仓库集（S：约 1 万行 TS/Python；M：约 10 万行 TS + Python 各一个；L：约 50 万行 Go/Java）。每个仓库记录：冷启动全量时间、页面数、引用定位有效率、断言支持度、覆盖率、token 与成本、rubric 得分、`update` 在 1%/5%/20% 变更下的时间与成本、无变更重跑调用次数、失败/扣留率。

对比基线（仅用于目标设定，不代表 MoonWiki 实测）：deepwiki-open 平均 50.05（最佳 65.12）；官方 DeepWiki 64.06（2026-09 复跑 65.06）；CodeWiki 68.79（复跑 69.79）。MoonWiki 最终得分必须使用同一 rubric/judge/commit/配置实测，并报告中位数与方差；无法实测时标注 `unverified`。

### 9.3 验收场景

| 编号 | 场景 | 通过条件 |
|---|---|---|
| AC-1 | 公开 GitHub 仓库生成 | 多页 Wiki、导航、报告；引用与 Mermaid 校验通过 |
| AC-2 | 私有仓库生成 | Token 不泄露；生成成功；日志脱敏 |
| AC-3 | 单文件模式 | `wiki.md` 包含目录、全部已接受页面、引用、Mermaid |
| AC-4 | 增量更新 | 无变更 0 次模型调用；人工修改页面不被覆盖并标记需复核 |
| AC-5 | 成本上限 | 超限时优雅停止，保留已完成页面，退出码 5 |
| AC-6 | 检索索引 | `chunks.jsonl` 字段完整；`mw search` 可命中（含预构建索引路径） |
| AC-7 | 质量校验 | 伪造引用/坏 Mermaid/违反页面契约被 `validate` 或生成门禁拦截 |
| AC-8 | 跨平台 | Windows/Linux x86_64、macOS arm64 可构建运行（macOS Intel 不提供，见 §6.6） |
| AC-9 | VS Code 插件 | 命令面板可生成/更新/打开 Wiki、零模型只读检索并在工作区边界内跳转源码行，错误可见；可离线打 VSIX 并安装到真实类 VS Code 编辑器（**v0.2**；检索命令 ADR-073，打包分发 ADR-074；Marketplace 上架非目标） |
| AC-10 | 企业网络 | 环境 `HTTP(S)_PROXY/ALL_PROXY/NO_PROXY`（小写优先、loopback 直连）与 `--proxy/--no-proxy`；`--ca-bundle`/`MOONWIKI_CA_BUNDLE` 与系统 PEM 根合并追加；非 loopback 明文 HTTP bearer 默认拒绝（`--allow-insecure-http` 显式 opt-in、loopback 允许、明文带凭据告警）；凭据不泄露（真实网络分支 `unverified`） |
| AC-11 | MCP Server（**已实现**，ADR-065） | `mw mcp` stdio JSON-RPC 2.0：协议握手与版本协商（`2024-11-05`/`2025-03-26`/`2025-06-18`，未知回最新）、`search`/`read`/`coverage` 三工具调用与错误码（-32700/-32600/-32601/-32602，工具失败 `isError=true`）、通知不回包、不支持批量数组；路径安全（拒绝 `..` 逃逸/绝对路径/反斜杠/`.moonwiki/**`/`.git/**`/未索引路径，并以 realpath 规范化包含性拒绝 symlink/junction/前缀兄弟逃逸；2 MiB 上限在解码前有界读取）；stdout 只允许协议消息且逐行 flush；零写文件、零模型、零网络；离线协议/工具/一致性测试与真实 native 管道冒烟通过（见 project-status §4） |
| AC-12 | CI 模板（**已实现**，ADR-066） | `mw init --ci github\|gitlab\|github-refresh\|gitlab-refresh` 离线黄金断言：未知值/标志 exit 2、无参数行为不变、幂等不覆盖已有文件并报告 skipped；模板按 `CLI_VERSION` 渲染 Release 归档名与 `SHA256SUMS` 校验（`sha256sum -c SHA256SUMS --ignore-missing`，与 `scripts/release.mbtx` 一致）；校验模板零凭据/无 `secrets.`/无 `sk-` 且运行 `mw validate --strict --out wiki`；刷新模板凭据只经 CI secret→环境变量名 `--token-env MOONWIKI_TOKEN`，job token 经临时 700 `GIT_ASKPASS`+`GIT_TERMINAL_PROMPT=0` 推送且 token 不进 URL/argv/config，提交含 `.moonwiki/ir`；真实远程 CI 运行 `unverified` |
| AC-13 | 多仓库工作区（**已实现**，ADR-067） | 工作区配置不可信（忽略 provider/凭据键并按 key 名告警且不回显值；不新增可信配置键；成员 `.moonwiki.toml` 自身收窄生效）；重复 id/path、越界/绝对路径、坏 TOML、远程 URL、缺必需键 exit 2；聚合检索排序（score 降序，member id/path/start_line 升序）与 limit（1..50）确定性、两次运行逐字节一致，hits 带 `member`；覆盖率聚合由 core 纯函数计数求和并按聚合和重算比例，严格沿用 ADR-042 `graph_analyzed/eligible_code` 分母（严禁用 `eligible_supported_code` 充当 ≥90% 分母，缺 `eligible_code` 时省略该比例并告警），显式列 included/missing 成员；缺失成员/索引/wiki 告警 partial 不整体失败；`mw mcp --workspace` 的 `search`/`coverage`/`read(member)` 白名单与逃逸拒绝；成员身份仅 id/自身产物，不产生全局 commit、不改 state v1、不读内部 state、零写文件、零模型、零网络；门禁 PASS 且测试数只增不减 |

---

## 10. 模型、成本与隐私

### 10.1 模型接入

| Provider | 状态 | 说明 |
|---|---|---|
| OpenAI-compatible | 默认支持 | 自定义 `base_url`，兼容 OpenAI、DeepSeek、Qwen、OpenRouter、LiteLLM 等 |
| Anthropic | 支持（适配器） | 原生 Messages API |
| Google Gemini | 支持（适配器） | 原生 API |
| Ollama | 支持（适配器） | 本地/离线 |
| Azure OpenAI | 支持（适配器，含 `--api-version`/`--deployment`） | 真实链路验证状态见 project-status §6；不再列入 v0.2 待做 |
| AWS Bedrock | 暂缓（ADR-045） | 未实现；无明确 AWS 使用需求与凭据环境前不列入下一功能包必达项，需要时另立 ADR 提前 |

- `mw init` 询问 provider 与 model 并写入安全模板；**不预置隐式默认模型**。
- 固定温度模型（`kimi-k3.1-pro`）的请求省略 `temperature` 字段；其余模型仍发送 `0.0`（profile 温度能力元数据 `Configurable|Omitted`，ADR-078）。
- 提供 `fast`、`balanced`、`quality`、`local` 四个模板作为建议映射，模型名由用户确认写入用户级配置。
- `--model` 始终可覆盖配置；模型可用性、上下文窗口、价格由使用者负责。

### 10.2 成本控制

- `--dry-run` 预估输入/输出 token；配置价格表后给出估算费用。
- 硬上限二选一或同时使用：`--max-tokens`（不依赖价格表）与 `--max-cost`（依赖 `.moonwiki/pricing.toml`；缺表/缺模型价格行 exit 2）。
- 达到上限 80% 告警，100% 停止，保留已完成页面并写报告；退出码 5。
- `--max-cost` 是按用户价格表与本地 usage 计算的**估算硬限制**，不是 provider 真实账单保证（SPEC-8）。
- 失败/取消无 usage 的尝试记入 `usage_accounting.unknown_*`，不静默当 0；当前 per-run ledger 无全局单例，不做跨 `update` 隐式累计账本（属于后续优化项）。
- 输出能力与恢复（ADR-022）：未知 provider 输出上限不当作 2048 硬上限；用户可在可信用户配置声明 `model.max_output_tokens`（256..16384）。每页自适应恢复尝试同样先 reserve/settle 并计入运行 token 总量，默认最多 3 个自适应回合。compact 预算下的有效完整性下限与 `validate --strict` 同口径（ADR-027），不改变未知能力回退与恢复回合数。compact 同预算盲重试治理与 attempt 单调编号（ADR-050）：`FinishReason::Length` 按推理占比三分流——`reasoning_tokens` 已知且 >0 且 ≥ 输出预算 50% 时先在有裕度（无显式 `--max-output-tokens` 且 provider 上限更高）升预算一次，无裕度时至多一次推理预算指导重试（不切 compact 合同/下限、不发 `shorten prose`、预算不变），仍截断即扣留 `truncated-output`；`reasoning_tokens` 已知且 <50%（含 0，正文超预算已证实）或初始/当前预算已处于 compact（低于完整合同需求）时至多一次定向 compact 重试；`reasoning_tokens` 未上报且预算已满足完整合同又无升级裕度时禁止同预算盲 compact（记 warning 与处置提示、直接扣留 `truncated-output`）。页级真实模型调用的 `model.attempt`/`model.attempt.start`/`model.retry`/`model.failed` 事件 `attempt` 跨自适应回合与回合内 provider 重试从 1 单调递增（退避计数仍按轮内序号），缓存命中 `attempt=0` 且不消耗计数。
- 请求级预算预留（ADR-037）：每次模型 attempt 的 `reserve(worst_case)` 按实际构造 prompt 字符数估算（`chars/4 + 64` 安全余量）加请求输出 token 上限计算，不直接使用 planner 的整包字节代理估算；planner 估算仅用于规划/收缩/排序。失败/取消无 usage 仍按该请求级预留记 `unknown_*`。
- 规划收缩与推理/截断治理（ADR-043/047/048；均已离线实现，⑤compact 细则由 ADR-050 落地）：①规划预算/收缩/拆页估算改用 `estimate_bounded_page_tokens`——`scope_bytes` 先按页上下文选择器字符预算夹紧（Architecture 48,000、其余 40,000）再乘 kind token 倍率与 `bytes_per_token` 向上取整，治理整包子树字节代理导致的 `cost_capped` 误收缩（拆分子页按其实际证据作用域计字节）；attempt 级 `reserve` 仍为请求级 prompt 估算不变。②provider 推理/输出参数由 platform `OpenAiConfig` builder 承载（`with_reasoning_effort`/`with_max_completion_tokens`/`with_thinking_type`/`with_on_reasoning_tokens`；`max_completion_tokens` 与 `max_tokens` 互斥替换、`thinking.type` 仅显式 opt-in 绝不默认发 `disabled`，后两者目前为 builder 级未接 CLI/可信配置键）；有效 `reasoning_effort` 解析顺序为显式设置（`--reasoning-effort` / `ProviderSettings::with_reasoning_effort`）> 校准模型画像默认（`glm-5.3-flash` 为 `low`）> 省略，仅 OpenAI 兼容 provider 发送，`api:spi@v2` 与 `ModelResponse`/`Usage` 不变。③`completion_tokens_details.reasoning_tokens` 经 adapter 非 SPI 回调进入 per-run `ReasoningTracker`（无全局单例）与 worker IPC additive `reasoning_tokens` 可选字段回父进程，写入 `model.attempt` 事件 KV、ledger 与 `report.json` 顶层 additive `reasoning_diagnostics`（`attempts_with_reasoning`/`total_reasoning_tokens`/`reasoning_truncated_attempts`，显式排除 `report_hash`，未附加时省略字段）；`reasoning_tokens` 是 `output_tokens` 子集，绝不加进 `settle`。④模型缓存身份纳入 `reasoning_effort`，缓存键主版本升 `moonwiki-model-cache-key@2`（旧 `@1` 条目按 miss 处理）。⑤compact 同预算盲重试治理与 `attempt` 单调编号已按 ADR-050 离线实现（规范条款见上“输出能力与恢复”，真实模型收益待授权复测验证）；非截断完整性 advisory 与 `--strict-quality` 规则不变。
- 超时与重试（ADR-037）：连接/TLS 超时默认 15000 ms、响应/头/生成超时默认 300000 ms（可由可信用户配置或 `--timeout-ms` 覆盖）；本地 deadline 超时不得以相同 timeout 原样重试，provider 408/429/5xx 保持退避重试；连续 3 次同类本地超时/上游协议/传输基础设施失败且尚无成功模型页时运行级熔断并输出聚合根因告警（含实际超时、模型名、建议修复），剩余页面不再调用模型。
- 模型页并发（ADR-029/038）：默认并发 1（串行、字节与事件顺序不变）；opt-in `--concurrency N`（上限 4，仅 `llm` 生成器）使用原生多进程 worker，worker 只执行同步 provider/HTTP 桥、不进入合成/确定性/编辑规划，凭据仅经继承环境变量与管道传递且不进 argv/文件/日志/缓存/报告；父进程保持计划/DAG/预算账本/事件 seq/发布事务权威，在途预留之和受上限约束，每次尝试在父进程 reserve/settle，worker 崩溃/超时/取消/无 usage 记 `unknown_*`，页面/报告/state 按 Plan 顺序确定性归并；失败隔离且不无限重派，可随时回退 `--concurrency 1`；已取得授权真实模型单样本对照（`glm-5.3-flash` 三包夹具：`--concurrency 1/2/4` 墙钟 1066.9s/743.7s/580.2s，c2/c4 4/4 accepted，c1 3/4 因截断 partial；单样本非统计结论），多模型/多仓库/更高并发统计与真实外网故障边界仍 `unverified`（ADR-039）。
- 编辑规划成本（ADR-023）：`--planning llm` 每次运行最多 1 次规划模型调用，同样先 reserve/settle、计入 `--max-tokens/--max-cost` 与 `usage_accounting.unknown_*`；预算不足/提供方失败回退确定性计划并告警；`--dry-run` 与 deterministic 模式不产生规划调用。
- 价格表由用户维护：`mw config pricing init` 生成模板、`set` 修改、`list` 查看；报告记录价格表来源与更新时间；MoonWiki 不内置价格数据。

### 10.3 隐私

- 默认只把页面选中的必要证据发送给模型，不发送整仓库。
- 发送前做敏感信息扫描（`.env`、私钥、Token、高熵字符串等）：命中则脱敏/跳过；结果只以确定性聚合计数记录在 `report.json` 的 `sensitive_scan`（策略标识、总数、按类别/按文件聚合），逐条命中明细不进入终端、警告、事件或报告。
- 支持 Ollama 完全离线；不上传遥测（不存在 `--telemetry`）。
- 日志默认脱敏，Token 只显示末四位；`--verbose` 下敏感扫描至多输出一行聚合统计。
- 凭据只经环境变量/显式配置变量名进入内存，不写入 URL、argv、日志、缓存、state 或 report。

---

## 11. 增量更新与缓存

### 11.1 状态文件

`.moonwiki/state.json`（schema v1）记录：

- `prompt_version`（当前协议 token `page-json@1+citation-render@1+structure@2`）、`generation_policy_hash`、`plan_hash`；
- 目标/当前 commit（非 Git 本地快照为 null + `commit_reason`）、`snapshot_id`、`last_complete_commit`、`complete`；
- 每个页面的状态/provenance：页面身份、`status`、`source_commit`、`last_generated_hash`、`observed_hash`、`generation_fingerprint`、`pending_regeneration`、`deps`、`summary_hash`（additive）；
- `citation_policy`（mode / output_dir_depth / remote_base 去凭据 / resolved_commit / min_source_citation_ratio_bps）；
- 可选 `generator`/`slot_schema_version`（仅非 `llm` 生成器写出；非 `llm` 页面生成指纹与 generation_policy_hash 包含 generator 与 slot schema 版本，模式变化按既有指纹/人工修改/`--force` 规则处理；llm state 字节不变；ADR-033）；
- `index_schema` 等确定性 provenance。

可提交的 state 只含确定性状态，不含绝对路径、Token、代理信息、PID、主机名、锁或 journal；`complete=false` 时不得把 commit 解释为所有页面均来自该 commit；损坏或未来 major 的 state 先报错并给出重建路径，不静默改写。

### 11.2 更新策略

1. 读取并校验 state；获取当前快照与 manifest；构造目标 PagePlan 与逐页 `generation_fingerprint`。
2. **正确性依据是旧/新 manifest 与内容哈希，`git diff` 仅在历史兼容时加速**；不会因 diff 漏报而跳过页面。无法可信比较（非祖先、旧 state 缺失/损坏、仓库替换）时退化为全量分析，不猜测增量。
3. 映射到受影响页面与模块；重命名、删除同时作用于模块归属、页面依赖、链接与索引；删除的计划页面列为 orphan，不自动删除用户文件；孤立页不留在新 SUMMARY 中。
4. 人工修改通过 `disk_hash != last_generated_hash` 判定：默认保留并标记 `needs_review` / `pending_regeneration`（控制台、报告 warnings、state），`mw validate` 失败时 exit 6 并提示 `mw update --force`；`--force` 才覆盖。保留页/占位页/失败页/pending 页在后续 update 继续对目标指纹求值，不永久跳过。
5. **无变更 0 次生成模型调用**的严格定义：快照相同、所有页面生成指纹相同、上次完整、无 pending/preserved-stale/placeholder，且现有产物与索引校验通过。模型、prompt、语言、证据或 schema 变化不属于“相同指纹”；仅失败/预算停止时可保留旧页并标记 stale，不能静默宣称最新。
6. 旧协议 state（`page-json@1+citation-render@1`、`page-json@1`、`markdown-fallback@1` 等）不会静默沿用：无人工修改自动全量重生成并告警；有人工修改未 `--force` 时在模型调用/写产物前 exit 2、保留旧内容与旧 state；`--force` 后重生成并写新 token。
7. `--scope changed` 在 `generate`/`update` 上路由到同一 state 驱动增量引擎；无变化 0 次模型调用；缺可信旧 state/无法可靠映射时 exit 2，不静默退化；输出固定为 `wiki`，不接受 `--single-file`/非默认 `--out`。
8. 旧扁平 `wiki/` 布局只告警并记录 `legacy_layout_detected`，不自动删除/迁移用户文件。
9. 模型的概要/流程等页面在受影响时仍按依赖语义重生成；系统合成页（其他模块索引）无模型调用。

### 11.3 缓存

- **已实现**：远程 Git 来源的 bare 缓存位于当前用户 OS 缓存目录（不在被分析仓库 checkout 内）；本地 Git 批量读取（G-BULK）为每次快照内的内存/对象缓存，非跨运行响应缓存。
- **已实现（模型响应缓存）**：真实 `generate`/`update`/`update --scope changed` 默认启用用户级模型响应缓存，位于用户 OS 缓存目录的 `moonwiki/model-cache`（不写入 `.moonwiki/cache/`）；`--no-cache` 可完全关闭，dry-run 不挂载缓存。实现遵循 architecture §7.3：完整身份键（provider/规范化 endpoint/模型 revision/完整 canonical request/schema/生成参数/脱敏策略与协议版本）、`put-if-absent` 不覆盖冲突、owner-only 权限、缓存根内拒绝 symlink/reparse 路径、缓存内容不可信（反序列化失败/版本不兼容/校验和不符按 miss + 固定 warning 回退）；缓存命中在预算预留前返回且 usage 归零（不重复计费），不改变安全策略、计划、索引算法或覆盖口径。hybrid 模式沿用该页面级缓存（完整 messages 变化自动失效），槽位级缓存未启用。
- **已实现（确定性编译缓存）**：`hybrid`/`deterministic` 对确定性底座编译结果使用独立内容键缓存（`PageFacts` 全字段+语言+槽位/结构/页面协议与键版本，任一变化自动失效；键仅含已净化事实），位于用户 OS 缓存目录 `moonwiki/deterministic-cache`，记录为严格 4 字段 JSON（schema_version/key/payload/checksum，单条上限 16 MiB，owner-only/put-if-absent）；命中后仍以 `PageIr::parse_json` 重解析并走完整 `process_page_output` 门禁；损坏/不兼容/不可用按固定 warning miss 并重新编译（不失败）；`--no-cache` 同时关闭模型缓存与确定性缓存。
- **未实现（目标，不得在文档/宣传中宣称已启用）**：embedding 缓存与向量索引均受 ADR-044 qrels 基线触发约束；条件触发后的目标为用户 OS 缓存目录 `moonwiki/embedding-cache` 与纯 MoonBit 二进制向量文件 `vectors.bin`（ADR-044 替代原规划名 `vectors.sqlite`，本地工作区落盘但不默认建议提交 git，缺失/损坏降级 `index_mode=bm25`+warning）。
- 若后续实现 embedding 缓存，必须与模型缓存同级保护（architecture §7.3 完整身份键、owner-only、损坏回退、`--no-cache` 关闭、不改变计划/索引/覆盖口径）。

---

## 12. 安全设计

| 风险 | 措施 |
|---|---|
| Token 泄露 | 只从环境变量读取（用户级配置只保存变量名）；不在命令行明文推荐；日志脱敏；输出/缓存/报告不写 Token |
| 仓库配置越权 | 仓库 `.moonwiki.toml` 作为不可信输入，仅接受安全白名单；provider/network/credential/pricing 字段被忽略并告警 |
| 路径穿越 | 输出路径、`--subdir`、slug 规范化校验；拒绝 `../`、绝对路径逃逸、Windows 保留名与冲突路径；计划与写出双重拒绝 |
| 恶意仓库内容 | 代码/README 视为不可信数据；系统提示声明忽略仓库指令；不执行仓库脚本/hooks/子模块递归/remote helper 任意协议 |
| Prompt 注入 | 证据放入数据围栏；不授予模型工具权限；输出仅允许严格 PageJson（未知字段/重复键/越界拒绝）；跨页摘要只使用系统结构化信息 |
| 模型伪造引用/HTML/Mermaid 指令 | `evidence_id` 白名单 + 严格渲染 + 产物级审计；Mermaid 安全 AST；坏内容扣留/降级，不发布 |
| 敏感信息进入模型 | 发送前扫描 `.env`、密钥、证书、高熵字符串；命中跳过/脱敏；逐条明细不落日志/事件 |
| 供应链 | 预编译二进制校验 SHA256；依赖锁定；发布流程需授权 |
| 资源耗尽 | 仓库大小/文件数/单文件/页面数/成本/超时均有上限；Git 批量读取有批大小/缓存上限与回退 |
| 错误输出 | 明确退出码与可操作建议，不吞错；诊断与警告走 stderr，机器事件走 stdout NDJSON |

### 12.1 企业网络与离线部署（v0.1 基线与 v0.2.x 边界）

采用方案 A：v0.1 支持**代理、自定义 CA、任意 OpenAI 兼容网关**。按 ADR-045，PAC/mTLS/NTLM/Kerberos 在当前里程碑只做 timeboxed spike 与可行性 ADR，**不在 v0.2.x 承诺交付**（模型列表自动发现亦未承诺）；`doctor` 默认保持纯离线。

- **代理**：识别 `HTTP_PROXY`/`HTTPS_PROXY`/`ALL_PROXY`/`NO_PROXY`（大小写均支持、小写优先，`NO_PROXY` 支持后缀/点前缀/端口/通配 `*`，loopback 默认直连）；CLI `--proxy`、`--no-proxy` 覆盖环境；代理认证优先 `MOONWIKI_PROXY_PASSWORD`，URL 中凭据只用于内存；git clone/fetch 子进程继承代理变量且仍剥离危险 loader/python/SSL 注入变量；v0.1 不支持 PAC 自动发现与 NTLM/Kerberos。
- **自定义 CA**：CLI `--ca-bundle <path>` / `MOONWIKI_CA_BUNDLE`；将额外根证书与导出的系统 PEM 根合并写入临时文件后追加到 TLS 信任链，不替换系统信任库；系统 git 同步 `GIT_SSL_CAINFO`；系统根导出来源为 `SSL_CERT_FILE` 或常见 POSIX 根路径，Windows 原生证书库导出未实现/真实链路 `unverified`；不提供默认 `--insecure`。
- **离线模型网关**：任意 OpenAI 兼容 `base_url`（Ollama、vLLM、LiteLLM、企业网关）；无鉴权网关需显式配置；非 loopback 明文 `http://` 携带 bearer 凭据默认拒绝（exit 2），需显式 `--allow-insecure-http` 并在 stderr 告警；loopback `http://` 默认允许；不发送遥测；除用户配置的仓库与模型地址外不发起网络请求。
- **`mw doctor` 边界**：离线检查 git 仓库、配置与信任域、价格表、凭据环境变量是否存在（不读取值）、工作区可写性与平台；**不检查**网关可达性/鉴权/模型列表/磁盘容量（product-spec v1.0 的连通性检查未实现；按 ADR-045 默认 `doctor` 继续保持纯离线，真实网络诊断如后续评估须另立 ADR）。
- **配置优先级**：CLI 参数 > 用户级可信配置（模型）/ 仓库安全配置（项目与质量收窄）> 内置默认；代理/CA 通过 CLI 或环境变量提供；凭据值不进入仓库配置。
- **v0.1 明确不支持**：PAC 自动发现、mTLS 客户端证书、代理 NTLM/Kerberos、模型列表自动发现。

---

## 13. 非功能需求

| 类别 | 要求与当前边界 |
|---|---|
| 平台 | Windows 10+ x86_64、macOS 12+ arm64、主流 Linux（glibc）x86_64；macOS Intel 待上游工具链支持（ADR-007） |
| 架构 | MoonBit 原生单二进制；不依赖 Node/Python 运行时 |
| Git | 允许调用系统 `git`；`doctor` 检查版本；远程优先 bare 快照 + plumbing 读取 |
| 性能 | 目标：10 万行仓库 p50 ≤10 分钟；2026-12-23 授权单样本实测 S/M/L 619.5/1677.4/3977.6s，均超目标；模型并发 4 为目标，当前默认串行（`--concurrency 1`），opt-in `--concurrency 2..4` 原生多进程并发已实现（ADR-029/038），已获授权完成单样本真实模型对照（ADR-039，多模型/多仓统计仍 `unverified`）；磁盘/Git 有独立批量优化（G-BULK/G-HANDOFF/Q1） |
| 内存 | 目标：10 万行仓库峰值 ≤2 GiB；大仓库允许流式读取/有界缓存；真实大仓库未测 |
| 离线 | BM25 索引、`validate`、`search` 可完全离线；生成可用 Ollama 或内网 OpenAI 兼容网关 |
| 企业网络 | v0.1 支持 HTTP/HTTPS 代理、自定义 CA、内网模型网关；不支持 PAC、mTLS |
| 确定性 | 页面计划、索引、覆盖率/报告确定性；正文允许模型波动；确定性哈希不含时间戳/run ID/事件顺序/估算费用 |
| 可观测 | `--json` 输出结构化 NDJSON 事件；人类状态行走 stderr；`report.json` 含 token 与校验/覆盖信息（真实耗时仅终端/事件） |
| 可访问性 | 生成的 Markdown 使用语义化标题层级、表格有表头、图片有 alt |
| 国际化 | 中文/英文输出；CLI 帮助英文，错误信息可本地化 |
| 兼容性 | 索引 schema v1 向后兼容；CLI 参数向后兼容演进（0.2.x/0.3.x 系列补丁号允许含向后兼容的 additive 功能/字段、不含破坏性变更，显式偏离严格 SemVer 补丁语义见 ADR-041/077）；`api:spi@v2` 冻结；v0.3 系列自 `0.3.0` 起新增命令/标志均为 additive：`mw mcp`、CI 模板与多仓库工作区随 0.3.0 发布（ADR-065/066/067/068），M1–M5 随 0.3.1 发布（ADR-069～076；`mw search` 默认排序更新为 `field_code`，`--structure-coverage` 默认仍 legacy，`--embed` 仍拒绝）；0.3.2 随 ADR-078/079 发布审计修复与 CLI/文档修复，无新增命令/标志、契约不变 |

---

## 14. 版本规划

### v0.1（MVP）

- `init` / `generate` / `update` / `validate` / `search` / `index rebuild` / `config` / `doctor` / `version`：已实现（离线契约与测试通过）。
- GitHub / GitLab / Gitee / 本地 Git / 非 Git 本地目录；公开与私有仓库（远程真实分支部分 `unverified`）。
- 多页 + 单文件；中/英；BM25 预构建索引 + CJK 分词；Monorepo 范围收缩与排除包索引页。
- PageJson 唯一发布协议、页面契约/模板/系统图、引用渲染审计、源码引用占比门禁、发布事务与增量更新。
- 库 API（CLI 与库共用同一套核心）；企业代理、自定义 CA、OpenAI 兼容内网网关（真实网络未验证）。
- Windows/Linux x86_64、macOS arm64 单二进制（发布附件/版本状态见 project-status）。
- **尚未闭环的 v0.1 验收**：Phase 2 单样本已执行但严格目标多项未达（见 §9.1 验证状态）；人工抽样/repowiki 对比、G-MODEL 多模型/多仓/更高并发统计与真实故障矩阵、企业网络/真实私有远端、macOS arm64 人工复核仍待补；详见 [project-status.md](project-status.md) §4/§6/§7。

### v0.2（0.2.x 系列总目标，ADR-041）

> 系列口径（ADR-041）：保留 `0.2.x` 承载本节全部 v0.2 目标；`0.2.0` 为已发布基线先行版本，补丁号允许包含向后兼容的 additive 功能/字段（不含破坏既有 CLI/协议/state 的破坏性变更），新功能包按 `0.2.2` 等后续 `0.2.x` 版本发布。

- `0.2.0`（已发布 2026-12-23）：基线先行版本（含 ADR-032～040）；Phase 2 严格目标多项未达（见 §9.1 验证状态与 §14 v0.1 未闭环项）。
- `0.2.1`（**已发布 2026-12-25**，质量收敛，ADR-041～060）：已离线落地 planner 有界页 token 收缩代理治理、推理参数 builder 与 `--reasoning-effort`/`glm-5.3-flash` 校准 `low`、`reasoning_tokens` 非 SPI 观测与 `reasoning_diagnostics`、模型缓存键 `@2`、白名单裸引用归一化与证据源码多样性、Go 符号解析子集与 `eligible_code` 分母字段、worker `elapsed_ms` 遥测与 loopback 等效验收工具（`scripts/local_acceptance_check.mbtx`）及 BM25 qrels 基线（`--embed` 暂不触发，ADR-049；ADR-055～058 补确定性路径/测试先验加权、纯释义诊断子集与独立 holdout、空源文件计入 `graph_analyzed`）；compact 同预算盲重试治理与 attempt 单调编号已离线补齐（ADR-050）；三轮 ≤2M 真实复测均已执行且均未全过（ADR-046/D1-A，见 project-status §4）：R2 唯一未过 S support 非劣已离线定位为 judge 证据窗口截断（ADR-054），R3 按预注册执行（`--summarize` exit 3、58/59 硬门过，唯一 fail 为 S GLM 1 页扣留；S support 非劣 0.9481 vs 0.9810 已过），离线定位为单次修复上限（ADR-059 改为 3 回合内最多两次定向修正）；R4 新预注册执行后 `--summarize` exit 0、59/59 硬门全过（ADR-060），0.2.1 于 2026-12-25 发布（tag/Release/mooncakes 验证见 project-status）；Length 分流真实收益仍 `unverified`。
- `0.2.2`（**已发布 2026-12-25**，功能包，ADR-045/051/052/053/061）：
  - VS Code 插件（US-7 / AC-9；薄封装 spawn CLI + NDJSON，Marketplace 只评估不上架）：官方 VS Code 1.151.1 真实 Extension Host 验收通过（五命令、SecretStorage 跨重启持久化、`mw` 缺失报错、取消与已有产物保留、NDJSON 逐行刷新修复；离线 mock 22/22）；已提供离线 VSIX 打包并验证真实 VS Code/Qoder CN/Trae CN 安装与官方 VS Code 已安装 VSIX Host 激活（ADR-074）；Marketplace 未上架、账号发布 `unverified`。
  - 更强语言解析与模块图（Go 在 `0.2.1` 先行；Python/Java 纯 MoonBit 符号/import 子集按 ADR-051 离线落地；Vue SFC `<script>` 子集按 ADR-053 离线落地）：六因子选包评分与 planner 微美元成本预算收缩已按 ADR-052 离线落地（默认管线 churn=0，真实 token/成本收益 `unverified`）；大仓 deterministic 覆盖率复验达标（dubbo 99.90%、vite 99.43%、solid 96.96%、trpc 98.90%、moby 98.38%、etcd 94.13%、typer 99.08%、pinia 98.85%）。
  - Homebrew / Scoop / Winget 仓库内清单与哈希更新脚本准备、插件市场评估结论、macOS 签名/notarization 方案决策：仓库内模板与离线渲染自测已交付（许可统一 Apache-2.0）；实际分发/签名结果见 project-status 与 ADR-062；macOS 签名/公证因本机无 Apple 凭据 blocked/unverified。
- `--embed` 混合检索（**条件触发目标/未实现**，ADR-001/044/049）：BM25 检索相关性 qrels 基线已离线建立（`benchmarks/bm25_qrels.json` 60 查询/6 类型，`src/eval --mode bm25-qrels` 输出 `benchmarks/bm25_qrels_results.json` 与 `benchmarks/bm25_qrels.md`）；基线裁决（ADR-049）为 **`--embed` 暂不触发向量实现**（英文自然语言 R@10=90%、concept/symbol R@10=100%，zh 自然语言 0% 与 path R@1=0% 主因为中文文档词元竞争与无路径字段加权等非语义瓶颈），`vectors.bin`、精确余弦+RRF、OS `moonwiki/embedding-cache` 与 `embedding.*` 四键仍仅为条件预案，当前可信配置仍为六个 `model.*` 键；预案细节为纯 MoonBit 二进制 `vectors.bin` + 精确余弦检索 + RRF、embedding 结果缓存入 OS 缓存目录、用户级独立 `embedding.*` 四键（严禁继承 chat `model.base_url`/`model.token_env`）。
- 暂缓/仅评估项（ADR-045）：AWS Bedrock 暂缓（有真实需求与凭据环境另立 ADR）；PAC 自动发现、mTLS、代理 NTLM/Kerberos 仅做 3–5d spike 与可行性 ADR，不承诺本系列交付。

### v0.3（`0.3.0` **已发布 2026-12-26**；`0.3.1` **已发布 2026-12-27**；`0.3.2` **已发布 2026-12-30**，ADR-064～079；MCP Server/CI 模板/多仓库工作区随 0.3.0，M1–M5 随 0.3.1，审计修复与 CLI/文档修复随 0.3.2；零模型离线能力）

> 系列与契约口径（ADR-064）：`0.3.0` 为 v0.3 系列起点，新增命令/标志均为 additive；`api:spi@v2` 冻结、`api:session@v2` 仅 additive、state v1、PageJson 协议 token、索引 schema v1、可信配置仍六 `model.*` 键、默认 `llm`/串行不变；确定性哈希不得包含时间戳/run ID/事件顺序/估算费用。
>
> 发布证据（ADR-068）：`gate.mbtx` PASS、`moon test` 2310 passed/0 failed（`src/cli` 275、`src/core/workspace` 8）；GitHub Release `v0.3.0`（run **51899668664**，attempt=1）三平台归档+SHA256SUMS（macOS arm64 `aac3a456...cd29`、Windows x86_64 `a992d6fb...552d`、Linux x86_64 `f3fb316b...3828`）；mooncakes `@0.3.0` 安装验证 `moonwiki 0.3.0`；Homebrew tap `441dd966`/Scoop bucket `37bc81f1` 已更新（Winget 不提交，ADR-063）；真实模型/L 级/第三方 MCP 客户端/真实远程 CI/包管理实际安装与 macOS 签名仍 `unverified`/blocked。
>
> 0.3.1 发布证据（ADR-077）：`gate.mbtx` PASS、`moon test` 2,377 passed/0 failed、VS Code Node 34/34、`examples/quickstart` 离线示例 `generate`/`validate --strict`/`search`/`index rebuild` 通过；GitHub Release `v0.3.1`（run 52122297547，attempt 4）三平台归档+SHA256SUMS（macOS `f3277ba1...87888`、Windows `5d5995d1...6837`、Linux `4f9dcac9...02f7`）、mooncakes `@0.3.1` 安装验证 `moonwiki 0.3.1`（完整摘要与分发状态见 [project-status.md](project-status.md) §4）；Homebrew/Scoop 清单未随本次更新（待显式授权），Winget 不提交（ADR-063）。
>
> 0.3.2 发布证据（ADR-079）：`gate.mbtx` PASS、VS Code Node 35/35、`examples/quickstart` 离线示例通过；GitHub Release `v0.3.2`（run **52766324709**，attempt 1）三平台归档+SHA256SUMS（macOS `0f9db08a...26dd`、Windows `c58809f4...ad4e`、Linux `f6685023...f75b`）、mooncakes `@0.3.2` 安装验证 `moonwiki 0.3.2`（完整摘要与分发状态见 [project-status.md](project-status.md) §4）；Homebrew/Scoop 清单未随本次更新（待显式授权），Winget 不提交（ADR-063）。

- **MCP Server（已发布 0.3.0，ADR-065）**：`mw mcp [source] [--subdir <path>] [--out <dir>] [--index <dir>]`（默认 `.`/`wiki`/`.moonwiki/index`）为只读 stdio JSON-RPC 2.0（换行分隔、UTF-8、stdout 只允许协议响应且逐行 flush、诊断只走 stderr、EOF exit 0），暴露 `search`/`read`/`coverage` 三个只读工具（`--workspace <path>` 时 `search`/`coverage` 跨成员聚合、`read` 必带 `member` 按成员索引 chunks+`<out>/` 白名单限制且与位置 source/`--subdir`/`--out`/`--index` 互斥 exit 2；单仓模式不变，ADR-067）；只读、零模型、零网络、零写文件、不读 `.moonwiki/` 内部 state、不新增可信配置键；`read` 仅允许索引源码路径或 `<out>/` 下 `.md`/`.json`（默认 120 行/上限 400 行/文件 ≤2 MiB/输出 ≤512 KiB），拒绝绝对路径、`..`、反斜杠、`.moonwiki/**`、`.git/**` 与未索引路径；不支持批量数组/HTTP/SSE/Streamable HTTP/resources/prompts/写工具（非目标；ADR-073/074 明确 MCP 定位为只读检索接口（复核历史申报书未要求 MCP 写工具），保留 search/read/coverage，不增加生成/更新/校验/配置/doctor 写工具；如需写能力另行 ADR + 威胁模型）；验收 AC-11、AC-13（离线测试+真实 native 管道冒烟通过）。
- **CI 模板（已发布 0.3.0，ADR-066）**：`mw init --ci <template>` additive（无参数 `mw init` 行为/输出不变）；`github`/`gitlab` 写离线校验模板（`.github/workflows/moonwiki-validate.yml` / `.gitlab-ci.yml`，零凭据、下载 Release 二进制并校验 SHA256SUMS，运行 `mw --version` 与 `mw validate --strict --out wiki`）；`github-refresh`/`gitlab-refresh` 为 opt-in 刷新模板（schedule 触发，`wiki/` 与 `.moonwiki/state.json` 由 job token 提交并 `[skip ci]`）；模型凭据只经 CI secret/protected variable→环境变量名传递（`--token-env MOONWIKI_TOKEN`），显式 `--provider/--model/--base-url` 为待替换占位值，禁止明文密钥进入仓库/argv/URL；已存在文件绝不覆盖并报告 skipped；验收 AC-12。
- **多仓库工作区（已发布 0.3.0，ADR-067）**：工作区清单 `.moonwiki-workspace.toml`（不可信配置，与仓库 `.moonwiki.toml` 同信任级别，`--workspace <path>` 指目录或清单文件）列出多个独立本地成员仓库（`id`+相对 `path` 必需，可选 `out` 默认 `wiki`/`index` 默认 `.moonwiki/index`；各自保有 `wiki/` 与 `.moonwiki/index`）；只读跨成员聚合检索（`mw workspace search <query>`，`--limit` 默认 10/范围 1..50，`run_finished` NDJSON `run_id="moonwiki-workspace"`，hit 带 `member`，缺成员/索引/wiki 告警 partial）与覆盖率聚合（`mw workspace coverage`，严格沿用 ADR-042 `graph_analyzed/eligible_code` 分母且绝不使用 `eligible_supported_code`，列 included/missing 成员，无可聚合成员 exit 2）及 MCP workspace 模式（`mw mcp --workspace <path>`：`search`/`coverage` 聚合、`read` 必带 `member` 且按成员索引 chunks+`<out>/` 白名单；与位置 source/`--subdir`/`--out`/`--index` 冲突 exit 2）；不做联合 Wiki（§3.2 非目标不变）、不改 state v1、不伪造全局 commit、不读成员内部 state、不写成员产物、不支持远程成员克隆/跨仓增量更新；验收 AC-13。
- **M1（0.3.1，ADR-069）**：pyproject/Gradle/MoonMod 保守依赖识别子集（坏语法记 `malformed_manifest`，不伪造边）；远程源仅通用 HTTPS Git URL（SSH/git@/git:///http 前置 exit 2），`--source-username` 仅 CLI（默认 `x-access-token`）；`search`/MCP/workspace `hit_details` 查询时 additive `symbol`（不改索引字节/`content_digest`）。
- **M2（0.3.1，ADR-070～072）**：公开产物契约 schema v1（[artifact-contracts.md](artifact-contracts.md) + `docs/schemas/artifacts.schema.json`）；真实页面依赖 DAG（Overview→Architecture→module summary producer，环保护、并发等价）；`--structure-coverage legacy|complete` opt-in（complete 补缺失 Overview/独立 Architecture/Entry Flow；默认仍 legacy）。
- **M3（0.3.1，ADR-073/074）**：VS Code 第 6 命令 `moonwiki.search`（只读零模型，工作区边界内打开源文件跳转行号）；离线 VSIX 打包 `packaging/package_vsix.js`（零 npm 依赖、确定性、含 Apache-2.0 LICENSE）；`scripts/mcp_stdio_check.mbtx` 真实 stdio 符合性；MCP 保持只读 `search`/`read`/`coverage` 边界。
- **M4（0.3.1）**：`scripts/m4_offline_matrix.mbtx` 离线验收矩阵；页面 slug 归一化冲突在计划期零模型零写入 exit 2 拒绝（不自动改名）；产物发布失败时 `--json` `run_finished.exit_status` 报实际退出码。
- **M5（0.3.1，ADR-075/076）**：embedding 决策门维持 No-Go（不新增 `embedding.*` 可信键、不启用 `vectors.bin`/embedding 缓存）；`mw search` 默认查询时 `field_code` 确定性字段加权（路径/标题/精确路径/符号声明/精确短语；索引字节与 `content_digest` 不变，历史 `baseline`/`path-code` 诊断 profile 保留）；根 `.moonwiki.toml` 排除 `benchmarks/bm25_qrels*` 评测夹具并修复 TOML 数组项空格引号解析。
- **示例与测试（0.3.1）**：`examples/quickstart` 最小可运行示例（零模型、离线、可复现）；`moon test` 2,377 项、VS Code Node 34/34、M4 离线验收矩阵 9 项。
- **非目标（不阻塞 v0.3）**：MCP HTTP/SSE/Streamable HTTP、MCP resources/prompts/写工具、远程成员仓库、联合 Wiki、`--embed`（保持 ADR-049/075 No-Go）、Marketplace 上架（v1.0）、Bedrock、企业协议 PAC/mTLS/NTLM/Kerberos。
- **分层验收（ADR-046）**：真实模型/L 级/人工盲评/企业网络等 `unverified` 继续挂账不阻塞 v0.3；v0.3 功能均为零模型离线能力，不需要真实模型预算；门禁 PASS 且测试数只增不减。

### v1.0

- 质量与性能达到稳定基线（真实基准实测）。
- 插件市场正式发布。
- 索引与 CLI 契约冻结。
- 企业网络能力稳定化与兼容性矩阵。

---

## 15. 风险与缓解

| 风险 | 影响 | 缓解 |
|---|---|---|
| 真实模型在严格契约下通过率/质量不达标 | 核心价值假设失败 | 真实复跑与 L4 基准优先验证；保留扣留/修复/预算机制；按数据决定是否调整规范条款（走 ADR） |
| 大仓库质量下降 | 用户不信任 | 模块图 + 分层摘要 + 覆盖率报告 + 范围收缩 + 最终以真实基准验证 |
| 引用幻觉 / 语义无依据 | 文档不可信 | `evidence_id` 白名单 + 渲染审计 + 断言支持度评测（待真实校准） |
| 成本超支 | 用户不敢用 | 预估 + 硬上限 + 模型响应缓存（已实现，`--no-cache` 可关）+ 增量 |
| 语言解析不足 | 模块图错误 | 分级支持；无法解析时降级文件级并明确标注；符号图当前仅报告消费 |
| 模型输出不稳定/截断 | 页面质量波动 | 结构化输出、有界修复、校验、预算、截断诊断与扣留 |
| Prompt 注入 | 错误内容/安全风险 | 数据隔离、严格 schema、不执行仓库指令、敏感扫描、结构化摘要 |
| 并发运行时阻塞 | 性能目标无法达成 | 多进程隔离 worker 已按 ADR-029/038 落地为 opt-in（默认串行 `--concurrency 1`），不以崩溃风险换速度；已取得单样本真实对照证据（ADR-039），多模型/多仓统计仍 `unverified`，回归可回退 |
| 规格文档与实现漂移 | 误读与返工 | ADR-021 受控重基线：单一真源、同变更更新条款、状态只维护 project-status |
| 企业网络差异 | 企业用户无法连接 | `doctor` 离线诊断 + 显式代理/CA 配置 + v0.2 补真实网络验证 |
| 与 Mooncakes 现有包重名 | 发布受阻 | 发布前完成名称与包名检索 |

---

## 16. 待决问题与后续优化清单

以下为当前真实开放项（不是“无”）；状态与优先级以 [project-status.md](project-status.md) §6/§7 为准：

1. **真实模型复跑与 L4 基准**（需授权/预算）：当前协议下的通过率、质量、行数/引用准确率、断言支持度、成本/延迟。
2. **G-MODEL 并发对照**：ADR-029/038 已落地 opt-in 原生多进程并发（默认仍 1 串行、上限 4），离线等价/失败/取消测试与授权真实模型单样本对照已完成（ADR-039；多模型/多仓/更高并发统计与外部故障边界仍 `unverified`）；默认切换仍需独立 ADR。
3. **模型响应缓存**：已实现（含 `--no-cache`、完整身份键、owner-only 存储与损坏回退；见 §11.3 与 architecture §7.3）；embedding 缓存属未实现的 v0.2 条件触发目标（ADR-044）。
4. **选包评分与成本收缩的真实收益验证**：六因子评分与 planner 微美元成本预算收缩机制已由 ADR-052 离线落地（默认管线 churn 未接 git 历史故为 0），planner 整包字节代理亦已由 `estimate_bounded_page_tokens` 治理（ADR-048）；上述规划改动对真实模型 token/成本/质量的影响仍 `unverified`，需另行预注册与授权复测。
5. **报告计时语义**：是否需要真实 `generated_at`/阶段耗时进入报告（与确定性哈希的取舍需 ADR）；ledger 部分 attempt `elapsed_ms=0` 遥测缺陷已离线修复（worker 实测 `provider_complete` 耗时经 additive `elapsed_ms` 回传并写入 attempt 事件 KV，记录器优先采用，缓存命中/`attempt=0` 记 null；历史 ledger 不改写，ADR-048）；真实模型下的遥测复测待授权。
6. **覆盖率/断言支持度指标闭环**：`analyzed`/`indexed`/`documented`/`graph_analyzed` 比例字段已输出；按 ADR-042/048，≥90% 目标分母 `graph_analyzed/eligible_code` 与 `eligible_code`/`eligible_supported_code`/`graph_analyzed_code_ratio_bps` 已在 `coverage.json`/`coverage.md` additive 实现，Go 与 Python/Java/Vue SFC 符号图子集已补（ADR-048/051/053）；但目标口径在真实仓库的 ≥90% 达成率与断言支持度真实值（需人工抽样校准）仍 `unverified`。
7. **其他产品边界**：已由 ADR-032 收敛——`manual_edit_preserved` 已实现为 `pages.manual_edit_preserved`；`mkdocs.yml`、根清单仓库独立 Architecture 页、`origin` remote 自动推导、旧扁平布局自动迁移入口、符号图接入规划/证据选择、跨 update 外层预算均明确 v0.1 不做/不自动（v0.2 另立 ADR）。
8. **发布与平台**：P1 变更升版/发布、GitHub Release 三平台附件、macOS arm64 本地复核；macOS Intel 待上游工具链。

---

## 附录 A：竞品与基准数据（仅用于目标设定）

- deepwiki-open 平均 50.05/100（最佳 65.12，CodeWikiBench v6 口径）。
- 官方 DeepWiki 平均 64.06；CodeWiki 68.79；CodeWiki 2.0 作者复跑 82.23 属作者报告，非独立第三方评测。
- CodeWiki 2.0 svelte 示例：约 12.5 万行全量 $21.48 / 2 小时 46 分，单 commit 增量 $0.34 / 约 3 分钟；该样本不能外推为行业均值。
- 官方 DeepWiki 的“3 万仓库、30 万美元、平均 $12”等数据口径不一致（30 万 ÷ 3 万 ≠ 12），**不得**用于容量、成本或 SLO 推导（SPEC-9）。
- 上述数据仅用于目标设定，不代表 MoonWiki 实测结果；MoonWiki 必须在自己的基准集上重新测量。

## 附录 B：关键产品决策索引

完整决策见 [decisions.md](decisions.md)。产品级要点：CLI 优先与插件薄封装；不做问答/Web/向量服务；BM25 默认、embedding v0.2；动态页面规划（auto 10/18/25，上限 30）；仓库配置不可信；引用走 `evidence_id` 白名单 + 产物级审计；增量正确性以 manifest/fingerprint 为准；成本上限为估算硬限制；`wiki/` 与 state 建议提交但 CLI 不自动 commit；Monorepo 范围收缩 + 排除包可见性；企业网络方案 A（代理/CA/内网网关）。

## 附录 C：术语

| 术语 | 含义 |
|---|---|
| 页面计划 | 生成前确定的页面列表、标题、职责、树路径与依赖文件 |
| 证据 / `evidence_id` | 支撑结论的文件与行号；由系统生成并映射到白名单 ID |
| chunk | 检索索引中的最小文本片段 |
| BM25 | 基于词频的经典关键词检索算法 |
| RRF | Reciprocal Rank Fusion，多路检索融合（v0.2） |
| 覆盖率 | 已分析/已索引/已文档化文件占可分析总数的比例（按明确口径分别报告） |
| 范围收缩 | 大仓库优先覆盖核心区域，并明确未覆盖部分与纳入命令 |
| 引用定位有效率 | 路径、行号、快照、证据 ID 有效（与“断言支持度”分开报告） |
| 断言支持度 | 独立 judge + 人工抽样判断证据是否支持文字结论 |

## 附录 D：参考来源

- deepwiki-open：https://github.com/AsyncFuncAI/deepwiki-open
- CodeWiki 论文：https://arxiv.org/html/2510.24428v5
- CodeWiki 官方基准说明：https://github.com/FSoft-AI4Code/CodeWiki
- Mermaid 安全配置与 parse API：https://mermaid.js.org/config/usage
- Git 安全说明：https://git-scm.com/docs/git
- **0.3.2（ADR-078/079）**：随 v0.3.2 发布 ADR-078 离线审计修复批次（27 BUG + 4 RISK：TOML 解析收敛、state 人工保留/pending、MCP realpath/有界读、search 收窄/partial、CI askpass+IR、恢复 fail-closed、环境代理/CA/明文 HTTP opt-in、固定温度等）与 CLI/文档修复（`--generator deterministic` 启动状态不依赖模型配置、`print_usage` `§` 编码与参数说明、根 README/quickstart 同步）；默认 `llm`/协议 token/state v1/`api:spi@v2`/串行/六 `model.*` 可信键不变，`--structure-coverage` 默认 legacy，`--embed` 仍 No-Go。
- **已知缺陷（0.3.2）**：缺少模型配置且非 deterministic 的 `mw update . --dry-run` 当前返回内部错误 exit 8（应为参数/配置错误 exit 2），待后续补回归修复；详见 [project-status.md](project-status.md) §5/§7。