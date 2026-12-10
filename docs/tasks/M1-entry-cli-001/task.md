---
task_id: M1-entry-cli-001
title: 实现 CLI 命令分发、参数解析与退出码映射（src/cli）
phase: M1
zone: entry
package: src/cli
subagent: moonbit-entry-dev
size: L
status: merged
paths_write:
  - src/cli/**
  - docs/tasks/M1-entry-cli-001/task.md
  - docs/tasks/M1-entry-cli-001/checklist.md
  - docs/tasks/M1-entry-cli-001/report.md
paths_read:
  - src/api/session/**
  - src/api/spi/**
  - src/app/usecases/**
  - src/core/model/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
depends_on:
  - M1-entry-api-session-001
  - M1-icr-api-session-v2-001
requires: api:session@v2
provides: none
---

## 1 目标与背景

按架构 §5.5 与产品规格 §6，`src/cli` 是唯一把领域错误映射为退出码的地方（架构红线：CLI 退出码映射只存在于 src/cli）。命令总览见产品规格 §6.1：init/generate/update/validate/search/index rebuild/config/doctor/version。`--json` 时 stdout 只输出 NDJSON，诊断与警告文本走 stderr；`run_finished` 携带最终结果摘要（架构 §5.5）。cli 只调用 api/session，不含业务规则。

## 2 职责边界

- 做：
  - 命令分发与参数解析骨架（对齐产品规格 §6.2 generate 参数；其余命令按 §6.1/§6.5）。
  - 退出码映射表（产品规格 §6.4：0/2/3/4/5/6/7/8），仅存在于 src/cli；把 api/session 与 usecases 的领域错误映射到对应退出码。
  - generate/update 命令走 Session 门面；init/config/doctor/version 本地命令；validate/search/index rebuild 走对应 Session 门面。
  - `--json` NDJSON 事件流：模型 usage、预算、页面终态、校验、错误、run/stage 终态事件不可丢弃（架构 §5.5）；慢消费者用有界队列与背压。
  - L0：退出码映射全覆盖（每个退出码至少一个夹具）、参数解析、`--json` 输出形态、无业务规则泄漏。
- 不做：
  - 不含业务规则（用例编排归 app/usecases）。
  - 不直接 import core/platform/spi；只调 api/session。
  - 不连真实网络、不调真实模型（L0 用 Session 注入 fake provider）。
  - 不改 api/session 契约；发现缺陷置 blocked 走 ICR。

## 3 输入与依赖

- requires：api:session@v2（M1-icr-api-session-v2-001 升版后重导出 DTO 并补 rebuild_index 门面，cli 仅 import @session 即可合规消费）

## 4 交付物

`src/cli/**` 源码（main 入口、命令分发、参数解析、退出码映射表、NDJSON 事件流）、L0 测试（退出码全覆盖、参数解析、`--json` 形态）、`.mbti`（若有导出符号，与源码同提交、删除行 0、禁手改）、填妥的 checklist.md 与 report.md。

### 里程碑（size L，同一分支按序提交）

1. M1: 命令分发与参数解析骨架、退出码映射表（仅存在于 cli）、generate/update 命令与 L0 退出码用例
2. M2: 其余命令（init/validate/search/index/config/doctor/version）、--json NDJSON 事件流与全量 L0

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-entry-cli-001 --base main`
2. `moon test src/cli -v`
3. `moon check -d`
4. `moon run scripts/audit_deps.mbtx --root .`

## 6 禁止事项

- 不改 moon.mod、其他包、INDEX.md、.trae/**、scripts/**。
- 不联网、不调真实模型；不削弱或删除既有测试断言。
- 不手工编辑 .mbti；返回 Result 的函数不用 try!。

## 7 执行记录（子 Agent 填写）
