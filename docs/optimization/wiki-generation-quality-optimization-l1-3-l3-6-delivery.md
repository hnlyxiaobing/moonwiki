# mw generate 文档质量优化 — L1-3～L3-6 中断批次交付记录（含本轮收口）

- 日期：2026-12-15
- 代码基线：`3a8b310` + 未提交工作区改动（承接 Phase 0、L2-1、L1-1/L1-2、L2-2/L2-3、L3-1/L3-2）
- 性质：中断批次（16:21–17:10）实施记录 + 本轮收口增量（Task A 格式化/门禁、Task B 文档、Task C `--out` 深度、Task D 页面契约门禁）
- 关联文档：[wiki-generation-quality-optimization-report.md](wiki-generation-quality-optimization-report.md)、[L3-1/L3-2 交付](wiki-generation-quality-optimization-l3-1-l3-2-delivery.md)、[L2-2/L2-3 交付](wiki-generation-quality-optimization-l2-2-l2-3-delivery.md)
- 最终门禁（隔离 TEMP）：`moon fmt --check` PASS、`moon check --deny-warn` PASS、`moon test` **1694 passed, 0 failed**（本轮入口基线 1686 + 新增 8 项）、`moon run scripts/gate.mbtx` **PASS**、`moon run scripts/audit_deps.mbtx` **24 packages / 0 violations**

## 1. 中断批次落地清单（L1-3～L3-6、P-30/P-36）

| 项 | 状态 | 实际落地内容与代码/测试证据 | 明确边界 |
|---|---|---|---|
| L1-3 DocKind | 已完成 | `core/document/page_contract.mbt` 定义 13 种 `DocKind`（Overview/Architecture/Layer/Module/Flow/Api/Config/Ops/Testing/Glossary/Faq/Coverage/Index），含 `to_string`/`required_sections`/`min_chars`/`min_diagrams`/`min_sources`；`core/plan/types.mbt`/`plan.mbt` 的 `PagePlan` 新增 `doc_kind`/`parent_id`/`children`/`section_path`；`build_page_plan` 映射根为 `Overview`、`Architecture` 页为 `Architecture`、其余为 `Module`。回归：`core/plan/tree_test.mbt`（`tree: page plans carry path-style ids...`）、`page_contract_test.mbt`。 | 规划器仅产出 Overview/Architecture/Module；Flow/Api/Config/Ops/Testing/Glossary/Faq/Coverage/Index 仅枚举/契约/模板就绪，尚未由规划器生成（本轮范围外）。 |
| L1-4 文档树 | 已完成 | 路径式 tree id：`overview`、`architecture/<root>`、`modules/<root>`；`attach_tree_links` 按包路径前缀确定最近祖先并生成确定性 `children`；产物按 `<out>/<tree_id>/<leaf>.md` 写盘，`SUMMARY.md` 按树嵌套，中间目录生成同名目录索引页（`<!-- moonwiki:directory-index -->`）；PageIr sidecar 镜像树路径（`.moonwiki/ir/<tree_id>/<leaf>.json`）。回归：`core/plan/tree_test.mbt`、`cli/tree_layout_test.mbt`（`nested tree layout writes tree paths and nested SUMMARY`）。 | 页面 ID/落盘布局从扁平 `NN-slug.md` 变为树路径属破坏性布局变更；旧扁平 `wiki/` 产物不自动清理（本轮范围外），`published_page_path` 兼容读取旧扁平文件用于手工修改迁移。 |
| L1-5 页面模板与契约 | 已完成 | `core/document/page_template.mbt`：`apply_page_template` 保证 H1、`Toc`、DocKind 必需章节（缺失追加 `待补充：<section>` 占位段落）以及需图类型的兜底 Mermaid 骨架（带 evidence id）；`render_contract_check` 复用契约校验。生成/更新 PageJson 分支在渲染前统一套用模板；契约校验已进入门禁（见 §3 任务 D）。回归：`page_template_test.mbt`、`page_contract_test.mbt`。 | 模型省略章节时模板会自动补占位段落而不是拒绝该页；当前门禁依赖字数下限拦截极短页，若模型正文足够长但章节全靠占位仍可能通过（真实模型占位率未度量，属后续契约增强）。 |
| L1-6 分层摘要（两阶段） | 已完成 | `generate.mbt` `synthesis_rank`（Module/Layer=0、Architecture=1、Overview=2）仅对已就绪节点重排，DAG 不因失败模块阻塞架构页；`module_page_summary` 从已接受页面提取最多 3 行/240 字符确定性摘要；`phase_context_for_page` 向 Architecture 注入模块摘要+依赖边、向 Overview 注入模块/架构摘要+依赖边；`generate` 与 `update`/`update_incremental` 均接入。回归：`app/usecases/synthesis_test.mbt` 2 项（overview 收到模块摘要与边；Architecture 在 Module 之后生成并看到摘要）。 | 架构页仅在规划出 `Architecture` DocKind 时产生；根清单仓库的根包在 `build_page_plan` 固定映射为 `Overview`，因此这类仓库不产出独立 Architecture 页（本轮未改产品映射）。 |
| L1-7 role 分类 | 已完成 | `core/graph/role.mbt` 新增 8 类 `Role`（product/test/fixture/generated/archive/tooling/config/doc）与 `classify_path_role`/`classify_package_role`/`is_role_evidence_allowed`/`is_role_page_topic`；`plan.mbt` 对非 product 的 manifest 包不生成页面并记录 `package role ... does not produce module pages (L1-7)`；`core/graph/package_path.mbt` 的 `is_skipped_evidence_path` 改用 role：test 目录/测试文件可作证据，fixture/generated/archive 仍排除。回归：`core/graph/role_test.mbt` 3 项、`package_path_test.mbt`。 | role 为路径启发式，不消费 `.moonwiki.toml` 角色语义开关（本轮范围外）；`_wbtest.mbt`/部分生成物仍归 `Source`/`Other`（既有未决项）。 |
| L1-8 薄包合并与 `max_deep_packages` | 部分完成 | `plan.mbt`：非根 Manifest 包且直接归属 eligible 文件 ≤1、字节 ≤4 KiB、非 Architecture/Entry 判为 thin，不单独建页、记录 `thin` 与 `exclude reason`（并入最近祖先页）；`max_deep_packages` 真正参与规划，超过深度上限的包不建页并给出原因；`package_visibility` 将 thin 计入可见性。回归：`tree_test.mbt`（thin 合并 + 100% 可见性）、`plan_test.mbt`（`max_deep_packages excludes packages deeper than the cap`）。 | **厚包拆分未实现**（大包仍一包一页，仅受 `--max-pages`/自动上限约束）；thin 判定阈值固定为 1 文件/4 KiB，未做符号数阈值与配置化。 |
| L2-4 frontmatter 系统注入 | 已完成 | 渲染器 `RenderContext::render_frontmatter` 固定输出 9 字段（title/slug/order/generated_at/commit/model/language/confidence/sources），`sources` 取自实际接受 evidence id 去重排序；模型无法提供/覆盖；`validate_rendered_frontmatter`/`_shape`/`_if_present_shape` 校验缺失、畸形、字段类型/取值、系统覆盖、未知字段、sources 规范顺序。回归：`core/document/frontmatter_validation_test.mbt`（本批新增 8 项，含混合大小写路径 canonical 排序回归）。 | 显式 `--output-format markdown` 降级页仍无 frontmatter（协议明确降级，`frontmatter`/`contract`/`references` 记 `not_run`）。 |
| L2-5 结构数据驱动图表 | 部分完成 | `core/graph/diagram.mbt` 提供确定性 `package_dependency_diagram`/`layer_flow_diagram`/`package_file_diagram`（标签清洗、受 `parse_mermaid` 校验、节点/文件上限）；`generate.mbt` `structure_diagram_for_page` 按 DocKind 选择骨架并在模板缺图时作为兜底图挂载（带 evidence id），不再依赖模型凭空画结构。回归：`core/graph/diagram_test.mbt` 3 项。 | 结构图仅作**兜底骨架**；模型自带合法 Mermaid 时仍保留模型图，未实现"图结构完全由系统生成、模型只填标签/分组"的强编排。 |
| L2-6 坏图修复与降级 | 已完成 | `generate.mbt` `repair_mermaid_blocks` 对渲染后 Markdown 的 Mermaid fence 做一次确定性规范化（去空行/修剪/补围栏），仍不合法则替换为 `> [Mermaid diagram omitted: <reason>]` 文本并产生 `mermaid diagram repaired/degraded ...` warning；PageJson 与 Markdown 分支均执行；`core/document/mermaid.mbt` `validate_markdown_mermaid` 做 fence 感知未闭合/受限语法校验。回归：`mermaid_test.mbt` 4 项、`generate_test.mbt`（`generate degrades invalid and unterminated Mermaid blocks with warnings`、`generate repairs an unterminated valid Mermaid block deterministically`）。 | **PageJson 页面中的坏 Mermaid 在 `PageIr::parse_json` 阶段即被拒绝，按 `malformed-json` 整页扣留**（不走单图降级）；修复/降级仅覆盖进入渲染后 Markdown 的坏块（如 Markdown 降级分支）。 |
| L2-7 目录与导航 | 已完成 | `Toc` block 由渲染器按实际标题确定性展开（`render_toc`），契约校验 TOC 与标题一致；`SUMMARY.md` 由 `artifacts.mbt` 按树嵌套（`render_summary`/`collect_summary_lines`），目录索引页补齐中间层级；单文件模式保留 `## Contents`；`page_title` 仍取页面首个 H1 原文。回归：`tree_layout_test.mbt` 嵌套导航/目录索引断言、`ir_extended_test.mbt` TOC 渲染。 | P-30 仅完成“扁平列表→嵌套树”和目录索引；H1 标题显示文本未做 slug/去反引号规范化（仍取原文）。 |
| L2-8 证据可见性 | 部分完成 | `core/retrieval/chunk.mbt` `Chunk::symbol`（文档取最内层标题，代码取首个声明行/首非空行）；`chunk_split.mbt` 默认策略触及行数上限时，长代码文件在符号边界回切分裂；`core/context/evidence_table.mbt` 证据元数据追加 `symbol=`，`prompt.mbt` 围栏头输出 `symbol=...`。回归：`evidence_symbol_test.mbt` 3 项。 | 仅代码文件在**默认策略行上限触发**时按符号边界切块；**长文档文件仍按固定 200 行/8 KiB 切块**（未按章节/符号边界），未做符号表/引用图抽取。 |
| L3-3 覆盖三层语义 | 已完成 | `core/reporting/coverage.mbt` 新增 `documented`（被页面实际接受 evidence 引用的 eligible 路径）及 `CoverageInput::with_documented`/`documented_paths`；report JSON `coverage.documented`/`documented_files`、`coverage.json`、`coverage.md` 输出 documented；`generate`/`update` 将 `processed.cited_sources` 注入 documented；`coverage.md` 仅列未覆盖文件与原因（不列 analyzed/skipped 全量）。回归：`coverage_test.mbt` 新增 3 项（documented 独立统计、非法路径拒绝、markdown 不倾倒全量文件）。 | documented 口径按页面引用集合统计，不含未生成页面的证据；真实 provider 产物的 documented 比例 `unverified`。 |
| L3-4 包可见性 | 已完成 | `core/plan/pages.mbt` `package_visibility` 统计 `(deep+thin)/recognized`、`percent_bps`/`is_complete`/`warning`；`generate`/`update` 把可见性警告加入 warnings 并在 `report.json` 写 additive `package_visibility` 对象；`coverage.json` 同样附带。回归：`tree_test.mbt` 可见性/缺失 doc kind 警告、`metrics_test.mbt` 序列化与 hash、`report_budget_test`/selfrun 相关断言。 | 默认 auto 页面上限下可见性可低于 100%（本轮实测默认 dry-run included 18/25 → 72% 并给出警告；`--max-pages 30` 时 25/25 无警告）；可见性是报告/警告指标，不阻断发布。 |
| L3-5 引用质量指标 | 已完成 | `core/reporting/metrics.mbt` 新增 `CitationPageMetrics`（distinct_sources、citations、valid、dangling、source_citations、diagrams、sourced_diagrams）与 `CitationQualitySummary`（valid/source/diagram 覆盖率 basis points）；`generate.mbt` `citation_metrics_of` 按全部携带 evidence_ids 的 block 计算并写入 `report.json` additive `citation_quality`（`generate`/`update` 均接）。回归：`metrics_test.mbt` 2 项。 | 仅报告指标，**不作为发布门禁阈值**；源码引用占比 ≥60% 未强制；真实模型页面指标 `unverified`。 |
| L3-6 产物降噪 | 已完成 | `core/reporting/report.mbt` 新增 `warning_category`/`WarningGroup`/`group_warnings` 与 report JSON additive `warning_groups`（类别×计数×最多 3 条样例，确定性排序），保留原始 `warnings` 数组兼容旧消费者；`coverage.md` 仅输出汇总、scope 排除原因、skipped 原因与未覆盖清单及原因（不列 analyzed/skipped/全部 eligible 文件名）。回归：`coverage_test.mbt`（markdown 不倾倒全量文件）、`metrics_test`/`report_test` 相关序列化。 | 原始 `warnings` 数组仍保留（体积未强制压缩）；warning 分类为文本启发式；未做真实大规模产物体积对比。 |
| P-30 SUMMARY | 部分完成 | 见 L1-4/L2-7：SUMMARY 由扁平列表改为树形嵌套、目录索引页自动生成、标题取首个 H1；`tree_layout_test.mbt` 断言嵌套缩进与链接。 | H1 标题原文显示，未做标题规范化/去格式符。 |
| P-36 用户提示词 | 已完成 | `generate.mbt` `build_model_request` 用户消息包含页面目标包、Page kind、include reason、两阶段合成上下文（按需）、输出协议与 `PAGE_IR_SCHEMA`、围栏证据；系统提示词区分 `PAGE_JSON_SYSTEM_PROMPT`（10 block/禁 HTML/链接/引用规则/≥5 源）与 Markdown 降级提示词；`build_page_context` 证据围栏携带 `id/path/lines/lang/symbol`。回归：`generate_test.mbt`（PageJson schema/prompt、sources 断言）、`ir_extended_test.mbt`、`synthesis_test.mbt`。 | 提示词质量/真实模型遵循度 `unverified`（开发期无真实模型调用）。 |

## 2. 事实纠正与文档冲突（以当前代码为准）

1. **L0-8 已完整闭环【S】【A】**：`core/context/safety.mbt` 实现 `SensitiveSeverity`（`private_key_block`/`access_token` → warn，`dotenv_field`/`high_entropy_string` → info）与 `aggregate_sensitive_findings` 按文件聚合；`app/usecases/pipeline.mbt` 将聚合结果写入 `SensitiveScanStats.warnings/files` 与报告 `sensitive_scan.files`/`severity{info,warn}`；警告从逐 finding 改为按文件聚合行。回归：`safety_test.mbt`、`sensitive_scan_test.mbt`。此前 Phase 0 交付“剩余按文件聚合/分级未做”为旧快照。
2. **callout 仅支持 `note/warning/inference`【S】**：`CalloutKind`、`parse.mbt`、`PAGE_IR_SCHEMA` 一致；L2-2/L2-3 交付文档中的 “info” 为笔误，无 `info` 变体。
3. **P-33 update 全量/增量均按页【S】**：`update.mbt` 完整路径 `build_page_contexts`（每页作用域）与增量路径 `build_page_context(...page_id...)` 均按页构建证据上下文；本轮未改变该事实，报告旧描述“仅增量按页”已过时。
4. **L3-2 契约在中断批次时仅告警，本轮已进入真实门禁【S】【A】**：见 §3 任务 D；中断批次结束时 `process_page_output` 仅把契约错误拼入 `output_warnings`，且 `mw validate --strict` 未调用契约；本轮改为 PageJson 生成阻断扣留 + strict validate exit 6。
5. **Architecture 页在根清单仓库不产出【S】**：`build_page_plan` 对 `root_str == ""` 固定 `DocKind::Overview`，即使 `PageKind::Architecture`；仓库只有根清单作为 architecture seed 时不会生成独立 Architecture 页（规划器映射留待下一轮产品裁决）。
6. **L2-7/L2-8 边界**：TOC/嵌套 SUMMARY/目录索引完成；长文档分块未按符号/章节切分，仅代码文件默认行上限触发时按符号边界回切；PageJson 坏 Mermaid 整页扣留而非单图降级。

## 3. 本轮收口增量（任务 A/C/D）

### 3.1 任务 A：格式化与门禁
- 对工作区运行 `moon fmt`，仅格式化预期未通过文件 `src/cli/artifacts.mbt`、`src/cli/tree_layout_test.mbt`（后者格式化后为本轮新增测试保留）。
- 最终实跑（隔离 TEMP）：
  - `moon fmt --check` → PASS（项目级、无路径参数）
  - `moon check --deny-warn` → PASS（仅既有包结构提示）
  - `moon test` → **1694 passed, 0 failed**（1686 + 新增 8 项）
  - `moon run scripts/gate.mbtx` → PASS（version sync、fmt、check、test、dependency audit；coverage ratchet SKIP）
  - `moon run scripts/audit_deps.mbtx` → `packages=24 violations=0`

### 3.2 任务 C：相对引用前缀由实际 `--out` 深度决定
- **单一深度规则**：`core/document/links.mbt` 新增纯函数 `relative_source_prefix(out_dir_depth, page_dir_depth)`，前缀为 `max(1, out + page)` 个 `../`；生成侧与 `mw validate` 均调用它（`api/session/accessors.mbt` 的 `relative_citation_hrefs_for_page`/`_at_depth` 复用同一 core 函数）。
- **选项传递**：`GenerateOptions` 新增 additive 字段 `output_dir_depth : Int32`（默认 1，兼容既有调用方；`UpdateOptions` 通过 `base` 继承，update 固定输出根 `wiki` → 深度 1）。`generate.mbt` `page_relative_prefix(options, page_plan)` 使用 `options.output_dir_depth + tree_id_depth(page_plan.tree_page_id())`；`generate`/`update` 完整与增量均走同一个 `process_page_output`。
- **CLI 注入**：`commands.mbt` `build_generate_options_for_source` 由 `validate_path_depth(f.out)` 计算并写入 `output_dir_depth`（规范化 `\` 与 `.` 段）；`run_validate` 由 `f.out` 深度 + 页面相对目录深度调用 `relative_citation_hrefs_for_page`，与生成对齐。
- **绝对/仓库外 `--out` 处理**：`cli/output_path.mbt` 新增 `resolve_output_target_for_source_links(raw_out, source_links)`；当解析结果为绝对/外部根（`workspace_root != "."`）且链接模式为默认/显式 `relative` 时，`run_generate_cli` 在快照/模型调用前以 exit 2 拒绝并给出可操作错误（改用仓库内相对 `--out`，或 `--source-links none|remote`）；`--source-links none/remote` 下绝对 `--out` 仍可解析使用。该行为已写入代码注释与本文档。
- **回归测试**：
  - `src/core/document/links_test.mbt`：`relative source prefix follows output and page directory depth`
  - `src/cli/output_path_test.mbt`：`nested relative --out depth keeps relative source links valid`、`absolute --out is refused with relative source links`
  - `src/cli/tree_layout_test.mbt`：`nested --out wiki/v2 renders depth-aware prefixes and strict validate passes`（`wiki/v2/modules/packages/a/a.md` 使用 `../../../../../`，`mw validate --out wiki/v2 --strict` exit 0）
  - 既有 `--out wiki` 树布局/自跑测试全部保留通过。

### 3.3 任务 D：页面契约进入真实门禁
- **生成门禁（PageJson）**：`process_page_output` 在模板/渲染/修复后调用 `validate_page_contract(ir, doc_kind, markdown~, context=render_context, evidence~, available_sources=usable)`；错误以新增 `reporting.ValidationCategory::Contract` 阻塞项写入 `validation_items`，`validation_ok` 纳入 `contract_report.is_ok()`；失败页走既有 `failed_validation_page` 扣留（占位、`model output withheld (validation-failed)` warning、保留 `validation_items`、不发布原正文、不写 IR sidecar）。`ProcessedPage`/`GeneratedPage` 新增 `contract_checked`，`validation_summary_from_pages` 统计并在未执行时把 `contract` 写入 `not_run`。`generate`、`update`（全量）、`update_incremental` 共用该函数与字段传播。
- **`mw validate --strict` 契约校验**：`api/session/accessors.mbt` 新增 `page_contract_errors(page_path, markdown, ir_json, evidence)`；doc_kind 由 `core/document/page_contract.mbt` 新增的确定性 `doc_kind_for_tree_path` 推导（`overview`→Overview、`modules/**`→Module、`architecture/**`→Architecture、`layers/flows/api/config/ops/testing/glossary/faq/coverage/index` 同步映射），旧扁平页回退 IR `page_id`（`overview`→Overview，其余→Module）。`run_validate` 在 `--strict` 下对每个有可解析 PageIr 侧车的内容页执行契约校验，失败输出 `error: contract: <page>: <detail>` 并计入 `error_pages`，`effective_ok=false` → exit 6。辅助文件（SUMMARY/coverage/wiki/目录索引）仍跳过内容页校验。
- **侧车一致性修复**：`core/document/page_ir_json.mbt` 新增确定性 `PageIr::to_json()`（往返测试 `page_ir_json_test.mbt`）；生成持久化的是**模板应用后的 IR**（`ir.to_json()`），因此 `validate --strict` 校验的是页面实际渲染所依据的 IR（含模板保证的章节/TOC/骨架图），不是模板前模型原始响应。
- **来源阈值与豁免**：`validate_page_contract` 新增可选 `available_sources` 参数（additive，默认不传仍要求 5 源）；生成侧传入页面**实际可引用的证据池去重源路径数**（≥5 时仍要求 5，<5 时按可用数要求，与既有 `SourcesWaived` 豁免语义一致）；strict validate 由证据池按页面包根作用域计算同口径可用源数。未降低 5 源标准，也未放宽任何阻塞项。
- **报告/JSON**：`ValidationCategory` 新增 `Contract`（`"contract"`，rank 5 类中最后），`ValidationSummary` 新增 `contract` 计数并计入 `total_errors`/`total_warnings`；`report.json validation` 增加 additive `"contract":{...}`；`api/session` 的 `validation_code_category` 原本已把 7 个 Contract 错误码映射为 `"contract"`。
- **既有测试夹具调整（均非删除断言/降低阈值）**：
  1. `generate_test.mbt` `protocol_json_page`/`protocol_json_extended_page` 增加 9000 字符填充段落以满足 Overview/Architecture/Module 字数下限；`protocol_multi_git` 的 `.ts` 夹具改为可被当前快照分块索引的 `.mbt`（原夹具在 FakeGit 下页面证据为空，无法满足“带来源图”契约）。
  2. `generate_test.mbt` `generate renders a PageIr JSON body into Markdown with frontmatter` 从单文件仓库改为 5 源协议夹具：单文件仓库在阻断契约下不可能满足 5 源；断言由 `sources: []`/`sources_waived` 调整为 frontmatter 含真实 cited sources 且 `validation_items` 为空；`sources_waived` 仍由 `references_test.mbt` 覆盖。
  3. `api/session/selfrun_test.mbt` `selfrun_json_page` 与 `cli/validate_l3_test.mbt` `vl3_json_page` 增加 9000 字符填充段落；小包页面通过上述可用源豁免满足契约（如 `src/mw` 仅 1 个可分块可用源）。
  4. `api/session/session_test.mbt` JSON 协议测试改为 6 文件夹具并复用同包 `SelfrunJsonModel`；`cli/publish_test.mbt` 默认 JSON 测试改为根清单 7 文件夹具 + 本地 `PubJsonModel`（从请求证据头动态引用 5 源并填充字数）。
  5. Markdown 降级 4 处 `not_run` 断言由 `["references","frontmatter"]` 更新为 `["references","frontmatter","contract"]`（新增 Contract 类别在无 IR 的 Markdown 协议下确实未执行）。
- **新增回归（8 项，1686 → 1694）**：
  - `generate_test.mbt`：`generate withholds a PageJson page that fails the page contract`（占位、validation-failed warning、`validation_items` 含 `contract_too_short` Error、不发布原正文、不写 IR、其余页仍发布）。
  - `validate_l3_test.mbt`：`validate --strict reports page contract failures with exit 6`（`error: contract:`/`missing required section`，exit 6，`is_ok:false`，`error_pages:1`）。
  - `tree_layout_test.mbt`：嵌套 `--out wiki/v2` 生成+strict validate 通过。
  - `output_path_test.mbt` 2 项、`core/document/links_test.mbt` 1 项、`page_contract_test.mbt` 1 项（tree path→DocKind 映射 + available_sources 豁免边界）、`page_ir_json_test.mbt` 1 项（10 种 block 序列化往返）。

## 4. 实跑观测（隔离 TEMP，离线）

| 命令 | 结果 |
|---|---|
| `moon fmt --check` | PASS |
| `moon check --deny-warn` | PASS（仅既有 3 条包结构提示） |
| `moon test` | 1694 passed, 0 failed |
| `moon run scripts/gate.mbtx` | PASS（version sync/fmt/check/test/dependency audit；coverage SKIP） |
| `moon run scripts/audit_deps.mbtx` | packages=24 violations=0 |
| `moon run src/mw -- generate . --dry-run --no-progress --max-pages 30 --json` | exit 0；eligible_files=715，pages_total=25，plan_total=25，plan_included=25，warnings=[] |
| `moon run src/mw -- generate . --out 'C:\Users\hnlyh\Downloads\moonwiki_repo' --dry-run --no-progress --json` | exit 2；stderr 输出绝对/外部 out 与 relative source links 冲突的可操作错误 |

## 5. 未完成、边界与未验证项

- **真实模型（provider）产物 `unverified`**：开发期无真实模型/外网调用；真实模型在 PageJson 下能否稳定产出满足契约的章节/图/5 源/字数、契约通过率是否为 100% 未验证，不得宣称已对齐 repowiki。
- **页面模板占位**：模型省略必需章节时模板会补 `待补充：...` 占位段落；当前契约以标题存在+字数下限判断，占位段落占比未单独检测。若需“占位即拒绝”需后续在 `core/document/page_contract.mbt` 增加占位检测并同步调整模板策略/夹具。
- **Architecture 页缺失**：根清单仓库（仅根为 architecture seed）因 `root == ""` 映射 Overview，不产出独立 Architecture 页；Flow/Api/Config/Ops/Testing/Glossary/Faq/Coverage/Index 规划器未实现。
- **L1-8 厚包拆分**：大包仍一包一页；thin 阈值固定 1 文件/4 KiB。
- **L2-5/L2-6/L2-8 边界**：结构图仅兜底；PageJson 坏 Mermaid 整页扣留（非单图降级）；长文档未按章节/符号切块。
- **绝对/外部 `--out`**：默认相对链接下按 exit 2 拒绝；`--source-links none/remote` 下允许使用，但 remote 产物独立 `mw validate` 仍不自动推导远程 base（既有边界）。
- **旧 `wiki/` 迁移清理**：仓库根旧扁平 `wiki/` 仍为历史产物（约 104KB，非当前代码产物），本轮未清理/迁移（范围外）；新布局运行不会删除旧扁平文件，需用户显式清理或重新生成。
- **源引用占比阈值、L4 rubric/support/benchmark、真实成本/延迟、`.moonwiki.toml` 角色语义开关、`core/inventory/*` 规则**：未在本轮处理。
- **覆盖率棘轮**：门禁未传 `--coverage-max`，SKIP，不宣称覆盖率数值。

## 6. 关键改动文件

- 中断批次新增：`core/document/page_contract.mbt`、`page_contract_test.mbt`、`page_template.mbt`、`page_template_test.mbt`、`core/graph/diagram.mbt`、`diagram_test.mbt`、`role.mbt`、`role_test.mbt`、`core/reporting/metrics.mbt`、`metrics_test.mbt`、`core/plan/tree_test.mbt`、`app/usecases/synthesis_test.mbt`、`core/retrieval/evidence_symbol_test.mbt`、`cli/tree_layout_test.mbt`、`cli/validate_l3_test.mbt`、`core/document/ir_extended_test.mbt`、`core/document/page_ir_json.mbt`（本轮）、`page_ir_json_test.mbt`（本轮）。
- 中断批次修改：`core/plan/{types,plan,pages,shrink,moon.pkg}.mbt`、`core/document/{ir,parse,render,links,references,mermaid,frontmatter_validation,validation,error,json,output_format}.mbt`、`core/context/{context_pack,evidence_table,prompt,safety}.mbt`、`core/graph/package_path.mbt`、`core/retrieval/{chunk,chunk_split}.mbt`、`core/reporting/{coverage,report}.mbt`、`app/usecases/{generate,update,validate,pipeline,dto}.mbt`、`api/session/accessors.mbt`、`cli/{args,artifacts,commands,fs,persist,project_config}.mbt`、若干测试与 `.mbti`。
- 本轮修改：`core/document/{links,page_contract,page_ir_json,validation,error,ir,parse,render,references,mermaid,frontmatter_validation,json,output_format}.mbt` 中的本轮涉及项为 `links.mbt`、`page_contract.mbt`、`page_ir_json.mbt`、`pkg.generated.mbti`；`core/reporting/{validation,report}.mbt`；`app/usecases/{dto,generate,update}.mbt`；`api/session/accessors.mbt`；`cli/{commands,output_path,assembly}.mbt`；`cli/{output_path_test,validate_l3_test,tree_layout_test,publish_test,artifacts}.mbt`；`app/usecases/generate_test.mbt`；`api/session/{session_test,selfrun_test}.mbt`；`core/document/{links_test,page_contract_test,page_ir_json_test}.mbt`；`core/reporting/pkg.generated.mbti`/`core/document/pkg.generated.mbti`/`api/session/pkg.generated.mbti`/`app/usecases/pkg.generated.mbti`/`cli/pkg.generated.mbti`（接口生成文件随构建更新）。

## 7. 回滚与下一步

- **回滚**：任务 C/D 改动集中在上述本轮文件；回退即可恢复 `--out` 深度硬编码假设与 advisory 契约（不涉及 `state.json` schema/持久化迁移）。note：回滚后已生成的模板化 IR 侧车仍可被旧 parse 读取。
- **下一步（按优先级）**：
  1. 真实 provider 固定基准实测页面契约通过率/真实质量/成本（L4-1/L4-2，报告 §7/§11）。
  2. 补齐 PageJson 下占位段落检测/章节内容最低要求（如需关闭“模型长文+模板占位”通道）与 Architecture/其余 DocKind 规划器（产品/规格裁决后）。
  3. L1-8 厚包按子目录/符号簇拆页；P-22/P-23/P-27 清单/配置过滤；P-32 页面种类；`[quality]` 假绿灯消费（coverage_warn_below 已消费，require_citations/require_mermaid_check 已消费于校验分支）；L4 评测。
  4. 清理/迁移仓库根旧扁平 `wiki/` 产物（需用户确认）。
