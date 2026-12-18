# MoonWiki 项目状态（截至 2026-12-17）

本文是“现在做到哪、验证过什么、还差什么”的唯一清单，取代此前的 M2/M3/M4 交付记录与质量优化报告状态表。规范目标见 [product-spec.md](product-spec.md)，架构约束见 [system-architecture.md](system-architecture.md)，现行实现设计见 [wiki-generation-design.md](wiki-generation-design.md)。

## 1. 快照

- 版本：`moon.mod` / `CLI_VERSION` = **0.1.6**；`0.1.6` 为生成提示词页内契约声明与扣留诊断修复（详见 §4 新增条目），已于 2026-12-16 发布到 mooncakes（`moon publish` 返回 `Server status: 200 OK`；registry 200 OK：version `0.1.6`、PUBLIC、checksum `1bc215d0a20fe50d0ab8bd9e33c51c0b3392851d6e346dd4177d4b90c45bff92`；`moon install hnlyxiaobing/moonwiki/src/mw@0.1.6` 验证 `mw version` = `moonwiki 0.1.6`）；上一已发布版本为 `0.1.5`（ADR-010 引用契约，checksum `c094c534136176ee7b240376744fa0179d6258aabede3336739966e9d0479f7a`；0.1.4 提交 `8913687`）。尚未打 tag、未上传 GitHub Release 附件；2026-12-16 已通过 `workflow_dispatch` 跑通三平台 release 构建/自检 dry run（run `49795075522`：`build-linux-x86_64` / `build-macos-arm64` / `build-windows-x86_64` / `checksums` 成功，`publish` 按设计跳过），tag 推送后由 `publish` job 自动创建/更新 Release。
- 门禁（隔离 TEMP）：`moon fmt --check` PASS、`moon check --deny-warn` PASS（仅既有 main-package 测试结构提示）、`moon test` **1813 passed / 0 failed**、`moon run scripts/gate.mbtx` **PASS**（含技能副本同步、依赖审计自测与 L4 离线基准阈值步骤；覆盖率棘轮未传 `--coverage-max`，SKIP）、`moon run scripts/audit_deps.mbtx` **24 packages / 0 violations**。
- 本地发布候选归档（历史记录：0.1.5 的 Windows x86_64 归档）：`moon run scripts/release.mbtx -- all` PASS；归档 `mw-0.1.5-windows-x86_64.zip`（1,126,923 字节），`SHA256SUMS` 为 `c4ad45bf81d7e0c89ca6b231ae9ff0617f88c0d6929a406dcd5572d5edc7b14f  mw-0.1.5-windows-x86_64.zip`（WP5 首次本地构建；整合后主工作区复跑 `release.mbtx -- all` 再次 PASS，`SHA256SUMS` 为 `ebc2e41268c059092ee10232a21b073f3e13898e54939a799c915bef8f8e84a6  mw-0.1.5-windows-x86_64.zip`；zip 条目含构建时间戳，归档大小与摘要均可能随重建略有变化（已观测 1,126,923/1,126,924 字节），发布/核对以实际产物与 `SHA256SUMS` 为准）；自检解压后 `mw version` 输出 `moonwiki 0.1.5`、fixture 离线 `generate --dry-run --json` 通过（`plan_total=2`）且未写 fixture。0.1.6 的本地归档与 GitHub Release 附件尚未生成（发布以 mooncakes 为准，二进制归档待推 tag）。
- 离线 dry-run（本仓库，`--dry-run --no-progress --max-pages 30 --json`，文档写入后重跑）：exit 0，`eligible_files=636`、`pages_total=25`、`plan_total=25`、`plan_included=25`、`warnings=[]`。
- 默认 auto 页数上限（18 页）仍会报 `package visibility` 覆盖不足警告；未传 `--allow-partial` 时 `plan_included < plan_total` 返回 exit 4，这是既有规格行为。
- ADR-010 引用契约迭代（2026-12-16）已落地：唯一 PageJson + 渲染后引用审计 + Markdown 退役 + 旧协议 state 升级/`--force` 门；WP1–WP4、WP2b/WP3b/WP3c 测试迁移与 WP5 文档/版本/发布候选见 [decisions.md](decisions.md) 文末“实现结论（2026-12-16）”。

## 2. 已实现能力

- **生成协议**：唯一发布协议 `OutputFormat::PageJson`（`page-json@1+citation-render@1`，发送 `PAGE_IR_SCHEMA` 与严格提示词）；`--output-format markdown` 已退役（`OutputFormat::Markdown` 枚举与 `markdown-fallback@1` 仅保留源码兼容/旧 state 识别；CLI 真实入口预检 exit 2，模型 0 调用、无产物）。成功页真实执行 links / references（含渲染引用审计）/ mermaid / frontmatter / contract，`not_run: []`。
- **渲染引用契约（ADR-010 §C）**：`claim` / `callout` 行内引用；`mermaid` / `table` / `code` / `list` 原块后输出 `**图表来源**` / `**表格来源**` / `**代码来源**` / `**列表来源**`；`citation` 输出 `**来源**`；页首 `**本文引用的文件**` 与节末 `**本节来源**`；标签恒为 `path:Lstart-Lend`，relative/remote href 恒以 `#Lstart-Lend` 结尾，none 保留纯文本；渲染正文不出现裸 evidence id；`render_body` / `render_page` 仅低层非发布渲染器，发布路径只走 `render_page_with_citations` + 审计。
- **产物级引用审计（ADR-010 §D）**：冻结签名 `validate_rendered_citations(page, markdown, evidence_pool, resolver)`；期望 label/anchor 由 evidence 坐标独立推导、href 由 resolver 推导；逐 token / 逐 block / 全局覆盖 / 泄漏扫描；4 个 Blocking code `citation_missing` / `citation_line_missing` / `citation_mismatch` / `citation_id_leaked`；审计错误并入报告 `references` 类别。L0 覆盖 relative/remote/none 三模式与负例。
- **页面模型**：13 种 `DocKind`；规划器按确定性信号产出全部 13 种（根 Overview、架构种子 Architecture、聚合包 Layer、入口包 Flow、`api`/`sdk` 包 Api、其余 Module，以及 Config/Ops/Testing/Glossary/Faq/Coverage/Index 文档信号页，ADR-012 §E）；页面模板（ADR-008 C1）把 H1/TOC、必需章节固定顺序、`补充说明` 附录与兜底图归一为确定性结构，额外 H2/H1 只进附录；页面提示词按页注入证据作用域、include reason、两阶段合成摘要、有效字数/逐章下限/占位限制与引用形状禁令。
- **文档树与布局**：`overview`、`architecture/<root>`、`modules/<root>` 树形页面；嵌套 `SUMMARY.md`、目录索引页、`--single-file` 的 `wiki.md`；`.moonwiki/ir/` 侧车镜像树路径（`mw validate` 据此复跑引用审计与契约）。
- **证据与引用**：按页作用域 + BM25/结构排序 + 来源多样性；围栏证据头含 `id/path/lines/lang/symbol`；`LinkResolver` 支持 `relative/remote/none` 并由系统注入链接；frontmatter 9 字段系统注入；敏感扫描在选块后执行并按文件聚合分级。
- **校验门禁**：PageJson 分支真实执行 links / references（含渲染引用审计）/ mermaid / frontmatter / contract 五类校验；blocking 失败（含 `citation_*` 审计错误）扣留页面（占位 + warning + 保留 `validation_items`，不发布正文、不写 IR 侧车）；占位章节既有 warning `contract_placeholder_sections` 保留，但新增 blocking `contract_placeholder_ratio`（>25%）与 `contract_section_too_short`（逐章最低），默认 generate/update 不再发布空壳页；`--strict` 对这两类 code 与旧 warning 均 exit 6；PageJson 单个非法 Mermaid 由 additive `PageIr::parse_json_recovering` 单图降级（warning + 原文保留），不整页扣留；`mw validate`（默认与 `--strict`）对带可解析 IR 侧车的内容页复跑渲染引用审计，失败 exit 6 并输出 `error: citation: <page>: <code> at <location>: <detail>`；`report.json` 含 `validation.contract` 与 `not_run`。
- **更新与持久化**：`.moonwiki/state.json` schema v1 + 发布事务（staging/journal/terminal marker/锁）；`state.prompt_version` 写 `page-json@1+citation-render@1`；`update` 增量（无变化 0 次模型调用、人工修改保留并标 `needs_review`/`pending_regeneration`）；`update_incremental` 被扣留页记 `failed` outcome 并计入 `partial`；旧协议 state 无人工修改自动重生成并告警，有人工修改未传 `--force` 时 generate/update 均 exit 2，`--force` 后按新协议重生成；`generate --force` 可覆盖。
- **范围与指标**：`--max-pages`/scope glob/`--include`/`--exclude`/`--package`/`--exclude-package`/`--allow-large-repo`/`--source-token-env`/`--force`/`--single-file`；`coverage.md/json`（eligible/skipped/indexed/analyzed/documented + 未覆盖原因）与 `.moonwiki/scope.json`（范围、评分代理、排除包与原因）；报告 additive：`page_outcomes`、`pages.evidence`、`warning_groups`、`sensitive_scan`、`package_visibility`、`citation_quality`、`coverage.documented`、`validation.not_run`。
- **CLI 反馈**：三分通道（stderr 状态行 + `--json` NDJSON + stdout 完成摘要）；`--no-progress`；告警单点渲染恰好一次；索引导出进度每 50 文件一条。
- **安全与信任域**：仓库内 `.moonwiki.toml` 不可信白名单；用户级 `~/.moonwiki/config.toml` 仅 4 个 `model.*` 键；凭据只经环境变量名读取；`--token-env` / `--source-token-env` 语义拆分；敏感告警内部化。
- **索引与检索**：`index/chunks.jsonl` + `manifest.json`；`mw search` 内存构建 BM25；`index rebuild` 不调用模型。
- **发布**：三平台 native 单二进制（linux-x86_64 / windows-x86_64 / macos-arm64）+ `SHA256SUMS` + 干净环境 `verify`；mooncakes 安装导出 `mw`。

## 3. 质量优化批次状态（2026-12-14～16）

| 批次 | 状态 | 要点 |
|---|---|---|
| L0-1～L0-8 | **已完成** | 按页证据作用域与真实排序；预算分档（Architecture 32/48000、其余 24\|12/40000）；证据头对齐；报告不再谎报（真实校验/版本/commit_reason）；覆盖/跳过语义修正；夹具/归档不建页；敏感扫描后置 + 分级 + 按文件聚合 |
| L1-1 / L1-2 | **已完成** | `moon.pkg` 包识别（`ManifestKind::MoonPkg`）；`import { "module/pkg" @alias }` 依赖边解析，跳过 test/wbtest 条件块，畸形/未解析产生显式警告 |
| L1-3 / L1-4 / L1-5 / L1-6 / L1-7 | **已完成** | DocKind；路径式文档树与嵌套 SUMMARY；页面模板；两阶段合成（模块摘要 + 依赖边注入 Architecture/Overview）；8 类 role 分类与过滤 |
| L1-8 | **部分完成** | thin 包合并（≤1 文件、≤4 KiB）与 `max_deep_packages` 生效、计入 `package_visibility`；**厚包按子目录/符号簇拆分未实现**，thin 阈值未配置化 |
| L2-1～L2-4、L2-6、L2-7 | **已完成** | 默认 PageJson；PageIr 10 种 block 严格解析；LinkResolver 引用渲染；9 字段 frontmatter 严格/shape 校验；坏图修复/降级；TOC/嵌套导航/目录索引 |
| L2-5 / L2-8 | **部分完成** | C1 已完成：页内章节固定顺序 + `补充说明` 附录 + 字数剔除占位与附录；**C2 系统图升主图未启动**（结构图仍仅作兜底骨架，模型自带合法图仍保留）；证据 `symbol=` 头 + 代码符号边界切块；**长文档未按章节/符号切块**，无符号表/引用图抽取 |
| L3-1～L3-6 | **已完成** | 校验进入生成门禁 + `validate --strict`；契约校验接入真实门禁（生成扣留 + strict exit 6）；占位段落检测（warning + 字数剔除 + strict 阻断）；documented 覆盖；包可见性；引用质量指标（仅报告，不设阈值门禁）；warning_groups 与 coverage.md 降噪 |
| 引用可核对修复迭代（ADR-010，2026-12-16） | **已完成** | 唯一 PageJson + 渲染后引用审计；Markdown 退役（CLI 真实入口预检 exit 2）；渲染契约（claim/callout 行内、mermaid/table/code/list 来源行、`**来源**`、无裸 id）；4 个 `citation_*` code；协议 token/指纹 `page-json@1+citation-render@1`；旧 state 自动重生成/`--force` 门；`update_incremental` 扣留失败记账；离线验收夹具（app 11 / CLI 8）；WP2b/WP3b/WP3c 测试迁移 |
| L4-1～L4-4 | **部分完成（离线部分）** | 固定 3 仓库清单（`scripts/testdata/l4_benchmark/manifest.json`，外部仓库标 `unverified`）；离线 runner `moon run src/eval --mode bench` 产出契约/审计/行号/rubric/支持度/占位/ token 指标并逐字节确定；阈值（contract/citation/line 100%、rubric ≥50、support ≥80%、placeholder=0）接入 `scripts/gate.mbtx`；repowiki 对比与人工抽样格式已提供。真实 3 仓库基准与 repowiki 外部数字待授权，见 §5。 |

## 4. 已验证证据（离线与历史真实链路）

**本轮离线证据（当前代码，2026-12-16，ADR-010 引用契约）**

- 门禁（隔离 TEMP）：`moon test` **1787 passed / 0 failed**；`moon run scripts/gate.mbtx` **PASS**；`moon run scripts/audit_deps.mbtx` 24 packages / 0 violations。
- 离线验收夹具 `scripts/testdata/citation_acceptance/`（固定输入、零模型、零网络）：
  - `moon test -p src/app/usecases -f "*citation acceptance*" --no-parallelize` → **11 passed**；`moon test -p src/cli -f "*citation acceptance*" --no-parallelize` → **8 passed**；
  - 默认 generate 页面与 `expected/overview.md` 逐字节一致（96 行 / 6,238 字节）；页面含 `[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)`、`**图表来源**` / `**表格来源**` / `**代码来源**` / `**列表来源**` / `**来源**` 与页首/节末来源；正文无裸 evidence id 或 `#L` 锚点形状；
  - 干净页 strict 与普通 `mw validate` 均 exit 0，`not_run: []`；同输入 replay 复跑页面、IR 侧车与报告逐字节一致。
- 审计负例（4 个 `citation_*` code）：label 行号错配 → `citation_mismatch`；label 去行号 → `citation_line_missing`；anchor 错配 → `citation_mismatch`；删 claim 引用 / 删全部引用 / 以池内未 IR 引用无行号裸路径或不同路径 token 替换真实引用 → `citation_missing`（同路径带行号伪造替换仅报 `citation_mismatch`，仍阻断）；池内未 IR 引用带行号来源 / fake 路径 → `citation_mismatch`；正文裸 evidence id 或 `#L` 锚点 → `citation_id_leaked`。
- CLI 审计专属负例：6 类“links/references/contract/mermaid/frontmatter 全部仍通过、仅渲染审计拒绝”的篡改（label 行号错配、label 去行号、删 claim 行内引用、删全部引用、正文裸 evidence id、伪造池内未 IR 引用）与 anchor 篡改（`#L12-L18` → `#L12-L19`）在 `mw validate --strict` 与普通 `mw validate` 均 **exit 6**，stderr 含 `error: citation: overview/overview.md: <code> at <location>: <detail>`，JSON `is_ok: false` / `error_pages: 1`；恢复干净页后 strict exit 0。
- Markdown 退役与旧 state：`--output-format markdown` 在 generate/update 均 **exit 2**、模型 0 调用、无产物（含 WP3 follow-up 的真实入口预检）；旧协议 state（`prompt_version = "page-json@1"`）无人工修改时 update/generate 自动重生成并写 `page-json@1+citation-render@1`；人工修改旧协议页未 `--force` 时 update/generate 均 exit 2、模型 0 调用、人工内容与旧 state 保留，`--force` 后重生成；审计失败页在生成/增量更新中扣留并记 `failed` outcome。
- 发布候选与 mooncakes 发布（0.1.5 已发布）：`moon run scripts/release.mbtx -- all` PASS；归档 `mw-0.1.5-windows-x86_64.zip`（1,126,923 字节；`SHA256SUMS` 摘要 `c4ad45bf81d7e0c89ca6b231ae9ff0617f88c0d6929a406dcd5572d5edc7b14f`；整合后主工作区重跑摘要 `ebc2e41268c059092ee10232a21b073f3e13898e54939a799c915bef8f8e84a6`，zip 含构建时间戳、摘要随重建变化，以实际 `SHA256SUMS` 为准）；解压自检 `extracted version: moonwiki 0.1.5`、fixture 上离线 `generate --dry-run --json` 通过（`exit_status=0, plan_total=2`）且未写 fixture。0.1.5 已通过 `moon publish` 发布到 mooncakes（2026-12-16，`Server status: 200 OK`；registry 200 OK，version 0.1.5、PUBLIC、checksum `c094c534136176ee7b240376744fa0179d6258aabede3336739966e9d0479f7a`）；`moon install hnlyxiaobing/moonwiki/src/mw@0.1.5` 安装验证 `mw.exe version` 输出 `moonwiki 0.1.5`。
- 测试迁移（WP2b/WP3b/WP3c）：旧 Markdown 夹具迁移为 PageJson 或“拒绝/扣留”断言；PageJson 夹具适配器仅存在于 `*_test.mbt`；eval 离线 fixture/replay 迁移到 PageJson 与审计协议；未删除测试或弱化断言（WP6 复核）。
- 真实链路“整批扣留、单一 error 不可诊断”根因与修复（2026-12-16）：现场为真实 provider 下 `mw generate` 0 成功页，唯一输出 `error: spi: provider error: src/core/retrieval: model output withheld (validation-failed)`，且无 report/产物（`.moonwiki/` 仅 `txn/workspace.lock`、`wiki/` 为空，`generate`/`update` 在“全页失败”分支以最后一条 warning 包成 `SpiError::Provider`、exit 7）。代码级根因：提示词只给 PageIr schema，从未声明 `DocKind` 结构契约（必需 H2 章节与顺序、附录容器、必需章节字数下限、来源数与图证据），模型自造章节被 `apply_page_template` 整体迁入 `补充说明` 附录、必需章节只剩占位段落且占位不计字数，`contract_too_short` 对每个 Module/Architecture 页必然命中；离线 self-run 假模型写死规范章节，掩盖了该信息缺口。修复：`page_contract_prompt` 在用户消息中声明契约；`validation-failed` warning 追加 `[<category>:<code> x<count>]`（只含稳定 code/计数）。离线回归新增 2 项（提示词声明、诊断后缀），`moon test` **1789 passed / 0 failed**、`moon run scripts/gate.mbtx` **PASS**；修复后的真实 provider 复跑结果见下一条“真实链路证据”，全量 25 页通过率仍为 `unverified`。

**真实链路证据（2026-12-16，deepseek-chat，v0.1.6 源码构建）**

- 运行环境：用户级可信配置 `provider=openai-compatible`、`model=deepseek-chat`、`base_url=https://api.deepseek.com`、`token_env=DEEPSEEK_API_KEY`；`mw generate .`（默认 PageJson 协议），生成中途触发预算上限（`cost_capped=true`、`partial=true`），usage 196,268 input / 80,319 output tokens，`errors: []`。
- 计划 25 页：11 个 package 页落到 `wiki/modules/**`，links / references（含渲染引用审计）/ mermaid / frontmatter / contract 全通过并写入 `.moonwiki/ir/**` 侧车；6 页扣留（warning 带 v0.1.6 新增诊断后缀）：`src/api/session` / `src/core/model` / `src/core/plan` → `malformed-json`；`src/cli` / `src/eval` → `validation-failed [references:citation_id_leaked x1]`；`src/mw` → `validation-failed [contract:contract_too_short x1]`；其余 8 页（`overview` 与 `src/platform/*` 等）因预算上限未尝试，state 记为 `pending`。
- `src/app/runner` 命中 1 次 Mermaid 修复/降级但仍通过全部校验并落盘（warning `mermaid diagram degraded to text after validation failure (1)`）。
- 结论：v0.1.6 的提示词契约声明让真实模型可以产出通过契约与审计的 Module 页（修复前整批 0 成功页、唯一输出为不可诊断的 `validation-failed`）；剩余失败集中在 `malformed-json`（疑似单次输出上限截断，当前未与真实 JSON 语法错误区分）、模型正文自带 `#L`/裸 evidence id（`citation_id_leaked`）与小包页必需章节字数（`contract_too_short`）。

**P0 收敛证据（2026-12-17，ADR-012，离线）**

- 门禁（隔离 TEMP `/tmp/mw-gate`）：`moon fmt --check` PASS、`moon check --deny-warn` PASS（仅既有 main-package 测试结构提示）、`moon test` **1813 passed / 0 failed**、`moon run scripts/gate.mbtx` **PASS**（含新增 L4 离线基准阈值步骤）、`moon run scripts/audit_deps.mbtx` 24 packages / 0 violations。
- P0-1：`src/app/usecases/generate_test.mbt::"generate withholds unsafe or malformed provider output"` 覆盖 Stop + 非法 JSON（保持 `malformed-json`）、`src/app/usecases/truncation_test.mbt` 覆盖 `FinishReason::Length` 截断（扣留为 `truncated-output`，不发布半页）、请求携带派生/显式 `max_output_tokens` 且被 `ModelCapabilities.max_output_tokens` 硬上限夹取、预算账本不变；`page_contract_shell_test.mbt` 覆盖小作用域 1 源 800 字通过 vs 正常作用域 5 源 4000 字阻断、占位占比/逐章下限。提示词包含裸 id/`#Lx-Ly`/`path:Lx-Ly` 禁令与有效字数。
- P0-2：`moon run src/eval --mode bench` 输出稳定 JSON（offline fixture：contract/citation/line 100%、rubric 5833 bps、support 100%、placeholder 0、`ok:true`）；`benchmark_test.mbt` 覆盖阈值逐项失败、不可测指标输出 `null` 且不伪造、重复运行逐字节一致；gate 在不达阈值时 FAIL。
- P0-3：`src/core/plan/signals_test.mbt` 证明 13 种 DocKind 可达、树 ID 与 `doc_kind_for_tree_path` 一致、页数上限收缩先丢信号页、重复规划顺序稳定；`src/cli/doc_kinds_e2e_test.mbt` 在固定仓库 fixture 上生成 13 类页面并 `validate --strict` exit 0。根清单 Architecture 裁决与工作区成员替代路径见 ADR-012 §E。
- P0-4：`page_contract_shell_test.mbt` 与 app/CLI 回归覆盖占位超限/逐章过短扣留、正常页通过、`--strict` exit 6、旧 `contract_placeholder_sections` warning 仍在扣留页 `validation_items` 中；默认 generate 对空壳页 exit 7 且不写产物。
- 测试纪律：未删除测试；因 P0-4 行为变化把“占位页成功发布”的断言改为“扣留 + 保留旧 warning/新 code”，并因契约填充分布调整多个测试夹具（详见 ADR-012 §D 与评审记录）。



| 初审意见 | 本轮落地 | 证据位置 |
|---|---|---|
| (1) MVP 未实现申报承诺的源码出处核对与行号输出 | PageJson 是唯一发布协议；系统按证据坐标渲染 `[path:Lstart-Lend](...#Lstart-Lend)`；每个带证据 block 有可见来源（claim/callout 行内；mermaid/table/code/list 的 `**图表来源**`/`**表格来源**`/`**代码来源**`/`**列表来源**`；citation 的 `**来源**`；页首/节末来源）；正文不出现裸 evidence id | `src/core/document/{render,rendered_citations}.mbt`；[ADR-010](decisions.md) §C/§D；[生成设计](wiki-generation-design.md) §4.3/§5.4 |
| (2) 默认 Markdown 生成分支发布未经核验的证据编号 | Markdown 未核验分支已退役：CLI 真实入口预检 `--output-format markdown` 以 exit 2 拒绝（模型 0 调用、无产物）；API/app 入口 fail closed；发布链路唯一为 PageJson → 模板 → 系统渲染 → 审计 → 发布；旧协议 state 不静默沿用（自动重生成 / 人工修改 `--force` 门） | `src/cli/assembly.mbt`、`src/cli/{persist,commands}.mbt`、`src/app/usecases/{generate,update}.mbt`、`src/api/session/accessors.mbt`；[ADR-010](decisions.md) §A/§B/§E/§G |
| (3) JSON 分支渲染时丢弃逐条引用行号、不可核对 | 渲染契约保留每条引用行号与锚点（含 code/list 来源行）；产物级审计 `validate_rendered_citations(page, markdown, evidence_pool, resolver)` 对**实际渲染产物**逐 token/逐 block/全局核对，期望 label/anchor 独立由证据坐标推导；4 个 Blocking code（`citation_missing`/`citation_line_missing`/`citation_mismatch`/`citation_id_leaked`）阻断发布；`mw validate` 默认与 `--strict` 均复跑审计并 exit 6 | `src/core/document/rendered_citations.mbt`、`src/api/session/accessors.mbt`、`src/cli/commands.mbt`；[ADR-010](decisions.md) §D/§F；[生成设计](wiki-generation-design.md) §5.3/§5.4 |

> **对外说明要点（约 390 字，供答辩/提交复用）**：针对初审提出的三点，本轮已按 ADR-010 完成引用可核对硬约束改造。一、源码出处核对与逐条行号：所有事实性声明与带证据的图表、表格、代码、列表块均由系统按证据坐标渲染为 `[path:Lstart-Lend](...#Lstart-Lend)` 并附可见来源行，页首与每节末尾亦有来源汇总，模型无法自行制造路径、行号或链接，正文不出现裸 evidence id；发布前由产物级审计 `validate_rendered_citations` 对实际写入的 Markdown 逐 token、逐块与全局核对标签、行号、锚点与证据一致性，`citation_missing`、`citation_line_missing`、`citation_mismatch`、`citation_id_leaked` 任一命中即扣留页面。二、默认 Markdown 未核验分支已退役：`--output-format markdown` 在 CLI 真实入口预检阶段以 exit 2 拒绝，不调用模型、不写产物；发布链路唯一为 PageJson 严格解析、模板、系统渲染、审计、发布，不存在绕过校验的发布分支；旧协议 state 也不会被静默沿用，无人工修改自动重生成，存在人工修改须显式 `--force`。三、JSON 分支不再丢弃行号：渲染契约保证每条引用保留行号与锚点（含代码来源、列表来源等），审计以实际渲染产物为对象验证，缺行号、错锚点、不一致或删改引用都会阻断发布；`mw validate` 默认与 `--strict` 均复跑该审计，离线夹具 [expected/overview.md](../scripts/testdata/citation_acceptance/expected/overview.md) 固定展示 `[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)`，可直接核对。离线复现：app 11 项与 CLI 8 项验收测试全部通过，完整门禁 PASS、1787 项测试通过；真实模型在新契约下的通过率与行号准确率仍待 L4 实测，不作夸大。

版本、分支与关键提交范围见 [decisions.md](decisions.md) 文末「实现结论（2026-12-16）」；离线复现命令与固定输出片段见 [README.md](../README.md) 的「30 秒验证引用契约（离线）」与 [EXPECTED.md](../scripts/testdata/citation_acceptance/EXPECTED.md)；发布候选与边界见本文 §1/§4 与 [operations-and-release.md](operations-and-release.md) §6。

**既有离线证据（2026-12-15 及之前，仍有效）**

- 离线 dry-run 见 §1；`--out wiki/v2` 嵌套输出生成 + `mw validate --out wiki/v2 --strict` 通过；绝对/外部 `--out` 在默认 `relative` 链接下 exit 2 拒绝（`--source-links none` 可放宽，`remote` 当前 CLI 会被拒绝）。
- PageJson 契约失败页被扣留回归（占位、warning、`validation_items` 含 `contract_too_short`、原正文不发布）；`validate --strict` 契约失败 exit 6 回归。
- P0-1 回归（2026-12-15）：占位页生成成功且 `validation_items` 含 `contract_placeholder_sections`（Warning）、正文过短判定的字符数剔除占位；`mw validate --strict` 对占位页 exit 6、普通 `validate` 仍 exit 0。
- P0-2 回归（2026-12-15）：PageJson 单个非法 Mermaid → 页面 success + `mermaid diagram degraded to text after validation failure (1)` warning + callout/`text` fence 保留原文，页面内无非法 mermaid 围栏，IR 侧车仍可严格解析；非法图叠加臆造 evidence id 仍以 `invalid-references` 整页扣留；合法图页面输出不变。
- C1 回归（ADR-008，2026-12-15）：乱序/缺章/额外 H2/H1 的 PageJson 经模板归一为固定章节顺序，额外章节进入末尾 `补充说明`（H3 子节）；契约新增 `contract_section_order / contract_unexpected_section / contract_appendix_misplaced`，字数只统计必需章节（不含 H1/TOC/前言/附录，剔除占位）；乱序 IR 侧车在 `mw validate --strict` 下 exit 6 并输出 `error: contract:`。
- 性能第一批（2026-12-14）：`normalize_newlines` 4.7 MB LF 实测 4.65 ms；1.96 MB 夹具 `index rebuild` 1053.26 s → 1.80 s（≈585x），产物字节一致；本仓库 530 文件约 50 s，剩余瓶颈为逐文件 git 子进程。

**历史真实链路证据（v0.1.0/v0.1.1 时期，早于 PageJson 默认协议、契约门禁与渲染引用审计，不能作为当前真实模型质量证明）**

- 私有远程 clone + 远程模型一次调用 PASS（`--source-token-env` 凭据拆分与零泄露检查通过）；`mw validate` exit 0；`mw search` 命中。
- 真实仓库 `mw update` 增量 PASS：无变更 0 次模型调用；变更后单页重生成；state provenance 更新；临时工作区凭据 0 命中。
- 真实跨进程锁冲突 PASS（exit 8 报锁错误，释放后重建 exit 0）；staging 阶段 kill/恢复 PASS；generate 阶段 kill 后旧 state/产物仍可解析、后续重建成功（同工作区模型恢复未演示）。
- 三平台 release workflow 全绿并生成合并 `SHA256SUMS`；Windows 本地、WSL Linux 本地干净安装复验通过；macOS arm64 仅 CI 实跑。
- L2 直连真实链路与 L3 真实 judge 校准已执行（迁移前基线，仅可证明当时链路；见 Git 历史记录）。

## 5. 已知限制与偏差（对外表述不得越过）

**页面模型与规划**

- 规划器已能产出全部 13 种 `DocKind`（ADR-012 §E）；但普通仓库不会默认全量生成 13 种，只有命中确定性信号才产出，且文档信号页优先级最低、页数上限收缩时先被丢弃。同一 `package_root` 仍只产出一页（不做一包多页）。
- 根清单仓库根页固定映射为 `Overview`，**不额外产出独立 `Architecture` 页**；替代路径是工作区成员/架构种子包（见 ADR-012 §E）。要改变需先改页面身份/DAG/state 模型。
- 模板会在模型缺章节时补 `待补充：…` 占位段落；新增 `contract_placeholder_ratio`（>25%）与 `contract_section_too_short`（逐章 `max(40, 有效下限/(章节数*4))`）已在默认生成门禁阻断空壳页，旧 warning 保留。
- 页内结构（C1）已是系统决定：必需章节固定顺序、额外章节只进末尾 `补充说明`（H3 子节）、字数只统计必需章节；**C2 未启动**——系统依赖图仍只作兜底骨架，模型自带合法图优先。结构变化会改变渲染字节，**已存在工作区需一次性全量重生成**（如 `mw update --force` 或重建 state），否则未失效旧页会与新契约/新结构混存。
- 厚包不拆页；thin 阈值固定为 1 文件/4 KiB；`role` 为路径启发式，不消费 `.moonwiki.toml` 角色语义开关。文档信号页的 `package_root` 是信号文件/目录路径（不是 manifest 包），role 用 `classify_path_role` 推导，且不计入 `package_visibility`。
- 包可见性 <100% 只告警不阻断；默认 auto 18 页下自仓为 18/25（72%），需 `--max-pages 30` 才 25/25（页面数随仓库变化时以实际为准）。
- 两阶段合成的模块摘要（`module_page_summary`）直接从已接受页面渲染后的 Markdown 截取非标题/表格/围栏/引用块的行（最多 3 行 / 240 字符），不做额外转义或引用剥离，随后作为上下文注入 Architecture/Overview 提示词；不扩大证据白名单，但模型文本仍属不可信输入。

**校验与引用**

- 源码引用占比 ≥60% 未强制；L3-5 引用质量指标只写报告，不做发布门禁。真实模型契约/审计通过率仍只有一次可诊断真实运行样本（2026-12-16 deepseek-chat：25 页计划、11 页落盘、6 页扣留、8 页因预算未尝试，见 §4）；**P0-1 的截断诊断/输出预算/提示词/小作用域缩放尚未在真实 provider 上复跑**，全量通过率、重复运行稳定性与误报/漏报率仍为 `unverified`。
- P0-1 已按离线证据降低三类残余失败的可诊断性与概率：`truncated-output` 与 `malformed-json` 已区分（截断一律扣留）；请求携带按 DocKind+证据量派生的 `max_output_tokens`（可 `--max-output-tokens` 覆盖）；提示词显式禁止裸 id/行号形状文本；小证据作用域字数下限按源数缩放且 generate/strict 共用规则。真实复跑仍需用户授权与预算上限，建议命令：`mw generate . --model deepseek-chat --provider openai-compatible --max-output-tokens 8192`（凭据只经 `--token-env` 命名的环境变量），预算建议 ≤ 300k tokens；未执行前不得声称通过率提升。
- L4 真实基准 `unverified`：`scripts/testdata/l4_benchmark/manifest.json` 的 `moonbit-core` 与 `repowiki-reference` 两案未执行（无外网/真实模型授权，不编造数字）；repowiki 同口径对比与人工抽样格式分别在 `repowiki_compare.json`、`manual_sampling_template.json`，执行时需固定 commit、固定模型配置、设 token/费用上限，并把真实运行耗时/成本标为非确定性字段。
- 小作用域规则以“可用源数”为唯一输入，不读取证据字符量；这对 `src/mw` 这类单/双文件包足够，但对“源多而短”的页面可能仍偏保守。大作用域阈值未降低。
- 输出预算上限 16384 tokens 是产品保护值，不是任意 provider 的能力探测；显式 `--max-output-tokens` 超过上限在入口 exit 2。自动派生预算再受注入 `ModelCapabilities.max_output_tokens` 硬上限夹取（`>0` 生效）；CLI/api 未声明具体模型能力时该值为保守占位 2048，因此**未显式覆盖**的真实运行有效上限是 2048，可能增加 `truncated-output`；显式 `--max-output-tokens` 属可信输入，只受产品上限约束。真实复跑须显式覆盖并记录 `truncated-output`/400 计数与页面字数分布；把真实模型输出上限做成可信配置项仍是 `unverified` 的后续项。
- PageJson 中的单个非法 Mermaid 已走单图降级（additive `PageIr::parse_json_recovering`，最多一次降级 + warning，保留原文为 `text` 块）；其它解析错误、臆造 evidence id 或降级后仍不满足契约（如无证据图）依旧扣留。Markdown 发布分支已退役（`--output-format markdown` exit 2），不再有 Markdown 坏块修复/降级语义。
- 引用审计的 resolver 由页面形状推断：state schema v1 未记录 `--source-links` 原始策略，CLI `mw validate` 对仅含裸 `path:Lstart-Lend` label 的页面用 `none`，对含 citation 链接的页面用 depth-aware `relative`；remote 链接与混合形状 fail closed，按 `citation_mismatch` 报告。`--source-links remote` 在 CLI 仍因缺少 commit/base 在调用模型前被拒（API 层可显式提供）；remote 产物的独立 `mw validate` 也不自动推导远程 base。
- 审计忽略“证据池内但未被 IR 引用的无行号裸路径链接”（如 `[src/c.mbt](src/c.mbt)`，视为普通导航链接）；带 `:L` 或 `#L` 的伪造引用仍判 `citation_mismatch`；用伪造链接替换 IR 要求的真实引用会判 `citation_missing`。
- 正文（非 frontmatter、非围栏代码、非合法链接目标）出现 `#L<digit>` 形状文本会触发 `citation_id_leaked`（审计按明文扫描，不因渲染器反斜杠转义而豁免），导致生成扣留或 `mw validate` exit 6。
- 审计不单独强制页首 `**本文引用的文件**` 与节末 `**本节来源**` 存在：它们由渲染器输出，但审计只强制逐 block 可见来源与全局覆盖；重复的有效引用合法。
- 手工修改页面会改变渲染产物：若删改/移动引用，`mw validate` 与 `--strict` 可能报 `citation_missing` 等审计错误；需保留有效引用或重新生成。
- 审计复杂度/性能未基准：在整页 Markdown 上做 token / block / 泄漏扫描，未测大规模页面、超长页面或超大 evidence 池的耗时与内存；真实模型输出上的误报/漏报率 `unverified`。
- 测试适配器补齐契约不代表真实模型通过率：PageJson 测试适配器（仅 `*_test.mbt`）与离线 fixture 证明门禁/审计逻辑，不证明真实模型能稳定产出通过契约与审计的 PageJson。
- `src/eval` 离线内置夹具假定默认规划器产出两页（`src`、`docs`），与默认计划耦合；规划器/DocKind 扩展时需同步更新 fixture、回放与断言。
- 旧协议 state 升级/`--force` 门只由离线 CLI/测试覆盖；真实工作区首次升级到 `page-json@1+citation-render@1` 尚未在真实模型链路上验证。
- 绝对/外部 `--out` 与 `default relative` 链接冲突（exit 2）；CLI 可用 `--source-links none`（`remote` 因缺少 commit/base 当前 CLI 会拒绝）。仓库根旧扁平 `wiki/` 产物不自动清理/迁移。

**索引、报告与持久化**

- `.moonwiki/index/` 只导出 `chunks.jsonl` + `manifest.json`，无预构建倒排索引；`mw search` 每次从源码重建 BM25；`mw search --json` 只返回摘要，不含 path/行号/分数/文本；分词为语言无关（无中文分词/词干化）。
- 非 Git 本地目录直接运行 exit 7（与架构 §5.1“非 Git 本地目录不伪造 commit”存在偏差，待 v0.2 裁决）；`--scope changed` 等价全仓 `auto`（显式 warning）。
- `scope.json` 的 `scores` 为规划优先级代理分，非 product-spec §5.6 六因子评分；`coverage` 仅全仓口径 + documented，未实现范围内口径；`report.json` 未含 `scope_contracted` / `deep_packages` / `thin_packages` 列表。
- `report.json` 的 `generated_at` 为确定性占位 `1970-01-01T00:00:00Z`，`phases` 耗时计数为 0（真实耗时仅进终端/事件）；无独立 `manual_edit_preserved` 字段（人工修改通过 `needs_review`、warnings、state `pending_regeneration` 表达）；原始 `warnings` 数组仍保留（体积未强制压缩）。
- 预算账本按单次运行计，不跨 `update` 累计；失败尝试若拿不到 usage 会释放预留，可能低估 provider 实际计费；DAG 已实现但当前按 ready 顺序串行执行，未启用多页模型并发。
- 3000+ 非索引语言文件（如 `.txt`）下 `index rebuild` 耗时长且 `partial=true`（历史实测约 453 s）；性能第一批后的剩余瓶颈为逐文件 git 读取。
- `src/cli` 已改为库包（2026-12-17），产品可执行入口只剩 `src/mw`；`src/mw` 依赖 main package 的包结构 warning 已消除。`src/eval` 仍是 main package，其 `_test.mbt` 黑盒测试会触发另一条同类 warning（未处理）。

**版本与发布**

- `0.1.6` 已于 2026-12-16 发布到 mooncakes（提示词页内契约声明与扣留诊断；registry 200 OK，checksum `1bc215d0a20fe50d0ab8bd9e33c51c0b3392851d6e346dd4177d4b90c45bff92`；`moon install ...@0.1.6` 验证 `moonwiki 0.1.6`；上一已发布版本 `0.1.5`，checksum `c094c534136176ee7b240376744fa0179d6258aabede3336739966e9d0479f7a`）。0.1.6 的本地 `release.mbtx -- all` 归档尚未生成；三平台 release 构建/自检仍以最近一次 `workflow_dispatch` dry run（run `49795075522`）为准；尚未打 tag、未上传 GitHub Release 附件。0.1.5 及更早的本地归档记录见下一条与 §1。
- 本地 release 归档为 zip（含条目时间戳）：0.1.5 两次本地构建的 `SHA256SUMS` 摘要不同（`c4ad45bf81d7e0c89ca6b231ae9ff0617f88c0d6929a406dcd5572d5edc7b14f` 与 `ebc2e41268c059092ee10232a21b073f3e13898e54939a799c915bef8f8e84a6`；归档大小亦可能略有变化，已观测 1,126,923 与 1,126,924 字节）；跨构建字节摘要不保证一致，发布/核对以随附 `SHA256SUMS` 为准。
- macOS x86_64 无预编译产物（官方工具链不支持 `Darwin x86_64`）；无代码签名/notarization/包管理器分发；不声明 bit-for-bit 可复现构建。
- 发布 workflow 在 tag 推送时自动创建/更新 GitHub Release（`publish` job 用内置 `GITHUB_TOKEN`，`contents: write`，上传三平台归档 + `SHA256SUMS`；已存在则 `gh release upload --clobber`）；`workflow_dispatch` 只产出 `mw-release` artifact（保留 7 天）。tag 自动发布路径本身尚未实跑；v0.1.6 附件尚未上传，仓库文档中没有 v0.1.5 附件上传完成记录。
- VS Code 插件（v0.2）与 MCP（v0.3）未实现；embedding/hybrid 推迟到 v0.2（`--embed` 确定性拒绝 exit 2）。

## 6. 未验证（unverified）

- 真实模型在默认 PageJson + 渲染引用审计契约下的契约通过率、审计通过率、引用行号准确率、正文质量、图表可读性、占位率、成本与延迟。
- 真实 provider 的 `ModelCapabilities.max_output_tokens` 目前只有保守占位（2048）与适配器自报值，未与真实模型能力对齐；派生预算被该占位值夹取后对真实通过的页数与截断率的影响未测（见 §5）。
- 真实模型输出中 `citation_*` 的误报/漏报率，以及真实工作区从旧协议 state 升级（自动重生成 / `--force`）的端到端表现。
- 修复（2026-12-16：提示词声明 DocKind 结构契约 + 扣留 warning 追加 blocking code）后的真实模型整批通过率：已按 §4 真实链路证据复跑一次（25 页计划 / 11 页落盘 / 6 页扣留 / 8 页因预算未尝试），但受预算上限与单次运行限制，**全量 25 页真实模型通过率、重复运行稳定性与 `malformed-json` 是否源于输出截断仍未验证**；首次复跑请以终端 warning 的 `[<category>:<code> x<count>]` 后缀为准。
- 真实 committed 阶段 kill、断电持久性、真实磁盘满。
- 企业代理 + 自定义 CA（AC-10 网络分支）与三平台真实网络路径（L2 为直连）。
- L3 rubric 质量分与断言支持度（eval 尚未接受外部页面）；同口径基准（质量/成本/延迟/失败率）；真实 provider 账单金额（未配置价格表时只记录 token）。
- remote 产物 `mw validate` 的真实链路（CLI 无法重建 remote base/commit，当前 fail closed；API 层 remote 仅 L0/L1 测试）。
- GitHub Release 自动发布 job（tag 路径）尚未实跑；v0.1.6 GitHub Release 附件/标签上传待执行。
- macOS arm64 本地复核（仅 CI 实跑，含 0.1.5 dry run #49795075522；未在 macOS 本地手工复核）；审计性能与大规模页面/超大 Markdown 的耗时与内存；3000+ 非索引语言文件下 `index rebuild` 的耗时/partial 语义。
- 性能第二批方案的收益（尚未实施，见 §7）。

## 7. 下一步（按优先级）

1. **0.1.6 发布收尾（P1）**：mooncakes 0.1.6 已于 2026-12-16 发布（提示词页内契约声明 + 扣留诊断）；剩余：打 tag 触发三平台 release CI 与自动 GitHub Release 发布（0.1.6 二进制归档尚未生成/上传）；发布后/升级前在干净环境复跑 `moon run scripts/gate.mbtx` 与 `moon run scripts/release.mbtx -- all`。
2. **真实模型通过率复跑（P0，需授权）**：ADR-012 已完成离线修复（`truncated-output` 截断诊断、单页输出预算 `--max-output-tokens`、提示词禁用裸 id/行号形状、小作用域字数按可用源数缩放、空壳页阻断）；下一步需用户授权 + 预算上限，显式传 `--max-output-tokens`（如 8192）在同一仓库复跑，记录 `truncated-output`/HTTP 400 计数、通过率与页面字数分布。
3. **L4 真实基准（P0，需授权）**：离线 runner 与阈值已接入 gate（ADR-012 §F）；下一步固定 3 个仓库（含本仓库）×固定 commit×固定模型，跑 `mw generate` 与 `mw validate --strict`，度量页面契约通过率、渲染引用审计通过率、引用行号准确率、质量 rubric、断言支持度、成本与延迟，并记录 repowiki 同口径对比与人工抽样。
4. **契约与发布流程增强（P1，需产品裁决）**：契约进一步细化（如逐章主题要求）；`mw validate --strict` 接入 CI/发布候选流程；根清单仓库 Architecture 的替代路径（ADR-012 §E 裁决不额外产出独立 Architecture 页）。
5. **结构与证据增强（P1）**：厚包按子目录/符号簇拆分；长文档按章节/符号边界切块与符号表/引用图抽取；结构图从“兜底”升级为系统定结构、模型填标签；P-22/P-23/P-27 清单/配置过滤规则。
6. **性能第二批（P1，均需先裁决）**：G-BULK Git 批量读取（含契约/管道安全设计）；G-HANDOFF 索引复用（先统一 index 与 generate 的 inventory 策略）；G-MODEL 有界模型并发（需运行时不崩溃验证）；C0 `EmptyLanguage` 静默跳过修复；Q1 按页上下文范围；补齐渲染引用审计的性能基线与大页面基准。
7. **v0.2 规划**：embedding/hybrid（按 [decisions.md](decisions.md) ADR-001 的五条前置清单）；VS Code 插件（稳定 CLI + NDJSON）；MCP（v0.3）；thin pages / 六因子评分 / coverage 范围口径；非 Git 本地目录支持；`--force`/人工修改体验；发布签名与包管理器分发。

> 本轮已完成并移出待办：ADR-010 引用可核对硬约束（唯一 PageJson、渲染契约、产物级审计与 4 个 `citation_*` code、strict/default validate 审计、旧协议 state 升级与 `--force` 门、离线验收夹具）、ADR-009 占位检测与单图降级、ADR-008 C1 页内结构、v0.1.6 提示词页内契约声明与扣留诊断、L0–L3 其余已完成项。
