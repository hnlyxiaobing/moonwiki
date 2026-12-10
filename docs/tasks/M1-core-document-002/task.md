---
task_id: M1-core-document-002
title: 实现引用/链接/frontmatter/Mermaid 四类校验并冻结 core:document@v1（document 第二段）
phase: M1
zone: core
package: src/core/document
subagent: moonbit-core-dev
size: M
status: drafted
paths_write:
  - src/core/document/**
  - docs/tasks/M1-core-document-002/task.md
  - docs/tasks/M1-core-document-002/checklist.md
  - docs/tasks/M1-core-document-002/report.md
paths_read:
  - src/core/model/**
  - src/core/document/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M0-infra-audit-000/report.md
  - docs/tasks/M1-core-document-001/report.md
depends_on:
  - M1-core-document-001
requires: core:model@v1
provides: core:document@v1
---

## 1 目标与背景

在 `M1-core-document-001` 交付的 PageIR 与渲染之上，实现 `document` 包的第二段：引用、链接、frontmatter、Mermaid 四类校验，并冻结 `core:document@v1`。对应架构 §5.3、§8.4、§9.2，产品规格 §8.1–§8.3。

本任务只消费 `001` 的源码与公开 API；不得改义或删除 001 已提交的公开符号（只允许 additive）。`core:document@v1` 在本次合并后整体冻结。

## 2 职责边界

- 做：
  1. 核对 `M1-core-document-001` 已合并、`src/core/document` 的 IR/渲染公开 API 与 `.mbti` 一致；不一致置 `blocked` 并走 ICR。
  2. **引用校验**：`fact` claim 至少一个已知 `evidence_id`；`inference` 必须显式标注、可有证据但不得伪装成事实；每页至少引用 5 个不同源文件，天然不足时记录**显式豁免**而不伪造；证据必须存在于调用方提供的 `Snapshot` 且 `@model.Snapshot::check_evidence` 通过。
  3. **链接校验**：实现 `LinkResolver` 三档策略（`relative`/`remote`/`none`）；`remote` 必须绑定已解析 commit；拒绝 `javascript:`、data URI、原始 HTML、模型自创链接；`none` 仍保留可读 `path:Lx-Ly` 文本。
  4. **frontmatter 校验**：必填字段与类型、`slug`/`order` 合法性、`generated_at` 格式、`sources` 去重排序、系统字段不得被模型覆盖。
  5. **Mermaid 校验**：仅允许 `flowchart`、`sequenceDiagram`、`classDiagram`、`stateDiagram`、`erDiagram` 五类；拒绝 `click`、`init` directive、回调与任意 HTML；确定性序列化；校验失败不输出坏图，返回可诊断错误/警告。
  6. 定义 `ValidationReport`：errors（阻断）与 warnings（可降级）分级，按稳定顺序输出；同一输入重复校验结果 `Eq` 相等。
  7. 所有校验为纯函数；证据/commit/时间由调用方传入，不读盘、不读时钟。
  8. 为全部新增公开类型/函数写文档注释与黑盒 L0 测试（`@document.` 限定）。
- 不做：
  - 不重写或改义 001 的 IR/渲染公开 API。
  - 不调用模型/embedding；不读文件系统、网络、环境变量、时钟、随机源。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约：`core:model@v1`（`Snapshot`、`Evidence`、`RepoPath`），以 `.mbti` 为准；任务级依赖 `M1-core-document-001` 的 IR/渲染源码与 `.mbti`。
- 权威来源：架构 §5.3（引用/链接/Mermaid）、§9.2（内容安全）、产品规格 §8.1–§8.3。
- 精确类型名与签名以最终 `.mbti` 为准，但不得削弱不变量。

## 4 交付物

1. 在既有 `src/core/document/moon.pkg` 基础上仅按需追加标准库 import（不改 `moon.mod`）。
2. 新增 `.mbt` 源码：引用校验、链接解析、frontmatter 校验、Mermaid AST 校验、报告类型；不得整体重写 001 文件。
3. 同包黑盒 `*_test.mbt`，覆盖新增公开函数与下述不变量。
4. 更新后由 `moon info` 生成并与源码同一提交的 `pkg.generated.mbti`；相对 001 基线删除行必须为 0。
5. `checklist.md`、`report.md`，记录实际命令、退出码、用例数与偏差。
6. `task.md` 仅允许在 §7 追加执行记录。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-document-002 --base main` → `[GATE] PASS`。
2. `moon test src/core/document -v` 全部通过；包内总用例数 ≥ 65（001 的 ≥30 + 本任务新增 ≥35），0 个测试视为失败。
3. `moon info` 生成 `.mbti` 并与源码同一提交；相对 `M1-core-document-001` 合并提交的 `.mbti` 删除行 = 0。
4. 契约提供物：下列公开 API 均有文档注释，且每条不变量有对应 L0 用例——
   - 引用：fact 无 evidence_id 被拒；inference 显式标注通过；未知/不存在 evidence_id 被拒；`content_hash` 不匹配被拒；<5 个源文件触发豁免记录而非伪造；
   - 链接：`relative`/`remote`/`none` 三档输出正确；`remote` 缺 commit 被拒；`javascript:`、data URI、原始 HTML、远程图片、自创链接被拒；
   - frontmatter：缺字段/类型错误/非法 slug/order/`generated_at` 被拒；`sources` 去重排序；模型覆盖系统字段被拒；
   - Mermaid：五类合法图通过；`click`/`init`/回调/HTML 被拒；序列化确定；失败不输出坏图；
   - `ValidationReport` 分级与顺序稳定；同输入两次校验 `Eq` 相等。
5. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval`。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无“占位/待补/TODO”，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止 import 上层区或访问文件系统/网络/环境/时钟/随机源。
- 禁止调用真实模型/embedding API。
- 禁止重写、删除或改义 001 已提交的公开 API；只允许新增（additive）。
- 禁止手工编辑 `.mbti`。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言；禁止放行 `javascript:`/原始 HTML/受限 Mermaid 指令。

## 7 执行记录（子 Agent 填写）

- 开始时间：2026-12-10
- 实际执行目录 / worktree：`D:\MoonBit\moonwiki\.worktrees\M1-core-document-002`，分支 `task/M1-core-document-002`
- `M1-core-document-001` 核对结果：已合并（main = `a3ee86c`）；`src/core/document` IR/渲染公开 API 与
  `.mbti` 一致；`requires: core:model@v1` 的 `Snapshot`/`Evidence`/`RepoPath`/`check_evidence` 均可用。
  源码提交 `860f6e0`（源码 + 测试 + `pkg.generated.mbti` 同一提交）。
- 关键决策（LinkResolver 默认与 Mermaid 白名单）：`LinkResolver` 默认 `relative`、前缀 `../`（非空自动补 `/`）；
  `remote` 强制已解析 commit 且 base 必须是绝对 http(s)（拒绝 javascript:/data:/协议相对/裸 HTML）；
  `none` 仅保留 `path:Lx-Ly`。Mermaid 仅接受 `flowchart`/`sequenceDiagram`/`classDiagram`/`stateDiagram`/`erDiagram`，
  拒绝 click、`%%{` directive、callback/onclick/href、javascript:/data: 与裸 HTML，输出行归一化后确定性序列化。
- `.mbti` 核对（删除行 = 0）：`git diff main -- src/core/document/pkg.generated.mbti` 删除行 0、新增 141 行，未手改。
- 偏差说明：见 `report.md §6`（heading level 变体受 `Int32` payload 限制未携带块路径；
  frontmatter 校验消费 `FrontmatterDraft` 而非解析 YAML；Mermaid 禁用词为安全优先的子串匹配；
  `stateDiagram-v2` 按规格不接受）。
- G1 自检结果：`[GATE] PASS`；`moon test src/core/document -v` 118 passed / 0 failed（G3 major 修复后）；
  全仓 426 passed；`moon check -d` 零诊断；`audit: packages=6 violations=0`；whitelist 审计通过
  （19 个文件，全部在 `paths_write`）。G3 major 修复提交 `b7027d7`，证据见 `report.md §8`。
