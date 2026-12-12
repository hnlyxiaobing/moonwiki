# MoonWiki 审计整改开发计划（P0/P1 信任链收口）

| 项目 | 内容 |
|---|---|
| 文档版本 | v1.0 |
| 日期 | 2026-12-12 |
| 状态 | 已实现并过门禁（`moon run scripts/gate.mbtx` PASS，`moon test` 1545 passed）：P1-12、P0-1/P0-3 渲染接线、P0-2 validate 真实引用校验 + IR 侧载、P0-4 结构化 page_outcomes。**唯一剩余后续项**：让模型默认请求 PageIr JSON（`ModelRequest.schema` + prompt 对齐 + 离线 fixture 迁移），见 1.6 |
| 依据 | 外部审计报告 + [system-architecture.md](system-architecture.md) v2.0、[product-spec.md](product-spec.md) v1.0 |
| 核心指令 | **如果只做一件事，优先做 P0-1 + P0-2**（信任链：evidence_id 校验 → validate 命令 → PageIr 渲染 → 报告结构化） |

> 本文档定义审计整改的具体工作项、顺序、验收与实现设计，不改变架构文档的技术结论。依赖方向、信任域、预算、门禁等红线以项目技能 `moonwiki-dev` 与架构文档为准。

---

## 0. 信任链问题全景（审计定位）

审计报告指出当前 `evidence_id` 信任链在四个环节断裂，模型无法伪造引用这一安全不变量因此**未端到端成立**：

| # | 环节 | 现状缺陷 | 后果 |
|---|---|---|---|
| P0-1 | generate 请求/解析 | `build_model_request` 传 `schema=None`（generate.mbt:680），默认只接受 Markdown；`process_page_output` 仅当 body 恰好解析为 PageIr JSON 时才做引用校验，否则空报告合并（generate.mbt:698-713） | evidence_id 校验不是端到端：模型输出非 JSON 即绕过白名单校验 |
| P0-2 | validate 命令 | `run_validate` 构造 `ValidateOptions{ evidence:[], ir_json:None }`（commands.mbt:1500-1507）；`validate.mbt:27-30` 把 `unverified` 仅与 `snapshot==None` 绑定 | snapshot=Some 时 `unverified=false`，但引用校验被静默跳过，validate 谎称通过 |
| P0-3 | 渲染 | `RenderContext::render_page` 零生产调用；IR JSON 若解析成功会作为**原始 JSON** 发布（`process_page_output` 返回 body 原样） | 渲染器不在主路径，sources/frontmatter 不落地 |
| P0-4 | 报告 | `report.json` 的 `pages` 只有 `planned/written/failed` 三数组，无逐页结构化状态（report.mbt:183-187,597-605） | 无法从报告判断逐页 disposition |
| P1-12 | DAG 调度 | `scheduler.mbt:283` 用 `add_edge(s.node_id(), root_n)`，即 non-root **依赖** root → root 先跑，与注释/规格“root last”相反；root-last 测试因 fixture 仅产 1 步而被 `if steps>=2` 跳过 | 根页(综述)在子页之前生成，违反依赖语义 |

---

## 1. 实现顺序与验收（按信任链依赖排序）

### 1.1 批次 A：渲染接线（P0-1 + P0-3 合并，安全增量）

**改动**：`src/app/usecases/generate.mbt` `process_page_output`

- 当 `PageIr::parse_json(body)` 成功时：
  1. `validate_references(ir, snapshot, evidence)` 产出引用校验报告（已有）；
  2. 构造 `RenderContext`（`title` 从 IR 首个 heading 提取，缺省回退 `canonical_page_id`；`slug` = package_root；`order` = plan 顺序；`generated_at` = options.generated_at；`commit` = snapshot.commit()（None 时回退空字符串前先按 LocalDirectory 策略处理）；`model` = options.model_name；`language` = options.language；`confidence` 复用 IR.confidence；`sources` = 白名单解析出的接受 evidence 路径）；
  3. `RenderContext::render_page(ir)` 产出真实 Markdown（frontmatter + body）。
- 当 body 不解析为 PageIr JSON（默认 Markdown 输出）：维持原样直通，不动离线 markdown fixtures。
- **新增**：`GeneratedPage` 增加 `ir_json : String?` 字段（解析成功时携带），供 P0-2 的 validate 复用。

**验收**：IR 输出不再以原始 JSON 发布；frontmatter 带 `sources:` 白名单路径；引用校验失败仍照旧走 withheld 路径（不发布）。L0 用例覆盖“IR JSON → 渲染出带 frontmatter 的 Markdown”。**不改变 Markdown 默认路径**，避免 offline fixtures 大规模重写。

### 1.2 批次 B：validate 引用校验收口（P0-2）

**改动**：`src/app/usecases/validate.mbt`

- `unverified` 语义从“无 snapshot”改为“引用校验实际无法运行”：`snapshot==None || evidence.length()==0 || 页面 ir_json==None || ir_json 解析失败` 时置 `true`。这是对“validate 必须不能谎称全过”（architecture §6.3）的正确实现。

**改动**：`src/cli/commands.mbt` `run_validate`

- `run_validate` 已调用 `rebuild_index` 得到 snapshot；据此**重建 evidence**（用 generate 同款 `build_evidence` 逻辑，从 snapshot chunks 构造 `@model.Evidence`）填充 `options.evidence`。
- `ir_json` 从 generate 持久化的 IR 侧载文件加载（见 1.4），无则 `None`（该页 `unverified`）。
- 当 snapshot 存在、有 evidence 但某页无 IR 侧载时，该页标记 `unverified` 而非静默通过。

**验收**：`mw validate` 在 IR 侧载存在时真正执行 `validate_references`；无 IR 的页标记 `unverified`；不再出现 snapshot=Some 但引用校验从未运行却 `unverified=false` 的谎报。

### 1.3 批次 C：报告结构化 page_outcomes（P0-4）

**改动**：`src/core/reporting/report.mbt`

- `PageReport` 增加 `page_outcomes : Array[PageOutcome]`，其中 `PageOutcome { page_id : String; status : "generated"|"preserved"|"manual"|"pending"|"failed" }`。
- `pages_json` 序列化时追加 `"page_outcomes"`（按 `page_id` 稳定排序），从而自动进入 `hash_payload`/`report_hash`（additive schema-v1，沿用 `pricing`/`with_pricing` 先例，report.mbt:550-553）。
- `build_report`（generate 路径）用 `GeneratedPage.success` 填 generated/failed；`build_incremental_report`（update 路径）用现有 `IncrementalUpdateReport.page_outcomes`（update.mbt:855）映射状态词汇（`generated/preserved`→generated，`manual`→manual，`pending`→pending，`failed`→failed）。
- 更新 `src/core/reporting/report_test.mbt` 字段顺序断言（271-287）。

**验收**：`report.json` 的 `pages` 含逐页 `page_outcomes`，且 `report_hash` 覆盖之；既有字段顺序不变（additive）。

### 1.4 批次 D：IR 侧载持久化（P0-1/P0-2 的 validate 依赖）

**改动**：generate 产物写路径（`src/cli/artifacts.mbt` `generate_artifacts`）+ update 写路径（`src/cli/persist.mbt`）

- 将每页 `GeneratedPage.ir_json` 与 evidence 元数据写入 `.moonwiki/ir/<slug>.json`（确定性内容，含 schema_version=1、page_id、IR JSON、evidence ids）。
- validate 的 `run_validate` 从 `.moonwiki/ir/` 加载各页 `ir_json`。

> 备注：`.moonwiki/index/` 当前只导出 chunks.jsonl+manifest.json；IR 侧载是新增的 `.moonwiki/ir/` 目录。写入顺序遵守“产物写完并校验后 state/marker 最后提交”。

### 1.5 批次 E：DAG root-last 修正（P1-12）

**改动**：`src/app/runner/scheduler.mbt` `build_from_plan`（248-294）

- 将 fan-in 边方向翻转为 `add_edge(root_n, s.node_id())`（root 依赖每个 non-root → root 最后跑），修正注释“architecture/root-last”。

**改动**：`src/app/runner/scheduler_test.mbt`（212-264）

- 修复 fixture 使 root 节点真实产生（当前 `test_plan_for_sched(["","pkg/a"])` 因无 manifest 退化到单一 `pkg` 节点，steps==1 导致 root-last 断言被跳过）。需要能产出 `page:` 根节点的 fixture（根目录含 manifest / workspace marker），并**移除 `if steps>=2` 跳过**，使断言真正执行。

**验收**：`ready_nodes` 首轮不含 `page:`；non-root 全部 settled 后 root 才 ready；root-last 断言在真实多节点 fixture 上通过。

### 1.6 后续项（本次不做，文档化）

- **P0-1 结构化输出 schema 请求**：新增 PageIr 的 JSON-Schema 字符串并让 `build_model_request` 传 `Some(schema)` 请求 IR。这要求 provider 支持 `json_schema`（当前各 provider 只发 `response_format: {"type":"json_object"}`，见 model_openai/wire.mbt:59-86），并把 offline markdown fixtures 迁移为 IR JSON。风险与工作量最大，需独立里程碑。
- **P1-6..8（agent 消费）、P1-9..10（生成质量）、P1-11/13（预算/评审）、P2/P3（发布/验证）**：见审计报告原优先级，本次范围之外。

---

## 2. 依赖方向与红线核对（实现前逐项确认）

- core 改动（report.mbt）只加纯数据结构与序列化，不 import app/api/cli/platform；`PageOutcome` 状态枚举为纯值。
- app 改动（generate/validate/scheduler）只用 core + api 注入 SPI，不 import platform 具体实现。
- cli 改动（commands/artifacts/persist）只调 api，业务规则不进 cli。
- 信任域：evidence_id 白名单映射不变；模型不直接制造路径/行号/HTML/链接；渲染的 sources 只来自白名单解析结果。
- 预算：无新模型调用面（IR 渲染为确定性本地计算）。
- 门禁：每个批次独立提交后 `moon run scripts/gate.mbtx` 通过；`moon test` 前设隔离 TEMP。
- 提交纪律：`git add <scope>` + `git commit --only -- <scope>`，禁 `git add -A`/rebase/amend。

---

## 2.5 实现状态（2026-12-12，门禁 PASS）

| 批次 | 状态 | 关键落点 |
|---|---|---|
| A 渲染接线（P0-1/P0-3） | ✅ | `generate.mbt` `process_page_output` → `render_ir_page` → `RenderContext::render_page`；`GeneratedPage.ir_json`；对 IR 引用失败/渲染失败一律 withhold，不发布原始 JSON |
| B validate（P0-2） | ✅ | `validate.mbt` 按页判定 `unverified`（snapshot/evidence/ir_json 任一缺失）；`commands.mbt run_validate` 用 `IndexReport.evidence` + `.moonwiki/ir/*.json` 侧载，引用校验真实运行 |
| C 报告（P0-4） | ✅ | `report.mbt` `PageOutcomeStatus`/`PageOutcome`/`PageReport::with_page_outcomes` + `pages_json` 追加 `page_outcomes`（进 `report_hash`）；generate/update 三条报告构建路径接线 |
| D IR 侧载 | ✅ | `artifacts.mbt` 生成/更新写 `.moonwiki/ir/<base>.json`；`run_validate` 回读 |
| E DAG（P1-12） | ✅ | `scheduler.mbt` 边方向翻转为 `add_edge(root, non_root)`；fixture 加 `moon.mod` 使 root 节点真实产生；root-last 断言去掉 `if steps>=2` 跳过 |
| F 模型默认请求 JSON | ⏳ 后续 | 需改 `DEFAULT_SYSTEM_PROMPT`/样式约束为 IR 契约、provider `json_schema` 支持、离线 fixture 迁移，风险最高，单列里程碑 |

> 说明：“default `generate` 仍接受 Markdown”这一已知边界仍成立（见 AGENTS.md 与 docs/m4-delivery.md）：当模型返回 Markdown 时引用无法机器校验，`mw validate` 会如实标记 `unverified`，不再谎称通过。当模型返回 PageIr JSON 时，引用校验 → 渲染 → 侧载 → validate 全链路端到端成立。

---

## 3. 验收证据（每批次）

| 批次 | 证据 |
|---|---|
| A（渲染接线） | L0 用例：IR JSON body → 产出含 `---` frontmatter + `sources:` 白名单路径的 Markdown；非 IR body 直通；引用失败 withheld |
| B（validate） | L0 用例：snapshot+evidence+IR 齐全 → 执行引用校验且 `unverified=false`；缺 IR/evidence → `unverified=true` 且不谎报全过；`mw validate` 端到端 |
| C（报告） | report_test 字段顺序断言更新；`page_outcomes` 出现在 `pages_json` 且被 `report_hash` 覆盖 |
| D（侧载） | `.moonwiki/ir/` 产物存在；validate 加载成功 |
| E（DAG） | 真实多节点 root-last 断言通过；`ready_nodes` 顺序符合 root-last |
