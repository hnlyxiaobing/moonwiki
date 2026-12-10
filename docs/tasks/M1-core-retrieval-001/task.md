---
task_id: M1-core-retrieval-001
title: 实现确定性 chunk 切分与分词（retrieval 第一段）
phase: M1
zone: core
package: src/core/retrieval
subagent: moonbit-core-dev
size: M
status: drafted
paths_write:
  - src/core/retrieval/**
  - docs/tasks/M1-core-retrieval-001/task.md
  - docs/tasks/M1-core-retrieval-001/checklist.md
  - docs/tasks/M1-core-retrieval-001/report.md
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

`retrieval` 包按产品规格 §5.4/§8.4 包含 chunk、分词、BM25、RRF。整体明显超出单任务 M，按并行方案 §2.4 拆为两段串行子任务：本任务（001）负责 **chunk 切分与确定性分词**；`M1-core-retrieval-002` 负责 **BM25 索引与 RRF 融合**并冻结 `core:retrieval@v1`。

本任务交付 chunk/分词子集，**不冻结外部契约**（`provides: none`），避免同一包出现两个契约提供者；`core:retrieval@v1` 在 002 合并后整体登记。

## 2 职责边界

- 做：
  1. 核对 `core:model@v1` 已冻结且实现与 `.mbti` 一致；不一致置 `blocked` 并走 ICR。
  2. 创建 `src/core/retrieval/moon.pkg`，仅 import `moonwiki/moonwiki/src/core/model` 与必要标准库；不 import 上层区。
  3. 定义 chunk 数据模型（对应产品规格 §8.4 `chunks.jsonl` schema v1）：`schema_version`、`id`、`path`、`start_line`、`end_line`、`language`、`kind`、`heading_path`、`content_hash`、`text`。`id` 形如 `path#Lstart-Lend`，由内容与定位确定性生成。
  4. 纯函数 `chunk_file(input, policy) -> Result[Array[Chunk], RetrievalError]`：输入为调用方提供的文件路径、语言、文本与 `content_hash`（本包不读盘、不算加密哈希）；按行区间切分，遵守最大行数/最大字节上限；行号为 1-based 闭区间且必须落在文本真实行范围内。
  5. 文档类文件识别 heading 层级并生成 `heading_path`；代码类文件 `kind = code`，文档类 `kind = doc`，其余按输入 `FileKind` 映射。
  6. 纯函数 `tokenize(text, policy) -> Array[Token]`：确定性、语言无关；拆分标识符的 camelCase/snake_case、统一小写、保留 Unicode 字母数字；同一输入产出稳定顺序与频次。策略字段显式（最小 token 长度、是否拆分标识符、停用词表为空时不得内置隐式停用词）。
  7. 所有上限、长度与小写规则显式参数化，禁止环境变量/时钟/随机默认值。
  8. 空文本、非法行区间、超限输入返回可诊断 `RetrievalError`，不 panic。
  9. 为所有公开类型/函数写文档注释与黑盒 L0 测试（`@retrieval.` 限定）。
- 不做：
  - 不实现 BM25、倒排索引、RRF、向量/embedding 或检索排序（属于 002）。
  - 不读文件系统、网络、环境变量、时钟、随机源；不计算 SHA-256。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约：`core:model@v1`（`RepoPath`、`FileEntry`、`FileKind`、`ModelError`），以 `.mbti` 为准。
- 权威来源：产品规格 §5.4（检索范围）、§8.4（chunks.jsonl schema v1）；架构 §4.2（retrieval：chunk、分词、BM25、RRF）。
- 文件文本与 `content_hash` 由调用方提供；本包不读盘。
- 精确类型名与签名以最终 `.mbti` 为准，但不得削弱不变量。

## 4 交付物

1. `src/core/retrieval/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码：chunk 模型、切分、分词、错误。
3. 同包黑盒 `*_test.mbt`，覆盖全部公开函数与下述不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/core/retrieval/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，记录实际命令、退出码、用例数与偏差。
6. `task.md` 仅允许在 §7 追加执行记录。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-retrieval-001 --base main` → `[GATE] PASS`。
2. `moon test src/core/retrieval -v` 全部通过；本包用例数 ≥ 30，0 个测试视为失败。
3. `moon info` 生成 `src/core/retrieval/pkg.generated.mbti` 并与源码同一提交；删除行 = 0（新包首次为新文件）。
4. 契约提供物（本段子集，公开 API 均需文档注释与 L0 用例）——
   - chunk 行号覆盖：切分后各 chunk 行区间连续无缝、无越界、无重叠；
   - 单行超长文本与最大字节上限的确定性处理；
   - `id` 形如 `path#Lstart-Lend` 且同内容同定位稳定；`schema_version = 1`；
   - 文档 heading 层级生成正确 `heading_path`；无 heading 时为空；
   - `kind` 映射：代码/文档/其他；
   - 分词：camelCase/snake_case 拆分、大小写归一、Unicode 字母数字保留；
   - 分词确定性：同输入两次结果相等；最小长度阈值生效；
   - 空文本、非法行区间（0 或倒置）返回 `Err`。
5. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval`。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无“占位/待补/TODO”，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止 import 上层区或访问文件系统/网络/环境/时钟/随机源。
- 禁止调用真实模型/embedding API；不得在 001 内实现 BM25/RRF。
- 禁止手工编辑 `.mbti`；禁止删除或改义 `core:model@v1` 既有公开符号。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言。

## 7 执行记录（子 Agent 填写）

- 开始时间：
- 实际执行目录 / worktree：
- `core:model@v1` 核对结果：
- 关键决策（chunk 边界与分词规则）：
- `.mbti` 核对：
- 偏差说明：
- G1 自检结果：
