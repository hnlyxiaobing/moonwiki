# mw generate 文档质量优化 — Phase 0（L0 止血）交付记录

- 日期：2026-12-15
- 代码基线：`42c7f91` + 本阶段未提交工作区改动
- 性质：实施与验证记录（L0-1 ~ L0-7 闭环；L0-8 明确未做）
- 关联文档：[wiki-generation-quality-optimization-report.md](wiki-generation-quality-optimization-report.md)（问题清单与验收基线）、[wiki-generation-quality-optimization-l2-1-delivery.md](wiki-generation-quality-optimization-l2-1-delivery.md)（后续 L2-1 交付；本文件中被该闭环取代的条目已在该文件 §4 与下方注明）
- 门禁：`moon run scripts/gate.mbtx`（隔离 TEMP）**PASS**；`moon fmt --check` / `moon check --deny-warn` / `moon test` / `moon run scripts/audit_deps.mbtx` 全绿；`moon test` **1590 passed**（基线 1580 + 本阶段新增 10 项；覆盖率棘轮因未传 `--coverage-max` 保持 SKIP）。后续 L2-1 闭环后全仓为 **1606 passed**。

## 1. 逐项状态与证据

| 项 | 状态 | 交付内容与证据 |
|---|---|---|
| L0-1 证据按页面收敛 | 已完成 | `src/app/usecases/generate.mbt` 新增每页 `PageContext` / `build_page_context(s)`，按 `package_root + page_id + kind + include_reason` 生成查询词并限制候选；`report.json` 的 `pages.evidence` 记录每页 `evidence_ids` / `top_k` / `budget_chars`。回归：`generate scopes evidence per page and records its selector budget`；`page_id_test.mbt` 校验根清单仓库的 `overview` 证据记录。【S】【A】 |
| L0-2 证据真实排序 | 已完成 | BM25 分 + 确定性结构加权（入口、README/AGENTS/清单、文档、源码、路径/标题词命中、扇入、公开符号）；两次运行同一仓库选中集合稳定；夹具上下文不含 `.dsh/**` / `scripts/testdata/**`。回归：`generate ranks relevant evidence first with deterministic fenced headers`、`page_id_test.mbt`。【S】 |
| L0-3 预算与页面挂钩 | 已完成 | `selector_policy_for_kind`：Architecture 32k/32 条，Entry/Core/Dependency 16k/24 条，Referenced 8k/12 条；报告每页记录 `top_k` 与 `budget_chars`。回归：根页断言 `top_k=32`、`budget_chars=32000`；自跑输入 29,134 字符、1 次请求（token 数未直接用分词器实测，标 `unverified`）。【S】【A】【E】 |
| L0-4 提示词与 evidence id 对齐 | 已完成 | 删除 `(e.g. ev-1)` 误导；围栏证据头格式 `id=<id> path=<p> lines=<a>-<b> lang=<l>`；系统提示规则 6 明确只能引用给定 id。自跑实测发现并修复 `strip_ascii_prefix` 把 `lines`/`lang` 输出为十进制码点的问题（如 `lang=10911111111098105116`），新增 L0 回归 `fenced evidence header preserves literal lines and lang metadata`。本阶段默认输出仍为 Markdown 回退；后续 L2-1 已切换为默认严格 PageJson（Markdown 改为显式降级）。【S】【A】 |
| L0-5 报告不再谎报 | 已完成 | `build_report` 注入真实校验项、真 `tool_version`、`commit_reason`；`ValidationSummary` 增加 `not_run`；无成功页或 Markdown 回退时不再把 references 报成 0 错。回归：`page_id_test.mbt`、PageIr 渲染测试、`src/api/session/selfrun_test.mbt`。自跑：`tool_version="moonwiki 0.1.4"`、`commit=null` 且 `commit_reason="local-directory-no-commit"`、`validation.not_run=["references","mermaid","frontmatter"]`、errors/warnings=0（真实校验结果而非全零假绿）。【S】【A】 |
| L0-6 覆盖语义修正 | 已完成 | `CoverageInput.with_indexed`、`indexed` 与 `uncovered` 集合/原因（`indexed but not cited by generated pages` / `not indexed or cited by generated pages`）；`uncovered = eligible - analyzed - skipped` 强校验。回归：`generate coverage distinguishes indexed files from cited files`、`generate dry-run coverage exposes eligible files as uncovered`、`accessors_test.mbt` 覆盖产物确定性。自跑：`eligible=709 / skipped=80 / indexed=629 / analyzed=4 / uncovered=625`，首条未覆盖 `.dsh/skills/moonwiki-dev/SKILL.md (indexed but not cited by generated pages)`（测绘时点计数）。【S】【A】 |
| L0-7 夹具/测试/归档不再建页 | 已完成 | `src/core/graph` 跳过名单扩展到 `testdata/fixtures/test/tests/__tests__/examples/samples/benchmarks/docs/tasks/.github/.dsh/.trae`，`docs/tasks` 邻接段处理；`skipped_package_manifests` 返回排除根与稳定原因；session 侧把排除项与原因写入 `scope.json.excluded_packages`。回归：`recognition_test.mbt` 新增跳过矩阵、`accessors_test.mbt` 校验 `scope.json` 原因；自跑 CLI dry-run `pages_total=1`（仅 `overview`，7 个 `scripts/testdata/audit_deps/*` 夹具页消失）。【S】【A】 |
| L0-8 告警降噪 | 部分完成 | `ab93dd4` 已把敏感告警聚合为 `sensitive_scan`；**纠正（2026-12-15）**：本阶段交付时 `report.json` 仍为全量 scoped 语料聚合，但后续 L2-1 工作区已把 `build_page_context` 改为仅扫描选中的 `selected_table`（当前 `generate.mbt`），扫描顺序已移到 top-K 之后；剩余 finding 分级与按文件聚合维度未做。详见 L2-1 交付 §1/§4。【S】 |

## 2. 关键架构决策与约束继承

- **契约**：`api:spi@v2` 未改；`api:session@v2` 仅 additive（`PageEvidence`、`ValidationSummary.not_run` / `is_not_run`、`CoverageInput.with_indexed`、coverage 视图访问器）；`core/**` 保持纯函数；`docs/tasks/**` 只读未改。
- **红线保留**：引用仍走 `evidence_id` 白名单映射，模型不得自造路径/行号/链接；凭据不进入 URL/argv/日志/缓存；模型调用前 `BudgetLedger.reserve`、结束后 `settle`；provider 不自重试；`plan_hash`/`generation_fingerprint` 无时钟/run_id/成本；开发期未调用真实模型或外部网络。
- **诚实性**：`ValidationSummary` 用 `not_run` 显式区分"未运行"与"运行且 0 错"；coverage 用 `indexed`/`uncovered_entries` 区分"已索引"与"页面已引用"；本地目录源 `commit=null` 不伪造 commit，由 `commit_reason` 说明。
- **测试补齐**：新增 10 项回归（usecases 5、graph 1、session 2、context 1、以及覆盖产物/根页等既有更新），并新增仓库级离线自跑回归 `src/api/session/selfrun_test.mbt`（真实 `GitCliAccess` 读取当前工作区 + `RecordingModelProvider` 单响应，无网络/无真实模型/无产物写入）。【S】

## 3. moonwiki 自身离线自跑与 repowiki 同口径基线

### 3.1 自跑方式（遵守开发期禁真实模型/外网）

1. **CLI dry-run（真实 CLI，离线）**：`moon run src/mw -- generate . --dry-run --no-progress --json`（隔离 TEMP）。输出 `generate.metric eligible_files=709`、`pages_total=1`、`plan_included=1`，仅计划 `overview`；告警只有 `<6 pages`。它不写产物、不调用真实 provider。【A】
2. **离线全链路自跑回归**：`src/api/session/selfrun_test.mbt` 用真实本仓库 `GitCliAccess` 快照 + 离线假模型响应走 `Session::generate`，校验计划/证据/coverage/validation/版本/commit_reason/无夹具路径。当前实测指标（快照时点，工作区新增本交付文档后会自然增长）：`eligible=709`、`skipped=80`、`indexed=629`、`analyzed=4`、`uncovered=625`、根页 `top_k=32`、`budget=32000`、1 次模型请求、上下文 29,134 字符、上下文路径 4 个（`src/app/usecases/update.mbt`, `src/cli/artifacts.mbt`, `src/cli/publish_test.mbt`, `src/core/plan/priority.mbt`）、夹具/归档命中 0、`validation.errors=0`、`validation.warnings=0`、`tool_version="moonwiki 0.1.4"`、`commit_reason="local-directory-no-commit"`。【A】

> 注：开发期禁止真实模型 API/外网，因此未运行带真实 provider 的持久化 `mw generate`；本阶段真实产物内容质量未实测，标 `unverified`。`wiki/` 与 `.qoder/repowiki/` 是既有只读/被忽略产物，本阶段未覆盖重写；`.qoder/repowiki/knowledge/zh/_index.yaml` 的既有时间戳改动保持原样未触碰。

### 3.2 同口径形态对比（只比较可测元数据，不宣称质量）

| 指标 | 旧 `wiki/` 基线（`42c7f91` 残留产物）【A】 | 本阶段离线自跑【A】 | `.qoder/repowiki` 目标【A】 |
|---|---:|---:|---:|
| 生成页面数 | 8（含 7 个 `scripts/testdata/audit_deps/*` 夹具页） | 计划 1（仅 `overview`，夹具页 0） | 135 篇 `zh/content/**/*.md`（另有 knowledge 25 篇） |
| 文档树深度 | 1（扁平 `SUMMARY.md`） | 1（仅根页；多级页面尚未进入） | `zh/content` 下最大 4 层（含 content 根为 5 层） |
| Markdown 文件/行数 | 10 个 md 文件（8 页 + `SUMMARY.md` + `coverage.md`）；正文 1,028 行（含导航/覆盖） | 离线未落盘（假响应内容不计质量） | 内容页 135 个；68,448 行；3,511 个标题 |
| 覆盖语义 | `eligible=701, analyzed=701, skipped=0, uncovered=0`（假绿灯） | `eligible=709, analyzed=4, skipped=80, indexed=629, uncovered=625`，未覆盖带原因 | — |
| 校验计数 | 四类全 0（未运行却报 0） | Markdown 回退：`not_run=["references","mermaid","frontmatter"]`，Links 实检 0 错 | — |
| 报告诚实性 | `tool_version="moonwiki-m1"`、`commit=null` 无原因 | `tool_version="moonwiki 0.1.4"`、`commit_reason="local-directory-no-commit"` | — |
| 引用/图/链接 | 0 源码行号引用、0 图 | 未生成真实正文（`unverified`） | 报告基线（同口径脚本）：1,013 mermaid、10,175 `file://` 源码链接（8,653 带行号） |

结论：Phase 0 只关闭了"假绿灯与夹具页/错误证据"止血闭环；页面数、文档树深度、图、行号引用与内容质量尚未达到 repowiki，目标在后续 L1/L2/L3/L4 阶段，当前不得宣称已对齐。

## 4. 已知边界与未验证（不得据此宣称已闭环）

- **真实 provider 产物未验证**：真实模型调用被开发期红线禁止；`mw generate . --dry-run` 只验证计划/快照/事件；正文质量、引用行号正确率、图、页面字符密度等需真实模型或录制回放夹具，后续 L4 度量阶段补测，当前 `unverified`。
- **根页真实仓库证据多样性缺口（已被 L2-1 闭环取代）**：本阶段自跑根 `overview` 仅选中 4 个大体量块（均来自 `src/**`，未含 README/`docs/**`）；后续 L2-1 的 `ensure_source_diversity` 已按 `min(5, available_sources)` 补足不同路径证据，真实仓库 JSON 自跑回归断言至少 5 个不同源路径被引用并进入 frontmatter `sources`（见 [L2-1 交付](wiki-generation-quality-optimization-l2-1-delivery.md) §1/§4）。与固定 200 行大块相关的 L2-8 符号级分块仍待后续。
- **JSON PageIr 与最小来源数（已被 L2-1 闭环取代）**：本阶段根上下文只有 4 个不同文件，当时若切换默认 JSON 会被 `InsufficientSources` 扣留；后续通过 `ensure_source_diversity` 与页面作用域 `SourceExemption` 已解决，L2-1 已把默认协议切为严格 PageJson 并验证引用管线（见 L2-1 交付 §1/§3）。真实模型页面质量仍为 `unverified`。
- **L0-8 剩余项**：扫描顺序已在当前工作区移到选后（见 L2-1 交付 §4）；finding 严重级别分级与按文件聚合维度仍未实现。
- **测试夹具限制**：`FakeGitAccess` 对 `.json` 不推断语言，测试夹具中 JSON 清单按 `invalid_chunk_input` 跳过（已在覆盖/根页测试按实际行为断言）；生产 `platform:git` 不受影响。
- **覆盖率棘轮**：本阶段未传 `--coverage-max`，门禁显示 SKIP；未宣称覆盖率数值提升。

## 5. 下一步

后续已按报告 §7 关键路径完成 **L2-1 默认 JSON PageIr 与 `prompt_version` 一致性**（详见 [L2-1 交付记录](wiki-generation-quality-optimization-l2-1-delivery.md)）；再后续推进 **L1-1/L1-2**（`moon.pkg` 包识别与依赖边）及 L2-2/L2-3。
