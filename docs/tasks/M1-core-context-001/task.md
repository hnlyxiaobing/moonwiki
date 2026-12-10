---
task_id: M1-core-context-001
title: 实现证据表、上下文打包与版本化 prompt
phase: M1
zone: core
package: src/core/context
subagent: moonbit-core-dev
size: M
status: dispatched
paths_write:
  - src/core/context/**
  - docs/tasks/M1-core-context-001/task.md
  - docs/tasks/M1-core-context-001/checklist.md
  - docs/tasks/M1-core-context-001/report.md
paths_read:
  - src/core/model/**
  - src/core/retrieval/**
  - src/core/document/**
  - src/core/reporting/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
depends_on: []
requires:
  - core:model@v1
  - core:retrieval@v1
  - core:document@v1
  - core:reporting@v1
provides: core:context@v1
acceptance:
  - moon run scripts/gate.mbtx --task M1-core-context-001 --base main
  - moon test src/core/context -v
  - moon check -d
  - moon run scripts/audit_deps.mbtx --root .
---

## 1 目标与背景

在 `src/core/context` 实现 `core:context@v1`：架构 §12 包布局定义的「证据表、上下文打包、版本化 prompt」。消费 `retrieval` 的 BM25/RRF 检索结果、`document` 的 PageIR、`reporting` 的覆盖与报告，构造对单页面生成模型友好的证据上下文（evidence table → context pack → versioned prompt）。证据以 `evidence_id` 白名单映射，不得让模型直接制造路径、行号、裸 HTML 或受限 Mermaid 指令。对应架构 §5.3（页面 IR）、§13-6（引用必须走 evidence_id 白名单）、产品规格 US-3（范围与覆盖）、US-6（检索索引）。

纯函数包：不调用模型、不读时钟/环境/随机。evidence 的白名单映射由调用方注入。

## 2 职责边界

- 做：
  1. 核对 `core:model@v1`、`core:retrieval@v1`、`core:document@v1`、`core:reporting@v1` 已冻结且实现与 `.mbti` 一致。
  2. 创建 `src/core/context/moon.pkg`，仅 import 上述 4 个 core 包与必要标准库。
  3. 定义 `EvidenceTable`（chunks + page IRs + 覆盖条目，每个条目有 `evidence_id`、类型、文本、元信息）、`ContextPack`（单页面生成的完整上下文：系统提示 + 证据表 + 风格约束）、`VersionedPrompt`（prompt 模板版本 + 参数 + 哈希）。
  4. 证据选择：按 RRF 分数 top-K chunk + 相关 PageIR 摘要 + 覆盖条目；超限按分数截断，保留 `evidence_id` 白名单。
  5. context 打包：系统提示（固定字段，不含环境/时钟）、每页独立证据条目、风格约束（默认中文 Markdown、代码块保留）；打包结果固定顺序稳定排序。
  6. prompt 版本化：版本号递增（`v1` / `v2` / ...），参数（`{page_path}`、`{evidence_block}` 等）固定；**不得**把真实路径、行号、URL 或行内代码片段作为参数值写入哈希；versioned prompt 输入哈希只覆盖版本 + 参数键 + 选择过的 evidence_id 集合。
  7. 安全探针：检测证据表中是否含 `javascript:`、裸 `<script>`、受限 Mermaid（classDiagram stateDiagram 之外的）、`.moonwiki.toml` 路径条目；有则返回 `ContextError`。
  8. 所有公开类型与函数写文档注释；同包黑盒 L0 测试（`@context.` 限定）。

- 不做：
  - 不 import `core/plan`、`core/change` 或任何未冻结契约；不含 SPI。
  - 不调用模型、不读时钟/随机/环境/网络/文件系统。
  - 不实现 evidence_id 白名单的来源（由调用方注入）、不做索引读写（归 platform）。
  - 不实现 BM25/RRF 算法（由 retrieval 负责）、不做 PageIR 渲染（由 document 负责）。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约 `core:model@v1`（`RepoPath`、`Snapshot`、`ModelError`）、`core:retrieval@v1`（`Chunk`、`Bm25Index`、RRF 结果）、`core:document@v1`（`PageIr`、`ValidationReport`、四类校验）、`core:reporting@v1`（`Report`、`CoverageSummary`）。
- 注入：evidence_id 白名单（`Map[String, (RepoPath, Int)]`）、prompt 模板（版本化）、单页面 token 上限。
- 权威规则：架构 §5.3、§13-6（evidence_id 白名单）、§13-1（不信任仓库内容）；产品规格 US-3、US-6、§13（对抗性矩阵）。

## 4 交付物

1. `src/core/context/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码（类型、证据表、选择器、context 打包、版本化 prompt、安全探针）。
3. 同包黑盒 `*_test.mbt`（`@context.` 限定），覆盖全部公开函数与不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/core/context/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，记录实际命令、退出码、用例数与偏差。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-context-001 --base main` → `[GATE] PASS`。
2. `moon test src/core/context -v` 全部通过；本包用例数 ≥ 25，0 个测试视为失败。
3. `moon check -d` 退出 0；`moon info` 生成 `.mbti` 并与源码同一提交；本包为新增契约，删除行 = 0。
4. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 app / 根 api / cli / platform / eval。
5. 契约提供物：公开 API 清单 + 每条不变量至少一个 L0 用例——
   - 证据条目必须有 evidence_id；缺失返回 `ContextError`；
   - context pack 固定顺序稳定排序（RepoPath::compare）；同一输入恒等；
   - prompt 哈希只覆盖版本 + 参数键 + evidence_id 集合；真实路径变化不改变哈希（哈希输入不含路径文本）；
   - `javascript:` / 裸 `<script>` / 受限 Mermaid / `.moonwiki.toml` 路径触发 `ContextError`；
   - 空证据表返回空 ContextPack 且不 panic；
   - 单页面 token 超限时按 RRF 分数从低到高截断，保留的条目顺序稳定；
   - PageIR 校验结果（四类校验）作为证据条目被 context pack 包含。
6. `git diff --name-only main..HEAD`（merge-base 口径）与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无「占位 / 待补 / TODO」，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止调用模型 / embedding API；禁止联网、读盘、读时钟 / 随机 / 环境变量。
- 禁止手工编辑 `.mbti`；禁止删除或改义上游冻结契约的公开符号。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言。
- 禁止新增公共 Port / SPI / 全局可变状态 / 环境开关。

## 7 执行记录（子 Agent 填写）
