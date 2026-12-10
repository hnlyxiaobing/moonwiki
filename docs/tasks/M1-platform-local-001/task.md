---
task_id: M1-platform-local-001
title: 实现本地 FS 原子写、路径安全、进程/锁/journal 与 HTTP-TLS 配置
phase: M1
zone: platform
package: src/platform/local
subagent: moonbit-platform-dev
size: L
status: drafted
paths_write:
  - src/platform/local/**
  - docs/tasks/M1-platform-local-001/task.md
  - docs/tasks/M1-platform-local-001/checklist.md
  - docs/tasks/M1-platform-local-001/report.md
paths_read:
  - src/core/model/**
  - src/api/spi/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M1-core-inventory-001/report.md
depends_on: []
requires: none
provides: platform:local@v1
---

## 1 目标与背景

在 `src/platform/local` 实现 `platform:local@v1` 内部基础设施：FS 原子写 / rename、路径规范化与 Windows 保留名 / 穿越拒绝；进程封装（输出上限）；文件锁；journal（临时文件 + 原子替换）；用户目录解析（home 由注入或边界读取）；HTTP/TLS 客户端配置构造与 CA / proxy 注入。对应架构 §4.1、§4.2；产品规格 §12、§13。

`local` 的 FS / Process / HTTP 是**内部实现细节**，不形成稳定公共 Port，也不新增公共 SPI。并行期不做真实网络握手。

## 2 职责边界

- 做：
  1. 创建 `src/platform/local/moon.pkg`，仅 import 必要标准库；本任务**不引入**对 `api:spi` 或 `core:model` 的依赖（`requires: none`）。
  2. 路径安全：`normalize` 与 `is_safe_relative`；拒绝 `..`、绝对路径、盘符、UNC、NUL、Windows 保留名（`CON`/`PRN`/`AUX`/`NUL`/`COM1-9`/`LPT1-9`）及尾随点 / 空格；规范化结果可比较。
  3. FS：同目录临时文件 + 原子 rename / replace 写入；失败清理临时文件；覆盖语义显式；返回 `Result` 错误信息可操作。
  4. 进程：封装命令执行，捕获 stdout / stderr，实施输出上限（超限截断并标记）；退出码原样返回；不自行重试。
  5. 文件锁：单 workspace 写锁；获取失败返回「占用中」错误；释放幂等。
  6. journal：追加记录 + 临时文件 + 原子替换；读取时拒绝损坏内容并返回错误；不静默丢记录。
  7. 用户目录：`home` / config / cache 解析；home 优先注入，未注入时只在边界读取一次并返回 `Result`。
  8. HTTP/TLS：构造客户端配置（base_url、proxy、ca_bundle、超时）；CA / proxy 只注入内存；不记录凭据。
  9. 所有公开类型与函数写文档注释；同包黑盒 L0 测试（`@local.` 限定），使用临时目录夹具，不联网。

- 不做：
  - 不做真实网络握手、TLS 校验或代理连接（unverified，留 L2）。
  - 不新增公共 Port；不把 FS / Process / HTTP 上升为公共 SPI；不实现 git / model provider。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
  - 不调用真实模型 / embedding API；不联网。

## 3 输入与依赖

- requires：无（不消费已冻结契约；读取 `src/api/spi/**` 仅用于对照未来接口，不 import）。
- 权威规则：架构 §4.1、§4.2；产品规格 §12（路径穿越、Token 泄露、资源耗尽、错误输出）、§13（平台、内存、离线、企业网络）。
- 夹具：临时目录与假进程执行器由测试自建；不依赖开发机全局状态。

## 4 交付物

1. `src/platform/local/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码（路径、FS 原子写、进程、锁、journal、用户目录、HTTP/TLS 配置）。
3. 同包黑盒 `*_test.mbt`（`@local.` 限定），覆盖全部公开函数与下述不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/platform/local/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，记录两个里程碑的提交、命令、退出码、用例数与偏差。
6. `task.md` 仅允许在 §7 追加执行记录。

### 里程碑（size L，同一分支按序提交）

1. M1：FS 原子写、路径规范化 / Windows 保留名拒绝、文件锁与 journal；首个可编译 L0 测试通过 `moon check -d`。
2. M2：进程输出上限、用户目录解析、HTTP/TLS 配置注入与安全用例；最终 `.mbti` 相对 M1 删除行 = 0。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-platform-local-001 --base main` → `[GATE] PASS`。
2. `moon test src/platform/local -v` 全部通过；本包用例数 ≥ 25，0 个测试视为失败。
3. `moon check -d` 退出 0；`moon info` 生成 `src/platform/local/pkg.generated.mbti` 并与源码同一提交；最终 `.mbti` 相对 M1 删除行 = 0。
4. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 `app` / 根 `api` / `cli` / `eval`。
5. 契约提供物：公开 API 清单（类型、函数、不变量）写入 report.md，且每条不变量至少一个 L0 用例——
   - 原子写成功；失败时清理临时文件；覆盖语义明确；
   - 路径穿越 / 绝对路径 / 盘符 / UNC / NUL / Windows 保留名被拒绝；
   - 进程输出超限被截断并标记，退出码正确；
   - 锁互斥且释放幂等；重复释放不出错；
   - journal 崩溃残留可恢复，损坏内容被拒绝；
   - home 注入优先；边界读取失败返回错误而非 panic；
   - CA / proxy 只进入内存配置，不进入日志或 argv；
   - 测试不发起真实网络调用。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无「占位 / 待补 / TODO」，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止新增公共 Port 或把 FS / Process / HTTP 上升为公共 SPI。
- 禁止真实网络握手、代理连接或 TLS 校验；禁止调用真实模型 / embedding API。
- 禁止凭据 / CA 私钥写入日志、argv 或缓存键。
- 禁止手工编辑 `.mbti`；禁止删除或改义已冻结契约的公开符号。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言。
- 禁止自行重试。

## 7 执行记录（子 Agent 填写）

- 2026-12-10 M1（commit `dd37770`）：path/fs/lock/journal 落地；`moon check -d` 退出 0；`moon test src/platform/local` 43 通过；`moon info src/platform/local` 生成 M1 `.mbti`。
- 2026-12-10 M2（commit `d6f0ee0`）：process/userdirs/network_config 落地；`moon check -d` 退出 0；`moon test src/platform/local -v` 74 通过 / 0 失败；最终 `.mbti` 相对 M1 删除行 0。
- 2026-12-10 `moon run scripts/audit_deps.mbtx --root .` 退出 0（`packages=7 violations=0`）。
- 2026-12-10 `moon run scripts/gate.mbtx --task M1-platform-local-001 --base main` → `[GATE] PASS`。
- 2026-12-10 G3 第 1 轮 BLOCKED 修复：journal 写入侧拒绝 C0/NUL 并保存执行 `max_bytes`（`TooLarge`），open 先按文件大小拒绝；删除锁的模块级可变注册表，改为纯 OS 文件锁；进程落盘/kill 与跨进程锁标注 `unverified`；补 round-trip、预算、stderr 截断、非法 cwd、query 凭据、目录 NUL 等 L0。修复后 `moon check -d` 退出 0，`moon test src/platform/local -v` 83 通过 / 0 失败，gate `[GATE] PASS`。


