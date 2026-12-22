# MoonWiki

![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)

MoonWiki 将 Git 仓库转换为一套结构清晰、可评审、可增量更新的 Markdown Wiki 页面，并把可核查的文件与行号引用作为核心契约，而不是让模型自由编造出处。

项目使用 [MoonBit](https://www.moonbitlang.com/) 编写，定位为可离线运行的命令行工具。生成结果直接落在文件系统中，因此可以提交、评审、在 CI 中 diff，也可以被编辑器与 Agent 复用。

> **项目状态（v0.1.9 已发布，含 ADR-022/023/024/025/026/027/028/030/031；最新已发布 v0.1.9；P1 收敛已落地，2026-12-21）：** M0–M4 已收口；2026-12 生成质量优化批次与 **ADR-010 引用可核对硬约束**、**ADR-012 P0 收敛**、**ADR-013–ADR-020 P1 收敛**、**ADR-022 生成体验收敛**已完成：唯一发布协议 PageJson（当前 token `page-json@1+citation-render@1+structure@2`）+ 渲染后引用审计（`citation_missing` / `citation_line_missing` / `citation_mismatch` / `citation_id_leaked`）、`--output-format markdown` 退役（CLI exit 2）、逐条 `path:Lx-Ly` 引用与 `code`/`list` 可见来源、旧协议 state 升级与 `--force` 门；P1 新增厚包拆页/`thin` 配置化、C2 系统图主图（真实证据锚定、`contract_missing_system_diagram`）、文档标题边界切块与符号/引用图报告、结构化两阶段摘要、源码引用占比 60% 门禁与 `validate --strict` 同口径、state `citation_policy`/`--source-links remote --source-base`/人工修改闭环/旧扁平布局告警、排除包“其他模块索引”与 `package_visibility.listed`、真实 `--scope changed`、非 Git 本地目录降级快照、预构建 BM25 索引/搜索 JSON 详情/CJK 分词、G-BULK 批量读取（400 文件 `index rebuild` 79–81s → ~1s）、C0 语言归一、`usage_accounting` 未知尝试记账；G-MODEL 并发按 ADR-019 记 BLOCKED。门禁 `moon run scripts/gate.mbtx` 通过（含依赖审计自测与 L4 离线基准阈值），测试数与最新证据、已知限制与 `unverified` 清单见 [项目状态](docs/project-status.md)；现行设计见 [生成设计](docs/wiki-generation-design.md)，裁决见 [decisions.md](docs/decisions.md)。ADR-022 新增：契约驱动输出预算（未知能力不再按 2048 硬上限）、可信用户配置 `model.max_output_tokens`、逐页有界自适应恢复（升级/compact/定向修正）、信任硬门禁与完整性软质量分级（`--strict-quality` opt-in）、auto 收缩/`--dry-run` 不再伪装失败；ADR-023 新增（opt-in `--planning llm`）：一次有界编辑规划调用只让模型对系统候选知识单元做 include/merge/omit 选择，系统严格校验/规范化/确定性展开并保持可见性 100%/收缩/预算不变量，接受计划写入 `.moonwiki/plan.json` 按结构键复用，失败/截断/无效回退确定性，默认 deterministic 模式与报告字节/hash 不变；ADR-024 新增：块字段契约单一真源（字段表同时驱动严格解析器与提示词字段指南，`paragraph` 仅 `type,text`）；恢复入口仅将精确非空合法 `paragraph.evidence_ids` 规范化为 `claim(fact)` 并记 `schema-normalized` warning；`--lang` 进入 style constraint 与必需章节标题；`malformed-json` 输出内容无关字段级诊断并驱动定向修复；预算系数/阈值保持 ADR-022 不变。ADR-025 新增：单文件读取上限（2 MiB）只约束 eligible 文件，被跳过或排除的超限文件不再拒绝整仓；仓库级文件数/总字节上限仍对全部上报文件在过滤前生效；`.qoder` 等 IDE/Agent 工具目录归入 tooling 证据跳过，本仓库以 `.moonwiki.toml` 的 `repository.exclude = [".qoder/**"]` 收窄清单。真实模型在本轮协议下的恢复率/质量/成本与编辑规划质量/服从性仍 `unverified`，复跑需授权并记录 `truncated-output`/400/恢复计数与规划 outcome。
> **v0.1.9 变更摘要（2026-12-21）：** ADR-025 清单上限语义与 `.qoder` 过滤、ADR-026 输出预算校准/失败隔离/告警降噪、ADR-027 compact 有效完整性契约与 strict 统一口径、ADR-028 逐次模型调用归因/ledger v2/报告计时语义/覆盖率显式比例、ADR-029 G-MODEL 多进程隔离 worker 设计裁决（未启用运行时并发）、ADR-030 页面身份系统强制注入/报告覆盖率 JSON 修复、ADR-031 本地 Git 仓库 commit 传播与本地修订选择口径（product-spec v1.8 / system-architecture v2.8）；真实模型受控运行与已知边界见 [项目状态](docs/project-status.md) §4/§5/§6 及 `benchmarks/real_model_runs.jsonl`。

> **当前 main（2026-12-22）：** 含未发布的 ADR-032、ADR-033 Phase 0–5 离线实现（`--generator`，默认仍 `llm`）、ADR-034 文档基线同步（product-spec v1.11 / system-architecture v2.11）与 ADR-035 默认切换预注册协议/真实评测执行（24 模型 + 12 deterministic，36 样本；关键门槛失败/未验证）/不切换裁决及兼容矩阵测试（默认仍 `llm`）；最新已发布仍 0.1.9。

## 为什么需要另一个 Wiki 生成器？

多数 AI 文档工具以在线问答体验为中心，而 MoonWiki 解决的是另一个问题：产出团队可以**提交、评审并持续与代码保持同步**的 Wiki 页面。

- **引用可核对契约（ADR-010）** —— 核心以 `evidence_id` 白名单约束引用；PageJson 是唯一发布协议，系统渲染为 `[path:Lstart-Lend](...#Lstart-Lend)` 可见来源（`code`/`list` 等每个带证据 block 都有来源行，正文不出现裸 evidence id），并由产物级审计 `validate_rendered_citations` 逐 token / 逐 block / 全局覆盖校验标签、行号与 anchor；`mw validate` 与 `--strict` 均复跑同一审计。`--output-format markdown` 已退役（exit 2）。
- **确定性控制面** —— 页面结构、导航、范围与预算均由确定性代码计算，只有页面正文由模型生成；页内主系统图由系统按依赖/文件图注入锚定章节（Architecture→架构概览、Module/Layer→定位与职责、Flow→流程概述、Api→接口概览）并绑定真实文件 chunk 引用（ADR-008 C2 / ADR-014），模型图仅作补充图且必须带 evidence_id。
- **成本可控** —— 每次模型尝试都先按最坏情况预留预算，结束后再结算；可用 `--max-tokens` / `--max-cost` 设置单次运行的硬上限（`--max-cost` 需价格表）。
- **增量更新** —— 正确性由 manifest 与内容指纹决定，而不是仅依赖 `git diff`；`update`（以及 `generate --scope changed`）只重生成受影响页（厚包拆分下改一个子目录只重生成对应子页），无变化 0 次模型调用；保留人工修改并标记待复核（`needs_review` / `pending_regeneration` / 报告 warnings），`mw validate` 失败时给 `mw update --force` 提示，`--force` 可覆盖；旧协议 state（`page-json@1` / `page-json@1+citation-render@1` / `markdown-fallback@1`）无人工修改时自动全量重生成并告警，存在人工修改时须显式 `--force`（否则 exit 2，模型 0 调用、人工内容保留）。
- **默认安全** —— 仓库内配置被视为不可信输入；凭据不会写入 URL、日志、缓存或报告。

现行规范基线为 [docs/product-spec.md](docs/product-spec.md) v1.11 与 [docs/system-architecture.md](docs/system-architecture.md) v2.11（ADR-021～035 受控基线；ADR-035 未改变基线条款/版本，预注册评测已执行并裁决不切换（关键门槛失败/未验证），保持默认 `llm`）；当前状态、已知限制与 `unverified` 清单只维护在 [docs/project-status.md](docs/project-status.md)，现行实现设计见 [docs/wiki-generation-design.md](docs/wiki-generation-design.md)。

生成器模式（ADR-033 Phase 0–5 已离线实现，默认仍 `llm`，协议/state/发布/并发不变）：`--generator llm|hybrid|deterministic`（`--generator llm` 可回滚）；`deterministic` 零模型零网络，`hybrid` 为确定性底座+受限叙事槽位/失败隔离/自动降级；ADR-035 已预注册默认切换评测协议、完成离线兼容矩阵（`src/cli/generator_compat_test.mbt`）并执行预注册真实评测（36 样本 = 24 模型 + 12 deterministic；35 条 `adr035_*` ledger + 1 条无 report 失败；预算 378,509/1,600,000），关键门槛失败/未验证（strict 新增阻断、partial 33.3%、slot_fallback 82.1%、有效页 28<32；人工盲评/语义断言/逐槽位 ROI/费用/墙钟 `unverified`），裁决保持默认 `llm`、未批准切换，详见 [docs/wiki-generation-design.md](docs/wiki-generation-design.md) §5.10–§5.13 与 [docs/project-status.md](docs/project-status.md) §4/§6。

## 架构一览

MoonWiki 按依赖区隔离职责，依赖方向由 `scripts/audit_deps.mbtx` 在门禁与 CI 中机械校验：

```
src/
├── core/          纯领域逻辑（不访问文件系统、网络、时钟或随机源）
│   ├── model      不可变仓库快照与证据值对象
│   ├── inventory  确定性文件发现与过滤
│   ├── graph      包图、依赖边、入口与角色分类
│   ├── retrieval  标题边界分块、符号/引用图、CJK 分词、BM25 与预构建索引
│   ├── document   页面 IR、渲染、页面契约、链接与 Mermaid 校验、生成器模式
│   ├── facts      PageFacts、确定性块编译器、槽位注册/合并与确定性缓存键（ADR-033）
│   ├── change     快照比较与影响传播
│   ├── context    证据表与上下文打包
│   ├── plan       确定性页面规划与范围收缩
│   └── reporting  运行报告、覆盖率汇总与确定性 JSON
├── app/           仅做编排；使用 core 契约与注入的 API
│   ├── runner     DAG 调度、预算账本、取消传播、重试策略与恢复决策
│   └── usecases   generate / update / validate / search / index / config / doctor
├── api/           唯一默认组装根 + 公共 SPI 边界（GitAccess、ModelProvider、EmbeddingProvider、RunControl）
│   ├── spi        冻结的 SPI 契约与离线假实现（Recording/Replay）
│   └── session    公共 Session 门面、可信组装、事务化发布与恢复入口
├── platform/      平台适配器（只实现 api 声明的 SPI，不 import app/cli/root-api）
│   ├── local      FS、进程、HTTP/TLS/代理/CA、锁、journal、发布事务
│   ├── git        本地/bare 快照、非 Git 本地目录快照、cat-file 批量读取、远程 clone/fetch/askpass
│   ├── model_*    openai / anthropic / gemini / ollama / azure
│   └── embedding  OpenAI-compatible embeddings（v0.2 可选）
├── cli/           参数、退出码、NDJSON、产物物化（只调用 api）
├── mw/            薄入口包：仅调用 cli.run_main，使安装产物名为 mw
└── eval/          离线评测二进制（不被产品二进制依赖）
```

依赖区规则（`scripts/audit_deps.mbtx`，当前 25 个包 / 0 violations）：

- `core/**` 只能依赖 `core/**`；纯函数，时间与随机性由调用方注入。
- `api/spi` 只能依赖 `core/model` 与标准库。
- `app/**` 只能依赖 `core/**`、其它 `app` 包与 `api/spi`（不能依赖 platform 具体实现、`cli`、`api/session` 或 `eval`）。
- `platform/**` 只能依赖 `core/**`、`api/spi` 与其它 `platform` 包（不能依赖 app、cli、api/session）。
- `api/session`（api 根）是唯一默认组装根，可依赖 `core`、`app`、`api/spi` 与 `platform`，不能依赖 `cli`/`eval`。
- `cli/**` 与 `src/mw` 只能依赖 `api/session`、`api/spi`（及同区包），不直接依赖 `app/core/platform`。
- `eval/**` 是独立离线评测工具，产品二进制不依赖它。

`core/` 下的任何包都不得访问文件、网络、环境变量或时钟；时间与随机性由调用方注入。

## 安装

### 预编译二进制（GitHub Releases）

从 [GitHub Releases](https://github.com/hnlyxiaobing/moonwiki/releases) 下载对应平台的归档
（Windows x86_64、macOS arm64、Linux x86_64），用 `SHA256SUMS` 校验后解压，将 `mw`（Windows 为 `mw.exe`）放入 `PATH`。
若 Releases 页面暂无附件，可直接使用下方 Mooncakes 安装；发布与附件状态见 [项目状态](docs/project-status.md)。

```bash
# macOS / Linux 示例：最新已发布版本 0.1.9；GitHub Releases 的 0.1.9 三平台归档与 SHA256SUMS 已上传
sha256sum -c SHA256SUMS --ignore-missing
tar -xzf mw-0.1.9-linux-x86_64.tar.gz
./mw version
```

> 当前版本 `0.1.9`（ADR-025/026/027/028/030/031 等）已于 2026-12-21 发布到 mooncakes（registry checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`；`moon install hnlyxiaobing/moonwiki/src/mw@0.1.9` 安装成功，`moon run src/mw -- version` 输出 `moonwiki 0.1.9`；上一版本 `0.1.8`（checksum `32a0782777706d3f609956cc274c1cd2e09590744928e688037aefa8517f025e`），`0.1.7` 于 2026-12-21 发布并含 ADR-012～020 P1 收敛与文档基线重基线，`0.1.6` 于 2026-12-16 发布；校验和记录在 [项目状态](docs/project-status.md) §1）；GitHub Release v0.1.9 已由 release workflow 自动构建并上传三平台归档与 SHA256SUMS（2026-12-21，run 50858414020；见 [运行与发布维护](docs/operations-and-release.md) §6）。

> macOS Intel（x86_64）暂不提供预编译产物：官方 MoonBit 工具链安装脚本目前不支持  
> Darwin x86_64（`Unsupported platform`），待上游支持后恢复；详见  
> [项目状态](docs/project-status.md) 的已知限制。

### Mooncakes 全局安装

```bash
moon install hnlyxiaobing/moonwiki/src/mw
mw version
```

`src/mw` 是唯一产品可执行入口，安装产物名为 `mw`；实现位于库包 `src/cli`（本地开发可用  
`moon install ./src/mw --bin <dir>`，不产生该包之外的副作用）。mooncakes 当前已发布版本为 `0.1.9`（2026-12-21，registry checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`；上一版本 `0.1.8`，2026-12-21；校验和记录在 [项目状态](docs/project-status.md) §1）。

### 作为库依赖

```bash
moon add hnlyxiaobing/moonwiki
```

## 快速开始

**一次性配置**（Windows PowerShell 单行命令；只保存凭据的**变量名**，值不写入任何文件）：

```powershell
mw config set --user model.provider openai-compatible
mw config set --user model.model deepseek-chat
mw config set --user model.base_url https://api.deepseek.com
mw config set --user model.token_env DEEPSEEK_API_KEY
```

每次新开终端设置一次凭据（`export` 在 PowerShell 无效，多行反引号续行也不可靠，
请用单行）：

```powershell
$env:DEEPSEEK_API_KEY = "sk-..."
```

进入希望输出 Wiki 的目录，然后**不带任何 flags** 直接生成：

```powershell
Set-Location 'C:\Users\hnlyh\Downloads'
mw generate https://github.com/owner/repo
```

产物落在当前目录的 `wiki/`（`.moonwiki/state.json` 等同目录）。也可用仓库内嵌套相对路径（如 `--out wiki/v2`），相对引用前缀会按实际输出深度自动计算。绝对/仓库外 `--out`（含盘符）在默认 `relative` 源码链接下会被拒绝（exit 2），需改用 `--source-links none`（或仓库内相对 `--out`）；此时 `.moonwiki/state.json` 等状态产物落在该绝对父目录下。

其他常用命令：

```powershell
# 可在任意目录（包括生成目录）执行
mw generate https://github.com/owner/repo --dry-run   # 只看页面计划，不调用模型
mw update https://github.com/owner/repo               # 增量更新；无变化时 0 次模型调用
mw config --user list

# 本地 Git 仓库或非 Git 本地目录均可作为 source（非 Git 目录降级为无 commit 的确定性内容快照）
mw validate                                           # 校验 wiki/（默认即含渲染引用审计；--strict 额外检查契约与源码引用占比门禁）
mw validate --strict --min-source-citation-ratio 0.6  # 严格校验（阈值也可由 state citation_policy 记录）
mw search "parse toml" --json                         # 优先用 .moonwiki/index/bm25 预构建索引；输出 hit_details 详情
mw generate . --scope changed                         # 真实增量范围（需要已有可信 state；无变化 0 次模型调用）
mw generate . --source-links remote --source-base https://github.com/owner/repo  # remote 链接需显式可信 base + commit
```

> `--scope changed` 输出固定为 `wiki/` 且不接受 `--single-file`；缺少可信旧 state 时 exit 2（不静默退化全仓）。
> 模型响应缓存默认开启：位于用户 OS 缓存目录的 `moonwiki/model-cache`（不写入仓库 `.moonwiki/cache/`），owner-only 权限、完整身份键与 put-if-absent；损坏/不兼容按 miss + warning 回退，缓存命中不重复计费。`hybrid`/`deterministic` 另使用确定性编译缓存（同目录 `moonwiki/deterministic-cache`，独立内容键、严格 JSON 记录+校验和、单条上限 16 MiB、损坏 warning miss 重编译）；`--no-cache` 同时关闭两套缓存，dry-run 不挂载。
> 生成器模式：`--generator llm|hybrid|deterministic`（默认 `llm`；`deterministic` 零模型零网络并放宽模型/provider 预检，`hybrid` 每页一次多槽位调用、失败回退确定性底座并预注册自动降级，`--generator llm` 为回滚开关）；三模式共用 PageIr/模板/渲染/引用审计/契约/发布。
> `--source-links remote` 在非 Git 本地目录/无 commit 快照上会在调用模型前 exit 2；生成的 remote 链接由 state 中的 `citation_policy` 驱动 `mw validate` 离线复跑。
> 仓库 `.moonwiki.toml` 新增安全键：`quality.min_source_citation_ratio`（只能提高到 ≥0.60）、`planner.thin_max_files`/`planner.thin_max_bytes`、`filters.exclude_tests/fixtures/archives`（bool，默认 false，只能排除）。

**用户级可信配置**：`~/.moonwiki/config.toml`（Windows 为 `%USERPROFILE%\.moonwiki\config.toml`），
只接受 `model.provider` / `model.model` / `model.base_url` / `model.token_env` / `model.max_output_tokens` 五个键，
由 `mw config [list|get|set] --user` 读写；优先级为 CLI flags > 用户级配置 > 内置默认。
未配置 `model.token_env` 时依次按环境中的 `DEEPSEEK_API_KEY`、`OPENAI_API_KEY`、`MOONWIKI_API_KEY`、
`ANTHROPIC_API_KEY`、`GEMINI_API_KEY`、`AZURE_OPENAI_API_KEY` 推断变量名（只读取变量名，不读取值）。

仓库内 `.moonwiki.toml` 仍被视为不可信输入：只能用安全白名单键（`project.*`、`repository.*`、`monorepo.*`、`quality.*`、`planner.thin_max_*`、`filters.exclude_*`，见 [运行与发布维护](docs/operations-and-release.md) §2；CLI 未显式指定时生效，CLI > 仓库配置 > 内置默认），禁止提供 provider / model / base_url / proxy / CA / 凭据 / pricing；`mw config set` 写入这些键会被拒绝（exit 2）并提示 `--user` 或 CLI 写法，手工写入的禁止键在加载时被忽略并告警。

**提交建议（product-spec §5.2）**：`wiki/` 与 `.moonwiki/state.json` 默认建议提交；  
`.moonwiki/cache/` 不提交；`.moonwiki/index/` 可选提交（便于 CI/其他机器复用）。  
`mw init` 写出的 `.moonwiki/.gitignore` 只忽略 `pricing.toml` 与临时文件，并提示提交 state.json。

**凭据**：私有仓库用 `--source-token-env <ENV>`（只作用于远程 git），模型用  
`--token-env <ENV>` 或用户级 `model.token_env`（只作用于 provider）。只有命令行**显式**  
给出的 `--token-env` 才会在省略 `--source-token-env` 时回退为 git 凭据（兼容旧用法）；  
用户级配置或平台推断出的变量名不会，避免把模型 API key 发给 GitHub。  
凭据从不进入 URL、argv、日志、缓存键或报告。

## 30 秒验证引用契约（离线）

不配置模型、不联网即可用固定夹具验证 ADR-010 引用契约（Windows 请先把 `TEMP`/`TMP` 指向独立外部目录）：

```powershell
$env:TEMP = Join-Path $env:LOCALAPPDATA "Temp\mw-demo"; $env:TMP = $env:TEMP
New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
moon test -p src/app/usecases -f "*citation acceptance*" --no-parallelize   # 期望 11 passed
moon test -p src/cli -f "*citation acceptance*" --no-parallelize            # 期望 9 passed
```

固定输入在 [`scripts/testdata/citation_acceptance/`](scripts/testdata/citation_acceptance/README.md)：`repo/` 是 8 个 eligible 文件的演示仓库，`replay/overview.json` 是固定的 PageJson 响应，`expected/overview.md`（96 行 / 6,252 字节）是期望页面；命令与完整断言见 [`EXPECTED.md`](scripts/testdata/citation_acceptance/EXPECTED.md)。默认 `generate` 的产出与期望页面逐字节一致，关键片段如下：

```markdown
> **本文引用的文件**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)、…

Ledger 的公开算术入口位于第 12 至 18 行：add 返回两个整数之和，double 返回一个整数与自身之和。[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

**本节来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

**图表来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)

**表格来源**：[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)

**代码来源**：[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)

**列表来源**：[README.md:L1-L6](../../README.md#L1-L6)

**来源**：[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)
```

要点：`src/ledger.mbt` 被默认 8,000 字节预算切成 `#L1-L11` 与 `#L12-L18` 两块，因此引用标签恒为 `src/ledger.mbt:L12-L18`、相对锚点恒为 `#L12-L18`；`claim`/`callout` 行内引用与 `**代码来源**`/`**列表来源**`/`**本节来源**` 等块级来源均可见；渲染后的可见正文不出现裸 evidence id 或裸 `#Lx-Ly` 锚点文本（合法链接目标除外）。离线测试同时覆盖 4 个 `citation_*` 审计负例、`mw validate` / `--strict` 篡改 exit 6、`--output-format markdown` exit 2、旧协议 state（含上一版组合 token `page-json@1+citation-render@1`）自动重生成与人工修改 `--force` 门。

完整 CLI 演示（需要已按上方“快速开始”配置模型；会发起模型调用）：把夹具复制成临时 Git 仓库，生成后跑严格校验，期望 `validate --strict` exit 0：

```powershell
$demo = Join-Path $env:TEMP "moonwiki-citation-demo"
Remove-Item -Recurse -Force $demo -ErrorAction SilentlyContinue
Copy-Item -Recurse scripts/testdata/citation_acceptance/repo $demo
git -C $demo init -q; git -C $demo add .
git -C $demo -c user.name=demo -c user.email=demo@example.invalid commit -qm "ledger demo fixture"
Set-Location $demo
moon run <moonwiki-repo>\src\mw -- generate . --out wiki --model <model> --provider openai-compatible
moon run <moonwiki-repo>\src\mw -- validate . --out wiki --strict   # 期望 exit 0
```

离线可复现以测试与 replay 为准；真实模型返回等价 PageJson 时引用行与 `expected/overview.md` 相同（真实模型契约与审计通过率仍为 `unverified`）。

## 命令与退出码

| 命令 | 作用 |
| --- | --- |
| `mw init` | 写 `.moonwiki.toml`、`.moonwiki/pricing.toml` 与 `.moonwiki/.gitignore`（已存在则跳过并提示） |
| `mw generate <source>` | 生成 Wiki；`--dry-run` 只输出页面计划与成本估算，不调用模型 |
| `mw update <source>` | 基于 `.moonwiki/state.json` 的增量更新（输出固定为当前目录 `wiki/`；无变化 0 次模型调用；旧协议 state 自动重生成，人工修改旧协议页需 `--force`） |
| `mw validate [source]` | 校验链接、Mermaid、frontmatter（存在时）；有 snapshot/evidence/IR 侧车时校验引用与渲染后引用审计（默认与 `--strict` 均执行），resolver 优先读 state `citation_policy`（旧 state 回退推断并 warning）；`--strict` 额外要求无告警/无 unverified/严格 frontmatter/页面契约/源码引用占比门禁（`--min-source-citation-ratio` 可覆盖，失败 exit 6） |
| `mw search <query> [source]` | 本地 BM25 检索：优先加载 `.moonwiki/index/bm25/` 预构建索引（`--index <dir>` 默认 `.moonwiki/index`；缺失/损坏/不兼容 warning 回退内存重建）；`--limit` 默认 10；`--json` 保留摘要（`hits` 数值等）并 additive 输出 `hit_details` 详情（id/path/行号/score/heading_path/snippet/text/content_hash）、`index_source`、`warnings` |
| `mw index rebuild [source]` | 重建 `.moonwiki/index/`（`chunks.jsonl`+`manifest.json`+`bm25/` 三文件；`--index <dir>` 可改目录）；`--embed` 在 v0.1 被拒绝（exit 2） |
| `mw config list/get/set` | 管理仓库配置；`--user` 读写用户级可信配置；`pricing init/set/list` 管理价格表 |
| `mw doctor` | 离线环境检查：git 仓库、配置与信任域、价格表、凭据环境变量是否存在、工作区可写性与平台 |
| `mw version` | 版本信息 |

> `validate` / `search` / `index rebuild` 的位置参数 `[source]` 缺省为当前目录（支持本地 Git 仓库或非 Git 本地目录；后者降级为无 commit 的确定性快照）；
> `config` 的完整语法为 `mw config <list|get|set> [key] [value] [--user]` 与 `mw config pricing <init|set|list>`。

| 退出码 | 含义 |
| --- | --- |
| 0 | 成功 |
| 2 | 参数或配置错误（含 `--scope all` 缺少 `--allow-large-repo`、绝对/外部 `--out` 与 `relative` 链接冲突、`--embed`、`--output-format markdown`（已退役）、旧协议 state 有人工修改且未传 `--force`、无效 `--source-links remote` 等） |
| 3 | 仓库访问失败（网络、权限、Token；含大部分 inventory 错误） |
| 4 | 超出仓库限制（文件数/总字节/单文件大小），或 Monorepo 规划收缩且未传 `--allow-partial` |
| 5 | 超出成本/token 上限，已保留部分输出 |
| 6 | 校验失败（引用/渲染引用审计 `citation_*`/链接/Mermaid/frontmatter/页面契约，或 `validate --strict` 失败） |
| 7 | 模型调用失败且无法重试（含全部页面失败/被扣留） |
| 8 | 内部错误（含发布事务锁被占用、取消、状态损坏等） |

引用审计失败时 stderr 输出 `error: citation: <page>: <code> at <location>: <detail>`；页面契约失败输出 `error: contract:`；strict 另有 `error: strict-warning:` 与 `error: strict: validation is unverified`。

### 范围与页数

- `--max-pages <n|auto>`：页数硬上限；`auto` 按 eligible 文件数分档取 10（≤500）/ 18（≤5,000）/ 25（>5,000），所有取值最终封顶 30；页面少于 6 页时输出 “content may be insufficient” 警告。
- `--scope auto|all|changed|packages:<glob>`：`packages:` 支持 `*`、`**`、`?` glob；`changed` 走 state 驱动增量引擎（需已有可信旧 state，缺/损坏 exit 2；无变化 0 调用；输出固定 `wiki`、不接受 `--single-file`）；`all` 必须配合 `--allow-large-repo`。
- `--package <glob>` / `--exclude-package <glob>`：在 `auto` 基础上强制纳入/排除包；排除优先；`update` 同样支持。`--include` / `--exclude` 追加 inventory 过滤规则（仅 `generate` CLI）。
- `--allow-large-repo`：仅 CLI 显式参数可放宽仓库上限（仓库配置只能收窄）；默认上限 50,000 文件 / 1 GiB，放宽到 1,000,000 文件 / 2,147,483,647 字节（Int32 上限）。规划收缩未传 `--allow-partial` 时返回 exit 4。
- `update` 不支持 `--out`、`--max-pages`、`--single-file`、`--include`、`--exclude`；支持 `--source-links relative|remote|none` + `--source-base`；输出固定为当前目录的 `wiki/`，`project.max_pages` 等仓库配置仍会生效。

### 输出目录

`--out` 默认 `wiki`，相对当前工作目录；支持嵌套相对路径（如 `--out wiki/v2`），相对引用前缀按实际输出深度计算，并与 `mw validate` 共用同一规则。绝对路径 / 盘符（如 `--out 'C:\Users\me\Downloads\wiki'`）在默认 `relative` 源码链接下会被拒绝（exit 2）；CLI 可用 `--source-links none` 放宽；`--source-links remote` 需显式 `--source-base <absolute http/https URL>` 且有已解析 commit（非 Git 本地快照/缺失 base 在调用模型前 exit 2），链接形如 `<base>/<commit>/<path>#Lstart-Lend`，`mw validate` 依据 state 的 `citation_policy` 离线复跑审计。绝对 `--out` 时被拆成「绝对父目录作为发布事务根 + 最后一段作为相对产物前缀」，`.moonwiki/state.json` 等状态产物落在该绝对父目录下。`UNC`、`C:relative`、`..` 与保留设备名会被拒绝。

### 进度与告警反馈

`generate` / `update` 在人类模式输出 stderr 状态行（启动行、阶段里程碑、页面进度、重试/失败、索引导出计数，带 `elapsed` 与诚实的 `remaining` 估计）、`--json` stdout NDJSON（事件带 `ts` 与单调 `seq`）与 stdout 完成摘要（`generate` 含 `pages`/`tokens`/`output`/`next`，`update` 含 `no_change`/`regenerated`/`preserved`/`needs_review`/`orphans`）。`--no-progress` 关闭状态行，`--json` 隐含关闭；每条可操作告警在 stderr 恰好打印一次。

敏感信息扫描只覆盖页面选中的证据，并在调用模型前完成脱敏/跳过；结果以聚合计数与分级记录在 `report.json` 的 `sensitive_scan` 字段，逐条命中明细不出现在终端或告警中（`--verbose` 至多输出一行计数）。完整契约见 [运行、部署与发布维护](docs/operations-and-release.md) §5。

### 产物

`wiki/` 下包含树形页面（如 `overview/overview.md`、`modules/<pkg>/...`，厚包拆分子页在 `modules/<pkg>/<seg>/`，排除包系统合成页在 `index/other-modules/`；正文为 PageJson 模板 → 渲染 → 审计通过后的产物）、`SUMMARY.md`、目录索引页、`report.json`、`coverage.md`、`coverage.json`（`--single-file` 额外生成 `wiki.md`）；`.moonwiki/` 下包含 `state.json`（`prompt_version = page-json@1+citation-render@1+structure@2`、additive `citation_policy` 与 `commit_reason`，非 llm 生成器可选 `generator`/`slot_schema_version`）、`scope.json`、`plan.json`（仅 `--planning llm` 的可选持久编辑计划，结构匹配时复用）、`ir/`（模板化 PageIr 侧车，`mw validate` 据此复跑引用审计、契约与源码占比门禁）与 BM25 索引（`index/chunks.jsonl` + `manifest.json` + 预构建 `index/bm25/{manifest.json,docs.jsonl,postings.jsonl}`）。`generate`/`update` 通过 `.moonwiki/txn/` 发布事务写入产物（运行期目录），`state.json` 作为 terminal marker 最后提交；被扣留页面只写占位 Markdown、不写 IR 侧车。非 Git 本地目录快照的 frontmatter `commit` 写 `local-directory-no-commit`、state/report/index manifest 记录 `commit_reason`，不伪造 commit。

### 已知限制（v0.1）

- `report.json` 的 `generated_at` 是确定性占位 `1970-01-01T00:00:00Z`，`phases` 耗时计数为 0；`scope.json` 的 `scores` 使用规划优先级代理分值，不是 product-spec §5.6 的六因子评分。
- 缓存与生成器：模型响应缓存 + `--no-cache` 已实现（用户 OS 缓存目录、owner-only、完整身份键、损坏/不兼容 miss + warning、命中不重复计费）；`hybrid`/`deterministic` 另有确定性编译缓存（独立内容键、严格记录、损坏 warning miss 重编译，`--no-cache` 同时关闭）；`--generator llm|hybrid|deterministic` 已离线实现（默认仍 `llm`，真实模型收益/默认切换 `unverified`；槽位级缓存/增量槽位复用未启用）；embedding 缓存、`mkdocs.yml` 与 `vectors.sqlite` 当前未实现；`manual_edit_preserved` 已实现为 `pages.manual_edit_preserved`（非空时输出）；`doctor` 仅离线检查，不检查模型连通性或磁盘容量。真实模型下的缓存命中率/成本收益与 Windows 当前用户 ACL 实机审计仍 `unverified`。
- 规划器已按确定性信号产出全部 13 种 DocKind（ADR-012 §E；根清单仓库不额外产出独立 Architecture 页；**厚包确定性拆页** `modules/<pkg>/<seg>` 与 thin 阈值配置化按 ADR-013 落地，拆页阈值固定常量、按一级子目录而非符号簇；被排除 product 包生成系统合成“其他模块索引”页并使 `package_visibility.listed` 达到 100%；ADR-022 后 auto 页数上限收缩发布已规划子集并告警（exit 0），显式上限收缩仍需 `--allow-partial`）；文档信号页优先级低、收缩先丢子页再丢信号页；C2 系统图主图已落地（Architecture/Module/Layer/Flow/Api 锚定章节、真实 chunk 证据、模型图为补充、Architecture 缺带证据锚定图由 `contract_missing_system_diagram` 阻断）。硬壳页仍由 `contract_placeholder_ratio`（>25%）、placeholder 必填章节与结构/占位硬门禁阻断；字数/逐章/来源数/图表数不足属于完整性软质量，默认警告并发布（`--strict-quality` 才阻断），旧 `contract_placeholder_sections` warning 保留，小作用域字数按可用源数缩放；旧/新契约阻断口径见 ADR-022。ADR-023 提供 opt-in `--planning llm`：模型仅选择系统候选包单元（`unit_id`），系统校验/规范化后确定性展开并保留薄/角色/深度/信号/拆页/收缩/other-modules index 与可见性 100%；接受计划持久化 `.moonwiki/plan.json` 并按结构键+模型+prompt 版本复用（0 规划调用），失败/截断/无效/预算不足回退确定性并告警，`--dry-run`/无变化复用不调用模型；默认 deterministic 的 10/18/25 auto 档位与非 LLM 报告字节/hash 不变；真实模型编辑规划质量/成本 `unverified`。
- 唯一发布协议是 PageJson，生成/更新执行五类校验 + 渲染引用审计 + 源码引用占比质量阈值（默认 60%，包身份页聚合，文档信号页/纯文档作用域/有效引用<10 豁免）；ADR-022 后默认未达阈值仅 `quality warning` 并发布已接受可信页，`--strict-quality` 才 exit 6 不发布，`mw validate --strict` 始终同口径复跑；输出预算由页面契约/语言/结构开销派生 + 可信能力配置/ `--max-output-tokens`，未知能力不再按 2048 硬上限，截断/非法/硬校验失败按每页有界自适应恢复（升级/compact/定向修正）；`--output-format markdown` 已退役（CLI 真实入口预检 exit 2、模型 0 调用、无产物）。单个非法 Mermaid 与精确 `paragraph.evidence_ids`→`claim(fact)` 走恢复入口有界规范化（ADR-024，写可见 warning），其余解析错误、臆造 evidence id 或降级后不满足契约仍扣留。`--source-links remote` 支持显式 `--source-base`（非 Git 无 commit/缺失 base exit 2，validate 离线复跑）。`--scope changed` 为真实增量范围（generate/update 共用 state 驱动增量引擎，缺可信 state exit 2、无变化 0 调用）。
- 引用审计已知边界：`mw validate` 优先读取 state `citation_policy` 构造 resolver，旧 state 缺字段时按形状推断回退并输出 warning，混合/不可重建形状 fail closed 记为 `citation_mismatch`；审计忽略证据池内但未被 IR 引用的无行号裸路径链接；正文出现裸 evidence id 或 `#L<digit>` 形状触发 `citation_id_leaked`（保守明文扫描）；审计不单独强制页首/节末来源行存在（逐 block 可见来源+全局覆盖为准，ADR-017）；手工修改删改引用时 validate exit 6 并提示 `mw update --force` 恢复。旧协议 state（`page-json@1+citation-render@1`/`page-json@1`/`markdown-fallback@1`）不会静默沿用。审计性能已加 release 微基准（200 blocks/1000 与 2000 evidence 池约 152.9ms/246.2ms），超长页与真实模型误报率未验证。
- `.moonwiki/index/` 导出 `chunks.jsonl`+`manifest.json` 与预构建 `bm25/{manifest.json,docs.jsonl,postings.jsonl}`；`mw search` 优先预构建索引、缺失/损坏/不兼容 warning 回退内存重建，`--json` 保留摘要（`hits` 数值等）并 additive 输出 `hit_details` 详情（id/path/行号/score/heading_path/snippet/text/content_hash）与 `index_source`/`warnings`；CJK 默认单字+bigram 分词（可关闭），无词干化/外部词典。G-BULK 批量读取已落地（400 混合文件 `index rebuild` 约 0.9–1.1s，基线 79–81s；3000+ 规模与预构建搜索性能未复测）。
- 非 Git 本地目录已支持（降级确定性内容快照：跳过 `.git`/符号链接、无 commit、frontmatter `local-directory-no-commit`、state/report/index manifest 记 `commit_reason`，覆盖 generate/update/validate/search/index rebuild；不带 revision 选择器）。G-MODEL 模型并发按 ADR-019 记 BLOCKED（同步 provider/HTTP 桥不可在 async 上下文调用，未启用 `--concurrency`）；失败/取消无 usage 在 `report.usage_accounting` 中区分 committed/estimated/unknown；不做跨 update 隐式累计账本；旧扁平布局只告警不自动删除/迁移。
- VS Code 插件（v0.2）与 MCP（v0.3）尚未实现；embedding/向量混合检索推迟到 v0.2（`--embed` 拒绝）；真实模型在新协议下的页面质量、契约通过率、引用行号准确率与审计通过率、真实故障矩阵、企业代理/CA、混合生成真实收益与默认切换等仍为 `unverified`。完整清单见 [项目状态](docs/project-status.md)。

## 开发

环境要求：`moon` 0.1.20261207 或更新版本。

仓库在本地开发和 CI 中使用统一的单一门禁：

```bash
moon run scripts/gate.mbtx
```

门禁按顺序执行：

1. 版本同步（`moon.mod` 的 `version` 必须等于 `src/cli/commands.mbt` 的 `CLI_VERSION`）
2. `moon fmt --check`（**必须项目级、不带路径参数**；scoped `moon fmt <pkg>` 的行宽判定与项目级不同，会漏过收口检查）
3. `moon check --deny-warn`（警告即错误）
4. `moon test`
5. 依赖区审计（`scripts/audit_deps.mbtx --root .`）及其自测（`--self-test`）
6. L4 离线基准阈值（`moon run src/eval --mode bench`）
7. 可选的覆盖率棘轮（`--coverage-max N`，未传时 SKIP）

`gate.mbtx` 还支持 `--json` 输出单行机器摘要；工作树不干净时只打印 `[WARN]`，不会因此失败。CI 只额外做 native build 验证，不重复其他检查。

也可以单独运行各项检查：

```bash
moon fmt
moon check --deny-warn
moon test
moon test --target native
moon run scripts/audit_deps.mbtx --self-test
moon run src/eval --mode bench
moon bench
```

基准测试位于 [`benchmarks/`](benchmarks)，通过 `moon bench` 运行。

每次获授权的真实模型运行结束后，必须用 `moon run scripts/record_model_run.mbtx -- <run-dir> --label <label> [metadata flags] --append benchmarks/real_model_runs.jsonl` 追加一条结构化记录（字段 schema 见 [`benchmarks/real_model_runs.schema.json`](benchmarks/real_model_runs.schema.json)）；不得记录凭据，既有记录只追加不覆盖；schema v2（ADR-028）增加逐次/逐页 token 与耗时归因（attempts[]、pages[].token_usage、compact_min_chars）；schema v3（ADR-033 Phase 0）additive 解析 report.generation/state.generator/index export mode/model.attempt slot 等；v1/v2 记录仍可读；该 ledger 作为后续预算校准与性能优化任务的数据源。

### 文档

- [文档索引](docs/README.md)（全部长期文档与阅读顺序）
- [产品说明书](docs/product-spec.md)
- [系统架构设计](docs/system-architecture.md)
- [现行生成设计](docs/wiki-generation-design.md)
- [开发指南](docs/development-guide.md)
- [运行、部署与发布维护](docs/operations-and-release.md)
- [项目状态与路线图](docs/project-status.md)
- [决策记录（ADR）](docs/decisions.md)
- [项目申报书](docs/moonwiki-application.md)

## 路线图

| 里程碑 | 范围 | 状态 |
| --- | --- | --- |
| M0 | 关键假设：工具链、native、HTTP/TLS、原子写、canonical JSON、Mermaid spike | 已完成 |
| M1 | 确定性底座：Snapshot、清单、模块图、BM25、离线 validate/search、Session/CLI/eval | 已完成 |
| M2 | 可信生成：真实 provider、HTTP/TLS、重试、DAG、预算、页面正文与报告、单文件 | 第一批次已完成；代理/CA 的真实网络分支仍未验证 |
| M3 | 可持续更新：state.json、manifest 比较、人工保护、pending、恢复矩阵 | 主体已完成 |
| M4 | v0.1 发布候选：覆盖率/范围产物、退出码、发布构建与干净安装、真实证据 | v0.1.1–v0.1.9 已发布到 mooncakes（0.1.5 含 ADR-010 引用契约，0.1.6 含提示词页内契约与扣留诊断，0.1.7 含 ADR-012～020 P1 收敛与文档重基线，0.1.8 含 ADR-022/023/024，0.1.9 含 ADR-025/026/027/028/030/031，2026-12-21）；v0.1.9 tag 与三平台 GitHub Release 已发布（2026-12-21，run 50858414020）；当前 main 另含未发布的 ADR-032、ADR-033 Phase 0–5（离线实现，默认仍 llm）、ADR-034 文档同步与 ADR-035 预注册真实评测/不切换裁决；详见项目状态 |
| 质量优化（2026-12） | 默认 PageJson、PageIr 扩展、DocKind/模板/树布局、校验与契约门禁、`--out` 深度、ADR-010 渲染引用契约与审计、ADR-012 P0 收敛、ADR-013～020 P1 收敛（厚包拆页/thin/C2 系统图/长文档切块/结构化摘要/验收门禁/BM25/CJK/G-BULK/预算账目）、ADR-022 生成体验收敛、ADR-023 opt-in 编辑规划、ADR-024 契约对齐/规范化/语言一致性、ADR-025 清单上限/`.qoder` 过滤、ADR-026 输出预算校准/失败隔离、ADR-027 compact 与 strict 统一、ADR-028 观测/ledger v2/覆盖率比例、ADR-029 G-MODEL 并发设计裁决（未启用）、ADR-030 页面身份/报告 JSON 修复、ADR-031 本地 Git commit 传播/修订选择、ADR-032 `pages.manual_edit_preserved` 与 P1 边界、ADR-033 Phase 0–5（零模型性能 P0、PageFacts/确定性编译/混合槽位与失败隔离/确定性缓存/离线 A/B/C 与回归守卫，默认仍 llm）、ADR-034 文档状态同步与收敛、ADR-035 默认切换预注册/真实评测执行（36 样本；关键门槛失败/未验证）/不切换裁决与离线兼容矩阵（默认仍 llm） | P0/P1、ADR-022～ADR-031 已随 0.1.9 发布；ADR-032/033/034/035 已离线落地/文档同步/裁决但未发布（默认/协议不变）；L4 离线基准与阈值门禁已完成；真实模型受控阶段 2 运行已写入 ledger（见 project-status §4/§6），完整真实模型/L4 矩阵与 G-MODEL 并发仍待后续授权/实现 |
| 下一步 | 真实模型预注册非劣性/槽位 ROI 评测与默认切换决策（需独立 ADR + 用户批准）、L4 真实基准、v0.2（embedding/插件） | 见 [项目状态](docs/project-status.md) §7 |

## 许可证

Apache License 2.0，详见 [LICENSE](LICENSE)。

本项目为社区独立项目，非 MoonBit 官方产品。文中提及的 DeepWiki、deepwiki-open、CodeWiki 等名称及相关商标归各自权利人所有，仅用于事实性说明与比较，不表示任何隶属、合作或背书关系；本项目未复制或移植上述项目的代码与素材。

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交改动前请运行 `moon run scripts/gate.mbtx`，并确保工作区干净。开发红线见 [AGENTS.md](AGENTS.md) 与 `moonwiki-dev` 项目技能（`.trae/skills/moonwiki-dev/SKILL.md`）。
