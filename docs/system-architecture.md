# MoonWiki 系统架构设计

| 项目 | 内容 |
|---|---|
| 文档版本 | v2.33（受控基线，替代 v2.32） |
| 状态 | 现行架构契约：不变量、接口边界、流程、持久化、安全与评审清单 |
| 日期 | 2026-12-27 |
| 上游依据 | [product-spec.md](product-spec.md) v1.33 |
| 适用版本 | v0.3.0 当前基线；v0.3 按 ADR-064 锚定的三项已随 0.3.0 发布（`mw mcp` ADR-065、`mw init --ci` ADR-066、多仓库工作区 ADR-067；ADR-068），兼顾 v1.0 演进边界 |
| 变更依据 | ADR-001～ADR-074（见 [decisions.md](decisions.md)；ADR-033/034 同步混合生成 Phase 0–5 落地状态，默认与协议不变；ADR-035 预注册默认切换评测协议并已执行真实评测（关键门槛失败/未验证），裁决不切换、保持默认 `llm`；ADR-037 同步分层超时/新可信键 `model.response_timeout_ms`/本地 deadline 超时不重试与运行级熔断/请求级 attempt 预算预留；ADR-038 落地 opt-in 原生多进程并发 worker（默认串行 `--concurrency 1`、上限 4、父进程预算/事件/发布权威、零信任 IPC），默认生成器仍 `llm`；ADR-039 记录 Windows worker 本地 HTTP 回归通过、修复 run_process_batch 等待缺陷与授权真实模型单样本对照结果，默认仍串行，多模型/多仓统计未验证；ADR-040 发布 v0.2.0 并同步 Phase 2 实测状态，基线升至 v2.15；ADR-041～046 同步 v0.2.x 系列版本约定、`analyzed` 与代码图分析覆盖口径分离、SPI 冻结下推理参数/诊断侧通道路线、`--embed` qrels 触发与 `vectors.bin`/`embedding.*` 条件设计、功能包范围裁剪与分层验收门槛，未实现目标均标明；ADR-047～049 落地推理参数 builder/`glm-5.3-flash` low 校准与模型缓存键 `@2`、0.2.1 T1–T5 离线实现及受控基线升至 v2.17、BM25 qrels 基线建立与 `--embed` 暂不触发向量裁决；ADR-050 落地 compact 同预算盲重试治理与页级 attempt 单调编号并升基线至 v2.18；ADR-051 落地 Python/Java 纯 MoonBit 符号与 import 子集并升基线至 v2.19；ADR-052 落地六因子选包评分与 planner 微美元成本收缩；ADR-053 落地 Vue SFC `<script>` 符号子集并升基线至 v2.21；ADR-054 修复 support judge 证据窗口（v2 去重 + `excerpt_max_chars` 声明范围 [600,8000]）；ADR-055～058 落地确定性检索路径/测试先验加权、纯释义诊断子集与独立 holdout（`--embed` 仍 No-Go）、空源文件计入 `graph_analyzed` 及大仓离线覆盖率证据；ADR-059 记录 R3 真实复测 exit 3（58/59，唯一 fail 为 S GLM 1 页扣留）与自适应恢复改为每页 3 回合内最多两次定向修正，基线升至 v2.22；ADR-060 记录 R4 全过（59/59，1,085,525/2,000,000 tokens）与 0.2.1 发布，基线升至 v2.23；ADR-061 记录 0.2.2 发布、官方 VS Code 1.151.1 真实 Extension Host 验收与 NDJSON 逐行刷新，基线升至 v2.24；ADR-062/063 记录 0.2.2 发布验证、包管理分发与 Winget 外部提交撤回；ADR-064 锚定 v0.3（MCP Server/CI 模板/多仓库工作区）范围边界、版本与契约政策及 AC-11～AC-13，全部标 v0.3 目标（未实现），基线升至 v2.25；ADR-065 落地 `mw mcp` 只读 stdio MCP Server（JSON-RPC 2.0 换行分隔、版本协商、`search`/`read`/`coverage` 白名单工具、零模型零网络零写文件、真实 native 管道冒烟），基线升至 v2.26，CI 模板与多仓库工作区仍为 v0.3 目标未实现；ADR-066 落地 `mw init --ci` CI 模板（github/gitlab 离线校验零凭据，github-refresh/gitlab-refresh opt-in 刷新，`CLI_VERSION` 渲染 Release 归档与 SHA256SUMS 校验，凭据只经 CI secret→`--token-env`，幂等不覆盖），基线升至 v2.27，多仓库工作区仍为 v0.3 目标未实现；ADR-067 落地多仓库工作区只读聚合（`mw workspace search|coverage`、`mw mcp --workspace`、成员白名单 read、新增 `src/core/workspace` 纯函数经 `api:session@v2` additive 暴露、不可信清单信任过滤、ADR-042 `graph_analyzed/eligible_code` 覆盖口径、缺失成员告警 partial、零写/零模型/零网络/不做联合 Wiki/不改 state v1/无全局 commit），受控基线升至 v2.28；ADR-068 记录 v0.3.0 发布与验证（门禁 PASS 2310 tests、Release run 51899668664 三平台 SHA256SUMS、mooncakes `@0.3.0` 安装验证、Homebrew tap/Scoop bucket 提交、Winget 不提交；未验证项不改写）；ADR-069 落地 M1 依赖识别补齐（pyproject/Gradle/MoonMod 保守子集与 external/malformed 语义）、CLI `--source-username` 与仅 HTTPS 远程源前置协议错误（无 host 白名单、SSH/git@/git:///HTTP 明确拒绝、无新增可信键）、search/MCP/workspace `hit_details` 查询时 additive `symbol`（不改磁盘索引/DTO/content_digest），受控基线升至 v2.30；ADR-070～072 落地 M2：产物/schema 契约边界（保留内部确定性格式，公开字段契约 `docs/artifact-contracts.md` + `docs/schemas/artifacts.schema.json`，schema v1 additive 与升级规则）、真实页面依赖 DAG（`page_dependency_edges` 纯函数，Overview→Architecture→module summary producer，稳定排序/环保护，Scheduler 未改变 ready/取消/settle/write-lock 语义）、opt-in `--structure-coverage legacy|complete` 结构覆盖补偿（默认 legacy 字节/页面身份/顺序不变；合成页唯一 section_path 身份、priority 2-3 受页数与预算收缩、可见性/scope 去重、state v1 迁移/orphan/人工编辑/--force 沿用，默认不切换），受控基线升至 v2.31；ADR-073 新增 VS Code 只读检索命令（薄封装 `mw search --json --limit`、零模型、不注入 API Key、工作区边界内跳转行号）并明确 MCP 只读边界（仅 search/read/coverage，不新增写工具/HTTP/SSE/Streamable HTTP/resources/prompts；VS Code 继续 spawn CLI 薄封装；写能力需另立 ADR+威胁模型；独立 native stdio 符合性脚本），受控基线升至 v2.32；ADR-074 复核申报书未要求 MCP 写工具并保持 MCP 只读检索边界（仅 search/read/coverage，不新增写工具/HTTP/SSE/Streamable HTTP/resources/prompts；写能力须另立 ADR+威胁模型），新增离线确定性 VSIX 打包与真实类 VS Code 编辑器安装验证（官方 VS Code 1.151.1、Qoder CN IDE 1.46.0、Trae CN 1.107.1；官方 VS Code 真实 Extension Host 从已安装 VSIX 激活 6 命令与 `moonwiki.search` 通过；Marketplace/Open VSX 上架仍未执行/unverified），受控基线升至 v2.33） |

> **职责与真源（ADR-021）**：本文定义“必须成立什么、如何证明做对”；现行生成实现、数据模型细节、页面模板/契约阈值与代码地图见 [wiki-generation-design.md](wiki-generation-design.md)；当前实现进度、已验证证据、已知限制与 `unverified` 清单只维护在 [project-status.md](project-status.md)；运行/配置/发布见 [operations-and-release.md](operations-and-release.md)。文中函数与类型签名是契约示意，精确 MoonBit 签名以实现生成的 `.mbti` 为准。
>
> **事实纪律**：本文只把已落地的约束写成现行契约；未实现或未验证的目标明确标记“目标 / 未实现 / BLOCKED / unverified”。基线文档采用受控变更：规范级条款变更须先形成 ADR，并在同一变更中升版本、同步条款（ADR-021）；历史版本在 Git 历史中可查。

---

## 1. 审查结论与决策摘要

### 1.1 总体判断

v1.0 的方向正确：本地单二进制、确定性页面计划、结构化页面 IR、证据白名单、BM25 默认索引、预算预留和分层评测均保留。v2.0 审查发现的关键风险及当前状态：

1. **仓库配置越权**：仓库内 `.moonwiki.toml` 不得控制 `base_url`、`api_key_env`、代理、CA 或价格表（已落地：白名单 + 用户级可信配置，ADR-006）。
2. **引用“可解析”被误当成“内容有依据”**：路径/行号有效不能证明文字被代码支持；必须区分“引用定位有效率”与“断言支持度”（定位审计已落地；断言支持度仅评测工具存在，真实结果 `unverified`）。
3. **增量判定可能永久跳过页面**：只比较 commit/diff 会漏掉非祖先历史、部分运行、人工保留页、模型/prompt 变化；正确性必须以 manifest / generation_fingerprint / 内容哈希为准（已落地）。
4. **跨平台多文件提交语义过强**：不承诺不存在的目录整体原子替换；采用 staging + journal + temp/fsync/rename + state 最后提交（已落地；真实断电/磁盘满矩阵 `unverified`）。
5. **抽象与自研范围过大**：收敛为 3 个依赖区、4 类公共 SPI，删除无用户价值分层（已落地）。
6. **性能承诺缺少同口径证据**：目标必须转化为可执行的对比门禁；当前真实基准尚未执行，结论为 `unverified`，不得宣称达到行业平均。

### 1.2 必须执行的架构修正与状态

| 优先级 | 决策 | 当前状态 |
|---|---|---|
| P0 | 区分仓库内容/仓库配置/用户配置/CLI 的信任域 | 已实现（ADR-006；仓库白名单 + 用户级配置 + CLI） |
| P0 | 模型只能返回 `evidence_id`，系统映射真实路径与行号 | 已实现（唯一 PageJson 协议 + 严格解析 + 渲染/审计，ADR-010） |
| P0 | 增量以旧/新快照清单与页面生成指纹为准，Git diff 仅作加速 | 已实现（state fingerprint/manifest 比较） |
| P0 | “完整发布 / 显式部分发布”两种自洽状态 | 已实现（发布事务、`complete`、`partial`、state terminal marker） |
| P0 | 缓存移出不可信 checkout，使用 owner-only 权限和完整身份键 | **已实现（模型响应缓存 + 确定性编译缓存）/部分实现（embedding）**：git bare 缓存、模型响应缓存与确定性编译缓存均位于用户 OS 缓存目录并遵守 §7.3（默认开启，`--no-cache` 同时关闭两套缓存，含完整身份/内容键、owner-only、损坏回退）；embedding 缓存随 v0.2，仍未实现 |
| P1 | 收敛为 3 个依赖区、4 类公共扩展边界 | 已实现（`scripts/audit_deps.mbtx` 机械校验） |
| P1 | 显式 `Session` 持有运行时和适配器，无每次调用启动运行时/全局单例 | 已实现（`api/session`） |
| P1 | 评测显式注入/捕获 `--json`，移除生产评测后门 | 已实现（`eval` 不被产品二进制依赖；无评测专用环境变量） |
| P1 | 拆分“引用定位有效率”与“断言支持度” | **部分实现**：定位审计已落地；断言支持度 L3 评测工具存在，真实模型结果未验证 |

### 1.3 不变的架构红线

- 不引入 Web 服务、在线问答、常驻向量数据库或仓库内代码执行。
- 不让模型决定全局页面结构、预算、输出路径、网络目标或可信配置。唯一收窄后的例外（ADR-023）：显式 `--planning llm` 下模型只能对系统生成的候选知识单元提出 include/merge/omit 建议；系统做严格校验、规范化和确定性展开，候选之外的路径/身份/优先级/模板/预算均不可由模型控制，失败回退确定性计划。
- 不在任何模型/embedding 尝试之前跳过预算预留。
- 不直接覆盖用户文件；不把锁、journal、临时文件和机器路径写入建议提交的 `state.json`。
- 不宣称未实测的质量、延迟、成本、内存或“优于业界平均”。
- 单一规范真源：规范条款变更必须走 ADR + 版本递增；状态/证据只维护在 `project-status.md`。

---

## 2. 对标结果及其证据边界

数据截至 2026-12-09（公开资料）。官方 DeepWiki 内部实现未公开，不能依据页面表现臆测其内部架构。

| 项目 | 可证实的设计 | 可借鉴 | 不应照搬 |
|---|---|---|---|
| deepwiki-open | Next.js + FastAPI；仓库读取、文本切块、FAISS/AdalFlow 本地检索、Wiki 结构规划与逐页生成 | 端到端链路短；本地持久化；结构与正文分阶段 | Web/服务栈、pickle 长期格式、缺行号级结构校验 |
| 官方 DeepWiki | 仓库索引、Wiki、架构图、源码链接与企业使用方式；内部规划细节未完整公开 | 先索引再生成、图形化理解 | 把宣传数字/ACU 当可复现技术指标 |
| CodeWiki | Tree-sitter 辅助的依赖/模块理解、模块树、叶模块分析与自底向上汇总；2.0 增加图差分与增量修复 | 模块优先、叶到根摘要、按图差分驱动增量 | v0.1 一次性引入所有语言解析器和不受限 agent |
| Aider repo map | Tree-sitter、依赖图排序、token 预算构造仓库地图 | 有限 token 优先放高价值符号与依赖信息 | 把对话编辑用 repo map 当成可提交 Wiki 页面计划 |

### 2.1 质量、成本与性能数据边界

CodeWikiBench 论文 v6 七仓库均分：deepwiki-open 50.05±4.02、官方 DeepWiki 64.06±3.60、CodeWiki 68.79±3.84；CodeWiki 2.0 作者复跑（DeepWiki 65.06、CodeWiki 69.79、2.0 82.23）属作者报告，不是独立第三方评测。CodeWiki 2.0 svelte 单次示例（12.5 万行全量 $21.48 / 2 小时 46 分，单 commit 增量 $0.34 / 约 3 分钟）不足以外推行业均值。

- 产品规格中的质量 ≥70 保留为 v0.1 最低门禁，不描述为“行业领先”。
- 公开资料没有同硬件/commit/模型/并发的核心链路延迟均值；发布门禁必须运行同口径 A/B，无法运行时标 `unverified`。
- 产品规格附录中 DeepWiki“3 万仓库、40 亿行、30 万美元、平均 $12”口径不一致（30 万 ÷ 3 万 ≠ 12），不进入容量/成本/SLO 推导（SPEC-9 已解决：仅作背景）。

---

## 3. 第一性原理与组件取舍

### 3.1 六条本质约束

| 本质约束 | 必然推导 | 架构响应 |
|---|---|---|
| Wiki 必须可提交、可 review | 页面身份、导航、计划必须稳定，正文才允许模型波动 | 确定性控制面 + 概率性内容面 |
| 引用必须可核查 | 引用来自系统提供的真实证据，而非模型自由书写路径 | 证据表 + `evidence_id` + 写前/产物审计 |
| 大仓库不能全量塞入模型 | 必须有模块优先级、上下文预算和可见排除项 | 统一规划器 + 分层摘要 + BM25 |
| 成本发生后不可撤回 | 每次尝试先预留，重试计入同一运行预算 | `BudgetLedger.reserve/settle` + unknown 记账 |
| 更新会遭遇崩溃和人工编辑 | 单文件原子写不够，需要恢复记录与页面级状态 | OS 锁 + journal + 最后提交 state |
| CLI、库和插件不能各自实现业务 | 用例只有一份，外部变化点才需要公共接口 | `Session` + 应用用例 + 4 类公共 SPI |

### 3.2 组件必要性审查

- `core/scope` 与 `core/plan` 合并为单调收缩规划器。
- 每个 CLI 命令不单独建包；`app/usecases` 按文件区分，调度器独立为 `app/runner`。
- `core/retrieval` 负责算法，索引读写归平台/会话，搜索编排归用例。
- FS/Process/HTTP/Clock/Rng/Cache 不进入公共 SPI；保留内部测试替身。
- 保留公共 SPI：Git / Model / Embedding / Progress-Cancel。
- PageIR、证据校验、确定性计划是核心，不降级为装饰抽象。
- 两波生成改为依赖 DAG（ADR-071：`page_dependency_edges` 按真实跨页摘要消费建边；默认按 ready 集合顺序串行执行；opt-in `--concurrency` 在同 rank ready 集内并发，合成页仍按依赖分相，见 §4.3/§8.1）。
- 删除通用 `MetricCollector` 插件体系与 `MOONWIKI_EVAL_*` 后门；评测通过公共 Session 或 CLI `--json`。
- 不自研 SHA-256/完整 TOML/YAML/TLS；使用审计过的实现或严格子集。
- 向量索引/embedding 归 v0.2 且由 qrels 基线触发（ADR-001/044）；当前不引入 SQLite 向量服务，也不引入 SQLite C FFI：条件触发后的向量持久化目标为纯 MoonBit 确定性二进制 `vectors.bin` + 精确余弦扫描（**未实现**，ADR-044）。

### 3.3 质量属性优先级

1. 安全与证据可验证性。
2. 状态正确性、计划/索引/覆盖率的确定性。
3. 成本、磁盘、内存、时间和并发可控。
4. 可维护性与 provider 可替换性。
5. 核心链路性能。
6. 新入口和新检索能力扩展。

性能不得通过关闭引用校验、隐瞒部分覆盖或突破预算获得。风险最高的未验证假设是“真实模型在严格契约下的质量/成本/时间可达标”，其验证优先于继续扩展功能面。

---

## 4. 目标架构

### 4.1 三个依赖区

```mermaid
flowchart TB
  subgraph E[入口与组装区]
    CLI[cli]
    API[api / Session]
    EVAL[eval 独立开发工具]
  end
  subgraph A[应用与纯领域区]
    UC[app/usecases]
    RUN[app/runner]
    DOM[core/* 纯函数与数据契约]
  end
  subgraph P[平台适配区]
    GIT[git]
    MODEL[model providers]
    LOCAL[local: fs/process/http/config]
    EMB[embedding v0.2]
  end
  CLI --> API
  EVAL --> API
  API --> UC
  UC --> RUN
  RUN --> DOM
  API -.组装默认实现.-> P
  RUN --> SPI[公共 SPI: Git/Model/Embedding/Progress-Cancel]
  GIT -.实现.-> SPI
  MODEL -.实现.-> SPI
  EMB -.实现.-> SPI
  GIT --> LOCAL
  MODEL --> LOCAL
```

依赖规则：

- `core` 不 import `app`、`api`、`cli` 或 `platform`，不直接访问 OS、网络、环境变量和时钟。
- `app` 只依赖 `core` 和注入能力，不 import 具体 provider；provider 不自重试。
- `cli` 只调用 `api`，不含业务规则；领域错误→退出码映射只在 `cli/exit_codes.mbt`。
- `api` 是唯一默认组装根；库调用者可注入公共 SPI。
- `local` 的 FS/Process/HTTP 是内部实现，不形成稳定公共 Port。
- `eval` 不被产品二进制依赖；`scripts/audit_deps.mbtx` 在门禁中机械校验（当前 24 包 / 0 violations）。

### 4.2 包布局

```text
moon.mod
src/
├── cli/                     # 参数、TTY、信号、退出码、NDJSON stdout、产物物化
├── api/                     # Session、公共 DTO、SPI、默认组装
│   ├── spi/                 # Git/Model/Embedding/Progress-Cancel + Recording/Replay 假实现
│   └── session/             # Session 门面、可信组装、事务化发布与恢复
├── app/
│   ├── usecases/            # generate/update/validate/search/index/config/doctor
│   └── runner/              # DAG、预算、取消、事件、重试、发布事务
├── core/
│   ├── model/               # Snapshot/PagePlan/PageIR/Report 等值对象
│   ├── inventory/           # 过滤规则、文件清单、路径与敏感信息策略
│   ├── graph/               # 包识别、依赖边、入口、角色分类、置信度
│   ├── plan/                # scope + pages + estimate 的统一单调规划
│   ├── retrieval/           # chunk、标题切块、符号图、分词、BM25、预构建索引
│   ├── context/             # 证据表、上下文打包、版本化 prompt、安全围栏
│   ├── document/            # PageIR、渲染、页面契约、引用/链接/frontmatter/Mermaid 校验
│   ├── change/              # 清单比较、影响传播、人工修改与失效判定
│   ├── reporting/           # 覆盖率、报告、scope/index manifest、指标
│   └── workspace/           # 多仓库只读：不可信清单解析/信任过滤、命中合并排序、覆盖率聚合（纯函数，ADR-067）
├── platform/
│   ├── local/               # FS、HTTP/TLS/代理/CA、锁、journal、用户缓存目录
│   ├── git/                 # bare/本地/非 Git 快照、plumbing 读取、批量读取、远程获取
│   ├── model_openai/ model_anthropic/ model_gemini/ model_ollama/ model_azure/
│   └── embedding/           # EmbeddingProvider 适配脚手架；v0.2，v0.1 不启用
├── mw/                      # 唯一产品可执行入口（产物名 mw）
└── eval/                    # 独立离线评测二进制：runner/replay/judge/report/benchmark
```

### 4.3 运行时与 `Session`

- 单进程、原生单二进制；`preferred_target = native`，不以 stable llvm 为默认前提；`moonbitlang/core/async` 用于 `platform/local` 的 HTTP/TLS/FS 桥接（同步桥只允许从同步上下文调用）。
- **模型调用默认串行，opt-in 多进程并发（ADR-029/038）**：默认 `--concurrency 1` 保持串行路径与字节/事件顺序；opt-in `--concurrency N`（上限 4，仅 `llm` 生成器）把同 rank ready 的模型页任务交给内部原生 worker 进程（`mw __worker`），父进程保持计划/DAG/预算账本/事件 seq/发布事务/state 权威；worker 只运行既有同步 provider/HTTP 桥，不共享父进程事件循环或内存状态，从结构上避免 Windows async 嵌套 fail-fast；凭据仅经继承环境变量与 stdin/stdout 协议传递，不进 argv/文件/日志/缓存/报告；每尝试前父进程 reserve、返回后 settle、崩溃/超时/取消/缺失响应 release_unknown，失败隔离且默认不重派；`hybrid`/`deterministic`/编辑规划不进入并发。Windows 本地 mock HTTP 实机回归已验证真实 `mw` 父进程与 `mw __worker` 子进程多 worker 同步 HTTP 桥；授权真实模型单样本对照（`glm-5.3-flash`，`--concurrency 1/2/4`）已验证基本吞吐趋势与预算记账（ADR-039），多模型/多仓/更高并发统计与真实外网故障边界仍 `unverified`，默认仍 1。
- **推理参数与诊断侧通道（已实现，ADR-043/047/048；SPI 与默认协议 tag 不变）**：`api:spi@v2` 冻结，`ModelRequest`/`ModelResponse`/`Usage` 不增加 provider 私有推理字段。provider 推理/输出参数由 `platform/model_openai` `OpenAiConfig` builder 承载（`with_reasoning_effort`/`with_max_completion_tokens`/`with_thinking_type`/`with_on_reasoning_tokens`），`reasoning_effort` 仅 `none/minimal/low/medium/high`；有效值由组装根按显式 `ProviderSettings::with_reasoning_effort`（CLI `--reasoning-effort`）> 模型画像校准默认（`glm-5.3-flash` 为 `low`）> `None` 解析，仅 `OpenAiCompatible` 发送（`max_completion_tokens` 与 `max_tokens` 互斥替换、`thinking.type` 仅 opt-in 不默认发 `disabled`）。`completion_tokens_details.reasoning_tokens` 经 `OpenAiConfig.on_reasoning_tokens` 回调进组装根注入的 per-run `ReasoningTracker`（进程内引用共享、无全局单例；先 clear 再消费，防陈旧串值）；`reasoning_tokens` 是 `output_tokens` 子集，绝不加进 `BudgetLedger::settle`。worker 并发路径在内部 `mw __worker` 协议 `moonwiki-worker@1`（tag 不变）结果 JSON 中以 additive 可选字段 `reasoning_tokens` 与 `elapsed_ms`（worker 用 `@async.now()` 实测 `provider_complete` 耗时）回传父进程（不含凭据或原始响应体），父进程 `PageWorkerRunner` 经 `take_batch_reasoning`/`take_batch_elapsed_ms` 消费一次（首次预取结果只消费一次）；非负值写入 `model.attempt` 事件文本附加 KV 与 ledger（记录器优先取事件 `elapsed_ms` KV，缺失用 `attempt_starts.remove_and_get` 差值兜底，缓存命中/`attempt=0` 记 null），`report.json` 顶层 additive `reasoning_diagnostics`（`attempts_with_reasoning`/`total_reasoning_tokens`/`reasoning_truncated_attempts`）显式排除于 `report_hash` 且未附加时省略字段。模型缓存身份纳入 `reasoning_effort` 后 `model_cache_key_version` 为 `moonwiki-model-cache-key@2`（§7.3）。`api:session@v2` 仅 additive：`is_valid_reasoning_effort`、`make_reasoning_tracker`、`pub using` 导出 `ReasoningTracker`、`Session::with_reasoning_tracker`、`ProviderSettings::with_reasoning_effort`、`ModelDispatcher::make(..., on_reasoning_tokens?)`、`ModelDispatcher::{take_reasoning_tokens,clear_reasoning_tokens}`、`ModelCacheIdentity::make(..., reasoning_effort? : String)`。compact 同预算盲重试治理与 attempt 单调编号（ADR-050）落实在 `app/usecases` 私有可选参数与回合状态，不改 SPI/session 公开签名：页级 `attempt_counter` 使真实调用的 `model.attempt`/`.start`/`.retry`/`.failed` 事件 `attempt` 跨自适应回合与回合内重试单调递增（退避仍按轮内序号），cache hit 仍 `attempt=0` 不耗计数；`generate_page_adaptive` 对 `FinishReason::Length` 按 `ReasoningTracker` 末次 `reasoning_tokens` 三分流（阈值与 product-spec ADR-050 条款一致）：推理占比 ≥50% 有裕度升预算一次、无裕度至多一次推理指导重试（`compact` 标志与预算不变），再截断扣留 `truncated-output`；<50% 或预算已 compact 时允许一次定向 compact；未上报且满完整预算无裕度时禁同预算盲 compact 扣留。
- 每个 `Session` 显式拥有运行时、配置和 provider；每次运行独立拥有 `BudgetLedger`、取消域和事件序列；无全局可变单例。当前 per-run ledger 不跨 `update` 累计。
- 同步公共门面复用 Session 运行时，不每次调用启动运行时。
- `close` 幂等：停止新工作、取消在途工作、等待资源回收；禁止在已关闭 Session 上启动操作。
- 同一 workspace 同时只允许一个写操作（OS 锁）；不同 workspace 可并发，但不承诺跨进程共享预算或 provider 限流。

### 4.4 混合生成与性能优化（ADR-033 Phase 0–5 已离线实现，默认仍 `llm`）

- **总体排序与当前状态**：质量优先 > 生成性能 > 成本平衡。Phase 0–5 已离线实现（证据见 [project-status.md](project-status.md) §4 与 [wiki-generation-design.md](wiki-generation-design.md) §5.10–§5.13）；默认仍 `llm`，协议 token `page-json@1+citation-render@1+structure@2`、state schema v1、发布字节与默认串行模型调用不变（opt-in `--concurrency` 默认 1，ADR-038）；ADR-035 预注册真实评测已执行但关键门槛失败/未验证，真实模型收益与默认切换未批准（默认切换需独立 ADR；详见 project-status.md §4/§6）。
- **生成器模式与混合分层**：additive `--generator llm|hybrid|deterministic`（默认 `llm`，`--generator llm` 为 kill switch）。`hybrid` 由确定性层从已净化证据构建 `PageFacts` 与确定性块（结构、文件/符号/依赖/配置/测试/覆盖/引用与系统图），LLM 只在受限叙事槽位输出既有块类型；系统合并为单个 PageIr 后统一走现有模板、渲染、引用审计、五类校验、契约与发布事务。禁止新增第二套块 schema，禁止旁路校验；无解析器语言只输出通用事实、不伪造符号。
- **调用与失败隔离**：每页一次多槽位 LLM 调用（不是每槽位一次），逐槽位严格解析；非法/缺证据/截断槽位回退确定性块；响应截断最多 1 次削减槽位重试（独立 reserve/settle）；模型失败/超时/预算耗尽时发布通过硬门禁的确定性底座并记录 `slot_fallback`/warning（不整页重跑）；回退率达预注册阈值（≥4 页且 ≥5000 bps）自动降级为确定性并写 warning（不静默）；取消传播；unknown 记账不变；不允许把已消耗 token 记为 0。
- **回退与契约**：确定性核心块 → 确定性扩展摘录 → LLM 槽位；占位段落不得用于凑字数；`--strict-quality`、硬门禁/软质量分级、源码引用占比与引用审计口径保持不变；支持槽位/确定性页通过既有 `process_page_output` 全门禁（非 strict 下完整性不足为 advisory，strict 阻断）。
- **两阶段摘要（ADR-018）**：Architecture/Overview 槽位保留已接受 module 页的围栏结构化摘要输入与 DAG 依赖；移除摘要需独立实验与质量评测。
- **输入压缩、缓存与度量**：hybrid 提示 fenced 证据有界（12 项/16,000 字符，白名单仅展示 id）；页面级模型缓存沿用（完整 messages identity）；确定性编译缓存独立内容键+严格记录+损坏 warning miss 重编译，`--no-cache` 同时关闭两套缓存；槽位级缓存/增量槽位复用因 `--scope changed` 依赖映射限制未启用；report additive `generation`（含确定性块占比 `deterministic_fact_ratio_bps`）与 `pages[].slot_fallback`（仅非 llm，不入 report_hash）；state additive `generator`/`slot_schema_version`（仅非 llm）。
- **P0/P1 性能落地**：P0 已落地共享物化（additive session 入口复用 chunks/BM25、内存上界与回退、索引字节一致）、context 索引化/profile 驱动优化、字节等价发布写入跳过（保留人工修改检测/hash/`--force`）；所有优化有字节/错误码/顺序等价性与规模回归测试，禁止无 profile 的全面改写。
- **评测与阶段**：Phase 0–5 已离线完成（固定夹具、`src/eval --mode perf` / `deterministic-shadow` / `generator-ab`、离线回归守卫）；评测分层/指标/预注册默认切换条件/风险见设计 §5.13；真实模型运行需授权+预算上限+ledger 追加；ADR-035 已执行预注册真实评测（36 样本）但关键门槛失败/未验证，默认仍 `llm`（证据见 project-status §4/§6）；2026-12-23 授权 Phase 2 已执行 S/M/L 单样本、L3 judge、AC-1/4 与最小 G-MODEL，严格目标多项未达（详见 project-status §4/§6 与 v0.1-acceptance-matrix §6）；未测或未达目标仍标 `unverified`/失败。

---

## 5. 核心数据与接口契约

### 5.1 快照与证据

```text
Snapshot {
  snapshot_id, commit?, source_kind, subdir,
  inventory_policy_hash, manifest_hash, entries[]
}
FileEntry { path, size, language, kind, content_hash, eligible, skip_reason?, sensitivity }
Evidence { evidence_id, path, start_line, end_line, content_hash, excerpt_hash }
```

不变量：

- `path` 是 Git 风格仓库相对路径，内部比较区分大小写；写出前检查目标平台冲突、保留名与规范化形式。
- 行号为 1-based 闭区间；证据内容必须来自同一 `Snapshot`。
- 所有读取有字节上限；符号链接和 Windows reparse point 不跟随到快照外。清单层仓库级上限（文件数/总字节）在过滤前覆盖全部上报文件；单文件读取上限（`max_file_bytes`）只约束分类后 eligible（会被读取）的文件，被跳过或排除的文件从不读取，不因其大小拒绝整仓（ADR-025）。
- `manifest_hash` 由排序后的路径、类型、大小和内容哈希计算；commit 相同但过滤策略不同，snapshot 也不同。
- 本地 Git 仓库路径**记录解析出的 HEAD commit**：Git 适配器在 `prepare` 时解析 HEAD，canonical Snapshot 通过组装根注入的 additive 解析器取得该 commit（`SourceKind::Git`，ADR-031），frontmatter/state/report/index manifest 与 `citation_policy.resolved_commit` 写该 commit、`commit_reason=None`；remote 的 `--branch`/`--tag`/默认分支同样记录解析后的实际 commit。冻结的 `api:spi@v2` `Source` 对本地路径不携带 revision 字段，故 `--branch`/`--tag`/`--commit` 仅对 remote URL 生效，本地路径始终快照工作区当前 HEAD（ADR-031）。
- 非 Git 本地目录**不伪造 commit**：构造确定性内容快照（跳过 `.git`/符号链接/reparse point，未知扩展名语言归一为 `text`），`snapshot_id = "local-" + manifest_fingerprint`、`commit=None`、`SourceKind::LocalDirectory`；frontmatter/state/report/index manifest 记录 `local-directory-no-commit`。该模式不支持 revision 选择器与 remote 链接。

**证据生成流程**：系统读取代码 → 生成带行号证据块 → 分配页面内唯一 `evidence_id` → 将 ID、真实定位与内容发给模型；模型只能引用这些 ID。

### 5.2 页面计划与生成指纹

```text
PagePlan { schema_version, snapshot_id, plan_hash, scope, pages[], estimates, warnings[] }
PageSpec { page_id, kind, slug, title, order, module_ids, seed_files, depends_on, token_budget, selection_reason }
```

统一规划器单调收缩：

1. 识别模块、计算不依赖模型的评分和强制包含/排除项。
2. 生成最大候选页面集合，估算每页输入/输出上界与可选费用。
3. 超限时按固定顺序单调收缩：仅删 `priority > 2` 页（厚包拆页子页 13 → 文档信号页 6–12 → 包页 5/4/3），同 priority 依次按六因子 `scope_score_bps` 低者、BFS 深度深者、`package_root` 与 `section_path` 反字典序删除，每轮重算累计值并记录原因；`priority≤2` 的概览/架构（Overview/Architecture）、入口（Entry）与“其他模块索引”（合成索引 priority 0）免疫删除，免疫集超限则返回 `Partial` 原因。
4. 平局按路径字典序；达到下限仍无法满足硬限制时，在调用模型前失败并给出可操作建议。
5. 非 TTY 的显式范围/页数约束导致的收缩仍遵守 `--allow-partial`（exit 4）；`auto` 页数上限触发的系统收缩发布已规划子集并告警（exit 0）；`--dry-run` 预览始终 exit 0（参数/配置错误除外）；运行中成本耗尽产生部分结果，不受该参数阻断（ADR-022）。
6. 包识别、触发阈值与评分权重以 [product-spec.md](product-spec.md) §5.6 为唯一权威来源，代码不维护第二套漂移默认值；评分已按 ADR-052 落地六因子纯整数基点公式（`scope_score_bps`），planner 成本预算按逐页向上取整微美元累计与 `max_cost_cents×10_000` 比较（`BudgetLedger` 逐 attempt 美分结算不变）。
7. `auto` 页数：默认 `--planning deterministic` 下 ≤500 eligible 文件 → 10 页；≤5,000 → 18 页；>5,000 → 25 页；硬上限 30；少于 6 页输出内容不足警告；auto 上限触发的收缩不要求 `--allow-partial`（ADR-022）。显式 `--planning llm`（ADR-023）时 auto 以 30 硬上限约束模型候选选择（显式 `--max-pages` 仍硬约束）；模型只能引用系统候选 `unit_id`，校验/规范化/展开/收缩/可见性/文档信号/拆页/thin 仍由确定性规划器完成；接受的计划以结构哈希（不含大小/内容/预算/价格）+ 模型/prompt 版本冻结于 `.moonwiki/plan.json`，结构匹配时复用（0 规划调用），变化或 `--replan` 才重新规划；规划调用先 reserve/settle、计入运行 usage 与预算、失败/截断/无效/预算不足回退确定性并告警；`--dry-run` 与无变化/无模型场景不调用（可只读复用）。

**包图与依赖边（ADR-069）**：`src/core/graph` 保持纯函数、确定性、无 FS/网络/环境/时钟；`ManifestKind` 12 类与包根发现不变。`pyproject.toml` 解析 PEP 621 `[project].dependencies`/`[project.optional-dependencies]` 与 `[tool.poetry.dependencies]`（多行数组/引号/版本约束/注释/内联表 path；相对 path 保留，绝对路径与 `file://` 忽略；外部依赖沿用 `external_dependencies` 计数；重复去重/自依赖 neutral；坏语法 `malformed_manifest`；不解析 poetry group/PEP 735/三引号等）。Gradle 仅保守解析 settings `include` 与 `project(':...')`/`project(path: '...')` 内部模块引用（`settings.gradle(.kts)` 由 `collect_manifest_texts` 补充为 `ManifestText`、不作为包根；默认 `:a:b -> a/b`，检测到 `projectDir` 或复杂 DSL/字符串 GAV 依赖保守跳过，不伪造边）。`moon.mod` 解析 `import { "module@version" }` 内部边/外部计数/去重/自依赖 neutral（旧 `deps {}` 与 `moon.mod.json` `deps` 不解析）；`requirements.txt`/`Pipfile`/`setup.py`/`poetry.lock` 未实现。

**页面依赖 DAG 与结构覆盖（ADR-071/072）**：`src/core/plan/page_dependency_edges` 按真实跨页摘要消费推导确定性调度边（Overview 等待全部其它 included 页，Architecture 等待全部 module summary producer，边方向 `(dependent, dependency)` 与 `DAG::add_edge` 一致；普通树/拆分父子无内容依赖不建边，候选边稳定排序并剔除自环/重复/环），`Scheduler::build_from_plan` 保留 ready 排序/取消传播/settle/write-lock，异常环返回确定性错误不死锁；默认 legacy 页面集合/字节不变，`--structure-coverage complete` 仅 CLI additive 补齐缺失 Overview/独立 Architecture/Entry Flow（合成页 `is_structure_coverage_page`、身份 `section_path`、priority 2–3 受 `max_pages`/shrink/预算约束、排除 `package_visibility`/scope 重复统计、证据作用域为仓库/root 或 entry root、不造空壳、state v1 不新增字段并由 explicit/新页与 orphan 路径迁移，默认不切换）。产物公开/内部边界、schema v1 additive 兼容与破坏性升级规则见 [artifact-contracts.md](artifact-contracts.md) 与 [schemas/artifacts.schema.json](schemas/artifacts.schema.json)（ADR-070）。

两个哈希职责不同：

- `plan_hash`：页面身份、slug、依赖、范围、计划规则版本与快照的规范化哈希，用于结构 diff。
- `generation_fingerprint(page)`：PageSpec、实际证据哈希、prompt/schema 版本（含协议 token `page-json@1+citation-render@1+structure@2`）、provider/endpoint 身份、模型及 revision、语言、生成参数和语义工具版本的哈希，用于缓存与页面失效。

时间戳、run ID、事件顺序和估算费用不进入上述哈希。

### 5.3 页面 IR

**当前唯一发布协议是 PageJson**（`OutputFormat::PageJson`；`--output-format markdown` 已退役，CLI exit 2、模型 0 调用）。模型输出严格 JSON；未知字段、重复键和越界值被拒绝，不用正则“抢救”正文。

```json
{
  "schema_version": 1,
  "page_id": "modules/auth",
  "confidence": "medium",
  "blocks": [
    {"type": "heading", "level": 2, "text": "职责"},
    {"type": "claim", "kind": "fact", "text": "登录流程由 AuthService.login 发起。", "evidence_ids": ["ev_0001"]},
    {"type": "claim", "kind": "inference", "text": "该配置可能用于内部部署。", "evidence_ids": []}
  ]
}
```

- 支持 10 种 block：`heading / claim / paragraph / mermaid / table / code / list / callout / toc / citation`。
- 块字段契约单一真源（ADR-024）：`core/document` 的 canonical block field table 同时驱动严格解析器与提示词字段指南；`heading`/`paragraph`/`toc` 不接受 `evidence_ids`。恢复入口 `parse_json_recovering` 仅对“`paragraph` 且字段恰为 `type,text,evidence_ids`、ids 为非空合法字符串数组、text 合法”确定性规范化为 `claim(kind=fact)` 并记 warning；其他未知字段、空/非法 ids 或其他块携带 `evidence_ids` 仍拒绝，严格入口与 `page-json@1` schema 不变。
- 解析诊断内容无关（ADR-024）：`malformed-json` 的告警/修正指令只输出固定类别与白名单 schema 字段名（如 `unknown-field:evidence_ids`），绝不回显模型文本、路径或任意未知键。
- 输出语言（ADR-024）：`--lang` 必须进入提示词 style constraint、必需章节标题与本地化示例（zh 用中文 canonical；非 zh 用已接受英文 canonical 别名，其他标签安全化后写入固定模板），不能只作为 `ModelRequest.language` 元数据；校验别名与模板行为不变。
- `fact` 至少一个已知 `evidence_id`；`inference` 显式标注，可有证据但不能伪装成事实。
- 每页至少引用 5 个不同源文件；可用证据池天然不足 5 个时按可用数豁免并记录 `SourceExemption`，不为数量伪造引用；小作用域字数下限按可用源数缩放。
- 有效完整性契约（ADR-027）：完整预算按 DocKind 完整下限；compact（授予输出预算低于契约 token 需求）时提示词、生成门禁与 `validate --strict` 共用 `min(完整小作用域下限, max(预算可容纳正文字数, 完整下限 × 50%))`；逐章下限由同一有效下限派生。传入的持久化 compact 值被夹紧到 `[min(完整小作用域下限, 完整下限×50%), 完整小作用域下限]`，旧 state 缺字段时按完整契约。
- `title/slug/order/generated_at/commit/model/language/confidence` 由系统注入，模型不可覆盖；`sources` 由实际接受 evidence 去重排序。
- 普通文本按纯文本转义；原始 HTML、脚本、`javascript:`、data URI、远程图片和模型自创链接不进入产物。
- 引用链接由 `LinkResolver` 根据 evidence 与 `--source-links` 生成：`relative`（默认，按 `--out` 深度计算）、`remote`（必须绑定已解析 commit 与显式可信 `--source-base`；不自动读取 origin，ADR-032 明确）、`none`（保留 `path:Lx-Ly` 文本）。
- Mermaid 使用五类受支持图的安全 AST 与确定性序列化；禁止 `click`、`init` 指令、回调、`href` 和任意 HTML；非法单图可做一次降级为文字 callout，其余契约不满足则扣留。
- 页内结构（ADR-008 C1/C2）：C1 固定 H1/TOC/必需章节集合与顺序/附录“补充说明”；C2 系统图作为锚定章节首内容块注入，依赖边/文件图绑定真实 chunk 证据，模型图保留为补充图（必须带 `evidence_id`）；Architecture 缺带证据系统图由 `contract_missing_system_diagram` 阻断。
- 两阶段合成（ADR-018）：跨页摘要使用系统可验证的结构化单行（页面身份/DocKind/包根/计数/引用坐标），不含模型自由正文；固定不可伪造围栏 + 净化 + 合成页 system message 不可信声明。

### 5.4 公共库 API 与 SPI

```text
Session::open(config, git, model, embedding) -> Session
Session::generate(session, options, run_control) -> Result[GenerateReport, SessionError]
Session::update(session, options, run_control) -> Result[UpdateReport, SessionError]
Session::update_incremental(session, options, run_control) -> Result[IncrementalUpdateReport, SessionError]
Session::validate(session, options, run_control) -> Result[ValidateReport, SessionError]
Session::search(session, options, run_control) -> Result[SearchReport, SessionError]
Session::export_index / rebuild_index(session, options, run_control) -> Result[IndexReport, SessionError]
Session::close(session) -> Unit
```

稳定语义：

- 所有路径显式传入；无隐式网络、无全局配置、无环境后门。
- `RunControl` 含取消令牌和进度 sink，不暴露实验异步运行时类型。
- 新增可选字段保持 minor 兼容；删除、改义或改变默认安全语义需要 major。
- `api:spi@v2` 已冻结；`api:session@v2` 只允许 additive（ADR-069 新增 `search_hit_symbol`/`validate_remote_username`；`core/retrieval` 新增 `symbol_from_parts`，`Chunk::symbol` 委托；`platform/git` 新增 `validate_remote_username`；不改 state v1/索引 schema v1/PageJson token/六 `model.*` 键）。`services` 只承诺以下 4 类可替换边界：

```text
GitAccess:
  prepare(source, policy, cancel) -> SnapshotHandle
  manifest(snapshot) -> stream<FileMetadata>
  read(snapshot, path, byte_limit) -> Bytes
  compare(previous, current) -> ChangeCandidates?
  churn(snapshot, window) -> ChurnData?

ModelProvider:
  capabilities() -> ModelCapabilities
  complete(ModelRequest, cancel) -> ModelResponse

EmbeddingProvider:
  capabilities() -> EmbeddingCapabilities
  embed(EmbeddingBatch, cancel) -> EmbeddingResponse

ProgressSink / CancellationToken:
  emit(RunEvent) / cancellation_state + registration
```

- `ModelRequest` 包含完整消息、模型/revision、schema、语言、温度、最大输出 token 和 request ID；`ModelResponse` 包含文本、finish reason、usage 及 `usage_estimated` 标志。provider 适配器不自行重试，避免绕过预算和事件。
- 当前实现状态：PageJson 唯一协议、证据白名单、渲染/审计、`LinkResolver`、系统图、结构化摘要均已接入主路径；`EmbeddingProvider` DTO 与适配脚手架存在，但 v0.1 的 `--embed` 被拒绝（ADR-001），不产生 hybrid 声明。

### 5.5 CLI 与插件契约

- 命令、参数与退出码以 [product-spec.md](product-spec.md) §6 与 [operations-and-release.md](operations-and-release.md) §3 为准；只有 `cli` 将领域错误映射为退出码。
- `--json` 时 stdout 只输出 NDJSON；诊断和警告走 stderr；`run_finished` 携带最终结果摘要。
- VS Code 插件只 spawn CLI，不读取内部状态、不复制业务逻辑；插件本身为 v0.2，0.2.2 仓库内薄封装已交付并通过官方 VS Code 1.151.1 真实 Extension Host 验收（Marketplace 未上架，ADR-061）。ADR-073 新增第 6 个命令 `moonwiki.search`：选择本地工作区目录与查询词后薄封装 `mw search <query> --json --limit 10`（`shell:false`、`windowsHide:true`、零模型、不读取/不注入 API Key、不读 `.moonwiki/state.json`），解析 `run_finished.hit_details`（兼容缺失 additive `symbol`）QuickPick 展示 `path:start_line-end_line`/symbol/heading/snippet，并在工作区边界内打开源文件定位 `start_line`。ADR-074 增加离线确定性 VSIX 打包（`packaging/package_vsix.js`，零 npm 依赖；`extension.vsixmanifest`/`[Content_Types].xml`/`extension/**`、含仓库 LICENSE、排除 test；`package.json` 许可 Apache-2.0），并验证官方 VS Code 1.151.1、Qoder CN IDE 1.46.0、Trae CN 1.107.1 隔离安装及官方 VS Code 真实 Extension Host 从已安装 VSIX 激活 6 命令与 `moonwiki.search`（Marketplace/Open VSX 上架仍未执行）。
- **MCP Server（已实现，ADR-065）**：`mw mcp [source] [--subdir <path>] [--out <dir>] [--index <dir>]` 为只读 stdio JSON-RPC 2.0（换行分隔、UTF-8；stdout 只允许协议响应且经 `real_stdio()` 逐行 flush，诊断走 stderr；stdin EOF exit 0；单行上限 1 MiB；不支持批量数组）；方法 `initialize`（协商 `2024-11-05`/`2025-03-26`/`2025-06-18`）、通知不回包、`ping`、`tools/list`、`tools/call`；错误 -32700/-32600/-32601/-32602，工具执行失败 `result.isError=true`；仅暴露 `search`/`read`/`coverage` 只读工具，`search` 复用 CLI 预构建索引/仓库配置收窄/`Session::search`（`hit_details` 与 `mw search --json` 同源），`read` 白名单仅索引 `chunks.jsonl` 源码路径或 `<out>/` 下 `.md`/`.json`（默认 120 行/上限 400 行/文件 ≤2 MiB/输出 ≤512 KiB；拒绝绝对路径、`..`、反斜杠、`.moonwiki/**`、`.git/**`、未索引路径），`coverage` 只读 `<out>/coverage.json` 标量摘要；仅本地源（远程 URL exit 2），不读 `.moonwiki/**` 内部 state、零写文件、零模型、零网络、零缓存、不新增可信配置键。**只读边界（ADR-073）**：MCP 定位为只读检索接口，只保留 `search`/`read`/`coverage` 三工具，不增加生成/更新/校验/配置/doctor 等写工具，不提供 HTTP/SSE/Streamable HTTP、resources/prompts；如需写能力必须另行 ADR + 威胁模型（ADR-074 复核申报书未要求 MCP 写工具，从第一性原理保持只读检索）；`hit_details` 的 additive `symbol` 与 CLI/workspace 同源（ADR-069），不改变既有 hits/字段/排序/错误语义。
- **CI 模板（已实现，ADR-066）**：`mw init --ci <template>` additive（无参数 `init` 行为/输出不变），写入走注入 `FileSystem`、已存在文件绝不覆盖并报告 skipped、按需创建父目录；`github`/`gitlab` 为离线校验模板（零凭据、无 `secrets.`/`sk-`，按 `CLI_VERSION` 渲染 Release 归档名与 `SHA256SUMS`，`sha256sum -c SHA256SUMS --ignore-missing` 校验后解压 `mw` 入 PATH，运行 `mw --version` 与 `mw validate --strict --out wiki`）；`github-refresh`/`gitlab-refresh` 为 opt-in 刷新模板（schedule、模型凭据只经 CI secret/protected variable→环境变量名 `--token-env MOONWIKI_TOKEN`、显式 `--provider/--model/--base-url` 待替换占位值、job token 提交 `wiki/` 与 `.moonwiki/state.json` 并 `[skip ci]`、注明所需权限）；未知模板/标志 exit 2；模板内嵌字符串，单二进制无运行时数据文件；真实远程 CI/资产下载 `unverified`。
- **多仓库工作区（已实现，ADR-067）**：`mw workspace search <query> [--workspace <path>] [--limit <n>] [--json]`、`mw workspace coverage [--workspace <path>] [--json]` 与 `mw mcp --workspace <path>` 只读聚合独立本地成员仓库（不可信 `.moonwiki-workspace.toml`，仅 `[[member]]` 的 `id`/`path` 与可选 `out`/`index`；未知键与 provider/model/base_url/token/凭据/proxy/CA/pricing/url 等信任域键忽略并按 key 名告警且不回显值；重复 id/path、越界/绝对/远程路径、坏 TOML、缺键、空清单 exit 2；成员仓库 `.moonwiki.toml` 仍按其自身安全白名单收窄，若声明收窄则绕过预构建快路径从源重建以确保生效）。不变量：成员身份仅来自清单 id 与其自身产物，不合并/伪造全局 commit；不读取成员 `.moonwiki/state.json` 或任何内部 state；不写工作区状态文件、不创建/修改成员产物、不生成联合 Wiki；state v1/PageJson token/索引 schema v1/`api:spi@v2`/六 `model.*` 键不变；聚合排序（score 降序；member id/path/start_line 升序再 end_line/id 升序）、命中合并、清单信任过滤与覆盖率比例计算全部位于 `src/core/workspace` 纯函数（同输入同输出、无 FS/网络/环境/时钟），仅经 `api:session@v2` additive 暴露，`src/cli` 只做 FS 读取、逐成员 `Session::search` 编排与格式化；`--json` 输出确定性 `run_finished` NDJSON（`run_id="moonwiki-workspace"`），无时间戳/run ID 随机值；缺索引/wiki/目录成员仅告警并标 partial（缺目录列 `missing_members`，缺索引回退源并列 `degraded_members`，缺 wiki 产物告警），不整体失败；覆盖率读数求和、比例按聚合和重算，目标分母固定 ADR-042 `graph_analyzed/eligible_code`，`eligible_supported_code` 仅信息字段绝不作分母，任一纳入成员缺 `eligible_code` 省略该比例并告警，无可聚合成员 exit 2（MCP `isError`）；MCP workspace `search` 跨成员聚合（hit 带 `member`）、`coverage` 聚合、`read` 必带 `member` 且按成员索引 chunks + `<out>/` `.md`/`.json` 白名单（仍拒绝绝对路径/`..`/`.moonwiki/**`/`.git/**`/未知成员/未索引路径），单仓 MCP 行为不变。
- 反馈通道三分（ADR-019/ADR-012）：
  - **人类状态通道**：stderr 里程碑行（`--no-progress` 可关、`--json` 隐含关闭、无 ANSI/光标控制，`elapsed`/ETA 由 CLI 注入时钟计算）；
  - **机器事件通道**：`--json` stdout NDJSON，CLI 注入 `ts` 并保证同 run `seq` 单调；`real_stdio` 每行 `out` 后经 native stub 刷新 stdout（ADR-061），保证管道/文件下事件逐行到达消费者（如 VS Code 插件）；
  - **持久化报告**：`report.json` 确定性产物，不含墙钟时间/run ID 依赖的哈希字段。
- 事件词汇使用既有 `RunEventPayload`（`Stage`/`Metric`/`Text`/`Error`）+ 稳定 kind：`generate.phase.start/done`、`generate.metric`、`page.start/done/failed`、`model.attempt.start`、`model.attempt`、`model.retry/failed`、`index.export.start/done/progress` 等；新增事件/可选字段属于同一 major 兼容扩展。`model.attempt.start`/`model.attempt`（ADR-028）以 Text 固定键值记录每次模型尝试的 page/attempt/token 用量/finish/cache/error（缓存命中为 attempt=0、cache=hit、tokens=0），只含固定标签与数字，不含 prompt/response/凭据。
- 进度事件可按页限流/合并；**模型 usage、预算、页面终态、校验、错误和 run/stage 终态事件不可丢弃**；NDJSON 慢消费者使用有界队列与背压，关键事件写失败必须进入可诊断失败。
- 每条可操作告警在 stderr 恰好打印一次（`cli/warnings.mbt` 单点渲染）；逐条敏感 finding 属 InternalOnly，只保留 `report.json` 的聚合计数。

### 5.6 持久化产物契约

| 产物 | 契约 |
|---|---|
| `wiki/*.md` | 树形路径页面（`overview/`、`architecture/`、`layers/`、`flows/`、`api/`、`modules/`、`index/other-modules/`、信号页等；`--structure-coverage complete` 可补独立 `architecture/repository` 与 `flows/repository` 等合成页）；frontmatter 固定 9 字段（title/slug/order/generated_at/commit/model/language/confidence/sources）；`generated_at` 当前为确定性占位 `1970-01-01T00:00:00Z`，`commit` 无 commit 快照写 `local-directory-no-commit` |
| `wiki/SUMMARY.md`、`wiki.md`、目录索引页 | 均由同一 PagePlan 和已接受 IR 生成；`wiki.md` 仅 `--single-file`；单文件保留目录、全部已接受页面、图与引用 |
| `coverage.md/json` | 同一 Coverage 对象渲染；包含 eligible/analyzed/skipped/uncovered/indexed/documented 与已实现的 `graph_analyzed`/`graph_analyzed_ratio_bps`（分母仍为全 `eligible`）、范围内口径说明、deep/thin/listed 与排除原因；收缩时顶部 `## 范围说明` + 纳入命令；`with_code_denominators` 附加后 additive 输出 `eligible_code`/`eligible_supported_code`/`graph_analyzed_code_ratio_bps`（≥90% 目标口径分母为 `eligible_code`，已实现；不进入 `report.json` 的 coverage 哈希负载或 `report_hash`，未附加时不输出；ADR-042/048） |
| `report.json` | schema_version；工具/模型/provider/commit/snapshot/计划与实际页、页 outcome/evidence/`pages.manual_edit_preserved`（ADR-032）、`generation` 与 `pages[].slot_fallback`（仅非 llm 生成器，additive、不入 report_hash；ADR-033）、token/usage_accounting、校验、警告分组、覆盖率（含 ADR-028 `analyzed_ratio_bps`/`indexed_ratio_bps`/`documented_ratio_bps`，分母均为 eligible）、可见性、源码引用占比门禁、symbols、sensitive_scan、partial/cost_capped、legacy_layout_detected、additive `reasoning_diagnostics`（仅附加时输出，且显式排除于 `report_hash`，ADR-048）；`coverage` 内不含 `eligible_code` 等新分母字段；确定性内容产物，不含墙钟时间/阶段耗时（真实耗时只在事件流与 ledger v2，ADR-028） |
| `.moonwiki/scope.json` | schema_version；记录 scope/selected/deep/thin/excluded/原因、scores（六因子 `score_basis_points` 0..=10000，ADR-052）、budget_pages、contracted |
| `.moonwiki/state.json` | schema_version + 页面 provenance（页面身份、status、last_generated_hash、observed_hash、generation_fingerprint、pending_regeneration、deps、source_commit）、citation_policy、commit_reason、prompt_version token、complete；非 llm 可选 `generator`/`slot_schema_version`（ADR-033）；只含可安全提交的确定性状态 |
| `.moonwiki/ir/<...>.json` | 模板化后的 PageIr 侧车，供 `mw validate`/`--strict` 复算引用、契约与源码占比门禁 |
| `index/chunks.jsonl`、`index/manifest.json` | chunks 行含 schema_version、id、path、start/end_line、language、kind、heading_path、content_hash、text；manifest 含 schema_version、去凭据 repo_url、commit、generated_at、统计、languages、index_mode、complete、bm25_index、skipped/commit_reason |
| `index/bm25/` | 私有确定性格式（manifest/docs/postings），可演进；公共 JSONL/manifest 兼容承诺不变；随发布事务原子写入；边界/版本规则见 `docs/artifact-contracts.md`（ADR-070） |
| `mkdocs.yml`、`vectors.bin`（原规划名 `vectors.sqlite`，ADR-044） | **当前不产出**；向量文件属 qrels 基线条件触发的 v0.2 目标（未实现；qrels 基线已落地但 ADR-049 裁决暂不触发向量实现；纯 MoonBit 二进制格式、不引入 SQLite 依赖，本地工作区落盘不默认建议提交 git，ADR-001/044/049） |

所有 JSON/JSONL 使用 UTF-8、LF、稳定键序和稳定集合顺序；公开产物（report/coverage/scope/index manifest/chunks/PageIr）与内部确定性格式（state v1/bm25 format_version 1/缓存）边界及 schema v1 additive 兼容规则以 [artifact-contracts.md](artifact-contracts.md) 和 [schemas/artifacts.schema.json](schemas/artifacts.schema.json) 为准（ADR-070）；正文允许模型波动，schema、计划、索引和覆盖率的确定性哈希不包含时间戳。确定性报告不含墙钟时间，因此 `generated_at` 保持确定性占位，真实耗时只出现在终端状态行、带 `ts` 的运行事件与由事件派生的 ledger v2（ADR-028；报告不声称提供计时）；provider 推理诊断（`reasoning_diagnostics` 聚合，已实现）按 ADR-043/048 写入 ledger/事件 KV 与显式排除于 `report_hash` 的 `report.json` 诊断区，不改变 `report_hash`。

---

## 6. 核心流程

### 6.1 冷启动与全量生成

```mermaid
flowchart LR
  SRC[Source] --> TRUST[信任域与限制校验]
  TRUST --> SNAP[安全获取只读快照]
  SNAP --> INV[清单/过滤/敏感信息策略]
  INV --> GRAPH[模块图与置信度]
  GRAPH --> PLAN[统一范围/页面/成本计划（可选编辑规划选择→确定性展开/回退）]
  PLAN -->|dry-run| DRY[只输出计划]
  PLAN --> IDX[切块与 BM25/预构建索引]
  IDX --> CTX[证据表与上下文打包]
  CTX --> DAG[按 PageSpec 依赖调度]
  DAG --> GEN[预算预留/模型调用/结算]
  GEN --> VAL[结构/证据/链接/Mermaid/契约校验]
  VAL -->|一次有界修复| GEN
  VAL --> AUDIT[渲染引用审计 + 源码占比门禁]
  AUDIT --> PUB[完整或显式部分发布]
  PUB --> REP[报告/覆盖率/state 最后提交]
```

- 模块、流程和 API 页优先生成；架构/概览只等待其真实依赖；完成顺序不影响最终导航顺序。
- 每页最多 3 个自适应回合（ADR-022）：截断可在已声明 provider 上限更高且无显式覆盖时升级一次，否则/升级后做一次 compact 重试（Length 下同预算盲 compact 受 ADR-050 分流限制，推理指导重试不切 compact 下限；页级真实调用 `attempt` 跨回合单调递增、缓存命中 `attempt=0`）；非法/引用失败/硬校验失败做只含固定诊断的定向修正（每页 3 回合内最多两次，ADR-059；`malformed-json` 携带 ADR-024 内容无关字段级诊断，如 `unknown-field:evidence_ids` 时定向说明 paragraph/claim 形状，`invalid-references` 修正指令同时要求严格单 JSON 对象；最终 `malformed-json` 扣留也记录内容无关诊断）；网络重试另有统一上限；所有尝试都先预留预算并独立结算。
- 规划阶段（ADR-023）：`--planning llm` 最多 1 次规划调用（候选≤60、按上下文窗口裁剪、输出≤2048、响应≤64KiB/决策≤128），严格 JSON 校验后只保留候选 id 的闭集动作，合并环/非法目标确定性归并；任何失败回退确定性计划并告警（仅取消中止），不阻断生成；模型原文不进入报告。
- 信任硬门禁（引用/证据审计、链接、Mermaid、frontmatter、页面结构与占位空壳）失败才扣留为占位（只写占位 Markdown、不写 IR 侧车）；完整性软质量（字数/逐章/来源数/图表数）默认记录警告并发布可信页面，`--strict-quality` 才阻断；坏引用不得夹带发布。
- 失败页可使用明确占位；SUMMARY 不链接不存在的页面，部分集合内跨页链接必须可解析。
- 单文件由同一批已接受 IR 生成，不重新解析 Markdown。

### 6.2 增量更新

```text
读取并校验 state
  → 获取当前快照与 manifest
  → 构造目标 PagePlan + 每页 generation_fingerprint
  → 比较旧/新 manifest 与每页状态
  → Git diff 仅在历史兼容时加速候选枚举
  → 标记 regenerate / preserve / pending / orphan / index-only
  → 执行最小页面集合
  → 全局校验并发布
```

正确性规则：

1. **旧、新 manifest 和内容哈希是最终依据**。`git diff` 漏报时不得改变结果。
2. 上一 commit 不存在、不是当前历史可用祖先、仓库被替换、状态损坏或无法构造可信旧清单时，退化为全量分析，不猜测增量。
3. 重命名和删除同时作用于模块归属、页面依赖、链接和索引；计划删除页列为 orphan，不自动删除用户文件，孤立页不得留在新 SUMMARY 中。
4. 即使某文件未成为旧页面证据，只要它改变模块图、种子选择、计划或摘要，也按新指纹使相关页面失效。
5. 人工修改通过 `disk_hash != last_generated_hash` 判定：默认保留，记录 `needs_review` / `pending_regeneration` / 报告 warnings；`mw validate` 失败 exit 6 并附 `mw update --force` hint；`--force` 才覆盖。报告 `pages.manual_edit_preserved` 独立记录被保留的人工修改 page id（ADR-032，排序去重、非空时序列化；同时保留 warnings/state 的 `needs_review`/`pending_regeneration`）。
6. 保留页、占位页、失败页和 pending 页在后续每次 update 都重新对目标指纹求值，不因全局 commit 前进而永久跳过。
7. 无变更 0 次生成模型调用的严格定义：快照相同、所有页面生成指纹相同、上次完整、无 pending/preserved-stale/placeholder，且现有产物与索引校验通过。
8. 模型、prompt、语言、证据或 schema 变化不属于“相同指纹”；有完全匹配缓存时可 0 调用（模型响应缓存已实现，默认开启，`--no-cache` 可关闭；见 §7.3），否则进入再生成集合；仅失败或预算停止时可保留旧页并标记 stale，不静默宣称最新。
9. `--scope changed` 在 generate/update 路由到同一 state 驱动增量引擎；缺可信旧 state/无法可靠映射时 exit 2；无变化 0 调用；输出固定 `wiki`，不接受 `--single-file`/非默认 `--out`。
10. 旧协议 state 不会静默沿用：无人工修改自动全量重生成并告警；有人工修改未 `--force` exit 2；`--force` 后重生成并写新 token。旧扁平布局只 warning + `legacy_layout_detected`，不自动删除/迁移。

### 6.3 `validate`、`search` 与 `index rebuild`

- 三者默认零网络、零模型调用；`validate` 从持久化 Markdown/frontmatter/IR 侧车和可用快照证据重建校验视图，不能只校验内存 IR。
- 若缺少对应快照或 IR 侧车，`validate` 可检查结构和内部链接，但必须把源码行号检查标为 `unverified`，不能返回完整通过。
- `validate` 默认执行链接、Mermaid、frontmatter、引用与渲染引用审计；resolver 优先读取 state `citation_policy`（旧 state 缺字段按形状推断并 warning，混合/不可重建 fail closed）；`--strict` 额外要求 warnings=0、无 unverified、严格 frontmatter、页面契约通过、源码引用占比门禁同口径 exit 6。
- `search` 优先加载 `.moonwiki/index/bm25/` 预构建索引（通过 manifest/完整性/版本校验），不读取源码；缺失/损坏/不兼容 warning 并回退内存重建，`index_source` 如实标 `prebuilt|memory`；`--json` 保留摘要并 additive 输出 `hit_details`（含查询时按 `symbol_from_parts` 推导的 `symbol`，磁盘 chunks/manifest/bm25 字段与 `content_digest` 不变）、`warnings`；workspace/MCP `hit_details` 同源带 `symbol`；部分索引如实显示 `partial`。
- `index rebuild` 只重建 chunks/manifest/bm25 与索引 manifest，不推进页面生成状态，不调用生成模型；`--embed` 在 v0.1 被拒绝。

---

## 7. 持久化、事务与缓存

### 7.1 状态模型

`state.json` 当前 schema v1（字段在实现中 additively 扩展）：

```json
{
  "schema_version": 1,
  "commit": "<target-or-current-sha-or-null>",
  "snapshot_id": "<hash>",
  "commit_reason": "local-directory-no-commit?",
  "last_complete_commit": "<sha-or-null>",
  "complete": false,
  "plan_hash": "<sha256>",
  "generation_policy_hash": "<sha256>",
  "prompt_version": "page-json@1+citation-render@1+structure@2",
  "index_schema": 1,
  "citation_policy": {"mode": "relative", "output_dir_depth": 1, "remote_base": null, "resolved_commit": null, "min_source_citation_ratio_bps": 6000},
  "pages": {
    "modules/auth": {
      "status": "pending",
      "source_commit": "<sha-or-null>",
      "last_generated_hash": "<sha256>",
      "observed_hash": "<sha256>",
      "generation_fingerprint": "<sha256>",
      "pending_regeneration": true,
      "deps": [{"path": "src/auth/login.ts", "hash": "<sha256>"}],
      "summary_hash": "<sha256>"
    }
  }
}
```

- 可提交的 state 只含确定性 provenance 和页面状态，不含绝对路径、Token、代理信息、PID、主机名、锁或 journal。
- 逐页可选 `compact_min_chars`（ADR-027）记录 compact 输出预算下确实降低的完整性下限；仅在实际降低时写出，正常/旧 state 字节不变。`mw validate --strict` 读取该字段并按同一公式夹紧后复用，缺失时按完整契约。
- 非 `llm` 生成器可选 `generator`/`slot_schema_version`（ADR-033）仅在 hybrid/deterministic 时写出，并纳入非 llm 的页面生成指纹与 generation_policy_hash（模式切换按既有指纹/人工修改/`--force` 规则处理）；llm state 字节不变，schema 版本仍为 v1。
- `complete=false` 时，`commit` 不得被解释为“所有页面均来自该 commit”；每页 `source_commit/status` 才是事实。
- 损坏或未来 major 的 state 不得被静默改写；先报错并提供重建路径；旧 state 缺 `citation_policy` 时按形状推断回退并 warning，混合/不可重建 fail closed。

### 7.2 发布事务

不承诺不存在的“跨平台非空目录整体原子替换”。采用以下协议：

| 场景 | 协议 | 崩溃保证 |
|---|---|---|
| 新目录完整发布 | 同级 staging 写完、fsync、校验；目标不存在时 rename | 目标要么不存在，要么完整 staging；失败清理 staging |
| 已有目录完整更新 | 获取 OS 锁；写 journal；逐文件 temp+fsync+rename；必要时保留恢复备份；全部完成后最后写 state | 下次启动依据 journal 完成或回滚，state 不提前承认混合状态 |
| 显式部分发布 | 仅发布通过校验的页面/占位和自洽导航；每页保留真实 provenance；报告 `partial=true` | 不把目标 commit 标为完整；后续 update 重新协调 pending |
| 索引 | 临时目录构建，最后写 manifest 作为提交标记 | 无 manifest 或 hash 不符的索引视为不可用并重建 |

- journal 阶段：`prepared` 记录目标文件/hash/恢复备份；全部页面、导航、单文件、索引、coverage/report 写完并 fsync 后写 `committed`；随后原子写 state；最后写 `done` 并清理。恢复时未到 `committed` 一律回滚，已到 `committed` 则校验全部目标 hash 后完成 state；hash 不符则恢复旧版或将 workspace 标为必须全量重建。
- 限制：多文件更新期间外部读者可能看到短暂旧/新文件并存；系统保证**无半文件、可恢复、最终自洽**，不是跨平台多读者快照隔离。
- 锁依赖 OS 互斥/文件锁，不以 TTL 抢占活跃进程；journal/备份/staging 与目标在同一文件系统，禁止跟随预存 symlink/reparse point。
- 二次 Ctrl-C 可强制结束进程，但恢复记录必须先持久化；磁盘满/权限失败时停止后续提交并保留可诊断现场。
- 当前离线测试覆盖 journal/恢复/锁冲突；真实 committed 阶段 kill、断电与磁盘满矩阵尚未验证（project-status §6）。

### 7.3 缓存

| 缓存 | 当前状态 | 完整身份键/安全要求（实现时必须满足） |
|---|---|---|
| 仓库/bare 快照 | **已实现**：远程 git bare 缓存位于当前用户 OS 缓存目录（不在不可信 checkout 内） | 去凭据 canonical source + commit + 获取策略；owner-only；完整性校验；损坏重建；拒绝链接跨缓存根 |
| 模型响应 | **已实现**：用户 OS 缓存目录；`generate`/`update`/`update --scope changed` 默认开启，`--no-cache` 关闭；dry-run 不挂载；hybrid 沿用页面级复用（完整 messages 变化自动失效），槽位级缓存未启用；实现细节见 wiki-generation-design §5.7/§5.12 与 project-status | provider + endpoint 身份（含 api_version/deployment）+ 模型/revision + 完整 canonical request + schema + 生成参数 + `reasoning_effort` + 脱敏策略版本（`model_cache_key_version` = `moonwiki-model-cache-key@2`，旧 `@1` 记录按 miss 处理，ADR-047）；`put-if-absent`；冲突不覆盖并记录；不假定同键响应语义等价 |
| 确定性编译 | **已实现**（ADR-033 Phase 4）：用户 OS 缓存目录 `moonwiki/deterministic-cache`，仅 hybrid/deterministic 使用；`--no-cache` 同时关闭；独立内容键（PageFacts 全字段+语言+协议/键版本）；严格 4 字段 JSON 记录（schema_version/key/payload/checksum，单条上限 16 MiB，owner-only/put-if-absent）；命中仍重解析 PageIr 并走完整门禁；损坏/不兼容 warning miss 并重编译 | 键只含已净化事实/无凭据/时钟/run id；内容不可信；prepare/read/write 复用 owner-only 存储机制 |
| embedding | **未实现**（qrels 基线条件触发，ADR-001/044） | 目标位于用户 OS 缓存目录 `moonwiki/embedding-cache`；provider/endpoint + 模型/revision + 维度 + 规范化内容 hash + schema；与模型缓存同级保护，`--no-cache` 关闭 |

- endpoint 身份包含规范化 scheme/host/port/base path，不含 userinfo、Token 或敏感 query。
- 缓存可能含私有代码与模型响应，物理位置在用户 OS 缓存目录；Unix 使用 owner-only 目录/文件权限，Windows 使用当前用户 ACL；拒绝通过链接跨越缓存根。
- 缓存只是优化：删除缓存可改变模型正文和延迟，但不得改变安全策略、计划、索引算法或覆盖口径；缓存命中不重复计费；反序列化失败/版本不兼容/校验和不符按 miss/固定 warning 处理，不执行其中内容。确定性缓存条目为 `{"schema_version":1,"key":...,"payload":<严格 PageIr JSON>,"checksum":...}`；`--no-cache` 同时禁用模型响应缓存与确定性编译缓存。

---

## 8. 可靠性、性能与评测

### 8.1 并发、预算与降级

| 控制 | 契约 | 当前状态 |
|---|---|---|
| 调度/并发 | PageSpec DAG；默认模型并发 1（串行、字节/事件顺序不变）；opt-in `--concurrency N` 上限 4（仅 llm），同 rank ready 页由原生隔离 worker 执行同步 provider/HTTP 桥；父进程拥有计划/DAG/预算/事件/发布权威，结果按 Plan 顺序确定性归并；磁盘枚举/Git 独立上限保留 | 已实现（ADR-029/038 并发；ADR-071 真实页面摘要依赖边，离线 Fake/Replay 契约验证）；Windows 本地 mock HTTP 实机 worker 回归与授权真实模型单样本 1/2/4 对照已完成（ADR-039）；多模型/多仓/更高并发统计与外部故障边界 `unverified` |
| 背压 | 文件、chunk、HTTP、事件使用有界队列；不无上限常驻内存 | 契约保留；大仓库驻留内存未实测 |
| 超时 | 连接/TLS 默认 15000 ms；响应/头/生成默认 300000 ms；`--timeout-ms` > 用户配置 `model.response_timeout_ms` > 默认；启动行输出 effective timeout/模型画像，短于推荐时预检告警 | 已实现（ADR-037，platform/local 两阶段 deadline + 纯模型画像；真实网络/模型表现 unverified） |
| 预算 | 每次模型/embedding 尝试先 `reserve(worst_case)`，结束后 `settle(actual)`；取消/异常释放未用预留；模型 attempt 预留按实际 prompt chars/4+64+请求输出上限，不直接取 planner 整包字节估算（ADR-037） | 已实现；失败/取消无 usage 走 `release_unknown` 记入 `unknown_*`，不静默当 0；并发在途预留之和受 `--max-tokens/--max-cost` 约束，worker 崩溃/超时/取消同样记 unknown（ADR-038） |
| 重试 | 仅 429、可重试 5xx、provider 408 等按分类重试；本地 response/connect deadline 超时不原样重试；尊重 Retry-After；指数退避 + 有界抖动；鉴权/配置/协议错误不重试 | 已实现（`app/runner/retry`）；连续 3 次同类本地超时/上游协议/传输基础设施失败且尚无成功模型页时运行级熔断并跳过剩余模型页面（ADR-037，聚合告警含超时/模型/建议） |
| 输出恢复 | 每页最多 3 个自适应回合：截断升级（仅已声明上限且无显式覆盖）或按 ADR-050 分流的推理指导/定向 compact 重试（禁无裕度满预算盲同预算 compact）；非法/引用/硬校验最多两次定向修正（每页 3 回合内，ADR-059；带 ADR-024 内容无关诊断，最终 `malformed-json` 扣留也记录诊断；恢复入口仅做 Mermaid 降级与精确 `paragraph.evidence_ids`→`claim(fact)` 规范化并记 warning）；compact 时有效完整性下限按 ADR-027 与生成门禁/`validate --strict` 同口径；恢复错误保留原始扣留原因 | 已实现（ADR-022/024/027/050/059，generate/update/增量共用）；真实 provider 恢复率 `unverified`（R3 单页双次可修复失败场景由 ADR-059 离线回归覆盖） |
| 编辑规划 | `--planning llm`：1 次有界调用（候选 unit_id 选择）、严格校验/规范化/确定性展开、失败回退；规划用量 reserve/settle 并计入预算与报告；持久计划结构键匹配复用 | 已实现（ADR-023，generate/update/增量共用）；真实模型规划质量/服从性/成本 `unverified` |
| 生成器模式 | `--generator llm|hybrid|deterministic`：hybrid 每页一次多槽位调用、逐槽位解析/回退、失败隔离、最多 1 次削减槽位重试、≥4 页且回退率 ≥5000 bps 自动降级确定性并写 warning；deterministic 零模型零预算零网络；`--generator llm` kill switch；三模式共享 PageIr/模板/渲染/审计/契约/发布 | 已离线实现（ADR-033 Phase 0–5，默认仍 `llm`）；ADR-035 预注册真实评测已执行（关键门槛失败/未验证），默认切换未批准（详见 project-status §4/§6） |
| 费用 | `--max-cost` 是依据用户价格表与本地 usage 的估算硬限制，不是账单保证；未知 revision/价格显式标记 | 已实现；真实 provider 账单与 unknown 占比未验证 |
| 总预算 | 单次运行预算包含生成与 embedding 各次尝试；embedding 当前未启用 | per-run ledger 无全局单例；**不跨 update 累计**（后续优化） |
| 降级 | embedding 失败可降级 BM25；语言解析失败降级目录图并标低置信度；图失败降级文字；引用失败不能降级为无引用事实页 | 引用/图降级已实现；embedding 未启用 |
| 取消 | 一级停止新任务并等待短暂收尾；二级终止；所有路径写可用部分报告或说明无法写报告原因 | 已实现；状态/取消测试离线覆盖 |

### 8.2 指标定义与当前落地状态

| 维度 | 指标 | 口径/门禁 | 当前状态 |
|---|---|---|---|
| 质量 | CodeWikiBench 风格分 | 固定 rubric、judge、commit、配置；M 档 ≥70，报告中位数与方差 | 2026-12-23 真实 judge S/M/L 78.75/74.17/76.59（抽样 runs=3 方差 0）；人工抽样/repowiki 对比 `unverified` |
| 引用 | 定位有效率 | 路径、行号、快照、证据 ID 均有效；目标 100% | 渲染引用审计已实现（4 类 `citation_*`） |
| 引用 | 断言支持度 | 独立 judge + 人工抽样判断证据是否支持文字；单独报告 | 2026-12-23 真实 judge S/M/L 抽样 0.971–1.0；R2 S GLM support 0.9191 未过，离线定位为 600 字符截断（ADR-054），R3 `support-judge-v2` 复测非劣全过（S 0.9481 vs 0.9810、M 1.0 vs 0.9880，margin 0.05）；R4 非劣全过（S 0.9516 vs 0.9882、M 0.9741 vs 0.9870）；人工抽样未执行（`unverified`） |
| 图 | 发出图校验率 | 发出的图通过安全子集校验，目标 100%；另报官方 parse 对拍与文字回退率 | 内部安全子集校验已实现；真实误报/漏报未验证 |
| 覆盖 | 图分析覆盖率 | 已输出 `graph_analyzed_ratio_bps` = `graph_analyzed / eligible`（分母含非代码 eligible 文件）；≥90% 目标承载口径为 `graph_analyzed / eligible_code`（ADR-042），同时另报 `eligible_code`/`eligible_supported_code` 分母计数 | `graph_analyzed`、`graph_analyzed_ratio_bps` 以及 `coverage.json/md` 的 `eligible_code`/`eligible_supported_code`/`graph_analyzed_code_ratio_bps` 均已实现（ADR-048/051/053/057，Go/Python/Java/Vue SFC 符号解析子集已补，空源文件计入 graph；`eligible_code` 分母定义不变）；离线 deterministic 复验达标：pinia 98.85%、supabase-js 95.43%、typer 99.08%、etcd 94.13%、dubbo 99.90%、vite 99.43%、solid 96.96%、trpc 98.90%、moby 98.38%；R3 真实模型 S 9885/M 9543 bps；L 真实模型与更多语言大仓仍 `unverified`（Phase 2 L 旧实测 9.34% 记录保留不改写） |
| 覆盖 | 正文证据引用覆盖率 | `analyzed / eligible`（ADR-028 显式 `analyzed_ratio_bps`，分母 eligible；原定义不变） | 已输出（coverage.json + report.coverage）；按 ADR-042 不再承载 ≥90% 目标 |
| 覆盖 | 索引率 | `indexed / eligible`（`indexed_ratio_bps`，分母 eligible） | 已输出（coverage.json + report.coverage） |
| 覆盖 | 文档证据覆盖率 | 被接受页面事实证据实际引用的 eligible 文件比例（`documented / eligible`，`documented_ratio_bps`）；与 analyzed 分母同为 eligible 但不得混用 | 已输出 additive 比例；与 `quality.coverage_warn_below` 告警口径一致；真实质量分布未验证 |
| 覆盖 | 包可见性 | `(deep + thin + listed) / recognized = 100%` | 已实现并输出 |
| 性能 | 冷/暖启动、更新时间 | 墙钟 p50/p95；分阶段列明 | 离线基准存在；真实仓库/模型未测 |
| 资源 | RSS、磁盘、文件数 | M 档峰值 ≤2 GiB；拒绝/降级有原因 | 未实测 |
| 成本 | token、估算费用、缓存、重试 | 每次尝试可归因；预算超出量按本地估算为 0 | `usage_accounting` 已实现；真实计费未验证 |
| 可靠性 | 页面失败率、恢复率、崩溃恢复 | 部分发布全部可校验；kill/磁盘满/锁冲突测试无损坏状态 | 离线测试覆盖；真实故障矩阵未验证 |
| 生成器/缓存 | 确定性事实占比、槽位回退、缓存命中 | `report.generation.deterministic_fact_ratio_bps`、`pages[].slot_fallback`、`model_cache_hits`/`det_cache_hits`（不入 report_hash）；`--mode generator-ab` 离线回归守卫 | additive 字段已实现；离线合成代理已测；真实模型收益 `unverified` |
| 安全 | 凭据、路径、注入、越权网络 | 恶意夹具命中与阻断；秘密零落盘/零日志 | 离线恶意夹具覆盖；真实网络未验证 |

### 8.3 性能目标和同口径对比门禁

目标保持不变（不代表已达成）：

| 档位 | 全量目标 | 页面 | 质量 | 估算成本 |
|---|---|---|---|---|
| S，约 1 万行 | ≤2 分钟 | 6–10 | ≥70 | ≤$0.50 |
| M，约 10 万行 | p50 ≤10 分钟，p95 ≤15 分钟 | 10–18 | ≥70 | ≤$3 |
| L，约 50 万行 | ≤30 分钟 | 15–25 | ≥68 | ≤$8 |
| XL，100 万行以上 | 允许显式范围收缩 | 15–25 | ≥65 | ≤$10 |

- 变更 ≤5% 的 update ≤2 分钟；无变化按 §6.2 严格定义 0 次生成调用。
- 每次发布候选执行：固定仓库/commit/干净或脏工作区/硬件/OS/网络/模型配置；与可运行基线使用同一代码快照和可比模型配置；冷/暖缓存分开，报告样本数/p50/p95/失败率/方差；核心链路相对门禁为“质量不下降前提下延迟和估算成本不劣于同口径基线中位数”；公开数据不足时结论为 `unverified`。
- **当前状态**：2026-12-23 已完成授权 Phase 2 的 S/M/L 单样本、L3 judge、AC-1/4 与最小 G-MODEL；严格目标多项未达（墙钟、M/L 页数、M strict validate、覆盖率、L exit 4），repowiki 同口径对比与人工抽样仍未执行，`project-status.md` §6 将其列为 `unverified`。2026-12-25 R3 S/M 四臂复测（ledger 80–83，1,052,091/2,000,000 tokens）`--summarize` exit 3、58/59 硬门过，唯一失败为 S GLM `packages/size-check` failed_pages=1（ADR-059 修复恢复策略）；R4（ADR-059 后，ledger 84–87，1,085,525/2,000,000 tokens）`--summarize` exit 0、59/59 硬门全过并发布 0.2.1（ADR-060）；R3/R4 S/M rubric 与 support 非劣、源码占比、coverage（9885/9543 bps）与 `cost_capped=false` 均过，S GLM 墙钟 440.8/366.2s 超 120s 观察目标。离线 L4 基准只证明离线契约与确定性阈值，不能替代真实性能/质量证据。

### 8.4 分层测试

| 层 | 内容 | 时机/当前状态 |
|---|---|---|
| L0 | schema、路径、配置信任域、BM25、IR、Mermaid、安全 AST、退出码 | 每次提交；已接入 gate |
| L1 | 固定模型回放、计划/索引确定性、增量、预算、崩溃恢复、并发锁 | 每次提交/每日；已接入 gate（离线） |
| L2 | 真实 provider 的 S/M/L 端到端、企业代理和 CA、资源与性能 | 2026-12-23 已执行 S/M/L 单样本（多项未达）；企业代理/CA、真实私有远端、真实故障矩阵未验证 |
| L3 | rubric judge、断言支持度、人工抽样、同口径基线 | 2026-12-23 已完成 S/M/L 抽样 judge；人工抽样/同口径基线与 repowiki 对比未完成 |
| L4 | kill、磁盘满、429/5xx、畸形响应、恶意仓库、路径/缓存攻击 | 发布前及安全变更后；离线夹具与基准已接入 gate；真实故障/网络未验证 |

评测工具只通过公共 `Session` 注入 Recording/Replay Provider 和事件 sink，或在进程外捕获 CLI `--json`；生产代码不读取评测专用环境变量，也不提供通用指标插件。

---

## 9. 安全架构与对抗性场景

### 9.1 配置信任域

| 字段类别 | 仓库内 `.moonwiki.toml` | 用户级可信配置 | CLI/环境 |
|---|---|---|---|
| 输出语言、页数偏好、范围偏好 | 白名单字段允许，仍做值域限制 | 不允许（不属于 model.* 键） | 允许 |
| include/exclude、filters | 只能进一步收窄安全范围 | 不允许 | 允许 |
| provider、model、base_url、api_key_env、max_output_tokens、response_timeout_ms | **默认不接受**（忽略并告警） | 允许（仅 `model.*` 六键；`max_output_tokens` 256..16384 可信能力声明，`response_timeout_ms` 1..600000 可信超时） | 允许 |
| proxy、no_proxy、CA、auth | **默认不接受** | 当前不保存网络键 | 仅显式 CLI/环境变量 |
| 输出/缓存根、仓库上限放宽、关闭质量校验 | **不接受** | 不允许 | 仅显式参数，不可逃逸/关闭硬安全规则 |
| pricing | **不接受** | 用户维护独立价格表文件 | 显式可信价格表路径 |

这是阻断“克隆仓库即窃取环境密钥”的必要修正。仓库 README、代码、配置注释和模型输出永远不是可信指令。实现细节见 product-spec §6.5 与 operations §2。**已实现（ADR-067）**：工作区清单 `.moonwiki-workspace.toml` 与仓库 `.moonwiki.toml` 同信任级别（不可信，仅 `[[member]]` 的 `id`/`path`/可选 `out`/`index` 安全键；provider/model/base_url/token/凭据/网络/价格键忽略并按 key 名告警且不回显值；重复 id/path、越界/绝对/远程路径、坏 TOML、缺键、空清单 exit 2），不新增可信配置键，可信配置仍仅六个 `model.*` 键。

### 9.2 Git 与内容安全

- 远程优先获取到用户所有的 bare 缓存（位于用户 OS 缓存目录），用 `ls-tree`/`cat-file` plumbing 构造快照；避免不必要的 checkout、smudge filter 和工作区脚本面。G-BULK 批量读取按批大小/字节上限/缓存上限执行，损坏/超限回退逐文件并保持字节语义一致。
- 禁止 hooks、子模块递归、仓库脚本、remote helper 任意协议和来自仓库的可执行配置。
- 私有凭据通过内存凭据回调/askpass 语义提供，不放在 URL、argv、日志、缓存键或报告。
- 远程源（ADR-069）：GitHub/GitLab/Gitee 等通用 HTTPS Git URL；不引入 host 白名单；`ssh://`、`git@`、`git://`、`http://` 在 CLI source 构造处前置 exit 2（仅支持 HTTPS；SSH 需另行设计，不回显 URL/凭据）；`--source-username <name>` 仅 CLI（默认 `x-access-token`，不写仓库/用户配置、不新增可信配置键），用户名经 `RemoteCredential` 同规则校验；secret 仍只经 askpass 环境变量进内存；MCP/workspace 继续将远程形式识别为 remote 并拒绝，不当本地路径。
- 资源监督覆盖墙钟时间、进程树、缓存磁盘增量、文件数和网络错误；超限终止并隔离部分缓存；承认系统 git 单次写入可能有少量超额，不宣称绝对磁盘硬隔离。
- HTTP 只接受用户明确配置；HTTPS 跨源重定向剥离 Authorization，限制重定向次数；明文 HTTP 上的 bearer 凭据默认拒绝；无鉴权内网网关需显式配置并告警。
- Mermaid 与 Markdown 渲染都是不可信输入处理；不能依赖“系统提示要求模型不要攻击”。输出经过严格 PageJson 解析、安全 AST、证据白名单与产物级审计。

### 9.3 对抗性场景矩阵

| 场景 | 预期检测/响应 | 一致性或降级要求 |
|---|---|---|
| 仓库配置把 `api_key_env` 指向云密钥并改 base_url | 忽略未授权字段并告警 | 不读取、不发送秘密；生成按可信配置继续或明确失败 |
| clone bomb、超大 blob、50k+ 文件、超时 | 资源限制、终止进程树 | 部分缓存隔离；不写 Wiki/state |
| symlink/reparse 指向用户目录 | 不跟随并记录 skip | 输出和缓存根不可逃逸 |
| 路径 `../`、绝对路径、Windows 保留名、大小写/Unicode 冲突 | 计划与写出双重拒绝 | 不写冲突文件，返回可操作错误 |
| README/代码包含 prompt 注入 | 数据围栏、无工具权限、严格 schema | 注入文本不获得网络/FS/配置能力；ADR-023 规划候选元数据置于 `<<<MOONWIKI_UNTRUSTED_PLAN_DATA>>>` 围栏，模型只能回显系统 `unit_id`，未知 id/非法动作被拒绝，原文不入报告 |
| 模型返回伪造 evidence、裸 HTML、Mermaid click、多余块字段 | schema/AST/证据白名单/闭集字段表拒绝（唯一例外：ADR-024 精确 `paragraph.evidence_ids`→`claim(fact)` 规范化并记 warning，仍过白名单） | 一次有界修复，否则扣留或文字降级；坏内容不发布 |
| 恶意/错误 base_url、重定向到元数据服务 | 仅可信用户配置；重定向/协议策略 | 仓库不能触发；跨源不转发凭据 |
| 429、5xx、超时、空 usage、截断 JSON | 分类重试、有界自适应恢复（升级/compact/修正）、usage estimated 标记 | 每次尝试计费/预留；超预算优雅停止；恢复失败保留原扣留原因 |
| embedding 持续失败或向量文件损坏 | 降级 BM25 并记录非零警告 | `index_mode=bm25`，不声称 hybrid（v0.2 适用） |
| 两个 update 同时写同一 workspace | OS 锁拒绝/等待第二个 | 不使用 TTL 强杀活跃写者；state 不交叉 |
| kill、断电、磁盘满、rename 失败 | temp+journal+恢复备份+state 最后提交 | 下次恢复完整旧版或完成已记录提交；无半 JSON（真实矩阵待验证） |
| force-push、replace object、非祖先 commit | manifest 比较；无法可信比较时全量分析 | 不仅凭 diff 跳过页面 |
| 人工编辑 + 新代码变更 | preserve + pending，报告需复核 | 后续继续提示/协调，不永久陈旧 |
| state 被手改、缓存被替换 | schema/hash/所有权校验 | state 不可信则停止；缓存不可信则 miss/隔离 |
| 事件管道慢或关闭 | 进度可合并，关键事件背压/失败 | 不丢 usage、预算、终态账务 |
| 多进程写不同 workspace 且共用 provider | 各自限流、429 退避 | 不声称跨进程全局费用硬上限 |
| 时钟回拨、系统休眠 | 单调用耗时使用 monotonic；墙钟仅展示 | 不用时间戳判断锁是否失效或内容是否变化 |

---

## 10. 分阶段落地路径与门禁

阶段表示依赖顺序，不以日历承诺代替验证；“代码完成”不等于阶段完成，退出条件是契约测试、恶意夹具与基准结果。

| 阶段 | 交付 | 当前状态 |
|---|---|---|
| M0：关键假设 | 固定工具链；`moon.mod/pkg`；native 构建；Git bare 读取；HTTP/TLS/代理/CA、原子写/锁、canonical JSON、TOML/frontmatter、Mermaid 子集 spike | 已完成（离线/平台基础） |
| M1：确定性底座 | Snapshot、清单、模块图降级、统一计划、BM25、索引、离线 validate/search、公共 Session 骨架 | 已完成 |
| M2：可信生成 | 证据表、PageIR、所有 v0.1 provider 适配器、DAG、预算、重试、渲染、单文件、报告 | 主体与离线门禁已完成；真实 provider/网络分支待授权验证 |
| M3：可持续更新 | manifest 比较、人工保护、pending、scope、发布事务、恢复、配置命令和 doctor | 主体完成（离线）；真实故障矩阵/大仓库未验证 |
| M4：发布候选 | 固定基准集、同口径竞品运行、质量与性能报告、校验和及干净环境安装 | v0.2.0 mooncakes 与三平台 GitHub Release 已发布（2026-12-23，release.yml run 51482126419；上一版 v0.1.9 于 2026-12-21 发布，checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`）；**严格验收未全部达标**：2026-12-23 Phase 2 单样本已执行但 S/M/L 墙钟、M/L 页数、M strict validate 与覆盖率等未达，repowiki 对比/人工抽样/企业网络未验证（见 project-status §4/§6 与 v0.1-acceptance-matrix §6）；后续 0.2.x 发版按 ADR-046 分层门槛执行（缺环境/人工项挂账 `unverified` 不改写为通过） |
| M5：后续演进 | 生成质量收敛（0.2.1 先行）；VS Code 插件、多语言解析/六因子、可选 embedding、更多 provider；v0.3（ADR-064）：MCP Server（已实现，ADR-065）、CI 模板（已实现，ADR-066）、多仓库工作区（已实现，ADR-067） | 0.2.1（质量收敛，R4 59/59 全过）与 0.2.2（VS Code 真实 Extension Host 验收/NDJSON 逐行刷新/语言子集/六因子/包管理模板）已发布；功能包范围按 ADR-045 裁剪（Bedrock 暂缓、企业协议仅 spike、`--embed` ADR-049 No-Go）；v0.3 范围/边界/验收由 ADR-064 锚定，`mw mcp`（ADR-065）、CI 模板（ADR-066）与多仓库工作区（ADR-067）均已随 0.3.0 发布（ADR-068）；真实远程 CI/第三方 MCP 客户端/多仓真实规模/包管理实际安装与 macOS 签名仍 `unverified`/blocked |

---

## 11. 需求追踪与未来 12 个月扩展

### 11.1 产品能力与验收追踪

| 产品要求 | 架构落点 | 验收/当前状态 |
|---|---|---|
| 公开/私有 GitHub、GitLab、Gitee、本地 Git/非 Git 目录 | GitAccess、bare/本地/确定性快照、内存凭据；远程仅 HTTPS（SSH/git@/git:///http 前置 exit 2），CLI `--source-username` 仅传 RemoteSettings（ADR-069） | AC-1/2 离线覆盖；loopback 自定义用户名通过；真实远程分支 `unverified`（按 ADR-046 分层挂账） |
| 分支/tag/commit、subdir、include/exclude | Source 解析、Snapshot 裁剪、路径策略 | L0/L1 已覆盖 |
| 多页、导航、单文件、目录索引 | PagePlan、PageIR、统一渲染/组装 | AC-1/3 离线覆盖 |
| 事实行号引用、推断标注 | Evidence ID、严格 IR、写前/离线校验、渲染审计 | AC-7 离线覆盖；断言支持度真实值 `unverified` |
| 五类 Mermaid 与失败回退、系统图 | 安全 AST、确定性序列化、C2 系统图 | 离线覆盖；官方 parse 对拍/真实误报未验证 |
| update、人工保护、无变化 0 调用 | manifest/fingerprint、pending、发布事务 | AC-4 离线覆盖；真实模型更新时间 `unverified` |
| dry-run、token/cost 上限、部分输出 | 统一计划、BudgetLedger、部分发布 | AC-5 离线覆盖；真实计费 `unverified` |
| BM25、可选 embedding、RRF、版本化索引 | Retrieval SPI、独立 manifest、显式降级 | BM25 已实现；`--embed` 向量混合检索按 ADR-001/044 待 qrels 基线触发（未实现；生成器 hybrid 模式已离线实现，ADR-033） |
| init/config/doctor/version/index rebuild | app/usecases + cli 唯一错误映射 | 命令/退出码契约测试覆盖 |
| 中英输出、确定性、无隐式网络 | 版本化 prompt、canonical 数据、Session | L0/L1 覆盖 |
| Windows/Linux x86_64、macOS arm64 单二进制 | native 构建矩阵、平台路径/锁/TLS 适配 | 发布构建流程存在；0.2.0/0.2.1/0.2.2/0.3.0 mooncakes 与 GitHub Release 三平台归档已发布（CI clean-env verify；macOS hosted runner 容量紧张时需重试），macOS arm64 本地人工复核待做 |
| 代理、自定义 CA、内网网关 | 可信网络配置、统一内部 HTTP、Git 同步网络策略 | AC-10 真实网络 `unverified`；PAC/mTLS/NTLM/Kerberos 仅 spike（ADR-045） |
| VS Code 插件 | 稳定 CLI + NDJSON + version 协商 | AC-9 已实现（0.2.2 仓库内薄插件；官方 VS Code 1.151.1 真实 Extension Host 验收通过，Marketplace 未上架，ADR-061；ADR-073 新增零模型只读检索 `moonwiki.search`；ADR-074 离线 VSIX 打包并在 VS Code 1.151.1/Qoder CN/Trae CN 安装，官方 VS Code 1.151.1 已安装 VSIX 真实 Extension Host 六命令/搜索通过，Marketplace 未上架） |
| 库 API 与可替换 provider | Session + 4 类公共 SPI | 契约测试覆盖；embedding SPI 未启用 |
| MCP Server（`mw mcp`：`search`/`read`/`coverage`） | **已实现（ADR-065）**：stdio JSON-RPC 2.0 换行分隔、stdout 仅协议响应逐行 flush、诊断走 stderr；版本协商三版本、通知不回包、-32700/-32600/-32601/-32602 与工具 `isError=true`、不支持批量；`search` 复用 CLI 预构建索引/仓库配置收窄/`Session::search`，`read` 仅索引源码路径或 `<out>/` 下 `.md`/`.json`（默认 120 行/上限 400 行/文件 ≤2 MiB/输出 ≤512 KiB，拒绝 `..`/绝对路径/反斜杠/`.moonwiki/**`/`.git/**`/未索引），`coverage` 读 `<out>/coverage.json` 标量摘要；不读内部 state、零模型零网络零写文件零缓存 | AC-11 已实现（离线测试+真实 native 管道冒烟；ADR-073/074 仅只读三工具，无写工具/HTTP/SSE/resources/prompts） |
| CI 模板（GitHub Actions / GitLab CI） | **已实现（ADR-066）**：`mw init --ci github\|gitlab\|github-refresh\|gitlab-refresh` additive（无参数行为不变、注入 FileSystem、幂等不覆盖并报告 skipped）；校验模板零凭据、按 `CLI_VERSION` 渲染 Release 归档名与 SHA256SUMS 校验、运行 `mw validate --strict --out wiki`；刷新模板 opt-in（schedule、凭据只经 CI secret→环境变量名 `--token-env MOONWIKI_TOKEN`、job token 提交 `wiki/` 与 `.moonwiki/state.json` 并 `[skip ci]`）；未知值/标志 exit 2 | AC-12 已实现（离线测试；真实远程 CI `unverified`） |
| 多仓库工作区（只读聚合检索/覆盖率） | **已实现（ADR-067）**：`.moonwiki-workspace.toml` 不可信清单列独立本地成员（保留成员独立身份，各保有 `wiki/` 与 `.moonwiki/index`，成员 `.moonwiki.toml` 自身收窄生效）；不联合 Wiki、不改 state v1、不读成员内部 state、不伪造全局 commit、不写成员产物；聚合排序/合并/覆盖率比例纯函数在 `src/core/workspace` 经 `api:session@v2` additive 暴露；覆盖率聚合沿用 ADR-042 `graph_analyzed/eligible_code` 分母且绝不使用 `eligible_supported_code`；缺失成员告警 partial 并列 missing_members；MCP `--workspace` search/coverage/read(member) | AC-13（已实现，ADR-067） |

### 11.2 扩展空间

| 方向 | 已预留的稳定边界 | 明确不提前实现 |
|---|---|---|
| 更强语言理解 | `ModuleGraph` 的 confidence/provenance；可新增解析适配器 | v0.1 自研全语言 AST |
| 有界证据扩展 | 页面上下文仍由系统构建；可在固定次数/预算内增加检索轮次 | 无上限 ReAct、模型任意工具调用 |
| 混合检索 | Embedding SPI、schema 版本、RRF | 常驻向量服务、默认 C FFI 强依赖 |
| IDE/MCP/CI | CLI NDJSON、只读索引/wiki 产物、公共 Session；**`mw mcp` 已实现（ADR-065）**：stdio 只读工具（`search`/`read`/`coverage`，不读 `.moonwiki/**` 内部 state、零模型零网络零写文件）；**`mw mcp --workspace` 已实现（ADR-067）**：跨成员聚合 `search`/`coverage` 与必带 `member` 的 `read`（成员索引 chunks + `<out>/` 白名单，单仓模式不变）；**`mw workspace search|coverage` 已实现（ADR-067）**；**`mw init --ci` 已实现（ADR-066）**：离线校验模板零凭据，刷新模板 opt-in 且凭据只经 CI secret→环境变量名 | 插件复制核心业务、读取内部 state；联合 Wiki、全局 commit、工作区状态文件；MCP HTTP/SSE/Streamable HTTP、resources/prompts/写工具、批量数组；模板内明文凭据或 token 进 argv/URL |
| 多仓库 | Source/Snapshot/Report 保留来源身份；**已实现（ADR-067）**：成员仓库保留独立来源/快照身份（各自 `wiki/` 与 `.moonwiki/index`），成员身份仅取清单 `id` 与其自身产物，workspace 清单不可信且无 state 格式，只读跨成员聚合检索/覆盖率与 MCP workspace 模式，纯聚合规则位于 `src/core/workspace`，不读成员 `.moonwiki/state.json`、不伪造全局 commit、不写成员产物 | 伪造全局 commit、联合 Wiki、工作区状态文件/state 变更、远程成员克隆/跨仓增量更新、跨 update 预算 |
| 企业部署 | provider/endpoint/revision、可信用户配置、网络适配 | 仓库配置隐式获得企业凭据 |

扩展原则是“增加数据或适配器，不削弱不变量”。任何新增字段遵循 major 内只增不改；新增安全能力不得把旧默认值变得更宽松。

---

## 12. 规格冲突与裁决状态

v2.0 提出的实现前规格问题已按 ADR/实现/v1.1 产品规格处理：

| 编号 | 原问题 | 当前裁决/状态 |
|---|---|---|
| SPEC-1 | 仓库 `.moonwiki.toml` 被赋予 model/network/api_key_env/pricing 权限 | 已解决：仓库配置不可信白名单，用户级可信配置 + CLI/环境（ADR-006，product-spec v1.1 §6.5） |
| SPEC-2 | `.moonwiki/cache/` 位于被分析仓库内，可能遭链接攻击 | 已解决：git bare 缓存与模型响应缓存均移至用户 OS 缓存目录并遵守 §7.3（owner-only、完整身份键、拒绝链接跨缓存根、损坏 miss）；embedding 缓存随 v0.2 |
| SPEC-3 | “无代码变化 0 次调用”与 model/prompt/lang 变化歧义 | 已解决：§6.2 严格定义（同快照 + 同生成指纹 + 上次完整 + 无 pending/validation 通过） |
| SPEC-4 | `coverage ≥90%` 分母未区分全仓/范围内/索引/文档证据 | 已解决：product-spec v1.1 §9.1 定义 `analyzed/eligible`，另报 indexed/documented/package_visibility，不得混用 |
| SPEC-5 | Azure OpenAI v0.1/v0.2 版本冲突 | 已澄清：适配器已实现（离线契约测试）；真实链路验证归入 v0.1 `unverified`，不再在 v0.2 重复列为未做 |
| SPEC-6 | `--embed` 在 CLI/索引出现，§14 又归 v0.2 | 已解决：ADR-001；v0.1 默认仅 BM25，`--embed` 确定性拒绝，hybrid 归 v0.2 |
| SPEC-7 | “Mermaid 通过率 100%”未区分内部子集与官方兼容性 | 已解决：内部安全子集发射校验目标 100%；官方 parse 对拍/文字回退率单独报告（当前未实测） |
| SPEC-8 | `--max-cost` 硬上限被理解为真实账单保证 | 已解决：估算硬限制，不是 provider 真实账单保证；`usage_accounting` 区分 committed/estimated/unknown |
| SPEC-9 | DeepWiki 附录规模/成本数字口径不一致 | 已解决：不用于容量/SLO；product-spec v1.1 附录 A 加注说明 |
| SPEC-10 | 多文件“原子写入”被理解为跨平台目录事务 | 已解决：§7.2 明确无半文件、可恢复、最终自洽，不宣称跨平台多文件原子可见性 |
| SPEC-11 | 自动页数/输出预算/能力占位叠乘导致默认截断；截断首错扣留、聚合质量门禁与 auto 收缩阻断全部交付 | 已解决：ADR-022 契约驱动输出预算 + `model.max_output_tokens` 可信能力声明 + 逐页有界自适应恢复 + 信任/完整性分级（`--strict-quality` opt-in）+ auto/dry-run 不伪装失败；真实 provider 恢复率/质量仍 `unverified` |
| SPEC-12 | auto 页数只按 eligible 文件数取 10/18/25，无法判断内容与仓库结构 | 已解决（可选，ADR-023）：显式 `--planning llm` 做一次有界编辑规划选择候选知识单元，系统校验/规范化/确定性展开并保持可见性/预算/收缩不变量；持久计划结构匹配复用；失败回退确定性；默认 deterministic 与报告字节/hash 不变；真实模型规划效果 `unverified` |
| SPEC-13 | 真实模型验证暴露提示词与严格 schema 对 `paragraph.evidence_ids` 矛盾、`--lang` 未进入提示词、`malformed-json` 无字段级诊断 | 已解决：ADR-024 块字段契约单一真源 + 精确 `paragraph.evidence_ids`→`claim(fact)` 受限规范化与 warning + 语言化 style constraint/必需章节标题 + 内容无关诊断与定向修复；预算估算系数/阈值保持 ADR-022 待复跑数据另议 |
| SPEC-14 | 清单单文件上限在过滤前对全部上报文件生效，IDE 生成的 repowiki 元数据（`.qoder/**`）使自跑/真实运行因单文件超限失败 | 已解决：ADR-025 将 `max_file_bytes` 明确为只约束 eligible 文件的读取上限（仓库级文件数/总字节仍覆盖全部上报文件）；`.qoder` 归入 tooling 证据跳过列表，本仓库 `.moonwiki.toml` 以 `repository.exclude = [".qoder/**"]` 收窄；product-spec v1.5 |
| SPEC-16 | ledger v1 仅 run 级 token、缺少逐页/逐次归因；报告计时语义与 coverage 分母歧义（analyzed/eligible 与 documented/eligible 混用） | 已解决（ADR-028）：`model.attempt.start`/`model.attempt` 事件 + ledger schema v2（attempts/pages.token_usage/compact_min_chars，v1 保持可读）；report 保持确定性不含墙钟、计时权威在事件+ledger v2；coverage JSON/report 新增 analyzed/indexed/documented_ratio_bps（分母 eligible）；破坏性 page_outcomes 细分留待独立 ADR；product-spec v1.7 / system-architecture v2.7 |
| SPEC-17 | 本地 Git 仓库路径被按 `Source::is_local()` 误判为 LocalDirectory（report/state/frontmatter/index manifest 记 `commit:null` + `local-directory-no-commit`）；remote branch/tag 解析出的 commit 在 canonical snapshot 丢失；本地路径 revision 选择器被静默忽略 | 已解决（ADR-031）：canonical snapshot 通过 additive Services/Session 解析器缝消费 Git 适配器解析的 commit（不改 `api:spi@v2`）；本地 Git 记录 HEAD，非 Git 本地目录保持无 commit；`--branch/--tag/--commit` 明确仅对 remote URL 生效；product-spec v1.8 / system-architecture v2.8 |
| SPEC-15 | zh Architecture 在默认/显式 8192 输出预算下进入 compact，提示词同时声明 8000 chars 与 advisory 可接受，生成默认发布但 `mw validate --strict` 仍按完整 8000 chars 拒绝（同一页面一过一拒） | 已解决：ADR-027 统一 compact 有效完整性下限（预算派生 + 50% 地板），prompt/生成门禁/strict 校验共用并持久化 `compact_min_chars`；完整预算/旧 state 仍按完整契约；product-spec v1.6 / system-architecture v2.6 |

仍开放的产品/实现裁决见 product-spec v1.31 §16 与 project-status §6/§7（真实模型与 L4 基准、G-MODEL 多模型/多仓/更高并发统计与外部故障边界、embedding 向量实现是否重新触发（qrels 基线已建立且 ADR-049 裁决暂不启动）、代码图分析 ≥90% 目标真实仓库验证与断言支持度人工校准、破坏性 page_outcomes 枚举细分、发布收尾等；v0.3 多仓库工作区范围/边界/验收见 ADR-064/ADR-067）；报告计时语义与显式比例口径由 ADR-028 收敛、≥90% 目标承载口径由 ADR-042 调整。

---

## 13. 架构评审检查清单

任何涉及核心链路的变更必须回答：

1. 是否引入仓库内容到可信配置、网络目标、输出路径或秘密选择的通道？
2. 是否允许模型绕开 `evidence_id` 直接制造路径、行号、HTML、链接或 Mermaid 指令？
3. 是否任何模型/embedding 尝试未经预算预留？失败/取消无 usage 是否如实记 unknown？
4. 是否用 Git diff 或 commit 代替 manifest/fingerprint 做最终正确性判断？
5. 是否可能让 preserved、pending、placeholder 或失败页永久跳过？
6. 是否宣称了不存在的跨平台多文件原子性，或让 state 早于产物提交？
7. 缓存实现是否包含完整身份键且物理权限安全；是否误把未实现的缓存写成现状？
8. 是否新增并非产品所需的公共 Port、全局状态、隐式环境开关或通用插件体系？
9. 是否丢失关键事件，或声称事件与报告可无条件双向重建？
10. 是否将定位有效率当作语义正确率，或将单次竞品数据当作业界平均？
11. 是否覆盖 Windows 路径/锁/rename、非祖先历史、磁盘满、kill、429/5xx 和恶意仓库夹具；未验证项是否标注 `unverified`？
12. 是否更新契约版本、追踪矩阵和实测证据？规范级变更是否经 ADR 并同步 `product-spec.md` / 本文条款、`wiki-generation-design.md` 与 `project-status.md`？
13. **v0.3（ADR-064/065/066/067）**：新增只读入口（`mw mcp`、`mw mcp --workspace`、`mw workspace search|coverage`、`mw init --ci` 均已实现）是否保持只读索引/wiki 产物/公共 Session 消费，避免读取 `.moonwiki/**` 内部 state、写成员/工作区文件、联网、新增可信配置键、伪造全局 commit 或联合 Wiki、把未实现写成现状？聚合业务规则是否仅在 `src/core/workspace` 经 `api:session@v2` additive 暴露（`api:spi@v2`/state v1 不变）？覆盖率聚合是否严格用 ADR-042 `graph_analyzed/eligible_code` 且绝不使用 `eligible_supported_code` 作分母？CI 模板是否零明文凭据、凭据只经 CI secret→环境变量名且幂等不覆盖？

---

## Sources

- [cite:1] [deepwiki-open 固定源码快照（327da973）](https://github.com/AsyncFuncAI/deepwiki-open/tree/327da9735eac38b2a035c5e319872a14ce96e1a7)
- [cite:2] [deepwiki-open RAG pipeline](https://github.com/AsyncFuncAI/deepwiki-open/blob/327da9735eac38b2a035c5e319872a14ce96e1a7/api/rag/pipeline.py)
- [cite:3] [deepwiki-open RAG 实现](https://github.com/AsyncFuncAI/deepwiki-open/blob/327da9735eac38b2a035c5e319872a14ce96e1a7/api/rag/rag.py)
- [cite:4] [deepwiki-open Wiki tasks](https://github.com/AsyncFuncAI/deepwiki-open/blob/327da9735eac38b2a035c5e319872a14ce96e1a7/api/services/wiki/tasks.py)
- [cite:5] [CodeWiki 论文与 CodeWikiBench（v6）](https://arxiv.org/html/2510.24428v6)
- [cite:6] [CodeWiki v2.0.0 官方基准说明](https://github.com/FSoft-AI4Code/CodeWiki/blob/v2.0.0/README.md#benchmark-results)
- [cite:7] [CodeWiki 增量更新指南](https://github.com/FSoft-AI4Code/CodeWiki/blob/v2.0.0/guides/incremental-updates.md)
- [cite:8] [Cognition：DeepWiki 官方发布说明](https://cognition.com/blog/deepwiki)
- [cite:9] [Devin：DeepWiki 官方文档](https://docs.devin.ai/work-with-devin/deepwiki)
- [cite:10] [Aider：Repository Map 官方说明](https://aider.chat/docs/repomap.html)
- [cite:11] [Mermaid：安全配置与 parse API](https://mermaid.js.org/config/usage)
- [cite:12] [Git 官方安全说明](https://git-scm.com/docs/git)
