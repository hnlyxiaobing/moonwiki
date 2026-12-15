# mw generate 文档质量优化 — L2-2 / L2-3（PageIr 扩展 block 与引用渲染）交付记录

- 日期：2026-12-15
- 代码基线：`42c7f91` + 未提交工作区改动（承接 Phase 0、L2-1、L1-1/L1-2 闭环）
- 性质：实施与验证记录（L2-2 PageIr 扩展 block、L2-3 渲染器落地引用与 `--source-links` 生效）
- 关联文档：[wiki-generation-quality-optimization-report.md](wiki-generation-quality-optimization-report.md)（问题清单与验收基线）、[wiki-generation-quality-optimization-l2-1-delivery.md](wiki-generation-quality-optimization-l2-1-delivery.md)、[wiki-generation-quality-optimization-l1-1-l2-delivery.md](wiki-generation-quality-optimization-l1-1-l2-delivery.md)
- 门禁（隔离 TEMP）：`moon run scripts/gate.mbtx` **PASS**（version sync、`fmt --check`、`check --deny-warn`、`test`、dependency audit；coverage ratchet 因未传 `--coverage-max` 保持 SKIP）；`moon test` **1633 passed, 0 failed**（L1 基线 1615 + 本闭环新增 18 项）。

## 1. 本闭环解决的问题与状态

| 项 | 状态 | 交付内容与证据 |
|---|---|---|
| L2-2 PageIr 扩展 block | 已完成 | `core/document` 新增 `Mermaid`、`Table`、`Code`、`List`、`Callout`、`Toc`、`Citation` 七种 block（`Block` 共 10 种），全部保持“未知字段即拒绝、缺必填字段即拒绝、重复字段即拒绝”；`Block::evidence_ids` 统一暴露携带的 `evidence_ids`，`PageIr::cited_evidence_ids`（`src/core/document/ir.mbt:401`）覆盖全部携带证据的 block。`PAGE_IR_SCHEMA`（`src/core/document/output_format.mbt:54`）与 PageJson 提示词/风格约束同步扩展到 10 种 block。解析规则：`mermaid` 仅允许 `flowchart/sequenceDiagram/classDiagram/stateDiagram/erDiagram` 五类且拒绝 `click/callback/href/directive/原始 HTML`，源文本规范化缩进；`table` 要求非空表头、矩形行、单元格单行可打印；`code` 文本允许换行/制表符但拒绝控制字符、语言须单行可打印；`list` 要求 `ordered` 为布尔且 `items` 非空；`callout` 仅允许 `note/info/warning/inference`；`citation` 至少一个 id；`toc` 无字段。回归：`src/core/document/ir_extended_test.mbt`（11 项）。【S】【A】 |
| L2-3 渲染器落地引用 | 已完成 | 新增 `LinkResolver`（`src/core/document/links.mbt:256`）：`relative` 默认前缀 `../`、`remote` 必须同时提供 `commit` 与绝对 http/https `remote_base`、`none` 输出纯文本标签；`Citation::render`（`links.mbt:220`）生成 `[path:Lx-Ly](href)` 或裸标签。`PageIr::render_body_with_citations`（`src/core/document/render.mbt:391`）与 `RenderContext::render_page_with_citations`（`render.mbt:736`）落地：页首 `> **本文引用的文件**：`（按路径去重）、claim/callout 行内引用、`mermaid` 后 `**图表来源**：`、`table` 后 `**表格来源**：`、`citation` block `**来源**：`、H1/H2 边界与页末 `**本节来源**：`（按 id 去重）；缺失 evidence id 渲染失败。`toc` 由实际标题展开，代码块文本含三反引号时自动升级为四反引号围栏。回归：`ir_extended_test.mbt` 渲染/引用测试 + `generate_test.mbt` 3 项端到端渲染（relative/none/remote）。【S】【A】 |
| 引用校验与来源统计覆盖扩展 block | 已完成 | `validate_references_with_available_sources` 校验所有携带 `evidence_ids` 的 block 并统计其不同源路径，`FactWithoutEvidence` 仍只针对 `maybe_fact` claim；页面被接受的 `sources`/coverage 取自 `PageIr::cited_evidence_ids`。回归：`src/core/document/references_test.mbt` 新增 2 项（扩展 block 6 源通过；未知 id 定位 `blocks[1].evidence_ids[0]`）。【S】 |
| `--source-links` 真正生效与 fail-fast | 已完成 | `generate`/`update`/`update_incremental` 在模型调用前通过 `link_resolver_for`（`src/app/usecases/generate.mbt:1493`）校验链接策略：`remote` 缺 `commit` 或 `remote_base` 立即 `InvalidInput`（0 模型调用）；PageJson 链接白名单只接受解析器生成的 href（`citation_allowed_hrefs`，`generate.mbt:1537`），模型自造链接仍被拒绝；渲染走 `render_ir_page`（`generate.mbt:1563`）。`mw validate` 通过 additive `@session.relative_citation_hrefs`（`src/api/session/accessors.mbt:127`，`commands.mbt:1710`）把默认相对引用链接并入允许清单。回归：`generate_test.mbt`（none/remote/无效策略 0 调用）、`accessors_test.mbt`（相对 href 去重）。【S】【A】 |

## 2. 事实核验与对报告/规格的纠正

1. **`api:spi@v2` 未改，`api:session@v2` 仅 additive【S】**：新增 `relative_citation_hrefs`；`core:document` 公共面为 additive（新 block 类型、构造/访问器、`PAGE_IR_SCHEMA` 内容扩展、引用渲染函数与 resolver）。`pkg.generated.mbti` 已随构建更新（`core/document`、`core/context`、`api/session`）。
2. **`--source-links` 策略不可用时按无效输入处理【S】**：`remote` 模式缺 `commit` 或 `remote_base` 不再静默降级为相对/纯文本链接，而是在生成/更新开始前报 `InvalidInput`，避免产物链接契约漂移；`none` 模式输出可读 `path:Lx-Ly` 标签且不生成任何 Markdown 链接。
3. **测试文件可作为证据但不作为主题【S】【A】**：多页自跑选中 `src/app/usecases/generate_test.mbt` 作为证据时，其测试夹具字符串包含 `scripts/testdata/` 字样；按报告 L1-7 规则“测试可作证据但不作页面主题，夹具不可作证据”，`selfrun_test.mbt` 的路径禁令改为解析围栏证据头 `path=` token 并检查 `scripts/testdata/`、`docs/tasks/`、`.dsh/` 前缀，而非原始子串。
4. **`validation.not_run` 仍含 `mermaid`/`frontmatter` 属未闭环项【S】**：当前 `validation_summary_from_pages` 仍将 Mermaid/frontmatter 标为 `not_run`，与 L2-2/L2-3 的“解析/渲染/链接校验落地”不冲突，但真实 Mermaid/frontmatter 机器校验属于下一闭环 L3-1；本闭环不宣称 `validation` 已全绿覆盖。
5. **`mw validate` 对 remote 链接的覆盖边界【S】**：`validate` 命令当前只补充默认 relative 引用链接到允许清单；对 `remote` 模式生成产物做独立 `mw validate` 时不会自动推导远程 base，该能力留待 L3/L2-4 阶段按产物 frontmatter/配置补齐。

## 3. 关键架构决策与取舍

- **扩展 block 严格子集**：10 种 block 覆盖报告 L2-2 清单（`heading/claim/paragraph` + `mermaid/table/code/list/callout/toc/citation`），保持“未知字段即拒绝”的严格解析；文本字段强制单行可打印（`code.text` 例外允许换行/制表），Mermaid 只允许五类图且拒绝交互/指令/HTML 语法，从解析层阻断坏图与注入面。
- **引用只由解析器生成 href**：模型 JSON 只提供 `evidence_ids`，所有 `path:Lx-Ly` 标签与链接由 `LinkResolver` 从证据池白名单生成；PageJson 链接校验白名单来自同一 resolver 的 `href` 输出，`none` 模式允许清单为空，确保“模型不得制造链接/路径/行号”。
- **渲染保持确定性**：普通 `render_body()` 与旧行为兼容；`render_body_with_citations` 对未传证据池或缺 id 明确报错，章节来源按 H1/H2 边界 flush 并按 id 去重，输出字节稳定（同一输入两次渲染相同）。
- **预留但未做**：L2-3 的 frontmatter `sources` 已随接受页的实际 `cited_evidence_ids` 注入，但完整 9 字段 frontmatter 系统契约（L2-4）、Mermaid 结构骨架生成（L2-5）、坏图修复降级（L2-6）不在本闭环范围。
- **红线继承**：未改 `evidence_id` 白名单与信任域；本闭环不新增模型/embedding 调用，预算 reserve/settle 未触碰；`plan_hash`/`generation_fingerprint` 无时间戳/run_id/成本；`core/**` 仍为纯函数、无 fs/网络/时钟；开发期零真实模型、零外部网络；`docs/tasks/**` 只读未改。

## 4. 验证与实测（【A】/【S】）

### 4.1 门禁与测试

| 检查 | 结果 |
|---|---|
| `moon fmt --check` | PASS（项目级无路径参数） |
| `moon check --deny-warn` | PASS（仅既有 moonc 包结构提示，非本闭环引入） |
| `moon test`（隔离 TEMP） | **1633 passed, 0 failed** |
| `moon run scripts/gate.mbtx`（隔离 TEMP） | **PASS**（version sync、fmt、check、test、dependency audit；coverage ratchet SKIP） |

新增回归 18 项：`core/document` 扩展 block 解析/渲染/引用 11 项（`ir_extended_test.mbt`）、引用校验 2 项（`references_test.mbt`）、`generate` 端到端相对/none/remote 渲染与无效策略 fail-fast 4 项（`generate_test.mbt`）、session 相对 href 去重 1 项（`accessors_test.mbt`）；并强化 `selfrun_test.mbt` JSON 自跑对页首引用文件块、本节来源行与 5 个不同源相对行号链接的断言。

### 4.2 离线自跑观测【A】

开发期禁止真实模型 API 与外网；自跑使用真实 `GitCliAccess` 本仓库快照 + 离线 `SelfrunJsonModel`/`RecordingModelProvider`。实测 JSON 自跑 18/18 页 accepted、`validation_ok`、`references_checked` 且保留 `ir_json`；`validation.total_errors=0`、`not_run=["mermaid","frontmatter"]`；根页至少 5 个不同源路径进入 frontmatter，页首生成 `> **本文引用的文件**：`，被引用源渲染为 `../path#Lx-Ly` 相对链接并出现 `**本节来源**：`。真实 provider 在扩展 block 上的生成质量仍为 `unverified`。

## 5. 未验证与已知边界

- **真实 provider 扩展 block 质量 `unverified`**：离线脚本模型只验证协议/解析/渲染/校验闭环，未验证真实模型稳定产出 mermaid/table/callout/toc 及高质量正文。
- **Mermaid/frontmatter 机器校验仍 `not_run`**：Mermaid 仅做解析期受限语法/危险指令拒绝与渲染，未做独立图语法/引用目标校验；frontmatter 校验与 9 字段系统契约属 L3-1/L2-4。
- **`mw validate` 对 remote 链接**：仅支持默认 relative 引用 href 允许清单；remote 产物独立 validate 尚不能自动推导远程 base。
- **文档树形态未变**：仍每包一页、树深度 1；L1-3/L1-4 未做，页面数量仍受自动上限约束。
- **覆盖率棘轮**：未传 `--coverage-max`，门禁 SKIP，不宣称覆盖率数值。
- **成本与延迟 `unverified`**：扩展 block 与引用渲染后的真实 token 成本/耗时未实测（开发期无真实模型）。

## 6. 回滚与下一步

- **回滚策略**：改动集中在 `core/document`（ir/json/parse/render/links/references/error/output_format 与测试）、`core/context` 提示词、`app/usecases/generate.mbt`/`update.mbt`、`api/session` additive accessor 与 CLI `validate` 允许清单、自跑/生成/session 测试。回退这些文件即可恢复 Mermaid/table/code/list/callout/toc/citation 前的 6-block 形态与旧渲染，不需要持久化 schema 迁移；既有 PageJson 产物若含扩展 block 将解析失败并被扣留，回滚后需重生成。
- **下一步**：按报告 §7 关键路径进入 **L3-1/L3-2**（校验进入生成门禁：references/links/mermaid/frontmatter 真实结果入报告、blocking 不静默通过、`--strict` 非零退出；`validate_page_contract(page, doc_kind)` 页面契约校验），随后推进 L1-3/L1-4 文档种类与文档树及 §8.7 假绿灯清理项。
