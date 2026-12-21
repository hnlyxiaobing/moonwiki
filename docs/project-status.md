# MoonWiki 项目状态（截至 2026-12-21；代码/证据快照 2026-12-21，文档与版本发布同步 2026-12-21）

本文是“现在做到哪、验证过什么、还差什么”的唯一清单，取代此前的 M2/M3/M4 交付记录与质量优化报告状态表。规范目标见 [product-spec.md](product-spec.md) v1.4，架构约束见 [system-architecture.md](system-architecture.md) v2.4，现行实现设计见 [wiki-generation-design.md](wiki-generation-design.md)，裁决见 [decisions.md](decisions.md) ADR-001～ADR-024。

## 1. 快照

- 版本：`moon.mod` / `CLI_VERSION` = **0.1.8**（ADR-022 生成体验收敛 + ADR-023 opt-in 编辑规划 + ADR-024 契约对齐/受限规范化/语言一致性），已于 2026-12-21 发布到 mooncakes（registry checksum `32a0782777706d3f609956cc274c1cd2e09590744928e688037aefa8517f025e`；`moon install ...@0.1.8` 安装成功，`moon run src/mw -- version` 输出 `moonwiki 0.1.8`）；上一版本 `0.1.7` 于 2026-12-21 发布（checksum `7d7b2d39f5a8a6c8016b48b81a2c02448881110cfea9988ce54eed65897bb17d`），`0.1.6` 于 2026-12-16 发布（checksum `1bc215d0a20fe50d0ab8bd9e33c51c0b3392851d6e346dd4177d4b90c45bff92`）；v0.1.8 annotated tag 已推送，GitHub Release v0.1.8 已发布（2026-12-21，release.yml run 50751211330 全部成功；三平台归档 + SHA256SUMS，SHA256SUMS 与各 asset digest 一致）；main CI run 50751184722 success。
- 门禁（隔离 TEMP）：`moon run scripts/gate.mbtx` **PASS**（version sync 0.1.8 → `fmt --check` → `check --deny-warn` → `test` → 依赖审计 24 packages / 0 violations → 审计自测 → L4 离线基准阈值；覆盖率棘轮未传 `--coverage-max` 为 SKIP）。`moon test` **2029 passed / 0 failed**（ADR-024 新增/迁移测试后；ADR-022/023 时为 2020）。
- 离线 dry-run（本仓库，`--dry-run --no-progress --json`，ADR-022 后实测）：
  - 默认 auto（18 页上限）：exit 0（auto 上限收缩不再因未传 `--allow-partial` 返回 4，见 ADR-022）；`eligible_files=697`、`plan_total=26`、`plan_included=18`、`scope_contracted=true`、`listed_packages` 8 个（`src/platform/*`）、warning `scope contracted: 8 package(s) are listed in the other modules index; include one with mw generate . --package '...'`；`package_visibility` 因“其他模块索引”达到 100%。
  - `--max-pages 30`：exit 0、`eligible_files=697`、`plan_total=25`、`plan_included=25`、`scope_contracted=false`、`warnings=[]`。
- P1 收敛（2026-12-18）已落地 ADR-013～ADR-020：共 16 个提交（1 个 ADR 文档 + 13 个实现里程碑 + 1 个文档同步 + 1 个评审修正）；P1-6 中 G-MODEL 按 ADR-019 记 **BLOCKED**（见 §5）。
- ADR-022 生成体验收敛（2026-12-21，已随 0.1.8 发布）：契约驱动输出预算（取代证据量放大公式）+ `model.max_output_tokens` 可信能力声明 + 未知能力不再按 2048 硬上限 + generate/update/增量共用每页最多 3 回合的升级/compact/修正恢复 + 信任硬门禁与完整性软质量分级（`--strict-quality` opt-in）+ 聚合源码占比默认警告 + auto 收缩/`--dry-run` 不伪装失败；详见 §2/§4 与 ADR-022。
- ADR-023 受限 LLM 编辑规划（2026-12-21，已随 0.1.8 发布，opt-in `--planning llm`）：默认 deterministic 的 10/18/25 auto 档位与非 LLM 报告字节/hash 不变；llm 模式一次有界规划调用只让模型对系统候选知识单元 `unit_id` 做 include/merge_into/omit 选择（围栏元数据、无源码/README 正文、候选≤60、输出≤2048、严格 JSON/大小/决策数有界），系统校验/规范化/确定性展开并保持薄/角色/深度/信号/拆页/收缩/other-modules index 与可见性 100%；规划调用先 reserve/settle、计入 usage/预算，失败/截断/无效/预算不足回退确定性并告警（仅取消中止）；接受/复用计划写 `.moonwiki/plan.json` 按结构键+模型+prompt 版本复用（无变化更新 0 模型调用），`--replan` 或结构变化才重规划；`--dry-run` 不调用模型；`report.json` 仅 llm 输出 additive `editorial_planning`（不入 report_hash）；详见 §2/§4 与 ADR-023。
- ADR-024 契约对齐/受限规范化/语言一致性（2026-12-21，已随 0.1.8 发布）：`core:document` canonical block field table 同时驱动严格解析器与提示词字段指南（whitebox 测试锁住与 `PAGE_IR_SCHEMA`/解析器一致）；`PAGE_JSON_SYSTEM_PROMPT` 矛盾规则修正且页面请求附带逐块字段表；`parse_json_recovering` 仅把精确非空合法 `paragraph.evidence_ids` 规范化为 `claim(fact)` 并记 `schema-normalized` warning（其他未知字段/非法形状仍拒绝，严格入口不变）；`--lang` 进入 `page_json_style_constraint` 与 `required_sections_for_language`/锚定章节/示例；`malformed-json` 输出内容无关字段级诊断（`DocumentError::diagnostic_code`）并驱动定向修复；预算系数/阈值保持 ADR-022 不变（P3A）；详见 §2/§4 与 ADR-024。
- 真实模型有限验证（2026-12-21，用户授权，`deepseek-chat` / `openai-compatible`，未输出/未记录凭据）：已对编辑规划与单页生成做隔离夹具验证（详见 §4）；真实模型编辑规划 3/3 accepted、0 rejected，复用一个真实 plan 的 8192 输出预算跑出 2 pages accepted/0 failed + 非 strict validate exit 0 + 引用审计 56/56 有效；默认 5000 与 3072 预算观察到 malformed-json/截断扣留；严格 `--strict` 因 `contract_too_short`（5674 < 8000 chars）exit 6；ADR-024 修复后同夹具 fresh 复跑（§4）：en/zh 各 3 accepted/0 failed、0 malformed-json、英文正文生效、en strict validate exit 0，zh strict 仍因 compact 估算下 `contract_too_short` exit 6；完整 L4 真实 3 仓库基准、成本分布与大规模质量统计仍 `unverified`。
- P2 离线首包（2026-12-21）：模型响应缓存 + `--no-cache` 已实现并通过离线门禁（见 §2/§4）；已按用户授权做有限真实模型验证（见 §4）；L4 真实 3 仓库基准仍未执行（GitHub Release v0.1.8 与三平台归档已发布，见 §4）。
- 文档基线（2026-12-21，ADR-021/022/023/024）：[product-spec.md](product-spec.md) v1.4 与 [system-architecture.md](system-architecture.md) v2.4 已受控更新；规范条款变更须 ADR + 版本递增并同变更更新条款，实现状态/证据/限制/`unverified` 只维护在本文。
- 发布（2026-12-21）：最新已发布版本 0.1.8；`moon publish` 返回 `Server status: 200 OK`；registry index `hnlyxiaobing/moonwiki@0.1.8` checksum `32a0782777706d3f609956cc274c1cd2e09590744928e688037aefa8517f025e`；`moon install hnlyxiaobing/moonwiki/src/mw@0.1.8` 安装成功；`moon run src/mw -- version` 输出 `moonwiki 0.1.8`；0.1.7（checksum `7d7b2d39f5a8a6c8016b48b81a2c02448881110cfea9988ce54eed65897bb17d`）为上一版本；0.1.8 已发布到 mooncakes；v0.1.8 annotated tag 已推送到 origin，GitHub Release v0.1.8 已发布（https://github.com/hnlyxiaobing/moonwiki/releases/tag/v0.1.8；资产：mw-0.1.8-windows-x86_64.zip、mw-0.1.8-macos-arm64.tar.gz、mw-0.1.8-linux-x86_64.tar.gz、SHA256SUMS；release.yml run 50751211330 全部成功）。
- 工作树在发布与文档同步后保持干净；外部 repowiki 自动提交 `cfe38ba`（其 `repowiki-metadata.json` 2,471,207 字节超出 inventory 2MiB 单文件上限、导致自测门禁失败）已通过 `git revert` 提交 `4f8efbb` 撤销（不改写历史），发布标签 `v0.1.8` 指向 `4f8efbb`；CI main 与 Release workflow 均通过。

## 2. 已实现能力

- **生成协议**：唯一发布协议 `OutputFormat::PageJson`，协议 token `page-json@1+citation-render@1+structure@2`（ADR-013/014，进入 state `prompt_version`、policy hash 与逐页 fingerprint）；`--output-format markdown` 退役（CLI 入口 exit 2，模型 0 调用/无产物；仅保留枚举/旧 state 识别）。旧 token（`page-json@1+citation-render@1`/`page-json@1`/`markdown-fallback@1`）走旧协议门：无人工修改自动全量重生成并告警；有人工修改未 `--force` exit 2；`--force` 重生成。
- **页面模型**：13 种 `DocKind`；根 Overview、架构种子 Architecture、Layer/Flow/Api/Module 特化、7 类文档信号页（ADR-012 §E）。**厚包拆页（ADR-013）**：按确定性阈值（eligible ≥12、一级子目录组 ≥2 且各组 ≥3 文件/≥4096 字节，取前 4）生成 `modules/<pkg>/<seg>` 子页，父/子作用域分离、子页计入页数预算/收缩且最先被丢弃、不计入包可见性；改一个子目录仅重生成对应子页，改共享文件重生成父页及子页，无变化 0 次模型调用。**thin 阈值配置化**：`planner.thin_max_files`（0..8，默认 1）/`planner.thin_max_bytes`（4096..65536，默认 4096）与 CLI `--thin-max-files/--thin-max-bytes`。**其他模块索引（ADR-015）**：存在被排除 product 包时生成唯一系统合成页 `index/other-modules`（无模型调用、带真实证据与纳入命令），`package_visibility` 增加 `listed`，`report.json` 增加 `scope_contracted/deep_packages/thin_packages/listed_packages`，`coverage.md/json` 输出范围说明与纳入命令。
- **页面结构、系统图与摘要**：模板 C1（H1/TOC/必需章节固定顺序/`补充说明` 附录/字数剔除占位）不变；**C2 系统图（ADR-014）**：`SystemDiagram` 在模板阶段注入锚定章节首内容块（Architecture→架构概览、Module/Layer→定位与职责、Flow→流程概述、Api→接口概览），依赖边/文件图绑定真实 manifest/源文件 chunk 证据并强制入页证据池，模型图保留为补充图；Architecture 新增 blocking `contract_missing_system_diagram`。**两阶段合成（ADR-018）**：摘要改为系统可验证结构化单行（页面身份/DocKind/包根/计数/引用坐标），不含模型自由正文；固定不可伪造围栏 + 净化 + 合成页 system message 不可信声明；覆盖 generate/update/增量。
- **证据与切块**：按页作用域（含拆分父/子/合成页）选择证据；Q1 `search_allowed` 仅对作用域候选打分（与全量 BM25 分数/排序一致）；**文档按 ATX 标题/章节边界切块**（围栏内 `#` 不误判、超长章节确定性回退、行覆盖连续）；未知语言统一 `text`（**C0** `EmptyLanguage` 修复），空文本/读失败/分块失败显式 `empty-text/read-failed/chunk-failed` 计数进入报告与 index manifest；**符号表与引用图**（MoonBit/JS/TS 声明与 import/require 子集，不编造边/固定类别 warning）接入 generate/update/增量报告 `symbols`。
- **契约对齐、语言与受限恢复（ADR-024）**：10 种 block 的 closed key set 由 `core/document/block_contract.mbt` 唯一表驱动严格解析器与提示词 `page_ir_block_field_guide()`；`paragraph`/`heading`/`toc` 不接受 `evidence_ids`；`parse_json_recovering` 仅把精确非空合法 `paragraph.evidence_ids` 规范化为 `claim(kind=fact)` 并写 `schema-normalized: paragraph evidence_ids -> claim (N)` warning（保留 text/ids，仍过严格重解析/白名单/渲染审计），空/非法 ids 或其他额外字段仍拒绝；`--lang` 进入 `page_json_style_constraint` 与 `DocKind::required_sections_for_language`（zh 中文 canonical；非 zh 英文 canonical 别名；其他标签安全化）；`DocumentError::diagnostic_code()` 只输出固定类别+白名单 schema 字段名，`output_withhold_check` 另写 `malformed-json diagnostic <code>` warning 并用于定向修复指令；预算估算系数/阈值/compact 语义保持 ADR-022 不变（P3A）。
- **引用、状态与校验**：ADR-010 渲染契约与 `validate_rendered_citations` 审计（4 个 `citation_*` code）不变；**引用策略持久化（ADR-016）**：state `citation_policy`（mode/output_dir_depth/remote_base 去凭据/resolved_commit/min_source_citation_ratio_bps）驱动 `mw validate` resolver，旧 state 形状推断回退 + warning；**remote 链接端到端**：CLI `--source-links remote` 需显式 `--source-base <http(s) URL>` 与已解析 commit（非 Git 本地快照在模型调用前 exit 2），生成 `<base>/<commit>/<path>#Lstart-Lend`，`mw validate` 离线独立复跑；**人工修改闭环**：update 保留并标 `needs_review`/`pending_regeneration`，validate exit 6 附带 `hint: run mw update --force ...`，`update --force` 恢复；**旧扁平布局**检测 warning + report/coverage `legacy_layout_detected`（不自动删除/迁移）；**源码引用占比质量阈值（ADR-017/022）**：默认 60%（CLI `--min-source-citation-ratio`、仓库 `quality.min_source_citation_ratio` 只能提高、state 持久化），包身份页聚合、文档信号页/纯文档作用域/样本<10 豁免，`report.citation_quality.gate` 记录；默认未达阈值记 `quality warning` 并发布可信页，`--strict-quality` 才 exit 6 不发布，`validate --strict` 同口径 exit 6（`citation_source_ratio_low`）；页首/节末来源不单独强制（逐 block 可见来源+全局覆盖为准，篡改回归覆盖）。
- **范围与本地来源（ADR-015）**：`--scope changed` 在 generate/update 路由到同一 state 驱动增量引擎，缺可信旧 state/无法可靠映射时 exit 2（不静默退化），无变化 0 调用；**非 Git 本地目录**降级本地内容快照（`snapshot_id="local-"+manifest_fingerprint`、commit None、`SourceKind::LocalDirectory`、语言未知→`text`、frontmatter `commit: "local-directory-no-commit"`、state/report/index manifest 记录 `commit_reason`），覆盖 generate/update/validate/search/index rebuild。
- **检索索引与搜索（ADR-020）**：`.moonwiki/index/bm25/{manifest.json,docs.jsonl,postings.jsonl}` 私有确定性倒排索引随发布事务原子写入（manifest 含版本/token policy/完整性摘要/complete）；`mw search` 优先加载预构建索引（不读源码），缺失/损坏/不兼容 warning 回退内存重建；`--json` 保留摘要（`hits` 数值等）并 additive 输出 `hit_details`（id/path/行号/score/heading_path/snippet/text/content_hash）、`index_source`、`warnings`；CJK 默认单字+bigram 分词且可恢复索引 policy。
- **性能与预算（ADR-019）**：**G-BULK** `cat-file --batch` 预取 + 64 MiB 有界 blob 缓存 + 逐文件回退（400 混合文件 `index rebuild` 79–81s → 0.9–1.1s，git 调用 403→5 次）；**G-HANDOFF** 共用 `build_canonical_snapshot`/语言归一/ChunkPolicy 与 `prepare` PreparedSnapshot 缓存（重复 `ls-tree` 消除、输出共用 blob 缓存）；**Q1** 作用域打分；**预算账目** `UsageAccounting`（committed/estimated/unknown、`unknown_attempts/unknown_reserved_*`，失败/取消无 usage 经 `release_unknown` 记录，不静默当 0，per-run ledger 无全局单例）；**G-MODEL 并发 BLOCKED**（见 §5）。
- **模型响应缓存（architecture §7.3，P2 离线已落地）**：真实 `generate`/`update`/`update --scope changed` 默认开启，`--no-cache` 完全关闭，dry-run 不挂载；位于用户 OS 缓存目录 `moonwiki/model-cache`（不写入仓库 `.moonwiki/cache/`）；POSIX 0700/0600 owner-only、Windows 继承当前用户 ACL（`%LOCALAPPDATA%`）；拒绝缓存根自身/根下组件/条目的 symlink/reparse 路径；完整身份键包含 provider、规范化 endpoint、Azure `api_version/deployment`、model、revision、schema、language、temperature、`max_output_tokens`、完整 messages、协议 token 与脱敏策略版本（排除 transport `request_id`）；记录保存完整 key 与 FNV-1a 64 checksum，严格 JSON 解析/版本/身份/校验和验证；写入为同目录临时文件 + 不覆盖 rename（`put-if-absent`），冲突不覆盖并记录；损坏/版本不兼容/校验失败/不可用/冲突均按固定 warning miss 回退；缓存命中在 `BudgetLedger.reserve` 前返回且 usage 归零，不调用 provider、不重复计费；不改变安全策略、计划、索引算法或覆盖口径；embedding 缓存仍未实现（v0.2）。
- **编辑规划（ADR-023，opt-in `--planning llm`）**：`core:plan/editorial.mbt` 纯函数构造候选知识单元（非根 product 清单包，排除 thin/depth/role/scope 门禁，附文件数/字节/主语言/fan_in/entry，稳定 `pkg:<root>` id，按 kind rank→字节降序→路径排序、上下文窗口裁剪≤60）、`editorial_structure_key`（仅 scope/max_deep/thin/候选 id+kind+entry，不含大小/内容哈希/价格/预算）、严格响应/文件解析（未知/重复/非法 action 计数拒绝、非法/自合并转 include、合并链/环确定性重整、空决策/坏 JSON/错 schema/超长拒绝）、fenced prompt 与 `plan_with_editorial`（仍走既有门禁/信号/拆页/收缩/索引）。`app:usecases/planning.mbt` 共用规划：max 1 次有界规划调用（先 reserve/settle、计入 usage/预算与 `usage_accounting.unknown_*`，输出 token ≤2048/最小 256、响应≤64KiB/决策≤128）、失败/截断/无效/上下文不足/预算不足/provider 错误固定告警并回退确定性（取消除外）；`planning=llm` auto 页数上限 30 硬上限（显式 `--max-pages` 仍硬约束）；`--dry-run`/无模型调用不调用（现有匹配计划可只读复用）；接受计划持久化 `.moonwiki/plan.json`，生成/更新/增量复用（结构键+模型+prompt 版本+候选 id 匹配时 0 规划调用/无变化更新 0 模型调用），`--replan` 忽略旧文件，损坏文件告警忽略。`report.json` 仅 llm 输出 additive `editorial_planning`（outcome accepted/fallback/reused/skipped、哈希、计数、fallback_reason、suggested_page_count、planner tokens；不入 report_hash，`None` 时省略保持 deterministic 报告字节/hash）；progress `plan.decision` 事件；`merge_into` 仅抑制独立页不跨包注入内容。
- **生成体验（ADR-022）**：`page_contract_output_tokens`（DocKind::min_chars×语言 token 比例+1200 结构开销）与 25% 余量驱动输出预算，证据大小不再放大预算；未知 provider 能力（`ModelCapabilities.max_output_tokens=0`）请求 `min(preferred,8192)`，不当作 2048 硬上限；可信用户配置 `model.max_output_tokens`（256..16384）可声明真实上限（仍只允许用户级 `model.*` 五键，仓库配置禁止）；`--max-output-tokens`（256..16384）为可信覆盖且不被自动抬高。generate/update/增量共用“每页最多 3 个自适应回合”：截断在已声明上限更高且无显式覆盖时升级一次，否则/升级后 compact 重试一次（保留必需章节与可信引用、压缩正文）；`malformed-json`/`invalid-references`/硬校验失败做一次只含固定原因码/诊断后缀的定向修正；每回合独立 reserve/settle 并计入 usage 总量，恢复错误保留原始扣留原因。信任硬门禁（解析/证据与引用审计/链接/Mermaid/frontmatter/结构/占位空壳）仍逐页扣留；完整性软质量（`contract_too_short`/`contract_section_too_short`/`contract_insufficient_sources`/`contract_missing_diagram`/旧 `contract_placeholder_sections`）默认记 Warning 并追加聚合 `incomplete-content accepted (advisory)` warning；存在任一 placeholder 必填章节的壳页仍按旧阻断；`--strict-quality`（generate/update）恢复全部契约阻断。聚合源码引用占比默认未达阈值只记 `quality warning: citation_source_ratio_low at aggregate: ...` 并发布已接受页，`--strict-quality` 才 exit 6；`validate --strict` 不变。auto 页数上限收缩发布已规划子集+告警 exit 0（显式上限仍需 `--allow-partial`），`--dry-run` 只读预览始终 exit 0（参数/配置错误除外）。
- **配置与安全**：`.moonwiki.toml` 白名单新增 `filters.exclude_tests/fixtures/archives`、`quality.min_source_citation_ratio`、`planner.thin_max_files/thin_max_bytes`；禁止键/信任域不变；凭据不进 URL/argv/日志/缓存/state/report；敏感扫描后置且聚合。
- **发布**：三平台 native 单二进制 + `SHA256SUMS` + 干净环境 verify；mooncakes 安装导出 `mw`（本轮未执行发布/打 tag）。

## 3. 质量优化批次状态（2026-12-14～18）

| 批次 | 状态 | 要点 |
|---|---|---|
| L0–L3 既有批次 | **已完成** | 证据作用域/预算/报告诚实性、moon.pkg 包识别、DocKind/树模板/两阶段合成、12 类角色、PageJson+审计、契约门禁、覆盖/可见性/指标 |
| L1-8 / L2-5 / L2-8 | **已完成（P1）** | 厚包确定性拆页 + thin 阈值配置化（ADR-013）；C2 系统图主图与真实证据锚定（ADR-014）；文档标题边界切块 + 符号表/引用图（ADR-014） |
| L3 质量门禁增强 | **已完成（P1）** | 源码引用占比 60% 门禁、审计边界裁定与篡改测试、审计大页面/大池基准（ADR-017） |
| L4-1～L4-4 | **离线部分完成** | 固定 3 仓库清单 + 离线 deterministic runner + 阈值入 gate；真实 3 仓库/repowiki 对比仍 `unverified` |
| P1-1～P1-7 收敛 | **已落地（G-MODEL BLOCKED）** | 见 §2 与 ADR-013～020；真实模型通过率/3 仓库基准/真实 remote provider 等仍 `unverified` |

## 4. 已验证证据（离线）

**P1 收敛验证（2026-12-18，隔离 TEMP `%LOCALAPPDATA%\Temp\mw-gate`）**

- 门禁：`moon run scripts/gate.mbtx --json` → `{"gate":"PASS"}`（version sync 0.1.6 / fmt --check / check --deny-warn / test / dependency audit / dependency audit self-test / L4 benchmark thresholds）；`moon test` **1980 passed / 0 failed**；`moon run scripts/audit_deps.mbtx` **24 packages / 0 violations**；`moon run src/eval --mode bench` `ok:true, deterministic:true`（阈值未下调）。
- P1-7：core/retrieval 137→测试含 CJK/roundtrip/损坏拒绝；`export_index` 写入三份 bm25 文件、manifest `bm25_index`；`search` prebuilt 与 memory 结果在 id/score 一致、损坏回退 warning、`--json` 新增字段；`--index`/CJK 测试；`moon bench -p benchmarks --release` Q1 基准 5000 chunks allowed 20 ≈14.51µs vs 全量 558.70µs（≈38.5×，结果逐项一致）。
- P1-1.2：标题切块/超长回退/围栏 `#` 测试；MoonBit/TS 符号/引用边/未解析/不支持语言/确定性测试；报告 `symbols` 字段与端到端/确定性测试；citation_acceptance 夹具按 ADR-014 迁移（README 三章节 chunk，期望 `README.md#L1-L6`，字节 6232→后续 P1-2c 6252，正文校验和 716832083）。
- P1-5：结构化摘要（父/子页面身份键、坐标、计数）与围栏/净化/恶意注入/白名单不扩大/确定性/update 路径测试；合成页 system message 声明测试。
- P1-4：引用占比门禁口径（阈值/豁免/样本下限/无引用不绕过/CLI 0 禁用/仓库配置只能提高）、validate strict exit 6 诊断、门禁单测/夹具；审计边界篡改测试；`benchmarks/audit_bench.mbt` 实测（release）：200 blocks + 1000 evidence 池 152.86ms±1.38ms，2000 evidence 池 246.15ms±2.25ms。
- P1-3：state `citation_policy`/旧 state 推断 warning/remote 生成与离线 validate/凭据净化/非 Git remote 拒绝/人工修改全链路/旧扁平布局警告/旧 token 升级与 `--force` 门；`moon test -p src/api/session` 88→91（后续 C0 后 91）、cli 182→201。
- P1-1.3：C2 系统图锚定章节/补充图保留/证据入池/依赖边真实 manifest chunk/无锚点扣留 `contract_missing_system_diagram` strict exit 6/提示词；`structure@2` 升级与旧组合 token 升级测试；夹具按新结构迁移。
- P1-1.4：P-27 三键白名单/值域/生成与更新生效/端到端排除；P-23 表驱动回归（tests/test 语义如实断言）；P-22 默认 include/exclude 空断言。
- P1-1.1：core/plan 厚包拆分阈值/唯一化/shrink 先丢子页/可见性不虚增；app 作用域/增量（改子目录仅重生成对应子页、共享文件影响父+子、无变化 0 调用）与旧 state 升级；CLI 导航/SUMMARY/目录索引/`validate --strict` 通过；thin CLI/配置边界测试。
- P1-2a：排除包合成 index 页/优先级免疫/重缩/`listed` 求和/无排除不生成/预算不足省略；app 零模型生成/证据引用/update/增量；CLI 默认收缩 exit4/`--allow-partial` exit0+strict validate/`--max-pages 30` 无索引/`--dry-run --json` scope 字段+命令。
- P1-2b：`--scope changed` 缺 state/损坏/空 pages/deps 显式 exit 2（0 调用 0 产物）；已有 state 无变化 0 调用；改一个文件仅重生成 1 页且 generate/update 同口径、strict validate 通过；`--out`/`--single-file` 限制 exit 2；m4 旧退化断言迁移。
- P1-2c：真实非 Git 目录 `generate/update/validate --strict/search/index rebuild` 端到端通过；`snapshot_id` 确定性、commit None/`local-directory-no-commit`（frontmatter/state/report/index manifest）、二进制/NUL 读取截断、`.git` 标记仍走 git 错误、remote 拒绝；夹具迁移（expected 96 行/6252 字节/全文校验和 `539023231`/正文 `716832083`）。
- P1-6：C0 真实 git/本地目录 `.txt` 索引 `partial=false`/language `text`/空文件显式 skip；Q1 `search_allowed` 与全量一致及基准；预算 unknown/committed/estimated/取消/重试与无 pending 泄漏；G-HANDOFF prepare 缓存/命令计数/chunk 集合一致；G-BULK 脚本化批协议/损坏回退/真实 304 文件字节一致与调用计数/缓存上限；400 混合文件 `index rebuild` 实测 1110ms/914ms/875ms（基线 79.2s/80.7s；3000+ 历史约 453s 未复测）。

**P2 模型响应缓存离线验证（2026-12-21，隔离 TEMP `%LOCALAPPDATA%\Temp\mw-gate`）**

- 实现：`src/api/session/model_cache.mbt`（完整身份键/严格记录解码/固定 warning hooks/`Session::with_model_cache` 接线）、`src/platform/local/model_cache.mbt`（用户 OS 缓存根、owner-only 权限、symlink/reparse 拒绝、临时文件+不覆盖 rename 的 `put-if-absent`、损坏/不可用非致命返回）、`src/platform/local/network_config.mbt`（`canonical_endpoint` 规范化 scheme/host/port/base path 且不含 userinfo/query）、`src/app/usecases/{dto,retry}.mbt`（预算前查缓存、命中跳过 provider/reserve/settle 且返回零 usage、成功响应写缓存、warning 回退）、`src/cli/{args,assembly,commands}.mbt`（`--no-cache` 解析/help/dry-run 不挂载/真实 generate/update/update --scope changed 默认启用与路由透传）。
- 离线验证：新增/更新测试覆盖 platform/local 5 项（endpoint 规范化 + 存储 round-trip/put-if-absent/非法 key/symlink 拒绝/同步桥）、api/session 4 项（身份全因子差异与 `request_id` 排除、记录篡改/版本/key/checksum 拒绝、hooks miss/store/hit 零用量/冲突/损坏回退、Session 接线）、app/usecases 2 项（命中 0 次 provider 调用/0 token 重复计费、warning miss/冲突仍调用并告警）、cli 2 项（`--no-cache` 解析/validate 拒绝、generate↔update 路由透传）；`moon run scripts/gate.mbtx` **PASS**（version sync 0.1.7 / fmt --check / check --deny-warn / test / dependency audit 24 packages / 0 violations / audit self-test / L4 threshold；coverage ratchet SKIP）；`moon test` **1993 passed / 0 failed**。未调用真实模型或外部网络；真实模型下的缓存命中率/成本收益/磁盘占用与 Windows 当前用户 ACL 实机审计仍 `unverified`。

**ADR-022 生成体验收敛离线验证（2026-12-21，隔离 TEMP `%LOCALAPPDATA%\Temp\mw-gate`）**

- 实现：`src/core/document/{output_budget,validation}.mbt`（契约驱动输出预算/计划、`is_completeness_advisory`）；`src/api/session/assembly_trusted.mbt`（默认能力 `max_output_tokens=0` 未知、`ProviderSettings::with_max_output_tokens`）；`src/cli/{args,user_config,assembly,exit_codes,commands,persist}.mbt`（`model.max_output_tokens` 可信用户配置、`--strict-quality`、auto/dry-run 结果分类）；`src/app/usecases/{page_generation,dto,generate,update}.mbt`（共享自适应恢复、信任/完整性分级、聚合门禁 advisory、usage 累计、恢复失败保留原扣留原因）；未改 `api:spi@v2` 与 PageJson/IR/模板正常页字节。
- 离线验证：新增/更新测试覆盖契约预算/未知能力/显式覆盖/完整性分类（core/document）、能力声明装配（api/session）、用户配置读写与范围/`--strict-quality` 解析（cli）、首错截断 compact 恢复/持续截断有界扣留/非法输出定向修正/短但可信页 advisory 发布/硬门禁与壳页仍阻断/strict-quality 阻断/聚合门禁默认 advisory 与 strict 阻断/auto 收缩与 dry-run exit 0（app/cli）；迁移旧“每页一次调用/首错即扣留/默认源码占比 exit 6/契约全阻断/auto 收缩 exit 4”断言均按 ADR-022 注释说明；`moon run scripts/gate.mbtx` **PASS**（version sync 0.1.8 / fmt --check / check --deny-warn / test / dependency audit 24 packages / 0 violations / audit self-test / L4 threshold；coverage ratchet SKIP）；`moon test` **2005 passed / 0 failed**。真实 provider 的恢复率/compact 质量/成本收益仍 `unverified`。

**ADR-023 编辑规划离线验证（2026-12-21，隔离 TEMP `%LOCALAPPDATA%\Temp\mw-gate`）**

- 实现：`src/core/plan/editorial.mbt`（候选/结构键/提示/响应校验与规范化/环处理/plan 文件解析与序列化）、`src/core/plan/plan.mbt`（`plan_with_editorial` 在既有门禁/信号/拆页/收缩前应用选择，`plan()` 兼容不变）、`src/core/plan/pages.mbt`（`effective_page_cap_for` deterministic/llm）；`src/core/reporting/report.mbt`（`EditorialPlanningSummary` additive、None 省略、不入 hash）；`src/app/usecases/planning.mbt`（共享规划/预算/降级/复用）与 `{dto,generate,update}.mbt`；`src/api/session/{planning,reexport}.mbt`；`src/cli/{args,commands,persist,artifacts}.mbt`（`--planning`/`--replan`/`.moonwiki/plan.json` 读写/help）。
- 离线验证：新增 core/plan 7 项（候选稳定/结构键不受大小影响/thin 与根排除/页数与模式/提示边界/响应校验与合并环/展开可见性与系统页/plan 文件伪造拒绝）、app/usecases 5 项（接受+报告 summary+规划 token/失败与截断回退/dry-run 0 调用/复用 0 规划调用与结构变化重规划/同输入确定性 report hash 与 deterministic 无 summary）、cli 2 项（`--planning`/`--replan` 解析与非法值 exit 2、generate 写 plan.json+report summary、无变化 update 0 调用复用、`--replan` 1 次规划调用）；未调用真实模型/网络；未改动 deterministic 默认路径既有报告/状态断言；`moon test` **2020 passed / 0 failed**；`moon run scripts/gate.mbtx` **PASS**（version sync 0.1.8 / fmt --check / check --deny-warn / test / dependency audit 24 packages / 0 violations / audit self-test / L4 threshold；coverage ratchet SKIP）。真实模型编辑规划质量/服从性/成本仍 `unverified`。

**真实模型验证（ADR-022/023，2026-12-21，用户授权；`deepseek-chat` / `openai-compatible`；隔离夹具位于 session scratch，未提交）**

- 配置与边界：使用本机已保存的用户级配置（`model.provider=openai-compatible`、`model.model=deepseek-chat`、`model.base_url=https://api.deepseek.com`、`model.token_env=DEEPSEEK_API_KEY`，仅传递环境变量名，不记录/不输出凭据）；离线夹具为 3 包 Git 仓库（25 文件：packages/alpha、beta、gamma，各 6 个 MoonBit 源文件 + README + package.json）。未配置价格表，故报告 `estimated_cost_micros`/`cost_cents` 为 0；下列 token 数为 provider usage 观测值，不是账单金额。
- 规划调用（Monorepo，24 候选）：`--planning llm` 一次调用 accepted；`candidate_count=24/prompt_unit_count=24/selected_count=19/merged_count=4/omitted_count=1/rejected_count=0/suggested_page_count=19`，模型把 4 个 platform/model_* 适配器 merge_into `pkg:src/platform/model_openai`、omit `pkg:src/mw`；planner input 1427 / output 596 tokens（合计 2023）。该次页面阶段因用户设定的 `--max-tokens 60000` 低于 Monorepo 页估算而提前停止（exit 5，未发生页面模型调用）。
- 规划调用（3 包夹具）：连续两次真实规划均 accepted、0 rejected，一次 `suggested_page_count=1`、selected 1（packages/alpha）/merged 0/omitted 2，proposal_hash 均为 `fnv1a32:467c9b85`；planner input 580 / output 88 tokens；同夹具 deterministic dry-run 计划为 3 页（3 个包深页），llm 展开为 1 深页 + 其他模块索引（beta/gamma listed），验证了模型按内容决定页数且默认 deterministic 不变。
- 页面生成（`--max-output-tokens 3072`，真实规划+页面同跑）：planner accepted 后页面 alpha 在 3072 触发 `truncated-output` → compact 重试 → `malformed-json` 修正重试 → 仍 `truncated-output` 扣留；exit 0 partial（1 accepted 合成索引 + 1 failed），总 usage input 9896 / output 9087（18,983 tokens），`usage_accounting.unknown_attempts=0`，证明 3 回合有界恢复/扣留与账目在真实调用上生效。
- 页面生成（复用真实 `.moonwiki/plan.json` + `--max-output-tokens 8192`）：report `editorial_planning.outcome=reused`、planner tokens 0；2 accepted / 0 failed、exit 0、`partial=false`；alpha 页 accept 并带 `incomplete-content accepted (advisory): contract_too_short x1`（ADR-022 软质量默认发布）；usage input 3037 / output 3791（6,828 tokens）；citation audit 56/56 valid（`valid_citation_rate_bps=10000`，0 dangling），源码引用占比 gate passed（`ratio_bps=8076` ≥ 6000），diagrams 4/4 sourced；`mw validate` 非 strict exit 0（2 pages，`is_ok=true`），`mw validate --strict` exit 6（architecture min 8000 vs 5674 chars，strict 恢复阻断符合 ADR-022）；随后无变化 `mw update --planning llm` exit 0、`no_change:true`、regenerated 0、preserved 2、0 tokens（复用 plan 且零模型调用）。
- 默认预算与失败诊断：不传 `--max-output-tokens`（未知能力请求契约派生 preferred≈5000）与 8192 fresh 运行均观察到页面 alpha 连续两次 `malformed-json` 后扣留（usage 约 15.4k–16.5k tokens）；检查启用响应缓存的两条真实响应：`finish_reason=stop` 且外层 JSON 完整，但 paragraph block 带 `evidence_ids`（PageIr 严格 schema 只允许 `type/text`），被 `PageIr::parse_json`/recovering 拒绝 → `malformed-json`；修正重试重复同类输出。另有 `--planning llm --max-output-tokens 8192` fresh 运行同样触发该 malformed-json，说明真实模型对严格 PageIr `additionalProperties:false` 的服从性不稳定（未放宽解析器，硬门禁不变）。
- 结论边界：本次仅单模型、单夹具与有限次调用（3 次规划 + 1 次规划复用+成功页 + 若干失败/恢复尝试），不构成通过率统计；未调用外部网络工具/未跑 3 仓库 L4；真实模型质量、严格契约通过率、恢复率分布、成本与规划选择稳定性仍 `unverified`。

**真实模型验证（ADR-024 复跑，2026-12-21，用户授权；`deepseek-chat` / `openai-compatible`；同一 3 包隔离夹具 25 文件；未记录/未输出凭据；2 次 generate 运行，合计 43,636 tokens ≤ 审批上限 60,000）**

- Run A（`--planning deterministic --lang en --max-output-tokens 8192`，fresh cwd）：exit 0、`pages_accepted=3/pages_failed=0`、`partial=false`；usage input 9898 / output 12088（合计 21,986）；warnings 仅计划页数/缺 Overview 与预算 80% 提示，**0 次 malformed-json、0 次 schema-normalized、0 次自适应重试**；validation 五类 errors/warnings 均为 0；引用审计 227/227 valid（`valid_citation_rate_bps=10000`、`dangling_evidence_ids=0`），源码引用占比 `ratio_bps=8325`（≥6000 passed），diagrams 10/10 sourced；页面正文为英文（模板 canonical 章节标题/固定标签仍中文，见 ADR-024 残留限制）；`mw validate` 非 strict exit 0、`mw validate --strict` **exit 0**。
- Run B（`--planning deterministic --lang zh --max-output-tokens 8192`，fresh cwd）：exit 0、`pages_accepted=3/pages_failed=0`、`partial=false`；usage input 9988 / output 11662（合计 21,650）；一次 provider 超时后 `model.retry`（`class=retryable_timeout`）自动重试成功，**0 次 malformed-json、0 次 schema-normalized、0 次扣留**；引用审计 207/207 valid（10000 bps），源码引用占比 `ratio_bps=8405`，diagrams 10/10；alpha 页 `incomplete-content accepted (advisory): contract_too_short x1`（5839 < 8000，compact 估算仍生效，P3A 保持 ADR-022 口径）；`mw validate` 非 strict exit 0、`--strict` exit 6（`architecture/packages/alpha/alpha.md: page body has 5839 chars, minimum for architecture is 8000`）。
- 结论（有限样本）：修正系统提示与严格 schema 的矛盾并下发字段表后，两轮共 6 页生成均未再出现 `paragraph.evidence_ids` 触发的 `malformed-json`（旧轮次多轮复现的根因被消除）；`--lang en` 正文语言生效且 strict validate 通过；未观察到 `schema-normalized` 说明模型在修正后的提示下遵循字段表，受限规范化路径由 L0/L1 与端到端离线测试覆盖；zh 的 `contract_too_short`/strict 差异仍是 ADR-022 compact 估算（P3A 本次不改）。单模型单夹具 2 轮 6 页不构成通过率/质量统计，完整 3 仓库 L4、成本与多 provider 分布仍 `unverified`。

- 发布流水线（2026-12-21）：`v0.1.8` annotated tag 推送到 origin 后触发 `.github/workflows/release.yml` run 50751211330，build-linux-x86_64 / build-windows-x86_64 / build-macos-arm64 / checksums / publish-github-release 全部 success；GitHub Release `v0.1.8` 已发布三平台归档 + `SHA256SUMS`（`SHA256SUMS` 内容与 GitHub asset digest 一致：macOS `f344f754...`、Windows `b9997175...`、Linux `fa002025...`）；main push CI run 50751184722 success。

**既有离线证据（2026-12-15～17，仍有效）**

- ADR-010 引用验收夹具（现随 ADR-013/014/015/019 更新期望）：app CLI 直跑与 replay 逐字节一致、4 个 `citation_*` 审计负例、markdown 退役 exit 2、旧协议 state 门。
- P0（ADR-012）：截断诊断/输出预算/空壳页拦截/13 种 DocKind/L4 离线基准阈值入 gate。
- 历史真实链路证据（v0.1.0～0.1.6，早于 PageJson 结构@2 与 P1 改动，不能作为当前真实模型质量证明）。

## 5. 已知限制与偏差（对外表述不得越过）

**页面模型、结构与规划**

- 厚包拆分阈值为 ADR-013 固定常量（12/3/4096/2/4），未配置化（仅 thin 阈值可配）；拆分按一级子目录而非符号簇；子页身份 `section_path`（主页面 page_id 仍保持旧包根规则以兼容 state/report）；子页冲突时按确定性 `-2/-3…` 唯一化并用 `split_segment` 还原真实目录；改包根共享文件会重生成父页及所有子页。
- “其他模块索引”列为被排除 product 包（含 scope/depth/预算/shrink 排除）；索引页使用合成 `package_root`、`role=Doc`、优先级免疫并计入页数预算；若免疫页+索引页仍超 `max_pages` 会被省略并告警（此时可见性不达 100%）。默认 auto 18 页下自仓为 17 深页 + 1 索引页（listed 8）；ADR-022 后 auto 上限收缩发布已规划子集并告警、exit 0（显式 `--max-pages`/`project.max_pages` 收缩仍需 `--allow-partial`）。
- 根清单仓库仍不额外产出独立 Architecture 页（ADR-012 §E 保留）；非根 Package 页的 DocKind 仍由确定性信号决定。
- 系统图（C2）按真实可绑定 chunk 构造：Architecture 仅渲染能找到引用锚点的依赖边，无锚点时回退包根文件图，仍无证据则不注入（Architecture 由新契约 code 阻断）；Module/Layer/Flow/Api 使用文件级图（≤12 文件）；补充图仍须 evidence_id；无系统图锚点的自定义/文档 signal 页面不注入。
- 结构化摘要（ADR-018）仅包含系统可验证结构信息（页面身份/DocKind/包根/计数/引用坐标），不包含模型正文；每页最多列 8 条 cited 坐标（其余 `+N more`）。模型摘要质量与可读性不再参与合成（有意为之）。
- 文档切块按任意 ATX 标题（`#`–`######`）边界，不区分标题级别；单章节超限时回退行/字节上限；setext 标题不识别；代码符号边界回切仅默认 policy 生效。
- 符号表/引用图支持 MoonBit 与 JS/TS 基础声明/import/require 子集；不支持语言/未解析导入只产生固定类别 warning，不编造边；当前消费点为报告 `symbols` 统计（未驱动规划/图/证据选择）。
- 其他模块索引页在 FakeGitAccess 下因 `.json/.toml` 语言曾为空导致描述回退占位（C0 修复后真实/本地路径可提取；Fake 夹具以空文本/文本文件模拟）；索引页摘要来自 sanitized 证据文本，可能被截断。

**校验、引用与门禁**

- 源码引用占比质量阈值默认 60%，仅聚合包身份页，文档信号页/纯文档作用域/有效引用<10 豁免；ADR-022 后 generate/update 默认仅 `quality warning` 并发布可信页，`--strict-quality` 或 `validate --strict` 才 exit 6；真实模型页面的占比与误报/漏报率仍 `unverified`；不得通过伪造引用达标。
- 审计不单独强制页首 `**本文引用的文件**`/节末 `**本节来源**` 存在（ADR-017 第一性原理：逐 block 可见来源+全局覆盖为准）；`citation_id_leaked` 仍保守明文扫描（ADR-012 §B，提示词禁止），不做渲染转义；手工删改引用由 validate exit 6 诊断，`update --force` 可恢复。
- `mw validate` 的 remote 审计依赖 state `citation_policy` 中的 base/commit；CLI `--source-links remote` 不自动读取仓库 `origin` remote，需显式 `--source-base`（且必须是可信绝对 http/https、无 userinfo/query）；API 层可显式提供。
- 旧 state 无 `citation_policy` 时保留形状推断回退并 warning；混合形状仍 fail closed。旧扁平布局只告警记录，不提供自动清理/迁移命令；不删除用户文件。
- 真实模型对当前 PageJson + `structure@2` + 系统图契约/源码占比门禁/两段摘要的完整通过率、行号准确率、质量分、成本、延迟与误报漏报仍 `unverified`；2026-12-21 有限真实验证（§4）显示单页在 8192 输出预算下可通过非 strict validate/引用审计但带 `contract_too_short` 软警告、strict 会因字数不足 exit 6，且真实 DeepSeek 多次输出 paragraph 携带 `evidence_ids` 被严格 PageIr 拒绝（malformed-json）；ADR-022 的恢复成功率、compact 质量分布、额外 token 成本与 upstream 400 行为仍需更多真实样本（建议声明 `model.max_output_tokens` 或显式 `--max-output-tokens`，并记录 `truncated-output`/400/恢复/扣留计数）；ADR-024 修正提示契约与语言后同夹具 fresh 复跑 0 malformed-json、en strict validate exit 0（§4），但多模型/多仓/全量 L4 统计仍 `unverified`。
- 页数 auto 档位（10/18/25，按 eligible 文件数）保留为 deterministic 默认兼容档位；ADR-023 提供显式 opt-in `--planning llm` 的受限编辑规划（模型仅在系统候选内选择，默认不启用），尚未在真实模型上验证规划质量/服从性/成本；`merge_into` 只抑制独立深页并由其他模块索引覆盖，不把源包内容/证据注入目标页；候选超过 60/上下文窗口时未展示候选默认 omitted；逐页渐进发布/跨 update 外层预算/低质量页针对性 `--improve` 循环尚未实现。

**本地快照、范围、性能与预算**

- 非 Git 本地目录：跳过 `.git` 目录、符号链接/reparse point，非法/不可编码文件名安全跳过并计数 warning；不支持 revision 选择器（公开 Source 无 setter，仅防御性分支）；`read` SPI 无取消令牌（取消在 prepare/上层循环检查）；超大目录/单文件上限未构造 256 MiB 压力用例；本地目录快照无 commit，故 remote 链接拒绝、state/index 记录 `commit_reason=local-directory-no-commit`。
- `--scope changed` 将 generate/update 路由到 state 驱动增量引擎：要求已有可信 state（空/损坏/无 deps 显式 exit 2）；输出固定 `wiki`，不接受 `--single-file`/非默认 `--out`；正确性基于 manifest/fingerprint/state 内容差异而非 git 祖先关系（任意历史内容 diff 安全；git 祖先检查未做）；合成 Overview/Architecture 在受影响时仍会按其依赖语义重生成。
- G-HANDOFF 已统一 inventory/chunk 策略、复用 prepare 快照与 blob 缓存，但 generate 与 export_index 仍分别构建内存 chunk/JSON；未把索引产物直接喂给 generate；3000+ 文件场景未按任务书原规模复测（400 文件实测 0.9–1.1s，历史 3000+ 约 453s 为基线旧数据）。
- G-BULK 仅本地 Git 路径；批上限 256 oid/4 MiB raw/64 MiB 缓存/2 MiB 单文件阈值/30s 超时；超限/损坏回退逐文件且会禁用该快照后续批量；`moon check --target wasm-gc -p src/platform/git` 仍因既有 `platform/local` native-only API 失败（项目门禁为 native）。
- G-MODEL **BLOCKED**：单进程单 event loop 下同步 provider/HTTP 桥不得在 async 上下文调用（Windows fail-fast `0xc0000409`）；未实现 `--concurrency`/多页并发。未来需多进程隔离 worker + 预算/事件确定性归并并另立 ADR；当前无并发收益数据。
- 预算：per-run ledger 无全局单例；失败/取消无 usage 记录在 `usage_accounting.unknown_*` 与 `cost_status`，但不可知实际账单；跨 update 未做累计账本/外层预算（只保留 per-run）；估算成本依赖价格表，未配价格表时 `cost_status` 标 `committed` 仅表示按 token 结算，不代表真实货币账单；真实 provider 计费与 unknown 占用仍 `unverified`。
- 审计基准为 release 微基准（200 blocks/1000 与 2000 evidence 池，152.86ms / 246.15ms），未覆盖超长单页或并发审计；真实大页面内存未测。Q1 基准 5000 chunks/20 allowed ≈38.5×，未覆盖超大仓库多页整体生成。

**检索索引与搜索**

- `.moonwiki/index/bm25/` 为私有确定性格式（docs/postings JSONL + manifest）；公共 `chunks.jsonl`/`manifest.json` 兼容；搜索预构建索引通过 manifest/版本/摘要校验，但未做大规模召回质量对比基准（CJK 结果质量只有单元/端到端测试，未做人工相关性评估）；`--json` 保留原数值 `hits` 字段并 additive 输出 `hit_details` 详情数组（未破坏旧摘要字段）。
- 分词为 CJK 单字+bigram + ASCII 标识符切分/小写折叠，无词干化/停用词默认表/外部词典；`mw search` 的 JSON 排序为 score 降序、id 升序（稳定）；预构建索引尚未与内存重建做大规模性能前后实测（`unverified`）。
- `moon search` 索引缺失/损坏回退 warning 出现在 stderr/JSON `warnings`，`index_source` 如实标 `memory`；`partial` 语义沿用真实跳过计数。

**文档重基线对账的已知边界（2026-12-21）**

- `report.json` 的 `generated_at` 为确定性占位 `1970-01-01T00:00:00Z`、`phases` 计数为 0（真实耗时只在终端状态行/事件）；`scope.json.scores` 仍为规划优先级代理，非 product-spec §5.6 六因子评分。
- 模型响应缓存与 `--no-cache` 已实现（见 §2/§4）；embedding 缓存仍未实现（v0.2）；git bare 与模型响应缓存均位于用户 OS 缓存目录，`.moonwiki/cache/` 仍无模型缓存文件。模型缓存不参与计划/索引/覆盖口径；单条上限 16 MiB，当前无全局容量上限/自动淘汰（删除缓存目录即可安全回收）；真实模型下的跨运行命中率、磁盘占用/清理与成本收益、Windows 当前用户 ACL 实机审计仍 `unverified`。缓存损坏/冲突只产生 warning 并回退（不因缓存失败中断运行）。
- `mkdocs.yml` 与 `vectors.sqlite` 当前不产出（后者 v0.2/ADR-001）；`manual_edit_preserved` 无独立报告字段（以 warnings/`needs_review`/`pending_regeneration` 表达）。
- `mw doctor` 仅离线检查（git/配置信任域/价格表/凭据环境变量存在性/工作区可写性/平台），不检查模型连通性、鉴权、模型列表或磁盘容量。

**文档、测试与发布**

- 本轮未删除或弱化既有断言；因规格变化（C2 系统图、厚包拆页、文档标题切块、C0 语言归一、源码占比门禁、commit 缺失值、其他模块索引/报告字段、`cjk_bigrams` 默认行为）迁移了若干夹具/精确期望，均按对应 ADR 注释说明；ADR-022 又按新规格迁移了“首错截断即扣留/每页仅一次调用/默认契约全阻断/默认源码占比 exit 6/auto 收缩 exit 4”相关夹具，并保留 `--strict-quality`、`validate --strict`、壳页阻断与持续截断有界回归。
- `docs/decisions.md` 中 ADR-010/012 的历史 token/一包一页/输出预算派生公式描述保留为历史裁决；现行规范以 [product-spec.md](product-spec.md) v1.4、[system-architecture.md](system-architecture.md) v2.4（ADR-021/022/023/024 基线）与 [wiki-generation-design.md](wiki-generation-design.md) 为准。ADR-023/024 未删除或弱化既有断言，仅新增测试、受限规范化与 additive 字段/行为。
- `src/eval` 离线 bench 夹具与阈值未下调；当前版本 0.1.8 已发布到 mooncakes（2026-12-21，checksum `32a0782777706d3f609956cc274c1cd2e09590744928e688037aefa8517f025e`），上一版本 0.1.7；0.1.8 已打 annotated tag v0.1.8 并发布 GitHub Release（2026-12-21，release.yml run 50751211330）。

## 6. 未验证（unverified）

- 真实模型在 PageJson + `structure@2`（C2 系统图、厚包子页、其他模块索引、结构化摘要、源码占比门禁、渲染审计）下的完整契约通过率、行号准确率、质量分、占位率、成本与延迟仍 `unverified`（2026-12-21 有限验证见 §4：ADR-024 复跑 en/zh 各 3 accepted/0 failed、0 malformed-json，en strict validate exit 0、zh strict 因 compact 估算字数不足 exit 6；仍缺多样本统计、多模型与多仓库）。
- ADR-022 自适应恢复在真实模型上的恢复成功率、compact 档位页面质量/字数分布、额外重试 token 成本、upstream 400 在未知/误声明 capability 下的实际行为，以及 `--strict-quality` 与默认 advisory 的团队接受度仍 `unverified`（有限真实验证观察到 3072 截断→compact→malformed 修正→扣留与 8192 成功的一次样本）。
- L4 真实 3 仓库基准、repowiki 同口径对比与人工抽样；真实模型输出上的 `citation_*` 误报/漏报率与源码引用占比分布。
- 真实 remote provider + `--source-links remote --source-base` 端到端与 `mw validate` 离线复跑（L0/L1 已覆盖，真实链路未跑）；仓库 `origin` remote 自动推导未实现。
- 真实工作区从旧 token（`page-json@1+citation-render@1` 等）升级到 `structure@2` 的完整端到端（离线测试覆盖，真实 provider 未跑）；非 Git 本地目录大仓库（>3000 文件）扫描/读取耗时与内存。
- 3000+ 非索引语言文件 `index rebuild` 复测（仅 400 文件实测 0.9–1.1s；历史 453s 为旧基线）；预构建 BM25 大规模搜索与索引重建、Q1 整体生成收益、真实审计大页面内存。
- G-MODEL 并发（当前 BLOCKED，无实现/数据）；跨 update 累计成本/外层预算；真实 provider 失败尝试的账单金额与 unknown 占比。
- ADR-023 编辑规划已做有限真实模型验证（§4）：3 次规划调用（24 候选 Monorepo + 3 包夹具×2）全部 accepted、0 rejected，模型遵守闭集 JSON/候选 id，`suggested_page_count` 为 19/1 且与 selected 一致，夹具 llm 选择 1 深页并列出 2 包（deterministic 为 3 深页），真实 `.moonwiki/plan.json` 复用与无变化 update 0 调用已验证；但真实模型的选择质量/精度、跨仓库稳定性、回退率分布、规划成本、是否值得未来默认启用以及更大队列/长 prompt 下的服从性仍 `unverified`。
- 模型响应缓存真实跨运行命中率、磁盘占用/清理策略与成本收益；Windows 当前用户 ACL 的实机审计；真实 provider 下的缓存命中与损坏恢复（离线 L0/L1 已覆盖，真实模型未测）。
- 真实 committed 阶段 kill/断电/磁盘满；企业代理 + 自定义 CA 与三平台真实网络路径；macOS arm64 本地人工复核（CI clean-env verify 已通过）。
- 符号抽取语法子集之外的复杂语法（宏/多行声明/条件编译）与真实大型 JS/TS 仓库覆盖率；CJK 检索人工相关性质量。

## 7. 下一步（按优先级）

1. **真实模型与 L4 复跑（后续仍需授权/预算上限）**：固定 commit/模型配置与预算上限（建议用户配置声明 `model.max_output_tokens` 或显式 `--max-output-tokens`，记录 `truncated-output`/400/自适应恢复/compact/扣留诊断 `[category:code]`），继续复跑自仓与 3 仓库基准；重点调查 2026-12-21 有限真实验证暴露的 strict PageIr 服从性问题（paragraph 携带 `evidence_ids` → malformed-json）与页长分布，评估提示词/修正指令改进后再统计通过率、成本分布；同时对比默认 deterministic 与 `--planning llm` 的 `editorial_planning.outcome`/selected/omitted/planning tokens/页数与质量，评估编辑规划是否值得未来默认；不得以有限样本宣称真实通过率。
2. **G-MODEL 并发方案**：另立 ADR 设计多进程隔离 worker（或平台安全线程原语）+ 预算账本/事件/报告确定性归并，验证 Windows 不触发 fail-fast 后再启用；当前保持串行。
3. **真实链路补测**：`--source-links remote --source-base` 生成/validate、旧 token 工作区升级、非 Git 大目录、3000+ 文件索引重建与预构建搜索性能；补测数据写入本文 §4。
4. **契约与产品增强（如需 / 需裁决）**：厚包拆分阈值配置化/按符号簇拆分、根清单 Architecture 替代路径、`origin` remote 安全推导、跨 update 外层预算统计、旧扁平布局显式迁移入口（带确认/备份）、符号图接入规划/图/证据选择（当前仅报告消费）；六因子评分与成本触发收缩、报告计时语义、`mkdocs.yml`、`manual_edit_preserved` 等规格-实现差异需实现或 ADR 裁决。
5. **发布收尾（需授权）**：0.1.8（ADR-022/023/024）已于 2026-12-21 发布到 mooncakes（checksum `32a0782777706d3f609956cc274c1cd2e09590744928e688037aefa8517f025e`），最新已发布版本 0.1.8；v0.1.8 tag 与 GitHub Release 三平台归档已发布（run 50751211330）；后续真实基准/下一版本发布等需授权；按 ADR-021/022/023/024 受控维护基线文档（规范条款变更须 ADR + 版本同步，状态/证据只维护本文与 `wiki-generation-design.md`）；继续维护 `project-status` §5/§6 与技能边界一致。
