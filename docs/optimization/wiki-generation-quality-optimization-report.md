# mw generate 文档质量优化：与 Qoder repowiki 的系统性对比、根因与分阶段方案

- 报告日期：2026-12-14
- 分析对象：`mw generate` 在 moonwiki 仓库自身上的一次真实运行产物
- 产物位置：`C:\Users\hnlyh\Downloads\moonwiki_repo\wiki\`（8 页）与 `C:\Users\hnlyh\Downloads\moonwiki_repo\.moonwiki\`（state/scope/index）
- 质量目标：`D:\MoonBit\moonwiki\.qoder\repowiki\`（Qoder repowiki 对同一仓库的生成结果）
- 本文性质：优化设计与验收基线，**不是**"质量已改善"声明；本轮未修改任何产品源码，未重跑门禁或模型
- 关联文档：[wiki-generation-performance-review.md](wiki-generation-performance-review.md)（性能向）、[generate-status-feedback-plan.md](generate-status-feedback-plan.md)（状态反馈与告警治理）

> ## 复核修订（2026-12-15，动手前对报告 file:line 与现状的再核验）
>
> 本节只纠正报告事实，不代表对应问题已修复；后续每项闭环在本节末尾追加状态与证据。
>
> 1. **P-40/P-48 部分已被 `ab93dd4` 改变【S】**：当前 HEAD 已在生成报告中加入聚合 `sensitive_scan` 摘要与按类别聚合的指标/告警，不再逐 finding 往 `warnings` 塞 684 条。报告里的 `684 warnings / 104KB report.json` 是 2026-12-14 `C:\Users\hnlyh\Downloads\moonwiki_repo\wiki\report.json` 的历史实测【A】；当前本地 `wiki/report.json`（`42c7f91` 产物复核）只有 1 条 warning、`sensitive_scan.total=1086`（`access_token=49, dotenv_field=3, high_entropy_string=1030, private_key_block=4`），大小约 2.3KB【A】。L0-8 的剩余问题是**敏感扫描仍发生在 top-K 选择之前、扫描全量 scoped chunk 语料**，而不是告警聚合缺失。
> 2. **P-33 描述不准确【S】**：`update.mbt` 的 **完整 update 路径**（当前 `update.mbt:179`）也调用全局 `build_context_pack_checked(chunks)`；只有增量路径（当前约 `update.mbt:1706`）调用 `build_context_pack_checked_for(chunks, root_str, page_id)`，且该函数仍把 `rrf_score` 硬编码为 `0.0`、使用全局默认 selector 策略（top_k=10 / 8000 字符）。因此问题应表述为"generate 与完整 update 全局共享证据包；增量 update 有按包过滤但无真实排序/按页预算"。
> 3. **行号漂移【S】**：`ab93dd4` 改动后报告 §A.1 的行号整体偏移。已复核当前锚点：`src/cli/commands.mbt:190`（`CLI_VERSION`，报告写 152）；`src/app/usecases/generate.mbt` 的 `build_context_pack_checked` 在 751、`_for` 在 769、`build_model_request` 在 844、`build_coverage` 在 1350、`build_report` 在 1536、`ValidationSummary::empty()` 在 1588、`"moonwiki-m1"` 在 1594；`src/app/usecases/update.mbt` 的 validation 空初始化在 626/2072，`"moonwiki-m1"` 在 633/2079。后续证据表逐步改用**当前行号 + 符号名**，避免一次偏移即全部失效。
> 4. **`commit=null` 原因已确证【S】**：CLI 对非 URL 根路径一律构造 `make_local_source`（`src/cli/commands.mbt` `build_source_spec`），`build_canonical_snapshot` 将 local source 记为 `SourceKind::LocalDirectory` 并传 `source.commit() == None`；`Snapshot::make` 明确禁止 `LocalDirectory + Some(commit)`（`LocalDirectoryCommit`）。也就是说，本地路径 generate 得到 `commit:null` 是**当前契约行为**，不是 git HEAD 解析失败。L0-5 应补 `commit_reason`（例如 local-directory-no-commit）说明原因，而不是伪造 commit。
> 5. **`moon.pkg` 属于规格增量【P】**：`docs/product-spec.md` §5.6 的 manifest 清单目前只列了 `moon.mod.json`（及既有多种 manifest），未列 `moon.pkg`。L1-1 把 `moon.pkg` 识别为 MoonBit 包根时，需要同步在规格文档补记该 manifest 类型；不改变 `api:spi@v2`。
> 6. **报告 §0 的"2 个 chunk 生成 8 页"是历史产物观测【A】**：保留为 2026-12-14 基线事实；本地当前 `wiki/` 的 8 页已经包含 7 个 `scripts/testdata/audit_deps/*` 夹具页面（P-22/P-23 仍成立；当前 `eligible=701, analyzed=701, skipped=0, uncovered=0`，`validation` 仍全 0，`tool_version` 仍为 `moonwiki-m1`）【A】。修复后的同口径统计将在 L0 闭环后重新测量并覆盖本节未实测结论（未实测项继续标 `unverified`）。
> 7. **`prompt.mbt` 未发现重复 `[style]` 输出【S】**：当前 `render_fenced_context_pack`（`src/core/context/prompt.mbt:257-266`）只输出一次 `[style]`；此前疑似重复系读取输出伪影，不作为问题项。
> 8. **L0-8 扫描顺序在当前工作区已改变【S】**：基线 `42c7f91` 的 `build_context_pack_checked_for` 在 `select` **之前**对全量 scoped `EvidenceTable` 调用 `sanitize_evidence_table`（`git show HEAD:src/app/usecases/generate.mbt` 约 802/805 行），所以 P-40 与 Phase 0 交付中的“top-K 前全量扫描”对基线成立；当前工作区 `build_page_context` 已先 `select` + `ensure_source_diversity`，再只对 `selected_table` 做敏感扫描（`generate.mbt` 当前 `build_page_context`），该子问题已闭环。L0-8 剩余仅为 finding 严重级别分级与按文件聚合维度（当前报告已按 kind 聚合计数、无逐 finding warning）。Phase 0 交付 §1 L0-8 与 §4 的“仍全量扫描”为旧快照，以此处为准。
> 9. **根页证据多样性缺口已补齐【S】【A】**：`build_page_context` 在 BM25+结构排序后由 `ensure_source_diversity` 按 `min(5, available_sources)` 目标补足不同路径证据；`selfrun_test.mbt` 的 JSON 自跑回归断言根页至少 5 个不同源路径、前 5 个被引用并进入 frontmatter `sources`、validation 0 错 0 警、`not_run=["mermaid","frontmatter"]`。Phase 0 交付 §4“根页仅 4 块、默认 JSON 会 InsufficientSources”已被本闭环取代；真实模型页面质量仍 `unverified`。
> 10. **L2-1 默认 JSON PageIr 已闭环（2026-12-15）【S】【A】**：默认 `OutputFormat::PageJson`（`page-json@1`）发送 `PAGE_IR_SCHEMA` 与严格 PageIr 提示词，严格解析/白名单校验后渲染 Markdown；`Markdown` 仅作显式降级（`markdown-fallback@1`，强制 warning 且 `references not_run`）；`prompt_version`/策略哈希/生成指纹与实际协议一致，P-38 与 §8.7 对应假绿灯消除；页面作用域引用豁免与 `ensure_source_diversity` 使真实仓库自跑可引用 5 个不同源并机器校验。详见下方 L2-1 阶段闭环块与 [L2-1 交付记录](wiki-generation-quality-optimization-l2-1-delivery.md)。
> 11. **L1-1/L1-2 已闭环（2026-12-15）【S】【A】**：`ManifestKind::MoonPkg` + `ManifestKind::from_path` 识别 `moon.pkg` 包根并读取嵌套清单；同一 `moon.mod` 下包共享 `PackageNode.module_id`；夹具目录下嵌套 `moon.mod`/`moon.pkg` 不建包；真实 `moon.pkg` import 语法为 `import { "module/pkg" @alias }`（含注释与 `for "test"/"wbtest"` 条件块跳过），报告 §6.2 初稿的 `from "pkg/path"` 写法不准确；解析为内部边，畸形/未解析产出显式 `malformed_manifest`/`unresolved_dependency` 警告。自仓实测图 25 节点（根 + 24 个 `moon.pkg`）、66 条边、17 条警告全为外部依赖、0 畸形/未解析。详见下方 L1 阶段闭环块与 [L1-1/L1-2 交付记录](wiki-generation-quality-optimization-l1-1-l2-delivery.md)。
> 12. **事实纠正：`moon.pkg` 数量为 24 而非 41【S】**：仓库实测 `find src -name moon.pkg | wc -l` = 24（另有根 `moon.mod` 与 `scripts/testdata/audit_deps/**` 下 7 个被排除的夹具 `moon.mod`）；§0 与 §4.1 的相关字样已同步纠正。
> 13. **L0-3 预算分档修正为 48k/40k【S】【A】**：多页 PageJson 自跑暴露旧 32k/16k/8k 预算低于 `5 × 8000` 字符的 chunk 上限，`ensure_source_diversity` 无法凑满 5 个不同源导致诚实引用被 `invalid-references` 扣留（11/18 accepted）。现 `selector_policy_for_kind` 为 Architecture `32/48000`、Entry/Core/Dependency/Referenced `24|12/40000`（`src/app/usecases/generate.mbt:811`），保留 `top_k` 分档；随后 18/18 页 accepted 且引用校验通过。§6.1 L0-3 与 Phase 0 交付中的 32k/16k/8k 为历史值，以本条与 L1 交付为准。
> 14. **L2-2/L2-3 已闭环（2026-12-15）【S】【A】**：PageIr 扩展为 10 种 block（`heading/claim/paragraph/mermaid/table/code/list/callout/toc/citation`），严格解析（未知/缺失/重复字段拒绝、Mermaid 仅五类图且拒绝 `click/callback/href/directive/HTML`、表格矩形与非空表头、代码语言/控制字符约束）；`PageIr::cited_evidence_ids` 覆盖全部携带 `evidence_ids` 的 block，引用校验/来源统计/页面作用域豁免同步覆盖。渲染侧 `LinkResolver`（`relative` 默认 `../`、`remote` 需 commit+绝对 http/https base、`none` 纯文本）与 `Citation::render` 落地页首引用文件块、claim/callout 行内引用、`mermaid` 后 `**图表来源**：`、`table` 后 `**表格来源**：`、`citation` block `**来源**：`、H1/H2 边界与页末 `**本节来源**：`；PageJson 链接白名单只接受 resolver 生成 href，无效 remote 策略在模型调用前 `InvalidInput`；`mw validate` 通过 additive `@session.relative_citation_hrefs` 接受默认相对引用链接。`validation.not_run` 仍含 `mermaid`/`frontmatter`（机器校验归 L3-1），`mw validate` 对 remote 产物的独立推导未做，真实 provider 扩展 block 正文质量仍 `unverified`。详见 [L2-2/L2-3 交付记录](wiki-generation-quality-optimization-l2-2-l2-3-delivery.md)。
> 15. **L3-1/L3-2 已闭环（2026-12-15）【S】【A】**：PageJson 生成门禁现在真实执行 links/references/mermaid/frontmatter 四项校验并把结果与已检查标记写入页面与报告；blocking 校验失败会扣留页面（占位 + `model output withheld (validation-failed)` warning + 失败页保留 `validation_items`），不会静默通过；`validation_summary_from_pages` 只对整批页面都未执行的类别写 `not_run`（固定顺序 references/links/mermaid/frontmatter）。`mw validate --strict` 支持 `--strict`：warning、`unverified` 页面或内容页缺失/畸形 frontmatter 均以退出码 6 失败；生成器辅助文件 `SUMMARY.md`/`coverage.md`/`wiki.md` 不计入内容页校验但仍保留在链接白名单。`core/document` 新增 `DocKind`（13 种）与 `validate_page_contract`（必需章节/别名、图数、每图 evidence、distinct sources ≥5、字符下限、TOC 存在与一致性、可选渲染 frontmatter）；`validate_markdown_mermaid` 与渲染 frontmatter 严格/shape 校验落地，并修复混合大小写源路径下 canonical sources 排序误判（使用 `RepoPath::compare`）。边界：契约校验器尚未接入生成/规划主路径与 CI，源码引用占比 ≥60% 未强制，“页面契约通过率 100%”在真实 provider 产物上仍 `unverified`；详见下方 L3 闭环块与 [L3-1/L3-2 交付记录](wiki-generation-quality-optimization-l3-1-l3-2-delivery.md)。
> 16. **L1-3～L3-6 中断批次与页面契约门禁已收口（2026-12-15 晚）【S】【A】**：中断批次落地 DocKind/页面模板/文档树/薄包/role/两阶段合成、扩展 evidence symbol 与代码符号切块、documented 覆盖/包可见性/引用质量指标、warning_groups 与嵌套导航；本轮将页面契约接入真实门禁（PageJson 生成阻断扣留 + `mw validate --strict` 契约校验 exit 6）、让相对引用前缀由实际 `--out` 深度决定（`GenerateOptions.output_dir_depth` additive + `core/document.relative_source_prefix` 单一规则；绝对/外部 out 在相对链接下 exit 2 拒绝）、持久化模板化 IR 侧车（`PageIr::to_json`）。最终门禁（隔离 TEMP）`moon fmt --check` / `moon check --deny-warn` PASS、`moon test` **1694 passed, 0 failed**、`moon run scripts/gate.mbtx` **PASS**、`moon run scripts/audit_deps.mbtx` 24 packages / 0 violations。L0-8 已完成；L1-3～L1-7、L2-4、L2-6、L2-7、L3-3～L3-6 已完成；L1-8（厚包拆分）、L2-5（结构图仅兜底）、L2-8（长文档分块）为部分完成；真实 provider 页面契约通过率仍 `unverified`。详见交付记录 [wiki-generation-quality-optimization-l1-3-l3-6-delivery.md](wiki-generation-quality-optimization-l1-3-l3-6-delivery.md)。
>
> ### 阶段闭环状态：Phase 0（L0 止血，2026-12-15）
>
> 详见交付记录 [wiki-generation-quality-optimization-phase0-delivery.md](wiki-generation-quality-optimization-phase0-delivery.md)。门禁 `moon run scripts/gate.mbtx`（隔离 TEMP）**PASS**，`moon test` **1590 passed**。
>
> | 项 | 状态 | 证据摘要 |
> |---|---|---|
> | L0-1 | 已完成 | 每页 `PageContext` + 报告 `pages.evidence`；回归 `generate scopes evidence per page...`、`page_id_test.mbt`【S】 |
> | L0-2 | 已完成 | BM25 + 结构加权、两次运行稳定、夹具无 `.dsh/**`【S】；自跑上下文夹具命中 0【A】 |
> | L0-3 | 已完成 | 分档 32k/16k/8k 已接线，自跑 `top_k=32,budget=32000,user_chars=29134`【A】（历史值；多页 PageJson 下已在 L1 修订为 48k/40k，见复核修订 #13）；token 下限 `unverified`【E】 |
> | L0-4 | 已完成 | 围栏头 `id/path/lines/lang` + 规则 6；自跑发现并修复 `strip_ascii_prefix` 码点输出缺陷并补 L0 回归【S】【A】 |
> | L0-5 | 已完成 | 真实 validation/not_run、`tool_version="moonwiki 0.1.4"`、`commit_reason="local-directory-no-commit"`【S】【A】 |
> | L0-6 | 已完成 | 自跑 `eligible=709, skipped=80, indexed=629, analyzed=4, uncovered=625`，未覆盖条目带原因【A】 |
> | L0-7 | 已完成 | 跳过名单 + `skipped_package_manifests` + `scope.json.excluded_packages` 原因；自跑 dry-run 仅 `overview` 1 页、夹具页 0【S】【A】 |
> | L0-8 | 部分完成 | Phase 0 时仅聚合；当前工作区已把扫描移到 top-K 之后（见复核修订 #8），剩余分级/按文件聚合未做【S】 |
>
> 自跑形态基线：旧 `wiki/` 为 8 页（7 夹具页）扁平日志且 coverage `701/701/0` 假绿灯；新自跑计划 1 页 `overview`、夹具页 0、覆盖诚实非零；`.qoder/repowiki` 为 135 内容页、5 层树。真实 provider 内容质量与行号引用仍 `unverified`（开发期禁真实模型/外网）；Phase 0 时根页仅选中 4 个大块（无 docs/README），该多样性缺口已由 L2-1 的 `ensure_source_diversity` 补齐（见复核修订 #9 与 L2-1 交付文档）。
>
> ### 阶段闭环状态：L2-1 默认 JSON PageIr（2026-12-15）
>
> 详见交付记录 [wiki-generation-quality-optimization-l2-1-delivery.md](wiki-generation-quality-optimization-l2-1-delivery.md)。门禁 `moon run scripts/gate.mbtx`（隔离 TEMP）**PASS**，`moon fmt --check` / `moon check --deny-warn` / `moon test` 全绿；`moon test` **1606 passed**（Phase 0 基线 1590 + 本闭环新增 16 项）。
>
> | 项 | 状态 | 证据摘要 |
> |---|---|---|
> | L2-1 默认 JSON PageIr | 已完成 | 默认 `OutputFormat::PageJson`（`page-json@1`）发送 `PAGE_IR_SCHEMA` 与严格 PageIr 提示词；响应严格解析、白名单校验后渲染 Markdown；畸形/伪造响应被 `output_withhold_reason` 扣留。回归：`generate default PageJson sends schema and cites five page-scoped sources`、`generate PageJson withholds malformed or forged responses by default`【S】【A】 |
> | 显式 Markdown 降级 | 已完成 | 仅 `--output-format markdown` / `with_output_format(...,"markdown")` 走 `markdown-fallback@1`，强制 warning `output format markdown fallback...`，`references_checked=false` 且报告 `not_run` 含 `references`。回归：`generate explicit Markdown fallback warns and marks references not_run`、CLI 发布 state/warning 断言【S】【A】 |
> | P-38 / §8.7 `prompt_version` | 已完成 | `page_protocol_version_for` / `page_generation_fingerprint_for` / `generation_policy_hash_for` 与实际协议一致（`page-json@1` vs `markdown-fallback@1`）。回归：`output format is part of protocol and fingerprint identity`、state 测试与 CLI 落盘断言【S】【A】 |
> | 页面作用域引用 | 已完成 | `validate_references_with_available_sources` 按页面可用源数豁免；真实仓库 JSON 自跑根页至少 5 个不同源路径、引用 5 个、frontmatter 注入、validation 0 错 0 警、`not_run=["mermaid","frontmatter"]`【S】【A】 |
>
> 形态口径（L2-1 阶段历史）：CLI dry-run 实测 `eligible_files=709, pages_total=1, plan_included=1`；默认 JSON 自跑仅验证协议/引用/状态闭环，计划页数与树深度仍为 1（repowiki 135 页/5 层树），真实 provider 页面内容、mermaid、行号链接仍 `unverified`/后续阶段，不得宣称形态或质量已对齐。L1 后口径见下节。
>
> ### 阶段闭环状态：L1-1/L1-2 包识别与依赖边（2026-12-15）
>
> 详见交付记录 [wiki-generation-quality-optimization-l1-1-l2-delivery.md](wiki-generation-quality-optimization-l1-1-l2-delivery.md)。门禁 `moon run scripts/gate.mbtx`（隔离 TEMP）**PASS**，`moon test` **1615 passed, 0 failed**（L2-1 基线 1606 + 9 项）。
>
> | 项 | 状态 | 证据摘要 |
> |---|---|---|
> | L1-1 `moon.pkg` 包识别 | 已完成 | `ManifestKind::MoonPkg` + `ManifestKind::from_path`；`moon.pkg` 目录即包根，同目录优先于 `moon.mod`；同模块共享 `PackageNode.module_id`；夹具下 `moon.mod`/`moon.pkg` 不建包。回归：`recognition_test.mbt:202,239,261`、`manifest_test.mbt`、`pipeline.mbt:391`【S】【A】 |
> | L1-2 `moon.pkg` import 依赖边 | 已完成 | 解析 `import { "module/pkg" @alias }`、注释与多块，跳过 `for "test"/"wbtest"` 条件块；内部边 + 外部依赖计数 + `malformed_manifest`/`unresolved_dependency` 显式警告。回归：`dependency_test.mbt:328,360,384,407`【S】 |
> | 真实仓库图回归 | 已完成 | `selfrun_test.mbt:357` 离线分析当前 worktree：25 节点（24 个 `moon.pkg`）、66 条边、17 条警告全为外部依赖、0 畸形/未解析/缺文本；断言 `src/app/usecases -> src/core/graph` 边存在【S】【A】 |
> | 多页 PageJson 自跑与预算下限 | 已完成 | 旧预算 32k/16k/8k 无法凑足 5×8000 源 → `selector_policy_for_kind` 上调为架构 48k、其余 40k（`generate.mbt:811`）；自跑 18/18 页 accepted、`validation_ok`/`references_checked`、`ir_json` 保留，根页 ≥5 个不同源；`selfrun_test.mbt:11,396`【S】【A】 |
>
> 形态口径：CLI dry-run 实测 `eligible_files=709, pages_total=18`（图 25 节点 / 计划 18 页 auto cap，未传 `--allow-partial` 时 `plan_included < plan_total` 返回 exit 4）；较 L2-1 的单页 `overview` 已出现真实模块页集合与依赖图，但仍是每包一页、树深度 1、无 mermaid/行号链接；真实 provider 正文质量 `unverified`，与 repowiki 的页面质量/树深度仍不对齐。
>
> ### 阶段闭环状态：L2-2/L2-3 扩展 block 与引用渲染（2026-12-15）
>
> 详见交付记录 [wiki-generation-quality-optimization-l2-2-l2-3-delivery.md](wiki-generation-quality-optimization-l2-2-l2-3-delivery.md)。门禁 `moon run scripts/gate.mbtx`（隔离 TEMP）**PASS**，`moon test` **1633 passed, 0 failed**（L1 基线 1615 + 18 项）。
>
> | 项 | 状态 | 证据摘要 |
> |---|---|---|
> | L2-2 PageIr 扩展 block | 已完成 | `mermaid/table/code/list/callout/toc/citation` 严格解析与确定性渲染；`Block::evidence_ids`/`PageIr::cited_evidence_ids` 统一取证；`PAGE_IR_SCHEMA` 与提示词同步 10 种 block；Mermaid 仅五类图且拒绝交互/指令/HTML；回归 `ir_extended_test.mbt` 11 项、`references_test.mbt` 2 项【S】【A】 |
> | L2-3 渲染器落地引用 | 已完成 | `LinkResolver` + `Citation::render` + `render_body_with_citations`/`render_page_with_citations`：页首引用文件块、claim/callout 行内引用、图表/表格来源、citation block 来源、H1/H2 边界与页末本节来源；`relative/none/remote` 生效，无效 remote 策略 0 模型调用 fail-fast；PageJson 链接白名单仅 resolver href；`mw validate` additive 接受相对引用 href；回归 `generate_test.mbt` 4 项、`accessors_test.mbt` 1 项、`selfrun_test.mbt` 强化断言【S】【A】 |
>
> 形态口径：离线 JSON 自跑 18/18 页 accepted、`validation_ok`/`references_checked`、`ir_json` 保留；根页 5 个不同源路径进入 frontmatter 并渲染相对行号链接与 `**本节来源**：`；`validation.not_run` 仍含 `mermaid`/`frontmatter`（归 L3-1 真实机器校验），真实 provider 扩展 block 正文质量 `unverified`。
>
> ### 阶段闭环状态：L3-1/L3-2 校验门禁与页面契约（2026-12-15）
>
> 详见交付记录 [wiki-generation-quality-optimization-l3-1-l3-2-delivery.md](wiki-generation-quality-optimization-l3-1-l3-2-delivery.md)。门禁 `moon run scripts/gate.mbtx`（隔离 TEMP）**PASS**，`moon test` **1658 passed, 0 failed**（L2-2/L2-3 基线 1633 + 25 项）。
>
> | 项 | 状态 | 证据摘要 |
> |---|---|---|
> | L3-1 校验进入生成门禁 | 已完成 | PageJson 分支真实执行 links/references/mermaid/frontmatter 四项校验并写入 `validation_items` 与 checked 标记；blocking 失败页面扣留为占位 + `model output withheld (validation-failed)` warning，失败页保留 finding；`validation_summary_from_pages` 对未执行类别写 `not_run`；Markdown 降级分支仅 links+mermaid；`update` 完整/增量同步接线。回归：`generate_test.mbt` 校验失败扣留、`facades_test.mbt` Mermaid/frontmatter 校验【S】【A】 |
> | L3-1 `mw validate --strict` | 已完成 | `--strict` 对 warning、`unverified`、内容页缺失/畸形 frontmatter 返回 exit 6；输出/JSON 使用 `effective_ok` 与 `error_pages`；`SUMMARY.md`/`coverage.md`/`wiki.md` 跳过页面级校验但保留链接允许清单；session additive 暴露 `mermaid_fence_errors`/`validation_error_messages`/`frontmatter_shape_errors`。回归：`src/cli/validate_l3_test.mbt` 4 项【S】【A】 |
> | L3-2 页面契约校验器 | 已完成 | `core/document` 新增 `DocKind` 13 种与 `validate_page_contract(page, doc_kind, markdown?, context?, evidence?)`：必需章节（中文规范 + 英文别名）、图数、每图 evidence、distinct sources ≥5、字符下限、TOC 存在/一致性、可选 frontmatter；固定顺序确定性报告；新增 7 个 Contract 阻塞码。回归：`page_contract_test.mbt`【S】【A】 |
> | Mermaid/frontmatter 机器校验 | 已完成 | `validate_markdown_mermaid` 识别未闭合/受限 Mermaid；`validate_rendered_frontmatter`/`_shape`/`_if_present_shape` 校验缺失/畸形/字段/系统覆盖/未知字段/sources 顺序；修复 `is_canonical_sources` 使用 `RepoPath::compare`（混合大小写回归）【S】【A】 |
>
> 形态口径：默认 PageJson 生成产物现在四项校验均有真实 checked 计数，任一校验 error 会扣留该页并报告；显式 Markdown 降级仍如实 `references`/`frontmatter not_run`。`mw validate --strict` 在离线生成的 PageJson wiki 上 exit 0，在缺 frontmatter/unverified 页面上 exit 6。边界：`validate_page_contract` 尚未接入生成/规划主路径与 CI，源码引用占比 ≥60% 未强制，页面契约通过率在真实 provider 产物上 `unverified`；真实 provider 正文质量仍 `unverified`。
>
### 阶段闭环状态：L1-3～L3-6 与页面契约门禁（2026-12-15 晚）

> 详见交付记录 [wiki-generation-quality-optimization-l1-3-l3-6-delivery.md](wiki-generation-quality-optimization-l1-3-l3-6-delivery.md)。门禁（隔离 TEMP）`moon run scripts/gate.mbtx` **PASS**，`moon test` **1694 passed, 0 failed**（1686 + 本轮新增 8 项）。

| 项 | 状态 | 证据摘要 |
|---|---|---|
| L1-3 DocKind / L1-4 文档树 / L1-5 模板 / L1-6 两阶段 / L1-7 role | 已完成 | `page_contract.mbt`/`page_template.mbt`/`plan.mbt`（DocKind、tree id、parent/children）、`role.mbt`、`synthesis_rank`/`phase_context_for_page`；回归 `tree_test.mbt`、`page_template_test.mbt`、`role_test.mbt`、`synthesis_test.mbt`、`tree_layout_test.mbt`【S】【A】 |
| L1-8 薄包/厚包 | 部分完成 | thin ≤1 文件且 ≤4KiB 并入祖先页、`max_deep_packages` 真生效；**厚包拆分未做**；回归 `tree_test.mbt`、`plan_test.mbt`【S】【A】 |
| L2-4/L2-6/L2-7 | 已完成 | 9 字段系统 frontmatter 严格/shape 校验；Markdown Mermaid 修复/降级警告（PageJson 坏图解析阶段整页扣留）；TOC/嵌套 SUMMARY/目录索引/单文件 Contents；回归 `frontmatter_validation_test.mbt`、`mermaid_test.mbt`、`generate_test.mbt`、`tree_layout_test.mbt`【S】【A】 |
| L2-5/L2-8 | 部分完成 | 结构图仅兜底骨架（`diagram.mbt`）；证据 `symbol=` 头 + 代码符号边界切块；长文档未按章节/符号切分；回归 `diagram_test.mbt`、`evidence_symbol_test.mbt`【S】【A】 |
| L3-3/L3-4/L3-5/L3-6 | 已完成 | documented 覆盖、package_visibility、citation_quality、warning_groups 均为 report/coverage additive 成员并进入生成/更新报告；回归 `coverage_test.mbt`、`metrics_test.mbt`、`tree_test.mbt`、`sensitive_scan_test.mbt`；L3-5 仅指标不做阈值门禁【S】【A】 |
| 任务 C：`--out` 深度 | 已完成 | `core/document.relative_source_prefix` 单一规则；`GenerateOptions.output_dir_depth` additive（默认 1）；generate/update/validate 共用；绝对/外部 out + relative 链接 exit 2；回归 `links_test.mbt`、`output_path_test.mbt`、`tree_layout_test.mbt`（`wiki/v2`）【S】【A】 |
| 任务 D：契约进入门禁 | 已完成 | PageJson 生成 `validate_page_contract` 阻塞→扣留+`validation_items`(Contract)；`mw validate --strict` 按树路径推导 DocKind 执行契约 exit 6；模板化 IR 侧车 `PageIr::to_json`；回归 `generate_test.mbt`、`validate_l3_test.mbt`、`page_contract_test.mbt`、`page_ir_json_test.mbt`；真实模型契约通过率 `unverified`【S】【A】 |

形态口径：离线 dry-run（`--max-pages 30`）`eligible_files=715, pages_total=25, plan_included=25, warnings=[]`（exit 0）；默认 auto 上限（18 页）仍会报 package visibility 18/25（72%）警告（`--allow-partial` 未传时 exit 4 为既有契约）。真实 provider 正文质量、契约通过率、成本/延迟均 `unverified`。

> ## 0. 结论摘要

**本次 8 页 wiki 的全部正文，是由 2 个 chunk 生成的**：`.dsh/skills/moonwiki-dev/SKILL.md#L1-L59`（ev-1）与 `.github/workflows/ci.yml#L1-L97`（ev-2），合计 7790 字符。【A】

这不是"提示词写得不好"或"模型能力不足"，而是一条**从包识别一直断到报告指标**的完整失效链：

```text
moon.pkg 不被识别为包
  → src/** 全部塌缩进根包 ""（24 个 moon.pkg 隐形；初稿误计为 41）
  → 页面数 = 图节点数 = 8（1 个根包 + 7 个 testdata 夹具）
  → 8 页共享同一个全局证据包（page_id="global", package_root=""）
  → 证据 rrf_score 硬编码 0.0，不走 BM25，排序退化为路径字典序
  → top_k=10 + 8000 字符预算 → 实际只留下字典序最靠前的 2 个 chunk
  → 提示词只有 4 行，且禁止 frontmatter / 链接 / HTML，未要求图、表、目录
  → 模型输出 Markdown，PageIr::parse_json 必然失败
  → fallback 原样发布：evidence_ids 不落地、LinkResolver 是死代码
  → report.json 的 validation 硬编码 empty()、coverage 把"进清单"当"已分析"
  → 报告全绿，产物全空
```

与质量目标相比，两者不在同一量级：135 页 vs 8 页、214 万字符 vs 1.2 万字符、1013 个 mermaid 图 vs 0、10175 个源码链接 vs 0、5 层文档树 vs 扁平列表。【A】

**最高优先级三件事**（详见 §7）：

1. **证据必须按页面作用域收敛并真实排序**——当前"所有页面共享 2 个 chunk"是所有内容问题的唯一直接来源。
2. **输出协议必须默认走 JSON PageIr 并让提示词与之对齐**——否则引用、图表、表格、frontmatter、校验全部不可能生效（相关能力已实现但未接线）。
3. **包识别必须支持 `moon.pkg` 并按"文档种类"而非"每包一页"规划**——否则既没有架构页，也永远甩不掉夹具页。

---

## 1. 调查范围、证据口径与基线

### 1.1 证据标签

| 标签 | 含义 |
|---|---|
| **【S】源码确证** | 本轮直接读取 `D:\MoonBit\moonwiki\src\**` 确认的结构、调用或语义，附 `file:line` |
| **【A】产物实测** | 本轮对 `moonwiki_repo` 产物或 `.qoder/repowiki` 的直接读取/统计 |
| **【P】规格要求** | `docs/product-spec.md` / `docs/system-architecture.md` 的原文要求 |
| **【E】推算/未验证** | 由结构推导或需要后续实测才能确认，本轮**未**验证 |

### 1.2 本次运行的基线事实

| 项 | 值 | 来源 |
|---|---|---|
| 模型 / provider / 语言 | `deepseek-chat` / `openai-compatible` / `zh` | `report.json`【A】 |
| 页面 | planned 8、written 8、failed 0 | `report.json`【A】 |
| token | input 26858 / output 5914（8 页合计） | `report.json`【A】 |
| 估算成本 | 0（未配置价格表） | `report.json`【A】 |
| 校验 | references/links/mermaid/frontmatter 全部 0 错 0 警 | `report.json`【A】 |
| 覆盖 | eligible 535 / analyzed 535 / skipped 0 / uncovered 0 | `coverage.md`【A】 |
| 警告 | 684 条，占 `report.json` 体积 98.7% | `report.json`【A】 |
| 索引 | 535 文件 / 903 chunk / BM25 / `complete=false` | `.moonwiki/index/manifest.json`【A】 |
| 提交绑定 | `commit=null`（report / state / manifest 三处均为 null） | 【A】 |
| 工具版本 | `tool_version="moonwiki-m1"`（真实版本为 `0.1.4`） | 【A】【S】 |

### 1.3 本轮未验证项（不得据此宣称已闭环）

- 未重跑 `mw generate`，未验证任何优化方案的实际效果；本文所有"方案"均为设计。
- 未运行 `moon test` / `moon run scripts/gate.mbtx`（避免与其它任务争用 `_build` 锁）。
- 未评估 `deepseek-chat` 自身能力上限：本次失败是输入侧与协议侧问题，模型能力**不是**当前瓶颈，但"换模型能否显著变好"属【E】。
- repowiki 的生成流程不可见（闭源），本文只对其**产物形态**做统计，不对其内部机制下结论。
- `commit=null` 的成因未确认（本地目录源 / commit 解析失败 / 设计如此），列为开放问题。

---

## 2. 量化对比：mw 产物 vs Qoder repowiki

### 2.1 总量对比

| 指标 | mw 产物 | Qoder repowiki | 倍差 |
|---|---:|---:|---:|
| 页面数 | 8 | 135 | 16.9× |
| 正文总字符（不含导航/报告） | 12,029 | 2,140,646 | 178× |
| 每页平均字符 | 1,504 | 15,856 | 10.5× |
| 最小 / 最大页 | 947 / 3,791 | 8,756 / 26,992 | — |
| 文档树深度 | 1（扁平） | 1–5 层（7/24/51/39/14 页） | — |
| mermaid 图块 | 0 | 1,013（135/135 页至少 1 个） | — |
| 图类型 | — | flowchart 408、graph 274、sequenceDiagram 167、classDiagram 140、stateDiagram-v2 21、erDiagram 2 | — |
| 源码链接（`file://`） | 0 | 10,175 | — |
| 其中带行号区间 | 0 | 8,653（平均 64.1/页） | — |
| 被引用的不同源文件 | 0 | 256（其中 `src/**` 213 个，占 83%） | — |
| 页首引用块 `<cite>` | 0 | 135/135 页 | — |
| 页内目录（`## 目录`） | 0 | 135/135 页 | — |
| 表格 | 1（1 页） | 532（91 页） | — |
| 每页平均标题数 | 5.0 | 25.9 | 5.2× |
| frontmatter | 无 | 无（采用 `<cite>` + 目录约定） | — |
| 导航形态 | 扁平 `SUMMARY.md` | 目录树 + 同名索引页 | — |
| 附加产物 | coverage.md/json、report.json | `knowledge/` 知识卡（模块 × 5 固定小节）+ 元数据 | — |

【A】两侧数字均由本轮脚本直接统计。

### 2.2 内容来源对比（最关键的一张表）

| 维度 | mw 产物 | Qoder repowiki |
|---|---|---|
| 实际被阅读的源码 | **0 个 `.mbt` 源文件** | 213 个 `src/**` 文件 |
| 引用指向 | `.dsh/skills/moonwiki-dev/SKILL.md`、`.github/workflows/ci.yml` | `src/**` 9452 次、`docs/**` 324 次、`README.md` 190 次、`scripts/*.mbtx` 128 次 |
| 引用 `scripts/testdata/**` | 7 页**以它为页面主题** | **0 次**（只引用 `audit_deps.mbtx`/`gate.mbtx`/`release.mbtx`） |
| 引用测试文件 | 未引用 | 引用 46 个 `*_test.mbt`（作为证据，而非页面主题） |
| 引用 `pkg.generated.mbti` | 未引用 | 9 次 |
| 架构信息 | 复述 SKILL.md 的红线文字 | 由源码结构推导的分层图、类图、时序图、状态图 |
| 是否体现"由代码生成" | **否**（是"由开发规范文档生成"） | **是** |

【A】

### 2.3 结论

差距不是"写得不够好"，而是**三个层面同时缺失**：

1. **结构层**：没有模块/依赖/入口的结构化抽取（MoonBit 依赖边恒为 0 条）。
2. **证据层**：证据与页面无关、无排序、预算过小，模型看不到自己该写的代码。
3. **表达层**：输出协议不支持图/表/引用链接，渲染器丢弃 evidence，校验与报告不真实。

repowiki 的页面形态可以概括为一条**稳定的页面契约**（135/135 页一致）：`标题 → <cite> 引用文件块 → ## 目录 → 简介 → 项目结构 → 核心组件 → 架构总览（mermaid）→ 详细组件分析 → 依赖关系分析 → 性能考量 → 故障排查 → 结论`，每节/每图附来源。这正是 mw 缺失的"结构先行"原则——**结构由机器算，叙述由模型写，来源由系统注入**。

---

## 3. 问题清单

严重度：🔴 阻断（使目标能力完全不可达）／🟠 严重（显著降低质量或误导用户）／🟡 中等（影响体验与可维护性）。

### 3.1 架构呈现

| 编号 | 问题 | 证据 | 严重度 |
|---|---|---|---|
| P-01 | 没有任何架构页。规格要求"架构：必需（组件边界、依赖方向、运行时拓扑、Mermaid 架构图）"，产物只有 1 个 `overview` | 【P】product-spec §5.3；【A】`00-overview.md` 是唯一非夹具页 | 🔴 |
| P-02 | 架构内容是开发规范文档的复述，不是代码结构的推导。overview 全页讲依赖区红线、信任域、预算、门禁、CI | 【A】overview 首句与 `.dsh/skills/moonwiki-dev/SKILL.md` 首段近乎逐句对应 | 🔴 |
| P-03 | `src/core`、`src/app`、`src/platform`、`src/api`、`src/cli`、`src/eval` 六个真实子系统**零页面** | 【A】8 页中 7 页是 testdata 夹具 | 🔴 |
| P-04 | 依赖图为空：MoonBit 清单的依赖解析直接返回空集，`core → app → api → platform` 无法从图中得到 | 【S】`src/core/graph/dependency.mbt:428` `MoonMod => DepParse::{ refs: [], externals: 0 }` | 🔴 |
| P-05 | 页面种类只有 5 种"包角色"（Architecture/Entry/Core/Dependency/Referenced），没有"概览/架构/流程/API/配置/运维/术语表/FAQ"这些文档种类 | 【S】`src/core/plan/types.mbt:110-116`；【P】product-spec §5.3 要求 7 类页面 | 🔴 |
| P-06 | 不支持层级结构：`PagePlan` 无 parent/children 字段，`plan/` 下无任何层级/拆分/合并逻辑 | 【S】`src/core/plan/types.mbt:149-166`、`plan.mbt:89-139` | 🟠 |
| P-07 | 一个包恒等于一页，根包吞下 500+ 文件也不会拆分；`thin_packages` 硬编码空数组，没有薄包合并 | 【S】`src/api/session/accessors.mbt:391-392`（`selected.copy()` / `[]`）、`src/core/plan/budget.mbt:7-29` | 🟠 |

### 3.2 图表与可视化

| 编号 | 问题 | 证据 | 严重度 |
|---|---|---|---|
| P-08 | 产物 0 个 mermaid 图；规格明确"自动生成 Mermaid 架构图，并做语法校验" | 【A】8 页 0 图；【P】product-spec §3.1.4、§8.3 | 🔴 |
| P-09 | PageIr 只有 3 种 block（Heading/Claim/Paragraph），**没有** mermaid/表格/代码块/列表/目录块；`mermaid.mbt` 存在但没有任何 IR 字段承载它 | 【S】`src/core/document/ir.mbt:137-144`、`parse.mbt:207-300`（未知 block 一律拒绝） | 🔴 |
| P-10 | 提示词从未要求画图，也未提供任何结构化输入（包图/依赖边/入口）供作图 | 【S】`src/core/context/context_pack.mbt:17-32`、`src/app/usecases/generate.mbt:685-692` | 🔴 |
| P-11 | Mermaid 安全子集校验器已实现（5 类图、禁 `click`/`%%{init}%%`/HTML），但在 generate 路径中无对象可校验 | 【S】`src/core/document/mermaid.mbt:96-221`；【A】report mermaid 0/0 | 🟠 |
| P-12 | 规格要求的"失败自动修复一次 → 仍失败则降级为文字 + 警告"链路不存在 | 【P】product-spec §8.3；【S】generate 中无修复/降级实现 | 🟠 |

### 3.3 源文件 → 文档的追溯关系

| 编号 | 问题 | 证据 | 严重度 |
|---|---|---|---|
| P-13 | 引用渲染成裸文本 `（ev-1）`，页面内**没有** ev → 文件/行号 的映射表或链接；71 处引用只对应 2 个不同 id | 【A】8 页共 71 处 `ev-N`，distinct 仅 `ev-1`/`ev-2` | 🔴 |
| P-14 | 渲染器**丢弃** `evidence_ids`：`Claim` 只输出转义文本，注释明确"evidence links are not fabricated here" | 【S】`src/core/document/render.mbt:37-48, 62-63` | 🔴 |
| P-15 | 行号链接能力是死代码：`LinkResolver::resolve` / `Citation::render` 在非测试代码中零调用；`--source-links` 只构造对象、从不参与渲染 | 【S】`src/core/document/links.mbt:220-225, 343-399`；全仓非测试引用仅 `make`/`mode`（`src/api/session/accessors.mbt:445-456`）；`Citation` 只在 `links.mbt:370-394` 内部构造 | 🔴 |
| P-15b | 即使走 IR 路径，追溯也只到**文件级**：`render_ir_page` 把 `accepted_sources` 写入 frontmatter `sources`，正文仍无行号级内联链接 | 【S】`src/app/usecases/generate.mbt:807-843`、`src/core/document/render.mbt:37-48` | 🟠 |
| P-16 | 提示词示例直接诱导伪造 id：规则 6 写 "write evidence ids as plain text (e.g. ev-1)"，而真实 evidence_id 是 `path#Lstart-Lend` | 【S】`src/core/context/context_pack.mbt:24-25`、`src/core/retrieval/chunk.mbt:114-119`、`src/app/usecases/generate.mbt:608` | 🔴 |
| P-17 | 证据在提示词里只有 `id` + 正文，**没有路径、没有行号、没有符号名**，模型无法知道自己在写哪个文件 | 【S】`src/core/context/prompt.mbt:223-227`（`fence_evidence_text(id, text)`） | 🔴 |
| P-18 | 无 frontmatter：规格要求 9 个字段（title/slug/order/generated_at/commit/model/language/confidence/sources），产物一个都没有 | 【P】product-spec §8.1；【A】8 页均无 frontmatter | 🟠 |
| P-19 | 产物无法绑定 commit：`report.json`/`state.json`/`manifest.json` 的 `commit` 均为 null，"行号必须真实存在于指定 commit"无法验证 | 【A】；【P】product-spec §8.2 | 🟠 |
| P-20 | `tool_version` 硬编码为 `"moonwiki-m1"`，与真实 `CLI_VERSION = "0.1.4"` 不符，无法定位产物由哪个版本生成 | 【S】`src/app/usecases/generate.mbt:1425` vs `src/cli/commands.mbt:152` | 🟡 |

### 3.4 过滤测试 / 无关目录

| 编号 | 问题 | 证据 | 严重度 |
|---|---|---|---|
| P-21 | 7 个 `scripts/testdata/audit_deps/*` 夹具各占一页，占总页数 87.5%，且内容全部是同一段红线复述 + "现有证据未提供该包内的具体源文件" | 【A】`01`–`07` 页；`scope.json` 的 `selected_packages` | 🔴 |
| P-22 | 默认清单策略**没有任何 include/exclude**，只有 6 类文件级黑名单（二进制/构建产物/依赖目录/lock/归档/媒体）+ 7 条敏感路径 glob | 【S】`src/core/inventory/policy.mbt:96-104, 150-162` | 🔴 |
| P-23 | 硬编码目录黑名单里**没有** `testdata / fixtures / tests / test / examples / samples / docs/tasks / benchmarks / .github / .dsh / .trae` | 【S】`src/core/inventory/manifest.mbt:235-334` | 🔴 |
| P-24 | 图层跳过名单只有 `node_modules/vendor/dist/build/target/out/_build`，`testdata` 不在其中；深度闸门 `dir_count > 4` 恰好放行 4 层的 `scripts/testdata/audit_deps/<name>/moon.mod` | 【S】`src/core/graph/analyze.mbt:71-76`、`src/core/graph/package_path.mbt:107-128` | 🔴 |
| P-25 | `FileKind` 已有 `Test`，但只作元数据，不参与跳过；`*_wbtest.mbt` 因后缀不匹配 `_test.mbt` 被归为 `Source`；`pkg.generated.mbti` 归为 `Other` | 【S】`src/platform/git/manifest.mbt:456-481`、`src/core/model/enums.mbt:21-34` | 🟠 |
| P-26 | 没有任何"页面候选"过滤层：`--package/--exclude-package` 只作用于计划 scope，不影响 eligible；`--include/--exclude` 只作用于文件清单 | 【S】`src/cli/args.mbt:483-508`、`src/cli/commands.mbt:474` | 🟠 |
| P-27 | `.moonwiki.toml` 没有任何"排除测试/夹具/归档"的语义开关（只有 `repository.include/exclude` 通用 glob） | 【S】`src/cli/project_config.mbt:273-361` | 🟡 |

### 3.5 文档结构与信息密度

| 编号 | 问题 | 证据 | 严重度 |
|---|---|---|---|
| P-28 | 每页 0.9–3.8k 字符，无目录、无图、几乎无表格（8 页共 1 张表）；信息密度约为目标的 1/10 | 【A】 | 🔴 |
| P-29 | 没有页面契约：全仓无"必需章节 / 最小长度 / 必须含图 / 必须含来源"的任何检查 | 【S】`src/core/document/` 仅做语法与安全校验 | 🔴 |
| P-30 | `SUMMARY.md` 是扁平列表，且链接文本取页面首个 `# ` 标题原文、不做规范化（产物中同一批链接有的带反引号有的不带） | 【S】`src/cli/artifacts.mbt:46-61, 156-162`；【A】`SUMMARY.md` | 🟡 |
| P-31 | 单文件模式才有 `## Contents`，单页永远没有 TOC | 【S】`src/cli/artifacts.mbt:169-180` | 🟡 |
| P-32 | 没有术语表 / FAQ / 快速开始 / 部署运维 / 配置管理 / 测试与质量 等规格要求的页面种类 | 【P】product-spec §5.3；【A】 | 🟠 |

### 3.6 生成流程与提示词 / 模板策略

| 编号 | 问题 | 证据 | 严重度 |
|---|---|---|---|
| P-33 | **所有页面共享同一个证据包**：`build_context_pack_checked` 固定 `page_id="global"`、`package_root=""`，8 页复用同一 pack；按包收敛的 `build_context_pack_checked_for` 存在但 generate 不用（只有 update 用） | 【S】`src/app/usecases/generate.mbt:161, 229, 572-576`；`update.mbt:1635` | 🔴 |
| P-34 | 证据**不做检索**：`rrf_score` 硬编码 `0.0`，generate 明确不消费内存 BM25；排序退化为 evidence_id 字典序 | 【S】`src/app/usecases/generate.mbt:146-148, 608` | 🔴 |
| P-35 | 预算过小且与页面无关：`DEFAULT_TOP_K=10`、`DEFAULT_PAGE_CHAR_BUDGET=8000` 字符（≈2–3k token），无按页面种类的分档 | 【S】`src/core/context/selector.mbt:13, 19`；`generate.mbt:630` | 🔴 |
| P-36 | 用户提示词只有 4 行（包名 / Page kind / Include reason / 围栏证据），不含页面标题、章节骨架、schema、字数、图表、引用格式 | 【S】`src/app/usecases/generate.mbt:685-692` | 🔴 |
| P-37 | 系统提示词**禁止** frontmatter、自造链接、HTML、图片，且**未要求**标题层级/目录/表格/图/来源；与规格 §8.1–§8.3 直接冲突 | 【S】`src/core/context/context_pack.mbt:17-32` | 🔴 |
| P-38 | 输出协议与状态标签不一致：提示词要求 Markdown、`ModelRequest.schema = None`，但 `state.json` 写入 `prompt_version="page-json@1"` | 【S】`generate.mbt:711`、`update.mbt:638`；【A】`state.json` | 🟠 |
| P-39 | 无多轮/分阶段：plan 一次算完，每页一次独立调用；规格要求的"模块页先生成、架构页基于模块页摘要合成"未实现，overview 也看不到其它页的计划 | 【P】product-spec §7.1.2；【S】`generate.mbt:103-114, 200-356` | 🟠 |
| P-40 | 敏感扫描在 top-K 选择**之前**对**全量 chunk 语料**执行，且按"每个匹配"产生 finding，导致 684 条警告（占 report.json 98.7%） | 【S】`src/core/context/safety.mbt:792-807, 866-903`、`generate.mbt:161, 621, 627` | 🟠 |
| P-41 | `quality.require_citations` / `require_mermaid_check` / `coverage_warn_below` / `monorepo.max_deep_packages` 被解析与校验，但生成流水线**从不消费** | 【S】`src/app/usecases/config.mbt:325-367`；`generate.mbt` 中零引用 | 🟠 |

> 状态修正（2026-12-15）：P-38 已由 L2-1 闭环（见复核修订 #10 与 L2-1 交付）；P-40 的“扫描在 top-K 前”对基线 HEAD 成立、在当前工作区已移至选后（见复核修订 #8，L0-8 仅余分级/按文件聚合）。其余基线行号保留为问题清单原始证据。

### 3.7 质量验证指标

| 编号 | 问题 | 证据 | 严重度 |
|---|---|---|---|
| P-42 | `report.json` 的四项校验**恒为 0**：`build_report` 硬编码 `ValidationSummary::empty()`，与实际是否校验无关 | 【S】`src/app/usecases/generate.mbt:1419` | 🔴 |
| P-43 | 覆盖语义错误：`analyzed` 被注入为"全部 eligible"，`skipped` 恒空，因此 `uncovered` 恒为 0；535/535/0/0 不代表任何页面引用了这些文件 | 【S】`src/app/usecases/generate.mbt:1183-1200`、`src/core/reporting/coverage.mbt:187-198` | 🔴 |
| P-44 | 规格已定义的"文档证据覆盖率"（被页面事实证据实际引用的 eligible 文件比例）未实现，报告只有清单级覆盖 | 【P】system-architecture §8.2 | 🔴 |
| P-45 | 引用校验器已实现（含 `min_distinct_sources = 5`、fact 必须有证据、evidence 必须在快照内），但只在 IR 分支执行，默认路径永不进入 | 【S】`src/core/document/references.mbt:11, 71-175`；`generate.mbt:863-886` | 🔴 |
| P-46 | 页数下限警告（<6 页）不触发：8 页刚好越过阈值，掩盖了"只有 1 页是真页面" | 【S】`src/core/plan/pages.mbt:99-110`；【A】 | 🟠 |
| P-47 | 页面失败率、断言支持度、rubric 质量分未进入报告；`src/eval` 的 rubric/judge 未接入产品门禁 | 【S】`src/eval/rubric.mbt`、`src/eval/support.mbt` | 🟠 |
| P-48 | 产物噪声大：`report.json` 104KB 中 98.7% 是警告；`coverage.md` 21KB 只列了 535 个文件名，无任何覆盖语义 | 【A】 | 🟡 |

---

## 4. 根因分析

### 4.1 主根因链（一条链解释全部内容问题）

| 环节 | 现状 | 证据 | 后果 |
|---|---|---|---|
| ① 包识别 | 只认 `moon.mod`/`moon.mod.json` 等 11 种清单，**不认 `moon.pkg`** | 【S】`src/core/graph/manifest.mbt:36-57` | 24 个 `moon.pkg` 隐形（初稿误计 41），`src/**` 塌缩进根包 `""` |
| ② 嵌套 module | 不检查父目录是否已有清单；`testdata` 不在跳过名单；深度闸门 `>4` 恰好放行 4 层夹具 | 【S】`analyze.mbt:59-97`、`package_path.mbt:107-128` | 7 个夹具各成为独立包 |
| ③ 依赖边 | `MoonMod` 依赖解析直接返回空 | 【S】`dependency.mbt:428` | 0 条边、fan-in 全 0、无架构可画 |
| ④ 选页 | 每节点一页；`Auto` 作用域全收；页面数 = 节点数 | 【S】`plan.mbt:89-139`、`scope.mbt:84-88` | 8 页，其中 7 页是夹具 |
| ⑤ 证据作用域 | 全局唯一 pack（`page_id="global"`，`package_root=""`） | 【S】`generate.mbt:572-576, 161, 229` | 页面与自己的代码完全无关 |
| ⑥ 证据排序 | `rrf_score = 0.0`，不消费 BM25 | 【S】`generate.mbt:146-148, 608` | 排序退化为路径字典序 |
| ⑦ 证据预算 | `top_k=10` + `8000` 字符，超预算从尾部丢弃 | 【S】`selector.mbt:13, 19, 145-160` | 实际只剩 2 个 chunk（7790 字符） |
| ⑧ 提示词 | 4 行用户提示 + 8 条系统规则；禁止 frontmatter/链接/HTML；未要求图/表/目录；示例诱导 `ev-1` | 【S】`context_pack.mbt:17-32`、`generate.mbt:685-692` | 模型只能复述它唯一看到的两份文档 |
| ⑨ 输出协议 | 提示词要 Markdown、`schema=None`，`PageIr::parse_json` 必然失败 | 【S】`generate.mbt:711, 863-886` | 落入 fallback：原样发布、跳过引用校验 |
| ⑩ 渲染 | `Claim` 丢弃 `evidence_ids`；`LinkResolver` 死代码；frontmatter 只在 IR 分支注入 | 【S】`render.mbt:37-48`、`links.mbt:220-225` | 无来源链接、无 frontmatter、无映射表 |
| ⑪ 报告 | `ValidationSummary::empty()` 硬编码；`analyzed = 全部 eligible` | 【S】`generate.mbt:1419, 1183-1200` | 全绿报告掩盖全空产物 |

### 4.2 "已实现但未接线"清单（最高 ROI）

这批能力**已经写好并有测试**，只是没有任何产品路径调用它们。修复成本远低于新写：

| 能力 | 实现位置 | 未接线点 |
|---|---|---|
| Mermaid 安全子集解析/序列化（5 类图） | `src/core/document/mermaid.mbt:96-221` | PageIr 无 mermaid block；generate 无对象可校验 |
| 行号级引用链接（relative / remote / none） | `src/core/document/links.mbt:230-399` | `resolve`/`Citation::render` 非测试零调用 |
| 引用校验（fact 需证据、id 需在池、≥5 个不同源文件） | `src/core/document/references.mbt:71-175` | 只在 IR 分支执行，默认路径永不进入 |
| frontmatter 注入与校验（9 字段、系统值不可覆盖） | `render.mbt:318-350`、`frontmatter_validation.mbt:196-232` | 只在 IR 分支执行 |
| 按包收敛的证据构建 | `generate.mbt:580-`（`build_context_pack_checked_for`） | generate 用 `""`/`"global"`；只有 update 用 |
| 页面 IR 严格 JSON 解析（拒未知字段/重复键） | `src/core/document/parse.mbt:191-412` | 提示词不要求 JSON、`schema=None` |
| `[quality]` 三个开关 | `src/app/usecases/config.mbt:347-367` | 生成流水线零引用 |
| `monorepo.max_deep_packages` / thin 包 | `project_config.mbt:333-338` | 规划器不消费；`thin_packages` 硬编码 `[]` |
| rubric / 断言支持度评测 | `src/eval/rubric.mbt`、`src/eval/support.mbt` | 未接入产品门禁与报告 |
| `mw validate`（links + references + mermaid） | `src/app/usecases/validate.mbt:47-73` | 无 IR sidecar 时标记 `unverified`，且不在生成门禁内 |

### 4.3 与规格的差距（不是"规格没写"，是"实现没做到"）

| 规格要求 | 出处 | 现状 |
|---|---|---|
| 架构页必需，含 Mermaid 架构图 | product-spec §5.3、§3.1.4 | 无架构页、0 图 |
| 页面种类 7 类（概览/架构/模块/关键流程/API配置部署/术语表FAQ/覆盖率报告） | product-spec §5.3 | 只有 5 种"包角色"，实际只产出 1 类 |
| frontmatter 9 字段 | product-spec §8.1 | 无 |
| 引用格式 `[path#Lx-Ly](../path#Lx-Ly)`，行号必须真实存在 | product-spec §8.2 | 裸 `(ev-1)`，无链接 |
| 每页至少引用 5 个不同源文件 | product-spec §8.2 | 校验器已实现但未执行；实际 2 个 |
| Mermaid 5 类图 + 校验 + 一次自动修复 + 失败降级 | product-spec §8.3 | 校验器已实现但无对象；无修复/降级 |
| 模块页先生成、架构页基于模块页摘要合成 | product-spec §7.1.2 | 未实现 |
| 引用有效率 100%、Mermaid 校验通过率 100%、代码文件覆盖率 ≥90% | product-spec §9.1 | 报告恒 0 / 恒 100%（假绿灯） |
| 文档证据覆盖率（区别于索引率） | system-architecture §8.2 | 未实现 |
| 包可见性 `(deep+thin)/recognized = 100%` | system-architecture §8.2 | thin 恒空、无 deep 判定 |

---

## 5. 第一性原理：一份"由代码生成的架构 wiki"必须满足什么

### 5.1 读者要回答的六个问题

一份仓库 wiki 的价值，取决于它能否让陌生读者在有限时间内回答：

1. **这是什么、解决什么问题**（定位、入口、快速开始）
2. **结构如何**（分层、模块边界、依赖方向、运行时拓扑）
3. **关键流程怎么走**（数据流、调用链、状态机、事务）
4. **怎么用 / 怎么改**（公开 API、SPI 扩展点、配置、构建与部署）
5. **怎么验证 / 怎么排障**（测试体系、门禁、常见故障）
6. **我凭什么信你**（每条结论可点到源文件与行号）

**推论**：这六问各自对应一类页面，且第 6 问是**横切所有页面**的约束。当前实现只覆盖了第 1 问的一个片段，且第 6 问完全失效。

### 5.2 三条不可让渡的原则

| 原则 | 含义 | 对实现的硬约束 |
|---|---|---|
| **结构必须机器算** | 包、依赖、入口、层级、公开符号、文件归属必须由确定性代码产出 | 模型不得"猜"架构；依赖边为 0 时必须显式降级告警，而不是让模型编 |
| **叙述必须绑定证据** | 每条事实性结论必须能落到 `path#Lx-Ly` | 证据必须与页面作用域相关、可见、带行号；模型不得生成路径/行号 |
| **来源必须系统注入** | 引用链接、frontmatter、`<cite>`、来源块由渲染器生成 | 模型只提供 `evidence_ids`；`LinkResolver` 必须是渲染路径的必经环节 |

### 5.3 由此推出的"页面契约"

页面契约 = 机器可判的结构要求 + 人工可判的叙述要求。当前实现两者皆无，因此质量无法被约束也无法被度量。

```text
每页必须满足（机器可判）：
  1. frontmatter 9 字段齐全且等于系统值（模型不可覆盖）
  2. 标题 + 页首引用块（列出本页实际引用的源文件）
  3. 目录（与实际 H2 一致）
  4. 页面种类对应的必需章节骨架（见 §6.2）
  5. ≥1 个 mermaid 图（架构/流程/模块类页面），且每个图有来源
  6. ≥5 个不同源文件引用（规格既有），其中源码引用占比 ≥ 60%
  7. 无悬空 evidence id、无未解析链接、无坏图
  8. 字符数下限（按种类分档）
```

---

## 6. 优化方案

分层设计：L0 止血（不改冻结契约）→ L1 结构 → L2 表达与追溯 → L3 校验与指标 → L4 评测与对齐。每条给出目标、涉及模块、关键接口草案、风险与验收。

### 6.1 L0 止血（不改契约，1–2 天，先让产物不再误导人）

| 编号 | 方案 | 涉及模块 | 验收 | 状态（2026-12-15） |
|---|---|---|---|---|
| L0-1 | **证据按页面作用域收敛**：`generate` 改用 `build_context_pack_checked_for(chunks, package_root, page_id)`；根包页面至少按"顶层目录 + 文档"分片 | `src/app/usecases/generate.mbt` | 夹具页的证据中出现该夹具自己的文件；`report.json` 记录每页 evidence ids | 已完成（每页作用域与报告 records 已测；真实自跑根页仅 4 块/无 docs，多样性缺口转 L2-8，见交付文档 §4） |
| L0-2 | **证据真实排序**：废除 `rrf_score=0.0`；用 BM25（页面标题/包名/入口名作为 query）+ 结构信号（入口、扇入、公开符号、被引用次数）合成得分 | `generate.mbt`、`src/core/retrieval/` | 同一仓库两次运行选中的证据集合稳定；夹具页不再命中 `.dsh/**` | 已完成（BM25 + 确定性结构加权；两次运行一致与夹具无 `.dsh/**` 回归通过） |
| L0-3 | **预算与页面挂钩**：`SelectorPolicy` 改为按页面种类分档（架构 32k、模块 16k、叶子 8k 字符），并把"结构化证据"（包清单、依赖边、入口、符号表）优先进包 | `src/core/context/selector.mbt`、`context_pack.mbt` | 单页输入 token 从 ~3.3k 提升到 ≥12k；report 记录每页预算 | 已完成（分档已接线并记录每页 top_k/budget；**L1 修正**：多页 PageJson 下字符预算下限须为 5×8000=40000，当前架构 `32/48000`、其余 `24|12/40000`，见复核修订 #13 与 L1 交付；token 下限未直接用分词器实测标 unverified） |
| L0-4 | **提示词与 evidence id 对齐**：删除 `(e.g. ev-1)` 误导示例；证据块改为 `id=<n> path=<p> lines=<a>-<b> lang=<l>`；明确"只能引用给定 id，不得自造" | `context_pack.mbt`、`prompt.mbt` | 产物中不再出现未定义的 `ev-N` | 已完成（围栏头格式与规则 6 已测；修复自跑发现的 `lines`/`lang` 码点输出缺陷并补回归） |
| L0-5 | **报告不再谎报**：`build_report` 注入真实校验结果；`tool_version` 改为 `CLI_VERSION`；`commit` 为空时写明原因而非留 null | `generate.mbt`、`src/core/reporting/` | 报告四项计数与 `mw validate` 实际结果一致 | 已完成（真实 ValidationSummary + not_run + tool_version 0.1.4 + commit_reason；见交付文档 §1/§3） |
| L0-6 | **覆盖语义修正**：`analyzed` 改为"被至少一个页面证据引用"，新增 `indexed`；`uncovered` 列出未覆盖文件与原因 | `reporting/coverage.mbt`、`generate.mbt` | 本仓库 `uncovered` 显著大于 0（当前为 0 属假绿灯） | 已完成（自跑 eligible=709/indexed=629/analyzed=4/uncovered=625 且条目带原因；旧 wiki 残留不计） |
| L0-7 | **夹具/测试/归档不再建页**：图层跳过名单增加 `testdata|fixtures|test|tests|__tests__|examples|samples|docs/tasks|benchmarks|.github|.dsh|.trae`；清单位于 `testdata`/`fixtures` 下的包不产生页面候选 | `src/core/graph/package_path.mbt`、`analyze.mbt` | 7 个夹具页消失；`scope.json` 的 `excluded_packages` 记录原因 | 已完成（skip 列表 + skipped_package_manifests + scope 原因回归；Phase 0 自跑仅 overview 1 页，L1 后为 18 页且夹具页仍为 0） |
| L0-8 | **告警降噪**：敏感扫描移到 top-K 选择之后；finding 按文件聚合而非按匹配；分级为 info/warn | `src/core/context/safety.mbt`、`app/usecases/pipeline.mbt`、`core/reporting/report.mbt` | 警告数从 684 降到按文件聚合行数；`report.json` 体积下降 >90% | 已完成：扫描只在页面选中的 `selected_table` 上执行；`SensitiveSeverity`（private_key/access_token=warn，dotenv/high_entropy=info）+ `aggregate_sensitive_findings` 按文件聚合；报告 `sensitive_scan.severity/files` additive 输出；回归 `safety_test.mbt`/`sensitive_scan_test.mbt`【S】【A】 |

> **立即可用的止血配置**（无需改代码，写入仓库 `.moonwiki.toml`）：见 [附录 C](#附录-c立即可用的止血配置)。

### 6.2 L1 结构层（让"架构"与"模块"真实存在）

| 编号 | 方案 | 要点 | 状态（2026-12-15） |
|---|---|---|---|
| L1-1 | **包识别支持 `moon.pkg`** | 在 `ManifestKind` 增加 `MoonPkg`；`moon.pkg` 目录即包根；同一 module 下的包共享 `PackageNode.module_id`；嵌套 `moon.mod` 若位于 `testdata/fixtures` 则不建包。**这是让 `src/**` 产生页面的唯一前提** | **已完成**【S】【A】：`manifest.mbt:25,49,84`、`analyze.mbt:111,152,180,298`、`pipeline.mbt:391`；回归 `recognition_test.mbt:202,239,261`；见 [L1 交付](wiki-generation-quality-optimization-l1-1-l2-delivery.md) |
| L1-2 | **依赖边解析 `moon.pkg` 的 import 块** | 真实语法为 `import { "module/pkg" @alias }`（可多块、含注释、可选别名；跳过 `for "test"/"wbtest"` 条件块），映射到同一快照内的包；产出 `core → app → api → platform` 层间边；解析失败必须产出显式 `malformed_manifest` / `unresolved_dependency` 警告而非静默 0 边 | **已完成**【S】【A】：`dependency.mbt:419-703,932-997`；回归 `dependency_test.mbt:328,360,384,407`；自仓实测 66 条内部边、0 畸形/未解析；见 [L1 交付](wiki-generation-quality-optimization-l1-1-l2-delivery.md) |
| L1-3 | **引入"文档种类"（DocKind）** | `Overview / Architecture / Layer / Module / Flow / Api / Config / Ops / Testing / Glossary / Faq / Coverage / Index`。包不再是页面本身，而是 `Module` 页的输入 | **已完成**【S】【A】：`core/document/page_contract.mbt` 13 种 DocKind + 阈值/章节；`core/plan/types.mbt` `PagePlan.doc_kind/parent_id/children/section_path`；规划器映射 Overview/Architecture/Module；回归 `tree_test.mbt`/`page_contract_test.mbt`。边界：其余 DocKind 未由规划器产出 |
| L1-4 | **文档树规划** | `PageSpec` 增加 `parent_id / children / doc_kind / section_path`；页面 ID 采用路径式 slug（`architecture/layers/core/graph`）；输出目录树 + 同名索引页；`SUMMARY.md` 改为嵌套导航 | **已完成**【S】【A】：`plan.mbt` `attach_tree_links` + `tree_page_id`；`cli/artifacts.mbt` 树路径/嵌套 `SUMMARY`/目录索引页/sidecar 镜像；回归 `tree_test.mbt`、`tree_layout_test.mbt`（含嵌套 `--out wiki/v2`） |
| L1-5 | **页面契约与模板** | 每种 DocKind 定义必需章节骨架（如 Module：定位与职责 / 文件与符号 / 依赖与被依赖 / 关键流程 / 常见改动点 / 排障），由渲染器保证存在，模型只填内容 | **已完成**【S】【A】：`core/document/page_template.mbt` 保证 H1/Toc/必需章节/兜底图；生成/更新 PageJson 渲染前套用；回归 `page_template_test.mbt`。边界：缺失章节以 `待补充：` 占位补齐，占位率未单独检测 |
| L1-6 | **分层摘要（两阶段生成）** | 先出模块页（结构化摘要：职责、公开接口、依赖、关键类型），再由架构页**基于模块页摘要 + 依赖图**合成；overview 最后生成。符合 product-spec §7.1.2 | **已完成**【S】【A】：`generate.mbt` `synthesis_rank`/`module_page_summary`/`phase_context_for_page`（模块摘要+依赖边注入 Architecture/Overview；generate 与 update 共用）；回归 `synthesis_test.mbt` 2 项。边界：根清单仓库根页固定 Overview，不产出独立 Architecture 页 |
| L1-7 | **包/文件角色分类（role）** | `product / test / fixture / generated / archive / tooling / config / doc`；只有 `product` 产生模块页；`test` 可作证据但不作页面主题；`fixture` 既不作页面也不作证据 | **已完成**【S】【A】：`core/graph/role.mbt` 8 类 + `classify_*`/`is_role_*`；`plan.mbt` 非 product manifest 包不建页并记录原因；`package_path.mbt` `is_skipped_evidence_path` 放行 test 证据、排除 fixture/generated/archive；回归 `role_test.mbt` 3 项、`package_path_test.mbt` |
| L1-8 | **薄包合并与厚包拆分** | 真正实现 `thin_packages`（按文件数/字节/符号数阈值并入父页）与"厚包按子目录/符号簇拆页"；`max_deep_packages` 真正生效 | **部分完成**【S】【A】：thin（非根 manifest 包、≤1 eligible 文件、≤4KiB、非 Architecture/Entry）并入祖先页并计入可见性；`max_deep_packages` 真正生效并给排除原因；回归 `tree_test.mbt`、`plan_test.mbt`。**厚包按子目录/符号簇拆分未实现**；thin 阈值未配置化 |

### 6.3 L2 表达与追溯层（让引用、图、表真正落地）

| 编号 | 方案 | 要点 | 状态（2026-12-15） |
|---|---|---|---|
| L2-1 | **默认输出 JSON PageIr** | 提示词改为"只输出符合 schema 的 JSON"；`ModelRequest.schema` 传入 schema；Markdown 仅作为显式降级（`--output-format markdown`）并强制告警 + 不得声称引用已校验 | **已完成**【S】【A】：默认 `PageJson`+schema+严格解析/扣留；Markdown 显式降级告警+`references not_run`；state/指纹协议一致；见复核修订 #10 与 [L2-1 交付](wiki-generation-quality-optimization-l2-1-delivery.md) |
| L2-2 | **PageIr 扩展 block** | 新增 `mermaid`（受限 AST 或源码 + 解析）、`table`、`code`、`list`、`callout`、`toc`、`citation`（携带 `evidence_ids`）；解析器保持"未知字段即拒绝" | **已完成**【S】【A】：10 种 block 严格解析，`PageIr::cited_evidence_ids` 统一取证，`PAGE_IR_SCHEMA`/提示词同步；见复核修订 #14 与 [L2-2/L2-3 交付](wiki-generation-quality-optimization-l2-2-l2-3-delivery.md) |
| L2-3 | **渲染器落地引用** | `Claim.evidence_ids` → `[path:Lx-Ly](../path#Lx-Ly)`；页首生成引用文件块；每节末生成"本节来源"；图后生成"图表来源"；`--source-links relative|remote|none` 真正生效 | **已完成**【S】【A】：`LinkResolver`/`Citation::render`/`render_body_with_citations` 落地页首/行内/图表/表格/本节来源；`relative|remote|none` 生效且无效 remote 策略 0 调用 fail-fast；见复核修订 #14 与 [L2-2/L2-3 交付](wiki-generation-quality-optimization-l2-2-l2-3-delivery.md) |
| L2-4 | **frontmatter 系统注入** | 9 字段由系统写入，模型不可覆盖；`sources` 由实际接受的 evidence 去重排序生成 | **已完成**【S】【A】：`render.mbt` `render_frontmatter` 固定 9 字段、sources 来自 accepted evidence ids；`frontmatter_validation.mbt` 严格/shape 校验缺失/畸形/类型/系统覆盖/未知字段/canonical sources；回归 `frontmatter_validation_test.mbt`（本批 8 项）。边界：显式 Markdown 降级页无 frontmatter |
| L2-5 | **图表由结构数据驱动** | 分层图、依赖图、模块文件图由图数据确定性生成骨架，模型只填标签/分组；模型自绘图必须过安全子集校验 | **部分完成**【S】【A】：`core/graph/diagram.mbt` 确定性 dependency/layer/module-file 图 + `structure_diagram_for_page` 在模板缺图时兜底（带 evidence id）；回归 `diagram_test.mbt` 3 项。边界：仅兜底骨架，模型自带合法图仍保留，未做“系统定结构、模型只填标签”的强制编排 |
| L2-6 | **坏图修复与降级** | 校验失败 → 一次自动修复 → 仍失败则替换为文字说明 + 报告警告，绝不输出坏图 | **已完成**【S】【A】：`repair_mermaid_blocks` 对渲染后 Markdown 做一次确定性规范化，仍失败替换为文字说明+warning；`mermaid_test.mbt` 4 项、`generate_test.mbt` 2 项。边界：PageJson 中非法 Mermaid 在解析阶段即拒绝并按 `malformed-json` 整页扣留（非单图降级） |
| L2-7 | **目录与导航** | 每页 TOC（与实际标题一致）；`SUMMARY.md` 嵌套；单文件模式保持 `## Contents` | **已完成**【S】【A】：`Toc` block 由标题确定性展开且契约校验一致；`artifacts.mbt` 嵌套 SUMMARY/目录索引/单文件 `## Contents`；回归 `tree_layout_test.mbt`、`ir_extended_test.mbt`。边界：P-30 标题仍取 H1 原文未规范化 |
| L2-8 | **证据可见性** | 证据块携带 `path / lines / lang / symbol`；对长文件按符号边界切块而非固定 200 行 | **部分完成**【S】【A】：`Chunk::symbol` + 证据元数据/围栏头 `symbol=`；默认策略行上限触发时长代码文件在符号边界回切；回归 `evidence_symbol_test.mbt` 3 项。**长文档分块未做**（仍固定行/字节切块） |

### 6.4 L3 校验与指标层（让"全绿"可信）

| 编号 | 方案 | 要点 | 状态（2026-12-15） |
|---|---|---|---|
| L3-1 | **校验进入生成门禁** | IR 分支的 references/links/mermaid/frontmatter 结果写入报告；blocking 项不得静默通过；`--strict` 下非零退出 | **已完成**【S】【A】：PageJson 五项真实校验（links/references/mermaid/frontmatter/contract）+扣留+`not_run` 修正；`mw validate --strict` exit 6；契约失败页保留 `validation_items`（Contract 类别）；见 [L3-1/L3-2 交付](wiki-generation-quality-optimization-l3-1-l3-2-delivery.md) 与本轮 [L1-3～L3-6 交付](wiki-generation-quality-optimization-l1-3-l3-6-delivery.md) |
| L3-2 | **页面契约校验器** | 新增 `validate_page_contract(page, doc_kind)`：必需章节、图数、来源数、字符下限、frontmatter、目录一致性 | **已完成（已接入真实门禁）**【S】【A】：`DocKind` 13 种 + 契约校验器（章节/图/图来源/来源数/字数/TOC/frontmatter；可选 `available_sources` 小作用域豁免）；PageJson 生成阻断扣留；`mw validate --strict` 按树路径/IR 推导 DocKind 执行契约并 exit 6；模板化 IR 侧车 `PageIr::to_json`；回归 `page_contract_test.mbt`、`generate_test.mbt`、`validate_l3_test.mbt`、`page_ir_json_test.mbt`；真实 provider 契约通过率 `unverified` |
| L3-3 | **覆盖三层语义** | `eligible / indexed / documented` 分开报告；`documented` = 被页面证据实际引用的文件比例；未覆盖清单带原因 | **已完成**【S】【A】：`coverage.mbt` `documented`/`documented_paths`/`with_documented`；generate/update 注入 `processed.cited_sources`；report/coverage.json `documented`/`documented_files`；回归 `coverage_test.mbt` 3 项；自跑 `documented=80/715`（真实模型口径 `unverified`） |
| L3-4 | **包可见性** | `(deep + thin) / recognized = 100%`，不满足即报告 + 警告 | **已完成**【S】【A】：`plan.pages.mbt` `package_visibility` + warning；generate/update 写入 `report.json.package_visibility` 与 coverage.json；回归 `tree_test.mbt`、`metrics_test.mbt`；实测默认 auto 18/25=72% 发出警告，`--max-pages 30` 25/25 无警告 |
| L3-5 | **引用质量指标** | 引用有效率、每页 distinct sources、源码引用占比、悬空 id 数、图来源覆盖率 | **已完成**【S】【A】：`reporting/metrics.mbt` `CitationPageMetrics`/`CitationQualitySummary` + report `citation_quality` additive（basis points）；`generate.mbt` `citation_metrics_of`；回归 `metrics_test.mbt` 2 项。边界：仅报告指标，未做 ≥60% 阈值门禁 |
| L3-6 | **产物降噪** | `report.json` 警告聚合为"类别 × 计数 × 样例"；`coverage.md` 只列未覆盖与原因，不列全部文件名 | **已完成**【S】【A】：`report.mbt` `WarningGroup`/`group_warnings` + `report.json.warning_groups`（保留原 `warnings` 兼容）；`coverage.md` 仅汇总/scope 排除/skipped 原因/未覆盖清单与原因（不列 analyzed/skipped 全量文件）；回归 `coverage_test.mbt`（`coverage markdown lists uncovered and reasons without full file dumps`）【S】【A】 |

### 6.5 L4 评测与对齐层

| 编号 | 方案 | 要点 |
|---|---|---|
| L4-1 | **rubric 入门禁** | 复用 `src/eval/rubric.mbt` 与 `support.mbt`；发布候选必须跑 L3 rubric + 断言支持度 |
| L4-2 | **固定基准集** | 至少 3 个仓库（含 moonwiki 自身）× 固定 commit × 固定模型；指标不得相对上一版下降 |
| L4-3 | **与 repowiki 同口径对比** | 用本文 §2 的同一套统计脚本对两侧产物打分，作为阶段性对齐度量（明确标注"形态对比"而非"质量分"） |
| L4-4 | **人工抽样** | 每版抽 10 页，核对断言支持度与图的可读性 |

---

## 7. 优先级排序

影响 = 对"架构呈现/追溯/图表/过滤/密度/指标"六个目标的覆盖度；成本 = 涉及模块数与契约变更风险。

| 优先级 | 项 | 影响 | 成本 | 依赖 | 理由 |
|---|---|---|---|---|---|
| **P0** | L0-1 证据按页面收敛 | 极高 | 低 | — | 所有内容问题的唯一直接来源 |
| **P0** | L0-2 证据真实排序 | 极高 | 低 | — | 与 L0-1 同源；不改则"收敛"仍选错文件 |
| **P0** | L0-5 报告不再谎报 | 极高 | 低 | — | 假绿灯会掩盖后续所有改进 |
| **P0** | L0-6 覆盖语义修正 | 高 | 低 | — | 同上 |
| **P0** | L0-7 夹具/测试/归档不建页 | 高 | 低 | — | 用户明确要求；直接消灭 7 个无用页 |
| **P0** | L2-1 默认 JSON PageIr | 极高 | 中 | — | 引用/图/表/frontmatter/校验的总开关 |
| **P1** | L1-1 包识别支持 `moon.pkg` | 极高 | 中 | — | 没有它就没有模块页 |
| **P1** | L1-2 依赖边解析 | 高 | 中 | L1-1 | 架构图的唯一依据 |
| **P1** | L2-2 PageIr 扩展 block | 高 | 中 | L2-1 | 图/表/代码/目录的载体 |
| **P1** | L2-3 渲染器落地引用 | 高 | 中 | L2-1 | 追溯关系的落地 |
| **P1** | L1-3/L1-4 文档种类与文档树 | 高 | 中高 | L1-1 | 从"每包一页"转向"主题树" |
| **P1** | L3-1/L3-2 校验入门禁 + 页面契约 | 高 | 中 | L2-1 | 让质量可约束 |
| **P2** | L0-3 预算分档 | 中高 | 低 | L0-1 | 提升信息密度 |
| **P2** | L0-4 提示词与 id 对齐 | 中 | 低 | — | 消除伪造 id |
| **P2** | L1-5/L1-6 页面模板与分层摘要 | 高 | 中高 | L1-3 | 架构页质量的决定因素 |
| **P2** | L1-7/L1-8 role 分类与薄厚包 | 中 | 中 | L1-1 | 页面数量与噪声控制 |
| **P2** | L2-4/L2-5/L2-6 frontmatter、图驱动、坏图降级 | 中高 | 中 | L2-2 | 表达层完整度 |
| **P2** | L3-3/L3-4/L3-5 指标体系 | 中高 | 中 | L3-1 | 可度量 |
| **P3** | L0-8 告警降噪 | 中 | 低 | — | 体验与产物体积 |
| **P3** | L2-7 目录与导航 | 中 | 低 | L1-4 | 可读性 |
| **P3** | L4-1/L4-2/L4-3 评测与基准 | 中 | 中 | L3-* | 长期防回归 |

**关键路径**：L0-1/L0-2（证据）→ L2-1（协议）→ L1-1/L1-2（结构）→ L2-2/L2-3（表达）→ L3-1/L3-2（门禁）。L0-5/L0-6/L0-7 可并行且互不依赖。

**状态（2026-12-15 晚）**：L0-1～L0-8、L2-1、L1-1/L1-2、L2-2/L2-3、L3-1/L3-2（契约门禁已接线）、L1-3/L1-4/L1-5/L1-6/L1-7、L2-4/L2-6/L2-7、L3-3/L3-4/L3-5/L3-6 **已完成**；L1-8（thin 已做、**厚包拆分未做**）、L2-5（结构图仅兜底）、L2-8（符号头/代码切块已做、**长文档分块未做**）为**部分完成**；L4-* 未开始；真实 provider 页面契约通过率/内容质量仍 `unverified`。任务 C（`--out` 深度单一规则 + 绝对 out 拒绝）已完成。本轮门禁（隔离 TEMP）：`moon test` 1694 passed, `gate.mbtx` PASS，详见 [L1-3～L3-6 交付](wiki-generation-quality-optimization-l1-3-l3-6-delivery.md)。

---

## 8. 验证标准

所有阈值均为**首版目标**，需在首个实现版本上校准后写入规格；未实测前一律标注 `unverified`。

### 8.1 结构门禁

| 指标 | 阈值 | 判定 |
|---|---|---|
| 文档树深度 | ≥ 3 | 机器 |
| 顶层必需页面 | Overview、Architecture 必存在 | 机器 |
| 页面种类覆盖 | 规格 §5.3 的必需种类全部存在（概览/架构/模块/流程/API配置部署/术语表FAQ/覆盖率） | 机器 |
| 页面数 | S 6–10 / M 10–18 / L 15–25，硬上限 30 | 机器 |
| 包可见性 | `(deep + thin) / recognized = 100%` | 机器 |
| 模块页覆盖 | 每个 `role=product` 的包至少被一个 Module 页覆盖 | 机器 |
| 页面契约通过率 | 100%（必需章节、frontmatter、目录一致） | 机器 |

### 8.2 追溯门禁

| 指标 | 阈值 | 判定 |
|---|---|---|
| 引用定位有效率 | 100%（路径存在、行号在文件范围内、commit 匹配） | 机器 |
| 每页不同源文件数 | ≥ 5（规格既有；不足时必须记录豁免） | 机器 |
| 源码引用占比 | ≥ 60%（`src/**` 或等价产品代码；repowiki 实测 83%） | 机器 |
| 行号级引用 | 每页 ≥ 1；架构页 ≥ 10 | 机器 |
| 悬空 evidence id | 0 | 机器 |
| 断言支持度 | ≥ 90%（judge + 人工抽样） | 人工/L3 |

### 8.3 图表门禁

| 指标 | 阈值 | 判定 |
|---|---|---|
| 发出图校验通过率 | 100%（安全子集） | 机器 |
| 架构页图数 | ≥ 2 | 机器 |
| 模块/流程页图数 | ≥ 1 | 机器 |
| 图类型覆盖 | 全站 ≥ 3 类 | 机器 |
| 图来源覆盖率 | 100%（每图 ≥ 1 个 evidence） | 机器 |
| 坏图输出 | 0（必须降级为文字 + 警告） | 机器 |

### 8.4 过滤门禁

| 指标 | 阈值 | 判定 |
|---|---|---|
| `role=fixture` 的页面 | 0 | 机器 |
| 以 `testdata/fixtures` 路径为主题的页面 | 0 | 机器 |
| 测试文件作为页面主题 | 0（可作为证据） | 机器 |
| eligible 构成报告 | 必须按 role 分类列出（product/test/fixture/generated/archive/tooling/config/doc） | 机器 |
| 归档目录（`docs/tasks/**` 等）建页 | 0 | 机器 |

### 8.5 覆盖门禁

| 指标 | 阈值 | 判定 |
|---|---|---|
| documented coverage | 首版 ≥ 60%，目标 ≥ 90%（规格 §9.1） | 机器 |
| indexed coverage | 100%（范围内） | 机器 |
| 未覆盖清单 | 必须逐项带原因 | 机器 |
| "假绿灯"项 | 全部消除（见 8.7） | 机器 |

### 8.6 质量门禁

| 指标 | 阈值 | 判定 |
|---|---|---|
| rubric 质量分 | ≥ 70（CodeWikiBench 口径，复用 `src/eval/rubric.mbt`） | L3 |
| 每页字符数 | Module ≥ 4000、Architecture ≥ 8000（首版目标） | 机器 |
| 每页标题数 | ≥ 8 | 机器 |
| 人工抽样 | 每版 10 页，断言支持度与图可读性 | 人工 |

### 8.7 反向验证：必须消除的"假绿灯"

| 假绿灯 | 现状 | 修复后判定 |
|---|---|---|
| 校验四项全 0 | 硬编码 `empty()` | **已修复（L3-1）**：PageJson 路径的 links/references/mermaid/frontmatter 为真实校验结果与 checked 计数，blocking 失败页面保留 finding 并扣留；整批未执行的类别写 `not_run`（固定顺序），显式 Markdown 降级仍如实 `references`/`frontmatter not_run` |
| `uncovered = 0` | analyzed = 全部 eligible | **已修复（L0-6）**：`eligible / skipped / indexed / analyzed / uncovered` 分开统计，未覆盖条目带原因；documented coverage 口径与引用实际统计见 L3-3 待办 |
| `prompt_version = page-json@1` | 实际走 Markdown | **已修复（L2-1）**：状态/策略哈希/指纹随真实协议取 `page-json@1` 或 `markdown-fallback@1`；显式 Markdown 降级强制告警且 `references not_run` |
| `[quality]` 开关 | 解析但不消费 | 要么消费，要么从配置面移除（待办） |
| `thin_packages = []` | 硬编码 | 要么实现，要么从报告移除（待办） |
| 页数 8 ≥ 6 不警告 | 阈值只看数量 | 增加"必需页面种类缺失"警告（待办） |
| `tool_version = moonwiki-m1` | 硬编码占位 | **已修复（L0-5）**：使用真实工具版本（`moonwiki 0.1.4`） |
| `commit = null` | 无绑定 | **已修复（L0-5）**：真实 commit 或显式 `commit_reason`（本地目录为 `local-directory-no-commit`） |

### 8.8 回归基准

- 固定仓库集（≥3，含 moonwiki 自身）、固定 commit、固定模型与参数；
- 每次发布候选跑同一套指标，**任一指标不得相对上一版下降**；
- 冷/暖缓存分开报告；至少报样本数、p50、p95、失败率。

---

## 9. 分阶段落地建议

| 阶段 | 目标 | 交付物 | 退出条件 | 回滚 |
|---|---|---|---|---|
| **Phase 0 止血**（1–2 天） | 产物不再误导人；夹具页消失；证据与页面相关 | L0-1、L0-2、L0-5、L0-6、L0-7（+ L0-4、L0-8 可选） | 夹具页 0；报告校验计数真实；documented coverage 显著 < 100%；同仓库两次运行证据集合稳定 | 改动集中在 `generate.mbt`/图跳过名单，可单提交回滚 |
| **Phase 1 结构**（1–2 周） | 模块与架构真实存在 | L1-1、L1-2、L1-3、L1-4 | `src/**` 产生模块页；MoonBit 依赖边 > 0；文档树深度 ≥ 3；`plan_hash` 对同一 commit 稳定 | 页面集合变化属破坏性变更，需版本化 `plan` 规则版本 |
| **Phase 2 表达与追溯**（2–3 周） | 引用、图、表、frontmatter 落地 | L2-1 … L2-6 | 默认走 IR；每页 ≥5 源文件；≥1 图且校验通过；引用链接可点击且行号有效 | Markdown 降级路径保留为逃生舱 |
| **Phase 3 指标与门禁**（1–2 周） | 质量可约束、可度量 | L3-1 … L3-6 | `mw validate --strict` 接入 CI；页面契约通过率 100%；假绿灯清单清零 | 门禁可先 warn-only 运行一个版本 |
| **Phase 4 对齐与打磨**（持续） | 逼近 repowiki 形态 | L1-5、L1-6、L1-8、L2-7、L4-* | rubric ≥ 70；与 repowiki 同口径统计差距收敛；术语表/FAQ/运维页齐备 | — |

**并行建议**：Phase 0 与 Phase 1 的调研可并行；Phase 2 依赖 Phase 1 的页面种类（否则 block 设计会返工）；Phase 3 可在 Phase 2 进行中先行搭建（校验器多为纯函数）。

**契约影响**：`api:spi@v2` 不需要改动；`api:session@v2` 的 `ScopeManifest`/`PagePlan` 需 additive 扩展（`doc_kind`、`parent_id`、`section_path`）；`state.json` schema v1 需评估是否升版（页面 ID 从包路径变为路径式 slug，属破坏性）。**冻结契约变更必须先走契约评审，不得在实现中顺手改。**

---

## 10. 风险、红线与不做的事

### 10.1 不可触碰的红线

- **引用必须走 `evidence_id` 白名单映射**；模型不得直接制造路径、行号、HTML、链接。L2-3 的链接必须由 `LinkResolver` 从已接受 evidence 生成。
- **信任域**：仓库内 `.moonwiki.toml` 不得提供 `base_url/api_key_env/proxy/pricing`；凭据不得进入 URL/argv/日志/缓存。
- **预算**：任何模型尝试前 `BudgetLedger.reserve`，结束 `settle`；provider 不自重试。提高单页预算必须同步调整成本估算与上限。
- **确定性**：`plan_hash` / `generation_fingerprint` 不得含时间戳、run ID、事件顺序、估算费用。证据排序引入 BM25 后必须保证同输入同输出。
- **core 纯函数**：`core/**` 不得 import app/api/cli/platform，不得访问 fs/网络/时钟/环境变量。新增结构抽取必须保持纯函数。
- **开发期禁真实模型 API 与外部网络**；只用 L0/L1 离线测试 + Recording/Replay。

### 10.2 明确不做

- 不做聊天/问答/RAG Chat（规格非目标）。
- 不引入向量库；BM25 足够，embedding 维持 v0.2。
- 不为"凑够 5 个引用"伪造引用（校验器已有 `SourceExemption` 豁免机制，必须保留）。
- 不宣称未实测的质量、延迟、成本；无法验证的结论标注 `unverified`。
- 不在本文框架内改动 `docs/tasks/**`（只读归档）。

### 10.3 主要风险

| 风险 | 影响 | 缓解 |
|---|---|---|
| 包识别改为 `moon.pkg` 后页面数暴涨 | 成本与时间失控 | 预算分档 + 薄包合并 + `max_deep_packages` 真正生效 + `--max-pages` 兜底 |
| 证据预算提升导致成本上升 | 违反成本目标 | 按 DocKind 分档 + 成本预估前置 + `--dry-run` 校准 |
| IR 严格解析导致失败率上升 | 页面失败 | 一次自动修复 + Markdown 降级 + 失败页占位与报告 |
| 页面 ID 变更破坏 `state.json` 兼容 | 增量更新失效 | 升版 + 迁移说明 + 旧 state 显式失败而非静默错配 |
| 结构抽取误判（把夹具当产品） | 噪声回归 | role 分类可覆盖 + 过滤门禁（§8.4）持续校验 |

---

## 11. 未验证与开放问题

1. `commit=null` 的成因（本地目录源 / commit 解析失败 / 设计如此）——需确认后决定是否阻塞"引用行号必须存在于指定 commit"。
2. `deepseek-chat` 在"证据充分 + IR 协议"下的实际页面质量——本轮无法评估，属【E】。
3. repowiki 的页面契约是否可完全复制（其 `<cite>`/目录/来源块是渲染约定还是模型自由产出）——闭源不可见。
4. `moon.pkg` import 语法已完成调研并在 L1-2 落地（运行时 `import { "module/pkg" @alias }`、注释、多块、`for "test"/"wbtest"` 跳过）；其他未来条件目标/语法扩展目前会产出显式 `malformed_manifest` 警告，尚不做自动猜测。
5. 页面数从 8 提升到 15–25 后，单仓库成本与耗时是否仍在规格目标内（≤$3 / p50 ≤10 分钟）——需实测。
6. 分层摘要（两阶段）是否需要新的预算与缓存语义（摘要本身是否进 `generation_fingerprint`）。
7. `FileKind` 已有 `Test` 但 `*_wbtest.mbt` 归为 `Source`——是缺陷还是有意，需确认。

---

## 附录 A：证据索引

### A.1 关键源码位置

> 以下为基线 `42c7f91` 的问题定位锚点，保留作原始证据；已完成项（Phase 0、L2-1、L1-1/L1-2）的当前实现行号见各交付记录。

| 主题 | 位置 |
|---|---|
| 清单方言（不含 `moon.pkg`） | `src/core/graph/manifest.mbt:36-57` |
| 包发现（深度闸门 / 跳过目录） | `src/core/graph/analyze.mbt:59-97` |
| 跳过目录名单 | `src/core/graph/package_path.mbt:107-128` |
| MoonBit 依赖解析为空 | `src/core/graph/dependency.mbt:428` |
| 入口检测（MoonMod 无声明入口） | `src/core/graph/entry.mbt:141-170, 266-290` |
| 默认清单策略（无 include/exclude） | `src/core/inventory/policy.mbt:96-104, 150-162` |
| 目录/后缀黑名单 | `src/core/inventory/manifest.mbt:215-334` |
| glob 语法 | `src/core/inventory/glob.mbt:1-16` |
| `FileKind` 与测试识别 | `src/core/model/enums.mbt:21-34`、`src/platform/git/manifest.mbt:456-481` |
| PageKind（5 类） | `src/core/plan/types.mbt:110-116` |
| PagePlan 字段（无层级） | `src/core/plan/types.mbt:149-166` |
| 每节点一页 | `src/core/plan/plan.mbt:89-139` |
| Auto 作用域全收 | `src/core/plan/scope.mbt:84-88` |
| 页数上限（500/5000 → 10/18/25） | `src/core/plan/pages.mbt:55-64, 73-85` |
| `<6 页` 警告 | `src/core/plan/pages.mbt:99-110` |
| 分类与 include reason | `src/core/plan/priority.mbt:146-195` |
| deep/thin 硬编码 | `src/api/session/accessors.mbt:385-396` |
| score 查表 | `src/api/session/accessors.mbt:287-295` |
| 系统提示词（8 条规则） | `src/core/context/context_pack.mbt:17-32` |
| 证据围栏（只有 id + 正文） | `src/core/context/prompt.mbt:223-227, 257-266` |
| 选择器默认预算 | `src/core/context/selector.mbt:13, 19` |
| 证据项字段（无行号字段） | `src/core/context/evidence_table.mbt:46-55, 99-108` |
| 敏感扫描与脱敏 | `src/core/context/safety.mbt:792-807, 866-903` |
| PageIr block（3 类） | `src/core/document/ir.mbt:137-158` |
| IR 解析（未知 block 拒绝） | `src/core/document/parse.mbt:191-412` |
| 渲染丢弃 evidence_ids | `src/core/document/render.mbt:37-48, 62-63` |
| frontmatter 注入 | `src/core/document/render.mbt:318-350` |
| 引用校验（≥5 源文件） | `src/core/document/references.mbt:11, 71-175` |
| LinkResolver（死代码） | `src/core/document/links.mbt:220-225, 230-399` |
| Mermaid 安全子集 | `src/core/document/mermaid.mbt:96-221` |
| 全局证据包 | `src/app/usecases/generate.mbt:161, 229, 572-576` |
| rrf_score 硬编码 0 | `src/app/usecases/generate.mbt:146-148, 608` |
| 用户提示词（4 行） | `src/app/usecases/generate.mbt:685-692` |
| `schema = None` | `src/app/usecases/generate.mbt:711` |
| IR/Markdown 分支与 fallback | `src/app/usecases/generate.mbt:855-888` |
| 覆盖注入（analyzed = 全部 eligible） | `src/app/usecases/generate.mbt:1183-1200` |
| 校验摘要硬编码空 | `src/app/usecases/generate.mbt:1419` |
| `tool_version` 占位 | `src/app/usecases/generate.mbt:1425`（真实值 `src/cli/commands.mbt:152`） |
| `prompt_version` 标签 | `src/app/usecases/update.mbt:638` |
| `[quality]` 开关解析 | `src/app/usecases/config.mbt:325-367` |
| SUMMARY 生成 | `src/cli/artifacts.mbt:46-61, 126-128, 156-162` |
| `mw validate` | `src/app/usecases/validate.mbt:34-94` |
| rubric / 断言支持度 | `src/eval/rubric.mbt`、`src/eval/support.mbt` |

### A.2 本次运行的 2-chunk 复现步骤

1. 读取 `.moonwiki/index/chunks.jsonl`（903 行）。
2. 按 `id` 升序排序（`select` 在 `rrf_score` 全为 0 时以 evidence_id 升序为 tie-break）。
3. 取前 10 条（`DEFAULT_TOP_K = 10`）。
4. 从尾部丢弃直到累计 `text` 长度 ≤ 8000（`DEFAULT_PAGE_CHAR_BUDGET`）。

结果：

| evidence_id | 字符 | 说明 |
|---|---:|---|
| `.dsh/skills/moonwiki-dev/SKILL.md#L1-L59` | 3834 | ev-1（overview 的依赖区/信任域/预算/门禁/评审全部来自此文件） |
| `.github/workflows/ci.yml#L1-L97` | 3956 | ev-2（CI 矩阵、`MOON_VERSION=0.1.20261207`、`audit_deps --self-test` 来自此文件） |
| **合计** | **7790** | 第 3 条 `.github/workflows/release.yml#L1-L175`（6327）加入后超预算被丢弃 |

8 个页面**全部**使用这一个证据包，因此 7 个夹具页与 overview 共享同一段红线复述。

### A.3 产物统计脚本口径

- 字符数按 Unicode 字符计（非字节）；mw 侧排除 `SUMMARY.md`、`coverage.md`。
- repowiki 统计范围：`.qoder/repowiki/zh/content/**/*.md`（135 页），不含 `knowledge/` 知识卡与 `meta/`。
- mermaid 计数按 ` ```mermaid ` 围栏；源码链接按 `file://` 出现次数；行号链接按 `file://…#L\d+-L\d+`。
- 表格按 markdown 分隔行（`^\s*\|[\s:\-\|]+\|\s*$`）计数。

---

## 附录 B：与 repowiki 的形态差异（可借鉴清单）

| repowiki 做法 | mw 可借鉴点 |
|---|---|
| 主题树（架构概览/核心系统/应用层/平台适配层/API 参考/数据模型/配置/部署/测试/快速开始/故障排除） | 直接对应 L1-3 的 DocKind 集合 |
| 每页固定 9 节骨架（简介/项目结构/核心组件/架构总览/详细组件分析/依赖关系分析/性能/排障/结论） | 对应 L1-5 页面契约模板 |
| 页首 `<cite>` 列出本页引用的源文件 | 对应 L2-3 的引用文件块 |
| 每图后 `**图表来源**`（842 处 / 113 页） | 对应 L2-3 + L3-5 图来源覆盖率 |
| 每节末 `**本节来源**`（230 处 / 15 页，主要在架构树） | 对应 L2-3 的节级来源 |
| 目录树 + 同名索引页作为导航 | 对应 L1-4 + L2-7 |
| 测试文件作为**证据**引用（46 个），但不为测试建页 | 对应 L1-7 的 role 分类 |
| 完全不引用 `scripts/testdata/**` | 对应 L0-7 的夹具过滤 |
| 独立"测试与质量保证"页 | 对应 DocKind::Testing |
| 知识卡（模块 × 概述/架构设计/技术栈/编码规范/特殊配置与命令） | 可作为 v0.2 的第二产物形态（本次不列入 P0–P2） |

**注意**：repowiki 自身也有不一致（引用块标题 111 页用"本文引用的文件"、24 页用"本文档引用的文件"；`## 目录` 与实际标题偶有出入），因此它应作为**形态目标**而非逐字标准。

---

## 附录 C：立即可用的止血配置

无需改代码，在被分析仓库根目录写入 `.moonwiki.toml`（或用 `mw generate --exclude ...`）：

```toml
[project]
language = "zh"
output = "wiki"
max_pages = "auto"

[repository]
exclude = [
  "scripts/testdata/**",      # 依赖审计夹具：7 个无意义页面的来源
  "**/*_test.mbt",            # 测试（止血版直接排除；目标版应保留为证据）
  "**/*_wbtest.mbt",
  "**/pkg.generated.mbti",    # 生成物
  "docs/tasks/**",            # 历史任务归档
  ".dsh/**",                  # 开发技能文档（非产品代码）
  ".trae/**",
  "benchmarks/**",
]
```

**副作用（必须知情）**：

1. 排除文件会降低 `eligible_file_count`，可能使 `auto_page_cap` 从 18 掉到 10（阈值 500 / 5000）。【S】`src/core/plan/pages.mbt:55-64`
2. 止血版把测试文件整体排除，会失去"测试即文档"的能力；目标版（L1-7）应改为"测试可作证据、不可作页面主题"。
3. **仅过滤不能解决质量问题**：过滤后字典序最靠前的证据会变成 `.gitattributes` / `.gitignore` / `AGENTS.md` / `LICENSE` / `README.md` / `docs/*`，仍然没有源码。必须同时做 L0-1（按页面收敛）与 L0-2（真实排序）。
