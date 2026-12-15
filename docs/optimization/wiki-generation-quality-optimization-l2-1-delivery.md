# mw generate 文档质量优化 — L2-1（默认 JSON PageIr）交付记录

- 日期：2026-12-15
- 代码基线：`42c7f91` + 未提交工作区改动（承接 Phase 0 止血闭环）
- 性质：实施与验证记录（L2-1 默认 JSON PageIr、显式 Markdown 降级、协议一致的状态/指纹）
- 关联文档：[wiki-generation-quality-optimization-report.md](wiki-generation-quality-optimization-report.md)（问题清单与验收基线）、[wiki-generation-quality-optimization-phase0-delivery.md](wiki-generation-quality-optimization-phase0-delivery.md)（Phase 0 交付）
- 门禁（隔离 TEMP）：`moon fmt --check`、`moon check --deny-warn`、`moon test`、`moon run scripts/gate.mbtx` 全部 **PASS**；`moon test` **1606 passed**（Phase 0 基线 1590 + 本闭环新增 16 项）；覆盖率棘轮因未传 `--coverage-max` 保持 SKIP。

## 1. 本闭环解决的问题与状态

| 项 | 状态 | 交付内容与证据 |
|---|---|---|
| L2-1 默认输出 JSON PageIr | 已完成 | `core/document` 新增 `OutputFormat`（默认 `PageJson`，`protocol_version="page-json@1"`；显式 `Markdown` 为 `markdown-fallback@1`）与 `PAGE_IR_SCHEMA`（`src/core/document/output_format.mbt:10,42,54`）。`generate` 默认按严格 PageIr 协议构造请求：`ModelRequest.schema = Some(PAGE_IR_SCHEMA)`，系统提示为 `PAGE_JSON_SYSTEM_PROMPT`（含 strict JSON 规则），用户提示声明 `strict PageIr JSON only` 并附带 schema 文本；响应经 `PageIr::parse_json` 严格解析、证据白名单校验后渲染为 Markdown（系统注入 frontmatter + 解析后的 `sources`），绝不发布原始 JSON。回归：`generate default options select strict PageJson protocol`、`generate default PageJson sends schema and cites five page-scoped sources`、`default JSON generate sends schema and records page-json state protocol`、`default generate publishes PageJson state and renders JSON pages without fallback warning`、`offline JSON self-run cites five distinct selected sources and checks references`。【S】【A】 |
| 坏输出默认扣留 | 已完成 | `process_page_output` 对 PageJson 返回 `malformed-json` / `invalid-references` 等明确原因，`output_withhold_reason` 将非安全/不合规响应扣留并以占位页 + 报告 warning 暴露，不再静默发布 Markdown 回退。回归：`generate PageJson withholds malformed or forged responses by default`（畸形 Markdown 与伪造 evidence id 两分支）。【S】【A】 |
| Markdown 仅作显式降级 | 已完成 | 只有 `--output-format markdown` / `with_output_format(..., "markdown")` 走 `OutputFormat::Markdown`：请求不带 schema，输出强制附带 warning `output format markdown fallback: PageIr JSON disabled; references are not machine-verified`，`report.output_format=Markdown`，页面 `references_checked=false`，报告的 `validation.not_run` 包含 `references`。回归：`generate explicit Markdown fallback warns and marks references not_run`、`the offline generate publish writes a readable schema-v1 state as its marker`（断言 stderr warning 与 state `prompt_version=markdown-fallback@1`）、`real generate publishes a canonical state file alongside the report and index`（同断言落盘 state）。【S】【A】 |
| P-38 / §8.7 `prompt_version` 假绿灯 | 已完成 | `update` 新增协议感知的 `page_protocol_version_for` / `page_generation_fingerprint_for` / `generation_policy_hash_for`（`src/app/usecases/update.mbt:857,866,945`）；`api/session/state.mbt` 的 `prompt_version`、`generation_policy_hash`、`generation_fingerprint` 与实际输出协议一致（默认 `page-json@1`，显式降级 `markdown-fallback@1`）。回归：`output format is part of protocol and fingerprint identity`、`default JSON generate sends schema and records page-json state protocol`、`state_test.mbt` 的 Markdown 协议断言、CLI 默认 JSON / Markdown state 落盘断言。【S】【A】 |
| 页面作用域引用与来源数 | 已完成 | `validate_references_with_available_sources` 按页面可用源数做 `SourceExemption`（`available_sources < 5` 时 `sources_waived` 而非 `InsufficientSources`）；`build_page_context` 在 BM25+结构排序后由 `ensure_source_diversity` 以 `min(5, available_sources)` 为目标补足不同路径证据，且只对选中证据做敏感扫描。回归：`page-scoped reference validation waives from the page scope, not the global snapshot`、`page-scoped reference validation accepts five distinct paths in the page scope`、真实仓库自跑 JSON 回归 `offline JSON self-run cites five distinct selected sources and checks references`（根页上下文至少 5 个不同源路径、引用 5 个、frontmatter 含对应路径）。【S】【A】 |
| CLI/api 入口 | 已完成 | `api:session@v2` additive：`with_output_format`（`src/api/session/accessors.mbt:540`）与 `OutputFormat` 再导出；CLI `generate` / `update` 新增 `--output-format <json|markdown>`，默认 `json`，未知取值按参数错误 exit 2。回归：`parse: generate applies defaults and flags` / `parse: update parses --snapshot and --model` 默认 `json` 断言、`parse: --output-format is carried for generate and update`、`generate rejects an unknown --output-format with exit 2`、`with_output_format parses json and markdown and rejects unknown`。【S】【A】 |
| §8.7 相关假绿灯 | 已消除（本闭环范围） | 校验四项不再全 0 假绿（Phase 0：真实计数 + `not_run`）；`uncovered` 语义独立（Phase 0）；`prompt_version` 与实际协议一致（本闭环）；`tool_version` 为真实版本（Phase 0）；`commit_reason` 显式说明（Phase 0）。`[quality]` 开关、`thin_packages` 硬编码、页数阈值告警仍按原报告留待 L1/L3。【S】 |

## 2. 关键架构决策与红线继承

- **默认严格协议，降级显式且诚实**：默认输出为严格 PageIr JSON；Markdown 保留为逃生舱，但必须显式选择、产生强制 warning、标记 `references_checked=false` 且报告 `not_run`，避免“看起来校验通过”的假绿。
- **不新增冻结契约变更**：`api:spi@v2` 未改；`api:session@v2` 仅 additive（新增 `OutputFormat` 再导出与 `with_output_format`）；`docs/tasks/**` 只读未改。
- **红线保留**：`evidence_id` 白名单映射未变，模型不能自造路径/行号/链接；凭据不进入 URL/argv/日志/缓存；模型调用前 `BudgetLedger.reserve`、结束后 `settle`；provider 不自重试；`plan_hash` / `generation_fingerprint` 保持确定性（协议版本进入身份但无时间戳/run_id/成本）；`core/**` 保持纯函数；开发期未调用真实模型或外部网络。
- **状态文件兼容**：`.moonwiki/state.json` schema v1 不升版，仅 `prompt_version` / 指纹输入随输出协议变化；既有显式 Markdown 流程语义由 `markdown-fallback@1` 如实记录。

## 3. 验证与实测（【A】/【S】）

### 3.1 测试与门禁

| 检查 | 结果 |
|---|---|
| `moon fmt --check` | PASS |
| `moon check --deny-warn` | PASS（仅既有 moonc 包结构提示 warning，非本闭环引入） |
| `moon test`（隔离 TEMP） | **1606 passed, 0 failed** |
| `moon run scripts/gate.mbtx`（隔离 TEMP） | **PASS**（version sync、fmt、check、test、dependency audit；coverage ratchet SKIP） |

新增/加强回归 16 项：core/document 3（协议解析/schema）+ 2（页面作用域引用）；app/usecases 5（默认协议、五源引用、坏输出扣留、Markdown 降级告警、协议身份）；api/session 3（`with_output_format`、默认 JSON state 协议、真实仓库 JSON 自跑）；cli 3（输出格式解析、未知格式 exit 2、默认 JSON 发布状态与渲染）。

### 3.2 moonwiki 自身离线自跑与 repowiki 同口径对比

开发期禁止真实模型 API/外网，因此仍使用真实 `GitCliAccess` 本仓库快照 + 离线 `RecordingModelProvider` 走完整 `Session::generate`；真实 provider 页面内容质量继续标 `unverified`。

| 指标 | Phase 0 旧自跑（Markdown 回退）【A】 | L2-1 自跑（默认 PageJson）【A】 | `.qoder/repowiki` 目标【A】 |
|---|---:|---:|---:|
| CLI dry-run 计划页数 | 1（仅 `overview`，夹具页 0） | 1（仅 `overview`，夹具页 0；`moon run src/mw -- generate . --dry-run --no-progress --json` 实测 `eligible_files=709, pages_total=1, plan_included=1`） | 135 篇 `zh/content/**/*.md` |
| 文档树深度 | 1 | 1（L1 前仍未建树） | `zh/content` 下最大 4 层 |
| 根页选中不同源路径 | 4（无 docs/README） | 至少 5（自跑回归断言 `bindings.length() >= 5`；前 5 个被 PageIr claim 引用并进入 frontmatter `sources`） | 256 个不同源文件 |
| 引用是否机器校验 | 否（`not_run=["references","mermaid","frontmatter"]`） | 是（`not_run=["mermaid","frontmatter"]`，references 运行且 0 错 0 警） | 10,175 `file://` 链接（8,653 带行号） |
| 坏输出处理 | Markdown 原样发布 | 默认严格解析，畸形 JSON/伪造引用被扣留并在报告暴露 | — |
| 覆盖语义 | `eligible=709, skipped=80, indexed=629, analyzed=4, uncovered=625`（未覆盖带原因） | 同语义；自跑 JSON 实测 `analyzed >= 5`（被首 5 个源引用覆盖） | — |
| state `prompt_version` | `page-json@1`（假绿，实际走 Markdown） | PageJson：`page-json@1`；显式 Markdown：`markdown-fallback@1` | — |

结论：L2-1 关闭的是“默认输出协议与真实校验/状态标签”这一总开关，**不改变页面数量与文档树形态**（仍 1 页 vs repowiki 135 页）；真实模型正文、mermaid 图、行号级源码链接尚未落地，不得据此宣称与 repowiki 形态或质量对齐。下一步按关键路径进入 L1-1/L1-2。

## 4. 对既有结论的纠正与覆盖

1. **L0-8 扫描顺序（纠正 Phase 0 交付与报告 P-40 的“当前仍扫描全量”）**：基线 `42c7f91` 的 `build_context_pack_checked_for` 在 `select` 之前对全量 scoped `EvidenceTable` 调用 `sanitize_evidence_table`（`git show HEAD:src/app/usecases/generate.mbt` 约 802/805 行）；当前工作区 `build_page_context` 已改为先 `select` + `ensure_source_diversity`，仅对 `selected_table` 做敏感扫描（`src/app/usecases/generate.mbt:1246-1250`）【S】。因此“扫描移至 top-K 之后”在基线成立、在当前工作区已成立；L0-8 剩余仅为 finding 分级与按文件聚合维度（当前报告已按 kind 聚合计数、无逐 finding warning）【S】。
2. **根页证据多样性缺口（纠正 Phase 0 交付 §4）**：Phase 0 时根页仅 4 个不同路径、默认 JSON 会触发 `InsufficientSources`；当前 `ensure_source_diversity` 在 `min(5, available_sources)` 目标下补足不同路径证据，真实仓库离线自跑已断言至少 5 个不同路径被引用且 `sources` 注入 frontmatter、validation 0 错 0 警【S】【A】。Phase 0 交付 §4 中该缺口为历史快照，已由本闭环取代。
3. **`prompt_version` 假绿灯**：原报告 §8.7 与 P-38 指出的“提示词/请求走 Markdown 但 state 写 `page-json@1`”已消除【S】【A】；显式 Markdown 降级改为写入 `markdown-fallback@1` 并强制 warning。
4. **校验覆盖范围**：默认 PageJson 下引用在 `validate_references_with_available_sources` 真实执行，报告 `references` 不再进入 `not_run`；`mermaid`/`frontmatter` 校验器仍留待后续阶段，继续在 `not_run` 中如实列示【S】。

## 5. 未验证与已知边界

- **真实 provider 正文质量未验证**：开发期禁真实模型/外网，未运行带真实 provider 的持久化 `mw generate`；JSON 自跑使用假响应验证协议、证据映射、frontmatter 与校验管线，不证明真实模型能稳定产出高质量 PageIr 内容（`unverified`）。
- **形态指标仍远离 repowiki**：计划页数 1、树深度 1、无 mermaid/表格/行号链接；这些属 L1/L2-2/L2-3 范围，未在本闭环实现。
- **敏感告警分级/按文件聚合未做**：L0-8 的严重级别分级仍待后续；当前已有按 kind 聚合的 `sensitive_scan` 摘要。
- **覆盖率棘轮**：未传 `--coverage-max`，门禁 SKIP，未宣称覆盖率数值。
- **既有空白检查**：`references` 校验未覆盖 `mermaid`/`frontmatter`（明确列在 `not_run`）；`SourceExemption` 在页面可用源 `<5` 时给出 `sources_waived` warning，属诚实豁免而非伪造引用。

## 6. 回滚与下一步

- **回滚策略**：本闭环改动集中在 `OutputFormat`/提示词选择/状态协议与 CLI flag；若需回退，可移除 `--output-format` 默认切换并恢复 Markdown 默认，同时保留 Phase 0 的报告/覆盖/证据修复；`api:spi@v2` 与 state schema v1 无破坏性变更。
- **下一步**：**L1-1/L1-2 已在后续闭环完成**（见 [L1-1/L1-2 交付记录](wiki-generation-quality-optimization-l1-1-l2-delivery.md)）：`ManifestKind::MoonPkg` 识别 `moon.pkg` 包根并同步 `docs/product-spec.md` §5.6 清单增量；依赖解析按真实语法 `import { "module/pkg" @alias }`（跳过 `for "test"/"wbtest"` 条件块）产出内部边与显式警告；多页 PageJson 自跑暴露的字符预算下限已同步修正为 48k/40k。随后按关键路径推进 L2-2/L2-3 扩展 block 与行号级引用落地。
