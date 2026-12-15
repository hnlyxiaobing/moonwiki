# MoonWiki 系统架构设计

| 项目 | 内容 |
|---|---|
| 文档版本 | v2.0 |
| 状态 | 对抗性审查后的目标架构；替代 v1.0 |
| 日期 | 2026-12-09 |
| 上游依据 | [产品说明书](product-spec.md) v1.0 |
| 适用版本 | v0.1 实现基线，兼顾 v0.2–v1.0 演进 |
| 审查方式 | 第一性原理、同类项目源码/论文对标、威胁建模、失败与并发场景审查 |

> 产品说明书定义“做什么”，本文定义“怎样做、如何证明做对”。文中的函数与类型签名是契约示意，不是未经工具链验证的 MoonBit 精确 API。
> 当前实现状态（2026-12-12）：M0–M4 已收口，门禁 PASS、1538 测试；本文保留目标架构，实现边界与偏差见 §14 与 [m4-delivery.md](m4-delivery.md)。

---

## 1. 审查结论与决策摘要

### 1.1 总体判断

v1.0 的方向正确：本地单二进制、确定性页面计划、结构化页面 IR、证据白名单、BM25 默认索引、预算预留和分层评测均应保留。问题不在“缺少更多层”，而在若干关键契约会直接导致错误或不安全实现：

1. **仓库配置越权**：远程仓库中的 `.moonwiki.toml` 若能修改 `base_url`、`api_key_env`、代理或价格表，可形成凭据外发和预算绕过。
2. **引用“可解析”被误当成“内容有依据”**：路径和行号有效，只能证明定位有效，不能证明文字被代码支持。
3. **增量判定可能永久跳过页面**：只比较 commit/diff，无法覆盖非祖先历史、部分上次运行、人工保留页、模型或 prompt 变化。
4. **跨平台多文件提交语义过强**：通用操作系统不支持对已有非空目录做可靠的整体原子替换；事件、报告、状态也不能无条件双向重建。
5. **抽象与自研范围过大**：5 层、12 个通用 Port、每个命令一个包，以及自研全部格式和 TLS/代理解析，增加的是实现面，不必然增加可靠性。
6. **性能承诺缺少同口径证据**：公开资料不足以证明“业界平均延迟”；现有目标必须转化为可执行的对比基准门禁，而不是营销结论。

### 1.2 必须执行的架构修正

| 优先级 | 决策 | 目标 |
|---|---|---|
| P0 | 将仓库内容、仓库配置、用户配置、CLI 显式参数划分为不同信任域 | 阻断仓库驱动的密钥外发、SSRF、路径写入和预算绕过 |
| P0 | 模型只能返回 `evidence_id`，由系统映射真实路径与行号 | 让引用来源成为系统能力约束，而非模型文本约定 |
| P0 | 增量以旧/新快照清单和页面生成指纹为准，Git diff 仅作加速 | 正确处理强制推送、删除、重命名、脏工作区和上次部分完成 |
| P0 | 采用“完整发布 / 显式部分发布”两种自洽状态 | 满足成本超限保留成果，同时不把混合版本伪装成完整 Wiki |
| P0 | 缓存移出不可信 checkout，使用 owner-only 权限和完整身份键 | 防止私有代码与凭据泄露、符号链接攻击和错误命中 |
| P1 | 收敛为 3 个依赖区、4 类公共扩展边界 | 保留可替换性，删除无用户价值的分层和接口 |
| P1 | 显式 `Session` 持有运行时和适配器，不在每次同步调用内启动运行时 | 避免嵌套运行时、任务泄漏和全局单例 |
| P1 | 评测显式注入/捕获 `--json`，移除生产评测环境后门 | 保持产品路径简单、可预测、可审计 |
| P1 | 将“引用定位有效率”和“断言支持度”拆成两个指标 | 防止用 100% 定位率掩盖语义幻觉 |

### 1.3 不变的架构红线

- 不引入 Web 服务、在线问答、常驻向量数据库或仓库内代码执行。
- 不让模型决定全局页面结构、预算、输出路径、网络目标或可信配置。
- 不在任何模型/embedding 尝试之前跳过预算预留。
- 不直接覆盖用户文件；不把锁、journal、临时文件和机器路径写入建议提交的 `state.json`。
- 不宣称未实测的质量、延迟、成本、内存或“优于业界平均”。

---

## 2. 对标结果及其证据边界

### 2.1 架构对标

数据截至 2026-12-09。官方 DeepWiki 的内部实现未公开，不能依据页面表现臆测其内部架构。

| 项目 | 可证实的设计 | 可借鉴 | 不应照搬 |
|---|---|---|---|
| deepwiki-open | Next.js + FastAPI；仓库读取、文本切块、FAISS/AdalFlow 本地检索、Wiki 结构规划和逐页生成；公开源码中可见 350 词 chunk、100 词重叠、`top_k=20` 等默认设置[cite:1][cite:2][cite:3][cite:4] | 端到端链路短；本地持久化；结构和正文分阶段 | Web/服务栈、pickle 作为长期互换格式、页面默认串行、普通 Wiki 缺少 MoonWiki 所需的行号级结构校验 |
| 官方 DeepWiki | 官方公开仓库索引、Wiki、架构图、源码链接及企业使用方式；内部规划和生成细节未完整公开[cite:8][cite:9] | 先索引再生成、图形化理解、源码跳转的产品价值 | 将产品页面、ACU 或宣传数字当作可复现的技术指标 |
| CodeWiki | 论文描述 Tree-sitter 辅助的依赖/模块理解、模块树、叶模块分析与自底向上汇总；CodeWiki 2.0 增加图差分和增量修复[cite:5][cite:6][cite:7] | 模块优先、叶到根摘要、按图差分驱动增量 | 为 v0.1 一次性引入所有语言解析器和不受限 agent 委派；将作者复跑结果当独立第三方结论 |
| Aider repo map | 官方文档说明使用 Tree-sitter、依赖图排序和 token 预算构造仓库地图[cite:10] | 用有限 token 优先放高价值符号与依赖信息 | 把面向对话编辑的 repo map 直接当成可提交 Wiki 的页面计划 |

### 2.2 质量、成本与性能数据

CodeWikiBench 论文 v6 报告的七仓库均分为：deepwiki-open **50.05±4.02**、官方 DeepWiki **64.06±3.60**、CodeWiki **68.79±3.84**[cite:5]。CodeWiki 2.0 作者在 2026-09 的复跑中报告 DeepWiki 65.06、CodeWiki 1.0 69.79、CodeWiki 2.0 82.23；这是作者复跑，不是独立第三方评测[cite:6]。

CodeWiki 2.0 文档中的 svelte 单次示例为约 12.5 万行全量 **$21.48、2 小时 46 分**，单 commit 增量 **$0.34、约 3 分钟**[cite:6][cite:7]。该样本不能外推为所有模型、仓库或硬件的均值，但足以说明 MoonWiki 的“10 万行、10 分钟、$3”是有雄心的产品目标，而不是已被竞品普遍达到的行业基线。

因此：

- 产品规格中的 **≥70** 保留为 v0.1 最低质量门禁，不描述为“行业领先”。
- 公开资料没有同硬件、同 commit、同模型、同并发的核心链路延迟均值；本架构不声称已满足“不低于业界平均”。
- 发布门禁必须运行同口径 A/B；无法运行基线时标记 `unverified`，不得用公开论文分数替代延迟或成本实测。
- 产品规格附录中的 DeepWiki“3 万仓库、40 亿行、30 万美元、平均 $12”等数字缺少一致的一手口径，且 30 万÷3 万并不等于 12；不得进入架构容量计算，见 §12。

---

## 3. 第一性原理与组件取舍

### 3.1 六条本质约束

| 本质约束 | 必然推导 | 架构响应 |
|---|---|---|
| Wiki 必须可提交、可 review | 页面身份、导航、计划必须稳定，正文才允许模型波动 | 确定性控制面 + 概率性内容面 |
| 引用必须可核查 | 引用必须来自系统提供的真实证据，而不是模型自由书写路径 | 证据表 + `evidence_id` + 写前校验 |
| 大仓库不能全量塞入模型 | 必须有模块优先级、上下文预算和可见的排除项 | 统一规划器 + 分层摘要 + BM25 |
| 成本发生后不可撤回 | 每次尝试都要先预留，重试也计入同一仓库预算 | `BudgetLedger.reserve/settle` |
| 更新会遭遇崩溃和人工编辑 | 单文件原子写不够，必须有恢复记录和页面级状态 | OS 锁 + journal + 最后提交状态 |
| CLI、库和插件不能各自实现业务 | 用例只能有一份，外部变化点才需要公共接口 | `Session` + 应用用例 + 4 类公共 SPI |

### 3.2 组件必要性审查

| v1.0 组件 | 裁决 | v2.0 处理 |
|---|---|---|
| `core/scope` ↔ `core/plan` | 合并 | 成本触发范围、范围又决定页面，分离会形成循环；改为一个单调收缩规划器 |
| 每个 CLI 命令一个 `app/usecase_*` 包 | 合并 | `app/usecases` 内按文件区分；只有调度器独立成包 |
| `core/index` 与 `app/search` | 去重 | `core/retrieval` 负责算法，索引读写归平台，搜索编排归用例 |
| FS/Process/HTTP/Clock/Rng/Cache 等公共 Port | 收回内部 | 不是产品承诺的稳定 SPI；保留内部测试替身，但不扩张公共 API |
| Git/Model/Embedding/Progress-Cancel | 保留 | 产品规格明确要求替换或消费这些边界 |
| 页面 IR、证据校验、确定性计划 | 保留并强化 | 是可信产物和增量更新的核心，而非抽象装饰 |
| 两波生成 | 改为依赖 DAG | 保留叶到根摘要，取消与依赖无关的全局等待 |
| 通用 `MetricCollector` 插件体系 | 删除 | 评测直接消费事件和产物；新增指标不应倒逼生产插件接口 |
| `MOONWIKI_EVAL_*` 环境变量 | 删除 | 评测显式构造 `Session` 或捕获 CLI `--json` |
| 自研 SHA-256/完整 TOML/YAML/TLS | 不采纳 | 使用审计过的实现或严格子集；以 spike 和供应链审查选择 |
| SQLite 向量索引 | v0.2 可选 | 只有静态 FFI 与三平台门禁通过才启用；否则显式降级 BM25 |

### 3.3 质量属性优先级

1. 安全与证据可验证性。
2. 状态正确性、计划/索引/覆盖率的确定性。
3. 成本、磁盘、内存、时间和并发可控。
4. 可维护性与 provider 可替换性。
5. 核心链路性能。
6. 新入口和新检索能力扩展。

性能不得通过关闭引用校验、隐瞒部分覆盖或突破预算获得。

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
    EMB[embedding providers v0.2]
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
- `app` 只依赖 `core` 和注入的能力，不 import 具体 provider。
- `cli` 只调用 `api`，不含业务规则，不负责散落的 `exit`。
- `api` 是唯一默认组装根；库调用者可注入公共 SPI。
- `local` 的 FS/Process/HTTP 是内部实现细节，不形成稳定公共 Port。
- `eval` 不被产品二进制依赖；CI 检查 CLI 依赖闭包。

### 4.2 包布局

使用当前工具链接受的 `moon.mod` / `moon.pkg`，不再以旧 `moon.mod.json` / `moon.pkg.json` 设计新项目。

```text
moon.mod
src/
├── cli/                     # 参数、TTY、信号、退出码、NDJSON stdout
├── api/                     # Session、公共 DTO、SPI、默认组装
├── app/
│   ├── usecases/            # generate/update/validate/search/index/config/doctor
│   └── runner/              # DAG、并发、预算、取消、事件、发布事务
├── core/
│   ├── model/               # Snapshot/PagePlan/PageIR/Report 等值对象
│   ├── inventory/           # 过滤规则、文件清单、路径与敏感信息策略
│   ├── graph/               # 包识别、依赖边、入口、置信度
│   ├── plan/                # scope + pages + estimate 的统一单调规划
│   ├── retrieval/           # chunk、分词、BM25、RRF
│   ├── context/             # 证据表、上下文打包、版本化 prompt
│   ├── document/            # PageIR、渲染、引用/链接/frontmatter/Mermaid 校验
│   ├── change/              # 清单比较、影响传播、人工修改与失效判定
│   └── reporting/           # 覆盖率、报告、scope/index manifest
├── platform/
│   ├── local/               # FS、进程、HTTP/TLS、锁、journal、用户目录
│   ├── git/                 # bare 快照、plumbing 读取、diff/churn
│   ├── model_openai/
│   ├── model_anthropic/
│   ├── model_gemini/
│   ├── model_ollama/
│   ├── model_azure/         # 版本归属见 §12 规格冲突
│   └── embedding/           # v0.2，可静态裁剪
└── eval/                    # 独立二进制：runner/replay/judge/report
```

### 4.3 运行时与 `Session`

- 单进程、原生单二进制；默认模型并发 4，输出顺序只由计划决定。
- 内部可评估 `moonbitlang/core/async`。本机 `moon 0.1.20261207` 的 `moon ide doc` 已确认 core/async 的 process/http/tls/fs 等能力存在，但其仍是实验能力，不能仅凭“存在”认定满足发行要求。
- 使用 stable `native` 后端作为发行验证目标；不以 stable `llvm` 为默认前提。
- 每个 `Session` 显式拥有自己的运行时、配置和 provider；每次运行独立拥有 `BudgetLedger`、取消域和事件序列；没有全局可变单例。
- 同步公共门面在调用线程等待结果，但**复用 Session 运行时**，不是每次调用启动一个运行时。
- `close` 幂等：停止新工作、取消在途工作、等待资源回收。禁止在已关闭 Session 上启动操作。
- 同一 workspace 同时只允许一个写操作；不同 workspace 可并发，但不承诺跨进程共享预算或 provider 限流。

---

## 5. 核心数据与接口契约

### 5.1 快照与证据

```text
Snapshot {
  snapshot_id, commit?, source_kind, subdir,
  inventory_policy_hash, manifest_hash, entries[]
}

FileEntry {
  path, size, language, kind, content_hash,
  eligible, skip_reason?, sensitivity
}

Evidence {
  evidence_id, path, start_line, end_line,
  content_hash, excerpt_hash
}
```

不变量：

- `path` 是 Git 风格的仓库相对路径，内部比较区分大小写；写出前额外检查目标平台的冲突、保留名和规范化形式。
- 行号为 1-based 闭区间；证据内容必须来自同一 `Snapshot`。
- 所有读取有字节上限；符号链接和 Windows reparse point 不跟随到快照外。
- `manifest_hash` 由排序后的路径、类型、大小和内容哈希计算；commit 相同但过滤策略不同，snapshot 也不同。
- 设计上非 Git 本地目录不伪造 commit，`snapshot_id` 由清单和策略确定；当前实现直接 exit 7，降级支持待 v0.2 裁决（见 §14）。

**证据生成流程**：系统读取代码 → 生成带行号的证据块 → 分配页面内唯一 `evidence_id` → 将 ID、真实定位和内容一起发给模型。模型只能引用这些 ID。

### 5.2 页面计划与生成指纹

```text
PagePlan {
  schema_version, snapshot_id, plan_hash,
  scope, pages[], estimates, warnings[]
}

PageSpec {
  page_id, kind, slug, title, order,
  module_ids, seed_files, depends_on,
  token_budget, selection_reason
}
```

统一规划器按以下单调过程运行，消除 `scope → plan → scope` 循环：

1. 识别模块、计算不依赖模型的评分和强制包含/排除项。
2. 生成最大候选页面集合，估算每页输入上界、输出上界和可选费用。
3. 若页数、token、成本或范围阈值超限，按固定顺序降低深度：低优先级流程页 → 低分深度包；每轮重新估算。
4. 概览、架构、术语和“其他模块索引”的可见性不被静默删除。
5. 平局按路径字典序；缩减必须记录原因。达到下限仍无法满足硬限制时，在调用模型前失败并给出可操作建议。
6. 非 TTY 的计划性范围收缩仍遵守 `--allow-partial`；运行中成本耗尽产生部分结果，不受该参数阻断。
7. 包识别、触发阈值和六项评分权重以产品规格 §5.6 为唯一权威来源；代码不得维护第二套漂移的默认值。缺失 churn 等信号时按规格降级并记录。
8. `auto` 页数维持小/中/大仓库 6–10、10–18、15–25 的策略，硬上限 30；少于 6 页时输出内容不足警告。

两个哈希承担不同职责：

- `plan_hash`：页面身份、slug、依赖、范围、计划规则版本和快照的规范化哈希，用于结构 diff。
- `generation_fingerprint(page)`：PageSpec、实际证据哈希、prompt/schema 版本、provider/endpoint 身份、模型及 revision、语言、生成参数和语义工具版本的哈希，用于缓存与页面失效。

时间戳、run ID、事件顺序和估算费用不进入上述哈希。

### 5.3 页面 IR

模型输出严格 JSON；不支持原生结构化输出的 provider 使用带唯一围栏的 JSON，仍由同一 schema 严格解析。未知字段、重复键和越界值被拒绝，不用正则“抢救”正文。

```json
{
  "schema_version": 1,
  "page_id": "modules/auth",
  "confidence": "medium",
  "blocks": [
    {"type": "heading", "level": 2, "text": "职责"},
    {
      "type": "claim",
      "kind": "fact",
      "text": "登录流程由 AuthService.login 发起。",
      "evidence_ids": ["ev_0001"]
    },
    {
      "type": "claim",
      "kind": "inference",
      "text": "该配置可能用于内部部署。",
      "evidence_ids": []
    }
  ]
}
```

- `fact` 至少有一个已知 `evidence_id`；`inference` 必须显式标注，可有证据但不能伪装成事实。
- 每页至少引用 5 个不同源文件；天然不足 5 个可用文件时必须记录豁免，不能为满足数量伪造引用。
- `title/slug/order/generated_at/commit/model/language` 由系统注入，模型不可覆盖。
- `sources` 由实际接受的 evidence 去重排序生成。
- 普通文本按纯文本转义；原始 HTML、脚本、`javascript:`、data URI、远程图片和模型自创链接均不进入产物。
- 引用链接由 `LinkResolver` 根据 evidence 和 `--source-links` 生成，默认 `relative`，`remote` 必须绑定已解析 commit；`none` 仍保留可读的 `path:Lx-Ly` 文本。
- Mermaid 使用五类受支持图的安全 AST；运行时确定性序列化。禁止 `click`、`init`  directive、回调和任意 HTML。CI 用官方 `mermaid.parse` 做差异验证，产品运行时不依赖 Node[cite:11]。

### 5.4 公共库 API 与 SPI

契约形状如下，精确 MoonBit 签名以实现时生成并核对的 `.mbti` 为准：

```text
Session::open(config, services) -> Session
Session::generate(session, source, options, run_control) -> GenerationReport
Session::update(session, workspace, options, run_control) -> GenerationReport
Session::validate(session, path, options) -> ValidationReport
Session::search(session, index_path, query, options) -> SearchResults
Session::close(session) -> Unit
```

稳定语义：

- 所有路径显式传入；无隐式网络、无全局配置、无环境后门。
- `RunControl` 含取消令牌和进度 sink，不暴露实验异步运行时类型。
- 新增可选字段保持 minor 兼容；删除、改义或改变默认安全语义需要 major。
- `services` 只承诺以下可替换边界：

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

`ModelRequest` 包含完整消息、模型/revision、schema、语言、温度、最大输出 token 和 request ID。`ModelResponse` 包含文本、finish reason、usage 及 `usage_estimated` 标志。provider 适配器不自行重试，避免绕过预算和事件。

实现状态（2026-12-12）：证据表、白名单、PageIr 严格解析与引用校验器已落地；默认 `generate` 仍接受 Markdown，只有 JSON PageIr 分支执行 `evidence_id` 强校验，`RenderContext`/`LinkResolver` 的渲染链路尚未接入主路径。上文的“写前校验”是目标契约，不能据此宣称默认路径已闭环。

### 5.5 CLI 与插件契约

- 命令、参数和退出码以产品规格 §6 为准，只有 `cli` 将领域错误映射为退出码。
- `--json` 时 stdout 只输出 NDJSON；诊断和警告文本走 stderr。`run_finished` 携带最终结果摘要。
- `version --json` 返回 CLI、索引、报告和事件 contract 版本。
- VS Code 插件只 spawn CLI，不读取内部状态，不复制业务逻辑。
- 进度事件可按页限流和合并；**模型 usage、预算、页面终态、校验、错误和 run/stage 终态事件不可丢弃**。
- NDJSON 慢消费者使用有界队列和背压；关键事件写失败必须使运行进入可诊断失败，不能静默丢失账务。
- 事件与报告共享字段定义，但不要求双向重建。只要求 token、调用次数、页面计数等共同指标一致。
- 新增事件类型或可选字段属于同一 major 内的兼容扩展，消费者必须忽略未知类型/字段。
- 反馈通道三分（2026-12 generate-status-feedback 方案）：**人类状态通道**（stderr 里程碑行，`--no-progress` 可关、`--json` 隐含关闭，无 ANSI/光标控制，`elapsed`/ETA 由 CLI 注入时钟计算）、**机器事件通道**（`--json` stdout NDJSON，CLI 注入 `ts` 并保证同 run `seq` 单调）、**持久化报告**（`report.json` 确定性产物，不含墙钟时间）。事件词汇使用既有 `RunEventPayload`（`Stage`/`Metric`/`Text`/`Error`）+ 稳定 kind：`generate.phase.start/done`、`generate.metric`（`eligible_files`/`chunks_total`/`pages_total`）、`page.start`/`page.done`/`page.failed`、`model.retry`/`model.failed`、`index.export.start/done/progress`（按文件计数限流）；`api:spi@v2` trait/枚举不变。每条可操作告警在 stderr 恰好打印一次（由 `cli/warnings.mbt` 单点渲染）；逐条敏感 finding 属 InternalOnly，永远不出现在终端/事件/`run_finished.warnings`，报告只保留 `sensitive_scan` 聚合计数。

### 5.6 持久化产物契约

保留产品规格 §5.2 和 §8 的目录与字段，补充以下实现约束：

| 产物 | 必须满足的契约 |
|---|---|
| `wiki/*.md` | frontmatter 固定包含 title、slug、order、generated_at、commit、model、language、confidence、sources；部分发布时 commit 是该页实际证据快照 |
| `wiki/SUMMARY.md`、`wiki.md`、`mkdocs.yml` | 均由同一 PagePlan 和已接受 IR 生成；单文件保留目录、全部已接受页面、图和引用 |
| `coverage.md/json` | 同一 Coverage 对象渲染；包含 eligible/analyzed/skipped/reasons、全仓与范围内口径、深度/薄页和排除原因 |
| `report.json` | 带 schema_version；包含工具/模型/provider/commit、计划与实际页、阶段耗时、各次 token/估算费用、校验、警告、`partial`、预算触发和失败页 |
| `.moonwiki/scope.json` | 带 schema_version；记录评分、强制覆盖、深度/薄页、预算和每个排除原因 |
| `.moonwiki/state.json` | 带 schema_version 和 §7.1 的页面 provenance；只含可安全提交的确定性状态 |
| `index/chunks.jsonl` | 每行带 schema_version、id、path、start/end_line、language、kind、heading_path、content_hash、text |
| `index/manifest.json` | 带 schema_version、去凭据 repo_url、commit、generated_at、文件/chunk 统计、languages、index_mode、可选 embedding_model 和 complete 标志 |
| `index/bm25/`、`vectors.sqlite` | 私有物理格式可演进，公共 JSONL/manifest 兼容承诺不变；向量文件仅在混合索引完整时出现 |

所有 JSON/JSONL 使用 UTF-8、LF、稳定键序和稳定集合顺序；正文允许模型波动，schema、计划、索引和覆盖率的确定性哈希不包含时间戳。

实现状态（2026-12-12）：当前默认 `generate` 直接发布模型返回的 Markdown，尚未注入 frontmatter，也未用 PageIr 统一渲染（PagePlan 仍决定页面集合与顺序）；`index/bm25/` 与 `vectors.sqlite` 未产出。上表的 frontmatter、IR 渲染和私有倒排格式属于目标契约，不是当前产物事实。

---

## 6. 核心流程

### 6.1 冷启动与全量生成

```mermaid
flowchart LR
  SRC[Source] --> TRUST[信任域与限制校验]
  TRUST --> SNAP[安全获取只读快照]
  SNAP --> INV[清单/过滤/敏感信息策略]
  INV --> GRAPH[模块图与置信度]
  GRAPH --> PLAN[统一范围/页面/成本计划]
  PLAN -->|dry-run| DRY[只输出计划]
  PLAN --> IDX[切块与 BM25]
  IDX --> CTX[证据表与上下文打包]
  CTX --> DAG[按 PageSpec 依赖调度]
  DAG --> GEN[预算预留/模型调用/结算]
  GEN --> VAL[结构/证据/链接/Mermaid 校验]
  VAL -->|一次有界修复| GEN
  VAL --> PUB[完整或显式部分发布]
  PUB --> REP[报告/覆盖率/state 最后提交]
```

- 模块、流程和 API 页优先生成；架构/概览只等待其真实依赖。完成顺序不影响最终导航顺序。
- 每页最多进行一次证据/结构修复；网络重试另有统一上限，所有尝试都预留预算。
- 页面校验通过才进入可发布集合。坏引用不得通过“占位正文夹带”的方式泄漏。
- 失败页可使用明确占位；SUMMARY 不链接不存在的页面，部分集合内的跨页链接必须可解析。
- 单文件由同一批已接受 IR 生成，不重新解析 Markdown。

### 6.2 增量更新

```text
读取并校验 state
  → 获取当前快照和当前 manifest
  → 构造目标 PagePlan + 每页 generation_fingerprint
  → 比较旧/新 manifest 与每页状态
  → Git diff 仅在历史兼容时加速候选枚举
  → 标记 regenerate / preserve / pending / orphan / index-only
  → 执行最小页面集合
  → 全局校验并发布
```

正确性规则：

1. **旧、新 manifest 和内容哈希是最终依据**。`git diff` 漏报时不得改变结果。
2. 上一 commit 不存在、不是当前历史可用祖先、仓库被替换、状态损坏或无法构造可信旧清单时，退化为全量分析；不猜测增量。
3. 重命名和删除同时作用于模块归属、页面依赖、链接和索引；不能只处理新增/修改。
4. 即使某文件没有直接成为旧页面证据，只要它改变模块图、种子选择、计划或摘要，也按新指纹使相关页面失效。
5. 人工修改通过 `disk_hash != last_generated_hash` 判定。默认保留，并记录 `manual_edit_preserved` 和 `pending_regeneration`；`--force` 才覆盖。
6. 保留页、占位页、失败页和 pending 页在后续每次 update 都重新对目标指纹求值，不能因全局 commit 前进而永久跳过。
7. 删除计划页面不自动删除用户文件；列为 orphan。孤立页不得留在新 SUMMARY 中形成误导。
8. 无变更 **0 次生成模型调用**的精确定义是：快照相同、所有页面生成指纹相同、上次完整、无 pending/preserved-stale/placeholder，且现有产物和索引校验通过。
9. 模型、prompt、语言、证据或 schema 变化不属于“相同生成指纹”；有完全匹配缓存时可 0 调用，否则必须进入再生成集合。仅失败或预算停止时可保留旧页并标记 stale，不能静默宣称最新。

### 6.3 `validate`、`search` 与 `index rebuild`

- 三者默认零网络、零模型调用。
- `validate` 从持久化 Markdown/frontmatter 和可用的快照证据重建校验视图；不能只校验内存 IR，否则无法审查用户已提交产物。
- 若缺少对应快照，`validate` 可检查结构和内部链接，但必须把源码行号检查标为 `unverified`，不能返回完整通过。
- `search` 设计上只接受具有完整 manifest 的索引；当前实现每次从源码重建 chunk + BM25，不读取导出索引；部分索引必须显式显示 partial 状态。
- `index rebuild` 只重建索引和 manifest，不推进页面生成状态，不调用生成模型。

实现状态（2026-12-12）：`index/` 当前只导出 `chunks.jsonl` + `manifest.json`，没有预构建倒排索引（`bm25/` 未落地）；`mw search` 在内存建索引，`--json` 只返回摘要、不含命中详情。

---

## 7. 持久化、事务与缓存

### 7.1 状态模型

`state.json` 至少包含：

```json
{
  "schema_version": 1,
  "commit": "<target-or-current-sha>",
  "snapshot_id": "<hash>",
  "last_complete_commit": "<sha-or-null>",
  "complete": false,
  "plan_hash": "<sha256>",
  "generation_policy_hash": "<sha256>",
  "prompt_version": "page-json@1",
  "index_schema": 1,
  "pages": {
    "modules/auth": {
      "status": "pending",
      "source_commit": "<sha>",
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
- `complete=false` 时，`commit` 不得被解释成“所有页面均来自该 commit”；每页 `source_commit/status` 才是事实。
- 损坏或未来 major 的 state 不得被静默改写；先报错并提供重建路径。

### 7.2 发布事务

不承诺不存在的“跨平台非空目录整体原子替换”。采用以下协议：

| 场景 | 协议 | 对崩溃的保证 |
|---|---|---|
| 新目录完整发布 | 同级 staging 写完、fsync、校验；目标仍不存在时 rename | 目标要么不存在，要么为完整 staging；失败清理 staging |
| 已有目录完整更新 | 获取 OS 锁；写 journal；逐文件 temp+fsync+rename；必要时保留恢复备份；全部完成后最后写 state | 下次启动依据 journal 完成或回滚，state 不提前承认混合状态 |
| 显式部分发布 | 仅发布通过校验的页面/占位和自洽导航；每页保留真实 provenance；报告 `partial=true` | 不把目标 commit 标为完整；后续 update 重新协调所有 pending |
| 索引 | 临时目录构建，最后写 `manifest.json` 作为提交标记 | 无 manifest 或 hash 不符的索引视为不可用并重建 |

事务 journal 使用明确阶段：`prepared` 记录目标文件、hash 和恢复备份；所有页面、导航、单文件、索引、coverage/report 写完并 fsync 后写 `committed`；随后原子写 state；最后写 `done` 并清理。恢复时，未到 `committed` 一律回滚；已到 `committed` 则校验全部目标 hash 后完成 state。hash 不符则恢复旧版或将 workspace 标为必须全量重建，不能带着未知状态继续。

限制必须明确：多文件更新期间，不持锁的外部读者可能看到短暂旧/新文件并存；系统保证的是**无半文件、可恢复、最终自洽**，不是跨平台多读者快照隔离。内部消费者和插件在写入期间尊重 workspace 锁与 state 状态。

- 锁依赖 OS 互斥/文件锁，不以“30 分钟过期”抢占活跃进程。
- journal、备份和 staging 与目标在同一文件系统，禁止跟随预存的 symlink/reparse point。
- 二次 Ctrl-C 可强制结束进程，但恢复记录必须先持久化；磁盘满/权限失败时停止后续提交并保留可诊断现场。

### 7.3 缓存

| 缓存 | 完整身份键 | 安全与一致性 |
|---|---|---|
| 仓库/bare 快照 | 去凭据的 canonical source + commit + 获取策略 | owner-only；完整性校验；损坏则重建 |
| 模型响应 | provider + endpoint 身份 + 模型/revision + 完整 canonical request + schema + 生成参数 + 脱敏策略版本 | `put-if-absent`；冲突不覆盖并记录；不假定同键响应语义等价 |
| embedding | provider/endpoint + 模型/revision + 维度 + 规范化内容 hash + schema | 与模型缓存同级保护 |

- endpoint 身份包含规范化 scheme/host/port/base path，不含 userinfo、Token 或敏感 query。
- 缓存可能含私有代码和模型响应，默认物理位置在**当前用户 OS 缓存目录**，不是不可信仓库 checkout；`.moonwiki/cache/` 仅作为产品逻辑命名，物理位置差异见 §12。
- Unix 使用 owner-only 目录/文件权限，Windows 使用当前用户 ACL；拒绝通过链接跨越缓存根。
- 缓存只是优化。删除缓存可改变模型正文和延迟，但不得改变安全策略、计划、索引算法或覆盖口径。
- 缓存命中不重复计费；缓存冲突、反序列化失败和版本不兼容均按 miss/警告处理，不执行其中内容。

---

## 8. 可靠性、性能与评测

### 8.1 并发、预算与降级

| 控制 | 契约 |
|---|---|
| 调度 | PageSpec DAG；默认模型并发 4；磁盘枚举和 Git 操作有独立上限，避免无界任务 |
| 背压 | 文件、chunk、HTTP 和事件均使用有界队列；不将整仓内容和所有页面 IR 无上限常驻内存 |
| 预算 | 每次模型/embedding 尝试先 `reserve(worst_case)`，结束后 `settle(actual)`；取消和异常必须释放未使用预留 |
| 重试 | 仅 429、可重试 5xx、超时等按分类重试；尊重 Retry-After；指数退避 + 有界抖动；鉴权/配置错误不重试 |
| 费用 | `--max-cost` 是依据用户价格表和 usage 的**估算硬限制**，不是对 provider 真实账单的保证；未知 revision/价格必须显式标记 |
| 总预算 | 单仓库预算包含生成与 embedding 的各次尝试；报告可分项，但不得把 embedding 排除在总上限之外 |
| 降级 | embedding 失败可降级 BM25；语言解析失败降级目录图并标低置信度；图失败降级文字；引用失败不能降级为无引用事实页 |
| 取消 | 一级停止新任务并等待短暂收尾；二级终止。所有路径都写可用的部分报告或说明无法写报告的原因 |

实现状态（2026-12-12）：当前执行器按 ready 集合顺序执行，未启用表中的 4 路模型并发；DAG 已为依赖/取消/并发预留。预算账本按每次运行创建，不跨 `update` 累计；`reserve` 是最坏情况准入，`settle` 不再次校验上限，失败尝试若无 usage 会释放预留，可能低估 provider 实际计费。

### 8.2 指标定义

| 维度 | 指标 | 口径/门禁 |
|---|---|---|
| 质量 | CodeWikiBench 风格分 | 固定 rubric、judge、commit、配置；M 档 ≥70，重复运行报告中位数和方差 |
| 引用 | 定位有效率 | 路径、行号、快照、证据 ID 均有效；接受产物目标 100% |
| 引用 | 断言支持度 | 独立 judge + 人工抽样判断证据是否支持文字；单独报告，不被定位率替代 |
| 图 | 发出图校验率 | 发出的图必须通过安全子集校验，目标 100%；另报请求图成功率和文字回退率 |
| 覆盖 | 全仓图分析率 | `graph_analyzed / eligible_repo` |
| 覆盖 | 范围内图分析率 | `graph_analyzed / eligible_scope` |
| 覆盖 | 索引率 | `indexed / eligible_scope`；索引不等于文档分析 |
| 覆盖 | 文档证据覆盖率 | 被接受页面事实证据实际引用的 eligible 文件比例，单独报告 |
| 覆盖 | 包可见性 | `(deep + thin) / recognized_packages = 100%` |
| 性能 | 冷/暖启动、更新时间 | 墙钟 p50/p95；列明 clone、索引、生成、校验各阶段 |
| 资源 | RSS、磁盘、文件数 | M 档峰值 ≤2 GiB；所有拒绝和降级有原因 |
| 成本 | token、估算费用、缓存、重试 | 每次尝试可归因；预算超出量按本地估算为 0 |
| 可靠性 | 页面失败率、恢复率、崩溃恢复 | 部分发布全部可校验；kill/磁盘满/锁冲突测试无损坏状态 |
| 安全 | 凭据、路径、注入、越权网络 | 恶意夹具命中数与阻断率；秘密材料零落盘、零日志 |

### 8.3 性能目标和同口径对比门禁

产品目标保持不变：

| 档位 | 全量目标 | 页面 | 质量 | 估算成本 |
|---|---|---|---|---|
| S，约 1 万行 | ≤2 分钟 | 6–10 | ≥70 | ≤$0.50 |
| M，约 10 万行 | p50 ≤10 分钟，p95 ≤15 分钟 | 10–18 | ≥70 | ≤$3 |
| L，约 50 万行 | ≤30 分钟 | 15–25 | ≥68 | ≤$8 |
| XL，100 万行以上 | 允许显式范围收缩 | 15–25 | ≥65 | ≤$10 |

此外，变更 ≤5% 的 update ≤2 分钟，无变化按 §6.2 的严格定义 0 次生成调用。

每次发布候选执行：

1. 固定仓库 URL 和 commit、干净/脏工作区状态、硬件、操作系统、网络、模型/provider/revision、温度、并发和缓存温度。
2. MoonWiki 与可运行基线使用同一代码快照和可比模型配置；报告不支持的配置，不做“不同模型的价格/速度”直接横比。
3. 冷启动与暖缓存分开；至少报告样本数、p50、p95、失败率和方差，不能只选最好一次。
4. 核心链路相对门禁为：质量不下降的前提下，MoonWiki 的延迟和估算成本不劣于同口径可运行基线的中位数；公开数据不足时结论为 `unverified`。
5. 对 update 分别构造 0%、1%、5%、20% 变更，以及重命名、删除、非祖先历史和人工编辑场景。

### 8.4 分层测试

| 层 | 内容 | 时机 |
|---|---|---|
| L0 | schema、路径、配置信任域、BM25、IR、Mermaid、安全 AST、退出码 | 每次提交 |
| L1 | 固定模型回放、计划/索引确定性、增量、预算、崩溃恢复、并发锁 | 每次提交/每日 |
| L2 | 真实 provider 的 S/M/L 端到端、企业代理和 CA、资源与性能 | 每夜/发布前 |
| L3 | rubric judge、断言支持度、人工抽样、同口径基线 | 里程碑/发布前 |
| L4 | kill、磁盘满、429/5xx、畸形响应、恶意仓库、路径/缓存攻击 | 发布前及安全变更后 |

评测工具只通过公共 `Session` 注入 Recording/Replay Provider 和事件 sink，或在进程外捕获 CLI `--json`。生产代码不读取评测专用环境变量，也不提供通用指标插件面。

---

## 9. 安全架构与对抗性场景

### 9.1 配置信任域

信任优先级不是简单的“CLI > 环境 > 仓库 > 默认”，而是先判断来源是否有权修改该字段：

| 字段类别 | 仓库内 `.moonwiki.toml` | 用户级可信配置 | CLI/环境 |
|---|---|---|---|
| 输出语言、页数偏好、范围偏好 | 白名单字段允许，仍做值域限制 | 允许 | 允许 |
| include/exclude | 只能进一步收窄安全范围；扩大默认包含需用户显式授权 | 允许 | 允许 |
| provider、model、base_url、api_key_env | **默认不接受** | 允许 | 允许 |
| proxy、no_proxy、CA、auth | **默认不接受** | 允许 | 允许 |
| 输出/缓存根、仓库上限放宽、关闭质量校验 | **不接受** | 受限 | 仅显式参数，仍不可逃逸/关闭硬安全规则 |
| pricing | **不接受** | 用户维护 | 仅选择可信价格表 |

这是阻断“克隆仓库即窃取环境密钥”的必要修正。仓库 README、代码、配置注释和模型输出永远不是可信指令。

### 9.2 Git 与内容安全

- 远程优先获取到当前用户所有的 bare 缓存，使用 `ls-tree`/`cat-file` 等 plumbing 构造快照；避免不必要的 checkout、smudge filter 和工作区脚本面。
- 禁止 hooks、子模块递归、仓库脚本、remote helper 任意协议和来自仓库的可执行配置。Git 官方文档同样警告不可信 `.git` 目录的风险[cite:12]。
- 私有凭据通过内存凭据回调/askpass 语义提供，不放在 URL、argv、日志、缓存键或报告中。
- 获取过程由 `ResourceSupervisor` 监督墙钟时间、进程树、缓存磁盘增量、文件数和网络错误；超限终止并隔离部分缓存。字节限制采用流式/采样监督，承认系统 git 单次写入可能带来的少量超额，不宣称绝对磁盘硬隔离。
- HTTP 只接受用户明确配置；HTTPS 跨源重定向剥离 Authorization，限制重定向次数。明文 HTTP 上的 bearer 凭据默认拒绝；无鉴权内网网关需显式配置并告警。
- Mermaid 与 Markdown 渲染都是不可信输入处理；不能依赖“系统提示要求模型不要攻击”。

### 9.3 对抗性场景矩阵

| 场景 | 预期检测/响应 | 一致性或降级要求 |
|---|---|---|
| 仓库配置把 `api_key_env` 指向云密钥并改 base_url | 忽略未授权字段并告警 | 不读取、不发送该秘密；生成可按可信配置继续或明确失败 |
| clone bomb、超大 blob、50k+ 文件、超时 | 资源监督、文件/字节/时间限制、终止进程树 | 部分缓存隔离；不写 Wiki/state |
| symlink/reparse 指向用户目录 | 不跟随并记录 skip | 输出和缓存根不可逃逸 |
| 路径 `../`、绝对路径、Windows 保留名、大小写/Unicode 冲突 | 计划与写出双重拒绝 | 不写任何冲突文件，返回可操作错误 |
| README/代码包含 prompt 注入 | 数据围栏、无工具权限、严格 schema | 注入文本不获得网络、FS 或配置能力 |
| 模型返回伪造 evidence、裸 HTML、Mermaid click | schema/AST/证据白名单拒绝 | 一次有界修复，否则占位或文字回退；坏内容不发布 |
| 恶意/错误 base_url、DNS/重定向跳转到元数据服务 | 仅可信用户配置；重定向和协议策略 | 仓库不能触发；跨源不转发凭据 |
| 429、5xx、超时、空 usage、截断 JSON | 分类重试、上限、usage estimated 标记 | 每次尝试计费/预留；超过预算优雅停止 |
| embedding 持续失败或向量文件损坏 | 降级 BM25 并记录非零警告 | `index_mode=bm25`，不得声称 hybrid |
| 两个 update 同时写同一 workspace | OS 锁拒绝/等待第二个 | 不使用 TTL 强杀活跃写者；state 不交叉 |
| kill、断电、磁盘满、rename 失败 | temp+journal+恢复备份+state 最后提交 | 下次运行恢复完整旧版或完成已记录提交；无半 JSON |
| force-push、replace object、非祖先 commit | manifest 比较；无法可信比较时全量分析 | 不仅凭 diff 跳过页面 |
| 人工编辑 + 新代码变更 | preserve + pending，报告需复核 | 后续运行继续提示/协调，不永久陈旧 |
| state 被手改、缓存被替换 | schema/hash/所有权校验 | state 不可信则停止；缓存不可信则 miss/隔离 |
| 事件管道慢或关闭 | 进度可合并，关键事件背压/失败 | 不丢 usage、预算和终态账务 |
| 多进程写不同 workspace 且共用 provider | 各自限流、429 退避 | 不声称存在跨进程全局费用硬上限 |
| 时钟回拨、系统休眠 | 单调用耗时使用 monotonic；墙钟仅展示 | 不用时间戳判断锁是否失效或内容是否变化 |

---

## 10. 分阶段落地路径与门禁

阶段表示依赖顺序，不以日历承诺代替验证。

| 阶段 | 交付 | 必须通过的门禁 |
|---|---|---|
| M0：关键假设 | 固定 MoonBit toolchain；`moon.mod/pkg`；native 构建；Git bare 读取；HTTP/TLS/代理/CA、原子写/锁、canonical JSON、TOML/frontmatter、Mermaid 子集 spike | 三平台最窄端到端；任一假设失败则更换适配实现，不修改核心契约 |
| M1：确定性底座 | Snapshot、清单、模块图降级、统一计划、BM25、索引、离线 validate/search、公共 Session 骨架 | L0/L1；同输入哈希稳定；零网络路径断网通过 |
| M2：可信生成 | 证据表、PageIR、所有必需 provider、DAG、预算、重试、渲染、单文件、报告 | AC-1/2/3/5/6/7/10；恶意配置/注入/密钥扫描通过 |
| M3：可持续更新 | manifest 比较、人工保护、pending、scope、发布事务、恢复、全部配置命令和 doctor | AC-4/8；0/1/5/20% 更新、非祖先、kill/磁盘满/并发矩阵通过 |
| M4：v0.1 发布候选 | 固定基准集、同口径竞品运行、质量与性能报告、签名/校验和及干净环境安装 | AC-1–8、AC-10 及 AC-9 所需 CLI 前置契约；插件发布时再验完整 AC-9；达到规格门禁或明确不发布“超越”承诺 |
| M5：后续演进 | VS Code 插件、可选 embedding、更多 provider、解析增强；再评估 MCP/多仓库 | 插件只依赖稳定 CLI；向量三平台静态构建通过，否则 BM25 明示降级 |

不得把“代码完成”当作阶段完成；每阶段退出条件是契约测试、恶意夹具和基准结果。

---

## 11. 需求追踪与未来 12 个月扩展

### 11.1 产品能力与验收追踪

| 产品要求 | 架构落点 | 验收 |
|---|---|---|
| 公开/私有 GitHub、GitLab、Gitee、本地目录 | GitAccess、bare 快照、内存凭据、degraded snapshot | AC-1/2 |
| 分支/tag/commit、subdir、include/exclude | Source 解析、Snapshot 裁剪、路径策略 | L0/L1/L2 |
| 多页、导航、单文件、可选 mkdocs | PagePlan、PageIR、统一渲染/组装 | AC-1/3 |
| 事实行号引用、推断标注 | Evidence ID、严格 IR、写前与离线校验 | AC-7 + 支持度抽样 |
| 五类 Mermaid 与失败回退 | 安全 AST、确定性序列化、CI 官方 parse 对拍 | AC-1/7 |
| update、人工保护、无变化 0 调用 | manifest/fingerprint、pending、发布事务 | AC-4 |
| dry-run、token/cost 上限、部分输出 | 统一计划、BudgetLedger、部分发布 | AC-5 |
| BM25、可选 embedding、RRF、版本化索引 | Retrieval SPI、独立 manifest、显式降级 | AC-6 |
| init/config/doctor/version/index rebuild | app/usecases + cli 唯一错误映射 | 命令/退出码契约测试 |
| 中英输出、确定性、无隐式网络 | 版本化 prompt、canonical 数据、Session | L0/L1 |
| Windows/macOS/Linux 单二进制 | native 构建矩阵、平台路径/锁/TLS 适配 | AC-8 |
| 代理、自定义 CA、内网网关 | 可信网络配置、统一内部 HTTP、Git 同步网络策略 | AC-10 |
| VS Code 插件 | 稳定 CLI + NDJSON + version 协商 | AC-9（v0.2） |
| 库 API 与可替换 provider | Session + 4 类公共 SPI | 并发嵌入、无全局状态测试 |

### 11.2 扩展空间

| 方向 | 已预留的稳定边界 | 明确不提前实现 |
|---|---|---|
| 更强语言理解 | `ModuleGraph` 的 confidence/provenance；可新增解析适配器 | v0.1 自研全语言 AST |
| 有界证据扩展 | 页面上下文仍由系统构建；可在固定次数和预算内增加检索轮次 | 无上限 ReAct、模型任意工具调用 |
| 混合检索 | Embedding SPI、schema 版本、RRF | 常驻向量服务、默认 C FFI 强依赖 |
| IDE/MCP/CI | CLI NDJSON、只读索引、公共 Session | 插件复制核心业务、读取内部 state |
| 多仓库 | Source/Snapshot/Report 保留来源身份 | 在 v0.1 状态格式中伪造全局 commit |
| 企业部署 | provider/endpoint/revision、可信用户配置、网络适配 | 仓库配置隐式获得企业凭据 |

扩展原则是“增加数据或适配器，不削弱不变量”。任何新增字段遵循 major 内只增不改；新增安全能力不得把旧默认值变得更宽松。

---

## 12. 实现前需要确认的规格问题

以下不是擅自改变产品范围，而是当前规格内部或与安全目标冲突、必须在实现前澄清的事项：

| 编号 | 问题 | 本架构的临时安全口径 |
|---|---|---|
| SPEC-1 | 仓库 `.moonwiki.toml` 被赋予 model/network/api_key_env/pricing 等权限 | 仓库配置只接受安全白名单；其余来自可信用户配置或 CLI |
| SPEC-2 | `.moonwiki/cache/` 位于被分析仓库内，可能含私有代码且遭链接攻击 | 默认物理缓存移到当前用户 OS 缓存目录；产品树中的路径解释为逻辑命名 |
| SPEC-3 | “无代码变化 0 次调用”与 model/prompt/lang 变化后的失效策略存在歧义 | 采用“同快照 + 同生成指纹 + 上次完整”的严格定义 |
| SPEC-4 | `coverage ≥90%` 的分母未区分全仓、范围内、索引和文档证据 | 同时输出 §8.2 各指标；范围收缩时不得用索引率冒充全仓文档覆盖 |
| SPEC-5 | Azure OpenAI 在 §10.1 标为 v0.1、§14 又列入 v0.2 | 架构保留适配器，不在澄清前宣称对应版本已交付 |
| SPEC-6 | `--embed` 在 CLI/索引范围出现，§14 又归入 v0.2 | 默认 BM25；embedding/SQLite 以 v0.2 为安全交付口径 |
| SPEC-7 | “Mermaid 通过率 100%”未区分内部子集和官方渲染兼容性 | 发出图内部校验 100%，另报官方 parse 对拍和文字回退率 |
| SPEC-8 | “max-cost 硬上限”可能被理解为真实账单保证 | 定义为按用户价格表和可得上界计算的估算限制；真实账单不作保证 |
| SPEC-9 | DeepWiki 附录规模/成本数字口径不一致 | 不用于容量或 SLO 推导，等待可核实一手来源 |
| SPEC-10 | 多文件“原子写入”可能被理解为跨平台目录事务 | 明确无半文件、可恢复和最终自洽；不宣称通用多文件原子可见性 |

若产品规格坚持与临时口径不同，必须先完成显式安全评审并修订对应威胁模型，不能由实现者悄悄放宽。

---

## 13. 架构评审检查清单

任何涉及核心链路的变更必须回答：

1. 是否引入仓库内容到可信配置、网络目标、输出路径或秘密选择的通道？
2. 是否允许模型绕开 `evidence_id` 直接制造路径、行号、HTML、链接或 Mermaid 指令？
3. 是否任何模型/embedding 尝试未经预算预留？
4. 是否用 Git diff 或 commit 代替 manifest/fingerprint 做最终正确性判断？
5. 是否可能让 preserved、pending、placeholder 或失败页永久跳过？
6. 是否宣称了不存在的跨平台多文件原子性，或让 state 早于产物提交？
7. 缓存键是否包含 provider/endpoint/model revision/完整请求/schema/脱敏策略，且物理权限安全？
8. 是否新增并非产品所需的公共 Port、全局状态、隐式环境开关或通用插件体系？
9. 是否丢失关键事件，或声称事件与报告可无条件双向重建？
10. 是否将定位有效率当作语义正确率，或将单次竞品数据当作业界平均？
11. 是否覆盖 Windows 路径/锁/rename、非祖先历史、磁盘满、kill、429/5xx 和恶意仓库夹具？
12. 是否更新契约版本、追踪矩阵和实测证据？

---

## 14. 实现进度（非规范附录，2026-12-12 收口）

本节是实现状态记录，**不改变** §4–§13 的规范结论；规范与实现冲突时仍以规范为准并走显式评审。

- **批次状态**：M2 第一批次、M3 主体批次与 M4 发布候选批次已完成（M4 自 `d898fe8` 起；`moon test` 1338 → **1538 passed**；门禁 `moon run scripts/gate.mbtx` PASS）。逐项证据见 [m2-batch1-delivery.md](m2-batch1-delivery.md)、[m3-delivery.md](m3-delivery.md) 与 [m4-delivery.md](m4-delivery.md)。
- **M3 主体已落地**：§7.1 的 `.moonwiki/state.json` schema v1 与发布事务 terminal marker；§6.2 的 `update` 增量与 AC-4；0/1/5/20% 变更与确定性恢复/故障矩阵；`init/config/pricing/doctor` 信任域与 `--max-cost`；L4 发送前敏感扫描/输出门禁/路径硬化；AC-8 发布构建脚本与 release workflow；report 的 pricing 溯源与 80% 预算告警。
- **M4 已落地**：§5.6 的 `coverage.md`/`coverage.json`/`.moonwiki/scope.json`（同一 Coverage/ScopeManifest 渲染，并入发布事务）；§6.4 退出码裁决（全部页面失败 7、仓库限制 4）；`--force`(generate)、`--max-pages` 与 30 页硬上限、package glob、`--include/--exclude/--package/--exclude-package/--allow-large-repo`、`--source-token-env`；`update` 的 compare 降级；inventory 策略接线修复；确定性占位显式标注。
- **真实证据边界**：L2 直连真实链路与 L3 真实 judge 校准已执行（证据：[m2-l2-evidence.md](m2-l2-evidence.md)、[m2-l3-evidence.md](m2-l3-evidence.md)）；B2 三平台 release 产物 + 合并 SHA256SUMS + 干净安装验证完成；B3 私有远程 + 模型一次调用、真实 `mw update` 增量、真实跨进程锁冲突与 staged 阶段 kill/恢复通过。**不得**据此宣称真实页面质量分、同口径基准或行业平均。
- **与规范的已知偏差**：thin pages / “其他模块索引”页未实现（排除包只在 coverage/scope 中列出）；`scope.json` 的 scores 为规划优先级代理而非六因子评分；`coverage` 仅全仓口径；`report.json` 未含 `scope_contracted` 等字段；`generated_at` 为确定性占位；`--scope changed` 等价全仓 auto；非 Git 本地目录直跑 exit 7；macOS Intel 无产物（官方工具链不支持 Darwin x86_64）；3000+ 非索引语言文件的 `index rebuild` 耗时长且 partial。完整清单见 [m4-delivery.md](m4-delivery.md) §4。
- **未验证（unverified）**：真实 committed 阶段 kill、断电持久性、真实磁盘满；企业代理 + 自定义 CA（AC-10 网络分支）；L3 真实页面质量/断言支持度；同口径基准；真实 provider 账单金额；macOS arm64 本地复核。CI 三平台（ubuntu/macos/windows）离线 gate + native build 已通过；release workflow 三平台构建已通过。
- **2026-12-12 文档审计补充（不得对外宣称已闭环）**：
  - `evidence_id` 强校验只在 JSON PageIr 分支生效；默认 Markdown 路径不强制，PageIr 渲染/frontmatter/LinkResolver 未接入主路径。
  - `index/` 只导出 `chunks.jsonl` + `manifest.json`；BM25 在 `search` 时内存重建，无预构建倒排索引；`mw search --json` 只返回摘要。
  - `report.json` 无独立 `manual_edit_preserved` 字段；人工修改通过控制台 `needs_review`、`report.json` warnings 与 state `pending_regeneration` 表达。
  - VS Code 插件（v0.2）与 MCP（v0.3）未实现；非 Git 本地目录 exit 7。
  - 预算账本按单次运行计，不跨运行累计；失败尝试可能漏记 provider 实际费用。
- **运行时说明**：§4.3 提到的 `moonbitlang/core/async`（http/tls/fs/process）已用于 `platform/local` 的同步 HTTP 客户端，桥接方式为 `@async.run_async_main`（仅允许从同步上下文调用；单进程单 event loop；eval 已改为同步 main + 最小 FFI 读文件）。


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
