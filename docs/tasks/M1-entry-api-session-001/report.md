# M1-entry-api-session-001 交付报告

- 任务：实现 Session 运行时与默认组装根（api/session）
- 分支：`task/M1-entry-api-session-001`
- 工作树：`D:/MoonBit/moonwiki/.worktrees/M1-entry-api-session-001`
- 角色：moonbit-entry-dev（entry / contract 边界）

## 1 上游契约核对

`requires` 四项在当前分支（merge-base `main` = `92e9d38`，已含 M1-app-usecases-001）均存在，且与任务书描述一致；实现用到的精确签名核对自各包源码与 `pkg.generated.mbti`，未臆测：

| requires | 使用点 | 核对到的签名（源码 / .mbti） |
|---|---|---|
| `app:usecases@v1` | 门面透传 + DTO | `generate/update/validate/search` 函数及 trait 边界（`generate`: `G:GitAccess, M:ModelProvider, E, P:ProgressSink, C:CancellationToken`；`validate`: 仅 `P, C`；`search`: 仅 `G, P, C`）；`Services::make`、`GenerateOptions/UpdateOptions/ValidateOptions/SearchOptions`、各 `*Report` |
| `api:spi@v2` | provider 注入与 fakes | `GitAccess/ModelProvider/EmbeddingProvider/ProgressSink/CancellationToken`（`pub(open)` trait，跨包 impl 可见）；`FakeGitAccess::default`、`RecordingModelProvider::make`、`RecordingEmbeddingProvider::make`、`FakeCancellationToken::{make,cancel,on_cancel,is_cancelled}`、`RecordingProgressSink::make`、`Source::make_local`、`InventoryPolicy::make`、`SpiError` |
| `platform:git@v1` | 默认组装 GitAccess | `GitCliAccess::system() -> GitCliAccess`（无 shell、子进程、拒远端）、`prepared_count`；`prepare` 支持本地源（`source.local_path()`）， plumbing 仅 `rev-parse`/`ls-tree` |
| `platform:local@v1` | 组装边界路径安全 | `normalize(input) -> Result[String, PathError]`、`PathError::message` |

已知上游 ICR（不阻塞，仅知晓）：`app:runner@v1` `BudgetLedger::is_idle()` 过严，usecases 已区内绕行；本任务只组装、不触达 runner 内部，沿用 usecases 约定，未修改 runner。

## 2 实现内容

新增包 `src/api/session`（`api:session@v1`），仅写 `paths_write` 白名单：

- `moon.pkg` — 显式导入 `app:usecases@v1`、`api:spi@v2`、`platform:git@v1`、`platform:local@v1`（`@local`）；`env` 仅供测试。
- `error.mbt` — `SessionError`（`Closed` / `UseCase` / `InvalidInput`）+ `message` / `kind`（稳定标签供 cli 映射退出码）。
- `run_control.mbt` — `RunControl[P, C]`：每次运行的 progress sink + 取消令牌，不暴露实验异步运行时类型。
- `session.mbt` — `Session[G, M, E]`（持有 config + 三个 provider + 共享数组单元的 `closed`/`run_token`，无全局单例）、`SessionConfig`；`open` / `close`（幂等，关闭时取消在途 run token）/ `is_closed` / `config`。
- `facade.mbt` — `generate` / `update` / `validate` / `search` 同步门面：复用 Session 持有的 provider；每次运行新建 run token 并把调用者令牌链接到它（调用者取消或 `close` 都能取消在途运行）；已关闭 Session 与已取消令牌在触及 provider 前短路；`UseCaseError` 映射进 `SessionError`。
- `assembly.mbt` — 默认组装根：`Session::open_default` = `platform:git GitCliAccess` + spi 离线 fakes（无网络）；`make_local_source` 在组装边界用 `platform:local` 校验非空子目录（纵深防御）；导出 `DefaultSession` 类型别名。
- `lib.mbt` — 包 surface 索引。
- `session_test.mbt` — 9 个黑盒 L0 测试（全离线 spi fakes + 1 个经真实本地 git 的默认组装 dry_run）：生命周期/幂等/已关闭拒绝、双 Session 独立、generate 透传、调用者取消传播、update no_change、validate/search 透传、`make_local_source` 路径安全、默认组装可运行。
- `pkg.generated.mbti` — `moon info` 生成，与源码同提交，未手改。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-entry-api-session-001 --base main` | 退出码 0；末行原文 `[GATE] PASS`（whitelist: 9 changed files, all within paths_write；fmt/check/test/audit 全 PASS） |
| 2 | `moon test src/api/session -v` | 退出码 0；原文 `test run completed total=9 passed=9 failed=0 skipped=0 unsupported=0` / `Total tests: 9, passed: 9, failed: 0.` |
| 3 | `moon check -d` | 退出码 0；`Finished. moon: no work to do`（零错误零警告） |
| 4 | `moon run scripts/audit_deps.mbtx --root .` | 退出码 0；原文 `audit: source=moon_tree root=.` / `audit: packages=15 violations=0` |

全模块回归：`moon test` → `total=904 passed=904 failed=0`（含本包 9 个）。

提交记录（同一分支按序）：
- `8633241` feat(api/session): Session 生命周期 + generate/update 门面（M1）
- `d43684e` feat(api/session): validate/search 门面 + 默认组装（M2）

`test total=` 原文：`test run completed total=9 passed=9 failed=0 skipped=0 unsupported=0`。
gate 末行原文：`[GATE] PASS`。

## 4 关键决策

1. **泛型 `Session[G, M, E]`，进度 sink 每次运行注入**：MoonBit 此工具链 trait 对象非一等类型，故 Session 持具体 provider 类型；进度 sink 属“每次运行”（架构 §5.4 的 RunControl），不存入 Session，因此 `open` 接收三个 provider 而非含 progress 的 `Services`。下游 cli/eval 以具体类型实例化，或用 `open_default`。
2. **共享数组单元承载生命周期状态**：MoonBit 按值传 `self`，标量字段的变更会丢失；`closed`/`run_token` 用 `Array` 单元（共享引用），与 spi fakes / platform 适配器同惯例，保证 `close` 的副作用在多次按值传递间可见，且两个 Session 互不干扰。
3. **门面样板内联而非抽取辅助函数**：`-d`（警告即错误）下未使用的 trait 边界会报错；每个门面的边界由同函数体内直接的 `@usecases.*` 调用“使用”，故逐一面内联（与 usecases 的边界精确对齐：generate/update 约束 G+M，validate 仅 P+C，search 仅 G+P+C）。
4. **已取消令牌入口短路**：`FakeCancellationToken::on_cancel` 对“注册时已取消”的令牌不立即触发回调，故门面在入口显式检查 `rc.cancel.is_cancelled()` 并返回 `UseCase(Cancelled)`，保证 pre-cancel 可观测；运行中取消仍走 on_cancel 链接到 session 自有 run token。
5. **默认组装离线**：`open_default` 的 model/embedding 是 spi fakes，真实 provider 适配器归 M2；dry_run 与 validate/search 零模型可直接运行，真实模型调用在 M2 前会以 `ScriptExhausted` 显式失败而非静默联网。

## 5 偏差声明

1. **platform:local 接入范围**：任务书表述默认组装把 platform:local（FS/进程/HTTP/锁/journal）与 platform:git 接到 spi 端口。实际 platform:git 自带 native stub 实现子进程（不依赖 platform:local 的 process 模块），且 app:usecases 当前不做磁盘持久化（无 FS/lock/journal 消费方）。故本任务在 `make_local_source` 处把 platform:local 的路径安全校验接到 spi `Source` 端口（真实、可测），FS/锁/journal 的持久化接入留待状态/输出持久化引入时（届时 usecases 会产生消费方），不属占位实现，仅为 M1 范围裁剪。
2. **close 取消在途工作的跨线程断言**：机制已实现（`close` 触发共享的在途 run token，usecases 在检查点观测取消并返回）。L0 覆盖了 pre-cancel 传播、已关闭拒绝、双 Session 独立；但“另一线程 close 中断运行中调用”的真并发断言依赖线程原语，而当前代码库未使用任何线程/async 原语（架构明确本波次为同步门面），故该跨线程路径留待 eval/并发 harness（M2）以可复现方式验证，未在此宣称已实测。
3. **门面签名与架构 §5.4 示意形状的差异**：§5.4 形状为示意（“精确签名以 .mbti 为准”）。实际四个门面均接收 `RunControl`（含 validate/search，以支持取消与进度），`Session::open` 接收 config + 三个 provider（progress 随 RunControl 每次传入）而非 `open(config, services)`。冻结契约以本包 `pkg.generated.mbti` 为准。

无 TODO / 无占位实现；未改 moon.mod、INDEX.md、其他包、.trae/**、scripts/**；未联网、未调真实模型；未削弱或删除既有测试断言。

## 6 结论

任务 `M1-entry-api-session-001` 完成（done）。`api:session@v1` 已冻结并随源码与 `.mbti` 同提交；L0 全绿，gate 末行 `[GATE] PASS`。遗留风险见 §5 偏差声明（均为 M1 范围裁剪，不阻塞 cli/eval 消费）。
