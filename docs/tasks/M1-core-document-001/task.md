---
task_id: M1-core-document-001
title: 实现 PageIR 严格解析、Markdown 渲染与 frontmatter 生成（document 第一段）
phase: M1
zone: core
package: src/core/document
subagent: moonbit-core-dev
size: M
status: drafted
paths_write:
  - src/core/document/**
  - docs/tasks/M1-core-document-001/task.md
  - docs/tasks/M1-core-document-001/checklist.md
  - docs/tasks/M1-core-document-001/report.md
paths_read:
  - src/core/model/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M0-infra-audit-000/report.md
depends_on: []
requires: core:model@v1
provides: none
---

## 1 目标与背景

`document` 包按架构 §4.2/§5.3 与产品规格 §8.1–§8.3 包含 PageIR、渲染，以及引用/链接/frontmatter/Mermaid 四类校验。整体明显超出单任务 M，按并行方案 §2.4 拆为两段串行子任务：本任务（001）负责 **PageIR 严格解析、Markdown 渲染与 frontmatter 生成**；`M1-core-document-002` 负责 **四类校验**并冻结 `core:document@v1`。

本任务交付 IR/渲染子集，**不冻结外部契约**（`provides: none`）；`core:document@v1` 在 002 合并后整体登记。

## 2 职责边界

- 做：
  1. 核对 `core:model@v1` 已冻结且实现与 `.mbti` 一致；不一致置 `blocked` 并走 ICR。
  2. 创建 `src/core/document/moon.pkg`，仅 import `hnlyxiaobing/moonwiki/src/core/model` 与必要标准库；不 import 上层区。
  3. 定义 PageIR 数据模型（对应架构 §5.3）：`schema_version`、`page_id`、`confidence`（high/medium/low）、`blocks[]`；块类型至少含 `heading`（level+text）、`claim`（kind=fact/inference、text、evidence_ids）、纯文本/段落；不得引入可执行内容块。
  4. 严格 JSON 解析：拒绝未知字段、重复键、越界值（如 heading level 越界、空 text、非法 confidence、fact 无 evidence 不在此处裁决但结构必须保留）；不使用正则“抢救”正文；解析失败返回可诊断 `DocumentError`。
  5. 渲染：把 PageIR 渲染为 Markdown 正文；普通文本按纯文本转义，禁止原始 HTML/脚本/`javascript:`/data URI/远程图片；heading 输出 `#` 层级；claim 输出正文（引用链接由 `LinkResolver` 在 002 校验阶段生成，本段可先输出可读的 `path:Lx-Ly` 纯文本占位，但不得伪造链接）。
  6. frontmatter 生成：按产品规格 §8.1 输出 `title/slug/order/generated_at/commit/model/language/confidence/sources`；这些字段由系统参数注入，模型 IR 不得覆盖；`generated_at`、`commit` 等由调用方传入（本包不读时钟/Git）。
  7. 所有输出确定：同一 `(page_ir, render_context)` 输入产出相同字节；排序与换行规则显式定义。
  8. 为所有公开类型/函数写文档注释与黑盒 L0 测试（`@document.` 限定）。
- 不做：
  - 不实现引用存在性、链接解析、frontmatter 合规、Mermaid AST 四类校验（属于 002）。
  - 不调用模型/embedding；不读文件系统、网络、环境变量、时钟、随机源。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约：`core:model@v1`（`RepoPath`、`Evidence`、`ModelError`），以 `.mbti` 为准。
- 权威来源：架构 §5.3（页面 IR、严格 JSON、禁止原始 HTML/脚本/远程图片）、产品规格 §8.1（frontmatter 字段）。
- 精确类型名与签名以最终 `.mbti` 为准，但不得削弱不变量。

## 4 交付物

1. `src/core/document/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码：IR 类型、严格 JSON 解析、渲染、frontmatter、错误。
3. 同包黑盒 `*_test.mbt`，覆盖全部公开函数与下述不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/core/document/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，记录实际命令、退出码、用例数与偏差。
6. `task.md` 仅允许在 §7 追加执行记录。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-document-001 --base main` → `[GATE] PASS`。
2. `moon test src/core/document -v` 全部通过；本包用例数 ≥ 30，0 个测试视为失败。
3. `moon info` 生成 `src/core/document/pkg.generated.mbti` 并与源码同一提交；删除行 = 0（新包首次为新文件）。
4. 契约提供物（本段子集，公开 API 均需文档注释与 L0 用例）——
   - 合法 IR 解析成功；未知字段、重复键、越界 heading level、空 text、非法 confidence 分别被拒；
   - fact/inference 结构保留，未被静默丢弃；
   - 渲染输出无原始 HTML、无 `javascript:`/data URI/远程图片；
   - heading 层级与 `#` 数量一致；换行/末尾格式确定；
   - frontmatter 字段齐全且顺序稳定；模型 IR 无法覆盖 `title/slug/order/generated_at/commit/model/language/confidence/sources`；
   - 同一输入两次渲染字节相等。
5. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval`。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无“占位/待补/TODO”，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止 import 上层区或访问文件系统/网络/环境/时钟/随机源。
- 禁止调用真实模型/embedding API。
- 禁止手工编辑 `.mbti`；禁止删除或改义 `core:model@v1` 既有公开符号。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言；禁止用正则从模型文本“抢救”结构。

## 7 执行记录（子 Agent 填写）

- 开始时间：2026-12-10T11:25+08:00
- 实际执行目录 / worktree：`D:\MoonBit\moonwiki\.worktrees\M1-core-document-001`（分支 `task/M1-core-document-001`）
- `core:model@v1` 核对结果：已冻结且一致；`src/core/model/pkg.generated.mbti` 含 `RepoPath`、`Evidence`、`ModelError`
- 关键决策（IR 块类型与转义规则）：块类型仅 `heading`/`claim`/`paragraph`；fact 与 inference 结构保留，inference 渲染为 `> 推断：`；`&<>` 转 HTML 实体，其余 ASCII 标点做 CommonMark 反斜杠转义；frontmatter 九字段只取 `RenderContext`
- `.mbti` 核对：`moon info` 生成 `src/core/document/pkg.generated.mbti`，未手改，与源码同一提交（提交 `5d643355d690ee1af1f39386a138107897e9eb97`）
- 偏差说明：未输出 `path:Lx-Ly` 证据占位（IR 无 path/line，ids 保留给 002 的 LinkResolver）；接受空 blocks；claim 内重复 evidence_id 原样保留；四类校验与 5 源文件/fact 证据裁决属 002。详见 `report.md §5`
- G1 自检结果：`[GATE] PASS`（fmt/check -d/test/audit/whitelist 全 PASS，15 个变更文件均在 `paths_write`）；包内 L0 `56/56`，全仓 `165/165`，`audit_deps` violations=0
- G3 修复：2 个 blocker 已修复并新增 6 个 L0 用例（JSON 嵌套深度上限 64；slug/sources 拒绝 C0/C1、DEL、U+2028/U+2029），未改动既有断言；修复提交 `834053f99bc9a49854851e03e370d17d03347f61`，复跑 gate `[GATE] PASS`，详见 `report.md §7`
