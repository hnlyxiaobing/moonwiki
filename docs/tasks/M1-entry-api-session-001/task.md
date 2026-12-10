---
task_id: M1-entry-api-session-001
title: 实现 Session 运行时与默认组装根（api/session）
phase: M1
zone: entry
package: src/api/session
subagent: moonbit-entry-dev
size: L
status: drafted
paths_write:
  - src/api/session/**
  - docs/tasks/M1-entry-api-session-001/task.md
  - docs/tasks/M1-entry-api-session-001/checklist.md
  - docs/tasks/M1-entry-api-session-001/report.md
paths_read:
  - src/app/usecases/**
  - src/app/runner/**
  - src/api/spi/**
  - src/platform/local/**
  - src/platform/git/**
  - src/core/model/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
depends_on:
  - M1-app-usecases-001
requires:
  - app:usecases@v1
  - api:spi@v2
  - platform:local@v1
  - platform:git@v1
provides: api:session@v1
---

## 1 目标与背景

按架构 §4.3/§5.4，`api/session` 是唯一默认组装根与公共库门面。`Session` 显式持有自己的运行时、配置与 provider；每次运行独立拥有 BudgetLedger、取消域与事件序列；没有全局可变单例。同步公共门面在调用线程等待结果，但复用 Session 运行时，不是每次调用启动一个运行时。`close` 幂等：停止新工作、取消在途工作、等待资源回收；禁止在已关闭 Session 上启动操作。API 形状对齐架构 §5.4：open/generate/update/validate/search/close。对应产品规格 §5.7 库 API 与架构 §4.1 `API --> UC`、`API -.组装默认实现.-> P`。本任务冻结 `api:session@v1`，供 cli 与 eval 消费。

## 2 职责边界

- 做：
  - `Session` 类型与生命周期：`open(config, services)` 构造（注入 services，或默认组装 platform:local + platform:git + spi fakes）；`close` 幂等；已关闭 Session 拒绝启动新操作。
  - generate/update/validate/search 门面：复用 `app:usecases@v1`，注入 RunControl（取消令牌 + 进度 sink，不暴露实验异步运行时类型，架构 §5.4）。
  - 默认组装根：把 `platform:local@v1`（FS/进程/HTTP/锁/journal）与 `platform:git@v1`（GitAccess 实现）接到 spi 端口；缺省 provider 用 spi 假实现（本波次不连真实网络，provider 适配器归 M2）。
  - 无全局单例、无隐式网络、无环境后门；所有路径显式传入。
  - L0：Session 生命周期（open/close 幂等、已关闭拒绝操作）、两个 Session 并发互不干扰、默认组装可运行、门面透传 usecases。
- 不做：
  - 不实现 provider 适配器（model_*/embedding，归 M2）。
  - 不解析 CLI 参数、不映射退出码（归 src/cli）。
  - eval 只通过公共 Session 注入（架构 §8.4），不暴露内部运行时类型。
  - 不改 app/usecases、platform/*、spi 任一冻结契约；发现缺陷置 blocked 走 ICR。

## 3 输入与依赖

- requires：app:usecases@v1
- requires：api:spi@v2
- requires：platform:local@v1
- requires：platform:git@v1

## 4 交付物

`src/api/session/**` 源码（session.mbt 类型与生命周期、facade.mbt 门面、assembly.mbt 默认组装、错误类型、lib.mbt）、L0 测试（生命周期/并发/默认组装/门面透传）、`moon check` 生成的 `.mbti`（与源码同提交、删除行 0、禁手改）、填妥的 checklist.md 与 report.md。

### 里程碑（size L，同一分支按序提交）

1. M1: Session 类型与运行时生命周期（open/close 幂等、显式持有 provider、无全局单例），generate/update 门面复用 usecases
2. M2: 默认组装（platform:local + platform:git + spi fakes）、validate/search 门面、RunControl 注入与 L0 生命周期测试、.mbti 冻结

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-entry-api-session-001 --base main`
2. `moon test src/api/session -v`
3. `moon check -d`
4. `moon run scripts/audit_deps.mbtx --root .`

## 6 禁止事项

- 不改 moon.mod、其他包、INDEX.md、.trae/**、scripts/**。
- 不联网、不调真实模型；不削弱或删除既有测试断言。
- 不手工编辑 .mbti；返回 Result 的函数不用 try!。

## 7 执行记录（子 Agent 填写）
