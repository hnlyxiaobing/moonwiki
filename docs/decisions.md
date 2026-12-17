# MoonWiki 决策记录（ADR 摘要）

记录已经裁决、影响后续开发的设计决定。规范级约束仍以 [product-spec.md](product-spec.md) 与 [system-architecture.md](system-architecture.md) 为准；实现细节见 [wiki-generation-design.md](wiki-generation-design.md)。历史裁决全文可在 Git 历史中查阅。

## ADR-001：embedding / hybrid 推迟到 v0.2

- **日期**：2026-12-11
- **状态**：已采纳
- **背景**：M3 的主题是可持续更新（state.json、增量更新、恢复矩阵）；embedding/hybrid 会引入新依赖、新失败面、额外预算与索引 schema 演进，且当时没有同口径实测证明检索收益。
- **裁定**：v0.1 不实现 embedding/hybrid；`--embed` 确定性拒绝（exit 2），不产生虚假 hybrid 声明；`state.json`/index schema 保持 additive 预留，不提前写向量字段。
- **v0.2 前置清单（全部满足后再评估）**：BM25 基线检索质量与失败样本已有 L2/L3 实测；embedding 适配器的预算 reserve/settle、失败分类、降级 BM25 行为通过 L0/L1；向量索引 schema（模型 revision/维度/内容 hash）与缓存身份键通过评审；三平台可离线运行（或明确标注需要网络）；同口径 A/B 评测证明收益，否则只提供可选能力并标注未验证收益。

## ADR-002：`api:spi@v2` 冻结，GitAccess 取消能力不升 v3

- **日期**：2026-12-11；2026-12-12 补充 compare 降级
- **状态**：已采纳
- **背景**：`prepare` 已带取消令牌；`read` 有 `byte_limit` 上界且可在文件循环间检查取消；`compare`/`churn` 不带取消参数。`compare` 只是候选提示，正确性由 manifest/fingerprint 决定；`churn` 无生产调用点。
- **裁定**：不升 `api:spi` v3，`api:spi@v2` 继续冻结。`update` 中 `GitAccess::compare` 的 `SpiError` 降级为 warning（M4-13），无法可信比较时按全量分析；`GitCommandLimits` 墙钟上限按需启用。重新评估触发条件：真实 M/L 仓库 compare 单次 > 2s 或用户报告取消延迟明显；届时按 additive 方式评估 v3。

## ADR-003：默认 PageJson 协议与页面契约进入真实门禁

- **日期**：2026-12-15
- **状态**：已采纳（其中“显式 `--output-format markdown` 逃生舱”条款已由 ADR-010 取代；其余裁定继续有效）
- **背景**：Markdown 自由输出无法执行 `evidence_id` 严格校验；L2-1 起默认协议切到结构化 PageIr；L3-2 契约最初仅作为告警，无法阻断缺章节/缺图/来源不足的页面。
- **裁定**：
  - 默认 `OutputFormat::PageJson`（协议 `page-json@1`），严格解析并白名单校验后由系统渲染；显式 `--output-format markdown` 是逃生舱，强制 warning 且 `references/frontmatter/contract` 记 `not_run`。
  - 生成侧 PageJson 页面执行 links/references/mermaid/frontmatter/contract 五类校验；blocking 失败扣留页面（占位、保留 `validation_items`、不发布原正文、不写 IR 侧车）。
  - `mw validate --strict` 按树路径推导 DocKind 执行契约校验，失败 exit 6；`.moonwiki/ir/` 保存模板化后的 IR 作为校验依据。
  - 来源数阈值不降低：默认 5 个不同源；仅当页面可用证据池少于 5 个不同源时按可用数豁免（记录而非伪造）。
- **影响**：测试夹具必须产出满足契约的 PageJson 响应；真实 provider 契约通过率仍 `unverified`。

## ADR-004：相对引用前缀由实际 `--out` 深度决定

- **日期**：2026-12-15
- **状态**：已采纳
- **背景**：原实现假设输出根恒为仓库根下一级目录（`wiki/`），嵌套 `--out wiki/v2` 时生成与 `mw validate` 的链接深度不一致。
- **裁定**：
  - 单一规则 `core/document.relative_source_prefix(out_dir_depth, page_dir_depth)`；`GenerateOptions.output_dir_depth`（additive，默认 1）由 CLI 按实际 `--out` 计算；`update` 固定输出根深度 1；generate/update/validate 共用同一规则。
  - 绝对/仓库外 `--out` 且 `--source-links` 为默认/显式 `relative` 时，在调用模型前以 exit 2 拒绝并给出改用相对 `--out` 或 `--source-links none|remote` 的提示；`none` 下仍允许绝对 `--out`。`remote` 需要调用方显式提供已解析 commit 与远程 base（API 层支持；当前 CLI 未注入这两个值，因此 CLI 下会被拒绝）。

## ADR-005：文档树与 DocKind 页面布局

- **日期**：2026-12-15
- **状态**：已采纳
- **背景**：每包一页的扁平布局无法表达架构/模块层次，也无法约束页面内容结构。
- **裁定**：
  - 页面规划引入 `DocKind`（13 种）与树形 `section_path`（`overview`、`architecture/<root>`、`modules/<root>`）；产物按树路径落盘，`SUMMARY.md` 嵌套，中间目录生成同名索引页。
  - 规划器当前只映射 Overview/Architecture/Module；其余 DocKind 留待产品裁决后由规划器产出。
  - 页面模板保证 H1/Toc/必需章节/兜底图；缺失章节补占位，占位检测留待后续增强。
  - 新布局属破坏性布局变更：旧扁平 `wiki/` 不自动清理/迁移（保留兼容读取用于人工修改判断）。

## ADR-006：仓库配置不可信与用户级可信配置

- **日期**：2026-12-14（v0.1.2 落地）
- **状态**：已采纳
- **裁定**：仓库内 `.moonwiki.toml` 仅接受安全白名单字段，拒绝 provider/model/base_url/api_key_env/proxy/CA/pricing 等键（CLI 写入 exit 2，手工写入被忽略并告警）；用户级 `~/.moonwiki/config.toml` 只接受 `model.provider` / `model.model` / `model.base_url` / `model.token_env` 四个键，只保存 token 变量名；模型凭据与源凭据分别由 `--token-env` / `--source-token-env` 指定，只有显式 `--token-env` 才回退为 git 凭据。

## ADR-007：发布平台三平台矩阵

- **日期**：2026-12-12
- **状态**：已采纳
- **裁定**：预编译产物只支持 linux-x86_64、windows-x86_64、macos-arm64；macOS x86_64 因官方 MoonBit 工具链不支持 `Darwin x86_64` 暂不提供，待上游支持后恢复。发布产物由 `scripts/release.mbtx` 构建/打包/生成 `SHA256SUMS`/干净环境验证；GitHub Release 附件上传与 `moon publish` 为人工授权步骤；不声明签名、安装器或 bit-for-bit 可复现构建。

## ADR-008：页内结构决定权边界（L2-5）

- **日期**：2026-12-15
- **状态**：**已采纳（2026-12-15）**。按方案 C 执行，分 C1 / C2 两步落地；C1 先行，C2 未启动前系统图仍只作兜底。
- **背景**：
  - 对外承诺写的是"页面结构不交由模型决定""模型只写单页正文"（[moonwiki-application.md](moonwiki-application.md) 第 41、52 行）。
  - 现行实现只做**兜底**：`apply_page_template` 仅在缺 H1 / TOC / 必需章节 / 图时补齐，缺失章节追加在页尾（`src/core/document/page_template.mbt:69-149`）；模型自带的章节顺序、额外 H2、合法 Mermaid 图一律原样保留。契约只检查"必需章节存在 + 最少图数 + 字数下限"，不检查章节顺序、不禁止额外章节、不区分图由谁产生（`src/core/document/page_contract.mbt:341-462`）。
  - 系统确定的依赖图（`structure_diagram_for_page`）只在页面**没有图**时作为骨架注入，模型给出的合法图优先。
  - 结论：目前"结构由代码决定"只成立于**页面计划层**（页集合、页树、顺序），不成立于**页内结构层**（章节与图），与承诺存在口径差；[project-status.md](project-status.md) §5 已如实标注"结构图仅作兜底骨架"。
  - 既有偏差需一并裁决：契约对 `Architecture`/`Module` 强制至少 1 张图（`src/core/document/page_contract.mbt:164-168`），而 [product-spec.md](product-spec.md) §8.3 写"图类型由仓库内容决定，不强制每页都有图"；§5.3 只对"架构"页明确要求 Mermaid 架构图，未对模块页要求图。
- **决策问题**：页内结构的三类决定权分别归谁——
  1. 章节集合与顺序：必需章节是否精确匹配、是否允许重排/插入/新增；
  2. 章节标题文本：模型可自命名，还是由系统按 DocKind 规范化；
  3. 图：是否存在、放在哪一节、节点/边从哪来、标签由谁填；
  4. 模型内容无法归入系统章节时如何安置（丢弃 / 并入最近章节 / 收进附录）。
- **选项**：
  - **A 系统强制结构**：模板按 DocKind 构造完整骨架（H1、TOC、固定章节、系统图），模型只填段落；模型的标题与图一律丢弃或判失败。优点：与承诺字面一致，产物最稳定；缺点：丢弃模型合理小节，图可能与正文脱节，改动面最大（模板改为构造式、契约精确匹配、golden 全量重写）。
  - **B 维持现状 + 收敛措辞**：保留"兜底"，把对外表述改为"页面计划与骨架由系统决定，章节顺序/额外小节/图由模型提供并由系统校验存在性与合法性"，并按流程评审修订申报书。优点：零实现风险；缺点：页内形态随模型漂移，评审与 diff 噪声大，结构不可复现的承诺只能降级。
  - **C 分层决定权（推荐）**：系统决定"骨架与图的数据来源"，模型只决定"内容与图标签"。
    - 系统：H1、TOC、必需章节集合与**固定顺序**、章节标题文本；模型缺章/乱序时由系统重排补齐；模型多出的 H2 归入其所属章节，无法归属的收进页末"补充说明"附录（附录不顶替必需章节、不计入必需章节）。
    - 图：主角图由系统按依赖图生成并锚定固定章节（`Architecture` → "架构概览/依赖方向"，`Module` → "定位与职责"）；模型图作为"补充图"，必须携带有效 `evidence_id` 且通过语法校验。
    - 契约：精确章节序列（允许末尾附录）+ 系统图存在性 + 字数下限（字数剔除占位段落）。
    优点：兑现"结构不交由模型决定"且不丢内容；缺点：需要重排与附录容器，IR 侧车与 golden 需重写，页面指纹是否失效需实现评估。
- **裁定（方案 C：分层决定权）**：
  - **系统决定**：H1 文本、TOC 位置、必需章节集合与**固定顺序**、章节标题文本；模型缺章或乱序时由系统按 `DocKind::required_sections()` 顺序重排补齐，缺失章节仍以 `待补充：<章节>。` 占位（占位检测另案）。
  - **模型决定**：各章节正文、claim 与证据选择、补充图的标签与分组。
  - **模型新增 H2 的位置**：一律收进页末"补充说明"附录，按模型原顺序保留；附录不得顶替必需章节、不计入必需章节判定、不参与"必需章节存在/顺序"检查。模型额外的一级标题按 H2 处理。
  - **图的数量分档**（据此对齐 [product-spec.md](product-spec.md) §8.3）：`Architecture` 必须有 1 张**系统图**；`Module` 必须有 1 张图（系统图或带有效 `evidence_id` 的模型图均可）；其余 `DocKind` 不强制图。C1 只落"模型图必须带证据"的判定，系统图优先属 C2。
  - **契约**：必需章节按固定顺序校验；额外内容只允许出现在"补充说明"内；正文字数统计剔除占位段落；新增可区分的 issue code（缺章节 / 顺序错误 / 缺图 / 补充图无证据）。占位计数与告警属 P0-1，另案处理。
- **落地工作包**：
  - **C1（本批）**：`page_template` 章节重排 + "补充说明"附录容器；`page_contract` 章节序列校验、附录边界校验、图数量分档与"模型图必须带证据"、字数剔除占位；新增 issue code 并接入 `api:session` 的 `is_page_contract_code`（仅 additive）；同步 golden 夹具与 `mw validate --strict` 用例。
  - **C2（下一批）**：系统图升为主图（依赖图优先并锚定固定章节），模型图降为补充图；届时再评估页面指纹失效策略。
- **影响面（C1）**：
  - `src/core/document/*`：`page_template` 增重排/附录，`page_contract` 增顺序、附录与图分档判定，`validation.mbt` 增 issue code；
  - `src/api/session/accessors.mbt`：`is_page_contract_code` 收新增 code（strict 诊断可见）；
  - 产物与状态：IR 侧车与 golden 夹具重写；`page_generation_fingerprint_for` 输入不变（不升协议），但页面产物字节变化——**已存在的工作区不会自动升级页内结构**（未失效页面按指纹原样沿用），C1 发布说明必须要求一次性全量重生成（`mw update --force` 或重建 state），否则新旧结构混存且旧页可能在新契约下 strict 失败；
  - 文档：落地后同步 [wiki-generation-design.md](wiki-generation-design.md) §2.5/§5 与 [project-status.md](project-status.md) §5；冻结文档不随代码改。
- **验收标准（离线可复现）**：
  - 同一 commit/配置下页内章节序列稳定；模型乱序或缺章不改变最终结构与顺序；
  - 模型额外小节只出现在"补充说明"，且无法让必需章节判定通过；
  - `Architecture` 页缺系统图失败、`Module` 页有带证据模型图通过、模型图无 `evidence_id` 失败；
  - 正向 PageJson 夹具（无额外 H2、章节齐全）产出的字节结果不变；
  - 门禁：`moon run scripts/gate.mbtx` PASS。
- **不做什么**：不新增 DocKind 的规划产出（另案裁决）；不动 `api:spi@v2`；不处理真实 provider 指标（独立验收轨道）；不在本裁决内改 Mermaid 降级链路（属 product-spec §8.3 的实现修复）；C1 不改 `--source-links` 与引用校验语义。

## ADR-009：占位段检测与 PageJson 单图降级（P0-1 / P0-2）

- **日期**：2026-12-15
- **状态**：已采纳（2026-12-15，ADR-008 中"占位检测另案"的落地）。
- **背景**：
  - 模板缺章时注入 `待补充：<章节>。`，而契约只查标题存在与全文字数，占位可凑字数，导致"章节齐全 + 字数达标"的半空页面通过契约。
  - PageJson 任一非法 Mermaid 在 `PageIr::parse_json` 阶段即失败，随后被 `output_withhold_reason` 判 `malformed-json` 整页扣留；L2-6 的"修复→降级文字"只覆盖渲染后的 Markdown 路径，与架构 §9.3"一次有界修复，否则占位或文字回退"不一致。
- **裁定**：
  1. **占位检测**：`core:document` 以 `待补充：` 前缀识别渲染器占位段落；契约新增 **warning** 码 `contract_placeholder_sections`（detail 只含数量与章节名），正文字数下限剔除占位段落再比较。`generate` 只记录 warning、不阻断发布；`mw validate --strict` 通过 additive accessor `@session.page_contract_warnings` 将其视为失败（exit 6），`page_contract_errors` 行为不变。
  2. **单图降级**：新增 additive 入口 `PageIr::parse_json_recovering`（严格入口 `parse_json` 行为与 `page-json@1` schema、块类型集合不变）；严格解析失败且失败点仅为 Mermaid 源时，每个非法图**最多降级一次**——替换为 `callout(warning)` 说明，并把模型原始图源保留为 `text` fenced 块、原 `evidence_ids` 原样保留；写 `mermaid diagram degraded to text after validation failure (N)` warning。降级不伪造结构/证据；未知字段、越界值、臆造 evidence_id 或降级后仍不满足契约（无证据图）照旧失败/扣留。
- **影响面**：`src/core/document/{validation,page_template,page_contract,parse}.mbt`；`src/api/session/accessors.mbt`（additive）；`src/cli/commands.mbt`（strict 汇总）；`src/app/usecases/generate.mbt`（解析/扣留门）。`api:spi@v2`、预算与重试语义不变；冻结文档不修改。
- **不做什么**：不设占位占比阈值/逐章节内容最低要求；不新增 DocKind 规划产出；不做厚包拆分；不触碰真实 provider 验收。

## ADR-010：引用可核对硬约束——唯一发布协议、渲染产物审计与旧协议失效

- **日期**：2026-12-16
- **状态**：已采纳并已落地（2026-12-16 实现完成；WP1–WP4 与测试迁移合并、离线验收、本地发布候选与 mooncakes 0.1.5 发布见文末「实现结论（2026-12-16）」）
- **背景**：MoonWiki 报名 MoonBit 官方黑客松的初审驳回理由为：(1) MVP 尚未实现申报承诺的源码出处核对与行号输出；(2) 默认 Markdown 生成分支直接发布未经核验的证据编号；(3) JSON 分支渲染时又丢弃逐条引用的行号。现状核查：`LinkResolver` 已能生成 `path:Lx-Ly` 标签与 `#Lx-Ly` anchor，但发布路径没有对**实际渲染产物**做引用核对；`code` / `list` 块携带 `evidence_ids` 时渲染器静默丢弃来源；显式 `--output-format markdown` 走独立分支且 `references / frontmatter / contract` 记 `not_run`、成功页可发布；生成协议/指纹未包含渲染引用契约版本，旧协议产物可能被 `update` 保留。
- **裁定**：A–H 全部采纳，作为本轮唯一发布约束；不延伸到 L4 评测、DocKind 规划器、性能、embedding、VS Code 插件。

### A. 唯一发布协议（不可绕过）

所有可发布页面（`generate` / `update` 的完整路径与增量路径）必须统一经过：

`PageJson 严格解析（含 P0-2 单图降级）→ 确定模板 → 系统渲染（frontmatter + resolver 引用）→ links / references / rendered-citation-audit / mermaid / frontmatter / contract 校验 → 发布`。

- 模型原始 Markdown 不得成为发布产物；不存在绕过引用/契约校验的发布分支。
- `validate_rendered_citations` 是发布前的硬门禁：失败页面扣留为既有 placeholder，不写正文、不写 IR 侧车，计入 `partial`，成功页 `references_checked = true`。
- 现有五类校验语义保持不变；审计失败项并入报告 `references` 类别（不新增报告类别，`not_run` 不包含已执行类别）。

### B. `--output-format markdown` 最终选择：拒绝（不再作为协议/逃生舱）

- **CLI**：`mw generate|update --output-format markdown` 在参数预检阶段拒绝，**exit 2**，错误信息包含：`Markdown 仅作为 PageJson 的渲染产物存在`，并提示使用默认 `--output-format json`。不得发起模型调用、不得写任何产物。
- **api:session / app**：`with_output_format("markdown")` 返回 `InvalidInput`；`generate` / `update` 入口对 `OutputFormat::Markdown` 在快照与模型调用前返回 `InvalidInput`（fail closed）。`process_page_output` 的 Markdown 分支删除，若被内部误调用则返回固定拒绝原因，永不进入发布事务。
- **兼容面**：保留公开枚举 `OutputFormat::Markdown` 与 `OutputFormat::parse("markdown")` / `protocol_version()` 以维持源码编译兼容与旧 state 识别（历史值 `markdown-fallback@1`）；任何新生成都不可能再产生 Markdown 协议状态。
- **测试迁移**：原以 `OutputFormat::Markdown` 驱动旧 Markdown 夹具的测试，全部迁移为 PageJson 夹具或改为断言拒绝/扣留；不得删除测试或弱化断言。使用 Markdown 的特殊行为测试（旧 `unsafe-markup` 修复、Markdown Mermaid 修复、Markdown fallback `not_run` 等）改写为 PageJson 等价安全/门禁断言（例如 PageJson 文本转义为惰性文本、非法 Mermaid 单图降级、旧 Markdown 模型输出被 `malformed-json` 扣留、`--output-format markdown` exit 2）。测试侧允许引入**仅存在于 `*_test.mbt` 的 PageJson 夹具适配器**（不进入产品代码、不改变生产协议），把旧测试脚本转换为满足契约的 PageJson；`src/eval` 夹具迁移到 PageJson。

### C. 渲染契约（所有 evidence-bearing block 必须有可见来源）

| block | 渲染形式（`evidence_ids` 非空时） |
|---|---|
| `claim` | `base + 行内引用`（多个引用以单空格分隔；fact/inference 前缀不变；无 evidence_id 的 inference 保留 `> 推断：`，不视为 evidence-bearing） |
| `callout` | `> 注意：文本[引用]`（行内，同 claim） |
| `mermaid` | 围栏 + 空行 + `**图表来源**：<引用列表>` |
| `table` | 表格 + 空行 + `**表格来源**：<引用列表>` |
| `citation` | `**来源**：<引用列表>` |
| `code` | 围栏 + 空行 + `**代码来源**：<引用列表>`（本轮新增） |
| `list` | 列表 + 空行 + `**列表来源**：<引用列表>`（本轮新增） |

- 每个引用 = `[path:Lstart-Lend](href)`：label 永远含 `path:Lstart-Lend`；`relative` href 为 `<prefix><path>#Lstart-Lend`；`remote` href 为 `<base>/<commit>/<path>#Lstart-Lend`；`none` 保留纯文本 `path:Lstart-Lend`（无 `](`）。
- 保留页首 `> **本文引用的文件**：…`（按路径去重）与每个 section 末尾 `**本节来源**：…`。
- 渲染产物中不得出现裸 evidence id（如 `path#L1-L2` 或池内 evidence id 文本）；代码围栏内为字面量，不按引用审计；模型文本由渲染器转义，不产生链接/HTML。
- 无 evidence 的 block（`heading`、`paragraph`、`toc` 及空 `evidence_ids` 的 block）不要求来源；fact claim 无证据仍由 references 校验阻断。
- `PageIr::render_body` / `RenderContext::render_page` 保留为不注入引用的低层诊断/测试渲染器（非发布路径）；发布路径只允许 `render_page_with_citations` 经审计后发布。

### D. 产物级引用审计（`core:document`，冻结签名）

```moonbit
pub fn validate_rendered_citations(
  page : PageIr,
  markdown : String,
  evidence_pool : Array[@model.Evidence],
  resolver : LinkResolver,
) -> ValidationReport
```

输入是**实际渲染产物** `markdown`（完整页面 Markdown），`page` 为模板化 IR，`evidence_pool` 为页面证据白名单，`resolver` 为与渲染一致的链接策略。纯函数、确定性、无 fs/网络/时钟/env。

新增 additive `ValidationCode`（全部 `Blocking`，`to_string()` 拼写冻结）：

| 构造子 | 字符串 | 触发条件（blocking） |
|---|---|---|
| `CitationMissing` | `citation_missing` | IR 中某 evidence 引用在渲染产物中没有对应引用；某个 evidence-bearing block 缺少可见来源；IR evidence id 不在证据池中无法核对 |
| `CitationLineMissing` | `citation_line_missing` | 引用标签或 href 缺少行号范围（`:Lx-Ly` / `#Lx-Ly`），如 `[path](../path)`、`[path:L1-L2](../path)`、`[path](../path#L1-L2)`；相对/remote 模式下仅有裸 label 而缺 anchor |
| `CitationMismatch` | `citation_mismatch` | 行号与证据不符、label 与 anchor 不一致、anchor 与证据不符、路径错配、resolver 无法产生的 href、无 IR 依据的伪造引用（含池内但未被 IR 引用的来源） |
| `CitationIdLeaked` | `citation_id_leaked` | 在非代码围栏、非合法链接目标、非 frontmatter 的渲染文本中出现裸 evidence id 或 `…#Lx-Ly` 形式 |

审计规则（实现可复用渲染器的转义/fence 助手，但期望 label/anchor 必须**直接由 evidence + resolver 推导**，不得与渲染器输出做同源互证而放过缺行号）：

1. **忽略**：frontmatter、围栏代码内容、普通导航链接（非 citation 形状且不是证据路径，如 `[Overview](overview/overview.md)`、`SUMMARY.md` 链接）、合法的页首/节末来源重复。
2. **期望集合**：对 IR 每个 `cited_evidence_ids()` 去重后的 id，用 `evidence_pool` 取证据并经 `resolver` 生成期望 label 与 href（`none` 无 href）；期望 label 恒为 `path:Lstart-Lend`，href 恒以 `#Lstart-Lend` 结尾（relative/remote）。
3. **逐 token 校验**：扫描实际 Markdown 的引用形状 token（链接 `[label](target)`；`none` 模式下的裸 `path:Lx-Ly`）。对每个 token：
   - 缺行号 → `citation_line_missing`；
   - 与任一期望完全一致（label 与 href/anchor 均匹配；`none` 仅 label 匹配）→ 有效；
   - 否则（错行号、错 anchor、label/anchor 不一致、错路径、伪造来源、resolver 之外 href）→ `citation_mismatch`；
   - 重复出现的有效引用合法（页首/节末/块级来源）。
4. **逐 block 可见性**：按 IR 顺序定位每个 evidence-bearing block 的渲染块（claim/callout 行内；mermaid/table/code/list 的原块后来源行；citation 的来源行），要求该块 `evidence_ids` 的每个 id 在对应位置都有引用 token：完全缺失 → `citation_missing`；有 token 但行号/anchor 错 → 由规则 3 报 `citation_line_missing` / `citation_mismatch`（不重复归为缺失）。
5. **全局覆盖**：每个 IR 引用在渲染产物中至少有对应期望引用（缺失 → `citation_missing`）；每个 citation 形状 token 都必须有 IR/证据池依据（无依据 → `citation_mismatch`）。
6. **裸 id**：对去除 frontmatter、围栏代码、合法链接目标后的文本，扫描池内/IR evidence id 字符串与 `#Lx-Ly` 模式；命中 → `citation_id_leaked`。
7. 输出确定性：errors 按“token 扫描顺序 → block 顺序”稳定追加，warnings 为空；`location` 使用稳定定位（如 `markdown:citation[<label>]`、`blocks[i].evidence_ids[j]`），`detail` 指出期望 `path:Lstart-Lend` 与实际引用/缺行号/裸 id 类别，不回声模型正文。

审计**不替代** `validate_references`：二者都必须在发布门禁执行（references 管 fact 证据、白名单、来源数；审计管实际渲染产物的逐条可见来源、行号/anchor 与裸 id）。

### E. 生成/更新门禁 fail closed

- `process_page_output`：模板化 IR → `render_page_with_citations` → Mermaid 修复/降级（既有语义）→ 对**最终** Markdown 执行 `validate_rendered_citations`，并入 `validation_ok`；审计错误与既有校验一起收集到 `validation_items`（`references` 类别）；审计失败时按既有机制扣留为 `failed_validation_page`（占位、warning、保留 items、不发布正文、不写 IR 侧车）。
- `GeneratedPage.references_checked = true`（进入渲染后校验的 PageJson 成功页与 validation-failed 扣留页均真实执行；预渲染扣留页为 `false`，整批未执行时如实记入 `not_run`）；成功页与报告不得出现 `references / frontmatter / contract` 的 `not_run`。
- `update` 完整路径与 `update_incremental` 增量路径共用 `process_page_output` 与同一门禁；扣留语义一致。

### F. `mw validate --strict` 复跑同一审计

- `api:session` 新增 additive accessor：对带可解析 IR 侧车的内容页，用 `.moonwiki/ir/` 侧车 + 重建的 snapshot/evidence 组装 resolver（`relative` 用与生成相同的 `relative_source_prefix(out_depth, page_dir_depth)`；页面仅含裸 label 时用 `none`；混合按 `relative`；remote 链接 CLI 无法重建 base/commit，fail closed 报告）并调用 `validate_rendered_citations`；返回 `ValidationReport` 错误摘要（含 `citation_*` code、location、detail）。
- CLI：对每个有 IR 侧车的内容页执行审计；默认 `validate` 与 `--strict` 均接入（失败即 exit 6，诊断 `error: citation: <page>: ...`），`--strict` 额外保持现有 warnings/unverified/frontmatter/contract 规则；成功页 exit 0。
- 诊断/汇总接入新 ValidationCode：`api/session.validation_code_category` 将 4 个 `citation_*` 映射为 `citation`；审计项同时进入发布报告 references 类别（code 保留 `citation_*`）。

### G. 引用渲染契约版本进入协议/指纹；旧 state 不得静默保留

- 新增 `citation_render_contract_version = "citation-render@1"`；`page_protocol_version` 改为 `"page-json@1+citation-render@1"`（`page-json@1` 保留为 schema 版本语义），并写入 `generation_policy_hash`、`page_generation_fingerprint(_for)`、`state.prompt_version`。
- 旧 state（`prompt_version` 为 `page-json@1` / `markdown-fallback@1`）在新协议下：所有页面的当前 fingerprint 与旧记录不同 → 非人工修改页自动失效并重生成；不得 `no_change` 静默跳过。
- **人工修改的旧协议页**：CLI `generate` / `update` 持久化路径检测 `state.prompt_version != workspace_state_prompt_version`；若存在将被保留的人工修改页且未传 `--force`，返回明确错误（exit 2）要求 `mw update --force`（`generate` 同规则），不得静默保留旧协议产物；传 `--force` 时按新协议重生成。无人工修改时明确告警并自动重生成。
- state schema v1 不变，旧 state 仍可解析以支持升级路径；新 state 只写新协议 token。

### H. 版本、文档与发布候选

- 版本 bump 到 **0.1.5**：`moon.mod` 与 `src/cli/commands.mbt` 的 `CLI_VERSION` 同步；所有测试/文档中的版本字面量同步（`tool_version` 断言等）。
- 更新 `docs/wiki-generation-design.md` §4.1/§4.3/§5.1/§5.3、`docs/project-status.md`、`README.md`、`docs/development-guide.md`（仅测试数与门禁命令漂移）；删除“`--output-format markdown` 不核验引用”的旧表述；状态如实记录验证与 `unverified`。
- 准备 release 候选（本地 `scripts/release.mbtx` 校验）与 300–500 字黑客松补充材料草稿，逐条对应驳回三点；**不执行** `moon publish` / GitHub Release 上传，等待用户授权（后续经用户显式授权，已于 2026-12-16 执行 0.1.5 `moon publish`；三平台 release 构建/自检 dry run 已通过（run 49795075522，`publish` 跳过），GitHub Release/标签尚未上传）。

### 写域与工作包（单写者）

| WP | 内容 | 写域 | 备注 |
|---|---|---|---|
| WP0 | 本 ADR | `docs/decisions.md` | Lead，先行提交 |
| WP1 | 渲染契约 + 审计 + ValidationCode + L0 测试 | `src/core/document/**` | 不改 app/api/cli/docs |
| WP2 | 发布门禁、Markdown 拒绝、审计并入报告、协议/指纹、update 门禁、app 测试（含旧夹具迁移） | `src/app/usecases/{generate,update,dto}.mbt` 与其测试文件（`generate_test/update_test/page_id_test/facades_test/report_budget_test/synthesis_test/retry_test`） | 不改 core/cli/api/docs |
| WP3 | strict validate 审计、CLI/session、`--output-format` 拒绝、旧 state `--force` 门、CLI/api 测试（含旧夹具迁移）、eval 夹具迁移 | `src/app/usecases/validate.mbt`、`src/api/session/**`、`src/cli/**`、`src/eval/**` 测试/夹具 | 不改 core/document、generate/update；`moon.mod`/`commands.mbt` 版本号行留给 WP5 |
| WP4 | 离线验收夹具 + 端到端回归 + README 30 秒 demo 输入 | `scripts/testdata/citation_acceptance/**`、`src/app/usecases/citation_acceptance_test.mbt` | 新夹具与端到端测试，不改其他源码/断言 |
| WP5 | ADR 落地结论、设计/状态/README 文档、版本 0.1.5、release 候选、补充材料草稿 | `README.md`、`docs/{decisions,wiki-generation-design,project-status,development-guide}.md`、`moon.mod`、`src/cli/commands.mbt` 版本行、版本字面量同步 | 代码与测试合并、Reviewer PASS 后执行；不改产品逻辑/冻结文档 |
| WP6 | 独立只读评审 | 只读（可写 `review.md` 于临时目录，不入库） | FAIL 阻止合并/收尾 |

### 验收矩阵映射（AC1–AC9）

| AC | 验收点 | 主要证据 |
|---|---|---|
| AC1 | 默认 `generate` 成功页每条 claim 有 `[path:Lx-Ly](...#Lx-Ly)`，无裸 evidence id | WP1 L0 渲染/审计测试；WP4 端到端夹具断言；WP2 门禁测试 |
| AC2 | `--output-format markdown` 不能发布未校验页；成功页无 `references/frontmatter/contract` `not_run` | WP3 CLI exit 2 测试；WP2 拒绝/无 Markdown 分支测试 + 报告 `not_run:[]` 断言 |
| AC3 | relative/remote/none 三模式标签都有行号，none 保留纯文本 | WP1 三模式 L0 渲染 + 审计测试 |
| AC4 | 渲染后审计拒绝缺行号/错配/anchor 错配/引用缺失/裸 evidence id/伪造引用 | WP1 负例测试（4 个新 code）；WP4 篡改端到端 |
| AC5 | `mw validate --strict` 对上述失败 exit 6、正常页 exit 0 | WP3 strict 集成测试（篡改 label/anchor/删引用）；WP4 端到端 |
| AC6 | 旧协议产物不会被 `update` 静默保留 | WP2 fingerprint/protocol 测试；WP3 旧 state 升级/`--force` 测试；WP4 e2e |
| AC7 | 新增与原测试全过、gate PASS、依赖审计 0 violations | 最终 `moon run scripts/gate.mbtx`（隔离 TEMP）+ `audit_deps`；WP6 复核无删测试/弱化断言 |
| AC8 | 文档不再宣称/保留未核验 Markdown 分支，状态如实更新 | WP5 文档 diff；WP6 逐条核对 |
| AC9 | 离线可复现 demo + 输出片段；未验证项如实标注 | WP4 夹具+复现命令；WP5 README/状态/补充材料；WP6 复核 |

### 不做什么

不做 L4 评测基准、DocKind 规划器扩展、性能优化、embedding、VS Code 插件、MCP；不修改冻结文档 `docs/product-spec.md`、`docs/system-architecture.md`、`docs/moonwiki-application.md`；不改 `api:spi@v2`；不 `moon publish` / 不创建 GitHub Release。

### 实现结论（2026-12-16）

**最终选择（全部落地，无回退）**

- **唯一发布协议**：PageJson 严格解析（含 P0-2 单图降级）→ 模板 → 系统渲染（frontmatter + resolver 引用）→ links / references / 渲染引用审计 / mermaid / frontmatter / contract → 发布。`--output-format markdown` 已退役：`OutputFormat::Markdown` 枚举、`OutputFormat::parse("markdown")` 与历史 token `markdown-fallback@1` 仅保留用于源码兼容与旧 state 识别；CLI `generate` / `update` 在真实入口预检阶段以 **exit 2** 拒绝（错误信息含「Markdown 仅作为 PageJson 的渲染产物存在」并提示 `--output-format json`），不发起模型调用、不写产物；`api:session` 的 `with_output_format` 与 app `generate` / `update` 入口 fail closed，`process_page_output` 的 Markdown 分支已删除（内部误调用返回固定原因 `markdown-protocol-retired`）。
- **渲染契约**：`claim` / `callout` 行内引用；`mermaid` / `table` / `code` / `list` 原块后分别输出 `**图表来源**` / `**表格来源**` / `**代码来源**` / `**列表来源**`；`citation` 输出 `**来源**`；保留页首 `**本文引用的文件**` 与节末 `**本节来源**`。标签恒为 `path:Lstart-Lend`，relative/remote href 恒以 `#Lstart-Lend` 结尾，none 保留纯文本；`PageIr::render_body` / `RenderContext::render_page` 仅作低层诊断/测试渲染器，不进入发布路径。
- **产物级审计**：`validate_rendered_citations(page, markdown, evidence_pool, resolver)` 冻结签名落地于 `src/core/document/rendered_citations.mbt`；期望 label/anchor 由 `evidence_pool` 证据坐标独立推导、href 由 `resolver` 推导，不信任渲染器输出；逐 token、逐 block、全局覆盖与泄漏扫描；忽略 frontmatter、围栏代码内容、普通导航链接与合法重复引用。新增 4 个 `Blocking` 的 `ValidationCode`：`citation_missing` / `citation_line_missing` / `citation_mismatch` / `citation_id_leaked`（`to_string()` 拼写冻结）；审计错误并入报告 `references` 类别，不新增报告类别。
- **生成/更新门禁**：审计在 Mermaid 修复/降级之后对**最终** Markdown 执行，并入 `validation_ok`；失败页按既有机制扣留（占位、warning、保留 `validation_items`、不发布正文、不写 IR 侧车），计入 `partial`；进入渲染后校验的成功/validation-failed 扣留页 `references_checked = true`（预渲染扣留页为 `false`），成功页与报告不出现 `references / frontmatter / contract` 的 `not_run`。`update` 完整路径、增量路径与 `update_incremental` 共用 `process_page_output`；扣留页统一记为 `failed` 并写入 `failed` outcome（不再落到 `pending`）。
- **`mw validate`**：默认与 `--strict` 均对带可解析 IR 侧车的内容页复跑同一审计；失败 exit 6，stderr 输出 `error: citation: <page>: <code> at <location>: <detail>`，计入 `error_pages`，JSON 汇总 `is_ok: false`。`api:session` 新增 additive accessor（含 `rendered_citation_errors_for_page`）；`validation_code_category` 将 4 个 `citation_*` 映射为 `citation`。
- **协议/指纹与旧 state**：新增 `citation_render_contract_version = "citation-render@1"`；`page_protocol_version = "page-json@1+citation-render@1"`，写入 `generation_policy_hash`、页面 generation fingerprint 与 `state.prompt_version`。旧 state（`page-json@1` / `markdown-fallback@1`）下所有页面指纹失效：非人工修改页自动重生成并告警；人工修改的旧协议页在 `generate` / `update` 持久化路径未传 `--force` 时 exit 2（模型 0 调用、人工内容与旧 state 原样保留），传 `--force` 后按新协议重生成。state schema v1 不变。
- **版本**：`moon.mod` 与 `src/cli/commands.mbt` 的 `CLI_VERSION` = **0.1.5**；已于 2026-12-16 发布到 mooncakes（`moon publish` `Server status: 200 OK`；registry 200 OK，version `0.1.5`、PUBLIC、checksum `c094c534136176ee7b240376744fa0179d6258aabede3336739966e9d0479f7a`；`moon install ...@0.1.5` 验证通过）。`0.1.4` 为上一发布版本；三平台 release 构建/自检已通过 `workflow_dispatch` dry run（run 49795075522，`publish` 跳过）；GitHub Release 附件/标签尚未上传（推送 `v*` tag 会自动发布）。

**Lead 裁决（2026-12-16，实现期补充）**

- 审计**忽略**“证据池内但未被 IR 引用的无行号裸路径链接”（例如 `[src/c.mbt](src/c.mbt)`）：它不构成引用形状，按普通导航链接处理；但带 `:L` 或 `#L` 的伪造引用（包括池内未 IR 引用的 `path:L1-L2` / `#L1-L2`）仍判 `citation_mismatch`；若用这种链接替换 IR 要求的真实引用，则对应 block 可见性与全局覆盖判 `citation_missing`。
- CLI `--output-format markdown` 在**真实入口预检阶段**拒绝（WP3 follow-up：`src/cli/assembly.mbt` + `src/cli/citation_strict_test.mbt`），不再依赖持久化层/API 边界兜底；仍保持 exit 2、模型 0 调用、无产物。
- 旧协议升级门禁按 §G 原文执行：`generate` 与 `update` 同规则（人工修改且无 `--force` 即 exit 2）；无人工修改时告警并全量重生成。

**落地文件与提交范围**

- WP0：`00e51f1`（本 ADR）。
- WP1：`7b4224d`（merge `6c67283`）：`src/core/document/{render,rendered_citations,validation,output_format}.mbt`、3 个审计测试文件（约 1,389 行 L0 用例）与 `.mbti`；`rendered_citations.mbt` 2,491 行。
- WP2：`6607911` + follow-up `6a847c9`（merges `b639804`、`521fa86`）：`src/app/usecases/{generate,update,dto}.mbt`、`publish_gate_test.mbt` 等；WP2b `09ec651`（merge `718f986`）迁移 app 旧 Markdown 夹具。
- WP3：`8344e43`（merge `eee652d`）：`src/api/session/{accessors,state}.mbt`、`src/cli/{commands,persist,args}.mbt`、`citation_audit_test.mbt`、`citation_strict_test.mbt`；WP3b `8aab093`（merge `69191a0`）迁移 CLI/api/session 夹具；WP3c `9a3dd35`（merge `e3355d6`）迁移 `src/eval/{fixture,recording}.mbt` 与 eval 夹具/回放；注释清理 `d637b29`；WP3 follow-up（CLI 真实入口 markdown 预检，`src/cli/assembly.mbt` + `citation_strict_test.mbt`）`4a8b95f`（merge `96c5aee`）。
- WP4：`98f3c7c`、`656d1b9`、`28144df`、`e73a0a0`（merges `92e661d`、`6f90e85`）：`scripts/testdata/citation_acceptance/**`、`src/app/usecases/citation_acceptance_test.mbt`、`src/cli/citation_acceptance_test.mbt`。
- WP5：`ad59006`（文档、版本 0.1.5、release 候选记录、黑客松补充材料）+ docs-only follow-ups `53f0ed2`（ADR 统计修正）、`664e61d`（release 摘要随重建变化说明）、最终文档勘误提交与 `e33023f`（把补充材料并入 `project-status.md` §4 并删除独立草稿；0.1.5 发布时工作树）；0.1.5 mooncakes 发布后的状态更新见 git log。截至 `d637b29`（WP3b 合并 + 注释清理），ADR-010 实现 + 测试迁移累计 61 个文件（+14,919/−1,201，不含 WP5 与 WP3 follow-up）；含 WP3 follow-up（`96c5aee`）为 62 个文件（+15,070/−1,201）。

**验证证据（离线，2026-12-16）**

- 门禁（隔离 TEMP）：`moon fmt --check` PASS、`moon check --deny-warn` PASS（仅既有包结构提示）、`moon test` **1787 passed / 0 failed**、`moon run scripts/gate.mbtx` **PASS**、`moon run scripts/audit_deps.mbtx` **24 packages / 0 violations**。
- 验收夹具：`moon test -p src/app/usecases -f "*citation acceptance*" --no-parallelize` → **11 passed**；`moon test -p src/cli -f "*citation acceptance*" --no-parallelize` → **8 passed**；`expected/overview.md` 96 行 / 6,238 字节，默认 generate 页面逐字节复现；干净页 strict/普通 validate 均 exit 0；`not_run: []`。
- 审计负例：label 行号错配 / anchor 错配 / 池内未 IR 引用的带行号伪造引用 → `citation_mismatch`；label 缺行号 → `citation_line_missing`；删 claim 引用、删全部引用、以池内未 IR 引用无行号裸路径或不同路径 token 替换真实引用 → `citation_missing`（同路径带行号伪造替换仅报 `citation_mismatch`，仍阻断）；正文裸 evidence id 或 `#Lx-Ly` → `citation_id_leaked`；CLI 6 类“links/references/contract 仍通过、仅渲染审计拒绝”的篡改与 anchor 篡改在 strict 与普通 validate 均 exit 6 且输出 `error: citation:`。
- 协议/状态：`--output-format markdown` 在 generate/update 均 exit 2、模型 0 调用、无产物；旧协议 state 无人工修改时 update/generate 自动重生成并写新 token；人工修改旧协议页未 `--force` 时 exit 2、内容保留，`--force` 后重生成；审计失败页（含 `update_incremental`）扣留并记 `failed` outcome。
- 发布候选与 mooncakes 发布（0.1.5 已发布）：`moon run scripts/release.mbtx -- all` PASS → 归档 `mw-0.1.5-windows-x86_64.zip`（1,126,923 字节；`SHA256SUMS` 摘要：WP5 首次构建 `c4ad45bf81d7e0c89ca6b231ae9ff0617f88c0d6929a406dcd5572d5edc7b14f`、整合后主工作区重跑 `ebc2e41268c059092ee10232a21b073f3e13898e54939a799c915bef8f8e84a6`；zip 含构建时间戳，归档大小与摘要均可能随重建略有变化（另一次独立重建为 1,126,924 字节、摘要 `c68de96673a12f465bb5421325cd53cc4be5f5a0f1e4adaee598bef6d859202c`），以实际产物与 `SHA256SUMS` 为准），自检解压后 `mw version` 输出 `moonwiki 0.1.5`、fixture 离线 `generate --dry-run --json` 通过（`plan_total=2`、未写 fixture）。0.1.5 已通过 `moon publish` 发布到 mooncakes（2026-12-16，`Server status: 200 OK`；registry 200 OK，version 0.1.5、PUBLIC、checksum `c094c534136176ee7b240376744fa0179d6258aabede3336739966e9d0479f7a`）；`moon install hnlyxiaobing/moonwiki/src/mw@0.1.5` 安装验证 `moonwiki 0.1.5`；三平台 release 构建/自检已通过 `workflow_dispatch` dry run（run 49795075522，`publish` 跳过）；GitHub Release/标签尚未上传（推送 `v*` tag 会自动发布）。详见 [project-status.md](project-status.md) §4。
- 测试迁移：WP2b/WP3b/WP3c 将旧 Markdown 夹具迁移为 PageJson 或“拒绝/扣留”断言；PageJson 测试适配器仅存在于 `*_test.mbt`，不进入产品代码；WP6 复核无删测试/弱化断言。旧 `unsafe-markup` 修复、Markdown Mermaid 修复、Markdown fallback `not_run` 等断言改写为 PageJson 等价安全/门禁断言（文本转义为惰性文本、非法 Mermaid 单图降级、旧 Markdown 模型输出被 `malformed-json` 扣留、`--output-format markdown` exit 2）。

**取代与边界**

- 本裁决**取代 ADR-003 中“显式 Markdown 逃生舱（强制 warning + references/frontmatter/contract 记 not_run）”条款**；ADR-003 的其余裁定（默认 PageJson、五类校验与扣留、strict 契约、来源阈值不降低）继续有效。ADR-009（占位检测、P0-2 单图降级）继续有效。
- 已知边界：CLI `mw validate` 因 state schema v1 未记录 `--source-links` 原始策略，按页面形状推断 resolver（仅裸 label → `none`；含引用链接 → `relative`；remote 或混合形状 fail closed 记 mismatch）；`--source-links remote` 在 CLI 仍因缺少 commit/base 被拒（API 层可用）；审计不单独强制页首/节末来源行存在（只强制逐 block 可见来源与全局覆盖）；正文（非围栏、非 frontmatter、非合法链接目标）出现 `#L<digit>` 形状文本会触发 `citation_id_leaked`；手工修改页面若删改引用，`validate --strict` 与普通 `validate` 可能报 `citation_missing` 等（需保留有效引用或重新生成）；审计性能/超大页面未基准；测试夹具适配器补齐契约不代表真实模型通过率。
- 仍为 `unverified`：真实模型在 PageJson + 渲染引用审计契约下的契约通过率、审计通过率、行号准确率、成本与延迟；remote 产物 `validate` 的真实链路；三平台 0.1.5 release CI 与 GitHub Release 附件；macOS arm64 本地复核；审计性能与大规模页面。完整清单见 [project-status.md](project-status.md) §6。

## ADR-011：提示词声明页内契约与扣留诊断（v0.1.6）

### 背景

2026-12-16 首次用真实 provider（deepseek-chat）对默认 PageJson 协议运行 `mw generate`，结果整批 0 成功页，唯一终端输出是 `error: spi: provider error: src/core/retrieval: model output withheld (validation-failed)`；不落 report，无法知道命中了哪条门禁。代码级根因有两个：

1. **契约不可见**：`DocKind` 的必需 H2 章节与顺序、`补充说明` 附录容器、必需章节字数下限、来源数与图证据要求全部由系统模板与 `validate_page_contract` 强制执行，但请求只下发 PageIr schema，从未在提示词中声明这些规则。模型自造章节被 `apply_page_template` 整体迁入附录，必需章节只剩 `待补充：…` 占位且占位/附录都不计字数，`contract_too_short` 对每个 Module/Architecture 页必然命中；离线 self-run 假模型写死规范章节，掩盖了该信息缺口。
2. **扣留不可诊断**：`validation-failed` warning 只有固定标签；整批全失败时 `generate`/CLI 以最后一条 warning 作为 provider error detail，且 `validation_items` 只留在内存对象中（`return Err` 早于 report/发布），终端看不到 code。

### 裁定

- **提示词声明契约**：`build_model_request` 在用户消息中由 `page_contract_prompt` 声明当前 `DocKind` 的页内契约（H1/TOC 由系统注入、必需 H2 及固定顺序、额外内容只进末尾 `补充说明` 的 H3、必需章节字数下限、Mermaid 必须带 evidence_id、证据含 ≥5 个不同路径时至少引用 5 个不同源文件）。契约必须在提示词中可见，门禁才具备可达性；不降低任何既有 blocking 阈值、不修改冻结文档。
- **扣留诊断**：`validation-failed` warning 追加 `[<category>:<code> x<count>]`（首个 blocking 项，按 links → references → mermaid → frontmatter → contract 收集顺序），只含稳定分类/code/计数，不含模型正文、路径或行号；`generate` 与 `update`（完整/增量）共用。占位 Markdown `<!-- generation failed: output withheld: validation-failed -->` 与原 warning 子串保持不变，报告与状态语义不变。
- **版本**：`moon.mod` / `CLI_VERSION` = **0.1.6**，已作为补丁版本发布到 mooncakes（2026-12-16，`Server status: 200 OK`；registry 200 OK，version `0.1.6`、PUBLIC、checksum `1bc215d0a20fe50d0ab8bd9e33c51c0b3392851d6e346dd4177d4b90c45bff92`；`moon install ...@0.1.6` 验证 `moonwiki 0.1.6`）；`0.1.5` 保持为 ADR-010 引用契约版本。

### 影响与证据

- 离线：新增 2 项回归（提示词声明契约、扣留 warning 携带 blocking code），`moon test` **1789 passed / 0 failed**、`moon run scripts/gate.mbtx` **PASS**、依赖审计 24 packages / 0 violations。
- 真实链路（deepseek-chat，2026-12-16）：25 页计划下 11 个 package 页落盘并通过 links/references（含审计）/mermaid/frontmatter/contract；6 页扣留并带诊断后缀（`malformed-json`×3、`[references:citation_id_leaked x1]`×2、`[contract:contract_too_short x1]`×1）；8 页因预算上限未尝试（`cost_capped`）。修复前该仓库整批 0 成功页。
- 设计细节同步见 [wiki-generation-design.md](wiki-generation-design.md) §4.1/§5.1；状态与残余失败模式见 [project-status.md](project-status.md) §4/§5/§6。

### 边界与未验证

- `malformed-json` 尚未区分“真实非法 JSON”与“单次输出上限截断”：请求不发送 `max_tokens`，provider 默认上限生效，适配器声明的 caps 仍为保守占位值；截断诊断与按页面契约设置可配置输出预算是下一步（见 project-status §7）。
- `citation_id_leaked`、`contract_too_short` 在真实模型上仍会偶发；全量 25 页真实通过率、重复运行稳定性与审计误报/漏报率仍为 `unverified`。
- 提示词文本变更不进入 `prompt_version`/`generation_policy_hash`：已存在工作区不会因本版本自动失效旧页（`generate` 全量重生成不受影响）；如需强制统一，使用 `mw update --force` 或重建 state。


## ADR-012：P0 收敛——截断诊断与单页输出预算、空壳页拦截、规划器 DocKind 补齐与 L4 基准

- **日期**：2026-12-17
- **状态**：已采纳（本轮实现）
- **背景**：v0.1.6 真实 provider 运行（deepseek-chat，25 页计划）暴露三类残余扣留：`malformed-json`×3（疑为单次输出上限截断，但请求未发送 `max_tokens`，无法与真实非法 JSON 区分）、`citation_id_leaked`×2（模型正文自带行号形状文本）、`contract_too_short`×1（`src/mw` 这类小证据作用域）。同时 L4 基准、10 种未规划 DocKind、根清单 Architecture 与“章节齐全但大段待补充”的空壳页仍无量化门禁。本 ADR 裁决这 4 个 P0（对应任务书 P0-1～P0-4），不修改 `api:spi@v2`、不修改冻结文档、不调用真实模型。

### A. `malformed-json` 截断诊断与单页输出预算（P0-1.1）

- **单页输出预算**：新增纯函数 `core/document.page_output_token_budget(doc_kind, evidence_chars)`：按 `DocKind` 基线（Overview 3000、Architecture 8000、Module 5000、Layer 3500、Flow/Api 3000、Testing/Ops 2500、Config 2000、Glossary/Faq/Coverage 1500、Index 1000）加上 `evidence_chars / 8`，再夹到 `[1024, 16384]`。`GenerateOptions.max_output_tokens`（additive，默认 `0` = 自动）可覆盖；CLI 新增 `--max-output-tokens <n>`，显式值同样夹到 `[256, 16384]`，非法值 exit 2。请求构建时**自动派生**值再与注入的 `ModelCapabilities.max_output_tokens` 取 `min`（`>0` 时视为 provider 硬上限，`0` 表示未声明），避免大证据页派生 16384 触发 provider 400；provider 上限低于产品下限时派生值仍以 provider 为准。显式 `--max-output-tokens` 属可信 CLI 输入（运维断言该部署模型的实际输出上限），只夹到产品上限 `[256, 16384]`，不因保守声明的 capability 占位值被静默降级。请求写入 `ModelRequest.max_output_tokens`，不修改冻结 SPI。
- **provider 上限的风险与真实复跑清单**：CLI/api 装配未声明具体模型能力时使用保守占位 `max_output_tokens=2048`（“对任何 OpenAI 兼容端点都安全”，不是模型真值），因此**未显式覆盖**的真实运行其自动预算有效上限为 2048，可能出现更多 `truncated-output`。真实复跑必须：①显式传 `--max-output-tokens`（建议 8192，按已部署模型上限调整）；②记录 `truncated-output` / `malformed-json` 计数、HTTP 400 次数与页面字数分布；③若 400 仍出现，说明显式值超过该模型真实上限，按实际值下调。长期方案（把真实模型输出上限做成可信配置项）不在本轮范围，已记入 `docs/project-status.md` §5/§6 `unverified`。
- **截断与非法 JSON 可区分**：`Ok(resp)` 分支先读 `resp.finish_reason()`。`FinishReason::Length` 一律扣留，reason 固定为 additive 的 **`truncated-output`**（不再落入 `malformed-json`）；非截断的解析失败仍是既有 **`malformed-json`**。两者都写占位、不发布正文、不写 IR 侧车；占位模板与 `model output withheld (<reason>)` 语义不变。`ContentFilter` / `Other` 走既有 `malformed-json`（不新增分支）。
- **预算不变**：仍在每次尝试前 `BudgetLedger.reserve`、结束 `settle`/`cancel`；本项只改请求参数与扣留分类，不改变预留/结算口径。
- **测试**：Stop + 非法 JSON → `malformed-json`；Length + 截断 JSON → `truncated-output`；请求确实携带计算后的 `max_output_tokens`（含显式覆盖与上限夹取）；预算预留/结算次数不变。

### B. `citation_id_leaked` 提示词硬约束（P0-1.2）

- 在页面生成用户提示词中显式禁止：正文出现裸 evidence id、`#L12-L18` / `#Lx-Ly` 行号形状文本、`path:L1-L2` 形状引用文本；行号只能用自然语言描述（如“第 12 至 18 行”）。提示词明确“引用由系统按 evidence_id 注入”。
- **不削弱 ADR-010 审计**：`validate_rendered_citations` 仍按明文扫描，4 个 `citation_*` Blocking code 与忽略/期望规则全部不变；不做渲染层反斜杠转义豁免，也不新增“中和行号文本”的渲染分支（避免审计同源互证）。本轮只做提示词约束 + 测试断言。
- **测试**：提示词包含三类禁止项与自然语言行号要求；既有审计负例（尤其 `citation_id_leaked`）保持不变。

### C. 小证据作用域字数口径（P0-1.3）

- 新增 `DocKind::min_chars_for_available_sources(available_sources)`：`available_sources >= 5` 或未知（负数）时返回原 `min_chars()`（大作用域阈值不降低）；`0 <= available_sources < 5` 时返回 `max(min_chars() * available_sources / 5, min(min_chars(), 240))`。`available_sources` 用页面证据池去重源数（生成侧 `evidence_distinct_source_count`；strict 侧 `contract_available_sources`），禁止伪造证据。
- `validate_page_contract` 统一使用该有效下限；生成侧与 `mw validate --strict` 共用同一函数，不出现“生成通过、validate 失败”。**小作用域来源豁免只记录 `SourceExemption`，不再产出 `sources_waived` warning**：该 warning 对任何小包都不可避免，而 strict 把 warning 当失败，会造成生成通过、strict 拒绝的矛盾；引用白名单/行号/审计规则不变。
- 页面提示词声明**实际生效**的字数下限（按同一函数与同一可用源数计算），不再固定提示 4000。
- **测试**：小作用域（1 个可用源）Module 页 800 字左右通过、正常作用域（≥5 源）同页仍被 `contract_too_short` 阻断；提示词数字与门禁数字一致。

### D. 空壳页拦截：占位占比与逐章最低内容（P0-4）

- **计数口径**（与现有一致）：只统计必需章节文本；剔除 H1 / TOC / 前言 / `补充说明` 附录 / frontmatter / 占位段落；Unicode 标量值计数。
- **新增 Blocking code（additive，拼写冻结）**：
  - `contract_placeholder_ratio`：必需章节内占位段落字符数 / （必需章节正文 + 占位字符）> **25%**；
  - `contract_section_too_short`：任一必需章节的去占位字符数 < `max(40, min_chars_for_available_sources() / (必需章节数 * 4))`。
- 既有 `contract_placeholder_sections` **warning 保留**（名称、detail 形状不变），新 code 只增加阻断，不重命名/删除旧诊断。
- **门禁**：默认 `generate` / `update` 的发布门禁扣留违反新阈值的页面，warning 继续携带 `[<category>:<code> x<count>]`；`mw validate --strict` 失败（exit 6，`error: contract:`）；普通 `mw validate` 维持既有“契约只在 strict 执行”的语义（ADR-009），但默认生成流程不再放出空壳页。
- 提示词同步声明有效整体字数下限、逐章最低字数与占位限制。
- **测试**：占位超限扣留、逐章过短扣留、正常页通过、strict exit 6、旧 warning 仍可见（扣留页保留 `validation_items`）。因行为变化需要把“占位页成功发布”的旧断言改为“扣留 + 保留 warning/新 code”，属规格裁决，不是弱化断言。

### E. 规划器 DocKind 补齐与根清单 Architecture（P0-3）

- **一包一页不变**：本轮不引入“同一 package_root 多页”，避免 page_id / DAG node / 证据作用域 / state 身份冲突。10 种新增 DocKind 通过**确定性信号替换或新增页面**达成：
  - **包页特化**（仍一包一页，优先级从高到低）：根包 → `Overview`；架构种子（含工作区成员）→ `Architecture`；拥有 ≥2 个直接子包根的聚合包 → `Layer`；有识别入口点的包 → `Flow`；包路径含 `api`/`apis`/`sdk`/`interface(s)` 段 → `Api`；其余 → `Module`。
  - **文档信号页**（每种最多 1 页，按字典序取首个合格路径）：`Config`（`config/`/`configs/`/`.config/` 下的文件或配置文件名）、`Ops`（`Dockerfile`/`Makefile`/`docker-compose.*` 或 `deploy/`/`ops/`/`infra/`）、`Testing`（`tests/`/`test/` 目录或测试文件名）、`Glossary`（`glossary.md`）、`Faq`（`faq.md`）、`Coverage`（`coverage.md`/`coverage.json` 或 `coverage/`）、`Index`（`INDEX.md` 或 `docs/index.md`）。这些页的 `package_root` 取信号文件/目录路径本身（证据作用域只覆盖该路径），树 ID 为 `<kind-root>/<slug>`，与 `doc_kind_for_tree_path` 的 `config/ops/testing/glossary/faq/coverage/index` 根一致；role 用 `classify_path_role`，不计入 `package_visibility`。
- **优先级与预算**：文档信号页优先级 6–12（低于现有 1–5），排序稳定；页数硬上限 30 与 auto 档位语义不变，预算收缩时优先丢弃信号页，普通仓库默认计划不因新增信号页挤掉包页。
- **`package_visibility` 语义不变**：只统计包身份页（Overview/Architecture/Module/Layer/Flow/Api）；新增的文档信号页不参与，避免可见率被虚增。
- **根清单 Architecture 裁决**：**仍不为根清单仓库的根包额外产出独立 Architecture 页**。理由：根包已有唯一身份页 `Overview`（树路径 `overview` → `DocKind::Overview`），同一 `package_root` 再产出 Architecture 会破坏“一包一页”、DAG node id、state page id 与证据作用域唯一性；强行实现需要改页面身份模型，超出本轮风险边界。替代路径：根清单仓库若声明工作区成员/架构种子包，该包产出 `Architecture`（本轮补 fixture 证明）；根 Overview 仍通过两阶段合成吸收模块摘要与依赖边。`doc_tree_warnings` 的现有提示保留。
- **夹具与测试**：新增规划器单测覆盖 10 种 DocKind 的触发/优先级/树 ID/`doc_kind_for_tree_path` 一致性；新增端到端 fixture（core 规划 + app 生成 + `mw validate --strict`）证明 13 种 DocKind 可达；既有 `src/eval` 两页假设与 `scripts/testdata/citation_acceptance/` 逐字节期望逐一核对（本 ADR 的触发信号不命中这些夹具；若命中则更新期望并在评审记录说明理由，不删测试/不弱化断言）。

### F. L4 基准与质量门槛（P0-2）

- **固定基准清单**：`scripts/testdata/l4_benchmark/manifest.json` 记录 3 个固定基准（本仓库 + 2 个外部仓库）× 固定 commit × 固定模型配置 × 生成命令 × 期望指标；不含任何凭据。外部仓库在离线环境不可获取时标记 `unverified`，不编造基线。
- **离线 runner**：`src/eval` 新增 `--mode bench`（默认离线，使用现有 Fake/Replay/固定快照，不联网、不调用真实模型），输出稳定 JSON 指标：页面契约通过率、渲染引用审计通过率、引用行号准确率、rubric 质量分、断言支持度、占位段落占比、token/成本/耗时；真实 provider 模式下耗时/成本标记为非确定性字段。同输入重复运行指标逐字节一致。
- **质量门禁**：阈值（`scripts/testdata/l4_benchmark/thresholds.json`）接入 `scripts/gate.mbtx` 的离线 `bench` 步骤；不达阈值 gate FAIL。真实模型基准运行是授权后的独立步骤，不进入 `moon test` / 默认 gate 的真实网络路径。
- **同口径对比与人工抽样**：提供 `scripts/testdata/l4_benchmark/repowiki_compare.json` 与 `manual_sampling_template.json` 作为记录格式/入口；无授权/无数据时在 `docs/project-status.md` 标 `unverified`。

### G. 影响面（写域）

- `src/core/document/**`：`page_contract.mbt`（有效字数下限、占位占比、逐章最低、新 code）、新增 `output_budget.mbt`（输出预算纯函数）、`validation.mbt`（新 code 映射）、相关测试。
- `src/core/plan/**`：`plan.mbt`/`pages.mbt`/新增 DocKind 信号函数与测试。
- `src/api/session/accessors.mbt`：`is_page_contract_code` 收新 code（additive）。
- `src/app/usecases/{dto,generate,update}.mbt`：`max_output_tokens` 选项与 `truncated-output`、提示词、有效字数/占位声明、截图测试；`src/cli/**`：`--max-output-tokens` 参数与测试。
- `src/eval/**`、`scripts/**`、`scripts/testdata/l4_benchmark/**`：L4 清单、runner、阈值与 gate 步骤。
- 文档：本 ADR、`docs/wiki-generation-design.md`、`docs/project-status.md`、`AGENTS.md`。

### H. 验收标准

- P0-1：截断与非法 JSON 在 warning/report 可区分；请求带预算；预算账本不变；提示词含三类禁止；小作用域与正常作用域门禁一致。
- P0-2：3 仓库清单固定；离线 runner 指标确定性；阈值门禁可正反验证；真实基准/对比/抽样标 `unverified`。
- P0-3：13 种 DocKind 可达、可生成、可过 strict；页数上限与确定性排序不回归；root Architecture 裁决与替代路径有测试。
- P0-4：占位超限/逐章过短被扣留；正常页通过；strict exit 6；旧 warning 兼容。
- 门禁：`moon run scripts/gate.mbtx` PASS、`moon run scripts/audit_deps.mbtx` 0 violations、`moon test` 全过；不删测试、不弱化断言；冻结文档与 `api:spi@v2` 未改。

### I. 不做什么

- 不修改 `api:spi@v2`、不恢复 `--output-format markdown`、不改 `page-json@1+citation-render@1` 协议与 ADR-010 审计规则；
- 不做同一 `package_root` 多页（页面身份/DAG 重构另案）；
- 不做渲染层行号转义/中和（会削弱审计可核对性）；
- 不降低大作用域字数阈值，不伪造证据或基线；
- 不做真实模型/外部网络调用（P0-1.4 与 P0-2 真实基准标 `unverified`，待授权）；
- 不发布、不打 tag、不 `moon publish`。
