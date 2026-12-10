---
task_id: M1-app-runner-001
title: 实现 DAG 调度、预算账本、取消传播与发布事务骨架
phase: M1
zone: app
package: src/app/runner
subagent: moonbit-app-dev
size: M
status: dispatched
paths_write:
  - src/app/runner/**
  - docs/tasks/M1-app-runner-001/task.md
  - docs/tasks/M1-app-runner-001/checklist.md
  - docs/tasks/M1-app-runner-001/report.md
paths_read:
  - src/core/model/**
  - src/core/change/**
  - src/core/reporting/**
  - src/core/plan/**
  - src/core/context/**
  - src/api/spi/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
depends_on:
  - M1-core-plan-001
  - M1-core-context-001
requires:
  - core:model@v1
  - core:change@v1
  - core:reporting@v1
  - core:plan@v1
  - core:context@v1
  - api:spi@v2
provides: app:runner@v1
---

## 1 目标与背景

实现 DAG 调度、预算账本、取消传播与发布事务骨架。

## 2 职责边界

- 做：
- 不做：

## 3 输入与依赖

- requires：core:model@v1
- requires：core:change@v1
- requires：core:reporting@v1
- requires：core:plan@v1
- requires：core:context@v1
- requires：api:spi@v2

## 4 交付物

源码、L0 测试、`.mbti`、checklist.md、report.md。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-app-runner-001 --base main`
2. `moon test src/app/runner -v`
3. `moon check -d`
4. `moon run scripts/audit_deps.mbtx --root .`

## 6 禁止事项

- 不改 moon.mod、其他包、INDEX.md、.trae/**、scripts/**。
- 不联网、不调真实模型；不削弱或删除既有测试断言。
- 不手工编辑 .mbti；返回 Result 的函数不用 try!。

## 7 执行记录（子 Agent 填写）
