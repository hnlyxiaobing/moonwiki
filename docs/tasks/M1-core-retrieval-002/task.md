---
task_id: M1-core-retrieval-002
title: 实现 BM25 索引与 RRF 融合并冻结 core:retrieval@v1（retrieval 第二段）
phase: M1
zone: core
package: src/core/retrieval
subagent: moonbit-core-dev
size: M
status: drafted
paths_write:
  - src/core/retrieval/**
  - docs/tasks/M1-core-retrieval-002/task.md
  - docs/tasks/M1-core-retrieval-002/checklist.md
  - docs/tasks/M1-core-retrieval-002/report.md
paths_read:
  - src/core/model/**
  - src/core/retrieval/**
  - src/core/graph/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M0-infra-audit-000/report.md
  - docs/tasks/M1-core-retrieval-001/report.md
depends_on:
  - M1-core-retrieval-001
requires: core:model@v1
provides: core:retrieval@v1
---

## 1 目标与背景

在 `M1-core-retrieval-001` 交付的 chunk 与分词之上，实现 `retrieval` 包的第二段：BM25 倒排索引与排序、RRF（Reciprocal Rank Fusion）融合，并冻结 `core:retrieval@v1`。对应产品规格 §5.4（默认 BM25，可选 embedding，RRF 融合）、§8.4（索引契约 schema v1）、架构 §4.2。

本任务只消费 `001` 的源码与公开 API；不得改义或删除 001 已提交的公开符号（只允许 additive）。`core:retrieval@v1` 在本次合并后整体冻结。

## 2 职责边界

- 做：
  1. 核对 `M1-core-retrieval-001` 已合并、`src/core/retrieval` 的 chunk/分词公开 API 与 `.mbti` 一致；不一致置 `blocked` 并走 ICR。
  2. 复用 001 的 `Chunk`/`tokenize`，不重复实现切分与分词。
  3. 定义 `Bm25Params`（`k1`、`b`、默认值显式写在公开常量或构造器中）与倒排索引结构；索引可确定性序列化为内存表示（schema v1），不写盘。
  4. 纯函数 `build_index(chunks, params) -> Index` 与 `search(index, query_tokens, limit) -> Array[ScoredChunk]`：实现标准 BM25（词频饱和、文档长度归一、IDF）；同分按 chunk `id`/路径字典序稳定排序。
  5. 定义 RRF：`fuse(rankings, k) -> Array[FusedResult]`，默认 `k = 60` 且显式可配置；接受 BM25 排名与可选向量排名的“已排序 id 列表”，本包不做 embedding、不调用模型。
  6. 输入为空索引、空查询、查询词全未命中、单一排名列表、重复 id 排名等边界必须返回确定结果或可诊断错误，不 panic。
  7. 所有参数显式；不读环境变量、时钟、随机源；同输入同输出。
  8. 为全部新增公开类型/函数写文档注释与黑盒 L0 测试（`@retrieval.` 限定）。
- 不做：
  - 不实现 embedding/向量计算或真实 provider；向量排名只作为可选输入列表。
  - 不重写或改义 001 的 chunk/分词公开 API。
  - 不读文件系统、网络、环境变量、时钟、随机源。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约：`core:model@v1`；任务级依赖 `M1-core-retrieval-001` 的 chunk/分词源码与 `.mbti`。
- 权威来源：产品规格 §5.4、§8.4；架构 §4.2。
- 精确类型名与签名以最终 `.mbti` 为准，但不得削弱不变量。

## 4 交付物

1. 在既有 `src/core/retrieval/moon.pkg` 基础上仅按需追加标准库 import（不改 `moon.mod`）。
2. 新增 `.mbt` 源码：BM25 索引/评分、RRF 融合、错误；不得把 001 的文件整体重写。
3. 同包黑盒 `*_test.mbt`，覆盖新增公开函数与下述不变量。
4. 更新后由 `moon info` 生成并与源码同一提交的 `src/core/retrieval/pkg.generated.mbti`；相对 001 基线删除行必须为 0（只增不改）。
5. `checklist.md`、`report.md`，记录实际命令、退出码、用例数与偏差。
6. `task.md` 仅允许在 §7 追加执行记录。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-retrieval-002 --base main` → `[GATE] PASS`。
2. `moon test src/core/retrieval -v` 全部通过；包内总用例数 ≥ 60（001 的 ≥30 + 本任务新增 ≥30），0 个测试视为失败。
3. `moon info` 生成 `.mbti` 并与源码同一提交；相对 `M1-core-retrieval-001` 合并提交的 `.mbti` 删除行 = 0。
4. 契约提供物：下列公开 API 均有文档注释，且每条不变量有对应 L0 用例——
   - BM25：IDF 随文档频率单调变化；TF 饱和；`b` 控制长度归一；`k1` 边界（0 与正值）行为确定；
   - 排序：同分按 `id`/路径字典序稳定；
   - 空索引、空查询、全未命中返回确定结果（空或专用错误）；
   - RRF：两列表融合顺序正确；`k` 参数生效；重复 id 计分确定；单列表退化为原顺序；
   - 融合结果确定性：同输入两次 `Eq` 相等；
   - 索引序列化 schema v1 字段与产品规格 §8.4 对齐（内存表示，不写盘）。
5. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval`。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无“占位/待补/TODO”，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止 import 上层区或访问文件系统/网络/环境/时钟/随机源。
- 禁止调用真实模型/embedding API；向量排名必须是调用方传入的纯数据。
- 禁止重写、删除或改义 001 已提交的公开 API；只允许新增（additive）。
- 禁止手工编辑 `.mbti`。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言。

## 7 执行记录（子 Agent 填写）

- 开始时间：2026-12-10（Asia/Shanghai）
- 实际执行目录 / worktree：`d:\MoonBit\moonwiki\.worktrees\M1-core-retrieval-002`，分支 `task/M1-core-retrieval-002`，基线 `main=a3ee86c`
- `M1-core-retrieval-001` 核对结果：已合并进 `main`；chunk/分词源码与 `.mbti` 一致；`requires: core:model@v1` 已冻结，未触发 ICR
- 关键决策（BM25 参数与 RRF 默认 k）：`k1=1.2`、`b=0.75`（公开常量 + `Bm25Params::default`）；`DEFAULT_RRF_K=60`；IDF 用 `ln(1+(N-df+0.5)/(df+0.5))`；字典序排序使用 `String::lexical_compare`
- `.mbti` 核对（删除行 = 0）：`moon info` 生成并随源码提交；`git diff main -- src/core/retrieval/pkg.generated.mbti` 删除行 = 0
- 偏差说明：Setext 标题仍在 v1 范围外；`Chunk::make` 保持区间形态校验，严格文本行数校验由新增 `Chunk::make_checked` 承担（`chunk_file` 已改用）；分词 Unicode 启发式沿用 001；详细声明见 `report.md` §8
- G1 自检结果：`[GATE] PASS`（fmt / check --deny-warn / test / dependency audit / whitelist audit）；`moon test src/core/retrieval` 111/111，全量 421/421；`audit: packages=6 violations=0`；实现提交 `97630b8c5fd9e11f345cca8e5be4ff6e96988244`
