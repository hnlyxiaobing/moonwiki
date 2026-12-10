# M1-icr-api-session-v2-001 交付报告

- 任务：ICR：api/session 重导出 usecases DTO 并补 rebuild_index 门面（升 api:session@v2）
- 分支：`task/M1-icr-api-session-v2-001`
- 工作树：`.worktrees/M1-icr-api-session-v2-001`
- 模块名：`hnlyxiaobing/moonwiki`（同模块导入前缀 `hnlyxiaobing/moonwiki/src/...`）
- 基线：`main` 分支点 `97e936a`（`git merge-base main HEAD = 97e936a`）；期间 `main` 前进（eval 合并），未手动合 main，`src/api/session` 与 `src/eval` 不相交无冲突。

## 1 上游契约核对

`requires`（冻结契约，逐项确认存在且版本一致）：

| requires | 核对结果 |
|---|---|
| `app:usecases@v1` | 存在；`src/app/usecases/pkg.generated.mbti` 确认 11 个目标类型均为 `pub` |
| `api:spi@v2` | 存在；`GitAccess`/`ModelProvider`/`EmbeddingProvider`/`ProgressSink`/`CancellationToken` + 离线 fakes 可用 |
| `platform:local@v1` | 存在；`make_local_source` 边界复用其路径规范化 |
| `platform:git@v1` | 存在；`GitCliAccess` 用于默认组装 |

`provides: api:session@v2`：纯 additive 升版——未删除/改义 v1 既有签名，仅新增重导出别名与 `rebuild_index` 门面。INDEX 契约表按任务书约定在合并后更新（本任务 `paths_write` 不含 `INDEX.md`，未越界修改）。

**重导出类型清单（以 usecases `.mbti` 为准，全部确认为 `pub`）**：
`GenerateOptions`、`GenerateReport`、`UpdateOptions`、`UpdateReport`、`ValidateOptions`、`ValidateReport`、`SearchOptions`、`SearchReport`、`IndexOptions`、`IndexReport`、错误类型 `UseCaseError`。无缺失、无非 pub 项被误导出。

## 2 实现内容

### M1：DTO 重导出墙（commit `91c4d9e`）

新增 `src/api/session/reexport.mbt`，对上述 11 个类型各写一行透明别名：

```moonbit
pub type GenerateOptions = @usecases.GenerateOptions
// ... 其余 9 个 DTO ...
pub type UseCaseError = @usecases.UseCaseError
```

- 别名透明：`@session.GenerateOptions` 与 `@usecases.GenerateOptions` 是同一类型，v1 门面签名（仍写 `@usecases.*`）行为不变，已冻结的 v1 调用方与既有测试零破坏。
- 工具链自动把这些别名写进 `src/api/session/pkg.generated.mbti`，形式为 `pub using @usecases {type X}`——这正是下游包经 `@session.*` 可见所需的接口声明。未手改 `.mbti`。
- `src/api/session/lib.mbt` 模块布局注释同步更新（纳入 `reexport.mbt`，版本标注 v2），属文档性 additive 改动。

**throwaway spike 证明（关键证据，已删除未入库）**：在 `src/_z_spike_consumer/` 临时建一个仅 `import` `@session` + `@spi`（不 import `@usecases`）的包，构造 `@session.GenerateOptions`（经 `::default`）、`@session.IndexOptions`（记录字面量）并读字段，构造 `@session.UseCaseError::Cancelled` 并调 `kind()`。`moon check -d` 通过（exit 0），证明只依赖 session 即可消费 DTO。验证后整个 spike 目录（含工具链生成的 `.mbti`）已删除，`git status --porcelain` 为空，未提交。

### M2：rebuild_index 门面 + L0（commit `0358d55`）

在 `src/api/session/facade.mbt` 新增 `Session::rebuild_index`，与 `search` 门面同构（相同 trait bound：`G : GitAccess` + `P : ProgressSink` + `C : CancellationToken`，`M/E` 不约束，精确镜像 `app:usecases@v1` 的 `rebuild_index` 签名）：收 `RunControl`，内部透传 `@usecases.rebuild_index`，错误经 `SessionError` 包装，返回 `Result[@usecases.IndexReport, SessionError]`。闭 Session / 预取消 token 与其他门面一致短路。

新增 5 条 L0 黑盒用例（`src/api/session/session_test.mbt`，离线 spi fakes，零网络零真实模型）：
1. 重导出 DTO 可经 `@session.*` 构造并读字段（锁别名契约）。
2. `rebuild_index` happy path：`chunk_count > 0`、`files_eligible > 0`、`!partial`。
3. 空 `run_id` → `SessionError::UseCase(UseCaseError::InvalidInput(_))`。
4. 闭 Session → `SessionError::Closed(_)`。
5. 预取消 token → `SessionError::UseCase(UseCaseError::Cancelled)` 且 `model.recorded_count() == 0`。

`.mbti` 随源码同提交（新增 `Session::rebuild_index` 声明，纯新增无删除行）。

## 3 验收命令与实测结果

全部在 worktree 绝对路径 `D:/MoonBit/moonwiki/.worktrees/M1-icr-api-session-v2-001` 内亲自执行。

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-icr-api-session-v2-001 --base main` | exit 0，末行 `[GATE] PASS` |
| 2 | `moon test src/api/session -v` | exit 0，`test run completed total=14 passed=14 failed=0 skipped=0 unsupported=0`；`Total tests: 14, passed: 14, failed: 0.` |
| 3 | `moon check -d` | exit 0（`Finished. moon: ran N tasks, now up to date`，零警告） |
| 4 | `moon run scripts/audit_deps.mbtx --root .` | exit 0，`audit: packages=15 violations=0` |

gate 关键输出原文：
```
[INFO] isolation: worktree (git-dir `D:/MoonBit/moonwiki/.git/worktrees/M1-icr-api-session-v2-001`)
[PASS] fmt --check
[PASS] check --deny-warn
[PASS] test
[PASS] dependency audit
[INFO] whitelist diff base: merge-base(main, HEAD) = 97e936a26a49f0085da1ee1ee0bdb5f95818546e
[PASS] whitelist audit (7 changed files, all within paths_write)
[GATE] PASS
```

`test total=` 原文：`test run completed total=14 passed=14 failed=0 skipped=0 unsupported=0`

白名单审计 diff（`merge-base..HEAD`）共 7 个文件，全部命中 `paths_write`：源码 5 个（`src/api/session/{facade,lib,reexport,session_test}.mbt` + `pkg.generated.mbti`，命中 `src/api/session/**`）与交付文档 2 个（`docs/tasks/M1-icr-api-session-v2-001/{checklist,report}.md`，命中任务书白名单的精确路径）。`main` 前进产生的 `src/eval/**`、`docs/tasks/M1-eval-001/**`、`INDEX.md` 经 `merge-base` 排除，未进入本分支 diff。

## 4 关键决策

1. **用 `pub type` 别名而非改门面签名**：别名透明，v1 门面签名与行为完全不变，已冻结消费者零破坏；下游经 `@session.*` 即可构造/读字段，无需 import app（`audit_deps` 禁 cli → app）。这正是主控隔离 spike 实测验证过的方向。
2. **只重导出任务书列出的 11 个类型**：嵌套记录类型（`GeneratedPage`/`SearchHit` 等）下游靠类型推断读字段即可，无需命名；避免超出任务书范围的 additive 面。
3. **`rebuild_index` 门面镜像 `search`**：两者在 usecases 的 trait bound 完全一致（只约束 `G` + 进度/取消），逐行同构保证一致性，且避免 `-d` 下未用 trait bound 警告。
4. **spike 放仓库模块内、用完即删**：证明只 import session 可消费 DTO；因不在 `paths_write` 内，验证后立即删除（含生成的 `.mbti` 与空目录），保证 `git status --porcelain` 为空、白名单审计不受污染。
5. **`.mbti` 一律工具链生成**：`moon check` 自动生成/更新，从未手改；diff 纯新增。

## 5 偏差声明

无功能性偏差。仅有的非源码改动是文档注释同步（`lib.mbt`/`facade.mbt` 头部标注 v2、`lib.mbt` 布局表纳入 `reexport.mbt`），均在 `paths_write` 内、纯 additive、不影响任何签名或行为。未修改 `moon.mod`、`INDEX.md`、其他任务文件、`.trae/**`、`scripts/**`、usecases/runner/spi/platform/core 任何冻结契约；未删除或削弱既有测试断言；未联网、未调真实模型。

## 6 结论

`[GATE] PASS`（`isolation: worktree`），`test total=14 passed=14 failed=0`，`moon check -d` 零警告，依赖审计 `violations=0`，白名单 5 文件全合规。DTO 墙已打通：下游可经 `@session.*` 合规消费 usecases DTO 而无需 import app，`index rebuild` 已透传至 Session 门面。`api:session@v1` → `@v2` 为纯 additive 升版，v1 调用方零破坏。可交回分支由主控合并（不自行合并、不更新任务状态）。
