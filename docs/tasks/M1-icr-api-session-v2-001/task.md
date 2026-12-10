---
task_id: M1-icr-api-session-v2-001
title: ICR：api/session 重导出 usecases DTO 并补 rebuild_index 门面（升 api:session@v2）
phase: M1
zone: entry
package: src/api/session
subagent: moonbit-entry-dev
size: M
status: drafted
paths_write:
  - src/api/session/**
  - docs/tasks/M1-icr-api-session-v2-001/task.md
  - docs/tasks/M1-icr-api-session-v2-001/checklist.md
  - docs/tasks/M1-icr-api-session-v2-001/report.md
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
  - docs/tasks/M1-entry-api-session-001/**
  - docs/tasks/M1-entry-cli-001/task.md
depends_on:
  - M1-entry-api-session-001
requires:
  - app:usecases@v1
  - api:spi@v2
  - platform:local@v1
  - platform:git@v1
provides: api:session@v2
---

## 1 目标与背景

**ICR 触发**：下游 `M1-entry-cli-001` 核对 `requires: api:session@v1` 时发现冻结契约不可被 cli 合规消费，置 blocked（证据见 `docs/tasks/M1-entry-cli-001/report.md`，主控已复现核实）：

1. **DTO 不可达（致命）**：`api:session@v1` 的公共门面签名直接引用 `@usecases.GenerateOptions/GenerateReport/UpdateOptions/UpdateReport/ValidateOptions/ValidateReport/SearchOptions/SearchReport`，但 `src/api/session/pkg.generated.mbti` **未重导出**这些 DTO。cli 要构造 options 或读取 report 字段就必须命名 `@usecases.*` → 必须 `import app/usecases`；而 `scripts/audit_deps.mbtx` 规定 cli 只能 import api（`cli may not depend on app`）。于是 `moon check`（需 import app）与 `audit_deps`（禁 import app）不可同时满足 → gate 必 FAIL。
2. **缺 rebuild_index 门面**：cli 任务书要求 `index rebuild` 走 Session 门面，但 session v1 只有 generate/update/validate/search，无 `rebuild_index`（usecases 已有实现，session 未透传）。

**本任务（v2 修订，纯 additive）**：在 `src/api/session` 内用 `pub type` 别名重导出 usecases 公共 DTO 与错误类型，并补 `Session::rebuild_index` 门面，使下游（cli，及可选的 eval）可经 `@session.*` 合规消费而无需 import app。不删除、不修改 v1 既有签名，不破坏现有消费者（usecases、session 既有 L0）。契约版本由 `api:session@v1` 升为 `api:session@v2`，合并后更新 INDEX 契约表。

主控已用隔离 spike 实测验证修复方向：仅 import 中间包（session）的消费方，靠 `pub type` 别名重导出即可构造 DTO 与读取字段，`moon check -d` 通过，无需 import 源包（usecases）。spike 已删除，不入库。

## 2 职责边界

- 做：
  - 在 `src/api/session`（如 `lib.mbt` 或 facade.mbt）新增 `pub type` 别名，重导出 usecases 公共 DTO：`GenerateOptions/GenerateReport/UpdateOptions/UpdateReport/ValidateOptions/ValidateReport/SearchOptions/SearchReport/IndexOptions/IndexReport`，以及错误类型 `UseCaseError`（供下游匹配 `SessionError::UseCase(_)` 并调用 `kind()/message()` 做退出码映射）。仅重导出，不改类型定义。
  - 新增 `Session::rebuild_index` 门面：与 `generate/update/validate/search` 同构（收 `RunControl`，内部透传 `usecases::rebuild_index`，错误经 `SessionError` 包装），返回 `Result[@usecases.IndexReport, SessionError]`。
  - 补 L0 黑盒用例：验证重导出的 DTO 可经 `@session.*` 构造与读字段；验证 `rebuild_index` 门面行为（用离线 fake，不联网）。
  - 用 repo 外临时 spike（不在 paths_write 内，用完删除）复现主控的证明：一个仅 import session 的包能构造 options / 读 report，`moon check -d` 通过——把该证明结论写入 report.md（不提交 spike 产物）。
  - `pkg.generated.mbti` 由工具链重新生成，与源码同提交，禁手改。
- 不做：
  - 不改 usecases / runner / spi / platform / core 任何冻结契约；不删改 v1 既有门面签名与既有测试断言。
  - 不改 `moon.mod`、INDEX.md、其他任务文件、`.trae/**`、`scripts/**`。
  - 不为方便下游而放宽 `audit_deps` 规则；不 import 不该 import 的区。
  - 不联网、不调真实模型；不在主检出改源码（只在 worktree 内）。

## 3 输入与依赖

- requires：app:usecases@v1
- requires：api:spi@v2
- requires：platform:local@v1
- requires：platform:git@v1

## 4 交付物

源码、L0 测试、`.mbti`、checklist.md、report.md。

### 里程碑（size L，同一分支按序提交）

1. M1: 用 pub type 别名在 src/api/session 重导出 usecases 公共 DTO（GenerateOptions/GenerateReport/UpdateOptions/UpdateReport/ValidateOptions/ValidateReport/SearchOptions/SearchReport/IndexOptions/IndexReport）与错误类型 UseCaseError；使下游可经 @session.* 访问而无需 import app；用 repo 外临时 spike 验证仅 import session 的包能构造 options 并读 report 字段（moon check -d 通过，spike 用完删除）；moon fmt 与 moon check -d 通过
2. M2: 补 Session::rebuild_index 门面（透传 usecases::rebuild_index，与 generate/update/validate/search 门面同构，收 RunControl，返回 Result[IndexReport, SessionError]）；补对应 L0 黑盒用例；.mbti 随源码同提交；全量 gate --task PASS

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-icr-api-session-v2-001 --base main`
2. `moon test src/api/session -v`
3. `moon check -d`
4. `moon run scripts/audit_deps.mbtx --root .`

## 6 禁止事项

- 不改 moon.mod、其他包、INDEX.md、.trae/**、scripts/**。
- 不联网、不调真实模型；不削弱或删除既有测试断言。
- 不手工编辑 .mbti；返回 Result 的函数不用 try!。

## 7 执行记录（子 Agent 填写）
