---
task_id: M1-core-plan-001
title: 实现统一单调规划器（scope + pages + token 预算）
phase: M1
zone: core
package: src/core/plan
subagent: moonbit-core-dev
size: M
status: dispatched
paths_write:
  - src/core/plan/**
  - docs/tasks/M1-core-plan-001/task.md
  - docs/tasks/M1-core-plan-001/checklist.md
  - docs/tasks/M1-core-plan-001/report.md
paths_read:
  - src/core/model/**
  - src/core/inventory/**
  - src/core/graph/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
depends_on: []
requires:
  - core:model@v1
  - core:inventory@v1
  - core:graph@v1
provides: core:plan@v1
---

## 1 目标与背景

在 `src/core/plan` 实现 `core:plan@v1`：架构 §3.2 裁决 `core/scope ↔ core/plan` 合并为一个**单调收缩规划器**。消费 `inventory` 过滤后的清单与 `graph` 包依赖图，根据 scope 策略（auto/显式包列表/排除列表）生成页面计划，估算每个页面的 token 预算、成本与覆盖说明，预算超限时按固定顺序单调收缩（低优先级流程页 → 低分深度包）。对应产品规格 US-5（预算与成本上限）、§6.2 更新策略、§9.1 成功标准。

纯函数包：不读模型、不读时钟、不读环境/随机。scope 输入、预算上限、模型 tokenizer、价格表由调用方注入。

## 2 职责边界

- 做：
  1. 核对 `core:model@v1`、`core:inventory@v1`、`core:graph@v1` 已冻结且实现与 `.mbti` 一致。
  2. 创建 `src/core/plan/moon.pkg`，仅 import 上述 3 个 core 包与必要标准库。
  3. 定义 `PlanInput`（Snapshot + PackageGraph + scope policy + 预算上限 + tokenizer + 价格表 + 模型 spec）、`PagePlan`（repo_path、包归属、优先级、token 估算、成本估算、包含原因、排除原因）、`PlanResult`（页面计划列表 + 总预算 + 触发收缩的超限原因）。
  4. 单调收缩：先选高优先级包（入口 + 架构 + 核心依赖），再按深度降序填充；超限则移除低优先级包，保留架构、入口与显式排除包索引；每轮重新估算。
  5. 页面分类（架构页 / 入口页 / 核心包 / 依赖包 / 被引用包）与优先级分配；同一包内页面顺序稳定（RepoPath::compare）。
  6. 预算估算：token 上限按模型 spec + 页面类型乘子（架构页 × 1.5、入口 × 1.3、包默认 × 1.0）；总成本 = Σ(token × price_per_1k)；估算只做 deterministic 近似，不宣称真实值。
  7. 无预算输入时走默认上限（任务书 §5 验收中有默认值声明）；超限返回 `Partial{reason}` 不 panic。
  8. 所有公开类型与函数写文档注释；同包黑盒 L0 测试（`@plan.` 限定）。

- 不做：
  - 不 import `core/retrieval`、`core/document`、`context` 或任何未冻结契约；不含 SPI。
  - 不调用模型、不读时钟/随机/环境/网络/文件系统。
  - 不实现预算账本（那是 runner 的 `BudgetLedger`）、不做发布事务（runner）。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约 `core:model@v1`：`Snapshot`、`FileEntry`、`RepoPath`、`Sensitivity`、`ModelError`。
- 上游契约 `core:inventory@v1`：`InventoryPolicy`、`ManifestResult`、过滤后的清单。
- 上游契约 `core:graph@v1`：`PackageGraph`、`PackageNode`、`DependencyEdge`、入口识别结果。
- 注入：scope 策略（`ScopePolicy` 自有类型）、预算上限（token 硬上限、成本硬上限、页数上限）、模型 tokenizer（按模型名返回每 token 平均字节）、价格表（每 1k token 成本，`@model_name` 键）。
- 权威规则：架构 §3.2（scope/plan 合并裁决）、§5.2（页面计划与生成指纹）、§13-6（成本触发）；产品规格 §5.1（页面计划）、§6.2（更新范围）、US-5。

## 4 交付物

1. `src/core/plan/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码（类型、scope 策略、选择与优先级、预算估算、单调收缩）。
3. 同包黑盒 `*_test.mbt`（`@plan.` 限定），覆盖全部公开函数与不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/core/plan/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，记录实际命令、退出码、用例数与偏差。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-plan-001 --base main` → `[GATE] PASS`。
2. `moon test src/core/plan -v` 全部通过；本包用例数 ≥ 25，0 个测试视为失败。
3. `moon check -d` 退出 0；`moon info` 生成 `.mbti` 并与源码同一提交；本包为新增契约，删除行 = 0。
4. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 app / 根 api / cli / platform / eval。
5. 契约提供物：公开 API 清单 + 每条不变量至少一个 L0 用例——
   - 无输入时走默认上限；全量能放进预算时返回 `Full`；超限时返回 `Partial{reason}`；
   - 入口包优先级高于依赖包，架构页优先级最高；
   - 收缩按固定顺序：流程页 → 深度最大包；永不牺牲入口、架构、显式排除包索引；
   - 同一输入两次调用页面顺序稳定（RepoPath::compare）；
   - 预算估算可重复（tokenizer/价格表固定时总预算恒等）；
   - 空包图、空清单、scope 显式选包全部不存在时返回空计划且不 panic。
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
