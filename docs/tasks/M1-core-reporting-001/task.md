---
task_id: M1-core-reporting-001
title: 实现 report.json 契约、覆盖率汇总与确定性序列化
phase: M1
zone: core
package: src/core/reporting
subagent: moonbit-core-dev
size: M
status: merged
paths_write:
  - src/core/reporting/**
  - docs/tasks/M1-core-reporting-001/task.md
  - docs/tasks/M1-core-reporting-001/checklist.md
  - docs/tasks/M1-core-reporting-001/report.md
paths_read:
  - src/core/model/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M1-core-document-002/report.md
depends_on: []
requires: core:model@v1
provides: core:reporting@v1
---

## 1 目标与背景

在 `src/core/reporting` 实现 `core:reporting@v1`：定义 `report.json` 契约与确定性序列化，汇总工具/模型/provider/commit、计划与实际页面、阶段耗时、token 与成本、四类校验结果计数、覆盖率（eligible / analyzed / skipped / skipped_reasons）、警告与错误、是否部分完成；同时定义 scope/index manifest 结构。对应产品规格 §8.5（报告契约）、§5.2（输出范围）、架构 §4.2（reporting 包职责）、§5.2（计划与指纹）。

四类校验结果以 reporting **自有结构**由调用方注入，本包不 import `core/document`，保持依赖区方向。

## 2 职责边界

- 做：
  1. 核对 `core:model@v1` 已冻结且实现与 `.mbti` 一致；不一致置 `blocked` 走 ICR。
  2. 创建 `src/core/reporting/moon.pkg`，仅 import `hnlyxiaobing/moonwiki/src/core/model` 与必要标准库。
  3. 定义 `ReportInput` / `Report`：工具版本、模型、provider、语言、commit；计划页面与实际页面；阶段耗时；输入/输出 token 与成本；四类校验计数；覆盖率；警告/错误；`cost_capped` 与 `partial` 标志。
  4. 定义 reporting 自有校验结构（如 `ValidationSummary`），调用方注入逐项计数与条目；不得 import `core/document` 或复制其类型。
  5. 覆盖率汇总：以 `Snapshot.entries` 的 `eligible` 为分母基准，结合调用方注入的 analyzed / skipped 计算计数；同一路径不得重复计入；`skipped_reasons` 稳定聚合。
  6. 确定性序列化：固定字段序、稳定数组排序（路径按 `RepoPath::compare`，其余按稳定键）；时间戳、run ID、事件顺序与估算费用不进入 `report_hash`。
  7. 定义 scope/index manifest 结构：索引 schema 版本、commit、语言、统计，字段与 `manifest.json` 契约一致。
  8. 所有公开类型与函数写文档注释；同包黑盒 L0 测试（`@reporting.` 限定）。

- 不做：
  - 不 import `core/document`、`app`、根 `api`、`cli`、`platform`、`eval`。
  - 不实现引用/链接/frontmatter/Mermaid 校验逻辑本身，只消费调用方注入的计数。
  - 不读盘 / 网络 / 环境 / 时钟 / 随机；不写文件（序列化返回字符串）。
  - 不实现 CLI 输出、事件 sink 或预算账本。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约 `core:model@v1`：`Snapshot`、`FileEntry`、`RepoPath`、`SourceKind`，以 `.mbti` 为准。
- 调用方注入：页面计划/实际页面 ID、阶段耗时、usage 与成本、四类校验计数、覆盖率分析结果、警告/错误、`cost_capped` / `partial`。
- 权威规则：产品规格 §8.5、§5.2；架构 §4.2、§5.2。
- 时间戳可以出现在报告文本中，但不得进入 `report_hash`；哈希只覆盖确定的语义字段。

## 4 交付物

1. `src/core/reporting/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码（报告类型、覆盖率汇总、确定性序列化、manifest）。
3. 同包黑盒 `*_test.mbt`（`@reporting.` 限定），覆盖全部公开函数与下述不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/core/reporting/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，记录实际命令、退出码、用例数与偏差。
6. `task.md` 仅允许在 §7 追加执行记录。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-reporting-001 --base main` → `[GATE] PASS`。
2. `moon test src/core/reporting -v` 全部通过；本包用例数 ≥ 30，0 个测试视为失败。
3. `moon check -d` 退出 0；`moon info` 生成 `src/core/reporting/pkg.generated.mbti` 并与源码同一提交；本包为新增契约，删除行 = 0。
4. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval`/`core/document`。
5. 契约提供物：公开 API 清单（类型、函数、不变量）写入 report.md，且每条不变量至少一个 L0 用例——
   - `report.json` 覆盖产品规格 §8.5 全部字段，无字段缺失；
   - 同一输入两次序列化字节相等；字段顺序稳定；
   - 时间戳 / run ID / 事件顺序变化不改变 `report_hash`；
   - eligible / analyzed / skipped 计数正确；重复路径去重；`skipped_reasons` 稳定聚合；
   - 四类校验计数来自注入结构，未知计数不猜测、不伪造；
   - `cost_capped` / `partial` 标志与输入一致；
   - 空页面、空警告不产生伪条目；
   - scope/index manifest 字段完整且确定性。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无「占位 / 待补 / TODO」，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止 import `core/document`、`app`、根 `api`、`cli`、`platform`、`eval`。
- 禁止读盘 / 网络 / 环境变量 / 时钟 / 随机；禁止写文件。
- 禁止把时间戳、run ID、事件顺序或估算费用纳入确定性哈希。
- 禁止手工编辑 `.mbti`；禁止删除或改义 `core:model@v1` 既有公开符号。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言。
- 禁止新增公共 Port、全局可变状态或环境开关。

## 7 执行记录（子 Agent 填写）

- 2026-12-10：在 `.worktrees/M1-core-reporting-001` 完成 `src/core/reporting` 实现与黑盒 L0 测试。
- 第 2 轮（G3 修复）：`CredentialInUrl` 改为固定文案且不回显 URL；拒绝无 scheme 的
  `user:token@host` 与 query/fragment 凭据参数；页面 id 增加仓库相对路径边界；
  `report_hash` 覆盖 analyzed/skipped 路径身份；warnings/errors 集合语义写入文档。
- `moon check -d` 退出 0；`moon test src/core/reporting -v` 82/82 通过；全仓 `moon test` 565/565 通过。
- `moon run scripts/audit_deps.mbtx --root .` 退出 0（`packages=7 violations=0`）。
- `moon info -p src/core/reporting` 生成 `pkg.generated.mbti`，未手改。
- `moon run scripts/gate.mbtx --task M1-core-reporting-001 --base main` → `[GATE] PASS`
  （fmt/check/test/依赖审计/白名单审计全通过；merge-base 口径 21 个改动文件全部在
  `paths_write` 内）。任务书 §5.6 的 `main..HEAD` 字面差会包含分支创建后 `main` 侧已合并的
  其他任务文件，门禁与该验收项统一按 `merge-base(main, HEAD)` 求差。
- 详细命令、契约不变量映射与偏差见同目录 `report.md`。
