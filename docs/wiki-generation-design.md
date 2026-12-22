# MoonWiki 现行生成设计

实现细节速览；状态/限制见 [project-status.md](project-status.md)，契约见 product-spec/system-architecture 受控基线（原文保留）；精确常量/行为以源码与测试为准。注：受控基线文档中引用的旧章节号（如 §5.7、§5.10–§5.13）对应本文“缓存/生成器模式”等主题段落；本文已精简，完整历史细节查 Git。

## 流水线与页面模型

```text
source（remote URL/本地 Git/非 Git 目录）→ Snapshot（过滤/路径安全；本地快照无 commit 不伪造）
 → PackageGraph → PagePlan（范围/页数/薄厚/拆页/other-modules；--planning llm 有界选择后确定性展开）
 → 页面证据上下文（作用域 BM25+结构排序+多样性+系统图锚点入池）
 → 模型生成（PageJson/缓存/系统合成页不调模型/有界恢复）
 → 模板渲染（C1+C2+系统 frontmatter/链接）→ 五类校验 → 渲染引用审计 → 源码占比
 → 发布事务（页面/IR/导航/report/coverage/scope/index+bm25；state 最后提交）
```

`generate`/`update`/`update_incremental` 共用 `process_page_output`；`validate/search/index rebuild` 复用 Snapshot/证据/索引；`--scope changed` 走同一 state 增量引擎。

- **DocKind（13）**：Overview/Architecture/Layer/Module/Flow/Api/Config/Ops/Testing/Glossary/Faq/Coverage/Index（`core/document/page_contract.mbt`）。根包 `page_id=overview`，其余 `page_id=package_root`；树路径 `section_path` 为页面身份（`architecture/<root>`、`modules/<root>` 等），`PagePlan::page_identity()` 统一。
- **厚包拆页**：Module/manifest-backed/非根/非 thin/product 且 eligible≥12、一级子目录组≥2 每组≥3 文件且≥4096B（取前 4）→ 子页 `modules/<pkg>/<seg>`（冲突 `-2/-3…`，`split_segment` 还原）；父/子作用域分离，子页计入页数/收缩最先丢，不计可见性；改子目录只重生成子页，改共享文件重生成父+子；thin 阈值 `planner.thin_max_files/bytes`（默认 1/4096）。
- **其他模块索引**：有被排除 product 包时生成系统合成页 `index/other-modules`（Index、role=Doc、优先级 0 免疫、计入页数；仍超限则省略告警）；无模型调用，从 listed 包清单/README 首块构建证据池（敏感扫描）并经同一 `process_page_output` 发布；`package_visibility.listed` 使可见性 100%，report 增 `scope_contracted/deep_packages/thin_packages/listed_packages`。
- **角色/信号页**：根清单 Overview；种子/工作区成员 Architecture；聚合包（≥2 直接子包根）Layer；有入口 Flow；api/apis/sdk/interface(s) 路径 Api；其余 Module；信号页 Config/Ops/Testing/Glossary/Faq/Coverage/Index 有信号时生成（低优先级，先丢子页再丢信号页）；根清单仓库无独立 Architecture；旧扁平布局只告警 `legacy_layout_detected`。
- **模板/系统图/摘要**：C1 固定 H1/TOC/必需章节顺序/`补充说明` 附录/字数只算必需章节并剔除占位（占位>25% 或 placeholder 必填章节硬阻断）；C2 系统图注入锚定章节首内容块并绑定真实 chunk 证据（Architecture→架构概览、Module/Layer→定位与职责、Flow→流程概述、Api→接口概览；Architecture 缺图 `contract_missing_system_diagram`），模型图仅补充；跨页摘要只用系统结构化单行+固定围栏（最多 8 条 cited 坐标），不含模型正文。
- **页数/编辑规划**：deterministic auto 10/18/25，硬上限 30，<6 页警告；`--planning llm`（opt-in）以 30 硬上限约束候选闭集（`unit_id=pkg:<root>`，include/merge_into/omit），最多 1 次有界调用计入预算（输出≤2048/响应≤64KiB/决策≤128），失败/截断/无效/预算不足回退 deterministic（仅取消中止）；接受计划存 `.moonwiki/plan.json`（结构键+模型+prompt 版本）复用，结构变化/`--replan` 重规划；展开仍走薄/角色/深度/信号/拆页/收缩/索引，未选/合并包由 other-modules 保持可见性 100%；模型不得给路径/HTML/标题/优先级；默认 deterministic 字节不变。
- **生成器模式（ADR-033 Phase 0–5 离线实现，默认仍 llm）**：`--generator llm|hybrid|deterministic`（`--generator llm` 回滚）。deterministic 零模型零预算零网络并放宽模型/provider 预检；hybrid 用 `core/facts` PageFacts+确定性块底座+受限叙事槽位（仅既有 claim/paragraph/callout/list 字段与白名单 evidence_id；禁路径/行号/HTML/链接/页面 ID/占位/自造 id），每页一次多槽位调用，逐槽位严格解析/回退，最多 1 次削减槽位重试（独立 reserve/settle，`model.attempt slot=multi|multi-reduced`）；模型失败/超时/预算耗尽发布过失硬门禁的确定性底座并记 `slot_fallback`/warning；连续 ≥4 页且回退率 ≥5000bps 自动降级 deterministic。三模式共用 PageIr/模板/渲染/引用审计/契约/发布；非 llm report additive `generation`/`pages[].slot_fallback`（不入 report_hash），state 仅非 llm 写 `generator`/`slot_schema_version`；llm 字节/hash 不变。真实收益/默认切换 unverified（ADR-035 关键门槛失败/未验证）。

## 证据、校验、缓存与观测

- **证据/切块**：页作用域选择+Q1 作用域 BM25；G-BULK 本地 Git `cat-file --batch` 预取（256 oid/4MiB raw/64MiB 缓存/2MiB 单文件/30s 超时，超限/损坏回退逐文件并禁用该快照后续批量）；G-HANDOFF 共用 canonical snapshot/语言归一/ChunkPolicy 与 prepare 缓存；文档按 ATX 标题 `#`–`######` 切块（围栏内 # 不误判、单章超限回退行/字节、行覆盖连续）；未知语言归一 `text`；空文本/读失败/分块失败显式计数；符号/引用图支持 MoonBit/JS/TS 声明/import/require 子集，未解析/不支持语言只产固定类别 warning，不编造边，当前只进 report `symbols`。
- **PageJson/恢复**：10 block 字段表单一真源（`paragraph` 只 `type,text`）；`parse_json_recovering` 仅把精确有效 `paragraph.evidence_ids` 规范化为 `claim(fact)` 并记 `schema-normalized` warning（仍过严格重解析/白名单/审计；其他拒绝）；Mermaid 安全 AST+确定性序列化，单图非法可降级文字 callout 一次，其余扣留；诊断内容无关（固定类别+白名单字段名）。
- **审计/引用策略**：`validate_rendered_citations` 4 blocking code（citation_missing/line_missing/mismatch/id_leaked，正文裸 id/裸 `#L`/`path:Lx-Ly` 即泄漏，明文扫描）；标签/anchor 由证据坐标独立推导，href 由 resolver 推导；state `citation_policy`（mode/output_dir_depth/remote_base 去凭据/resolved_commit/min_source_citation_ratio_bps）驱动 validate，旧 state 形状推断回退+warning，混合/不可重建 fail closed；remote 需显式可信 `--source-base`+已解析 commit，不读 origin，非 Git/缺 base 在模型调用前 exit 2；validate 与 --strict 均跑审计（strict 另加严格 frontmatter/契约/源码占比）；页首/节末来源为聚合副本不单独强制。
- **门禁**：五类校验 links/references/mermaid/frontmatter/contract；硬项（引用/证据、链接、Mermaid、frontmatter、结构/占位空壳含 `contract_placeholder_ratio`）逐页阻断扣留；软项（字数/逐章/来源数/图表数/源码占比）默认 warning 并发布（追加 `incomplete-content accepted (advisory)`），`--strict-quality`/validate --strict 才阻断；小作用域字数按可用源数缩放；源码占比默认 60%（聚合包身份页；信号页/纯文档域/引用<10 豁免；仓库只能提高 ≥0.60）；未达默认 `quality warning: citation_source_ratio_low` 并发布，strict exit 6；report `citation_quality.gate` 记录。
- **预算/恢复**：输出预算=契约字数×语言 token 比例+2400，preferred +25% 夹 [1024,16384]；未知能力 `max_output_tokens=0` 请求 min(preferred,8192)（非 2048 硬上限），已知上限取 min 可进 compact；`--max-output-tokens`（256..16384）可信覆盖不被自动抬高；每页最多 3 回合（截断先升级/compact，非法/引用/硬校验失败一次定向修正）独立 reserve/settle，仍失败才扣留并保留原 validation_items/原因；非截断解析失败 `malformed-json diagnostic <code>` 定向修正。compact 下限（ADR-027）=`min(完整下限, max((request_tokens-2400) 可容纳字数, 完整下限×50%))`，仅 compact 且低于完整下限启用（zh Architecture 8192→5792；en Architecture 8192 保持 8000；zh Module 8192 保持 4000），提示词/生成/strict 共用，state 记 `compact_min_chars` 并夹紧。
- **缓存**：模型响应缓存用户 OS `moonwiki/model-cache`（完整身份键含 provider/规范化 endpoint/Azure 参数/model/revision/schema/language/temperature/max_output_tokens/完整 messages/协议与脱敏版本，排除 request_id；owner-only、拒 symlink/reparse、严格 JSON+checksum、put-if-absent、损坏/不兼容 warning miss、命中在 reserve 前零 usage）；确定性编译缓存 `moonwiki/deterministic-cache`（PageFacts 全字段+语言+槽位/结构/协议/键版本内容键；严格4字段 JSON≤16MiB；命中后仍重解析并走完整门禁；损坏重编译）；`--no-cache` 同时关闭；dry-run 不挂载；embedding/槽位级缓存未实现。
- **观测/产物**：状态行 stderr（启动/阶段/进度/重试/失败/索引导出，带 elapsed/remaining，`--no-progress` 关）；`--json` stdout NDJSON（ts/seq，含 `model.attempt.start/attempt`）；完成摘要与告警单点一次（warn 与 info/retry 分级，`--verbose` 展开）；敏感扫描仅聚合计数。`report.json` 确定性（pages/validation/warnings/citation_quality/usage/sensitive_scan/coverage/symbols；仅 llm 输出 editorial_planning；非 llm 输出 generation/pages[].slot_fallback；`pages.manual_edit_preserved` 非空输出），generated_at 占位/phases 0/hash 不含计时/run_id/费用；ledger schema v1/v2/v3 兼容，`record_model_run.mbtx` 只追加不记凭据。索引写 `chunks.jsonl`+`manifest.json`+`bm25/{manifest,docs,postings}.jsonl`；search 优先预构建/损坏回退内存重建；`--json` 保留 `hits` 并 additive `hit_details`/`index_source`/`warnings`；CJK 单字+bigram；`--embed` exit 2。

