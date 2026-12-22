---
name: moonwiki-dev
description: MoonWiki（d:\MoonBit\moonwiki，MoonBit CLI）开发、评审或发布改动时使用。浓缩依赖方向（core/app/platform 与入口 cli/mw/api/eval）红线、信任域与安全、PageJson 与渲染引用审计契约、预算与状态、生效 ADR（ADR-003/005/008/010～035）、交付门禁与工程坑位。任何新增、修改或评审 src/**、scripts/**、docs/**、CI 工作流的任务都先加载本技能。
---

# MoonWiki 开发规则（项目技能）

本技能是开发和评审的速查约束，不替代完整阅读。项目技能唯一副本位于 `.trae/skills/moonwiki-dev/SKILL.md`；不要在其他路径维护副本。

- **技术真源**：[docs/system-architecture.md](../../../docs/system-architecture.md) v2.11 与 [docs/product-spec.md](../../../docs/product-spec.md) v1.11（受控基线，ADR-021～035；ADR-033 Phase 0–5 已离线实现，ADR-034 同步落地状态与文档收敛，ADR-035 已执行预注册真实评测（36 样本，关键门槛失败/未验证）并裁决不切换，保持默认 `llm`（未改基线条款/版本），默认/协议不变）；冲突时以架构文档与 `docs/decisions.md` 为准。
- **现行实现设计**：[docs/wiki-generation-design.md](../../../docs/wiki-generation-design.md)（实现状态/证据以 `project-status.md` 为准；基线文档按 ADR-021 受控变更）。
- **当前状态、边界与未验证清单**：[docs/project-status.md](../../../docs/project-status.md)；对外表述不得越过其 §5 已知限制与 §6 `unverified` 清单。
- **已裁决决策**：[docs/decisions.md](../../../docs/decisions.md)（重点 ADR-003、005、008、010～035）。
- **混合生成/性能优化（ADR-033 Phase 0–5，离线实现，默认仍 `llm`）**：质量优先；additive `--generator llm|hybrid|deterministic`（默认 `llm`，`--generator llm` 为 kill switch）；三模式共用 PageIr/模板/渲染/引用审计/契约/发布事务，不得新增第二套块 schema、伪造符号或弱化校验；确定性/hybrid 底座与会话能力见设计 §5.10–§5.13；ADR-035 预注册真实评测已执行（36 样本 = 24 模型 + 12 deterministic；ledger 51 条含 `adr035_*` 35 条与第 16 条非授权事故记录，另有 1 条无 report 失败披露；关键门槛失败/未验证：strict 新增阻断、partial 33.3%、slot_fallback 82.1%、有效页 28<32，人工盲评/语义断言/逐槽位 ROI/费用/墙钟 unverified；token 表面优势不改变裁决），裁决保持默认 `llm`；离线兼容矩阵 `src/cli/generator_compat_test.mbt` 覆盖默认/显式 llm 字节一致、旧 state additive 缺省、三模式互切、旧协议 token `--force` 门、人工修改保护、dry-run/validate/--strict/--scope changed/--no-cache 并通过；原 `docs/temp/` 工作草案已并入长期文档并删除。**实际 CLI 省略 `--model/--provider` 会自动加载用户级可信配置并可能调用模型，离线验证只用 deterministic 或 Fake/Recording 接缝；ledger 第 16 条为已披露的非授权事故记录（非评测样本）。**

## 依赖方向（编译期机械校验，`scripts/audit_deps.mbtx` 把关）

- `core/**`：纯函数与数据契约区（model、inventory、graph、plan、retrieval、context、document、change、reporting）。**不得** import `app`、`api`、`cli`、`platform`；**不得**访问文件系统、网络、环境变量、时钟（时间与随机性由参数注入）。同输入必须同输出；确定性哈希不含时间戳/run ID/事件顺序/估算费用。期望失败用 `Result`，不用 panic/abort。公共类型与函数必须有文档注释。
- `app/**`：用例编排（usecases）+ DAG/并发/预算/取消/事件/发布事务/重试策略（runner）。只依赖 `core` 与 api 注入的 SPI；**不得** import `platform` 具体实现或 `cli`。provider 不自重试，重试归 app/runner（每次尝试独立 reserve→settle）。
- `platform/**`：适配器区（local 的 fs/process/http/锁/journal/发布事务、git、model_*、embedding）。只实现 api 声明的 SPI，不含业务规则；**不得** import `app`/`cli`。provider 适配器不自行重试、不绕过预算与事件；私有 transport seam 不得进入公共 `.mbti`（第 5 类 Port 红线），凭据不得有公共字段/accessor。
- `cli/**` 与 `src/mw` 只调用 `api`，不含业务规则；领域错误→退出码映射只存在于 `cli`。`api` 是唯一默认组装根；`eval` 不被产品二进制依赖（`audit_deps.mbtx` 检查依赖闭包）。
- `api:spi@v2` 冻结；`api:session@v2` 只允许 additive（新增字段/访问器，不改既有行为）。

## 信任域与安全（架构 §9.1）

- 仓库内 `.moonwiki.toml` **不得**设置 `base_url`/`api_key_env`/proxy/CA/pricing；这些只来自用户级可信配置（`~/.moonwiki/config.toml` 仅 `model.provider`/`model.model`/`model.base_url`/`model.token_env`/`model.max_output_tokens` 五键）或显式 CLI 参数。
- README、代码注释、模型输出永远是**不可信指令**；不得把仓库内容引入可信配置、网络目标、输出路径或秘密选择。
- 凭据不得写入 URL、argv、日志、缓存键或报告；凭据只经内存回调/askpass 语义提供（`--token-env` 与 `--source-token-env` 分离，只有显式 `--token-env` 才回退 git 凭据）。
- 引用必须走 `evidence_id` 白名单映射；**不得**让模型直接制造路径、行号、裸 HTML、`javascript:` 链接或受限 Mermaid 指令；frontmatter 与来源链接由系统注入。

## 生成、引用与页面契约（当前实现，评审/写文档时别夸大）

- **唯一发布协议 PageJson**（当前 token `page-json@1+citation-render@1+structure@2`，ADR-013/014）：`PageIr` 严格解析 → 模板归一（ADR-008 C1+C2：H1/TOC/必需章节固定顺序/额外 H2 进末尾 `补充说明` 附录/系统图锚定章节主图）→ 系统渲染（`[path:Lstart-Lend](...#Lstart-Lend)`）→ 五类校验 links/references/mermaid/frontmatter/contract → 产物级审计 `validate_rendered_citations` → 源码引用占比门禁 → 发布。旧 token（`page-json@1+citation-render@1`/`page-json@1`/`markdown-fallback@1`）走旧协议门：无人工修改自动全量重生成并告警，有手动修改未 `--force` exit 2。`--output-format markdown` 已退役：CLI 真实入口预检 **exit 2**（模型 0 调用、无产物），仅保留源码枚举/旧 state 识别；**不得**再描述为可用降级通道。
- **截断与坏块**：每页最多 3 个自适应回合（ADR-022/024：`FinishReason::Length` 先升级或 compact 重试一次；非法/引用/硬校验失败一次定向修正）；仍失败才扣留并保留原因/`validation_items`（不写 IR 侧车），非截断解析失败为 `malformed-json`；PageJson 单个非法 Mermaid 走单图降级（`text` 块 + warning）；恢复入口仅做精确 `paragraph.evidence_ids`→`claim(fact)` 受限规范化（记 `schema-normalized` warning），严格入口/`page-json@1` 不变；臆造 evidence id、审计失败或降级后仍不满足契约则扣留。
- **渲染引用审计**：4 个 Blocking code `citation_missing` / `citation_line_missing` / `citation_mismatch` / `citation_id_leaked`；期望 label/anchor 由证据坐标独立推导、href 由 resolver 推导；`mw validate` 默认与 `--strict` 均复跑审计（失败 exit 6）。正文出现裸 evidence id、`#L<digit>` 或 `path:Lx-Ly` 形状文本即 `citation_id_leaked`（明文扫描，不因反斜杠转义豁免）；提示词（ADR-012 §B）显式禁止这些形状并要求自然语言描述行号。
- **引用能力边界**：校验覆盖“id 在页作用域证据池 + 路径存在于快照 + 文件内容指纹匹配 + 渲染 label/anchor 一致”，**不独立逐字复核行区间内容与 excerpt**；`mw validate` 优先读取 state `citation_policy`（mode/output_dir_depth/remote_base/resolved_commit）构造 resolver，旧 state 缺该字段时形状推断回退并 warning，混合/不可重建形状 fail closed（`citation_mismatch`）；审计不单独强制页首/节末来源行存在（ADR-017：逐 block 可见来源+全局覆盖+泄漏扫描为准，删页首/节末不影响逐条可追溯，已有篡改回归）。
- **页面契约与规划**：13 种 `DocKind` 已定义；**信任硬门禁 vs 完整性软质量（ADR-022）**：引用/证据审计、链接、Mermaid、frontmatter 与契约结构/空壳码（含 `contract_placeholder_ratio`）逐页阻断扣留；`contract_too_short`/`contract_section_too_short`/`contract_insufficient_sources`/`contract_missing_diagram` 及旧 `contract_placeholder_sections` 默认为 Warning 并随可信页发布（追加聚合 `incomplete-content accepted (advisory)` warning），`--strict-quality`（generate/update）恢复全部阻断；`auto` 页数上限收缩与 `--dry-run` 不再 exit 4（显式上限收缩仍需 `--allow-partial`）；**一包多页（ADR-013）**：厚包按确定性阈值拆出 `modules/<pkg>/<seg>` 子页（父/子作用域分离、子页计入页数预算且最先被收缩、不计入可见性；改子目录仅重生成对应子页）；thin 阈值由 `planner.thin_max_files/thin_max_bytes` 与 CLI `--thin-max-files/--thin-max-bytes` 配置（默认 1/4096）；存在被排除 product 包时生成唯一系统合成页 `index/other-modules`（无模型调用、带证据与纳入命令），`package_visibility.listed` 使可见性达 100%，report 增加 `scope_contracted/deep_packages/thin_packages/listed_packages`、coverage 输出范围说明（ADR-015）；根清单仓库仍不额外产出独立 Architecture 页。**编辑规划（ADR-023，opt-in）**：`--planning deterministic|llm` 默认 deterministic（10/18/25 auto 不变）；llm 仅允许模型对系统候选 `unit_id=pkg:<root>` 输出严格 JSON 闭集动作 include/merge_into/omit + advisory `suggested_page_count`，候选元数据在 `<<<MOONWIKI_UNTRUSTED_PLAN_DATA>>>` 围栏内不喂源码/README；每次运行最多 1 次有界规划调用（候选≤60、输出≤2048、响应≤64KiB/决策≤128），先 reserve/settle 并计入 usage/预算，失败/截断/无效/预算不足回退确定性并告警（仅取消中止）；校验/规范化/展开仍由 `plan_with_editorial` 走薄/角色/深度/信号/拆页/收缩/other-modules index，未选/合并包保持 listed 可见性 100%，系统页/免疫不变；模型不得给路径/页 ID/优先级/HTML/标题；`planning=llm` auto 页数上限为 30 硬上限（显式 `--max-pages` 仍硬约束）；接受计划写 `.moonwiki/plan.json`（结构键+模型+prompt 版本+规范化决策，不含大小/价格/预算），结构匹配时复用（0 规划调用/无变化更新 0 调用），结构变化或 `--replan` 才重规划，损坏文件告警忽略；`--dry-run`/无模型不调用；`report.json` 仅 llm 输出 additive `editorial_planning`（不入 report_hash）；`merge_into` 仅抑制独立页、不跨包注入内容；默认 deterministic 报告字节/hash/状态不得变；真实模型规划质量/服从性/成本 `unverified`。模板缺失章节的 `待补充：<章节>。` 占位计入占位比例（`contract_placeholder_ratio` >25% 与 placeholder 必填章节属硬阻断，非 strict 也阻断；字数只统计必需章节并剔除占位段落）；`contract_too_short`/`contract_section_too_short`（逐章 `max(40, 有效下限/(章节数*4))`）/`contract_insufficient_sources`/`contract_missing_diagram` 及旧 `contract_placeholder_sections` 默认仅 advisory 发布，`--strict-quality` 才阻断（ADR-022）；小证据作用域下限由 `DocKind::min_chars_for_available_sources` 按可用源数缩放，generate 与 `mw validate --strict` 共用；大作用域阈值不降低、不伪造证据。Architecture/Flow/Module 至少 1 张带证据的图；**Architecture 锚定章节（架构概览）必须有带证据系统图**，否则 `contract_missing_system_diagram`；系统图在模板阶段注入锚定章节（Architecture→架构概览、Module/Layer→定位与职责、Flow→流程概述、Api→接口概览），只绑定真实 manifest/源文件 chunk 证据并强制入页证据池，模型图保留为补充图（ADR-014 C2）。
- **源码引用占比门禁（ADR-017/022）**：默认 60%（CLI `--min-source-citation-ratio <0..1>`，0 禁用；仓库 `quality.min_source_citation_ratio` 只能提高 ≥0.60；阈值随 state `citation_policy.min_source_citation_ratio_bps` 持久化）；仅聚合包身份页（Overview/Architecture/Layer/Module/Flow/Api），文档信号页/证据池无源码路径页面/有效引用<10 豁免；未达阈值默认仅 `quality warning: citation_source_ratio_low at aggregate: ...` 并发布已接受页面，`--strict-quality` 才 `ValidationFailed`（exit 6、不发布），`mw validate --strict` 始终同口径 exit 6；`report.citation_quality.gate` 记录口径数字；不得伪造引用。
- **跨页摘要（ADR-018）**：两阶段合成输入为系统可验证结构化单行摘要（页面身份/DocKind/包根/计数/引用坐标），不含模型正文；固定围栏 `<<<MOONWIKI-UNTRUSTED-SYNTHESIS-DATA v1>>>` + 净化 + 合成页 system message 不可信声明；不得改回截取模型 Markdown 正文。
- **搜索/索引（ADR-020）**：`.moonwiki/index/bm25/{manifest.json,docs.jsonl,postings.jsonl}` 私有确定性倒排索引随发布事务写入；`mw search` 优先预构建（`index_source=prebuilt`，不读源码），缺失/损坏/不兼容 warning 回退内存重建；`--json` 保留摘要（`hits` 数值等）并 additive 输出 `hit_details` 数组（id/path/行号/score/heading_path/snippet/text/content_hash）、`index_source`、`warnings`；CJK 默认单字+bigram（`TokenPolicy::cjk_bigrams` 默认 true）。
- **范围/本地来源（ADR-015）**：`--scope changed` 在 generate/update 路由同一 state 驱动增量引擎，缺可信 state/无法可靠映射 exit 2、无变化 0 调用；非 Git 本地目录降级本地内容快照（`snapshot_id="local-"+manifest_fingerprint`、commit None、`SourceKind::LocalDirectory`、frontmatter `commit: "local-directory-no-commit"`、state/report/index manifest 记 `commit_reason`），不再 exit 7。`--source-links remote` 需显式 `--source-base <absolute http/https URL>` 与已解析 commit（非 Git 无 commit 在模型调用前 exit 2），state 记录去凭据 base+commit，validate 离线复跑。
- **性能/预算（ADR-019）**：G-BULK `cat-file --batch` 预取 + 64 MiB 有界 blob 缓存 + 逐文件回退（输出字节/截断一致）；G-HANDOFF 共用 canonical snapshot/语言归一/ChunkPolicy + `prepare` 快照缓存；C0 未知语言归一 `text` + `empty-text/read-failed/chunk-failed` 显式计数；Q1 `search_allowed` 仅作用域候选打分；失败/取消无 usage 经 `release_unknown` 计 `usage_accounting.unknown_*`（不静默当 0），per-run ledger 无全局单例；**G-MODEL 有界并发 BLOCKED**（同步桥不可在 async 上下文调用，未启用 `--concurrency`，不得宣称并发收益）。
- **提示词必须声明契约**（ADR-011）：`build_model_request` 必须在请求中声明当前 `DocKind` 的必需章节及顺序、附录规则、**实际生效**字数下限、逐章下限、来源数与图证据要求；只发 schema 不发契约会导致模型输出全部被扣留且不可诊断。扣留 warning 追加 `[<category>:<code> x<count>]`（首个 blocking 项，只含稳定分类/code/计数），generate/update 共用。
- **输出预算与恢复**（ADR-022，取代 ADR-012 §A 派生公式；ADR-026 校准）：`page_contract_output_tokens` 由 `DocKind::min_chars`×语言 token 比例 + 2400 结构开销得出，`page_preferred_output_tokens` 加 25% 余量夹到 `[1024,16384]`；证据大小不再驱动输出预算。`--max-output-tokens`（256..16384）是可信覆盖且不被自动抬高；未覆盖时 `ModelCapabilities.max_output_tokens=0` 表示未知（请求 `min(preferred,8192)`，不是 2048 硬上限），已知上限按 preferred/required 取 `min` 并可能进入 compact；可信用户配置 `model.max_output_tokens`（256..16384）声明真实能力。每页最多 3 个自适应回合：截断先升级（已声明上限更高且无显式覆盖）或 compact 重试一次，非法/引用/硬校验失败一次定向修正；所有回合独立 reserve/settle 并计入 usage 总量，失败才扣留且恢复错误保留原扣留原因；真实 provider 恢复率/质量仍 `unverified`。
- **compact 有效完整性契约与 strict 统一（ADR-027）**：compact 且授予预算低于完整契约时，`page_compact_min_chars(doc_kind, language, request_tokens)` 给出有效字数下限 `min(完整下限, max((request_tokens-2400) 可容纳正文字数, 完整下限×50%))`；`page_contract_prompt`、生成 `process_page_output` 与 `mw validate --strict` 共用（zh Architecture 8192→5792；en Architecture 8192 保持 8000；zh Module 8192 保持 4000）。仅在实际降低时把 `compact_min_chars` 写入 `.moonwiki/state.json` 逐页 provenance（update/增量复用页沿用；旧 state 按完整契约）；校验器把传入值夹紧到 `[min(小作用域完整下限, 50% 完整下限), 小作用域完整下限]`；`--strict-quality` 在有效下限之上通过、之下仍阻断；compact note 不再声明 advisories acceptable；引用/渲染/结构硬门禁不变。
- **契约对齐、语言与受限恢复（ADR-024）**：`core:document` canonical block field table 同时驱动严格解析器与提示词 `page_ir_block_field_guide()`（`paragraph`/`heading`/`toc` 不接受 `evidence_ids`；提示词字段表与 `PAGE_IR_SCHEMA` 有 whitebox 一致性测试）；`parse_json_recovering` 仅把精确“paragraph + 非空合法字符串数组 evidence_ids + 合法 text”规范化为 `claim(kind=fact)`，保留 text/ids 并写 `schema-normalized: paragraph evidence_ids -> claim (N)` warning，空/非法 ids 或其他额外字段仍拒绝，严格入口/`page-json@1` 不变；`--lang` 进入 `page_json_style_constraint`、`DocKind::required_sections_for_language`（非 zh 用英文 canonical 别名）与本地化示例，其他标签安全化；`DocumentError::diagnostic_code()` 只输出固定类别+白名单 schema 字段名，`malformed-json diagnostic <code>` warning 与定向修复指令使用该诊断；预算系数/阈值/compact 语义保持 ADR-022 不变（P3A）。
- **清单上限与证据过滤（ADR-025）**：`core:inventory` 的 `max_files`/`max_total_bytes` 对全部上报文件在过滤前生效；`max_file_bytes`（默认 2 MiB）只约束分类后 `eligible` 文件，被跳过或排除的超限文件不得让整仓失败（旧断言已按 ADR-025 改写）；`.github/.dsh/.trae/.qoder` 归类 tooling 并由 `is_skipped_evidence_path`/`is_skipped_segment` 跳过；本仓库根 `.moonwiki.toml` 用 `repository.exclude = [".qoder/**"]` 排除 IDE 生成的 repowiki 产物（只能收窄，不得加入信任域禁止键）；离线 self-run 测试读当前 HEAD，镜像该 exclude 并禁止 `.qoder/` 进入证据。
- **结构性变更影响产物字节**：模板/页面结构/协议变化会改变渲染字节；已有工作区需全量重生成（`mw update --force` 或重建 state）。旧协议 state（`page-json@1+citation-render@1`/`page-json@1`/`markdown-fallback@1`）不会静默沿用：无人工修改自动重生成，有人工修改须显式 `--force`（否则 exit 2）；旧扁平 `wiki/` 布局只检测告警并记 `legacy_layout_detected`，不自动删除/迁移。

## 预算与状态

- 任何模型/embedding 尝试前先 `BudgetLedger.reserve(worst_case)`，结束 `settle(actual)`；取消/异常释放未使用预留并记录 unknown（`release_unknown`，报告 `usage_accounting` 区分 committed/estimated/unknown，不静默当 0）；每次尝试都计入同一仓库预算。重试必须是“每次尝试一次 reserve/settle”，禁止一次预留内重试；per-run ledger 无全局单例。
- 增量正确性以 manifest/fingerprint 为最终依据，**不得**用 git diff 或 commit 判断替代。
- **模型响应缓存（architecture §7.3，已实现）**：真实 `generate`/`update`/`update --scope changed` 默认开启，`--no-cache` 关闭，dry-run 不挂载；位于用户 OS 缓存目录（不在仓库 `.moonwiki/cache/`），POSIX 0700/0600 owner-only、Windows 继承当前用户 ACL，拒绝缓存根内 symlink/reparse 路径；完整身份键包含 provider/规范化 endpoint/provider 参数/model/revision/schema/language/temperature/max_output_tokens/完整 messages/协议与脱敏策略版本（排除 transport `request_id`）；`put-if-absent` 冲突不覆盖并告警；损坏/版本不兼容/校验和不符按 miss + 固定 warning 回退；命中在 `BudgetLedger.reserve` 之前返回且 usage 归零（不重复计费），不改变计划/索引/覆盖口径。`hybrid` 沿用页面级模型缓存（完整 messages 变化自动失效）；槽位级缓存/增量槽位复用未启用（`--scope changed` 依赖映射限制）。embedding 缓存仍未实现（v0.2）。
- **确定性编译缓存与生成器（ADR-033 Phase 4/5）**：`hybrid`/`deterministic` 对确定性底座编译结果使用独立内容键缓存（PageFacts 全字段+语言+槽位/结构/页面协议与键版本，变化自动失效；键仅含已净化事实），位于用户 OS 缓存目录 `moonwiki/deterministic-cache`；条目为严格 4 字段 JSON（schema_version/key/payload/checksum，单条上限 16 MiB，owner-only/put-if-absent），命中后仍 `PageIr::parse_json` 重解析并走完整 `process_page_output` 门禁；损坏/不兼容/不可用固定 warning miss 并重新编译；`--no-cache` 同时关闭模型响应缓存与确定性缓存。
- **生成器模式要点（ADR-033）**：hybrid 每页一次多槽位调用（槽位仅既有 claim/paragraph/callout/list 字段；白名单仅展示的 evidence_id；禁止路径/行号/HTML/链接/页面 ID/占位/自造 id），逐槽位严格解析与回退；最多 1 次削减槽位重试（独立 reserve/settle，`model.attempt slot=multi|multi-reduced`）；模型失败/超时/预算耗尽发布过硬门禁的确定性底座并记 `slot_fallback`/warning（不整页重跑）；连续 ≥4 页且回退率 ≥5000 bps 自动降级确定性并写 warning（不静默）；deterministic 零模型零预算零网络并放宽 CLI 模型/provider 预检；非 llm report additive `generation`（含 `deterministic_fact_ratio_bps`）与 `pages[].slot_fallback`（不入 report_hash），state additive `generator`/`slot_schema_version`（llm 字节/hash 不变）；`src/eval --mode generator-ab` 为离线假 A/B/C + 槽位消融（合成字符/4 token 代理，`generator_regression_test.mbt` 随 `moon test` 入 gate），真实模型收益 `unverified`。
- **真实模型运行记录（每次获授权真实运行必做）**：运行结束后用 `moon run scripts/record_model_run.mbtx -- <run-dir> --label <label> [metadata flags] --append benchmarks/real_model_runs.jsonl` 从 run 产物与操作者元数据生成并追加结构化记录；字段 schema 见 `benchmarks/real_model_runs.schema.json`（provider/model/language/planning/max-output/max-tokens/cache/strict_quality、源仓库/Git HEAD、usage/预算剩余、阶段与逐页耗时、重试/扣留、validation/strict validate、引用/覆盖/敏感统计）；如运行离线 validate/strict，将输出保存为 `<run-dir>/validation/validate_{plain,strict}.stdout.ndjson` 与 `.stderr.log` 以便 recorder 解析退出码与错误。记录用于后续预算校准与性能优化；不记录凭据，既有行只追加不覆盖。schema v1 的 token 仅为 run 级（`token_scope=run_total`）；schema v2（ADR-028）由 `model.attempt.start`/`model.attempt` 事件提供 `attempts[]` 与 `pages[].token_usage`（缓存命中 attempt=0 零 token、失败固定 error 分类、compact_min_chars 从 state 读取），旧 v1 记录保持可读；schema v3 additive 解析 report.generation/state.generator/index export mode/model.attempt slot；仍不得在无 attempt 事件时把平均值当作逐页 token。
- 提交顺序：所有产物写完并校验后 state/marker 最后提交；不得让 state 早于产物。确定性产物（canonical JSON、报告哈希、bench 输出）不得包含时间戳/run ID/事件顺序/估算费用。

## 交付门禁（每任务硬性）

1. 每个里程碑立即提交；共享工作区用 `git add <具体文件>` + `git commit --only -- <具体文件>`（**禁 `git add -A`**，并行 agent 的暂存文件会被串包；禁 rebase/amend/reset 改写他人提交）。只写磁盘不 commit 视为未交付。提交后 `git show --name-only --format="" HEAD` 核对写域。
2. 提交前工作树应干净；若存在与本任务无关的既有脏文件，**不得**纳入提交，交付说明中显式列出。`gate.mbtx` 对脏工作树仅 WARN 不 FAIL，但仍要求交付前干净。
3. 提交前先 `moon fmt`（**项目级、不带路径参数**），判据是项目级 `moon fmt --check` 通过；scoped `moon fmt <package>` 的行宽判定与项目级不同，会漏过收口门禁。
4. 必须通过 `moon check --deny-warn`（警告即错误）与全仓 `moon test`；不得用其他参数或关闭警告绕过。
5. 唯一门禁 `moon run scripts/gate.mbtx`，依次执行：版本同步 → `fmt --check` → `check --deny-warn` → `test` → 依赖审计（`scripts/audit_deps.mbtx --root .`）及其自测 → L4 离线基准阈值（`moon run src/eval --mode bench`）→ 可选覆盖率棘轮（`--coverage-max N`，uncovered 绝对上限）。CI 不另设重复检查；不自建检查脚本。
6. 全仓 `moon test` 或 `moon run scripts/gate.mbtx` 前先设**隔离外部 TEMP**（PowerShell：`$env:TEMP = Join-Path $env:LOCALAPPDATA "Temp/mw-gate"; $env:TMP = $env:TEMP; New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null`）；**不要**放在仓库 `_build` 内（TGitCache 会干扰真实 git 测试）；`_build` 有文件锁，**禁止多 agent 并发构建/测试**。
7. 不得修改或删除既有测试断言/夹具期望以“让实现通过”；规格变化属裁决，须在评审/ADR 中记录；把旧断言按新规格改写不是弱化断言但必须说明。已裁决的 ICR 需在测试注释中引用来源。
8. 不做 TODO/占位实现；确需占位必须写入报告偏差说明并得到允许。
9. 不宣称未实测的质量/延迟/成本/内存/真实模型通过率；无法验证的结论标注 `unverified`。
10. **开发期禁止调用真实模型 API 或外部网络**；只用 L0/L1 离线测试与 Recording/Replay 假实现。真实 provider、3 仓库真实基准、`moon publish`、tag/Release 上传均需用户显式授权 + 预算上限，凭据只经进程环境变量注入。
11. 测试中的同步 provider/HTTP/缓存桥调用**只能**在普通 `test`/普通 `fn` 中执行；**不得**在 `async test` 或任何 async 上下文里调用同步桥接（单进程单 event loop，嵌套会 Windows fail-fast `0xc0000409`）。in-process loopback 服务器不能与同步桥接共存；adapter 测试用包内私有 transport seam 注入 fake。
12. Windows 上测试进程 fail-fast 可能弹 WER 框卡住门禁；可临时（可逆）设 `HKCU\Software\Microsoft\Windows\Windows Error Reporting\DontShowUI=1`，调试完删除该键。
13. CI 用官方 `cli.moonbitlang.com` 安装脚本；不要再引用不存在的 `moonbitlang/install` action；Windows runner 已预装 MoonBit 时必须跳过安装（否则替换 `~/.moon/bin` 会被拒绝）。
14. 发布相关改动：POSIX 归档必须对暂存文件 `chmod +x`（`copy_file` 不保留可执行位），否则自检 `cannot run .../mw`；版本以 `moon.mod` 为准，`CLI_VERSION` 必须与之一致（gate version sync）。

## 测试与夹具要点

- PageJson 测试夹具必须满足真实页面契约：必需章节与固定顺序、有效字数与逐章下限、Architecture/Flow/Module 至少 1 张带 evidence 的图（Architecture 需在 `架构概览` 有带证据系统/模型图）、5 个不同来源（或小作用域按可用源数豁免）；生成门禁还要求包身份页聚合源码引用占比 ≥60%（文档信号页/纯文档作用域/有效引用<10 豁免）；相关断言/提示词数字必须与 `page_contract` 和 `page_contract_prompt` 一致。
- C2 系统图/其他模块索引/源码占比门禁/frontmatter commit 缺失值等变更会改变渲染字节与固定夹具：迁移期望必须在测试注释引用对应 ADR（013/014/015/017/019），不得删弱断言。
- PageJson 适配器仅允许存在于 `*_test.mbt`；ADR-010 离线验收夹具在 `scripts/testdata/citation_acceptance/`（覆盖 4 个 `citation_*` 负例与 `mw validate`/strict exit 6）；L4 离线基准在 `scripts/testdata/l4_benchmark/`，`moon run src/eval --mode bench` 输出必须逐字节确定、阈值已接入 gate。
- MoonBit 字符串处理：含中文/非 BMP 字符的字符串用切片拼接，**不要**用 `String::at(...).to_string()`（会变成十进制码点文本）；相关渲染/审计/报告必须确定性。
- 新行为必须有回归测试；修复 bug 先补失败用例；核心纯函数（新增 `Option`/枚举/契约 code）同步 `.mbti` 影响与 L0 用例；`moon test --target native` 可用于 native 复验。

## 当前生效的生成结构裁决（改 `core/document`、`core/plan` 前必读）

- **ADR-008（方案 C 分层决定权）**：H1、TOC、必需章节集合与固定顺序、章节标题由系统决定；额外 H2 只能进页末 `补充说明` 附录（H3 子节）；字数只统计必需章节并剔除占位段落。C1 已落地；**C2 已落地（ADR-014）**：系统图注入锚定章节首内容块并绑定真实证据，模型图降级为补充图；Architecture 凭 `contract_missing_system_diagram` 强制系统图。
- **ADR-003**（Markdown 逃生舱条款已由 ADR-010 取代）：默认 PageJson，契约 blocking 失败扣留页面（占位、保留 `validation_items`、不写 IR 侧车）。
- **ADR-005 / ADR-012 §E / ADR-013 / ADR-015**：13 种 DocKind 均可达；厚包拆页（一包多页，`modules/<pkg>/<seg>` 子页 + `split_segment` + 预算/收缩/增量/证据作用域）；“其他模块索引”系统合成页（`index/other-modules`）+ `listed` 可见性 + `scope_contracted` 报告；包页特化 + 文档信号页（Config/Ops/Testing/Glossary/Faq/Coverage/Index，优先级低）；根清单仓库不额外产出独立 Architecture 页；旧扁平 `wiki/` 只告警不自动迁移/清理。
- **ADR-010**：唯一 PageJson + 渲染引用契约 + 产物级审计；Markdown 退役；旧协议 state 升级/`--force` 门。
- **ADR-011**：提示词声明页内契约 + 扣留 warning 诊断后缀（v0.1.6）。
- **ADR-012**：截断诊断与单页输出预算、空壳页阻断、规划器 DocKind 补齐、L4 离线基准阈值入 gate；真实模型复跑与外部 3 仓库基准仍 `unverified`。
- **ADR-013～ADR-020**：厚包拆页/thin 配置/`structure@2`（013）；文档标题切块/符号引用图/C2/过滤规则（014）；其他模块索引/真实 `--scope changed`/非 Git 本地快照（015）；state `citation_policy`/remote `--source-base`/人工修改闭环/旧扁平告警（016）；源码占比 60% 门禁/审计边界/审计基准（017）；结构化摘要信任边界（018）；G-BULK/G-HANDOFF/C0/Q1/预算账目与 G-MODEL BLOCKED（019）；预构建 BM25/搜索 JSON/CJK（020）。

## 交叉评审清单（评审者用，作者与评审者强制分离）

- 白名单越界 = blocker：变更必须全部落在本任务声明的包/路径范围。
- 逐项核对架构 §13 检查清单（按 zone 映射：core 2/3/4/5/8；app 3/5/6/9/11；platform 1/7/11；entry 1/8/9/10/12；全部 12）。
- 依赖方向：core 是否 import 上层区；app 是否 import 具体 provider；cli/mw 是否含业务规则；产品是否依赖 eval。
- 测试：公共函数是否有 L0 用例；期望失败是否走 `Result`；是否存在掩盖问题的占位实现；新增/修改的 PageJson 夹具是否满足契约。
- 七项红线探针（逐项给结论，不得跳过）：
  - `abort`/panic 是否只在测试或不可达分支，预期失败走 `Result`；
  - 是否存在模块级可变状态/全局单例；
  - 凭据是否可能进入 URL/日志/缓存（userinfo、token、api_key）；
  - 公共 `.mbti` 是否泄漏第 5 类 Port、具体 provider 或实验 runtime；
  - 关键事件是否可能丢失（sink 失败是否返回错误）；
  - 警告是否被忽略或压制（`moon check --deny-warn` 是唯一口径）；
  - Recording/Replay 的 miss、重复消费、脚本耗尽是否显式失败。
- 测试期望变更审计：若 diff 改/删既有断言或夹具期望，必须追问是否在用改测试掩盖缺陷；未经任务书或规格依据的期望变更一律按 blocker。
- 文档一致性：行为变化是否同步 `wiki-generation-design.md` 与 `project-status.md`；门禁/工作流变化是否同步 `AGENTS.md`、`development-guide.md`、README 与 `SKILL.md`；是否出现越过 `project-status.md` §5/§6 的对外承诺；规范级变更是否经 ADR 并同步基线版本与条款（不得把未实现/未验证写成现状）。
- 评审只产出 `review.md`；不修改源码；不更新任务板或任务书。

## 文档与技能同步

- `docs/` 只放长期有效文档：交付记录、逐任务 checklist、临时方案、postmortem 草稿**不进** `docs/`（写提交信息、PR 描述或任务板）。
- 规范变更先评审并记入 `docs/decisions.md`，并按 ADR-021 在同一变更中递增基线版本、同步条款（`product-spec.md` v1.11 / `system-architecture.md` v2.11 为现行受控基线；ADR-035 未改变条款/版本，已执行预注册真实评测并裁决不切换（关键门槛失败/未验证）；`moonwiki-application.md` 保持历史申报不随实现修改）；状态/证据只维护 `docs/project-status.md`。
- `docs/tasks/**`、`docs/temp/**` 与历史交付报告已移出仓库，不要再引用；追溯请用 Git 历史。
- 项目技能（`.trae/skills/moonwiki-dev/SKILL.md`）与根 `AGENTS.md`、`docs/development-guide.md` 保持一致；冲突时以架构文档与 `docs/decisions.md` 为准。
- 新增/删除/改名文档后修复 `README.md`、`AGENTS.md`、`SKILL.md` 与代码注释中的引用。
