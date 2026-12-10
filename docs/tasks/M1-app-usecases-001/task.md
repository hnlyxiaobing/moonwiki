---
task_id: M1-app-usecases-001
title: 实现应用用例编排门面（generate/update/validate/search/index/config/doctor）
phase: M1
zone: app
package: src/app/usecases
subagent: moonbit-app-dev
size: L
status: drafted
paths_write:
  - src/app/usecases/**
  - docs/tasks/M1-app-usecases-001/task.md
  - docs/tasks/M1-app-usecases-001/checklist.md
  - docs/tasks/M1-app-usecases-001/report.md
paths_read:
  - src/core/model/**
  - src/core/inventory/**
  - src/core/graph/**
  - src/core/plan/**
  - src/core/retrieval/**
  - src/core/context/**
  - src/core/document/**
  - src/core/change/**
  - src/core/reporting/**
  - src/app/runner/**
  - src/api/spi/**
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
  - core:plan@v1
  - core:retrieval@v1
  - core:document@v1
  - core:change@v1
  - core:reporting@v1
  - core:context@v1
  - app:runner@v1
  - api:spi@v2
provides: app:usecases@v1
---

## 1 目标与背景

按架构 §4.2/§6.1，`app/usecases` 是唯一的应用用例层：把 core 纯函数（inventory/graph/plan/retrieval/context/document/change/reporting）与 `app:runner@v1`（DAG 调度、预算账本、发布事务）编排成 generate/update/validate/search/index rebuild/config/doctor 七个用例门面。用例只消费注入的 4 类公共 SPI（api:spi@v2），不 import 具体 provider；默认组装在 api/session 完成（M1-entry-api-session-001）。对应架构 §4.1 依赖规则 `UC --> RUN --> DOM`、§6.1 冷启动流水线、§6.2 增量更新、§6.3 validate/search/index rebuild。本任务冻结 `app:usecases@v1`，供 api/session、cli、eval 消费。

## 2 职责边界

- 做：
  - 七个用例的编排函数：串联 snapshot→inventory→graph→plan→（dry-run 分支）→index/retrieval→context→runner DAG→生成→document 校验→runner 发布事务→reporting 报告。
  - 用例输入/输出公共 DTO（GenerateOptions/UpdateOptions/ValidationReport/SearchResult 等）与统一错误类型，供 api/session 与 cli/eval 消费。
  - 预算纪律：任何模型/embedding 尝试前经 runner BudgetLedger reserve，结束 settle；取消与异常释放未使用预留（架构 §8.1）。
  - 增量正确性以 manifest/fingerprint 为最终依据，不用 git diff 或 commit 替代（架构 §6.2 规则 1）。
  - state 最后提交：发布事务中产物写完并校验后才写 state，不提前承认混合状态（架构 §7.2）。
  - 用例层零网络、零真实模型：L0 用 spi 包的 Recording/Replay 假实现（fake_model/fake_git/fake_run_control）驱动，验证编排与账务确定性。
- 不做：
  - 不 import 具体 provider（platform/*）；不做默认组装（归 api/session）。
  - 不实现模型/embedding 适配器（归 M2）。
  - 不解析 CLI 参数、不映射退出码（归 src/cli）。
  - 不读环境变量、不访问全局配置；配置由 Session 注入。
  - 不改 core/runner/spi 任一冻结契约；发现缺陷置 blocked 走 ICR，不得猜测或自行修改。

## 3 输入与依赖

- requires：core:model@v1
- requires：core:inventory@v1
- requires：core:graph@v1
- requires：core:plan@v1
- requires：core:retrieval@v1
- requires：core:document@v1
- requires：core:change@v1
- requires：core:reporting@v1
- requires：core:context@v1
- requires：app:runner@v1
- requires：api:spi@v2

## 4 交付物

`src/app/usecases/**` 源码（按文件分用例：generate.mbt / update.mbt / validate.mbt / search.mbt / index.mbt / config.mbt / doctor.mbt + 公共 DTO/错误 + lib.mbt）、L0 黑盒测试（每个公共函数与关键错误路径，含预算 reserve/settle 与取消释放）、`moon check` 生成的 `.mbti`（与源码同一次提交、删除行 0、禁手改）、填妥的 checklist.md 与 report.md。

### 里程碑（size L，同一分支按序提交）

1. M1: generate/update 用例编排，串联 runner 与 core 流水线，注入 SPI，落 L0（Recording/Replay 零网络）
2. M2: validate/search/index rebuild/config/doctor 门面与公共 DTO/错误，全量 L0 与 .mbti 冻结

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-app-usecases-001 --base main`
2. `moon test src/app/usecases -v`
3. `moon check -d`
4. `moon run scripts/audit_deps.mbtx --root .`

## 6 禁止事项

- 不改 moon.mod、其他包、INDEX.md、.trae/**、scripts/**。
- 不联网、不调真实模型；不削弱或删除既有测试断言。
- 不手工编辑 .mbti；返回 Result 的函数不用 try!。

## 7 执行记录（子 Agent 填写）
