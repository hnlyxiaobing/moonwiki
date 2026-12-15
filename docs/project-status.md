# MoonWiki 项目状态（截至 2026-12-15）

本文是“现在做到哪、验证过什么、还差什么”的唯一清单，取代此前的 M2/M3/M4 交付记录与质量优化报告状态表。规范目标见 [product-spec.md](product-spec.md)，架构约束见 [system-architecture.md](system-architecture.md)，现行实现设计见 [wiki-generation-design.md](wiki-generation-design.md)。

## 1. 快照

- 版本：`moon.mod` / `CLI_VERSION` = **0.1.4**；mooncakes `hnlyxiaobing/moonwiki@0.1.4` 已发布（registry 200 OK，提交 `8913687`）。
- 门禁（隔离 TEMP）：`moon fmt --check` PASS、`moon check --deny-warn` PASS（仅既有包结构提示）、`moon test` **1716 passed / 0 failed**、`moon run scripts/gate.mbtx` **PASS**（覆盖率棘轮未传 `--coverage-max`，SKIP）、`moon run scripts/audit_deps.mbtx` **24 packages / 0 violations**。
- 离线 dry-run（本仓库，`--dry-run --no-progress --max-pages 30 --json`，文档整理后重跑）：exit 0，`eligible_files=736`、`pages_total=25`、`plan_total=25`、`plan_included=25`、`warnings=[]`。
- 默认 auto 页数上限（18 页）仍会报 `package visibility 18/25 (72%)` 警告；未传 `--allow-partial` 时 `plan_included < plan_total` 返回 exit 4，这是既有规格行为。

## 2. 已实现能力

- **生成协议**：默认 `OutputFormat::PageJson`（`page-json@1`，发送 `PAGE_IR_SCHEMA` 与严格提示词）；显式 `--output-format markdown` 才降级（强制告警，`references/frontmatter/contract` 记 `not_run`）。
- **页面模型**：13 种 `DocKind`；页面模板（ADR-008 C1）把 H1/TOC、必需章节固定顺序、`补充说明` 附录与兜底图归一为确定性结构，额外 H2/H1 只进附录；页面提示词按页注入证据作用域、include reason 与两阶段合成摘要。
- **文档树与布局**：`overview`、`architecture/<root>`、`modules/<root>` 树形页面；嵌套 `SUMMARY.md`、目录索引页、`--single-file` 的 `wiki.md`；`.moonwiki/ir/` 侧车镜像树路径。
- **证据与引用**：按页作用域 + BM25/结构排序 + 来源多样性；围栏证据头含 `id/path/lines/lang/symbol`；`LinkResolver` 支持 `relative/remote/none` 并由系统注入链接；frontmatter 9 字段系统注入；敏感扫描在选块后执行并按文件聚合分级。
- **校验门禁**：PageJson 分支真实执行 links/references/mermaid/frontmatter/contract 五类校验；blocking 失败扣留页面（占位 + warning + 保留 `validation_items`）；占位章节段落产出非阻断 `contract_placeholder_sections` warning（字数下限剔除占位），生成不阻断、`--strict` 阻断；PageJson 单个非法 Mermaid 由 additive `PageIr::parse_json_recovering` 单图降级（warning + 原文保留），不再整页扣留；`mw validate --strict` 执行引用/frontmatter/页面契约校验并在失败时 exit 6；`report.json` 含 `validation.contract` 与 `not_run`。
- **更新与持久化**：`.moonwiki/state.json` schema v1 + 发布事务（staging/journal/terminal marker/锁）；`update` 增量（无变化 0 次模型调用、人工修改保留并标 `needs_review`/`pending_regeneration`）；`generate --force` 可覆盖。
- **范围与指标**：`--max-pages`/scope glob/`--include`/`--exclude`/`--package`/`--exclude-package`/`--allow-large-repo`/`--source-token-env`/`--force`/`--single-file`；`coverage.md/json`（eligible/skipped/indexed/analyzed/documented + 未覆盖原因）与 `.moonwiki/scope.json`（范围、评分代理、排除包与原因）；报告 additive：`page_outcomes`、`pages.evidence`、`warning_groups`、`sensitive_scan`、`package_visibility`、`citation_quality`、`coverage.documented`。
- **CLI 反馈**：三分通道（stderr 状态行 + `--json` NDJSON + stdout 完成摘要）；`--no-progress`；告警单点渲染恰好一次；索引导出进度每 50 文件一条。
- **安全与信任域**：仓库内 `.moonwiki.toml` 不可信白名单；用户级 `~/.moonwiki/config.toml` 仅 4 个 `model.*` 键；凭据只经环境变量名读取；`--token-env` / `--source-token-env` 语义拆分；敏感告警内部化。
- **索引与检索**：`index/chunks.jsonl` + `manifest.json`；`mw search` 内存构建 BM25；`index rebuild` 不调用模型。
- **发布**：三平台 native 单二进制（linux-x86_64 / windows-x86_64 / macos-arm64）+ `SHA256SUMS` + 干净环境 `verify`；mooncakes 安装导出 `mw`。

## 3. 质量优化批次状态（2026-12-14～15）

| 批次 | 状态 | 要点 |
|---|---|---|
| L0-1～L0-8 | **已完成** | 按页证据作用域与真实排序；预算分档（Architecture 32/48000、其余 24\|12/40000）；证据头对齐；报告不再谎报（真实校验/版本/commit_reason）；覆盖/跳过语义修正；夹具/归档不建页；敏感扫描后置 + 分级 + 按文件聚合 |
| L1-1 / L1-2 | **已完成** | `moon.pkg` 包识别（`ManifestKind::MoonPkg`）；`import { "module/pkg" @alias }` 依赖边解析，跳过 test/wbtest 条件块，畸形/未解析产生显式警告 |
| L1-3 / L1-4 / L1-5 / L1-6 / L1-7 | **已完成** | DocKind；路径式文档树与嵌套 SUMMARY；页面模板；两阶段合成（模块摘要 + 依赖边注入 Architecture/Overview）；8 类 role 分类与过滤 |
| L1-8 | **部分完成** | thin 包合并（≤1 文件、≤4 KiB）与 `max_deep_packages` 生效、计入 `package_visibility`；**厚包按子目录/符号簇拆分未实现**，thin 阈值未配置化 |
| L2-1～L2-4、L2-6、L2-7 | **已完成** | 默认 PageJson；PageIr 10 种 block 严格解析；LinkResolver 引用渲染；9 字段 frontmatter 严格/shape 校验；坏图修复/降级；TOC/嵌套导航/目录索引 |
| L2-5 / L2-8 | **部分完成** | C1 已完成：页内章节固定顺序 + `补充说明` 附录 + 字数剔除占位与附录；**C2 系统图升主图未启动**（结构图仍仅作兜底骨架，模型自带合法图仍保留）；证据 `symbol=` 头 + 代码符号边界切块；**长文档未按章节/符号切块**，无符号表/引用图抽取 |
| L3-1～L3-6 | **已完成** | 校验进入生成门禁 + `validate --strict`；契约校验接入真实门禁（生成扣留 + strict exit 6）；占位段落检测（warning + 字数剔除 + strict 阻断）；documented 覆盖；包可见性；引用质量指标（仅报告，不设阈值门禁）；warning_groups 与 coverage.md 降噪 |
| L4-1～L4-4 | **未开始** | rubric 入门禁、固定基准集、repowiki 同口径对比、人工抽样 |

## 4. 已验证证据（离线与历史真实链路）

**离线验证（当前代码，2026-12-15）**

- `moon test` 1716 passed；`gate.mbtx` PASS；依赖审计 24 packages/0 violations。
- 离线 dry-run 见 §1；`--out wiki/v2` 嵌套输出生成 + `mw validate --out wiki/v2 --strict` 通过；绝对/外部 `--out` 在默认 `relative` 链接下 exit 2 拒绝（`--source-links none` 可放宽，`remote` 当前 CLI 会被拒绝）。
- PageJson 契约失败页被扣留回归（占位、warning、`validation_items` 含 `contract_too_short`、原正文不发布）；`validate --strict` 契约失败 exit 6 回归。
- P0-1 回归（2026-12-15）：占位页生成成功且 `validation_items` 含 `contract_placeholder_sections`（Warning）、正文过短判定的字符数剔除占位；`mw validate --strict` 对占位页 exit 6、普通 `validate` 仍 exit 0。
- P0-2 回归（2026-12-15）：PageJson 单个非法 Mermaid → 页面 success + `mermaid diagram degraded to text after validation failure (1)` warning + callout/`text` fence 保留原文，页面内无非法 mermaid 围栏，IR 侧车仍可严格解析；非法图叠加臆造 evidence id 仍以 `invalid-references` 整页扣留；合法图页面输出不变。
- C1 回归（ADR-008，2026-12-15）：乱序/缺章/额外 H2/H1 的 PageJson 经模板归一为固定章节顺序，额外章节进入末尾 `补充说明`（H3 子节）；契约新增 `contract_section_order / contract_unexpected_section / contract_appendix_misplaced`，字数只统计必需章节（不含 H1/TOC/前言/附录，剔除占位）；乱序 IR 侧车在 `mw validate --strict` 下 exit 6 并输出 `error: contract:`。
- 性能第一批（2026-12-14）：`normalize_newlines` 4.7 MB LF 实测 4.65 ms；1.96 MB 夹具 `index rebuild` 1053.26 s → 1.80 s（≈585x），产物字节一致；本仓库 530 文件约 50 s，剩余瓶颈为逐文件 git 子进程。

**历史真实链路证据（v0.1.0/v0.1.1 时期，早于 PageJson 默认协议与契约门禁，不能作为当前真实模型质量证明）**

- 私有远程 clone + 远程模型一次调用 PASS（`--source-token-env` 凭据拆分与零泄露检查通过）；`mw validate` exit 0；`mw search` 命中。
- 真实仓库 `mw update` 增量 PASS：无变更 0 次模型调用；变更后单页重生成；state provenance 更新；临时工作区凭据 0 命中。
- 真实跨进程锁冲突 PASS（exit 8 报锁错误，释放后重建 exit 0）；staging 阶段 kill/恢复 PASS；generate 阶段 kill 后旧 state/产物仍可解析、后续重建成功（同工作区模型恢复未演示）。
- 三平台 release workflow 全绿并生成合并 `SHA256SUMS`；Windows 本地、WSL Linux 本地干净安装复验通过；macOS arm64 仅 CI 实跑。
- L2 直连真实链路与 L3 真实 judge 校准已执行（迁移前基线，仅可证明当时链路；见 Git 历史记录）。

## 5. 已知限制与偏差（对外表述不得越过）

**页面模型与规划**

- 规划器当前只产出 `Overview` / `Architecture` / `Module`；Flow/Api/Config/Ops/Testing/Glossary/Faq/Coverage/Index 仅枚举/契约/模板就绪，未由规划器生成。
- 根清单仓库根页固定映射为 `Overview`，不产出独立 `Architecture` 页。
- 模板会在模型缺章节时补 `待补充：…` 占位段落；契约现在检测占位段落（warning `contract_placeholder_sections`，字数下限剔除占位，`--strict` 阻断），但尚未设置占位占比阈值或逐章节内容最低要求。
- 页内结构（C1）已是系统决定：必需章节固定顺序、额外章节只进末尾 `补充说明`（H3 子节）、字数只统计必需章节；**C2 未启动**——系统依赖图仍只作兜底骨架，模型自带合法图优先。结构变化会改变渲染字节，**已存在工作区需一次性全量重生成**（如 `mw update --force` 或重建 state），否则未失效旧页会与新契约/新结构混存。
- 厚包不拆页；thin 阈值固定为 1 文件/4 KiB；`role` 为路径启发式，不消费 `.moonwiki.toml` 角色语义开关。
- 包可见性 <100% 只告警不阻断；默认 auto 18 页下自仓为 18/25（72%），需 `--max-pages 30` 才 25/25。

**校验与引用**

- 源码引用占比 ≥60% 未强制；L3-5 引用质量指标仅写入报告，不做发布门禁；真实模型契约通过率与占位率 `unverified`。
- PageJson 中的单个非法 Mermaid 已走单图降级（additive `PageIr::parse_json_recovering`，最多一次降级 + warning，保留原文为 `text` 块）；其它解析错误、臆造 evidence id 或降级后仍不满足契约（如无证据图）依旧扣留。Markdown 分支的坏块修复/降级语义不变。
- `--source-links remote` 需要显式 commit 与远程 base；CLI 当前不注入这两个值，传 `--source-links remote` 会在调用模型前以 exit 2 拒绝（API 调用方可显式提供；`relative`/`none` 在 CLI 可用）；remote 产物的独立 `mw validate` 也不自动推导远程 base。
- 绝对/外部 `--out` 与 `default relative` 链接冲突（exit 2）；CLI 可用 `--source-links none`（`remote` 因缺少 commit/base 当前 CLI 会拒绝）。仓库根旧扁平 `wiki/` 产物不自动清理/迁移。

**索引、报告与持久化**

- `.moonwiki/index/` 只导出 `chunks.jsonl` + `manifest.json`，无预构建倒排索引；`mw search` 每次从源码重建 BM25；`mw search --json` 只返回摘要，不含 path/行号/分数/文本；分词为语言无关（无中文分词/词干化）。
- 非 Git 本地目录直接运行 exit 7（与架构 §5.1“非 Git 本地目录不伪造 commit”存在偏差，待 v0.2 裁决）；`--scope changed` 等价全仓 `auto`（显式 warning）。
- `scope.json` 的 `scores` 为规划优先级代理分，非 product-spec §5.6 六因子评分；`coverage` 仅全仓口径 + documented，未实现范围内口径；`report.json` 未含 `scope_contracted` / `deep_packages` / `thin_packages` 列表。
- `report.json` 的 `generated_at` 为确定性占位 `1970-01-01T00:00:00Z`，`phases` 耗时计数为 0（真实耗时仅进终端/事件）；无独立 `manual_edit_preserved` 字段（人工修改通过 `needs_review`、warnings、state `pending_regeneration` 表达）；原始 `warnings` 数组仍保留（体积未强制压缩）。
- 预算账本按单次运行计，不跨 `update` 累计；失败尝试若拿不到 usage 会释放预留，可能低估 provider 实际计费；DAG 已实现但当前按 ready 顺序串行执行，未启用多页模型并发。
- 3000+ 非索引语言文件（如 `.txt`）下 `index rebuild` 耗时长且 `partial=true`（历史实测约 453 s）；性能第一批后的剩余瓶颈为逐文件 git 读取。
- `src/mw` 依赖 main package `src/cli` 触发既有包结构 warning（v0.2 计划 cli 库包化）。

**版本与发布**

- macOS x86_64 无预编译产物（官方工具链不支持 `Darwin x86_64`）；无代码签名/notarization/包管理器分发；不声明 bit-for-bit 可复现构建。
- 发布 workflow 只产出 artifact（保留 7 天）；GitHub Release 附件上传为人工步骤，仓库文档中没有 v0.1.4 附件上传完成记录。
- VS Code 插件（v0.2）与 MCP（v0.3）未实现；embedding/hybrid 推迟到 v0.2（`--embed` 确定性拒绝 exit 2）。

## 6. 未验证（unverified）

- 真实模型在默认 PageJson 协议下的页面契约通过率、正文质量、图表可读性、行号链接有效性、占位率、成本与延迟。
- 真实 committed 阶段 kill、断电持久性、真实磁盘满。
- 企业代理 + 自定义 CA（AC-10 网络分支）与三平台真实网络路径（L2 为直连）。
- L3 rubric 质量分与断言支持度（eval 尚未接受外部页面）；同口径基准（质量/成本/延迟/失败率）；真实 provider 账单金额（未配置价格表时只记录 token）。
- macOS arm64 本地复核；v0.1.4 GitHub Release 附件上传；3000+ 非索引语言文件下 `index rebuild` 的耗时/partial 语义。
- 性能第二批方案的收益（尚未实施，见 §7）。

## 7. 下一步（按优先级）

1. **L4 真实基准（P0）**：固定 3 个仓库（含本仓库）×固定 commit×固定模型，跑 `mw generate` 与 `mw validate --strict`，度量契约通过率、质量 rubric、断言支持度、成本与延迟；同步把这些指标纳入发布候选门槛。
2. **契约与规划器增强（P0/P1，需产品裁决）**：章节内容最低要求与占位占比阈值（占位段落检测与 strict 阻断已实现）；Architecture 在根清单仓库的产出方式；Flow/Api/Config/Ops/Testing/Glossary/Faq/Coverage/Index 规划器；`mw validate --strict` 接入 CI 发布流程。
3. **结构与证据增强（P1）**：厚包按子目录/符号簇拆分；长文档按章节/符号边界切块与符号表/引用图抽取；结构图从“兜底”升级为系统定结构、模型填标签；P-22/P-23/P-27 清单/配置过滤规则。
4. **性能第二批（P1，均需先裁决）**：G-BULK Git 批量读取（含契约/管道安全设计）；G-HANDOFF 索引复用（先统一 index 与 generate 的 inventory 策略）；G-MODEL 有界模型并发（需运行时不崩溃验证）；C0 `EmptyLanguage` 静默跳过修复；Q1 按页上下文范围。
5. **v0.2 规划**：embedding/hybrid（按 [decisions.md](decisions.md) ADR-001 的五条前置清单）；VS Code 插件（稳定 CLI + NDJSON）；MCP（v0.3）；thin pages / 六因子评分 / coverage 范围口径；非 Git 本地目录支持；cli 库包化与 `--force`/人工修改体验；发布签名与包管理器分发。
