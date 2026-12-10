---
task_id: M1-eval-001
title: 实现离线评测二进制（eval：Recording/Replay 驱动 Session）
phase: M1
zone: entry
package: src/eval
subagent: moonbit-entry-dev
size: M
status: dispatched
paths_write:
  - src/eval/**
  - docs/tasks/M1-eval-001/task.md
  - docs/tasks/M1-eval-001/checklist.md
  - docs/tasks/M1-eval-001/report.md
paths_read:
  - src/api/session/**
  - src/api/spi/**
  - src/app/usecases/**
  - src/app/runner/**
  - src/core/model/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
depends_on:
  - M1-entry-api-session-001
requires: api:session@v1
provides: none
---

## 1 目标与背景

按架构 §4.2/§8.4，`src/eval` 是独立二进制（runner/replay/judge/report），不被产品二进制依赖（CI 检查 CLI 依赖闭包不含 eval）。评测只通过公共 Session 注入 Recording/Replay Provider 与事件 sink，或在进程外捕获 CLI `--json`；生产代码不读取评测专用环境变量，也不提供通用指标插件面（架构 §8.4）。本波次（M1）交付离线评测骨架：能用 Recording/Replay 驱动 Session 跑固定夹具并产出报告，支撑 L1 确定性验证；重量级 rubric judge 与断言支持度归 L3/M4。

## 2 职责边界

- 做：
  - 独立可执行二进制（pkgtype executable），入口读取夹具/录制文件，构造注入了 Recording/Replay provider 的 Session 运行。
  - replay：重放已录制的模型/git 响应，验证编排确定性（同输入同输出哈希稳定）。
  - 产出评测报告（通过/失败、事件计数、页面数、token 估算），格式可机器解析。
  - L0：离线夹具可跑通、Recording/Replay 严格性（不发真实请求）、确定性断言。
- 不做：
  - 不调真实模型、不连真实网络。
  - 不被 cli/api 产品二进制依赖。
  - 不实现 rubric judge / 断言支持度（归 L3/M4）。
  - 不改 api/session 契约；发现缺陷置 blocked 走 ICR。

## 3 输入与依赖

- requires：api:session@v1

## 4 交付物

`src/eval/**` 源码（可执行入口、replay 驱动、报告产出）、L0 测试（离线夹具、Recording/Replay 严格性、确定性）、填妥的 checklist.md 与 report.md。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-eval-001 --base main`
2. `moon test src/eval -v`
3. `moon check -d`
4. `moon run scripts/audit_deps.mbtx --root .`

## 6 禁止事项

- 不改 moon.mod、其他包、INDEX.md、.trae/**、scripts/**。
- 不联网、不调真实模型；不削弱或删除既有测试断言。
- 不手工编辑 .mbti；返回 Result 的函数不用 try!。

## 7 执行记录（子 Agent 填写）
