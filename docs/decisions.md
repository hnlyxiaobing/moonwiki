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
- **状态**：已采纳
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
