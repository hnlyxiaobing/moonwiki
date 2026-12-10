# Review: M1-entry-api-session-001

- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（11 个变更文件全部落在 `paths_write` 内，差集为空）
- 构建与测试: PASS（实测退出码均为 0）

## 入口与范围（独立复算）

- 分支 `task/M1-entry-api-session-001`，HEAD `0494b61`；`merge-base(main, HEAD)` = `edfc92d`；`git log edfc92d..HEAD` 非空；`git status --porcelain` 为空。
- `git diff --name-only edfc92d..HEAD` 共 11 个文件：
  - `src/api/session/{assembly,error,facade,lib,run_control,session}.mbt`、`moon.pkg`、`pkg.generated.mbti`、`session_test.mbt`
  - `docs/tasks/M1-entry-api-session-001/{checklist.md,report.md}`
  全部匹配 `paths_write`（`src/api/session/**` + 三个任务文档）。越界文件：无。
- 测试期望审计：`git diff --numstat edfc92d..HEAD -- "*_test.mbt"` = `324 0 src/api/session/session_test.mbt`，仅新增、零删除，且仅本文件；无既有断言被修改或删除。
- 模块重命名提交 `0494b61` 仅触及 `lib.mbt` / `moon.pkg` / `pkg.generated.mbti` 三个文件，纯导入前缀 `moonwiki/moonwiki → hnlyxiaobing/moonwiki` 同步，无业务逻辑改动。
- 未越界修改 runner / usecases / spi / platform / moon.mod / INDEX.md / scripts。

## 构建与测试（G1 可复现性，实测）

| 命令 | 退出码 | 关键输出 |
|---|---|---|
| `moon check -d` | 0 | `Finished. moon: no work to do`（零错误零警告） |
| `moon test src/api/session -v` | 0 | `test run completed total=9 passed=9 failed=0 skipped=0 unsupported=0`；`Total tests: 9, passed: 9, failed: 0.` |
| `moon run scripts/gate.mbtx --task M1-entry-api-session-001 --base main` | 0 | `[PASS] fmt --check` / `[PASS] check --deny-warn` / `[PASS] test` / `[PASS] dependency audit` / `[PASS] whitelist audit (11 changed files, all within paths_write)` / `[GATE] PASS` |
| `moon run scripts/audit_deps.mbtx --root .` | 0 | `audit: packages=15 violations=0` |

`report.md` 含 `[GATE] PASS` 与 `test total=...` 原文证据（report.md L39-51），不构成 major。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | `src/api/session/assembly.mbt:15` / `pkg.generated.mbti:37,58` | 公共 surface（`DefaultSession` 别名 + `Session::open_default` 返回类型）显式命名具体 provider：`@git.GitCliAccess`、`@spi.RecordingModelProvider`、`@spi.RecordingEmbeddingProvider`。这是“api 为唯一默认组装根”（架构 §4.3）的固有结果，且只耦合稳定 v1/v2 冻结包；未泄漏实验异步运行时（`RunControl` 泛型化）或第 5 类 Port。 | 红线探针 #4 / §13-8 | 维持现状，属设计内耦合；后续若 spi/git 升 major 需同步评估 `api:session` 契约版本。 |
| minor | `report.md` §5.1（偏差 1） | `platform:local` 仅在 `make_local_source` 路径安全边界接入（`assembly.mbt:67-85` 用 `@local.normalize`），FS/锁/journal/process/http 未接。经核实 `api:spi@v2` 未定义 FileSystem/Journal/Lock/Process/Http 端口，物理上无可接端口；usecases 当前亦无持久化消费方。非占位，为被上游冻结契约强制的 M1 范围裁剪。 | 任务书 §2「做」 | 接受为已声明偏差；在引入持久化的波次补接并更新追踪矩阵。 |
| minor | `report.md` §5.2（偏差 2） | `close` 取消在途机制已实现（`session.mbt:75-84` 取消共享 run_token；`facade.mbt` 入口短路 + `on_cancel` 链接），但「另一线程 close 中断运行中调用」真并发断言留待 M2 harness。架构本波次明确为同步门面，代码库无线程原语。 | 架构 §4.1 P1 | 接受；M2 并发 harness 补复现断言，本波次不宣称已实测跨线程。 |
| minor | `report.md` §5.3（偏差 3） | 门面签名与 §5.4 示意形状有差异（四门面均收 `RunControl`；`open` 收 config + 三 provider）。架构 §5.4 明示「精确签名以 `.mbti` 为准」，示意非规范；冻结契约以 `pkg.generated.mbti` 为准。 | 架构 §5.4 | 不构成契约违反；cli/eval 以 `.mbti` 实例化。 |

## 七项红线探针结论

1. **abort/panic**：仅出现在测试夹具（`session_test.mbt` L17/25/141/142/158/159/192/193/282/283/297），非测试源码零 abort；期望失败一律走 `Result[_, SessionError]`（`facade.mbt` 全部门面返回 Result）。PASS。
2. **全局可变状态/单例**：无模块级 mut/单例；生命周期状态存于 Session 实例的共享数组单元（`session.mbt` L42-43 `closed`/`run_token`），双 Session 互不干扰（测试 L147-161）。PASS。
3. **凭据进入 URL/日志/缓存**：`SessionConfig` 仅含 `model_name`/`provider`/`language`（`session.mbt` L18-22），无 api_key/token/env 后门；`env` 导入仅限 test（`moon.pkg` L24-26）。PASS。
4. **公共 .mbti 泄漏**：未泄漏实验异步运行时（`RunControl[P,C]` 仅 SPI trait 边界）或第 5 类 Port；命名具体默认 provider 见上表 minor（设计内）。PASS。
5. **关键事件丢失**：sink 经 `Services::make` 透传给 usecases（`facade.mbt` L39-44），错误映射不吞（L48-51 `Err → UseCase(e)`）；未声称事件/报告双向重建。PASS。
6. **警告压制**：`moon check -d` 零警告通过；返回 Result 的函数未使用 `try!`。PASS。
7. **Recording/Replay 严格性**：默认 model 为 spi fakes，真实模型调用以 `ScriptExhausted` 显式失败（report §4.5）；pre-cancel 测试断言 `recorded_count()==0`（`session_test.mbt` L195-198），无静默联网/掩盖。跨线程 close 留 M2（见偏差 2）。PASS。

## §13 条目核对（zone=entry → 1/8/9/10/12，及全 zone 12）

- **§13-1**：未引入仓库内容到可信配置/网络目标/输出路径/秘密选择通道；`make_local_source` 在边界校验子目录。PASS。
- **§13-8**：未新增非产品所需公共 Port / 全局状态 / 隐式环境 / 通用插件体系；`RunControl`/`Session` 为产品所需，`env` 仅限测试。PASS。
- **§13-9**：未丢失关键事件，未声称事件与报告无条件双向重建。PASS。
- **§13-10**：未宣称定位有效率 = 语义正确率，未引用单次竞品数据作业界平均。PASS。
- **§13-12**：冻结 `api:session@v1`，`.mbti` 与源码同提交（`pkg.generated.mbti` L2 注释 Generated，未手改），report/checklist 含实测证据；`INDEX.md` 不在本任务 `paths_write` 且任务书 §6 禁止改，追踪矩阵留主控合并阶段。PASS。

## 依赖方向

`moon.pkg` 仅 import `app:usecases`、`api:spi`、`platform:git`、`platform:local`（+ `moonbitlang/core/env` for test）。不 import `cli`/`eval`（`audit_deps` violations=0 佐证）。`core` 未 import 上层区；session 属 api/entry 组装根，命名具体 provider 合规。PASS。

## 测试审计

- 公共函数 L0 覆盖：`open`/`close`/`is_closed`、`generate`/`update`/`validate`/`search`、`open_default`、`make_local_source`、`RunControl` 均有黑盒用例（9/9）。PASS。
- 期望失败用 Result：门面返回 `Result`；测试用 `match Err(...)` 断言，未用 `try!`。PASS。
- 无占位/TODO：源码无 TODO、无占位实现。PASS。
- 既有断言未被修改/删除：numstat 324+/0-，仅 `session_test.mbt` 新增。PASS。

## 总结

M1-entry-api-session-001 交付完整、可复现：11 个变更文件全在白名单内，G1 门禁 / check / test / audit 全部退出码 0 可复现，`api:session@v1` 已随 `.mbti` 冻结，无 blocker、无 major；report §5 声明的三项偏差均为架构或上游冻结契约允许的 M1 范围裁剪且已显式声明，不构成阻塞。裁决：PASS。
