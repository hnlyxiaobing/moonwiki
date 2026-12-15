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
