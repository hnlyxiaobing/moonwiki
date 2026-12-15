# mw generate 文档质量优化 — L1-1 / L1-2（moon.pkg 包识别与依赖边）交付记录

- 日期：2026-12-15
- 代码基线：`42c7f91` + 未提交工作区改动（承接 Phase 0、L2-1 闭环）
- 性质：实施与验证记录（L1-1 `moon.pkg` 包识别、L1-2 `moon.pkg` import 依赖边，以及多页 PageIr 自跑暴露的证据预算下限修正）
- 关联文档：[wiki-generation-quality-optimization-report.md](wiki-generation-quality-optimization-report.md)（问题清单与验收基线）、[wiki-generation-quality-optimization-phase0-delivery.md](wiki-generation-quality-optimization-phase0-delivery.md)、[wiki-generation-quality-optimization-l2-1-delivery.md](wiki-generation-quality-optimization-l2-1-delivery.md)
- 门禁（隔离 TEMP）：`moon run scripts/gate.mbtx` **PASS**（version sync、`fmt --check`、`check --deny-warn`、`test`、dependency audit；coverage ratchet 因未传 `--coverage-max` 保持 SKIP）；`moon test` **1615 passed, 0 failed**（L2-1 基线 1606 + 本闭环新增/调整后 9 项；`api/session` 76 passed）。

## 1. 本闭环解决的问题与状态

| 项 | 状态 | 交付内容与证据 |
|---|---|---|
| L1-1 包识别支持 `moon.pkg` | 已完成 | `core/graph` 的 `ManifestKind` 新增 `MoonPkg`（`src/core/graph/manifest.mbt:25,49,74`）；新增 `ManifestKind::from_path` 按路径末段识别嵌套清单（`manifest.mbt:84`），`pipeline.collect_manifest_texts` 改用它收集 `src/**/moon.pkg` 文本（`src/app/usecases/pipeline.mbt:391`）。`moon.pkg` 目录即独立包根，同目录优先级高于 `moon.mod`；同一 `moon.mod` 模块下的根包与 `moon.pkg` 包共享 `PackageNode.module_id`（`src/core/graph/types.mbt:84,127`、`analyze.mbt:111,152,180,298`）。`testdata/fixtures` 等排除目录下的嵌套 `moon.mod` / `moon.pkg` 不建包且不泄露模块身份。回归：`recognition_test.mbt:202,239,261`、`manifest_test.mbt`（`MoonPkg` 识别/路径末段/往返）。【S】【A】 |
| L1-2 解析 `moon.pkg` import 依赖边 | 已完成 | `core/graph/dependency.mbt` 新增 `MoonImport` 引用类型、`moon.pkg` import 词法/语法解析（`dependency.mbt:419-703`）：支持运行时 `import { "module/pkg" @alias }`、多块、注释、可选别名；`for "test"` / `for "wbtest"` 条件块跳过；模块内 import 解析为内部边，快照中不存在的同模块路径产出 `unresolved_dependency` 警告，空/畸形语法产出 `malformed_manifest` 警告（`types.mbt:195,207,220,243`），外部 stdlib/第三方引用归入 `external_dependencies`。回归：`dependency_test.mbt:328,360,384,407`。【S】【A】 |
| 真实仓库自跑图回归 | 已完成 | 新增 `api/session/selfrun_test.mbt:357` `offline self-repository graph recognizes moon.pkg packages and import edges`，离线读取当前 worktree 真实快照并断言：多包图、`moon.pkg` 节点、依赖边 >0、存在 `src/app/usecases -> src/core/graph` 边、无 `malformed_manifest` / `unresolved_dependency` / `missing_manifest_text` 警告。实测探针观测（一次性、不落盘）：节点 25（根 + 24 个 `moon.pkg`）、边 66、警告 17 且全部为 `external_dependencies`；长期回归锁不变式而非脆弱的精确数字。【S】【A】 |
| 多页默认 PageJson 自跑与证据预算下限 | 已完成（L0-3 修正） | L1 让自跑从 1 页变为 18 页后，暴露旧预算（架构 32k、模块 16k、叶子 8k 字符）低于 5 × 最大 chunk（8000 字节）：`ensure_source_diversity` 受 `max_chars` 约束只能选到 3–4 个不同路径，诚实 PageIr 引用无法满足 ≥5 源而被 `invalid-references` 扣留（11/18 accepted）。将 `selector_policy_for_kind` 调整为 Architecture `top_k=32, budget=48000`、Entry/CorePackage/DependencyPackage `top_k=24, budget=40000`、ReferencedPackage `top_k=12, budget=40000`（`src/app/usecases/generate.mbt:811`，40000 = 5 × 8000 下限），不改 `top_k` 分档；随后自跑 18/18 页全部 `success && validation_ok && references_checked` 且保留 `ir_json`。回归：`selfrun_test.mbt:396`（多页 + 每页校验 + 根页 ≥5 不同源引用）、`page_id_test.mbt`（架构页 `budget_chars()==48000`）、`selfrun_test.mbt:11`（多页 Markdown 自跑 18 页）。【S】【A】 |

## 2. 事实核验与对报告/规格的纠正

1. **`moon.pkg` 数量纠正为 24【S】**：`find src -name moon.pkg | wc -l` 实测 24（外加根 `moon.mod` 与 `scripts/testdata/audit_deps/**` 下 7 个豁免夹具 `moon.mod`），不是报告初稿的 41。报告 §0 与 §3 表格已同步纠正；L1-1/L1-2 闭环后的图节点总数为 25。
2. **`moon.pkg` import 语法纠正【S】**：实际语法是 `import { "module/package/path" @alias, ... }`（包路径字符串 + 可选 `@alias`），并可出现 `import { ... } for "test"` / `for "wbtest"` 条件块与 `//`、`/* */` 注释；报告 §6.2 初稿写的 `import { ... } from "pkg/path"` 不存在。解析器按真实语法实现并跳过条件测试块。
3. **规格增量落地【P】【S】**：`docs/product-spec.md` §5.6 清单清单补入 `moon.mod` / `moon.mod.json` / `moon.pkg`（`docs/product-spec.md:297`）；未改 `api:spi@v2`，`api:session@v2` 本闭环无新增外部接口；`core:graph` 公共面为 additive（新增 `MoonPkg`、`PackageNode::module_id`、`ManifestKind::from_path`、`MalformedManifest` 警告）。
4. **L0-3 预算分档被本闭环修正【S】【A】**：报告 §6.1 L0-3 与 Phase 0 交付中的“架构 32k / 模块 16k / 叶子 8k”是单页阶段值；多页 PageJson 下低于 `5 × 8000` 的字符预算会把诚实模型逼成 `InsufficientSources`。现值为 48k / 40k（`generate.mbt:811`），并保留 `top_k` 分档与每页预算入报告；该修正已写入报告闭环块。
5. **报告开放问题 #4（import 语法覆盖面）部分闭合【S】**：运行时 import block、别名、注释、`for "test"` / `for "wbtest"` 条件块已调研并落地；若未来出现其他条件目标或语法扩展，解析器会以显式 `malformed_manifest` 告警而非静默 0 边。

## 3. 关键架构决策与取舍

- **模块身份模型**：`moon.mod` 是模块清单（声明 `name`），`moon.pkg` 是包根清单。`discover_moon_modules` 只扫描深度 ≤4、非排除目录的 `moon.mod`/`moon.mod.json` 文本；同目录 `moon.pkg` 在 `manifest_precedence` 中优先于 `moon.mod`，其 `module_id` 取自同目录/最近祖先 `moon.mod` 的模块名；模块根与子包分别以模块名和 `模块名/相对路径` 作为模块内身份。夹具目录在发现阶段即被排除，避免 `testdata` 中的 `moon.mod` 污染产品模块身份。
- **解析失败可见性**：不把 `moon.pkg` 解析失败退回“0 边成功”。畸形结构、未闭合块、错误 token 均生成 `MalformedManifest(path, reason)` 确定性警告；同模块内无法映射的路径生成 `UnresolvedDependency(package_root, name)`；快照外模块路径记为外部依赖。所有警告顺序随图排序确定性输出，满足 `core/**` 纯函数与确定性红线。
- **预算下限来自契约而非调参**：`validate_references` 要求 ≥5 个不同源路径（可用源不足 5 时有显式 `SourceExemption`），而 `ensure_source_diversity` 不允许越过 `max_chars`。因此页字符预算的下限必须是 `5 × chunk 最大字节数 = 40000`；架构页继续保留 48k 与 `top_k=32`。该取舍保证默认 PageJson 的“诚实引用”不会因预算设计自相矛盾而被扣留，同时不改变 chunk 上限或选择性策略语义。
- **红线继承**：未改 `evidence_id` 白名单与“模型不得制造路径/行号/链接”；凭据不进入 URL/argv/日志；本闭环不新增模型/embedding 调用；预算 reserve/settle 未触碰；`plan_hash`/`generation_fingerprint` 仍无时间戳/run_id/成本（图与页面集变化会自然改变计划/指纹，属预期结构变更）；`core/**` 仍为纯函数；开发期零真实模型、零外部网络；`docs/tasks/**` 保持只读未改。

## 4. 验证与实测（【A】/【S】）

### 4.1 门禁与测试

| 检查 | 结果 |
|---|---|
| `moon fmt --check` | PASS（项目级无路径参数） |
| `moon check --deny-warn` | PASS（仅既有 moonc 包结构提示，非本闭环引入） |
| `moon test`（隔离 TEMP） | **1615 passed, 0 failed** |
| `moon run scripts/gate.mbtx`（隔离 TEMP） | **PASS**（version sync、fmt、check、test、dependency audit；coverage ratchet SKIP） |
| `moon test -p .../api/session` | **76 passed, 0 failed** |

新增/强化的 L1/预算回归：`core/graph` 识别 3 项（`moon.pkg` 包根共享身份、同目录优先级、夹具跳过）、`moon.pkg` 依赖 4 项（内部边与条件块跳过、未解析同模块路径告警、缺 `{` 畸形告警、未闭合块告警）、`manifest_test` 的 `MoonPkg`/路径末段/往返、`api/session` 真实仓库图回归 1 项、多页 Markdown/JSON 自跑与架构预算断言更新。

### 4.2 moonwiki 自身离线自跑与 repowiki 同口径对比

开发期禁止真实模型 API 与外网；使用真实 `GitCliAccess` 本仓库快照 + 离线 `RecordingModelProvider`。真实 provider 页面正文质量仍为 `unverified`。

| 指标 | L2-1 自跑【A】 | L1-1/L1-2 自跑【A】 | `.qoder/repowiki` 目标【A】 |
|---|---:|---:|---:|
| CLI dry-run | `eligible_files=709, pages_total=1` | `eligible_files=709, pages_total=18`；图 25 节点（根 + 24 `moon.pkg`），18 页为 medium 自动上限；`plan_included < plan_total` 且未传 `--allow-partial` 时按 `src/cli/exit_codes.mbt:124` 返回 exit 4 | 135 篇 `zh/content/**/*.md` |
| 页面集合 | 仅 `overview` | `overview` + 17 个模块页（计划 18/25，夹具页 0） | 多层主题页 |
| 文档树深度 | 1 | 1（仍按包一页；DocKind/树待 L1-3/L1-4） | `zh/content` 下最大 4 层 |
| 依赖图 | 0 边（无 `moon.pkg` 识别） | 实测图探针：25 节点、**66 条内部边**、17 条外部依赖警告、0 畸形/未解析/缺文本警告；长期回归锁定 `src/app/usecases -> src/core/graph` 等边存在 | 架构/模块依赖图 |
| 根页/模块页引用 | 根页 ≥5 个不同源 | JSON 自跑 18/18 页 accepted 且 `validation_ok`/`references_checked`、保留 `ir_json`；根页 5 个不同源路径进入 frontmatter；`validation.total_errors=0`、`not_run=["mermaid","frontmatter"]` | 10,175 `file://` 链接（8,653 带行号） |
| 覆盖语义 | `analyzed >= 5` | 延续 Phase 0 语义：自跑断言 `eligible>0`、`analyzed>0`、`indexed>=analyzed`、`uncovered>0` 且条目解释；JSON 自跑 `cov.analyzed() >= 5` | — |

结论：L1-1/L1-2 关闭的是“包识别 + 依赖图”结构底座——自 run 从单页变为 25 节点/18 页的多包形态，且图产出了 66 条真实内部依赖边，这是后续 L2-2/L2-3（图/表/行号引用）和 L1-3/L1-4（文档种类与文档树）的输入。但当前仍是“每包一页、深度 1、无 mermaid、无行号链接”，与 repowiki 的形态差距未闭合，不得宣称质量或形态已对齐。

## 5. 未验证与已知边界

- **真实 provider 正文质量 `unverified`**：所有自跑使用离线脚本模型；尚未验证真实模型在多包上下文下能稳定产出高质量 PageIr 正文、mermaid 或行号级引用。
- **文档树形态未变**：仍每包一页、无 `DocKind`/父子树/路径式 slug（L1-3/L1-4 未做），因此计划页数受 18 页自动上限约束，并非 135 页主题树。
- **mermaid 与行号链接未落地**：`validation.not_run` 仍如实含 `mermaid`/`frontmatter`；渲染器引用链接与扩展 block 属 L2-2/L2-3。
- **`moon.pkg` 语法扩展**：已覆盖当前仓库实际语法与 `for "test"/"wbtest"` 条件块；其他未来语法会显式 `malformed_manifest`，未做自动降级猜测。
- **覆盖率棘轮**：未传 `--coverage-max`，门禁 SKIP，不宣称覆盖率数值。
- **成本与延迟 `unverified`**：页面数从 1 增至 18 后的真实 token 成本/耗时未实测（开发期无真实模型）。

## 6. 回滚与下一步

- **回滚策略**：改动集中在 `core/graph`（manifest/analyze/dependency/types/package_path 与测试）、`pipeline.collect_manifest_texts`、`generate.selector_policy_for_kind` 预算与自跑测试、`docs/product-spec.md`。回退这些文件即可恢复单根包识别与旧预算，不需要持久化 schema 迁移；由于图/页面集变化会改变 `plan_hash`，回滚后需重新生成并覆盖既有 wiki 状态（不涉及 state schema 升版或 `api:spi@v2` 破坏）。
- **下一步**：按报告 §7 关键路径进入 **L2-2/L2-3**（PageIr 扩展 block 与引用渲染落地：mermaid/table/code/list/callout/toc/citation + `[path:Lx-Ly]` 行号链接与来源块），随后 L3-1/L3-2 校验门禁与页面契约；L1-3/L1-4 文档种类与文档树作为后续结构深化项推进。
