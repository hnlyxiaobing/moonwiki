# mw generate 文档质量优化 — L3-1 / L3-2（校验门禁与页面契约）交付记录

- 日期：2026-12-15
- 代码基线：`42c7f91` + 未提交工作区改动（承接 Phase 0、L2-1、L1-1/L1-2、L2-2/L2-3 闭环）
- 性质：实施与验证记录（L3-1 校验进入生成门禁、`mw validate --strict`；L3-2 `validate_page_contract` 页面契约校验器）
- 关联文档：[wiki-generation-quality-optimization-report.md](wiki-generation-quality-optimization-report.md)（问题清单与验收基线）、[wiki-generation-quality-optimization-l2-2-l2-3-delivery.md](wiki-generation-quality-optimization-l2-2-l2-3-delivery.md)、[wiki-generation-quality-optimization-l1-1-l2-delivery.md](wiki-generation-quality-optimization-l1-1-l2-delivery.md)
- 门禁（隔离 TEMP）：`moon run scripts/gate.mbtx` **PASS**（version sync、`fmt --check`、`check --deny-warn`、`test`、dependency audit；coverage ratchet 因未传 `--coverage-max` 保持 SKIP）；`moon test` **1658 passed, 0 failed**（L2-2/L2-3 基线 1633 + 本闭环新增 25 项）。

## 1. 本闭环解决的问题与状态

| 项 | 状态 | 交付内容与证据 |
|---|---|---|
| L3-1 校验进入生成门禁 | 已完成 | `process_page_output`（`src/app/usecases/generate.mbt:1674`）的 PageJson 分支对渲染后的页面执行四项真实校验：链接（`validate_markdown_links`，白名单为 `citation_allowed_hrefs` 由 evidence + `LinkResolver` 生成）、引用（`validate_references_with_available_sources`）、Mermaid（`validate_markdown_mermaid`）、渲染后 frontmatter（`validate_rendered_frontmatter` 对系统 `RenderContext`）。四类结果全部写入 `ProcessedPage.validation_items` 与 `links_checked/references_checked/mermaid_checked/frontmatter_checked`；`validation_ok=false` 时页面被扣留为 `failed_validation_page`（占位 `<!-- generation failed: output withheld: validation-failed -->`），warning 记录 `model output withheld (validation-failed)`，且失败页保留 `validation_items` 与已检查标记，blocking finding 不会静默丢失。Markdown 显式降级分支只执行链接 + Mermaid，保持 `references_checked=false` / `frontmatter_checked=false`；`update` 完整与增量路径同步接线。`validation_summary_from_pages`（`generate.mbt:2110`）聚合所有页面（含失败页）的真实 finding；仅当某类别在所有页面都未执行时才写入 `not_run`（固定顺序 references/links/mermaid/frontmatter）。回归：`generate_test.mbt` 的 `generate withholds Markdown whose post-render validation fails`；`facades_test.mbt` 的 `validate checks Mermaid blocks and rendered frontmatter shape`；`selfrun_test.mbt` 更新 `not_run` 断言。【S】【A】 |
| L3-1 `mw validate --strict` | 已完成 | `ValidateFlags.strict` + `parse_validate` 支持 `--strict`（`src/cli/args.mbt`）；`run_validate` 对每页执行链接、Mermaid、已存在 frontmatter 的 shape 校验以及（当快照/证据/可解析 IR 可用时）引用校验，并合并报告。`--strict` 下任一 warning、任一 `unverified` 页面、或任一内容页缺失/畸形 frontmatter 即失败并以退出码 6 结束；stderr 输出 `error:` / `error: frontmatter:` / `error: strict-warning:` / `error: strict: validation is unverified`；输出与 JSON 使用 `effective_ok` 与 `error_pages`。生成器辅助文件 `SUMMARY.md`/`coverage.md`/`wiki.md` 由 `is_validate_auxiliary`（`src/cli/commands.mbt:1656`）跳过页面级 frontmatter/IR 检查，但仍保留在链接允许清单中。session 侧新增 additive 访问器 `mermaid_fence_errors`、`validation_error_messages`、`frontmatter_shape_errors`（`src/api/session/accessors.mbt:600,640,663`）。回归：`src/cli/validate_l3_test.mbt` 4 项（`--strict` 解析默认值；缺失 frontmatter/unverified 失败 exit 6；仅 canonical frontmatter 仍因 unverified 失败；PageJson 生成产物 `--strict` 通过 exit 0）。【S】【A】 |
| L3-2 页面契约校验器 | 已完成 | `src/core/document/page_contract.mbt` 新增 `DocKind`（13 种：Overview/Architecture/Layer/Module/Flow/Api/Config/Ops/Testing/Glossary/Faq/Coverage/Index）与 `validate_page_contract(page, doc_kind, markdown?, context?, evidence?)`（`page_contract.mbt:285`）。检查：每种 kind 的必需章节骨架（中文规范标题 + 常见英文别名，支持可选附加章节）；图数（Architecture/Flow/Module ≥1，其他 kind 允许 0）且每张 Mermaid 必须携带 ≥1 个 evidence id（任何 kind 缺来源均为阻塞）；distinct sources ≥5（传入 `evidence` 时按 evidence id 解析为源路径去重，否则按 evidence id 去重）；正文 Unicode 字符数下限（Architecture 8000、Module 4000、Overview 1500、Layer 2000、Flow/Api/Testing 1000 等）；必须存在 `toc` block；传入渲染 Markdown 时校验 TOC 与标题一致（`render_toc(all_headings)` 必须出现在产物中）并按上下文或 shape 校验 frontmatter。新增阻塞码 `ContractMissingSection/ContractMissingDiagram/ContractDiagramWithoutEvidence/ContractInsufficientSources/ContractTooShort/ContractMissingToc/ContractTocMismatch`。问题按固定顺序追加，结果确定性。回归：`src/core/document/page_contract_test.mbt`（必需章节、别名、图数/图来源、来源数、字符下限、TOC 缺失/不一致、frontmatter、确定性等）。【S】【A】 |
| Mermaid 与 frontmatter 机器校验 | 已完成 | `validate_markdown_mermaid`（`src/core/document/mermaid.mbt:236`）为 fence 感知扫描器：识别未闭合围栏（`MermaidUnterminated`）与受限图语法/危险指令（`MermaidInvalid`），`output_withhold_reason` 的 Markdown 分支同步复用并给出固定扣留标签 `unterminated-mermaid`/`restricted-mermaid`。`validate_rendered_frontmatter` / `_shape` / `_if_present_shape`（`src/core/document/frontmatter_validation.mbt:857,893,930`）解析渲染后的 frontmatter 块并复用系统 `RenderContext` 校验：缺失/未闭合块（`FrontmatterMalformed`）、缺字段（`FrontmatterMissingField`）、非法类型/取值（`FrontmatterTypeMismatch`/`FrontmatterInvalidValue`）、系统字段覆盖（`FrontmatterSystemOverride`）、未知字段（`FrontmatterUnknownField`）、sources 非规范排序/重复（`FrontmatterSourcesNotCanonical`）。修复 `is_canonical_sources` 使用 `@model.RepoPath::compare`（code-unit 顺序）而非 MoonBit String `>=`，修复混合大小写路径（如 `README.md` 与 `a.mbt`）下渲染产物被误判非规范的问题；新增回归 `rendered frontmatter canonical sources use path code-unit order`。【S】【A】 |

## 2. 事实核验与对报告/规格的纠正

1. **校验四项全 0 假绿灯已按 L3-1 消除【S】【A】**：PageJson 默认路径下 `links/references/mermaid/frontmatter` 四类均有真实校验结果与计数；若某类别在所有页面未执行（例如显式 Markdown 降级的 references/frontmatter）则报告写入 `not_run` 而非伪造 0。失败/扣留页面的 finding 保留到报告聚合中。`selfrun_test.mbt` 与生成/发布/自跑测试的 `not_run` 断言已随真实校验更新。
2. **`api:spi@v2` 未改，`api:session@v2` 仅 additive【S】**：新增 `mermaid_fence_errors`、`validation_error_messages`、`frontmatter_shape_errors`；`core:document` 公共面为 additive（新校验码、Mermaid/frontmatter 校验函数、`DocKind` 与 `validate_page_contract`、相关访问器）；`pkg.generated.mbti` 已随构建更新。
3. **`validate_page_contract` 的 frontmatter/TOC 一致性需要渲染产物【S】**：IR 本身不含 frontmatter 与渲染后 TOC 文本，因此契约校验器将 `markdown?`、`context?`、`evidence?` 作为可选参数（additive）：不传 Markdown 时检查章节/图/来源/字符/TOC block 存在；传入后追加 TOC 一致性与 frontmatter 校验。报告 L3-2 要求的 `validate_page_contract(page, doc_kind)` 调用形态保持可用（两必选参数）。
4. **`--strict` 适用对象是内容页【S】**：生成器产出的 `SUMMARY.md`/`coverage.md`/`wiki.md` 属导航或自动汇总文件，不满足页面 frontmatter/PageIr 契约，`validate --strict` 不把它们当内容页；它们仍参与链接白名单，避免导航链接被误报。
5. **报告 §6.4 表格原无状态列**：已补“状态（2026-12-15）”列；L3-1/L3-2 已完成，L3-3～L3-6 仍未完成。

## 3. 关键架构决策与取舍

- **blocking 即扣留，不静默发布**：生成门禁中任一校验 error（links/references/mermaid/frontmatter）即令 `validation_ok=false`，页面以占位符落盘并 `success=false`，同时保留 `validation_items` 与已检查标记，确保报告聚合仍能看到失败原因；warning（如来源豁免 `SourcesWaived`）不扣留页面但计入报告。
- **`not_run` 的语义按“类别是否在任何页面执行过”判定**：失败页如果执行过某类别校验，则该类别不计入 `not_run`；只有整批页面都未执行的类别才进入 `not_run`，且顺序固定为 references/links/mermaid/frontmatter，保证确定性。
- **页面契约校验器保持纯函数、独立于生成编排**：`validate_page_contract` 位于 `core/document`，不读取 fs/时钟/环境，不做模型调用；可选参数使其既能对 IR 单独检查，也能在渲染产物上检查 TOC/frontmatter。首版阈值按报告 §8 首版目标落地，后续需真实产物校准。
- **frontmatter canonical 顺序以 `RepoPath::compare` 为唯一真源**：避免 String 默认比较与路径 code-unit 顺序不一致导致系统渲染被自身校验拒绝；这也是生成门禁在混合大小写源路径下的必要修复。
- **`--strict` 不做“只报错不退出”**：有 warning、unverified 或 frontmatter 缺失/畸形都返回非零（exit 6），供 CI 与本地验收直接作为门禁；正常 `validate` 保持既有宽松行为（不要求 frontmatter、不因 unverified 失败）。
- **红线继承**：未改 `evidence_id` 白名单与信任域；本闭环不新增模型/embedding 调用，预算 reserve/settle 未触碰；`plan_hash`/`generation_fingerprint` 无时间戳/run_id/成本；`core/**` 保持纯函数；开发期零真实模型、零外部网络；`docs/tasks/**` 只读未改。

## 4. 验证与实测（【A】/【S】）

### 4.1 门禁与测试

| 检查 | 结果 |
|---|---|
| `moon fmt --check` | PASS（项目级无路径参数） |
| `moon check --deny-warn` | PASS |
| `moon test`（隔离 TEMP） | **1658 passed, 0 failed** |
| `moon run scripts/gate.mbtx`（隔离 TEMP） | **PASS**（version sync、fmt、check、test、dependency audit；coverage ratchet SKIP；`working tree is not clean` 为未提交工作区预期告警） |

本闭环新增/强化测试 25 项（相对 L2-2/L2-3 基线 1633）：
- `src/core/document/frontmatter_validation_test.mbt`：渲染后 frontmatter 严格/shape/if-present 校验、系统覆盖、畸形语法与 source 列表、canonical source 顺序回归（含混合大小写路径）；
- `src/core/document/mermaid_test.mbt`：Mermaid fence/语法校验；
- `src/core/document/page_contract_test.mbt`：13 种 `DocKind` 阈值、章节中文/英文别名、图与图来源、来源数、字符下限、TOC 一致、frontmatter 与确定性；
- `src/app/usecases/generate_test.mbt`：Markdown 渲染后校验失败扣留（warning/占位/原始正文不落盘/失败标记/`not_run`）；
- `src/app/usecases/facades_test.mbt`：`validate` 检查 Mermaid 与渲染 frontmatter；
- `src/cli/validate_l3_test.mbt`：`--strict` 解析、缺失 frontmatter/unverified exit 6、canonical frontmatter 仍 unverified、PageJson 生成产物 strict 通过。

### 4.2 关键观测【A】

- `moon test` 包级复核：`core/document` 162 项、`app/usecases` 96 项、`cli` 129 项全部通过。
- 生成 PageJson 自跑中，Mermaid/frontmatter 现在为真实 checked 计数而非 `not_run`；显式 Markdown 降级仍如实保留 `references`/`frontmatter` 为 `not_run`。
- `--strict` 在生成产物（PageJson + 自动 frontmatter）上退出码 0；在无 frontmatter 的手写 Markdown 或缺失系统 frontmatter 的页面以 exit 6 拒绝并列出对应错误。
- 开发期禁止真实模型 API 与外网；以上观测均来自离线假实现（`Vl3JsonModel`/`FakeGitAccess`/`capturing_stdio`）与假文件系统。

## 5. 未验证与已知边界

- **页面契约尚未接入生成/规划主路径与 CI**：`validate_page_contract` 已作为 `core/document` 公共校验器落地并有测试，但 `generate`/`update` 尚未按 `DocKind` 调用它拒绝不合格页面，规划器也尚未产出 `DocKind`（归 L1-3/L1-5）；`mw validate --strict` 目前做链接/引用/Mermaid/frontmatter 校验，尚未执行页面契约校验。因此“页面契约通过率 100%”在真实产物上仍为 `unverified`。
- **源码引用占比 ≥60% 未强制**：当前契约检查 distinct sources ≥5 与每图 evidence，不检查 `src/**` 引用占比（归 L3-5 指标或后续门禁）。
- **真实 provider 输出质量 `unverified`**：离线脚本模型只验证协议、解析、渲染、校验闭环；真实模型在 PageJson 模式下能否稳定产出满足 L3-2 契约的章节/图/来源仍未知。
- **`mw validate` 对 remote 链接的独立推导未做**：与 L2-2/L2-3 相同，`validate` 只并入默认 relative 引用链接白名单；remote 产物独立验证需后续按配置/产物 frontmatter 推导。
- **覆盖率棘轮**：未传 `--coverage-max`，门禁 SKIP，不宣称覆盖率数值。
- **成本与延迟 `unverified`**：新增校验为本地纯函数，未实测真实 token 成本/耗时变化（开发期无真实模型）。

## 6. 回滚与下一步

- **回滚策略**：改动集中在 `core/document`（validation/mermaid/frontmatter_validation/page_contract 及测试）、`app/usecases`（generate/update/validate/dto 及测试）、`api/session/accessors.mbt` additive 导出与 CLI `args.mbt`/`commands.mbt`/`validate_l3_test.mbt`。回退这些文件即可恢复 L3 前的校验与 CLI 行为，无需持久化 schema 迁移；已生成的 PageJson 产物如需恢复旧报告形态可重跑 `mw generate`/`mw validate`。
- **下一步**：按报告 §7 与 §8.7 继续 **假绿灯清理与 L1-3～L1-8 / L2-4～L2-8 / L3-3～L3-6 / L4-***：先核验 `[quality]` 开关、`thin_packages`、必需页面种类缺失告警等剩余假绿灯项（`tool_version`/`commit` 已由 L0-5 闭环，`uncovered=0` 已由 L0-6 闭环，`prompt_version` 已由 L2-1 闭环，校验四项全 0 已由本闭环 L3-1 闭环），再推进文档种类/文档树/分层摘要与指标体系。
