# MoonWiki 现行生成设计

本文是 [system-architecture.md](system-architecture.md) v2.0 的**实现增补与现行说明**：系统架构仍定义总体约束、SPI 和流程；本文记录截至 2026-12-17 代码真实采用的数据模型、生成协议、渲染契约、页面契约、输出预算与门禁。架构 §14 中 2026-12-12 的实现状态（例如“默认 Markdown、PageIr 未接入主路径”）是历史快照，与本文件冲突处，**实现现状**以本文和 [project-status.md](project-status.md) 为准；规范级约束仍以 `system-architecture.md` 为准。

## 1. 生成流水线（现行）

```text
source 解析（远程 / 本地 Git 仓库，可带 subdir）
  → Snapshot（清单、过滤、路径安全、敏感路径识别）
  → PackageGraph（清单识别、moon.pkg 包根、依赖边、入口、角色分类）
  → PagePlan（确定性规划：范围、页数上限、DocKind、文档树）
  → 页面上下文（按页证据作用域：BM25 + 结构排序 + 来源多样性）
  → 模型生成（唯一 PageJson 协议；Markdown 已退役）
  → 模板与渲染（PageIr → 模板归一 → 注入 frontmatter 与 resolver 引用链接的 Markdown）
  → 校验门禁（links / references / mermaid / frontmatter / contract）
  → 渲染引用审计（对最终 Markdown 执行 validate_rendered_citations，并入 references / validation_ok）
  → 发布事务（页面、IR 侧车、导航/目录索引、report、coverage/scope、索引；`state.json` 作为 terminal marker 最后提交）
```

`generate`、`update`（完整路径与增量路径）与 `update_incremental` 共用 `process_page_output`（模板 → 渲染 → Mermaid 修复/降级 → 五类校验 + 渲染引用审计 → 扣留判定）；`validate`、`search`、`index rebuild` 复用 Snapshot、证据与索引构件。

## 2. 页面模型与规划

### 2.1 DocKind

`core/document/page_contract.mbt` 定义 13 种 `DocKind`。每种有必需章节骨架（中文规范，接受英文别名）、最小正文字符数、最小图数与统一的最少来源数（5）：

| DocKind | 必需章节 | 最小字符 | 最小图数 |
|---|---|---:|---:|
| `Overview` | 项目概览 / 核心组件 / 快速开始 | 1500 | 0 |
| `Architecture` | 架构概览 / 组件边界 / 依赖方向 / 关键流程 | 8000 | 1 |
| `Layer` | 定位与职责 / 组成模块 / 依赖关系 | 2000 | 0 |
| `Module` | 定位与职责 / 文件与符号 / 依赖与被依赖 / 关键流程 / 常见改动点 / 排障 | 4000 | 1 |
| `Flow` | 流程概述 / 参与组件 / 执行步骤 | 1000 | 1 |
| `Api` | 接口概览 / 公开类型 / 公开函数 | 1000 | 0 |
| `Config` | 配置项 / 默认值 / 安全约束 | 500 | 0 |
| `Ops` | 构建 / 运行 / 排障 | 500 | 0 |
| `Testing` | 测试分层 / 运行方式 / 质量门禁 | 1000 | 0 |
| `Glossary` | 术语表 | 200 | 0 |
| `Faq` | 常见问题 | 300 | 0 |
| `Coverage` | 覆盖率概览 / 未覆盖文件 | 200 | 0 |
| `Index` | 目录 | 100 | 0 |

**当前规划器映射（ADR-012 §E）**：页面身份仍是“一包一页”，按确定性信号选择 `DocKind`：

- 包页特化（优先级从高到低）：根清单（`package_root == ""`）→ `Overview`；`PageKind::Architecture`（含工作区成员/架构种子）→ `Architecture`；拥有 ≥2 个直接子包根的聚合包 → `Layer`；有识别入口点的包 → `Flow`；路径含 `api`/`apis`/`sdk`/`interface(s)` 段的包 → `Api`；其余包 → `Module`。
- 文档信号页（每种最多 1 页，按字典序取首个合格路径，`package_root` 即信号文件/目录路径）：`Config`（`config/`/`configs/`/`.config/`）、`Ops`（`Dockerfile`/`Makefile`/`docker-compose.*` 或 `deploy/`/`ops/`/`infra/`）、`Testing`（`tests/`/`test/`/`__tests__/`/`testing/`）、`Glossary`（`glossary.*`）、`Faq`（`faq.*`）、`Coverage`（`coverage/` 或 `coverage.md|json|xml`/`lcov.info`）、`Index`（`INDEX.md` 或 `docs/index.md`）。它们优先级 6–12，低于包页，页数上限收缩时先被丢弃；`package_visibility` 只统计包身份页（Overview/Architecture/Module/Layer/Flow/Api）。
- 大作用域字数阈值不变；小证据作用域按 `DocKind::min_chars_for_available_sources` 缩放（见 §5.2）。根清单仓库仍不额外产出独立 Architecture 页，替代路径见 §2.5。

### 2.2 PagePlan 与文档树

`PagePlan` 在原有字段上增加（`core/plan/types.mbt`）：

- `doc_kind : DocKind`
- `parent_id : String?`（最终由树链接指向最近已规划祖先；无祖先时指向 `overview`）
- `children : Array[String]`
- `section_path : String`，同时作为树形页面 ID（`tree_page_id`）
- `thin : Bool`、`role : Role`

树 ID 规则：

| 页面类型 | `section_path` / 树 ID | 落盘路径（相对 `out`） |
|---|---|---|
| 根页面 | `overview` | `overview/overview.md` |
| 架构页 | `architecture/<package_root>` | `architecture/<package_root>/<末段 slug>.md` |
| 聚合层页 | `layers/<package_root>` | `layers/<package_root>/<末段 slug>.md` |
| 流程页 | `flows/<package_root>` | `flows/<package_root>/<末段 slug>.md` |
| 接口页 | `api/<package_root>` | `api/<package_root>/<末段 slug>.md` |
| 模块页 | `modules/<package_root>` | `modules/<package_root>/<末段 slug>.md` |
| 文档信号页 | `<config\|ops\|testing\|glossary\|faq\|coverage\|index>/<信号路径>` | `<kind-root>/<信号路径>/<末段 slug>.md` |

通用规则：`tree_page_file(tree_id)` 将树 ID 各段 slug 化后取末段作为叶名，写成 `<out>/<section_path>/<末段 slug>.md`（例如 `modules/packages/a` → `modules/packages/a/a.md`）。`attach_tree_links` 按包路径前缀找到最近的已规划祖先并建立确定性 `children`；`cli/artifacts.mbt` 按树路径写盘、生成嵌套 `SUMMARY.md`，并为中间目录补同名目录索引页（`<!-- moonwiki:directory-index -->`）。PageIr 侧车镜像同一路径到 `.moonwiki/ir/<section_path>/<末段 slug>.json`。

### 2.3 角色分类与过滤

`core/graph/role.mbt` 定义 8 类角色：`product / test / fixture / generated / archive / tooling / config / doc`，由路径启发式分类（`classify_path_role` / `classify_package_role`）。

- `Role::is_page_topic` 只接受 `product`；非 `product` 的 manifest 包在规划中不建模块页并记录排除原因。`Role::is_evidence` 排除 `fixture` / `generated` / `archive`，允许 `product` / `test` / `tooling` / `config` / `doc`（其中 test 可作证据但不作页面主题）。路径侧还会跳过 `examples`、`samples`、`benchmarks`、`.dsh`、`.trae`、`.github` 与 `docs/tasks`。
- 角色为路径启发式，不消费 `.moonwiki.toml` 中的角色语义开关。

### 2.4 薄包合并与深度上限

- **thin 包**（L1-8）：非根、manifest-backed 的包，其根目录下 eligible 文件数 ≤ 1 且总字节 ≤ 4 KiB、且不是 Architecture/Entry 时判为 thin：不单独建页，并入最近祖先页，并计入包可见性。
- `monorepo.max_deep_packages` 真正参与规划：超过深度上限的包不建页并给出排除原因。
- `package_visibility = (deep + thin) / recognized`，结果与警告写入 `report.json`（additive `package_visibility`）和 `coverage.json`；它不是发布阻断项。
- **厚包拆分尚未实现**：大包仍是一包一页，受页数上限与自动收缩约束。

### 2.5 页面模板与两阶段合成

- `core/document/page_template.mbt` 的 `apply_page_template` 在渲染前把页面归一为确定性结构（ADR-008 方案 C1）：
  - 第一个 H1 作为页标题；缺失时按 `page_id`/DocKind 合成，模型的额外 H1 降级为 H2 章节；`Toc` 紧随 H1（仅保留一个）。
  - H1/TOC 之后按 H2 分区：首个 H2 之前的内容作为**前言**原样保留；必需章节按 `DocKind::required_sections()` 的**固定顺序**输出，标题规范化为系统名称，同名章节合并到首次出现位置，缺失章节补 `待补充：<章节>。` 占位段落。
  - 额外章节（含降级 H1）一律移入页末唯一的 `补充说明` 附录，按首次出现顺序成为 H3 子节，保证附录是最后一个 H2 分组；模型自带的 `补充说明` 直接合并进该容器，不产生第二个同名附录。
  - Mermaid 图随其所属章节移动；需图类型完全无图时仍追加兜底骨架（若页面有 evidence，会绑定首个 evidence id）。“系统图升主图”的图来源优先级属 C2，本次未改。
  - 生成的 IR 侧车保存的是**模板应用后的 IR**，保证 `validate --strict` 校验与实际渲染一致。
- **两阶段合成**（L1-6）：`generate.mbt` 的 `synthesis_rank` 在就绪节点间重排：Module/Layer 先于 Architecture，最后 Overview（不破坏 DAG、不因模块失败阻塞架构页）；`module_page_summary` 从已接受页面提取最多 3 行 / 240 字符的确定性摘要；`phase_context_for_page` 向 Architecture 注入模块摘要与依赖边、向 Overview 注入模块/架构摘要与依赖边。`generate` 与 `update` 两条路径共用。
- 根清单仓库的根包固定为 `Overview`，**不额外产出独立 Architecture 页**（ADR-012 §E）：同一 `package_root` 再产出一页会撞 page id / DAG node / 证据作用域身份。替代路径是工作区成员或独立架构种子包（`PageKind::Architecture`）产出 `Architecture`，根 Overview 继续通过两阶段合成吸收模块摘要与依赖边。

## 3. 证据与上下文

- **每页作用域**：`build_page_context(s)` 按页面 `package_root + page_id + kind + include_reason` 构造查询词并限制候选，`report.json` 的 `pages.evidence` 记录每页 `evidence_ids` / `top_k` / `budget_chars`。
- **确定性排序**：BM25 分 + 结构加权（入口、README/AGENTS/清单、文档、源码、路径/标题词、扇入、公开符号）；同一输入两次运行选中集合稳定。
- **来源多样性**：`ensure_source_diversity` 按 `min(5, available_sources)` 目标补足不同路径的证据。
- **按页选择策略**（`selector_policy_for_kind`，`top_k / 字符预算`）：
  - Architecture：`32 / 48000`
  - Entry、CorePackage、DependencyPackage：`24 / 40000`
  - ReferencedPackage：`12 / 40000`
- **证据围栏头**：`id=<id> path=<p> lines=<a>-<b> lang=<l> symbol=<s>`（`symbol` 有值时输出）。`Chunk::symbol` 对文档取最内层标题、对代码取首个声明/非空行；默认策略触发代码行上限时在符号边界回切；长文档仍按固定行/字节切块（默认 200 行 / 8000 字节）。
- **敏感信息**：只对页面选中的 `selected_table` 做扫描/脱敏/跳过；finding 按文件聚合、分级（`private_key_block`/`access_token` 为 warn，`dotenv_field`/`high_entropy_string` 为 info），报告只含聚合统计（total/by_kind、severity 与按文件聚合的 `path_label`/计数/类别，不含 evidence id、偏移或密钥原文）；逐条命中明细不进入终端、事件或报告。
- **来源阈值豁免**：页面证据池去重路径数 `< 5` 时，页面契约与引用校验按实际可用数要求（与 `SourcesWaived` 同口径）；≥ 5 时仍要求 5，绝不伪造引用。

## 4. PageIr 协议与渲染

### 4.1 输出协议

- **唯一发布协议**：`OutputFormat::PageJson`，协议 token 为 `page-json@1+citation-render@1`（`page-json@1` 为 schema 语义，`citation-render@1` 为渲染引用契约版本，定义于 `core/document/output_format.mbt`）。请求携带 `PAGE_IR_SCHEMA` 与严格 PageIr 提示词，响应必须严格解析为 PageIr（非法 Mermaid 可单图降级，见 §4.3）。
- **提示词声明页内契约（2026-12-16）**：用户消息在 `Page kind` 之后由 `page_contract_prompt` 显式声明当前 `DocKind` 的结构契约——H1/TOC 由系统注入、必需 H2 章节标题与固定顺序、额外内容只进末尾 `补充说明`（H3）、必需章节正文字数下限、Mermaid 必须带 evidence id、证据含 ≥5 个不同路径时至少引用 5 个不同源文件。此前提示词只给 schema，模型自造章节会被模板整体迁入附录，必需章节只剩占位段落，`contract_too_short` 必然命中；契约必须在提示词中可见，门禁才有可达性。
- **Markdown 退役**：`--output-format markdown` 不再作为输出协议或逃生舱。CLI `generate` / `update` 在真实入口预检阶段（`src/cli/assembly.mbt`）以 **exit 2** 拒绝，错误信息含「Markdown 仅作为 PageJson 的渲染产物存在」并提示 `--output-format json`，不发起模型调用、不写任何产物；`api:session.with_output_format` 与 app `generate` / `update` 入口 fail closed；`process_page_output` 的 Markdown 分支已删除（内部误调用返回固定原因 `markdown-protocol-retired`，永不进入发布事务）。
- **兼容面**：保留公开枚举 `OutputFormat::Markdown` 与 `OutputFormat::parse("markdown")` / `protocol_version()`（历史值 `markdown-fallback@1`）仅用于源码编译兼容与旧 state 识别；任何新生成都不可能再产生 Markdown 协议状态。
- **协议进入指纹**：`prompt_version`、`page_protocol_version`、`generation_policy_hash` 与逐页 generation fingerprint 均携带 `page-json@1+citation-render@1`，不再固定伪装成 `page-json@1`；旧 state（`page-json@1` / `markdown-fallback@1`）的页面指纹全部失效（升级与 `--force` 门禁见 §6）。
- **报告口径**：PageJson 成功页真实执行 `links / references / mermaid / frontmatter / contract`（`references` 含渲染引用审计）；`not_run` 不包含已执行类别，成功页为 `[]`；`references_checked` 对进入渲染后校验的成功页与 validation-failed 扣留页为 `true`；预渲染扣留页（malformed-json / invalid-references / provider 失败等）为 `false`，整批均未执行该类别时如实记入 `not_run`。

### 4.2 Block 与严格解析（10 种）

`heading`、`claim`、`paragraph`、`mermaid`、`table`、`code`、`list`、`callout`、`toc`、`citation`。

- 严格解析：未知字段、缺失必填字段、重复键与越界值直接拒绝，不用正则“抢救”正文。
- `claim.kind` 为 `fact` / `inference`：`fact` 必须引用已知 `evidence_id`；`inference` 显式标注，可有证据但不能伪装成事实。
- `callout.kind` 仅支持 `note` / `warning` / `inference`。
- `mermaid` 仅允许五类图（`flowchart` / `sequenceDiagram` / `classDiagram` / `stateDiagram` / `erDiagram`），拒绝 `click`、callback、`href`、`init` 指令与原始 HTML；`table` 要求非空表头与矩形行；`code` 限制语言/控制字符。
- `PageIr::cited_evidence_ids` 汇总所有携带 `evidence_ids` 的 block（含图、表、代码、列表、callout、citation），引用校验、来源统计与页面契约统一使用它。

### 4.3 渲染

- **frontmatter（系统注入，模型不可覆盖）**：固定 9 字段 `title / slug / order / generated_at / commit / model / language / confidence / sources`；`sources` 由实际接受 evidence 的去重排序路径生成。严格校验缺失/畸形/类型/取值/系统覆盖/未知字段/canonical sources 顺序。
- **引用**：`LinkResolver` 支持三种模式：
  - `relative`（默认）：根据实际输出目录深度与页面树深度生成 `../…` 相对链接；
  - `remote`：必须绑定已解析 commit 与绝对 `http/https` base，否则在调用模型前 fail-fast；CLI 当前没有注入 commit/remote base，因此 CLI 传 `--source-links remote` 会在开始前以 exit 2 拒绝（API 调用方可显式提供这两个值）；
  - `none`：保留可读的 `path:Lx-Ly` 文本。
- **引用渲染契约（ADR-010 §C，发布路径 = `render_page_with_citations`）**：
  - `claim`：`base + 行内引用`（多个引用以单空格分隔；fact/inference 前缀不变；无 `evidence_id` 的 inference 保留 `> 推断：`，不视为 evidence-bearing）；
  - `callout`：`> 注意：文本[引用]`（行内，同 claim）；
  - `mermaid` / `table` / `code` / `list`：原块 + 空行 + `**图表来源**：` / `**表格来源**：` / `**代码来源**：` / `**列表来源**：`；
  - `citation`：`**来源**：<引用列表>`；
  - 页首 `> **本文引用的文件**：…`（按路径去重）与每个 section 末尾 `**本节来源**：…`（H1/H2 边界与页末 flush）；重复出现的有效引用合法；
  - 每个引用 = `[path:Lstart-Lend](href)`：label 恒含 `path:Lstart-Lend`；`relative` href 为 `<prefix><path>#Lstart-Lend`；`remote` href 为 `<base>/<commit>/<path>#Lstart-Lend`；`none` 保留纯文本 `path:Lstart-Lend`（无 `](`）；
  - 无 evidence 的 block（`heading`、`paragraph`、`toc` 及空 `evidence_ids` 的 block）不要求来源；模型文本统一经 `escape_text` 转义（HTML 实体 + ASCII 标点反斜杠），不产生链接/HTML；渲染产物不出现裸 evidence id。
- `PageJson` 链接白名单只接受 resolver 生成的 href；模型不能制造链接或 HTML。
- **低层渲染器**：`PageIr::render_body` / `RenderContext::render_page` 保留为不注入引用的低层诊断/测试渲染器（非发布路径）；发布路径只允许 `render_page_with_citations` 经审计后发布。
- **Mermaid 修复/降级**：对渲染后的 Markdown fence 做一次确定性规范化（去空行、修剪、补围栏），仍不合法则替换为文字说明并写 warning。PageJson 路径对齐同一语义（P0-2）：严格解析失败且失败点仅为 Mermaid 源时，`PageIr::parse_json_recovering`（additive，严格入口 `parse_json` 行为不变）对每个非法图**最多降级一次**——替换为 `callout(warning)` 说明并把模型原始图源保留为 `text` fenced 块，同时写 `mermaid diagram degraded to text after validation failure (N)` warning；页面不再因单个非法图被整页扣留。降级不伪造结构、不补证据：原 `evidence_ids` 原样保留，其它严格规则（未知字段、越界值、臆造 evidence_id）仍按原样失败/扣留。
- **Markdown 退役**：原“Markdown 降级的安全门”（`unsafe-markup` 一次有界修复）随协议退役删除；旧 Markdown 模型输出在 PageJson 协议下按 `malformed-json` 扣留（不发布未校验正文），文本转义与 Mermaid 降级由 PageJson 路径承担。
- `PageIr::to_json()` 提供确定性序列化，供 `.moonwiki/ir/` 侧车持久化与往返测试。

### 4.4 输出深度与相对链接规则

- 单一规则位于 `core/document/links.mbt` 的 `relative_source_prefix(out_dir_depth, page_dir_depth)`：前缀为 `max(1, out_dir_depth + page_dir_depth)` 个 `../`。
- `GenerateOptions.output_dir_depth` 为 additive 字段（默认 1，兼容既有调用方）；CLI 由 `--out` 的规范化路径深度计算并注入（`--out wiki` → 1，`--out wiki/v2` → 2）；`update` 沿用输出根 `wiki`（深度 1）。
- `mw validate` 通过 `@session.relative_citation_hrefs_for_page` 使用同一规则，保证生成与校验的允许链接集合一致。
- **绝对/仓库外 `--out`**：当解析出的发布根不是当前目录（绝对路径/盘符或仓库外路径）且 `--source-links` 为默认或显式 `relative` 时，`generate` 在快照与模型调用前以 **exit 2** 拒绝，并提示改用仓库内相对 `--out` 或 `--source-links none`。`none` 下仍支持绝对 `--out`（此时 `.moonwiki/` 状态产物落在绝对父目录下）；`remote` 在 API 层可用但需显式 commit/remote base，CLI 当前不提供这两个值因此会拒绝。remote 产物的独立 `mw validate` 仍不自动推导远程 base。

## 5. 校验与门禁

### 5.1 生成侧门禁

`process_page_output` 对 PageJson 页面统一执行：严格解析（含 P0-2 单图降级）→ 模板 → `render_page_with_citations` → Mermaid 修复/降级 → 五类校验 `links / references / mermaid / frontmatter / contract` + **渲染引用审计** `validate_rendered_citations`（对最终 Markdown，ADR-010 §D/§E）。

- 任一 blocking 错误（含 4 个 `citation_*` 审计错误）→ `validation_ok = false`，页面按既有机制扣留为 `failed_validation_page`：写入占位 Markdown（`<!-- generation failed: output withheld: validation-failed -->`）、产生 `model output withheld (validation-failed)` warning、保留 `validation_items`（供报告 `validation.items` 使用，审计项并入 `references` 类别且保留 `citation_*` code）、不发布模型原正文、不写 IR 侧车；同批其它页面继续发布。
- **扣留诊断（2026-12-16）**：`validation-failed` warning 追加 `[<category>:<code> x<count>]`（首个 blocking 项，按 links → references → mermaid → frontmatter → contract 收集顺序），只含稳定分类/code/计数，不含模型正文、路径或行号；`generate` / `update` 共用。旧实现只给固定标签，而整批全失败时 CLI/app 以「最后一条 warning」作为 provider error detail，导致唯一输出不可诊断；加载该后缀后单条终端错误即可定位失败规则。
- 审计与 `validate_references` 并存：references 管 fact 证据、白名单与来源数；审计管实际渲染产物的逐条可见来源、行号/anchor 与裸 id。
- `GeneratedPage` / `ProcessedPage` 携带各校验类别的 `*_checked` 标记（含 `contract_checked`；进入渲染后校验的成功/validation-failed 扣留页 `references_checked = true`（预渲染扣留页为 `false`））；`validation_summary_from_pages` 只对整批都未执行的类别写 `not_run`（固定顺序 `references / links / mermaid / frontmatter / contract`）。成功页与报告不出现 `references / frontmatter / contract` 的 `not_run`。
- `update` 完整路径、增量路径与 `update_incremental` 共用 `process_page_output` 与同样的扣留/报告语义；增量路径的扣留页记为 `failed` 并写入 `failed` outcome（避免被兜底循环降级为 `pending`），计入 `partial`。
- Markdown 发布分支已删除：`--output-format markdown` 在入口即 exit 2；旧 Markdown 模型输出按 `malformed-json` 扣留。

### 5.2 页面契约校验器

`validate_page_contract(page, doc_kind, markdown?, context?, evidence?, available_sources?)`（`core/document/page_contract.mbt`）检查：

- 必需章节以 **H2** 出现在正文（中文规范 + 英文别名）；只出现在 `补充说明` 附录内的章节不算满足；
- 正文 H2 序列与 `DocKind::required_sections()` 完全一致：缺失 → `contract_missing_section`，顺序不符 → `contract_section_order`，附录之外的额外章节 → `contract_unexpected_section`；
- `补充说明` 附录存在时必须是**唯一且最后**的 H2 分组，否则 `contract_appendix_misplaced`；
- 最小图数（Architecture/Module/Flow ≥1，其余 0），且每个 Mermaid 图至少携带 1 个 evidence id；“Architecture 必须系统图”属 C2；
- 去重来源数达到要求（默认 5；生成侧调用传入页面证据池去重源数作为 `available_sources`，`strict validate` 传入从证据池按页面包根作用域统计的可用源路径数；`available_sources < 5` 时按可用数豁免）。**小作用域豁免只记录 `SourceExemption`，不再产出不可避免的 `sources_waived` warning**（ADR-012 §C）：否则每个小包都会被 strict 判失败，与生成门禁结论不一致；引用白名单、路径/行号与审计规则不变。
- 正文字数下限（按 Unicode 标量值计数）：**只统计必需章节内的文本**，H1/TOC/前言/附录不计入，且剔除渲染器占位段落（`待补充：<章节>。`），占位不能用来凑字数。有效下限由 `DocKind::min_chars_for_available_sources(available_sources)` 决定：可用源 ≥5（或未知）时保持原阈值；<5 时线性缩放（`max(min_chars * available / 5, 240)`，且不超过原阈值），大作用域阈值不降低。页面提示词声明的是**缩放后的实际数字**。
- **逐章最低内容（ADR-012 §D）**：每个必需章节去占位字符数必须 ≥ `max(40, 有效下限 / (必需章节数 * 4))`，否则 `contract_section_too_short`（blocking）。
- **占位占比（ADR-012 §D）**：必需章节内占位段落字符 / （必需章节正文 + 占位字符）> 25%（2500 bps）→ `contract_placeholder_ratio`（blocking）。计数只覆盖必需章节，剔除 H1/TOC/前言/`补充说明` 附录。
- 旧占位段落 warning `contract_placeholder_sections` 保留（名称与 detail 形状不变）；它仍进入 `validation.items`，但默认生成门禁现在会因上述两个 blocking code 扣留空壳页（`generate` 不再发布“章节齐全但大段待补充”的页面），`--strict` 继续 exit 6。
- `toc` block 存在，且渲染 TOC 与页面实际标题一致；
- 提供 `markdown`/`context` 时校验渲染出的 frontmatter。

错误码：`contract_missing_section / contract_missing_diagram / contract_diagram_without_evidence / contract_insufficient_sources / contract_too_short / contract_missing_toc / contract_toc_mismatch / contract_section_order / contract_unexpected_section / contract_appendix_misplaced / contract_section_too_short / contract_placeholder_ratio`；warning 码：`contract_placeholder_sections`。新 code 均为 blocking，并已接入 `api:session.is_page_contract_code`、`validation_code_category` 与 strict 诊断分类（`api:session` 仅 additive）。

### 5.3 `mw validate` 与 `--strict`

- 默认 `validate`：检查链接与 Mermaid；若页面带 frontmatter 则做 shape 校验（缺失不报错）；有 snapshot/evidence/可解析 IR 侧车时执行 `validate_references`，并对**带可解析 IR 侧车的内容页**复跑渲染引用审计 `validate_rendered_citations`（ADR-010 §F）；无法执行引用的页面标记 `unverified`（不谎称通过）。
- 审计 resolver 由页面形状推断：state schema v1 未记录 `--source-links` 原始策略，`@session.rendered_citation_errors_for_page` 对仅含裸 `path:Lstart-Lend` label 的页面用 `none`，对含 citation 形状链接的页面用与生成一致的 depth-aware `relative` 前缀；remote 链接与混合裸 label/链接形状 fail closed，按 mismatch 报告。无法解析的 IR 侧车返回空列表（该页已由 unverified/contract 路径处理）。
- `--strict` 额外要求：warnings 为 0、无 `unverified` 页面、内容页 frontmatter 形状合法、**每个有可解析 IR 侧车的内容页通过页面契约**。
- 页面契约的非阻断 warning 也纳入 strict：`@session.page_contract_warnings`（additive accessor，`page_contract_errors` 行为不变）返回占位段落等契约 warning，strict 将其与契约错误一同记为 `error: contract:` 并计 `error_pages`（exit 6）。因此 `generate` 不阻断、`--strict` 阻断的语义对占位页成立。
- strict 下 `DocKind` 由树路径确定性推导（`overview`→Overview、`modules/**`→Module、`architecture/**`→Architecture、`layers/flows/api/config/ops/testing/glossary/faq/coverage/index` 同步映射；旧扁平页回退 IR `page_id`：`overview`→Overview，其余→Module）。
- 诊断与退出码：默认与 strict 的引用审计失败均输出 `error: citation: <page>: <code> at <location>: <detail>`，计入 `error_pages`，JSON 汇总 `is_ok: false` / `error_pages`，并以 **exit 6** 结束；契约失败输出 `error: contract: <page>: <detail>`，strict frontmatter 输出 `error: frontmatter: <page>: <detail>`，strict 另有 `error: strict-warning:` 与 `error: strict: validation is unverified`。干净页 strict 与普通 validate 均 exit 0。4 个 `citation_*` code 经 `api:session.validation_code_category` 归类为 `citation`。
- 章节顺序/附录边界等新增契约 code 与既有契约错误走同一诊断路径。`SUMMARY.md`、`coverage.md`、`wiki.md` 与目录索引页不算内容页（跳过页面级校验与审计，但仍可出现在链接允许清单中）。
- 契约失败页的 `validation_items` 保留原文；strict validate 从 `.moonwiki/ir/` 侧车与重建的证据池计算可用源数。

### 5.4 渲染引用审计（ADR-010 §D）

冻结签名（`src/core/document/rendered_citations.mbt`）：

```moonbit
pub fn validate_rendered_citations(
  page : PageIr,
  markdown : String,
  evidence_pool : Array[@model.Evidence],
  resolver : LinkResolver,
) -> ValidationReport
```

- **输入语义**：`markdown` 是**实际渲染产物**（完整页面或仅正文片段），从不重新渲染后互证；`page` 为模板化 IR；`evidence_pool` 为页面证据白名单；`resolver` 与渲染一致。纯函数、确定性、无 fs/网络/时钟/env；errors 按“token 扫描顺序 → block 顺序 → 全局覆盖 → 泄漏扫描”稳定追加，warnings 恒为空、`source_exemption` 恒为 `None`。
- **期望独立推导**：对 IR `cited_evidence_ids()` 去重的每个 id，由 `evidence_pool` 证据坐标直接推导期望 label `path:Lstart-Lend` 与 anchor `#Lstart-Lend`，由 `resolver.resolve` 推导期望 href（`none` 无 href）；不把渲染器输出当作期望。
- **逐 token**：扫描非围栏/非 frontmatter 行中的链接 token 与 `none` 模式的裸 `path:Lx-Ly`。缺行号/缺 anchor（如 `[path](../path)`、`[path:L1-L2](../path)`、`[path](../path#L1-L2)`、relative/remote 下裸 label）→ `citation_line_missing`；与任一期望完全一致（relative/remote 要求 label+href，none 要求裸 label）→ 有效；其余（错行号、错 anchor、label/anchor 不一致、错路径、resolver 之外 href、伪造引用含池内未 IR 引用的带行号来源）→ `citation_mismatch`；重复出现的有效引用合法。
- **逐 block 可见性**：按 IR 顺序定位每个 evidence-bearing block 的渲染位置（claim/callout 行内后缀；mermaid/table/code/list 原块后的来源行；citation 的来源行），要求该 block 的每个 `evidence_ids` 在该位置都有引用 token；缺失 → `citation_missing`；有 token 但行号/anchor 错由 token 扫描报 `citation_line_missing` / `citation_mismatch`（不重复归缺）。同一 block 重复 id 共享一个可见来源。
- **全局覆盖**：每个 IR 引用在渲染产物中至少出现一次；未被任何 token/block 覆盖的期望 → `citation_missing`。
- **泄漏扫描**：去除 frontmatter、围栏代码内容与合法链接目标后，扫描 IR/池 evidence id 与 `#L<digit>` 形状文本；命中 → `citation_id_leaked`（`location` 如 `markdown:leak[<id>]` / `markdown:leak[#L12-L18]`）。
- **忽略项**：frontmatter；围栏代码内容（字面量）；普通导航链接（非引用形状且 label/target 路径都不是 IR 引用的证据路径，如 `[Overview](overview/overview.md)`、`SUMMARY.md` 链接、池内但未被 IR 引用的无行号裸路径链接 `[src/c.mbt](src/c.mbt)`）；合法页首/节末来源重复。带 `:L` 或 `#L` 的链接一律视为引用形状，不能被当作导航忽略。
- **4 个 code（全部 `Blocking`，`to_string()` 拼写冻结）**：`citation_missing` / `citation_line_missing` / `citation_mismatch` / `citation_id_leaked`；`location` 使用稳定定位（`markdown:citation[<label>]`、`blocks[i].evidence_ids[j]`、`markdown:leak[...]`），`detail` 指出期望 `path:Lstart-Lend` 与实际引用/缺行号/裸 id 类别，不回声模型正文。
- **与 references 的关系**：审计**不替代** `validate_references`，两者在生成门禁与 validate 均执行；审计失败并入报告 `references` 类别，但保留 `citation_*` code。
- **测试**：L0 见 `rendered_citations_test.mbt`、`rendered_citations_modes_test.mbt`、`rendered_citations_extended_test.mbt`（含 relative/remote/none 三模式、4 个 code 负例、frontmatter/围栏/导航/池内未 IR 引用忽略、重复引用、篡改定位）；端到端见 §5.1/§5.3 与验收夹具（`scripts/testdata/citation_acceptance/`）。

### 5.5 模型输出预算与截断诊断（ADR-012 §A）

- `build_model_request` 为每次页面请求写入 `ModelRequest.max_output_tokens`：`core/document/page_output_token_budget(doc_kind, evidence_chars)` 按 DocKind 基线 + `evidence_chars / 8` 计算并夹到 `[1024, 16384]`；`GenerateOptions.max_output_tokens`（CLI `--max-output-tokens`，默认 0=自动）可覆盖，正值再夹到 `[256, 16384]`。**自动派生**值再与注入的 `ModelCapabilities.max_output_tokens` 取 `min`（`>0` 时是 provider 硬上限，`0` 表示未声明），避免 Architecture 等大证据页请求 16384 触发 provider 400；provider 上限低于产品下限时派生值仍以 provider 为准。显式 `--max-output-tokens` 属可信 CLI 输入，只受产品上限约束，不被保守声明的 capability 占位值（OpenAI 兼容默认 2048）静默降级。冻结 `api:spi@v2` 不变。
- 消费 `ModelResponse.finish_reason()`：`FinishReason::Length` **一律扣留**，reason 固定为 additive 的 `truncated-output`（即使截断前缀恰好可解析也不发布半页）；非截断非法 JSON 仍是既有 `malformed-json`。两者都写占位、不写 IR 侧车，报告/warning 可区分。
- 预算账本语义不变：每次尝试前 `BudgetLedger.reserve`、结束 `settle`/`cancel`；本项只改请求参数与扣留分类。
- 页面提示词显式禁止正文出现裸 evidence id、`#L12-L18` 锚点形状或 `path:L1-L2` 引用形状，要求用自然语言描述行号；不改变 ADR-010 审计的明文扫描与 4 个 blocking code。

## 6. 产物与报告扩展

目录与契约以 [product-spec.md](product-spec.md) §5/§8 和 [system-architecture.md](system-architecture.md) §5.6 为基线，现行实现追加：

| 产物 | 现行要点 |
|---|---|
| 页面与导航 | 树路径页面、嵌套 `SUMMARY.md`、目录索引页、`--single-file` 的 `wiki.md`（`## Contents`）；页面正文只来自 PageJson 模板 → 渲染 → 审计通过的产物，无 Markdown 直出分支 |
| `report.json` | additive：`pages.page_outcomes`、`pages.evidence`（有证据时）、`warning_groups`（类别×计数×最多 3 条样例）、`sensitive_scan`（聚合+分级+files；未扫描时为 `null`）、`package_visibility`、`citation_quality`（distinct sources / 引用有效与悬空 / 源码引用占比 / 图来源覆盖率，比率用 basis points）、`validation.contract`、`not_run`（成功页 `[]`；审计错误并入 `references` 类别且保留 `citation_*` code）、`coverage.documented` |
| `coverage.md` / `coverage.json` | `eligible / skipped / indexed / analyzed / documented / uncovered` 分开统计；`documented` 为被页面接受 evidence 引用的 eligible 路径；`coverage.md` 只列未覆盖清单与原因，不倾倒全量文件；`coverage.json` 额外带 `package_visibility` |
| `.moonwiki/state.json` | schema v1：commit/snapshot/complete、plan/policy/prompt 版本（新 state 的 `prompt_version` 恒为 `page-json@1+citation-render@1`）、index_schema 与逐页 provenance（status、last_generated_hash/observed_hash、generation_fingerprint、pending_regeneration、deps 等）；发布事务最后提交的 terminal marker；旧 state 仅用于升级识别 |
| `.moonwiki/scope.json` | schema v1：scope mode、selected/deep/thin/excluded 包与排除原因、规划优先级代理 scores、`budget_pages`、`contracted`（不含 `package_visibility`，后者在 `report.json` 与 `coverage.json`） |
| `.moonwiki/ir/<...>.json` | 模板化后的 PageIr 侧车，供 `mw validate` / `--strict` 复核引用与契约 |
| `.moonwiki/index/` | 仅 `chunks.jsonl` + `manifest.json`（无预构建倒排索引；BM25 在 `search` 时内存重建） |

所有 JSON 使用 UTF-8、LF、稳定键序与稳定集合顺序；`generated_at` 为确定性占位 `1970-01-01T00:00:00Z`，`phases` 耗时计数为确定性 0（真实耗时只进终端/事件，不进产物）。

**旧 state 升级与 `--force` 门（ADR-010 §G）**：

- 旧协议 state（`prompt_version` 为 `page-json@1` 或 `markdown-fallback@1`）不再被静默沿用：所有页面的当前 generation fingerprint 与旧记录不同。
- 无人工修改：`generate` 与 `update` 均告警（同时给出旧 token 与新 token）并全量重生成，新 state 写 `page-json@1+citation-render@1`。
- 存在人工修改的旧协议页：`generate` / `update` 持久化路径在模型调用与写产物前以 **exit 2** 拒绝，要求 `--force`；人工页面内容与旧 state 原样保留。传 `--force` 后重生成并写新 token。
- 旧协议识别只用于升级；新生成不可能再写出 `page-json@1` 或 `markdown-fallback@1`。`--output-format markdown` 的旧“不核验/not_run”语义与报告字段不再出现在任何新产物中。

## 7. 代码地图

| 变更主题 | 主要位置 |
|---|---|
| PagePlan、DocKind 映射、树链接、thin/visibility | `src/core/plan/{types,plan,pages}.mbt` |
| DocKind 规划信号（Layer/Flow/Api + 7 类文档信号页） | `src/core/plan/signals.mbt` |
| DocKind、契约阈值/校验器、输出预算 | `src/core/document/{page_contract,output_budget,validation,error}.mbt` |
| L4 离线基准、指标与阈值 | `src/eval/{benchmark,main}.mbt`、`scripts/testdata/l4_benchmark/**` |
| 页面模板、IR 解析/渲染/序列化 | `src/core/document/{page_template,ir,parse,render,json,page_ir_json}.mbt` |
| 渲染引用契约、产物级审计与 4 个 `citation_*` code | `src/core/document/{rendered_citations,validation,render,output_format}.mbt` |
| 引用与链接策略 | `src/core/document/{links,references}.mbt` |
| frontmatter / Mermaid 校验与修复 | `core/document/{frontmatter_validation,mermaid}.mbt`、`app/usecases/generate.mbt` |
| 角色分类与依赖图 | `core/graph/{role,package_path,manifest,dependency,diagram}.mbt` |
| 证据上下文、排序、敏感扫描 | `app/usecases/{generate,pipeline}.mbt`、`core/context/{safety,evidence_table,prompt}.mbt`、`core/retrieval/*` |
| 生成/更新编排与两阶段合成 | `app/usecases/{generate,update}.mbt` |
| 校验与报告指标 | `app/usecases/validate.mbt`、`app/usecases/{generate,update}.mbt`（`process_page_output` 审计门禁）、`core/reporting/{report,validation,coverage,metrics}.mbt` |
| CLI 深度、树布局、发布事务、旧 state `--force` 门 | `cli/{commands,output_path,artifacts,persist,assembly}.mbt` |
| validate 审计 accessor、resolver 推断、协议/指纹 | `api/session/{accessors,state}.mbt`、`app/usecases/update.mbt` |

已知边界与未验证项统一维护在 [project-status.md](project-status.md)，本文不重复维护两份清单。
