# MoonWiki 运行、部署与发布维护

面向使用者与维护者：如何安装、配置、运行、检查产物、发布新版本以及从故障中恢复。产品目标与完整 CLI 规格见 [product-spec.md](product-spec.md) §6；内部实现见 [wiki-generation-design.md](wiki-generation-design.md)。当前源码/发布版本为 `moon.mod` 的 `0.1.9`（ADR-025/026/027/028/030/031，2026-12-21 已发布到 mooncakes，registry checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`；v0.1.9 annotated tag 已推送，GitHub Release v0.1.9 已发布（2026-12-21；三平台归档 + SHA256SUMS，release.yml run 50858414020）），`mw version` 输出 `moonwiki 0.1.9`。当前 main 源码还包含 0.1.9 之后未发布的 ADR-032、ADR-033 Phase 0–5 离线实现（默认仍 `llm`）、ADR-034 文档基线同步与 ADR-035 默认切换预注册/真实评测执行（36 样本，关键门槛失败/未验证）/不切换裁决（离线兼容矩阵通过，默认仍 `llm`）。

## 1. 安装与运行环境

- 运行要求：支持的操作系统为 Windows x86_64、Linux x86_64、macOS arm64（macOS x86_64 因官方 MoonBit 工具链不支持 `Darwin x86_64` 暂不提供产物）；系统需安装 `git` 并可在 `PATH` 调用；工具链版本 `moon 0.1.20261207` 或更新。
- 预编译二进制：从 GitHub Releases 下载对应归档（Windows 为 `.zip`，其余为 `.tar.gz`），用 `SHA256SUMS` 校验后解压，把 `mw` / `mw.exe` 放入 `PATH`。归档只包含一个可执行文件。已发布附件以 Releases 页面为准；`v0.1.9` 的 Windows x86_64 / macOS arm64 / Linux x86_64 三平台归档与 SHA256SUMS 已由 release workflow 发布（2026-12-21，run 50858414020）；`v0.1.8` 归档见 run 50751211330。
- Mooncakes 安装：`moon install hnlyxiaobing/moonwiki/src/mw`（`src/mw` 是薄入口包，安装产物名为 `mw`）；本地开发可用 `moon install ./src/mw --bin <dir>`。mooncakes 当前已发布版本为 `0.1.9`（2026-12-21，含 ADR-025/026/027/028/030/031，registry checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`；上一版本 `0.1.8`，2026-12-21，checksum `32a0782777706d3f609956cc274c1cd2e09590744928e688037aefa8517f025e`；`0.1.7`，2026-12-21，checksum `7d7b2d39f5a8a6c8016b48b81a2c02448881110cfea9988ce54eed65897bb17d`；`0.1.6`，2026-12-16，checksum `1bc215d0a20fe50d0ab8bd9e33c51c0b3392851d6e346dd4177d4b90c45bff92`）。
- 作为库依赖：`moon add hnlyxiaobing/moonwiki`。
- 离线特性：构建、生成与验证默认不访问网络，只有远程 source、模型 provider 和显式发布动作会联网；`--embed` 在 v0.1 确定性拒绝（exit 2），不产生虚假的 embedding hybrid 声明。真实 `generate`/`update`/`update --scope changed` 默认启用用户级模型响应缓存（`<user cache dir>/moonwiki/model-cache`，owner-only、完整身份键、损坏/不兼容 miss+warning、命中不重复计费）；`hybrid`/`deterministic` 另启用确定性编译缓存（同目录 `moonwiki/deterministic-cache`，独立内容键、严格 JSON 记录+校验和、单条上限 16 MiB、损坏 warning miss 重编译）；`--no-cache` 同时关闭两套缓存；dry-run 不挂载缓存。`--generator llm|hybrid|deterministic` 默认 `llm`（`--generator deterministic` 零模型零网络并放宽 CLI 模型/provider 预检，`--generator llm` 为回滚开关）。embedding 缓存仍未实现（v0.2）；git bare 缓存同样位于用户 OS 缓存目录。

快速开始（用户级配置 + 裸命令生成 + 常用命令）见仓库根 [README.md](../README.md)。

## 2. 配置与信任域

| 来源 | 可以设置什么 | 说明 |
|---|---|---|
| CLI flags | 全部参数 | 优先级最高；仓库内配置不能放宽安全默认值（如仓库上限、关闭校验） |
| 用户级可信配置 `~/.moonwiki/config.toml`（Windows：`%USERPROFILE%\.moonwiki\config.toml`） | 仅 `model.provider` / `model.model` / `model.base_url` / `model.token_env` / `model.max_output_tokens` | 由 `mw config [list|get|set] --user` 读写；只保存 token 的**环境变量名**，拒绝 `sk-` 前缀或含空格的值，绝不保存凭据值；`model.max_output_tokens` 声明 provider 真实输出上限（256..16384） |
| 仓库内 `.moonwiki.toml` | 安全白名单键（见下） | 被当作**不可信输入**；`provider` / `model` / `base_url` / `api_key_env` / proxy / CA / pricing 等键不会生效；`mw config set` 写入被拒绝（exit 2），手工写入在加载时被忽略并告警，`mw doctor` 报告被忽略键 |
| 环境变量 | `model.token_env` 指定的模型凭据变量；`--source-token-env` / `--token-env` 指定的凭据 | 凭据只在内存中使用，不进入 URL、argv、日志、缓存键或报告 |

仓库配置允许的键（`config_key_order`；CLI 显式值优先，仓库配置只能在其未指定时生效或收窄安全范围）：

- `project.language`、`project.output`、`project.max_pages`
- `repository.include`、`repository.exclude`、`repository.max_files`、`repository.max_size_mib`
- `monorepo.scope`、`monorepo.allow_partial`、`monorepo.max_deep_packages`
- `quality.require_citations`、`quality.require_mermaid_check`、`quality.coverage_warn_below`、`quality.min_source_citation_ratio`（只能提高到 ≥0.60）
- `filters.exclude_tests`、`filters.exclude_fixtures`、`filters.exclude_archives`（默认 false，只能追加排除）
- `planner.thin_max_files`（0..8，默认 1）、`planner.thin_max_bytes`（4096..65536，默认 4096；只能收窄页面深度生成）

安全限制：`repository.max_files` / `max_size_mib` 只能收窄默认上限；`monorepo.scope=all` 与 `quality.*=false` 来自仓库配置时会被忽略并告警（分别需 CLI `--scope all --allow-large-repo`、不能由仓库关闭质量校验）；`quality.min_source_citation_ratio` 低于默认 0.60 的取值被忽略并告警。

- **凭据语义**：`--source-token-env <ENV>` 只用于远程 git；`--token-env <ENV>` 只用于模型 provider。只有命令行**显式**给出的 `--token-env` 才会在省略 `--source-token-env` 时回退为 git 凭据（兼容旧用法）；用户级配置或平台推断出的变量名不会回退，避免把模型 key 发给代码托管平台。
- **代理与自定义 CA**：通过 `generate` / `update` 的显式参数 `--proxy <url>`、`--no-proxy`、`--ca-bundle <path>` 传入（当前用户级配置不保存网络键）；凭据值不要写进代理 URL 或仓库配置。
- **定价表**：`.moonwiki/pricing.toml`（`mw config pricing init/set/list`）用于 `--max-cost` 与估算费用；未配置时 `estimated_cost_micros=0`，报告只记录真实的 token 用量，不换算金额；传入 `--max-cost` 但缺少对应模型价格行时以 exit 2 拒绝并提示先配置价格表。
- 诊断：`mw doctor` 检查当前目录是否 Git 仓库、项目配置是否有效及被忽略的信任域键、价格表状态、凭据环境变量是否存在（只检查 `OPENAI_API_KEY` / `ANTHROPIC_API_KEY` / `GEMINI_API_KEY` / `AZURE_OPENAI_API_KEY` / `GITHUB_TOKEN` / `MOONWIKI_TOKEN` 是否存在，不读取值）、`.moonwiki` 是否可写与平台；不检查磁盘容量/模型连通性（离线命令）。存在 blocking 问题时 exit 2。

## 3. 命令与退出码

| 命令 | 作用 |
|---|---|
| `mw init` | 写 `.moonwiki.toml`、`.moonwiki/pricing.toml`、`.moonwiki/.gitignore`（已存在则跳过并提示）；不修改仓库根 `.gitignore` |
| `mw generate <source>` | 生成 Wiki；`--dry-run` 只输出页面计划与成本估算，不调用模型（`--planning llm` 也跳过模型调用，仅可复用现存 `.moonwiki/plan.json` 做只读预览）、不写工作树 |
| `mw update <source>` | 基于 `.moonwiki/state.json` 的增量更新；输出固定为当前目录 `wiki/`；无变化时 0 次模型调用；人工修改默认保留（`needs_review`/`pending_regeneration`），`--force` 才覆盖 |
| `mw validate [source]` | 校验链接、Mermaid、frontmatter（存在时）；有 snapshot/evidence/IR 侧车时校验引用并对内容页复跑渲染引用审计（默认与 `--strict` 均执行），resolver 优先读 state `citation_policy`（旧 state 回退形状推断并 warning）；`--strict` 额外检查严格 frontmatter、页面契约与源码引用占比门禁（失败 exit 6）；`--out` 默认 `wiki` |
| `mw search <query> [source]` | 本地 BM25 检索：优先加载 `.moonwiki/index/bm25/` 预构建索引（缺失/损坏/不兼容时 warning 回退内存重建）；`--limit` 默认 10；`--index <dir>` 默认 `.moonwiki/index`；`--json` 保留摘要（`hits` 数值等）并 additive 输出 `hit_details` 详情（id/path/行号/score/heading_path/snippet/text/content_hash）、`index_source`、`warnings` |
| `mw index rebuild [source]` | 重建索引（默认 `.moonwiki/index/`，`--index <dir>` 可改目录），同时写入 `chunks.jsonl`、`manifest.json` 与 `bm25/{manifest.json,docs.jsonl,postings.jsonl}`；`--embed` 在 v0.1 被拒绝（exit 2） |
| `mw config list/get/set` | 管理仓库配置；`--user` 读写用户级可信配置；`mw config pricing init/set/list` 管理价格表（`--pricing-path` 可改路径） |
| `mw doctor` | 离线环境检查（见 §2 诊断） |
| `mw version` | 版本信息 |

`[source]` 在 `validate` / `search` / `index rebuild` 中默认 `.`；本地路径既支持 Git 仓库（解析 HEAD 作为 commit，frontmatter/state/report/index manifest 记录该 commit，ADR-031），也支持非 Git 本地目录（降级为确定性内容快照：`snapshot_id` 由清单内容摘要得出、无 commit、frontmatter 写 `local-directory-no-commit`，不伪造 commit）；上述命令也支持 `--subdir`、`--json`、`--verbose`（`validate` 另有 `--lang`、`--out`、`--strict`、`--min-source-citation-ratio`；`search` 另有 `--limit`、`--index`；`index rebuild` 另有 `--index`、`--embed`）。

`generate` 常用参数：`--out <dir>`（默认 `wiki`）、`--lang zh|en`（进入提示词 style constraint 与必需章节标题；校验仍接受中英文 canonical 章节标题）、`--output-format json`（默认且唯一发布协议；`markdown` 已退役，传入在真实入口预检 exit 2）、`--source-links relative|none|remote`（默认 `relative`；`remote` 需 `--source-base <absolute http/https URL>` 与已解析 commit，否则在调用模型前 exit 2）、`--source-base <url>`、`--dry-run`（只读预览，含收缩也 exit 0）、`--allow-partial`、`--strict-quality`（完整性/源码占比门禁阻断；默认仅告警并发布可信页）、`--planning <deterministic|llm>`（ADR-023 编辑规划，opt-in；llm 每次运行最多 1 次有界规划调用与确定性展开/回退，规划用量计入预算/报告，dry-run/复用不调用）、`--generator <llm|hybrid|deterministic>`（ADR-033 Phase 0–5 离线实现，默认 `llm`；`deterministic` 零模型/零网络并放宽模型/provider 预检；`hybrid` 每页一次多槽位调用、失败回退确定性底座并预注册自动降级，槽位/确定性底座使用确定性编译缓存；`--generator llm` 为 kill switch）、`--replan`（忽略 `.moonwiki/plan.json` 强制重规划）、`--max-pages <n|auto>`（deterministic auto 10/18/25；llm auto 以 30 硬上限约束模型选择）、`--max-tokens`、`--max-cost`、`--max-output-tokens <n>`（覆盖契约驱动输出预算；自动值受 `model.max_output_tokens`/已声明能力约束，未知能力不再按 2048 硬上限）、`--min-source-citation-ratio <0..1>`（默认 0.6，0 禁用；仓库配置只能提高到 ≥0.6；默认告警、strict 阻断）、`--thin-max-files <0..8>`、`--thin-max-bytes <4096..65536>`、`--scope auto|all|changed|packages:<glob>`（`changed` 要求已有可信 state 并走真实增量引擎，输出固定为 `wiki`、不接受 `--single-file`）、`--package` / `--exclude-package`（排除优先）、`--include` / `--exclude`、`--allow-large-repo`、`--subdir` / `--branch` / `--tag` / `--commit`（`--branch/--tag/--commit` 仅对 remote URL 生效；本地路径始终使用工作区当前 HEAD，ADR-031）、`--model` / `--provider` / `--base-url`、`--token-env` / `--source-token-env`、`--proxy` / `--no-proxy` / `--ca-bundle`、`--timeout-ms`、`--api-version` / `--deployment`（Azure）、`--force`、`--no-cache`、`--single-file`、`--index <dir>`、`--json` / `--no-progress` / `--verbose`。

页面生成警告语义（ADR-024）：`malformed-json diagnostic <code>` 只包含固定类别与白名单 schema 字段名（例如 `unknown-field:evidence_ids`），不回显模型文本；`schema-normalized: paragraph evidence_ids -> claim (N)` 表示恢复入口把精确 `paragraph` + 非空合法 `evidence_ids` 规范化为事实 claim 并已通过严格重解析与证据白名单，不代表放宽严格解析。

`update` 常用参数：`--lang`、`--output-format`（仅 `json`；`markdown` 同 generate 被拒）、`--dry-run`、`--allow-partial`、`--strict-quality`、`--generator <llm|hybrid|deterministic>`（ADR-033，同 generate，默认 `llm`）、`--planning <deterministic|llm>`、`--replan`（ADR-023；无变化更新在结构键/模型/prompt 匹配时只读复用 `.moonwiki/plan.json`，0 模型调用）、`--max-tokens`、`--max-cost`、`--max-output-tokens`、`--min-source-citation-ratio`、`--thin-max-files`、`--thin-max-bytes`、`--scope`（含 `changed` 真实增量，缺可信 state 时 exit 2）、`--package` / `--exclude-package`、`--allow-large-repo`、`--subdir` / `--branch` / `--tag` / `--commit`（同上，仅 remote URL 生效）、模型/网络/凭据参数（同上）、`--source-links relative|remote|none` + `--source-base <url>`、`--force`、`--no-cache`、`--json` / `--no-progress` / `--verbose`。`update` **不支持** `--out`（固定 `wiki`）、`--max-pages`、`--single-file`、`--include` / `--exclude`；`project.max_pages` 与仓库配置的 include/exclude/过滤开关仍会生效。

旧协议 state 升级：`generate` / `update` / `--scope changed` 检测到 `state.prompt_version` 与当前 `page-json@1+citation-render@1+structure@2` 不同（旧值含 `page-json@1+citation-render@1`、`page-json@1`、`markdown-fallback@1`）时，无人工修改则告警并全量重生成；存在人工修改且未传 `--force` 时 exit 2（模型 0 调用、人工内容与旧 state 保留），传 `--force` 后覆盖并按新协议重写 state。

| 退出码 | 含义 |
|---|---|
| 0 | 成功 |
| 2 | 参数或配置错误（含 `--scope all` 缺 `--allow-large-repo`、`--scope changed` 缺可信旧 state、绝对/外部 `--out` 与 `relative` 链接冲突、`--embed`、`--output-format markdown`（已退役）、旧协议 state 有人工修改且未传 `--force`、`--source-links remote` 缺 `--source-base`/无 commit、非法阈值/thin 参数、`--max-cost` 缺价格表、doctor 发现 blocking 问题等） |
| 3 | 仓库访问失败（网络、权限、Token；含大部分 inventory 错误） |
| 4 | 仓库限制（文件数/总字节/单文件大小），或显式范围/页数约束导致 Monorepo 规划收缩且未传 `--allow-partial`（auto 页数上限收缩与 `--dry-run` 预览不返回 4） |
| 5 | 超出成本/token 上限，保留部分输出 |
| 6 | 严格校验失败（引用/渲染引用审计 `citation_*`/链接/Mermaid/frontmatter/硬页面契约，或 `--strict-quality` 的完整性/源码占比门禁、`validate --strict` 失败）；默认完整性/源码占比问题仅 `quality warning` 并发布（exit 0）；stderr 输出 `error: citation: <page>: <code> at <location>: <detail>`、`error: contract:` 等 |
| 7 | 模型调用失败（含全部页面失败/全部被扣留）；非 Git 本地目录不再 exit 7（降级本地快照） |
| 8 | 内部错误（含发布事务锁被占用、取消、状态损坏等） |

## 4. 产物与状态布局

默认 `--out wiki`（相对当前工作目录）。树形页面布局与规则见 [wiki-generation-design.md](wiki-generation-design.md) §2.2：

```text
wiki/
  SUMMARY.md                    # 嵌套导航
  overview/overview.md          # 根页面
  modules/<pkg>/<leaf>.md       # 模块页（architecture/... 同理；厚包拆分子页在 modules/<pkg>/<seg>/ 下）
  index/other-modules/...       # 存在被排除包时的系统合成“其他模块索引”页
  architecture/.../...          # 相关目录会自动生成目录索引页
  coverage.md
  coverage.json
  report.json
  wiki.md                       # 仅 --single-file
.moonwiki/
  state.json                    # schema v1：页面 provenance、生成指纹、citation_policy、commit_reason、prompt_version = page-json@1+citation-render@1+structure@2、complete 等（非 llm 可选 generator/slot_schema_version）
  plan.json                     # ADR-023 可选：--planning llm 的持久编辑计划（结构键/模型/prompt 版本/规范化决策；结构匹配时复用，不替代 state.json）
  scope.json                    # 范围、评分代理、selected/deep/thin/excluded 包与原因
  ir/<...>.json                 # 模板化后的 PageIr 侧车（validate 使用）
  index/chunks.jsonl
  index/manifest.json           # 含 bm25_index/skipped_files/skipped_reasons/commit_reason
  index/bm25/manifest.json      # 预构建 BM25 私有格式清单（版本/完整性/token policy）
  index/bm25/docs.jsonl
  index/bm25/postings.jsonl
  txn/                          # 发布事务 journal/staging/backup/lock（运行期）
```

- **提交建议**：`wiki/` 与 `.moonwiki/state.json` 建议提交；使用 `--planning llm` 时建议一并提交 `.moonwiki/plan.json`（结构未变时避免重复规划调用；损坏文件会告警并重规划，不影响 state 权威）；`mw validate` 的引用审计与页面契约依赖 `.moonwiki/ir/` 侧车，若要在其他机器/CI 上复跑完整校验（含 `--strict`），建议一并提交 `.moonwiki/ir/`；`.moonwiki/cache/` 与 `.moonwiki/index/` 均不是模型响应缓存或确定性编译缓存（模型响应缓存位于用户 OS 缓存目录 `moonwiki/model-cache`；hybrid/deterministic 使用的确定性事实/编译缓存位于同目录 `moonwiki/deterministic-cache`，条目为 owner-only 的严格 JSON 记录、上限 16 MiB，损坏/不兼容仅告警并重新编译；两者均可随时删除，`--no-cache` 同时禁用）；`.moonwiki/index/` 可选提交（便于 CI/其他机器复用）；`pricing.toml` 与临时文件不提交。
- **`--out` 规则**：相对路径支持嵌套（如 `--out wiki/v2`），相对引用前缀按实际目录深度计算；绝对路径/盘符/仓库外路径仅允许配合 `--source-links none`（`remote` 需绝对 HTTP(S) `--source-base`），默认 `relative` 会在调用模型前以 exit 2 拒绝；使用绝对 `--out` 时 `.moonwiki/` 等状态产物落在该绝对父目录下。`UNC`、`C:relative`、`..` 与保留设备名被拒绝。
- **旧协议 state**：`state.json` 的 `prompt_version` 若不同于当前 `page-json@1+citation-render@1+structure@2`（包括上一版 `page-json@1+citation-render@1`、`page-json@1`、`markdown-fallback@1`），下一次 `generate` / `update` 不会静默沿用：无人工修改时自动全量重生成并告警；存在人工修改页时须显式 `--force`，否则 exit 2（模型 0 调用、人工内容与旧 state 保留）。新 state 只写当前 token。
- **旧扁平布局**：旧版顶层 `wiki/*.md` 产物不会被自动删除或迁移；检测到后输出可见 warning（不静默混存），report/coverage 记录 `legacy_layout_detected`，建议备份后人工清理或使用新的 `--out` 目录。
- **`--scope changed`**：`generate`/`update` 走同一 state 驱动增量引擎；无变化 0 次模型调用；缺少可信 state 或依赖无法映射时在模型调用前 exit 2（错误提示先执行常规 `mw generate` 或 `--force`）；`--out` 必须为默认 `wiki` 且不接受 `--single-file`。

## 5. 反馈通道与可观测性

`generate` / `update` 在人类模式下有三条互不混用的通道（契约见 [system-architecture.md](system-architecture.md) §5.5）：

- **状态行（stderr）**：启动行（含 `source`、`out`、`model`、`run_id`，不含凭据）、阶段里程碑（`[source]`/`[snapshot]`/`[graph]`/`[plan]`/`[context]`/`[generate]`/`[publish]`/`[index]`）、页面进度 `page k/N: <id>`、重试/失败行、索引导出计数（每 50 文件一条）。每行带 `elapsed`；有完成页样本后给出 `remaining ~…`，无样本显示 `remaining: estimating`。`--no-progress` 关闭状态行；`--json` 隐含关闭。
- **机器事件（`--json` 的 stdout NDJSON）**：每个事件带注入的 `ts` 与同一 run 内单调 `seq`；阶段/指标/页面/重试/索引事件齐备，词汇见架构 §5.5；`run_finished.warnings` 与 stderr 使用同一过滤后列表。
- **完成摘要（stdout）**：`generate` 输出 `run_id:`、`pages: k accepted, m failed`、`chunks_built:`、`partial:`、`tokens:`（有消耗时）、`elapsed:`（仅终端，不写产物）、`output:` 与一行 `next:` 提示；`update` 输出 `run_id:`、`no_change:`、`regenerated:`、`preserved:`、`needs_review:`、`orphans:`、`chunks_built:`、`partial:`（以及 `tokens:`/`elapsed:`/`output:`/`next:`）。告警统一在 stderr **恰好打印一次**。

告警规则：每条可操作告警在 stderr **恰好打印一次**（`cli/warnings.mbt` 单点渲染）；敏感信息扫描结果只以聚合计数记录在 `report.json` 的 `sensitive_scan`（策略 `redact_except_private_key_skip`、total、by_kind、按文件聚合 severity、files），逐条命中明细不进入终端/事件/告警，`--verbose` 至多输出一行计数。`report.json` 还提供 `warning_groups`（类别×计数×样例）与确定性 `validation` 计数（含 `contract` 与 `not_run`）。

## 6. 发布流程（维护者）

**版本单一来源**：`moon.mod` 的 `version` 与 `src/cli/commands.mbt` 的 `CLI_VERSION` 必须一致，`gate.mbtx` 的 version-sync 步骤会强制检查（v0.1.2 曾因不一致踩坑）。当前两者均为 `0.1.9`（2026-12-21 已发布到 mooncakes，registry checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`）。

**当前发布状态（2026-12-21）**：`0.1.9`（ADR-025 清单上限语义与 `.qoder` 过滤 / ADR-026 输出预算校准与失败隔离 / ADR-027 compact 契约统一 / ADR-028 观测与报告契约 / ADR-030 页面身份与覆盖率 JSON 修复 / ADR-031 本地 Git commit 传播）已发布到 mooncakes（`moon publish` 返回 `Server status: 200 OK`；registry index 已收录 version `0.1.9`、checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`；`moon install hnlyxiaobing/moonwiki/src/mw@0.1.9` 安装成功，`mw.exe version` 输出 `moonwiki 0.1.9`）；本地 `moon run scripts/release.mbtx -- all` 构建并验证 `mw-0.1.9-windows-x86_64.zip`（检查通过，dry-run exit 0 plan_total=2）；v0.1.9 annotated tag 已推送，GitHub Release v0.1.9 由 `release.yml`（run 50858414020）构建并发布三平台归档 + SHA256SUMS。`0.1.8`（ADR-022/023/024，2026-12-21，checksum `32a0782777706d3f609956cc274c1cd2e09590744928e688037aefa8517f025e`）为上一版本；`0.1.7` 与 `0.1.6` 为更早历史版本。

发布脚本 `scripts/release.mbtx`（无网络、无模型调用、无凭据）：

| 子命令 | 作用 |
|---|---|
| `build [--os OS] [--arch ARCH] [--dist DIR]` | 构建 native release 二进制，暂存为 `mw/mw.exe`，生成归档与 `SHA256SUMS` |
| `verify --archive <path> [--sha256sums <path>] [--keep-temp] [--os OS]` | 校验摘要 → 解压到临时目录 → `mw version` → 本地 git fixture 上离线 `generate --dry-run --json` → 校验未写 fixture |
| `checksums --dist DIR [--expect N]` | 重新生成并复算合并 `SHA256SUMS`；`--expect` 断言归档数量 |
| `all [--dist DIR] [--os OS] [--arch ARCH]` | `build` + `verify` |
| `version` / `self-test` | 打印 `moon.mod` 版本 / 纯函数自检 |

发布步骤：

1. 确保门禁全绿，工作树干净；更新 `moon.mod` 与 `CLI_VERSION`（同步任何版本相关文档）。
2. 本地验证（当前平台）：`moon run scripts/release.mbtx -- all`；产物位于 `_build/release/dist/`（`mw-<version>-<os>-<arch>.zip` 或 `.tar.gz` + `SHA256SUMS`）。可另行复验：`moon run scripts/release.mbtx -- verify --archive _build/release/dist/<archive> --sha256sums _build/release/dist/SHA256SUMS` 与 `moon run scripts/release.mbtx -- checksums --dist _build/release/dist --expect 1`。
3. 推送 tag `v<version>`（必须与 `moon.mod` 一致）或手动触发 `.github/workflows/release.yml`。CI 在三平台 runner（`linux-x86_64` / `windows-x86_64` / `macos-arm64`）执行 build+verify，再由 assemble job 合并 `SHA256SUMS --expect 3` 并上传 `mw-release` artifact（保留 7 天）。
4. **tag 推送会自动发布 GitHub Release**：`.github/workflows/release.yml` 的 `publish` job 下载 `mw-release`、复算 `SHA256SUMS`，然后用内置 `GITHUB_TOKEN`（job 级 `contents: write`）执行 `gh release create`；若 Release 已存在则用 `gh release upload --clobber` 更新附件并刷新 notes。上传内容为三个平台归档 + `SHA256SUMS`。手动触发 `workflow_dispatch` 只构建并上传 `mw-release` artifact，不会创建或修改 Release。需要人工补齐时仍可下载 artifact 后执行 `gh release upload <tag> mw-<version>-*.zip mw-<version>-*.tar.gz SHA256SUMS --clobber`（无 Release 时用 `gh release create <tag> --verify-tag --title ...`）。
5. mooncakes：在干净工作树执行 `moon publish --dry-run` 校验，再 `moon publish`；确认 registry 版本与校验和。`0.1.9` 已发布到 mooncakes（2026-12-21，registry index 已收录；checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`；`moon install hnlyxiaobing/moonwiki/src/mw@0.1.9` 安装成功，`mw version` 输出 `moonwiki 0.1.9`）；`0.1.8` 与 `0.1.7` 为上一版本历史；v0.1.9 tag 与 GitHub Release 已执行（2026-12-21，release.yml run 50858414020；三平台归档 + SHA256SUMS 已上传）；本地归档校验：`mw-0.1.9-windows-x86_64.zip` 由 `release.mbtx -- all` 构建/解包/版本/dry-run 验证通过。

发布约束与已知限制：

- 归档名内置版本；`mw version` 必须精确输出 `moonwiki <version>`；用户可用 `SHA256SUMS` 独立复核（Windows `Get-FileHash`/`certutil`，POSIX `sha256sum -c`）。
- POSIX 暂存/解压后必须 `chmod +x`；Windows runner 已装 MoonBit 时安装脚本跳过替换 `~/.moon/bin`。
- macOS Intel（x86_64）不提供产物（官方工具链不支持）；恢复需等上游支持。
- 不做代码签名/notarization、包管理器分发（Scoop/Homebrew 等）；不声明 bit-for-bit 可复现构建（归档含 mtime）；二进制兼容性只在 Windows 10.0.26300 与 CI 的 Linux/macOS runner 上验证过（macOS arm64 仅 CI 实跑）。
- 发布 workflow 不需要仓库 secret：构建只访问官方工具链下载与 GitHub artifact 服务，GitHub Release 由内置 `GITHUB_TOKEN` 创建（仅 `publish` job 声明 `contents: write`）。

## 7. 维护、恢复与排障

**日常维护**

- 代码变更后运行 `mw update <source>` 或 `mw generate <source> --scope changed`：系统按 manifest/fingerprint/state 判断受影响页面；无变化时 0 次模型调用、`preserved` 页面保持原样；厚包拆分下改一个子目录只重生成对应子页，共享文件变化重生成父页与子页。`update` 对人工修改页默认保留并写入 `pending_regeneration`/`needs_review` 与报告 warnings；`mw validate` 会以 exit 6 诊断并附带 `hint: run mw update --force to regenerate preserved manual pages`；确需覆盖用 `update --force` 或 `generate --force`。若 state 来自旧协议 token（含 `page-json@1+citation-render@1` / `page-json@1` / `markdown-fallback@1`），无人工修改时自动全量重生成；有人工修改页时必须 `--force` 才会升级（见 §4）。
- 状态/产物异常：`mw validate --strict` 逐页检查（含渲染引用审计与契约）；`mw doctor` 检查环境；`mw index rebuild` 重建索引不调用模型。
- 发布事务：先写 staging/journal，校验后提交产物，最后写 state terminal marker；中断后的下一次运行会按 journal 前滚/恢复（见 [system-architecture.md](system-architecture.md) §7.2）。

**典型故障**

| 现象 | 处理 |
|---|---|
| exit 2：配置/参数错误 | 查看 stderr 的可操作提示；仓库内 `.moonwiki.toml` 写了禁止键时改用 `mw config set --user` 或 CLI flag；绝对/外部 `--out` 需改用 `--source-links none` 或仓库内相对 `--out`；`--source-links remote` 需同时提供 `--source-base` 且有 commit；`--scope changed` 缺旧 state 时先运行一次常规 `mw generate`；`--output-format markdown` 已退役，改用默认 `json`；旧协议 state 有人工修改时按提示加 `--force`（会覆盖人工修改） |
| exit 3：无法访问仓库 | 检查 URL、网络、权限；私有仓库用 `--source-token-env` 指向含 token 的环境变量（只保存变量名） |
| exit 4：仓库限制或规划收缩 | 收敛范围（`--include/--exclude/--package/--exclude-package`，其中 `--include/--exclude` 仅 `generate` CLI）、提高 `--max-pages`（仅 `generate`，最多 30）、或确认接受部分生成后传 `--allow-partial`（`--scope all` 需 `--allow-large-repo`） |
| exit 5：预算耗尽 | 提高 `--max-tokens` / `--max-cost`，或缩小范围；报告 `cost_capped`/`partial` 会标出 |
| exit 6：校验失败 | 看 `mw validate` / `--strict` 的 `error: citation:`（`citation_missing` / `citation_line_missing` / `citation_mismatch` / `citation_id_leaked` / `citation_source_ratio_low`）、`error: contract:`（含 `contract_missing_system_diagram`）、frontmatter、引用或 Mermaid 信息；审计核对实际渲染页面，手工改坏引用也会触发，按 hint 可用 `mw update --force` 恢复；`--output-format markdown` 已退役（exit 2） |
| exit 7：模型失败或全部页面被扣留 | 检查模型端点/凭据/代理；`--verbose` 查看 `truncated-output`、`malformed-json`、`mermaid_invalid`、契约或引用/审计失败原因；`report.json` 的 `validation.items` 保留失败 finding；非 Git 本地目录已降级为本地快照（无 commit 原因 `local-directory-no-commit`），不再 exit 7 |
| exit 8：锁冲突/状态损坏 | 确认没有另一个 `mw` 正在写同一工作区（错误会提示 `publish transaction lock error`）；释放后重试；state schema 不可信时会停止而非静默覆盖；恢复流程见架构 §7 |
| 模型返回 401/403 | 确认模型凭据环境变量在当前终端可见；用户级配置只保存变量名，不保存值；不要把模型 key 配成 git 凭据 |
| 产物为空/页面被扣留 | 页可能因引用、渲染引用审计（`citation_*`）、契约、Mermaid 或 frontmatter 校验失败被扣留；查 `report.json` 的 `validation.items` / `page_outcomes`。`--output-format markdown` 已退役（exit 2），没有跳过引用校验的发布分支 |
| 提示 `workspace state protocol ... is retired` | 无人工修改会自动全量重生成（告警）；若列出人工修改页并 exit 2，确认可覆盖后加 `--force`；升级语义见 §4 |

更多未验证项与当前已知边界见 [project-status.md](project-status.md)。
