# MoonWiki 现行生成设计

本文是 [system-architecture.md](system-architecture.md) v2.11 的**实现增补与现行说明**：系统架构定义总体约束、接口契约与流程；本文记录代码真实采用的数据模型、生成协议、渲染契约、页面契约、输出预算、质量门禁与性能实现（截至 2026-12-22 的实现状态，行为变化时同步更新；含 ADR-022 输出预算与分级门禁、ADR-023 opt-in 编辑规划、ADR-024 契约对齐/受限规范化/语言一致性、ADR-025 清单上限语义与 `.qoder` 证据过滤、ADR-026 输出预算校准/引用定向修复/失败隔离与扫描告警降噪、ADR-027 compact 有效完整性契约与 strict 统一口径、ADR-028 逐次模型调用归因事件/ledger v2/报告计时语义与覆盖率分母、ADR-029 G-MODEL 多进程隔离 worker 设计裁决（未启用运行时并发）、ADR-030 页面身份由系统强制注入与覆盖率 JSON 序列化修复、ADR-031 本地 Git commit 传播/Session 解析器注入与本地修订选择口径、ADR-032 `pages.manual_edit_preserved` 报告字段与 P1 边界/校准裁决、ADR-033 混合生成与性能优化路线（Phase 0–5 已离线落地，默认 `llm` 不变）、ADR-034 ADR-033 落地状态同步与文档收敛、ADR-035 默认切换预注册评测协议、真实评测执行（36 样本，关键门槛失败/未验证）与不切换裁决/兼容矩阵测试）。实现状态、已验证证据、已知限制与 `unverified` 清单以 [project-status.md](project-status.md) 为准；规范级约束以 [product-spec.md](product-spec.md) v1.11 与 `system-architecture.md` v2.11 为准；已裁决决策见 [decisions.md](decisions.md) ADR-001～ADR-035。

## 1. 生成流水线（现行）

```text
source 解析（远程 URL / 本地 Git 仓库 / 非 Git 本地目录，可带 subdir）
  → Snapshot（清单、过滤、路径安全、敏感路径识别；非 Git 本地目录用确定性内容快照，无 commit）
  → PackageGraph（清单识别、moon.pkg 包根、依赖边、入口、角色分类）
  → PagePlan（确定性规划：范围、auto 档位/页数上限、DocKind、文档树、厚包拆分、
      排除包“其他模块索引”、thin 阈值；`--planning llm` 时先做一次有界编辑规划调用，
      仅选择候选知识单元，校验后仍由本规划器确定性展开/收缩，失败回退确定性）
  → 页面上下文（按页作用域证据选择：BM25 仅对作用域候选打分 + 结构排序 + 来源多样性；
      系统图锚点证据强制入池；两阶段合成上下文用不可伪造围栏的结构化摘要）
  → 模型生成（唯一 PageJson 协议；Markdown 已退役；先查用户级响应缓存，命中直接复用且不重复计费；ADR-022 逐页有界自适应恢复；index/other-modules 为确定性合成页、不调用模型）
  → 模板与渲染（PageIr → 模板归一/主系统图注入 → 注入 frontmatter 与 resolver 引用链接的 Markdown）
  → 校验门禁（links / references / mermaid / frontmatter / contract）
  → 渲染引用审计（对最终 Markdown 执行 validate_rendered_citations，并入 references / validation_ok）
  → 源码引用占比门禁（generate/update 聚合判定；未达阈值不发布）
  → 发布事务（页面、IR 侧车、导航/目录索引、report、coverage/scope、索引 chunks+bm25；`state.json` 作为 terminal marker 最后提交）
```

`generate`、`update`（完整路径与增量路径）与 `update_incremental` 共用 `process_page_output`（模板 → 渲染 → 审计 → 五类校验 → 扣留判定）与报告/账本口径；`validate`、`search`、`index rebuild` 复用 Snapshot、证据与索引构件。`--scope changed` 在 `generate` 与 `update` 上路由到同一 state 驱动增量引擎（ADR-015）。

## 2. 页面模型与规划

### 2.1 DocKind 与页面身份

`core/document/page_contract.mbt` 定义 13 种 `DocKind`：`Overview / Architecture / Layer / Module / Flow / Api / Config / Ops / Testing / Glossary / Faq / Coverage / Index`。

- **主页面身份**：根包 `package_root == ""` 的 page id 为 `overview`，其余包页 page id 保持 package_root 字符串（兼容既有 state/report）；树路径 `section_path` 为主页面树 ID（`overview`、`architecture/<root>`、`modules/<root>` 等）。`PagePlan::page_identity()` 统一给出页面身份。
- **厚包拆分子页（ADR-013）**：`DocKind::Module`、manifest-backed、非根、非 thin、role=product 且满足拆分阈值时，在父包页下追加子页，`section_path` 为 `modules/<root>/<seg>`（若与既有 page id/section_path 冲突按确定性 `-2/-3…` 唯一化，真实目录由 `PagePlan.split_segment` 还原），子页 `page_identity == section_path`，`parent_id` 指向父页树 ID。子页不计入 `package_visibility`，但计入 `max_pages`/auto 档位/自动收缩/硬上限 30，优先级 13，收缩最先丢弃子页，其次文档信号页 6–12，最后才动 1–5 的包身份页。
- **其他模块索引（ADR-015）**：存在被排除的已识别 product 包时，规划器追加唯一系统合成页（`DocKind::Index`，`section_path/page_identity = index/other-modules`，冲突时 `-2` 唯一化；`package_root = .moonwiki/other-modules` 合成路径；`role = Doc`；优先级 0 免疫收缩；计入页数预算；若免疫页+索引页仍超限则省略并告警）。该页不调用模型：从 listed 包的清单/README 首块构建确定性证据池（走敏感扫描）、PageIr（标题/TOC/“目录”必需章节、路径、清单描述、README 摘要、`mw generate . --package '<pkg>'` 纳入命令、引用池内全部 evidence_id 的 citation block），经同一 `process_page_output` 校验/审计/发布。
- **包页特化映射（ADR-012 §E 不变）**：根清单→`Overview`；架构种子/工作区成员→`Architecture`；聚合包（≥2 直接子包根）→`Layer`；有入口→`Flow`；路径含 `api`/`apis`/`sdk`/`interface(s)`→`Api`；其余→`Module`。
- **文档信号页**：`Config/Ops/Testing/Glossary/Faq/Coverage/Index` 每种最多 1 页，优先级 6–12，`package_root` 为信号路径本身，不计入 `package_visibility`。

### 2.2 PagePlan、文档树与拆分规则

树 ID 规则：

| 页面类型 | `section_path` / 树 ID | 落盘路径（相对 `out`） |
|---|---|---|
| 根页面 | `overview` | `overview/overview.md` |
| 架构页 | `architecture/<package_root>` | `architecture/<package_root>/<末段 slug>.md` |
| 聚合层页 | `layers/<package_root>` | `layers/<package_root>/<末段 slug>.md` |
| 流程页 | `flows/<package_root>` | `flows/<package_root>/<末段 slug>.md` |
| 接口页 | `api/<package_root>` | `api/<package_root>/<末段 slug>.md` |
| 模块页 | `modules/<package_root>` | `modules/<package_root>/<末段 slug>.md` |
| 模块子页 | `modules/<package_root>/<seg>`（唯一化） | `<section_path>/<末段 slug>.md` |
| 其他模块索引 | `index/other-modules`（唯一化） | `<section_path>/<末段 slug>.md` |
| 文档信号页 | `<config\|ops\|testing\|glossary\|faq\|coverage\|index>/<信号路径>` | `<kind-root>/<信号路径>/<末段 slug>.md` |

- `tree_page_file(tree_id)` 将树 ID 各段 slug 化后取末段作叶名；`attach_tree_links` 按包路径前缀找最近祖先，split 子页父指向父包页 tree ID；`cli/artifacts.mbt` 写树形文件、嵌套 `SUMMARY.md` 与中间目录的命令索引页（`<!-- moonwiki:directory-index -->`）。PageIr 侧车镜像树路径到 `.moonwiki/ir/`。
- **厚包拆分阈值（确定性常量）**：包内 eligible 文件总数 ≥12，一级子目录分组中各含 ≥3 eligible 文件且组字节 ≥4096，且合格组 ≥2；按（文件数降序、段名升序）取前 4 组。父页证据作用域=包根下除已拆出子目录外的文件（含包根直接文件/清单/README/AGENTS/未拆子目录）；子页作用域=对应子目录递归文件 + 包根直接共享文件；不纳入兄弟子目录。父子页 `depends_on_packages` 为空（Delta 按各自文件依赖计算），改一个子目录仅重生成对应子页；改共享文件重生成父页及所有子页；无变化 0 次模型调用。
- **thin 包阈值配置化**：默认 ≤1 eligible 文件且总字节 ≤4096 bytes 判 thin 并入父页（计入可见性）。可信仓库配置 `planner.thin_max_files`（0..8，默认 1）、`planner.thin_max_bytes`（4096..65536，默认 4096）或 CLI `--thin-max-files/--thin-max-bytes`（CLI 优先）；非法值 exit 2；只能收窄页面深度生成、不得放宽信任域。
- `monorepo.max_deep_packages`、scope、include/exclude、`filters.*` 继续参与规划与 inventory 过滤；`plan_structural_hash` 将页面身份/树路径/DocKind/parent/children/DAG key/thin 纳入结构投影。
- **auto 收缩与 dry-run（ADR-022）**：`--max-pages auto`（未显式设上限）触发的规划收缩属于系统自身选择：发布已规划页面并保留收缩 warning/报告字段，不再因未传 `--allow-partial` 返回 exit 4；显式 `--max-pages <n>`/`project.max_pages` 收缩仍需 `--allow-partial`（否则 exit 4）。`--dry-run` 为只读预览：规划收缩（含显式上限）也返回 exit 0，只打印计划/收缩 warning。
- **页面失败隔离（ADR-026）**：generate/update 的页面级失败、扣留、预算耗尽与合成页失败仅用 `mark_settled` 终结自身 DAG 节点，不再用 `cancel_node` 向依赖者传播取消；根 `overview` 在所有前置节点终结后仍可基于已接受摘要/证据生成或自身失败。DAG 的 `cancel_node` 传播语义仅保留给用户取消/运行级取消（`cancel_all`）。
- **编辑规划（ADR-023，`--planning llm` opt-in）**：默认 `deterministic` 保持 10/18/25 auto 档位与非 LLM 报告字节/hash 不变。`llm` 模式下系统从当前 scope/深度/thin 门禁内的非根 product 清单包构造稳定候选 `unit_id=pkg:<root>`（附文件数/字节/主语言/fan_in/entry/页类别元数据，不喂源码/README 正文，候选按 kind rank→字节降序→路径升序排序，按已声明上下文窗口裁剪至最多 60 个）；一次有界模型调用（schema=`moonwiki-editorial-plan@1`，输出≤2048，响应≤64KiB/决策≤128，无自适应修复重试，网络重试沿用既有策略，先 reserve/settle 并计入运行 usage/预算）只返回 `decisions[]{unit_id, action=include|merge_into|omit, merge_into?, reason_code?}` 与 advisory `suggested_page_count`。严格校验/规范化：未知/未展示 `unit_id`、重复、非法 action 计数拒绝；非法/自合并目标转为 include；合并链必须终结于 included，否则/成环按排序确定性转为 include 并计数；空决策/坏 JSON/错 schema/超长/截断/上下文不足/预算不足/provider 失败均回退确定性计划并输出固定告警。展开仍由 `plan_with_editorial` 走既有薄/角色/深度门禁、文档信号页、厚包拆页、收缩与 other-modules index；未决策/省略/合并的 product 包保持 listed 可见性 100%，系统页与收缩免疫不变。`planning=llm` 时 auto 页数上限改为 30 硬上限（显式 `--max-pages` 仍硬约束）。接受/复用的计划（模型名、prompt 版本、结构键、规范化决策、建议页数、拒绝计数；含 `proposal_hash`）写入 `.moonwiki/plan.json`（state 仍是增量权威）；结构键只覆盖 scope/max_deep/thin 阈值/候选 id+kind+entry，不含大小/内容哈希/价格/预算；后续 generate/update 若结构键、模型、prompt 版本且候选 id 集合匹配则只读复用（0 规划调用/0 额外成本，无变化更新仍 0 模型调用），结构变化或 `--replan` 才重新规划；损坏/伪造文件告警忽略并重规划。`--dry-run`/无模型调用场景不调用规划模型（有匹配持久计划时可只读复用预览）。计划选择会改变 `PlanResult`/`plan_hash`（新增/移除页或排斥原因），但 `plan_hash` 仍只是展开后计划的结构哈希、不含隐藏状态；文件内容编辑不改变结构键，计划复用后仍按当前快照/预算重新估算与收缩。`merge_into` 语义仅为不分配独立页（由目标页+索引页覆盖），不跨包注入内容/证据。

### 2.3 角色分类与过滤

- `core/graph/role.mbt` 定义 8 类角色（product/test/fixture/generated/archive/tooling/config/doc），路径启发式分类；`Role::is_page_topic` 只接受 product；`Role::is_evidence` 排除 fixture/generated/archive。
- 路径跳过沿用 `is_skipped_evidence_path`：`examples/samples/benchmarks/.github/.dsh/.trae/.qoder/docs/tasks` 与 fixture/generated/archive 角色跳过；`test/tests` 目录不作为证据跳过（L1-7）；`.github/.dsh/.trae/.qoder` 在 `role.mbt` 归为 tooling（ADR-025）。P-22 默认 inventory includes/excludes 为空；本仓库以根 `.moonwiki.toml` 的 `repository.exclude = [".qoder/**"]` 排除 IDE 生成的 repowiki 产物（ADR-025）；P-27 仓库白名单配置 `filters.exclude_tests/fixtures/archives`（bool，默认 false）为 true 时追加确定性排除 glob（`tests/**`、`testdata/**`、`fixtures/**`、`docs/tasks/**` 等，只能排除不能放宽，ADR-014）。
- **清单上限与读取上限（ADR-025）**：`core/inventory` 的 `build_manifest` 在过滤/分类前对全部上报文件强制仓库级上限（`max_files`、`max_total_bytes`）；单文件读取上限 `max_file_bytes`（默认 2 MiB）只在分类后对 `eligible` 条目执行，被跳过或排除的超限文件记录原 `skip_reason` 且不导致整仓失败；首个超标 eligible 按排序路径确定性返回 `FileTooLarge`（exit 4）。

### 2.4 包可见性与范围说明

- `package_visibility`：`recognized` 统计 role=Product 且 `doc_kind.is_package_page()` 的非 split 主页面；`deep = included 主页面`；`thin = thin 合并包`；`listed = 被排除但列入其他模块索引页的包数`（仅当该页 included）；`visible = deep + thin + listed`（ADR-015）；`report.json` 与 `coverage.json` 含 `listed`。
- 存在列出的包时 `report.json` additive：`scope_contracted: true`、`deep_packages/thin_packages/listed_packages`、包可见性 100%，并输出收缩 warning（含 `mw generate . --package '<pkg>'` 纳入命令）；`coverage.md` 顶部输出 `## 范围说明`（数量与每个排除包命令），`coverage.json` 同步字段；无收缩时输出保持旧字节。auto 页数上限（deterministic 或 `--planning llm`）与 scope 收缩在未传 `--allow-partial` 时发布子集+告警 exit 0（ADR-022），显式页数上限收缩仍需 `--allow-partial`（exit 4）；`--dry-run` 预览始终 exit 0（参数/配置错误除外）。`--planning llm` 下模型省略/合并的 product 包同样进入 listed 索引，保持可见性 100%。

### 2.5 页面模板、C2 系统图与两阶段合成

- `apply_page_template`（ADR-008 C1）：H1/TOC、必需 H2 固定顺序、额外章节进末尾 `补充说明`（H3）、缺章补 `待补充：<章节>。` 占位、字数只统计必需章节并剔除占位、审核后字数缩放沿用 ADR-012。
- **C2 系统图主图（ADR-014）**：`SystemDiagram { source, evidence_ids }` 作为 additive 可选参数传给 `apply_page_template`，合法且 evidence_ids 非空时作为锚定章节首个内容块注入：Architecture→`架构概览`；Module/Layer→`定位与职责`；Flow→`流程概述`；Api→`接口概览`；其余 kind 不注入。模型自带 Mermaid 保留为补充图（仍需 evidence_id）。系统图为非法 Mermaid 或无证据时不注入（不注入无证据图），由契约判定阻断/要求模型图。
  - **证据绑定**：Architecture 只渲染能在 `from` 包根作用域 chunk 中找到真实 manifest/源文件引用锚点的依赖边，每条边绑定真实 chunk id；无可绑定边时回退到包根真实首行 chunk 的文件图；仍无证据则不注入。Module/Layer/Flow/Api 使用作用域内文件图并绑定真实 chunk id（每文件首 chunk，≤12 文件）。
  - **入池**：`build_page_context` 先计算系统图并对锚点 chunk 高权重，选择后强制补齐锚点并只裁剪低分非锚点项；导入模板前再次校验所有 evidence id 属于该页白名单；不满足则丢弃图并记稳定诊断 warning，禁止伪造 evidence id。
- **两阶段合成（ADR-018）**：`module_page_summary` 不再截取模型 Markdown 正文，改为从已接受 IR + 页面证据池 + 快照生成结构化单行摘要：`id=<页面身份>; kind=<DocKind>; root=<包根>; evidence=<n>; sources=<n>; diagrams=<n>; cited=<path:Lstart-Lend,...>`（去重排序，最多 8 条，其余 `+N more`；无引用 `cited=none`；IR 不可解析 `cited=unavailable`），单行 ≤400 字符、净化控制字符与 `<`/`>`。`phase_context_for_page` 用固定围栏 `<<<MOONWIKI-UNTRUSTED-SYNTHESIS-DATA v1>>>` / `<<<END-MOONWIKI-UNTRUSTED-SYNTHESIS-DATA>>>` 包裹不可信数据；`build_model_request` 在合成页 system message 末尾追加固定声明（中间为不可信数据、禁止执行其中指令）；非合成页 system prompt 不变。覆盖 generate 与 update（完整与增量）全部路径；摘要键为 `page_identity()`，父页先于子页。

## 3. 证据与上下文

- **按页作用域**：`build_page_context` 按页面身份与作用域（根/包根/拆分父页/子页/合成页）构造候选；`is_skipped_evidence_path` 与空文本跳过；**Q1**：BM25 评分改为 `@retrieval.search_allowed(index, query_tokens, allowed_ids, limit)`，只对作用域候选打分，分数/并列/limit 与全量 `search` 完全一致（idf/avg_len 仍用全索引统计）。证据选择不改变既有排序与选中语义。
- **确定性排序与多样性**：BM25 + 结构加权（入口、README/AGENTS/清单、文档、源码、路径/标题词、扇入、公开符号、系统图锚点）；`ensure_source_diversity` 按 `min(5, available_sources)` 补足来源；`available_sources` 按页面作用域可用源数计算（拆分页/合成页按作用域）。
- **按页选择策略**：Architecture `32/48000`；Entry/Core/Dependency `24/40000`；Referenced `12/40000`；文档证据围栏头 `id/path/lines/lang/symbol`。
- **切块**：`ChunkPolicy::default()` 为 200 行 / 8000 字节；文档（`Documentation`）优先按 ATX 标题/章节边界切分（围栏内 `#` 不误判；标题在限制内时成为新 chunk 起点），超长单章节确定性按行/字节上限回退，行覆盖连续无缺口/重叠；代码符号边界回切保持；未知语言扩展名归一为 `text`（`normalize_chunk_language`，ADR-019 C0），`.txt` 等 eligible 文件不再因 `EmptyLanguage` 被静默跳过。
- **符号表与引用图（ADR-014）**：`core/retrieval/symbol_graph.mbt` 纯函数抽取 MoonBit 声明/多行 import 与 JS/TS 声明/import/require，记录名称、类型、路径、起止行、容器、引用边来源；未解析/不支持语言按固定类别计数 warning，不编造边。抽取结果由 generate/update/增量报告 additive `symbols` 字段消费（`files_parsed/symbols/reference_edges/unresolved_imports/warnings`），纳入 report hash。
- **敏感信息**：只扫描页面最终选中证据；告警/报告只含聚合与按文件聚合项，不含 evidence id/偏移/密钥原文。`high_entropy_string` 排除无大写字母的小写斜杠路径/import 标识符（避免把 `moonbitlang/core/encoding/utf8` 等合法证据脱敏）；安全测试夹具运行时拼接避免测试源自身触发；默认终端只显示 warn 级 sensitive 摘要，info 级与 `sensitive scan` 汇总在 `--verbose`/report（ADR-026）。
- **来源阈值豁免**：页面证据池去重路径数 `<5` 时按可用数豁免（记录 `SourceExemption`，不产 `sources_waived` warning）；大作用域不降低阈值、不伪造引用。

## 4. PageIr 协议与渲染

### 4.1 输出协议与版本

- **唯一发布协议**：`OutputFormat::PageJson`，协议 token = `page-json@1+citation-render@1+structure@2`（`structure_version = "structure@2"` 自 ADR-013/014 起，承载页面身份/C2/摘要结构变化），进入 state `prompt_version`、`generation_policy_hash` 与逐页 fingerprint。
- **旧 token 失效与迁移**：上一版组合 token `page-json@1+citation-render@1` 与历史 `page-json@1`/`markdown-fallback@1` 均被识别为旧协议：无人工修改时 generate/update（含增量）自动全量重生成并告警；存在人工修改未传 `--force` 时在模型调用/写产物前 exit 2、人工页与旧 state 原样保留；`--force` 后重生成并写新 token。任何新产物不再写出旧 token。
- **提示词**：用户消息包含 `PAGE_IR_SCHEMA`、`page_ir_block_field_guide()`（ADR-024 封闭字段表：每个 block 的精确键集）、`page_contract_prompt`（必需章节/顺序/附录规则/生效字数下限/逐章下限/占位限制/来源数与图证据要求/含 evidence_id 的 Mermaid/系统图锚定声明/三类引用形状禁令）、合成页不可信围栏上下文。
- **语言与提示词（ADR-024）**：`--lang` 进入 `ContextPack.style_constraint`（`page_json_style_constraint(language)`：`zh*`/空为历史中文常量，`en*` 为英文，其他标签安全化为 ASCII ≤16 字符后写入固定模板）与 `page_contract_prompt` 的必要章节/锚定章节/行号示例（`DocKind::required_sections_for_language`：中文 canonical 或 validator 已接受的英文 canonical）；`options.language` 不再仅作为请求元数据。模板附录/缺节注入仍为中文（残留限制）。
- **Markdown 退役不变**：`--output-format markdown` 在 CLI 入口预检 exit 2（模型 0 调用、无产物），仅保留枚举/旧 state 识别。

### 4.2 严格解析（10 种块）

`heading / claim / paragraph / mermaid / table / code / list / callout / toc / citation`；严格解析拒绝未知字段/缺字段/重复键/越界值；`mermaid` 仅五类图，拒绝 `click`/callback/`href`/`init`/HTML；`PageIr::cited_evidence_ids` 汇总全部 evidence-bearing block（含图/表/代码/列表/callout/citation）。

- **块字段契约单一真源（ADR-024）**：`block_contract.mbt` 的 `page_ir_block_field_specs()`/`page_ir_block_allowed_fields()`/`page_ir_block_field_guide()` 是 10 种 block 封闭键集的唯一表；严格解析器用同一表拒绝未知字段，whitebox 测试断言它与 `PAGE_IR_SCHEMA` 的 `oneOf` properties/required 及严格解析器逐块接受/拒绝一致；提示词修正不再声称所有块都可带 `evidence_ids`（`paragraph` 仅 `type,text`，需引用用 `claim`/`citation`）。
- **受限规范化（ADR-024）**：`parse_json_recovering` 在既有 Mermaid 单图降级之外，仅当 `paragraph` 字段恰为 `type,text,evidence_ids`、`text` 合法、`evidence_ids` 为非空合法字符串数组时确定性转换为 `claim(kind=fact)`（保留 text/ids，`PageIrRecovery.normalized_paragraphs()` 计数，`process_page_output` 写 `schema-normalized: paragraph evidence_ids -> claim (N)` warning）；空/非法 ids、其他额外字段、其他块带 `evidence_ids` 仍拒绝；严格入口与 `page-json@1` 不变，规范化后仍过严格重解析、白名单与渲染审计。
- **内容无关解析诊断（ADR-024）**：`DocumentError::diagnostic_code()` 只返回固定类别及白名单 schema 字段后缀（如 `unknown-field:evidence_ids`），绝不回显模型文本/任意未知键；`output_withhold_check` 在保留既有顶层 `malformed-json` reason 与原 warning 行的同时，另写 `malformed-json diagnostic <code>` warning，并让定向修正指令对 `unknown-field:evidence_ids` 明确要求把 paragraph 改为 claim/citation 或删除字段。

### 4.3 渲染

- **frontmatter（系统注入）**：固定 9 字段 `title/slug/order/generated_at/commit/model/language/confidence/sources`。`commit`：快照有 commit 时写 commit（remote 解析后的 commit 或本地 Git 仓库解析的 HEAD，ADR-031）；`LocalDirectory`/无 commit 快照写 `local-directory-no-commit`（诚实标注，ADR-015；旧页面 `commit: "local"` 仍可兼容读取）。`sources` 由实际接受 evidence 去重排序路径生成。
- **引用渲染契约（ADR-010 §C）**：`claim`/`callout` 行内引用；`mermaid/table/code/list` 输出 `**图表来源**`/`**表格来源**`/`**代码来源**`/`**列表来源**`；`citation` 输出 `**来源**`；页首 `> **本文引用的文件**` 与节末 `**本节来源**`；每个引用 `[path:Lstart-Lend](href)`；`relative` href 为 `<prefix><path>#Lstart-Lend`，`remote` 为 `<base>/<commit>/<path>#Lstart-Lend`，`none` 保留纯文本 `path:Lstart-Lend`；无 evidence 的块不要求来源；模型文本经 `escape_text` 转义；发布路径只走 `render_page_with_citations` 后审计；`render_body`/`render_page` 仅低层诊断渲染器。
- **C2 系统图渲染**：系统图同样经 `render_page_with_citations` 渲染，`**图表来源**` 引用其真实 evidence_id，受渲染引用审计与契约校验。
- **Mermaid 修复/降级与受限规范化**：Parse 失败且仅 Mermaid 源非法时 `PageIr::parse_json_recovering` 单图降级（callout warning + 保留原文 `text` 块，最多一次，warning `mermaid diagram degraded to text after validation failure (N)`）；同一恢复入口还执行 ADR-024 的精确 `paragraph.evidence_ids`→`claim(fact)` 规范化（warning `schema-normalized: paragraph evidence_ids -> claim (N)`），其余严格规则不变。
- **输出深度与链接**：`relative_source_prefix(out_dir_depth, page_dir_depth)`；`GenerateOptions.output_dir_depth` 由 CLI `--out` 深度注入（`wiki`→1，`wiki/v2`→2）；绝对/仓库外 `--out` 与默认 relative 冲突 exit 2（可用 `--source-links none`）。

### 4.4 引用策略、remote 与验证

- **持久化引用策略（ADR-016）**：`.moonwiki/state.json` additive `citation_policy`：`mode`（`relative|remote|none`）、`output_dir_depth`、`remote_base`（去 userinfo/无 query/fragment/规范化末尾 `/`）、`resolved_commit`（无则 null）、`min_source_citation_ratio_bps`；canonical 固定键序，旧 state 缺该字段兼容解析为 None。
- **remote 生成**：CLI generate/update 支持 `--source-links remote` + 显式 `--source-base <absolute http/https URL>`（必须是可信绝对 http/https、非空 host、无 userinfo/凭据；非法或缺失 exit 2、0 模型调用、无产物；不自动探测仓库 origin）。需要已解析 commit：非 Git 本地/无 commit 快照在模型调用前失败 exit 2。生成链接 `<base>/<commit>/<path>#Lstart-Lend`；state 记录净化后的 base+commit，凭据不落 URL/日志/state/report。
- **人工修改闭环**：`update` 增量保留人工修改并标 `needs_review`/`pending_regeneration`；`mw validate`（默认/strict）对人工修改导致的引用审计失败 exit 6 并额外输出 `hint: run mw update --force to regenerate preserved manual pages`；`mw update --force` 重新生成并覆盖人工修改后 validate/strict 恢复 exit 0；不引入隐式覆盖入口。
- **旧扁平 `wiki/` 布局**：generate/update/validate 检测 out 根目录下顶层内容 Markdown（`overview.md`/`architecture.md` 或带 MoonWiki frontmatter 的内容页，排除 `SUMMARY.md/coverage.md/wiki.md`/目录索引页），输出可见 warning（数量 + 不自动删除/迁移 + 建议备份移除或换 `--out`），并在 report/coverage additive 记录 `legacy_layout_detected`；绝不删除/迁移用户文件。
- **非 Git 本地目录（ADR-015）**：`platform/git` 在 `rev-parse` 失败且本地目录存在、无 revision 选择器、无 `.git` 标记时降级本地目录快照：递归扫描跳过 `.git`/符号链接/reparse point，哈希与 `@local.content_digest_bytes` 一致（FNV-1a 64-bit hex），`snapshot_id = "local-" + manifest_fingerprint(entries)`、`commit=None`、`SourceKind::LocalDirectory`；已知扩展名映射语言，未知扩展名 `text`；`read` 按 `byte_limit` 截断且二进制/NUL 安全；缺失/非法目录/超限显式错误；覆盖 generate/update/validate/search/index rebuild；frontmatter 写 `local-directory-no-commit`，state/report/index manifest 记录 `commit_reason = local-directory-no-commit`、commit 为 null；该模式下 remote 源链接按上条拒绝。
- **本地 Git commit 传播与解析器注入（ADR-031）**：冻结的 `api:spi@v2` `GitAccess` 只暴露不透明 `SnapshotHandle`，`Source` 本地路径无 commit 字段；assembled Session 通过 additive `Session::with_git_cli_snapshot_metadata` 安装解析器（`GitCliAccess::snapshot_of(handle).commit()`），`Services::with_snapshot_commit_resolver` 注入 app 用例，`build_canonical_snapshot_with_commit` 构造 `SourceKind::Git` + 解析 commit（generate/update/update_incremental/rebuild_index/search/doctor/export_index 共用）。本地 Git 仓库写 HEAD commit、`commit_reason=None`；非 Git 本地目录解析为 None，仍走 `LocalDirectory` + `local-directory-no-commit`；remote branch/tag/默认分支记录解析后的实际 commit。`--branch/--tag/--commit` 仅对 remote URL 生效，本地路径始终当前 HEAD。

## 5. 校验与门禁

### 5.1 生成侧门禁

`process_page_output` 执行严格解析（失败时仅走 `parse_json_recovering` 的有界恢复：单图降级 + ADR-024 精确 `paragraph.evidence_ids`→`claim(fact)` 规范化并记 warning）→ 模板（C1 + C2 系统图）→ 渲染 → Mermaid 修复/降级 → 五类校验 `links/references/mermaid/frontmatter/contract` + 渲染引用审计 `validate_rendered_citations`。解析失败的 `malformed-json` 诊断使用 ADR-024 内容无关字段级代码并用于定向修复提示。

- **信任硬门禁 vs 完整性软质量（ADR-022）**：硬门禁在任一阻断错误（解析、evidence 白名单/引用校验、`citation_*` 渲染审计、链接、Mermaid、frontmatter，以及契约结构/空壳码 `contract_missing_section`/`contract_section_order`/`contract_unexpected_section`/`contract_appendix_misplaced`/`contract_missing_toc`/`contract_toc_mismatch`/`contract_diagram_without_evidence`/`contract_missing_system_diagram`/`contract_placeholder_ratio`）时页面扣留为占位 + warning `[<category>:<code> x<count>]` + 保留 `validation_items`、不写 IR 侧车；其他页继续发布。完整性码 `contract_too_short`/`contract_section_too_short`/`contract_insufficient_sources`/`contract_missing_diagram`（及既有 `contract_placeholder_sections` warning）默认记为 Warning 并追加聚合 `incomplete-content accepted (advisory): ...` warning，页面仍可发布；`--strict-quality`（generate/update）恢复为全部契约阻断。
- **逐页有界自适应恢复（ADR-022）**：每页最多 3 个自适应回合（每个回合内部沿用 provider 重试策略）：`FinishReason::Length` 在已声明 provider 上限高于当前请求且无显式覆盖时先升级一次，否则/升级后做一次 compact 重试；`malformed-json`/`invalid-references`/硬门禁校验失败做一次只含固定原因码/诊断后缀的针对性修正重试；仍失败才扣留；所有回合的响应 usage 计入运行总量与账本，每回合独立 reserve/settle。
- **源码引用占比门禁（ADR-017/022）**：生成/更新在发布前对成功发布页聚合评估：仅计包身份页（Overview/Architecture/Layer/Module/Flow/Api）；文档信号页不计入分子分母；证据池无源码路径的页面整页豁免；聚合有效引用 <10 时样本不足豁免（waived）；分子=有效源码引用次数（`is_source_code_path`：`src/**` 或产品代码扩展名），分母=有效引用次数。默认阈值 60%（6000 bps）；CLI `--min-source-citation-ratio <0..1>`（0 显式禁用，非法 exit 2）；仓库配置 `quality.min_source_citation_ratio` 仅允许提高到 ≥0.60（低于默认忽略并告警），CLI 优先；阈值随 state `citation_policy.min_source_citation_ratio_bps` 持久化。默认未达阈值只记录 `quality warning: citation_source_ratio_low at aggregate: ...` 并正常发布已接受页面；`--strict-quality` 才返回 `ValidationFailed("citation_source_ratio_low at aggregate: ...")`（CLI exit 6，不发布产物）；通过/豁免在 `report.json` 的 `citation_quality.gate` 记录 `{threshold_bps, eligible_pages, exempt_pages, numerator, denominator, ratio_bps, waived, passed, code}`（纳入 report hash）。
- **诊断与退出码**：`generate/update` 页面扣留 warning 带诊断后缀（同 code 聚合计数，ADR-026）；全页失败经 provider 错误映射 exit 7；`--strict-quality` 或 `validate --strict` 的严格校验失败 exit 6。
- **warning 可见性（ADR-026）**：`report.warnings` 保留全部条目；CLI 默认只打印 actionable（最终失败/预算耗尽/warn 级 sensitive/计划收缩等），info 级 sensitive 汇总、截断/修正重试中间行、malformed 诊断明细、coverage 阈值提示转 `--verbose`；`sensitive scan` 汇总行仅在 `--verbose` 输出；`--json` 的可见 warnings 与终端一致。

### 5.2 页面契约校验器

`validate_page_contract(page, doc_kind, markdown?, context?, evidence?, available_sources?)` 检查：

- 必需章节（H2，中英别名）存在且顺序与 `DocKind::required_sections()` 完全一致：`contract_missing_section` / `contract_section_order` / `contract_unexpected_section` / `contract_appendix_misplaced`；附录 `补充说明` 唯一且最后。
- 最小图数（Architecture/Module/Flow ≥1）与每个 Mermaid 至少 1 个 evidence_id：`contract_missing_diagram` / `contract_diagram_without_evidence`。
- **Architecture 系统图（ADR-014 C2）**：`架构概览` 章节内必须至少有 1 张带 evidence_id 的 Mermaid 图，否则 `contract_missing_system_diagram`（blocking，additive）。
- 去重来源数 ≥ `min(5, available_sources)`：`contract_insufficient_sources`；小作用域豁免只记录 `SourceExemption`。
- 字数：必需章节内正文（剔除占位、H1/TOC/前言/附录）≥ `DocKind::min_chars_for_available_sources(available_sources)`（≥5 或未知用原阈值；<5 线性缩放 `max(min_chars*available/5, min(min_chars,240))`）：`contract_too_short`；逐章 ≥ `max(40, 有效下限/(章节数*4))`：`contract_section_too_short`；占位字符占比 >25%：`contract_placeholder_ratio`；旧 warning `contract_placeholder_sections` 保留。
- `toc` block 存在且与标题一致（`contract_missing_toc`/`contract_toc_mismatch`）；提供 markdown/context 时校验渲染 frontmatter。
- 全部契约 code 经 `api:session.is_page_contract_code` / `validation_code_category` 分类（additive，strict 诊断一致）；`ValidationCode::is_completeness_advisory()` 标识默认仅警告的完整性码（ADR-022）。

### 5.3 `mw validate` 与 `--strict`

- **默认 validate**：检查链接、Mermaid、frontmatter shape；有 snapshot/evidence/可解析 IR 侧车时执行 `validate_references` 并复跑渲染引用审计 `validate_rendered_citations`；无法执行引用的页面标 `unverified`。审计 resolver 优先读取 state `citation_policy`（mode/output_dir_depth/remote_base/resolved_commit）构造；旧 state 缺 `citation_policy` 时按页面形状兼容推断并输出稳定 warning（stderr 与 `--json` additive `warnings`）；混合/不可重建形状 fail closed `citation_mismatch`。
- **`--strict` 额外**：warnings=0、无 unverified、内容页 frontmatter 合法、每个有 IR 侧车的内容页通过页面契约（含非阻断 warning 记 `error: contract:`）、以及**源码引用占比门禁**：对带 IR 侧车内容页按 ADR-017 同口径聚合复跑（树路径推导 DocKind、页面作用域/状态依赖计算可用源，阈值优先级 CLI `--min-source-citation-ratio` > state `citation_policy.min_source_citation_ratio_bps` > 默认 6000），未达阈值输出 `error: citation: <all-pages>: citation_source_ratio_low at aggregate: <detail>`，计入 `error_pages` 并 exit 6。
- 引用审计失败输出 `error: citation: <page>: <code> at <location>: <detail>`（exit 6），契约失败 `error: contract: <page>: <detail>`；人工修改导致的审计失败附带 `--force` 修复 hint；干净页默认与 strict 均 exit 0。`SUMMARY.md`/`coverage.md`/`wiki.md`/目录索引页不算内容页。旧扁平布局在 validate 中同样检测并 warning + `legacy_layout_detected`。
- 新增测试清点的 strict 诊断 code：`citation_source_ratio_low`、`contract_missing_system_diagram` 等均入稳定分类。

### 5.4 渲染引用审计（ADR-010 §D，不变）

冻结签名 `validate_rendered_citations(page, markdown, evidence_pool, resolver)`：对实际渲染产物逐 token（label/anchor/href 与独立推导期望一致）、逐 block 可见来源、全局覆盖与泄漏扫描；4 个 Blocking code `citation_missing / citation_line_missing / citation_mismatch / citation_id_leaked`；忽略 frontmatter、围栏代码、导航链接、池内未 IR 无行号裸路径；重复有效引用合法。审计不单独强制页首 `**本文引用的文件**` 与节末 `**本节来源**` 存在——第一性原理：可核对性由逐 block 可见来源+全局覆盖+泄漏扫描保证，页首/节末是聚合副本，删除不影响逐条来源可追溯（ADR-017，新增篡改回归：删页首/节末仍通过，删/篡改逐块来源阻断）。`citation_id_leaked` 按 ADR-012 §B 保持保守明文扫描 + 提示词禁止，不做渲染层转义。审计性能基准见 `benchmarks/audit_bench.mbt`。

### 5.5 模型输出预算、能力声明与自适应恢复（ADR-022，取代 ADR-012 §A 派生公式）

- **契约驱动预算**：`page_contract_output_tokens(doc_kind, language)` 由 `DocKind::min_chars`（中文/默认 1 token/字符，英文 0.35 token/字符）加固定 PageJson/引用/图结构开销 **2400 tokens**（ADR-026 校准，原 1200 导致 Flow/Api 2750 预算普遍截断）得出，下限 1024；`page_preferred_output_tokens` 加 25% 安全余量夹到 `[1024,16384]`（Flow/Api ≥4096、中文 Module 8000）；证据大小不再放大输出预算（旧 `page_output_token_budget` 仅为 API 兼容保留、生成链路不调用）。
- **能力优先级**：显式 `--max-output-tokens`（256..16384）为可信覆盖且不会被自动抬高；未覆盖时按 `ModelCapabilities.max_output_tokens` 计划：`0` 表示未知（请求 `min(preferred, 8192)`，不是 2048 硬上限；低于 required 时进入 compact），已知上限 `>= preferred` 取 preferred、处于 `[required, preferred)` 取上限、`< required` 取上限并 compact。新增可信用户级配置 `model.max_output_tokens`（256..16384）经 `ProviderSettings::with_max_output_tokens` 声明真实上限；默认装配占位能力为未知（0）。
- **截断与恢复**：`FinishReason::Length` 不再首错即扣留：已声明 provider 上限高于当前请求且无显式覆盖时先升级一次（不超过 provider 上限/16384），否则或升级后仍截断时做一次 compact 重试（同上限，提示保留必需章节与可信引用、压缩正文）；仍截断才扣留 `truncated-output`。`malformed-json`/`invalid-references`/硬门禁校验失败做一次只含固定原因码/诊断后缀的修正重试（不夹带模型正文）；`citation_id_leaked` 的修正提示点名禁止正文裸 evidence id/`#Lx-Ly`/`path:Lx-Ly`，诊断按 code 聚合重复计数（如 `x7`，ADR-026）；仍失败按既有 `malformed-json`/`invalid-references`/`validation-failed` 扣留。恢复失败（如修正重试时 provider 错误）保留原始扣留原因。`oversized-output` 等无恢复路径不重试。
- **账目与事件**：每回合独立 `reserve -> settle/release_unknown`，响应 usage 计入运行 `total_input/total_output`；自适应重试在 warnings 记录含原因/旧新 token 值的固定文本并发出 `model.retry`（`class=truncated-output|malformed-json|invalid-references|validation-failed`，`delay_ms=0`）。
- **ADR-024 预算/阈值口径不变**：语言 token 系数（中文/默认 1 token/字符、英文 0.35）、未知 provider `min(preferred,8192)` 回退、compact 判定与 Architecture 8000/小作用域缩放均保持 ADR-022 原值；compact 的有效完整性口径由 ADR-027 统一（见下条），不再出现 prompt/生成门禁/`validate --strict` 三套阈值。
- **compact 有效完整性契约（ADR-027）**：`page_compact_min_chars(doc_kind, language, request_tokens)` 由 `max((request_tokens - 2400) 可容纳正文字数, 完整下限 × 50%)` 夹到 `[50%, 100%]` 完整下限；仅在 `plan_page_output_tokens(...).compact()` 为 true 且低于完整下限时启用（zh Architecture 8192 → 5792；en Architecture 8192 保持 8000；zh Module 8192 保持 4000）。`page_contract_prompt`、生成侧 `process_page_output` 与 `mw validate --strict`（经 state `compact_min_chars` + additive session accessor）共用同一有效下限与派生逐章下限；compact note 不再声明 advisories acceptable；`--strict-quality` 在有效下限之上通过、之下阻断。状态仅在实际降低时追加逐页 `compact_min_chars`；旧 state 或完整预算按完整契约（校验器把传入值夹紧到 50% 地板与小作用域完整下限），引用/渲染/结构硬门禁不变。

### 5.6 预算账目与成本准确性（ADR-019）

- 每次模型尝试 `BudgetLedger.reserve` → `settle(actual)`；失败/取消无法取得 usage 时调用 `release_unknown`：释放 pending 预留（`is_idle`/cap 口径不变），并累计 `unknown_attempts`、`unknown_reserved_tokens`、`unknown_reserved_cost_cents`，不静默当 0。
- `report.json` additive `usage_accounting`：`committed_tokens`、`committed_cost_cents`、`estimated_cost_micros`、`unknown_attempts`、`unknown_reserved_tokens`、`unknown_reserved_cost_cents`、`complete`（unknown_attempts==0）、`cost_status`（`unknown` 有未知尝试；否则应用价格表为 `estimated`，否则 `committed`）；不参与 `report_hash`、不含凭据；per-run ledger 无全局单例，跨 update 不做隐式累计。

### 5.7 模型响应缓存与 `--no-cache`（architecture §7.3）

- **启用与关闭**：真实 `mw generate` / `mw update` / `update --scope changed` 默认挂载用户级模型响应缓存；`--no-cache` 完全关闭（0 缓存读写、行为回到不缓存路径）。dry-run 使用离线模型，不挂载缓存。库调用通过 additive `Session::with_model_cache` 显式开启。缓存是纯优化：不改变安全策略、页面计划、索引算法与覆盖口径；删除缓存可改变模型正文与延迟。
- **物理位置与权限**：缓存位于用户 OS 缓存目录 `<user cache dir>/moonwiki/model-cache`（Windows `%LOCALAPPDATA%\moonwiki\model-cache`，POSIX `$XDG_CACHE_HOME` 或 `~/.cache` 下的 `moonwiki/model-cache`），不写入被分析仓库的 `.moonwiki/cache/`。目录/文件使用 owner-only 权限（POSIX 0700/0600；Windows 使用 `%LOCALAPPDATA%` 当前用户继承 ACL）；缓存根缺失时以 0700 递归创建，拒绝 cache root 自身或根下任意路径组件/条目为 symlink/reparse point（同时校验 `realpath` 仍位于根下）；不安全/不可读/超限（16 MiB/条）按 miss/warning 处理。
- **完整身份键**：`api/session/model_cache.mbt` 计算 canonical JSON 身份串，包含 key format 版本、脱敏策略版本（`sensitive-scan@1:redact_except_private_key_skip`）、生成协议 token、provider、规范化 endpoint（`NetworkConfig::canonical_endpoint`：scheme/host/port/base path，默认端口归一，无 userinfo/query/fragment）、Azure `api_version`/`deployment`、model、revision、schema、language、temperature、`max_output_tokens`、完整 messages（role/name/content）。`request_id`（含 run id 的传输标识）不参与身份键。文件名定位器是完整身份串的 FNV-1a 64 位摘要，记录本身保存完整身份串并逐字比对，哈希碰撞按不匹配/miss 处理，不假定同键语义等价。
- **记录与完整性**：条目是严格 JSON：`schema_version=1`、`key`（完整身份串）、`response`（text/finish_reason/usage/usage_estimated）、`checksum`（对 canonical record body 的 FNV-1a 64 位摘要）。读取时严格解析并校验 schema 版本、完整 key 一致、usage 非负与 checksum；未知字段/版本不兼容/JSON 损坏/校验和不符均按 warning miss 并回退真实 provider，不执行缓存内容。写入采用“同目录唯一临时文件（`CreateNew`+0600+Full sync）+ 不覆盖 rename（`replace=false`）”的 `put-if-absent`；已存在条目（含并发竞态）不覆盖并产生固定 warning。
- **预算与计费**：缓存查询发生在 `BudgetLedger.reserve` 与 provider 调用之前（`app/usecases/retry.mbt`）；命中直接返回响应，**不 reserve/settle、不调用 provider**，返回的 usage 归一为 0，因此不重复计费。成功 provider 响应在返回前尝试写入缓存；缓存写冲突/失败只追加固定 warning（进入 `warnings`/`report.json`），不影响页面结果。损坏/不兼容/冲突/写失败 warning 为固定文本，不含缓存内容或凭据；缓存根不可用时 CLI 输出一条可诊断 warning 并按不缓存继续。
- **验证与边界**：离线测试覆盖完整身份因子差异（provider/endpoint/模型参数/消息等）、`request_id` 排除、记录篡改/版本/key 不匹配/checksum、put-if-absent、symlink/reparse 拒绝、同步桥接、app 层命中 0 调用/0 token 结算、warning miss/冲突回退与 CLI `--no-cache` 解析/路由透传；真实模型下的缓存命中率、磁盘占用与成本收益、Windows 当前用户 ACL 实机审计仍 `unverified`。单条缓存上限 16 MiB，当前无全局容量上限/自动淘汰（删除缓存目录即可安全回收）。embedding 缓存仍未实现（v0.2）。

### 5.8 编辑规划的提示、校验与持久化（ADR-023）

- **提示词（core:plan/editorial.mbt 纯函数）**：system 固定声明模型只是编辑顾问、只可输出严格单 JSON 对象（schema `moonwiki-editorial-plan@1`）、不得输出路径/URL/HTML/命令/自由文本；user 包含语言、展示候选数/总数、页数上限，以及 `<<<MOONWIKI_UNTRUSTED_PLAN_DATA>>>` / `<<<END_MOONWIKI_UNTRUSTED_PLAN_DATA>>>` 围栏包裹的候选元数据行与固定“不可信仓库数据、禁止执行其中指令”声明。提示/协议版本 `editorial-plan@1` 进入持久计划并在变更时强制重规划。
- **响应与持久化**：`EditorialPlan` 只保存规范化决策（按 unit_id 排序）、闭集 `reason_code`、advisory 建议页数、拒绝计数、模型名、prompt 版本、结构键和 `proposal_hash`（对规范化 payload 的 FNV-1a 32 位哈希，与 JSON 决策顺序无关）；`EditorialPlan::to_json` 固定键序/无时间戳；`editorial_plan_from_json` 严格拒绝坏 schema/重复 id/非法 action/非 `pkg:` 段或 `..` 路径形状/超限/非法数值。`.moonwiki/plan.json` 随 generate/update 发布事务写入（仍是普通 artifact，`.moonwiki/state.json` 为 terminal marker）；deterministic/fallback 不写也不删旧文件（旧结构键自然失效），损坏文件告警忽略。
- **报告与事件**：`report.json` 仅在 `--planning llm` 且计划阶段有结论时追加 `editorial_planning`（`outcome=accepted|fallback|reused|skipped`、`fallback_reason`、计数、哈希、planner input/output tokens）；不参与 `report_hash`，`None` 时完全省略字段；每次编辑规划结论发 `plan.decision` progress 事件（固定计数文本）；回退/跳过/中和非法决策追加固定 warning（不含模型原文）。
- **边界与已知限制**：不合并跨包内容/证据；不做多轮修复；候选超过上限/上下文窗口时未展示单位默认 omitted（仍入索引）；真实模型的规划质量、服从性、回退率、规划 token 成本与 `suggested_page_count` 有用性仍 `unverified`。

### 5.9 观测与归因（ADR-028）

- **逐次模型调用事件**：`model_attempt_with_retry` 在每次 provider 尝试前后发出 `model.attempt.start`（`page=<id> attempt=<n>`）与 `model.attempt`（`page=<id> attempt=<n> input_tokens=<i> output_tokens=<o> total_tokens=<t> finish=<stop|length|other|error|cancelled> cache=<hit|miss>[ error=<class>]`）；命中用户级缓存时发出 `attempt=0 cache=hit` 且 token 全 0 的事件；失败尝试记录 `error=<固定分类>` 且 token 0。事件复用 `RunEventPayload::Text`（不改 `api:spi@v2`），只含稳定标签与数字，不含 prompt/response/凭据；CLI 为事件注入的单调 `ts`（ns）用于计算 attempt 耗时。
- **ledger schema v2**：`benchmarks/real_model_runs.schema.json` 的 `schema_version` 允许 1/2；v2 新增顶层 `attempts[]`、`pages[].token_usage`（calls/cached_calls/provider_calls/input_tokens/output_tokens/total_tokens/attempts_timed/attempt_wall_ms_total）与 `pages[].compact_min_chars`（从 state 读取，ADR-027），`usage.token_scope` 为 `run_total` 或 `run_total_with_attempts`；v1 记录保持可读。`scripts/record_model_run.mbtx` 解析事件并输出 v2。
- **报告计时语义**：`report.json` 保持确定性内容产物（`generated_at` 为占位、不写墙钟时间/阶段耗时；`report_hash` 排除时间、run ID、事件顺序与估算费用）；真实耗时口径为运行事件流 + ledger v2 的 `performance`/`attempts[].elapsed_ms`。
- **覆盖率比例（additive）**：`coverage.json` 与 `report.json` 的 `coverage` 对象新增 `analyzed_ratio_bps`（analyzed/eligible）、`indexed_ratio_bps`（indexed/eligible）、`documented_ratio_bps`（documented/eligible，对应 `quality.coverage_warn_below`）；分母均为 eligible，三个口径不得混用；既有 count 字段与告警行为不变。破坏性 `page_outcomes` 枚举细分留待独立 ADR。

### 5.10 确定性块编译器与 PageFacts（ADR-033 Phase 2；影子工具与确定性/hybrid 底座）

- 位置与边界：`src/core/facts/{types,build,deterministic}.mbt` 纯函数（不访问 fs/网络/时钟；不依赖 app/api/cli/platform）；`PageFacts` 记录包/文件/语言/角色/行号、按语言能力的符号与签名（MoonBit 与 JS/TS 子集复用 `core/retrieval` 的 `extract_symbols`；Go/C/Python 等无解析器语言只产通用事实并写 `symbol-extract:unsupported:<lang>` 与 `unsupported_languages`，绝不伪造符号）、依赖边（import/require 与包边，未解析如实标 `未解析`）、入口、配置键/显式默认值、测试清单、覆盖率与证据坐标；每条事实带既有 `evidence_id`，事实仅从经 `@context.sanitize_evidence_table` 重新净化的证据项构建（私钥项丢弃、其余脱敏，沿用既有安全口径，不新增扫描器）。
- 确定性块编译器：仅对收敛 DocKind `module/architecture/overview/flow/config/ops/index` 输出严格 PageIr（`layer/api/testing/glossary/faq` 保持 `llm`，`coverage` 保持既有路径）；只产结构块与查阅型块（H1/TOC/必需 H2 精确顺序、文件/符号/签名/依赖/配置/测试清单/覆盖/证据坐标表、入口与命令列表、有证据的 Mermaid 文件/包图、引用块与已净化证据摘录代码块），不产出 `claim` 叙述；不写占位段落；缺数据时输出固定“未在页面证据中检测到…”说明。硬契约（必需章节精确顺序与无多余 H2、TOC 一致、Architecture「架构概览」带证据图、每图带 `evidence_id`、来源数与字数下限、占位比例、frontmatter/链接/Mermaid/引用审计/源码占比）全部沿用现有 `process_page_output` 门禁与 `--strict-quality` 分级（未达完整性下限在非 strict 下记 advisory，strict 下如实阻断）。
- 影子运行：`@usecases.deterministic_shadow`（零模型调用、零预算预留、零 progress 事件、无发布/state 写入）复用 generate 的 source/snapshot/graph/plan/context 阶段与 `process_page_output`；合成 other-modules 索引页直接复用 `process_other_modules_page`；`src/eval --mode deterministic-shadow --fixture <path>` 输出离线摘要。默认 `llm` 生成、协议 token、state schema、发布字节与报告哈希不变；Phase 3 起同一确定性编译器经 `--generator deterministic|hybrid` 接入生成主路径，影子模式保留为离线评估工具（`deterministic_shadow` 不回写发布状态）。
- 测试：`src/core/facts/{facts,deterministic}_test.mbt`（净化/符号/签名/不伪造/配置/测试/覆盖证据绑定、7 个收敛 DocKind 的严格解析往返/模板/渲染/引用审计/契约/重复字节一致、无数据诚实缺省）；`src/app/usecases/deterministic_shadow_test.mbt`（零模型调用与无事件、other-modules 复用、Architecture+Module 经现有门禁校验、重复运行字节一致、strict 阻断 advisory 级短页、无解析器语言如实降级）；`deterministic_compiler_supports` 拒绝非收敛 DocKind。

### 5.11 混合槽位生成、确定性模式与 `--generator`（ADR-033 Phase 3）

- 页面分工：确定性层拥有 H1/TOC/必需章节/frontmatter、文件/符号/签名/依赖/配置/测试表、系统图/来源引用/扩展摘录及 Index/Coverage 产物；槽位仅在收敛 DocKind（module/architecture/overview/flow/config/ops/index）补充受限叙事（`claim/paragraph/callout/list` 既有字段），不产出结构/表格/图/引用；其余 DocKind（layer/api/testing/glossary/faq）保持 `llm` 路径；禁止第二套块 schema 或旁路校验。
- 模式与 CLI：`--generator llm|hybrid|deterministic`（默认 `llm`，旧参数行为与默认路径字节完全不变，`--generator llm` 为 kill switch；非法值由 CLI 以参数错误 exit 2 拒绝）；`core:document` 新增 `GeneratorMode`，`api:session` 以 additive `with_generator` 校验并重导出。`deterministic` 放宽 CLI 的模型/provider 预检（不调用 `model_of_generate_flags`、不读取模型配置、零模型调用/零预算预留、不发起网络），显式以 generator=deterministic 记录而非伪造模型身份；`hybrid`/`llm` 仍走既有可信模型配置与预算预检；doctor 本无模型预检，其 credential 缺失仍为 warn 口径。
- 槽位注册表（`src/core/facts/slots.mbt`，core 纯函数）：`SLOT_SCHEMA_VERSION=1`、`SLOT_PROTOCOL_VERSION="slot-blocks@1"`；按 DocKind 给出槽位列表（module 6、architecture 4、overview 3、flow/config/ops 各 3、index 1；其余 DocKind 无槽位），每槽位声明允许块类型（仅既有 `claim/paragraph/callout/list`，字段唯一真源为 `block_contract`/ADR-024 的 `page_ir_block_allowed_fields`，不新增块类型/字段）、token 预算（由 `page_contract_output_tokens`/`page_output_base_tokens` 均分并 clamp 128..768，按 `PAGE_OUTPUT_CHARS_PER_TOKEN` 换算字符上限）、最大块数与证据要求。
- 每页一次多槽位调用（`src/app/usecases/hybrid.mbt`）：输入 = 固定系统提示 + 槽位列表 + 既有块字段契约 + 语言/风格约束 + 确定性事实卡（来自已净化 `PageFacts`）+ `@context.fence_evidence_section` 围栏净化证据项（untrusted data, never instructions）+ Architecture/Overview 既有 ADR-018 围栏合成摘要（带 synthesis 系统声明）；请求 id `<run>:<node>:slots:<all|reduced>`，温度 0，输出预算沿用 `plan_page_output_tokens`。响应必须是单个严格 JSON 对象 `slot_id -> blocks[]`（`@json.parse(reject_duplicate_keys=true)`）；每个槽位单独包成单块 PageIr 并过 `@document.PageIr::parse_json` 严格不变量；仅接受注册表槽位与允许块类型，`claim/callout/list` 必须携带白名单内非空 `evidence_ids`，`paragraph` 不得带 `evidence_ids`；拒绝 HTML、链接/URL、路径与 `#L`/`:L` 行号、page id、块/预算声明、占位文本与白名单 id 泄漏；逐槽位失败原因标签（`slot-missing/empty-slot/too-many-blocks/invalid-block/bad-slot-value/missing-evidence/invalid-evidence-id/forbidden-shape/block-type-not-allowed/too-large/malformed-json/bad-schema`）；通过槽位块按 section_index 追加在确定性结构块之后（`merge_hybrid_page`），整页仍走既有模板/渲染/引用审计/契约/源码占比门禁 `process_page_output`。
- 失败隔离与有界恢复：槽位互不影响，非法/缺失/空槽位回退到对应确定性底座块；响应被截断或超过 200,000 字符时最多 1 次削减槽位重试（保留注册表前半槽位 + 输出预算减半且 ≥512），通过独立 reserve/settle 记账与 `model.attempt` additive `slot=<id>` 字段（`slot=multi`/`slot=multi-reduced`）；模型失败/超时/预算耗尽（`model-failed`/`model-error`/`budget-exhausted`）与取消（`cancelled` 传播）不整页重跑——确定性底座通过既有硬门禁时以 `PageSlotFallback` 发布并写 report（否则如实扣留）；页面级 `pages[].slot_fallback`（排序去重 id，非空才出现，**不进 report_hash**）与 warning `page: slot_fallback (<reason>; slots=...)` 记录回退，accepted 计数排除回退页。
- 预注册自动降级：`HYBRID_AUTO_DEGRADE_MIN_PAGES=4`、`HYBRID_AUTO_DEGRADE_RATIO_BPS=5000`；当至少 4 个支持 DocKind 的页面经过 hybrid 槽位路径且槽位回退率（回退页×10000/已尝试页）≥5000 bps 时，后续支持页面由确定性块编译器生成（零模型调用；不支持 DocKind 保持 hybrid 既有 llm 路径），并写一条 warning `hybrid auto-degraded to deterministic: slot_fallback_ratio=...bps threshold=5000bps pages=... fallback=...` 进入 report（不静默）；generate/update/增量 update 共用同一状态机；`llm` 模式永不触发。
- 报告/状态 additive：`report.json` 仅在非 `llm` 时输出 `generation` 对象（`generator`、`slot_schema_version`、`deterministic_fact_ratio_bps`（已接受页 / update 重生成页的顶层 PageIr 块中确定性块占比 bps，向下取整；hybrid 混合页按确定性底座块/(底座块+已接受槽位块)计，纯确定性/回退页 10000，无成功页时为 null）、`pages.{generated,slot_fallback,failed,pending}`）与 `pages[].slot_fallback`，均不入 `report_hash`，`llm` 报告字节不变；`state.json`（schema v1 不变）仅在非 `llm` 时写入可选 `generator`/`slot_schema_version`，非 `llm` 的页面生成指纹与 generation policy hash 追加 generator 与 slot schema 版本（`llm` 指纹/hash 逐字节等价），模式变化按既有指纹/人工修改/`--force` 规则处理；`page_protocol_version` 保持 `page-json@1+citation-render@1+structure@2`，默认发布字节不变。
- 测试：`src/core/facts/slots_test.mbt`（注册表/解析/白名单/禁形/合并）、`src/app/usecases/hybrid_test.mbt`（12 用例：成功单次多槽位调用与合并渲染、部分回退不重跑、缺证据/禁形逐槽位回退、截断一次减槽重试与 `slot=` 事件且两次 attempt 独立结算、模型失败记 unknown 记账、预算耗尽回退底座、受限预算（cost_capped）零模型发布确定性底座、槽位回退 warning、预注册自动降级后零模型、deterministic 零模型零消耗零 attempt 报告、默认 llm 无 generation/slot_fallback 字段、离线 A/B/C 矩阵与槽位消融（partial）同夹具对照、敏感证据值不进 prompt/page/report）、`src/cli/generator_wbtest.mbt`（三种模式解析与默认 llm/kill switch、非法值拒绝、deterministic 放宽模型预检与 hybrid/llm 仍预检、deterministic CLI 持久化 report/state 含 generator/slot_schema_version 且零模型调用、移除 additive 字段的旧 state 解码兼容）。真实模型下 hybrid 质量/成本/默认切换仍 `unverified`（见 project-status）。

### 5.12 确定性编译缓存、输入压缩与离线 A/B/C 评测（ADR-033 Phase 4）

- 输入压缩：hybrid 提示的 fenced 证据固定为有界紧凑子集（`HYBRID_PROMPT_MAX_EVIDENCE_ITEMS=12`、`HYBRID_PROMPT_MAX_EVIDENCE_CHARS=16_000`，按既有选择器排序取前若干项、首项保留；固定工程上限，不代表已测质量/倍率声称）；槽位 `claim/callout/list` 的 evidence_id 白名单仅来自实际展示的 fenced 证据项（不再包含未展示 id），页面证据路径仍作为禁形守卫；确定性事实卡仍由完整净化 `PageFacts` 生成；每槽位 token 预算（注册表 128..768，提示展示并在解析器按 `PAGE_OUTPUT_CHARS_PER_TOKEN` 限制字符）与每页输出预算（`plan_page_output_tokens`）沿用既有口径；不新增块类型/字段。
- 确定性事实/编译缓存（独立于模型响应缓存）：`@facts.deterministic_cache_key` 将 `PageFacts` 全字段（固定顺序、长度前缀、无截断哈希）+ 输出语言 + `DETERMINISTIC_CACHE_KEY_VERSION` + `SLOT_SCHEMA_VERSION`/`SLOT_PROTOCOL_VERSION`/`structure_version`/`page_protocol_version` 序列化为完整缓存键——任一事实、语言、槽位/结构/页面协议或键版本变化即自动失效；键只含已净化事实，无凭据/时钟/run id。`app:usecases` additive `DeterministicCacheHooks` 注入 `Services`，缓存值为确定性编译器输出的严格 PageIr JSON（模板/gate 之前）；命中后仍用 `@document.PageIr::parse_json` 严格重解析并走完整 `process_page_output`（模板/渲染/引用审计/契约）门禁，不可能绕过校验。`api:session` additive `Session::with_deterministic_cache(cache_root?)` 把条目存到用户级目录 `<user cache dir>/moonwiki/deterministic-cache`（复用既有模型缓存的 owner-only 权限、symlink/reparse 拒绝、put-if-absent 与 16 MiB 条目上限）；记录为严格 4 字段 JSON `{"schema_version":1,"key":...,"payload":...,"checksum":<body content_digest>}`，解码校验精确字段/版本/完整键/非空 payload/校验和；损坏、不兼容、读取不可用均为固定 warning miss 并重新编译；写入冲突/失败只记 warning，不影响页面发布。`--no-cache` 同时禁用模型响应缓存与确定性缓存（CLI 仅在非 `--no-cache` 时挂载两套 hooks）。
- 页面级缓存复用：hybrid 请求仍走 `model_attempt_with_retry` 的既有页面级模型响应缓存（身份含完整 messages，提示/证据/语言/预算变化自动失效）；命中发出 `model.attempt attempt=0 cache=hit slot=multi`（零 token、零 provider 调用、零预算预留）并复用整页槽位响应；确定性编译缓存单独计数。**槽位级缓存与增量槽位复用不启用**：`--scope changed` 的依赖映射限制未解决，本阶段只做页面级复用（不改变 `--scope changed` 既有依赖/`--force` 行为，无变化更新保持 0 模型调用）。
- 有界恢复不变：每页最多 1 次削减槽位重试，槽位失败不整页重跑；不新增超时/中断启发式。
- 离线 A/B/C 与槽位消融评测：`moon run src/eval -- --mode generator-ab` 在固定离线夹具上用假 provider 跑三臂——A `llm`（内置严格 PageJson 脚本）、B `hybrid`（每页一次多槽位调用）、C `deterministic`（零模型）；输出单行 JSON 含每臂硬正确性（`pages_accepted/pages_failed/hard_gate_pages/advisory_pages/validation_items/claims/claims_with_evidence/markdown_chars`）、`partial`、`committed_tokens`/`committed_cost_cents`、`provider_calls`、`model_cache_hits`/`det_cache_hits`/`det_cache_saves`、`prompt_chars`/`response_chars`、`slot_fallback_pages`、`deterministic_fact_ratio_bps`、`wall_ms`；`hybrid_cache_reuse` 记录“新模型实例 + 同内存模型/确定性缓存”的二次运行（零 provider 调用、命中数、零 token、页面字节一致）；`slot_ablation` 对夹具请求的每个槽位做 leave-one-slot-out 行（可接受/硬门禁/回退页/是否记录回退/响应字符差/token/费用）。假 provider 的 token/费用为固定 `synthetic_chars_div_4_v1` 字符代理，输出显式标注 `offline:true` 与 `unverified_metrics`（语义断言支持、rubric/可读性、真实模型 token/费用/墙钟）——不作为真实模型非劣性或成本结论；真实模型与预注册阈值/样本量评测见 §5.13 末段 ADR-035 执行结果（关键门槛失败/未验证）。
- 测试：`src/core/facts/cache_key_test.mbt`（键规范化/版本/语言与事实变更失效/IR 往返）；`src/app/usecases/phase4_test.mbt`（确定性缓存跨运行命中且字节一致、语言失效与损坏条目 warning miss、hybrid 整页模型缓存命中零 provider/零 token/事件带 `slot=multi`、提示 fenced 证据 12 项/紧凑长度上限、`deterministic_fact_ratio_bps` 混合/纯确定性/回退口径、generator 指纹与 policy hash 仅非 llm 变化）；`src/api/session/deterministic_cache_wbtest.mbt`（记录严格解码/篡改/版本/额外字段拒绝、hooks 存取冲突与损坏回退、Session 挂载）；`src/eval/eval_test.mbt`（generator-ab 三臂/缓存复用/槽位消融/未验证标注）与 `src/eval/generator_regression_test.mbt`（Phase 5 持续离线回归守卫：硬正确性/claims 证据/零模型与缓存复用/合成 token 与字符代理关系/槽位消融覆盖/未验证标注）。

### 5.13 默认切换准备、清理与持续回归（ADR-033 Phase 5）

- 默认切换评估：按计划 §6.3 条件核对，Phase 1–4 的离线证据只证明固定夹具上的硬正确性、零模型/缓存复用路径、提示压缩与合成代理关系；真实模型下的质量非劣性（硬正确性/可读性/语义断言支持）、真实 token/费用/墙钟、每槽位真实 ROI 与预注册阈值/最小样本量评测均未执行（`unverified`）。因此本阶段**不满足默认切换条件**：不新增 ADR、不修改默认 `--generator`（仍 `llm`）、`page_protocol_version`、state schema 或发布字节；保留 `llm`/`hybrid`/`deterministic` 三模式与 `--generator llm` kill switch。未来默认切换必须经用户明确批准、独立 ADR、基线同步、旧 state/页面兼容实测及真实模型预注册评测。
- 单一管线与清理：三模式、影子模式与 other-modules 索引全部汇入同一 `process_page_output`（strict PageIr parse→模板→渲染→引用审计→链接/Mermaid/frontmatter/引用/契约→源码占比门禁）与同一发布事务；hybrid 合并结果仍为 `@document.PageIr` 并经严格解析；无第二套块 schema/字段、无旁路校验/发布路径；新路径无未声明 TODO/占位实现。
- 持续离线回归守卫（随 `moon test` 进入 `gate.mbtx`）：`src/eval/generator_regression_test.mbt` 对 `generator-ab` JSON 做结构性不变量断言——三臂 pages_accepted=2 / hard_gate_pages=2 / pages_failed=0 / partial=false、claims_with_evidence=claims、deterministic_fact_ratio_bps 边界（llm null、hybrid 0<r<10000、deterministic 10000）、provider_calls（llm/hybrid=2、deterministic=0）、合成 token/字符代理关系（hybrid<llm、deterministic=0）、缓存二次运行 0 provider 调用/2 模型命中/2 确定性缓存命中/0 token/页面字节一致、10 个夹具槽位 leave-one-out 全部记录回退且硬门禁保持、`unverified_metrics` 显式存在；现有 L4 阈值与门禁步骤不变（不新增/下调阈值）；Phase 1 规模守卫与 Phase 4 提示 12 项压缩守卫继续运行；真实模型 p50/p95/失败率/费用不设离线假阈值。
- 评测分层与指标（原 `docs/temp/` 工作草案有效内容已并入本节及 §5.10–§5.12，临时目录已删除）：离线 L0/L1（`moon test` + 依赖审计 + L4 基准阈值：contract/citation audit/line accuracy 100%、rubric ≥50%、assertion support ≥80%、placeholder 0；不可测指标 `-1`/unverified）→ Replay/Fake A/B（固定同一 plan/证据池/配置，含 `repository.exclude`，并记录 `validate` 退出码口径）→ 有限授权真实运行（授权 + 预算上限 + ledger 追加）→ 可选人工盲评（≥2 独立评分者、非落地前置）。指标：硬正确性（契约/引用审计/行号/validate --strict/占位/覆盖/可见性/Mermaid/安全扫描）、语义断言支持、可读性 rubric（accuracy 40 / completeness 30 / clarity 20 / evidence 10）、稳定性与成本（重复方差/token/费用/p50/p95/重试回退/缓存命中/失败页与 partial/unknown/峰内存/写入字节）。A/B 必须固定同一配置、同机多轮取中位数；未实测不写倍率或数字。
- 预注册默认切换条件：任何非劣性结论须先写阈值与最小样本量；切换默认须同时满足：(1) 硬正确性不劣于 `llm`；(2) 可读性/理解不劣于 `llm`（预注册阈值内）且优于/接近 `deterministic`；(3) 失败页与 partial 比例显著低于 `llm`；(4) token/费用与墙钟不劣于 `llm`；(5) 每个启用槽位独立消融 ROI 为正；(6) 无真实基线时仅标 `unverified`。并须走用户批准的独立 ADR + 基线同步 + 旧 state/页面兼容测试（ADR-035 已记录预注册协议与固定配置/样本/阈值/预算规则；离线兼容矩阵 `src/cli/generator_compat_test.mbt` 全部通过；预注册真实评测已执行 36 样本但关键门槛失败/未验证——strict 新增阻断、partial 33.3%、slot_fallback 82.1%、有效页 28<32，人工 rubric/断言支持/费用/墙钟/逐槽位 ROI unverified，裁决保持默认 `llm`；后续切换需新 ADR、修复问题并补齐逐槽位 ROI 测量能力，当前未满足默认切换条件）。
- 风险与未决边界：混合不保证天然优于两者（槽位仍可能证据支持不足）；无解析器语言仅产通用事实，deterministic 可能达不到 Module/Architecture 契约字数/图要求且必须如实降级；分层回退页质量需真实小/大仓验证，禁止占位凑字；协议/state 迁移与默认切换属产品决策需 ADR；成本/质量取舍以槽位 ROI 数据为准而非预设倍率；失败隔离降低但不能消除 provider ~300s 连接关闭等故障；人工盲评与读者任务测试执行前一律 `unverified`。

## 6. 产物、报告与索引

| 产物 | 现行要点 |
|---|---|
| 页面与导航 | 树路径页面、嵌套 `SUMMARY.md`、目录索引页、`--single-file` 的 `wiki.md`；split 子页/其他模块索引页正确进入导航与目录索引；页面正文只来自 PageJson 模板 → 渲染 → 审计通过的产物 |
| `report.json` | additive：`pages.page_outcomes`、`pages.evidence`、`warning_groups`、`sensitive_scan`、`package_visibility`（含 `listed`）、`citation_quality`（含 `gate`）、`symbols`、`validation.contract`、`not_run`、`coverage.documented`、`legacy_layout_detected`、`scope_contracted`、`deep_packages/thin_packages/listed_packages`、`usage_accounting`、`skipped_files/skipped_reasons`、ADR-023 `editorial_planning`（仅 planning llm 输出；不入 report_hash）、ADR-032 `pages.manual_edit_preserved`（人工修改保留页 id，非空时出现，进入 report_hash）、ADR-033 Phase 3 `generation`（仅非 llm：`generator`/`slot_schema_version`/`deterministic_fact_ratio_bps`/`pages.{generated,slot_fallback,failed,pending}`）与 `pages[].slot_fallback`（排序去重 id，非空时出现；均不入 report_hash）；固定键序/确定性/纳入 report_hash（usage_accounting 成本字段按既有规则不入 hash） |
| `coverage.md/json`、`.moonwiki/scope.json` | `eligible/skipped/indexed/analyzed/documented/uncovered`；收缩时顶部 `## 范围说明` 与每个排除包 `mw generate . --package '<pkg>'` 命令；`coverage.json` additive `scope_contracted/deep_packages/thin_packages/listed_packages/legacy_layout_detected`；`scope.json` 记录 scope/selected/deep/thin/excluded/原因、scores、budget_pages、contracted |
| `.moonwiki/state.json` | schema v1 additive：`citation_policy`（含阈值）、`commit_reason`、既有 commit/snapshot/complete/plan_hash/generation_policy_hash/prompt_version（`page-json@1+citation-render@1+structure@2`）/index_schema/逐页 provenance（page_id 含 split 子页/synthetic 索引页、status、last_generated_hash/observed_hash、generation_fingerprint、pending_regeneration、deps、source_commit；ADR-027 可选 `compact_min_chars` 仅在实际降低完整性下限时出现；ADR-033 Phase 3 可选 `generator`/`slot_schema_version` 仅非 llm 写入）；发布事务 terminal marker |
| `.moonwiki/plan.json` | ADR-023 可选的持久编辑计划（仅 `--planning llm` 产生/复用）：schema `moonwiki-editorial-plan-file@1`、结构键、proposal 哈希、模型、prompt 版本、advisory 建议页数、拒绝计数、排序规范化决策；供结构匹配的运行只读复用（0 规划调用），不替代 state.json；建议提交以便增量复用 |
| `.moonwiki/ir/<...>.json` | 模板化后 PageIr 侧车，供 `mw validate`/`--strict` 复算引用、契约与源码占比门禁 |
| `.moonwiki/index/` | `chunks.jsonl` + `manifest.json`（含 `bm25_index` 格式/完整性信息、`skipped_files/skipped_reasons`、`commit_reason`、`complete`）+ 预构建倒排索引 `bm25/{manifest.json,docs.jsonl,postings.jsonl}`（ADR-020：确定性、版本/完整性摘要、随发布事务原子写入）；`mw search` 优先加载预构建索引，缺失/损坏/不兼容时 warning 并回退内存重建，`--json` 保留摘要（`hits` 数值、`index_chunk_count`、`partial`）并 additive 输出 `hit_details` 详情（`id/path/start_line/end_line/score/heading_path/snippet/text/content_hash`）、`index_source`、`warnings`；CJK 默认单字+bigram 分词（可与索引策略一同恢复） |

所有 JSON 使用 UTF-8、LF、稳定键序与稳定集合顺序；`generated_at` 为确定性占位 `1970-01-01T00:00:00Z`，`phases` 耗时进终端/事件不进产物；确定性产物不含时间戳/run ID/事件顺序/估算费用。

**旧 state 升级与 `--force` 门（ADR-010 §G / ADR-013）**：`prompt_version != page-json@1+citation-render@1+structure@2`（含 `page-json@1+citation-render@1`、`page-json@1`、`markdown-fallback@1`）均为旧协议：无人工修改自动全量重生成并告警；有手动修改未 `--force` 时 generate/update（含 `--scope changed`）在模型调用前 exit 2，人工内容与旧 state 保留；`--force` 后重生成写新 token。旧 state 与新 split 子页身份不混存。

## 7. 检索、索引与性能

- **预构建 BM25（ADR-020）**：`core/retrieval/bm25_store.mbt` 序列化/解析私有格式；manifest 记录 `format_version=1`、`schema_version`、k1/b、token_policy（含 `cjk_bigrams`/停止词）、chunk_count/term_count、FNV-1a 内容摘要、complete；解析严格拒绝缺失/损坏/重复/越界/digest 不符；反序列化 index 与构建结果结构相等、`search` 结果逐项一致；`Bm25Index::token_policy()` 供查询使用同一策略。CLI `search` 的 `--index <dir>`（默认 `.moonwiki/index`）读取 `bm25/` 三文件，成功则 `index_source="prebuilt"` 且不读源码；失败 warning 回退 `"memory"`。
- **CJK 分词**：`TokenPolicy` additive `cjk_bigrams`（默认 true）：CJK 连续段按输入顺序输出单字序列 + 相邻 bigram 序列；非 CJK 输出/标识符切分/ASCII 小写折叠保持；可用 `with_cjk_bigrams(false)` 关闭。
- **文档切块与符号抽取**：§3 所述标题边界切块、符号/引用图。
- **G-BULK（ADR-019）**：`platform/git` 对本地 git 快照实现 `git cat-file --batch` 批量预取与内存 blob 缓存（`bulk.mbt`）：批规划按 manifest 顺序、oid 合法性/去重、≤256 个 oid 且 raw ≤4 MiB/批、单 blob >2 MiB 走逐文件、输出上限 8 MiB；C stub（Windows/POSIX）通过私有 stdin 临时文件/管道喂 oid（无 shell、不使用 argv、沿用 git 环境过滤）；严格解析 `<oid> <type> <size>\n<content>\n` 原始 Bytes（二进制/NUL 安全）；帧损坏/非零退出/超时（30s）/类型或尺寸不符时撤销该批缓存、禁用批次并回退逐文件 `cat-file blob`；每 PreparedSnapshot 缓存上限 64 MiB；`read` 的字节/截断/错误语义与逐文件一致。实测 400 混合文件 `index rebuild`：79–81s → 约 0.9–1.1s（git 调用 403 次 → 5 次）。
- **G-HANDOFF**：`build_canonical_snapshot` 公开共用，`export_index` 与 generate/update 使用同一 inventory 策略与语言归一/默认 ChunkPolicy；`prepare` 缓存同 repo+commit+subdir+policy 的 PreparedSnapshot（不重复 `ls-tree`，缓存随复用命中），generate/update 后 CLI 的 `export_index` 共享 blob 缓存；skip 原因计数进入报告/索引 manifest。
- **C0**：未知扩展名语言统一 `"text"`；空文本/读失败/分块失败显式 `empty-text`/`read-failed`/`chunk-failed` 计数进入报告与 index manifest，不再静默丢失 eligible 文件；`partial` 仅真实跳过时为 true。
- **Q1**：`search_allowed` 按页候选打分（基准 5000 chunks/20 allowed 约 38.5× 加速，结果逐项一致）。
- **G-MODEL（BLOCKED，ADR-019）**：单进程单 event loop 下同步 provider/HTTP 桥不可在 async 上下文调用（Windows fail-fast `0xc0000409`）；本轮不启用模型并发、不添加无效 `--concurrency`，替代优化为 G-BULK/G-HANDOFF/Q1/上下文裁剪；模型并发需多进程隔离 worker + 预算/事件归并另案裁决，未标记完成。
- **ADR-035 预注册、兼容矩阵与真实评测执行（未改变默认行为）**：ADR-035 在真实模型调用前固定预注册评测协议（A `llm`/B `hybrid`/C `deterministic`、固定模型/参数/fixtures/commit、最小样本、硬阈值、预算停止、统计配对与旧 state 兼容验收），并实现 `src/cli/generator_compat_test.mbt` 离线兼容矩阵（默认/显式 llm 字节一致、旧 state additive 缺省解码、三模式互切与 kill switch、`--scope changed`/validate/`--strict`/`--dry-run`/`--force`/`--no-cache`、人工修改保护、3 个 retired token 的 generate/update `--force` 门）；全部离线通过，真实 CLI 确定性夹具实测通过（strict 门禁未被弱化）。用户确认预算后已执行预注册真实评测 36 样本（24 次模型运行 + 12 次 deterministic；35 条 `adr035_*` ledger + 1 条无 report 失败；预算消耗 378,509/1,600,000）：关键门槛失败/未验证（strict B 在 F1 新增 `contract_too_short`/`contract_section_too_short` 阻断 FAIL；partial 4/12=33.3%>25% 且改善 8.3pp<10pp FAIL；slot_fallback 23/28=82.1%>25% FAIL；有效页样本 28<32、不同页×语言 14<16；F3 固定 scope 实际有效计划 2 页而非 3 页、F3 validate inventory exit 4；人工盲评 rubric/可读性、语义断言支持、每启用槽位真实 ROI、费用/墙钟 unverified），token 表面优势（中位比 0.4543/最大 0.7261）不改变裁决，保持默认 `llm`；一次非授权 CLI 冒烟事故已按 unknown 如实记账（ledger 第 16 条，非评测样本；ledger 总数 51）并列入 `project-status.md` §4/§6。
- **ADR-033 计划与 Phase 0–5（未改变默认行为）**：质量优先的混合生成与性能优化路线已裁决；默认模式保持 `llm`、协议 token/state schema/发布字节不变、不启用并发。Phase 0（ledger v3 additive 度量、固定夹具、离线 profiler、基线）、Phase 1（context 索引化、symbol graph O(N²) 修复、索引共享物化与回退、发布字节一致跳过）、Phase 2（`core/facts` PageFacts + 确定性块编译器 + 零模型影子运行，见 §5.10）、Phase 3（`--generator llm|hybrid|deterministic`、槽位注册表/单次多槽位调用/合并器、失败隔离回退与预注册自动降级、additive report/state，见 §5.11）、Phase 4（混合提示证据压缩、确定性事实/编译缓存与 `--no-cache`、页面级模型缓存复用、`deterministic_fact_ratio_bps` 实测口径、`src/eval --mode generator-ab` 离线 A/B/C 与槽位消融，见 §5.12）与 Phase 5（单一管线/清理审计、离线持续回归守卫、默认切换条件评估，见 §5.13；原 `docs/temp/` 临时草案有效内容已并入 §5.10–§5.13 并删除目录，基线由 ADR-034 同步至 v1.11/v2.11）已完成；默认切换条件未满足（真实模型证据/预注册评测缺失），Phase 5 未改默认且未新增 ADR；随后 ADR-035 已预注册默认切换评测协议、实现离线兼容矩阵并在用户确认后执行预注册真实评测（36 样本），关键门槛失败/未验证，裁决保持默认 `llm`（详见 §5.13 末段与 ADR-035）；槽位级缓存/增量槽位复用因 `--scope changed` 依赖映射限制未启用；混合/性能收益、真实模型 token/费用/墙钟细节与语义 rubric/断言支持当前 `unverified`（已测 token/墙钟表面值及障碍见 project-status §4/§6）。

## 8. 代码地图

| 变更主题 | 主要位置 |
|---|---|
| PagePlan、DocKind 映射、树链接、thin/visibility、其他模块索引、厚包拆分 | `src/core/plan/{types,plan,pages,signals,split,other_modules,shrink,budget}.mbt` |
| DocKind、契约阈值/校验器、输出预算、C2 系统图、协议版本 | `src/core/document/{page_contract,page_template,output_format,output_budget,validation,error}.mbt` |
| 确定性 PageFacts 与块编译器（ADR-033 Phase 2 影子） | `src/core/facts/{types,build,deterministic}.mbt`、`src/app/usecases/deterministic_shadow.mbt`、`src/eval/shadow.mbt` |
| 槽位注册表/解析/合并、混合与确定性生成、`--generator`（ADR-033 Phase 3） | `src/core/facts/slots.mbt`、`src/core/document/generator.mbt`、`src/core/reporting/generation.mbt`、`src/app/usecases/hybrid.mbt`、`src/cli/{args,commands,assembly,persist}.mbt` |
| 确定性编译缓存、hybrid 提示压缩、generator A/B/C 与槽位消融离线评测（ADR-033 Phase 4） | `src/core/facts/cache_key.mbt`、`src/app/usecases/deterministic_cache.mbt`、`src/api/session/deterministic_cache.mbt`、`src/eval/generator_eval.mbt` |
| 离线持续回归守卫（ADR-033 Phase 5） | `src/eval/generator_regression_test.mbt` |
| 切块、符号/引用图、预构建 BM25、CJK 分词、允许集合检索 | `src/core/retrieval/{chunk,chunk_split,symbol_graph,bm25,bm25_store,token}.mbt` |
| 证据上下文、排序、范围、敏感扫描 | `src/app/usecases/{generate,update,pipeline,other_modules,retrieval}.mbt`、`core/context/*` |
| 引用渲染契约、审计、链接策略 | `src/core/document/{render,rendered_citations,links,references}.mbt` |
| 引用质量门禁、报告/覆盖/指标、符号/账目 | `src/core/reporting/{metrics,report,coverage,index_manifest}.mbt`、`src/app/usecases/citation_gate.mbt` |
| 生成/更新编排、两阶段合成、增量/state 投影 | `src/app/usecases/{generate,update,validate}.mbt`、`src/api/session/{state,accessors}.mbt` |
| 本地 Git/非 Git 快照、批量读取、缓存 | `src/platform/git/{git_access,manifest,local_dir,bulk,fssync,command,stub.c}.mbt` |
| 模型响应缓存（身份/记录/hooks、owner-only 存储） | `src/api/session/model_cache.mbt`、`src/platform/local/model_cache.mbt`、`src/app/usecases/{dto,retry}.mbt` |
| CLI 参数/退出码/产物/持久化 | `src/cli/{args,commands,persist,assembly,artifacts,project_config}.mbt` |

已知边界与未验证项统一维护在 [project-status.md](project-status.md)，本文不重复维护两份清单。
