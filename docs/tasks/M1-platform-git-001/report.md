# M1-platform-git-001 交付报告

- 任务：实现 GitAccess 本地/bare 快照、plumbing 与 diff/churn
- 分支：`task/M1-platform-git-001`
- 工作树：`.worktrees/M1-platform-git-001`
- **结论：blocked（冻结契约缺陷，走 ICR）。** 离线可验证核心已实现并通过全部门禁；
  `impl @spi.GitAccess` 因 `api:spi@v1` 的 trait 只读而无法在 `platform/**` 落地（§1）。

## 1 上游契约核对

`requires` 两个契约均存在且 `.mbti` 与源码一致：

- `api:spi@v1`（`src/api/spi/pkg.generated.mbti`）：`GitAccess`、`Source`、`InventoryPolicy`、
  `SnapshotHandle`、`ManifestStream`、`FileMetadata`、`ReadOutput`、`ChangeCandidates`、
  `ChurnData`、`SpiError`、`CancellationToken` 全部存在，签名与本任务书 §3 描述一致。
- `core:model@v1`（`src/core/model/pkg.generated.mbti`）：`RepoPath`、`FileEntry`、`Snapshot`、
  `FileKind`、`Sensitivity` 全部存在。

### 1.1 契约缺陷（blocker）

五个 SPI 边界在 `.mbti` 中均为 `pub trait`：

```
src/api/spi/pkg.generated.mbti:386 pub trait CancellationToken
src/api/spi/pkg.generated.mbti:392 pub trait EmbeddingProvider
src/api/spi/pkg.generated.mbti:397 pub trait GitAccess
src/api/spi/pkg.generated.mbti:405 pub trait ModelProvider
src/api/spi/pkg.generated.mbti:410 pub trait ProgressSink
```

MoonBit 中 `pub trait` 对其它包只读，只允许定义包内实现。把本包的
`pub impl @spi.GitAccess for GitCliAccess` 加上后，`moon check -d` 精确报错：

```
Error: [4145]
   ╭─[ src/platform/git/git_access.mbt ]
   │  pub impl @spi.GitAccess for GitCliAccess with fn prepare(...)
   │            ──┬─
   │              ╰─── Cannot implement trait '@moonwiki/moonwiki/src/api/spi.GitAccess'
   │                    because it is readonly.
```

最小复现（独立临时模块，两包 a/b）：`a` 声明 `pub trait T`，`b` 写
`pub impl @a.T for S` → 同一 `[4145] readonly`；把 `a` 改为 `pub(open) trait T` 后
`moon check` 退出 0。因此这不是本包写法问题，而是冻结契约的可实现性缺陷。

**ICR 请求（§3.4）**：将 `api/spi` 中 `GitAccess`、`ModelProvider`、`EmbeddingProvider`、
`ProgressSink`、`CancellationToken` 五个声明改为 `pub(open) trait`（不改变任何签名与语义），
并按契约纪律升级契约版本 / 更新追踪记录。该修改不属于本任务 `paths_write`，未自行改动。
ICR 落地后本包只需补回 `git_access.mbt` / `diff.mbt` 末尾的 5 个 trait impl 转发（每个 4-6 行），
`.mbti` 中新增 5 个 `impl` 行、不删除既有行。

`SpiError` 等数据类型的 `pub(all)` 可见性正常，构造与匹配均可用，无需变更。

## 2 实现内容

包结构（`src/platform/git`，全部为新增文件）：

| 文件 | 职责 |
|---|---|
| `moon.pkg` | import `api/spi`、`core/model`、`encoding/utf8`；`native-stub` 注册 `stub.c` |
| `command.mbt` | `GitCommand`（程序 / argv / cwd 校验）、`GitCommandOutput`、注入式 `GitRunner`、`GitRunner::system` 与本机捕获帧解码 |
| `stub.c` | 无 shell 的同步子进程捕获（Windows `CreateProcessW` / POSIX `fork+execvp`），stdout/stderr 双流并发读取，8 MiB 上限 |
| `manifest.mbt` | `ls-tree -r -l -z` 解析、glob（`*` / `?` / `**`）、policy 过滤、上限、`FileEntry`/`Snapshot` 构造、manifest 哈希 |
| `git_access.mbt` | `GitCliAccess` 构造、`prepare` / `manifest` / `read`、错误映射、取消传播、诊断可见性 |
| `diff.mbt` | `compare`（`diff --name-status -z`）与 `churn`（`log --name-only -z --since=`）解析、窗口校验 |
| `security.mbt` | URL userinfo 脱敏（`user:secret@host` → `***@host`） |
| `*_test.mbt` | 同包黑盒 L0 用例（`@git.` 限定），脚本化假执行器，全程离线 |

设计要点：

- **无 shell**：`stub.c` 直接以 argv 数组启动 `git`，仓库路径 / revision 不会被解释为 shell 语法；
  Windows 端按 `CreateProcessW` 规则转义参数，POSIX 端 `execvp`。
- **不看 checkout**：只用 `rev-parse` / `ls-tree` / `cat-file`，不触发 smudge filter 或 hook。
- **内容身份**：`content_hash` 直接采用 git blob object id，manifest 身份与 git 记录一致。
- **不静默排除**：符号链接、submodule、policy 未命中 / 被排除的路径都进入 Snapshot，`eligible=false`
  且带非空 `skip_reason`；`max_files` / `max_bytes` 只统计 eligible 文件。
- **不重试**：runner 与适配器均单次调用，失败立即 `Err`。
- **无时钟 / 无网络**：快照 id 由实例计数 + 内容指纹生成；远程 `Source` 直接拒绝且不执行任何命令。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-platform-git-001 --base main` | `[GATE] PASS`，exit 0（fmt / check -d / test / audit / whitelist 全 PASS） |
| 2 | `moon test src/platform/git` | 54 passed, 0 failed（≥ 25） |
| 3 | `moon check -d` | exit 0，0 error / 0 warning |
| 4 | `moon info` | 生成 `src/platform/git/pkg.generated.mbti`；相对 M1 提交 `git diff --numstat` = `2 0`（删除行 0） |
| 5 | `moon run scripts/audit_deps.mbtx --root .` | exit 0，`packages=7 violations=0` |
| 6 | `git diff --name-only $(git merge-base main HEAD)..HEAD` ∩ `paths_write` | 空（16 files，均在本任务 `paths_write` 内；gate whitelist PASS）。注：字面命令 `main..HEAD` 会因 main 在本分支点之后修改了其它任务书而列出无关的 `docs/tasks/M1-core-*` / `M1-platform-local-001` 文件，见 §5.8 |
| 7 | `moon fmt --check`（gate 第 1 步） | PASS（仅对 `src/platform/git` 执行过格式化） |

机器：Windows / `x86_64-pc-windows-msvc`，`moon` 0.1.20261207（本机实测输出）。

## 4 公开 API 与不变量映射

`mbti` 公开面（节选，完整见生成文件）：

- `CAPTURE_LIMIT`、`redact_userinfo`
- `GitCliAccess::{make, system, prepared_count, snapshot_of, resolved_commit, prepare, manifest, read, compare, churn}`
- `GitCommand::{make, program, args, cwd}`
- `GitCommandOutput::{make, from_text, exit_code, stdout, stderr, stdout_truncated, stdout_text, stderr_text}`
- `GitRunner::{make, run, system}`（类型本身非 `pub`，不上升为公共 SPI）

构造入口：`GitCliAccess::make(GitRunner)`（测试注入）与 `GitCliAccess::system()`（生产）。

| 不变量（任务书 §5.5） | 用例 |
|---|---|
| `prepare` | `prepare records rev-parse then ls-tree plumbing`、`prepare yields the standard manifest...`、`subdir scope...` |
| `manifest` | `manifest entries agree with the snapshot...`、`manifest next_batch(0)...` |
| `read` | `read returns the full blob...`、`read truncates...`、`read with a zero limit...` |
| `compare` | `compare parses added / removed / modified and sorts them`、`compare uses the resolved commits...` |
| `churn` | `churn counts occurrences...`、`churn is stable across repeated calls...` |
| manifest / Snapshot 一致（path/size/hash） | `manifest entries agree with the snapshot (path, size, content hash)` |
| 非法 / 越界 / 绝对路径拒绝 | `read rejects absolute paths` / `dot-dot` / `backslash`；`read rejects a negative byte limit...` |
| `read` 截断与上限 | `read truncates at the byte limit and marks it`、`read with a zero limit...` |
| diff 解析 | `compare parses added / removed / modified and sorts them` |
| churn 计数与窗口稳定 | `churn counts occurrences...`、`churn is stable across repeated calls...` |
| 取消可观察 | `cancellation before prepare...`、`cancellation during rev-parse stops before ls-tree` |
| 凭据不泄漏 | `redact_userinfo*`（4 个）、`non-repository input maps to a redacted provider error`、`cat-file failure maps to a redacted provider error`、`remote sources are rejected without executing git` |
| 远程 Source 明确报错且不联网 | `remote sources are rejected without executing git`（0 次命令调用） |

## 5 偏差声明

1. **blocker：trait 实现缺失。** 五个 `GitAccess` 方法已作为 inherent 方法实现并被 54 个用例覆盖，
   但 `impl @spi.GitAccess` 无法编译（§1.1）。本分支不可合并为 `platform:git@v1`，需 ICR。
2. **真实 runner 未纳入 L0。** `GitRunner::system` + `stub.c` 随 native 构建编译并链接；
   本机用临时探针实测过 `git --version` 捕获与缺失程序路径。按任务书要求 L0 用例全部使用脚本化假执行器，
   故真实 git 输出路径的运行期质量标注 **unverified**。
3. **POSIX 分支未实机编译。** 本机为 Windows/MSVC，`stub.c` 的 `fork/execvp/poll` 分支未经本机编译验证，
   标注 **unverified**（Windows 分支已由 native 构建与探针验证）。
4. **大 blob 读取上限。** 捕获硬上限 8 MiB；`byte_limit >= 8 MiB` 且实际输出更大会返回显式 `Provider` 错误，
   不做流式分段读取（超出 L0 范围，标注 unverified）。小于上限时按 `byte_limit` 正常截断。
5. **manifest 包含 ineligible 条目。** 为满足“不得静默排除”，符号链接 / submodule / policy 排除项保留在
   Snapshot 与 manifest 中（`eligible=false` + `skip_reason`），上限只统计 eligible 文件。
6. **分类为适配器本地启发式。** `FileKind` / `language` 仅按路径与扩展名推导，`Sensitivity` 恒为 `Normal`；
   不读取文件内容、不做秘密扫描。
7. **远程能力 out of scope。** 不实现 clone/fetch/鉴权，`Source::is_remote` 一律 `InvalidSource` 且零命令调用。
8. **`main..HEAD` 与 merge-base 差异。** `main` 在本分支点 `9c841a6` 之后又提交了
   `e3baab0 chore(tasks): mark W2 tasks dispatched`，修改了多份任务书；因此字面 `git diff --name-only main..HEAD`
   会把 main 侧的这些修改反向列入（`M docs/tasks/M1-core-*` 等），并非本任务改动。
   本任务自身差异以 `git merge-base main HEAD..HEAD` 为准（16 个文件，全部在 `paths_write`），
   与 `scripts/gate.mbtx` 的 whitelist 口径一致。未修改任何其它任务书。

## 6 结论

- 离线快照 / plumbing / diff / churn 核心、取消、脱敏与平台差异夹具已完成，`moon check -d`、54 个 L0 用例、
  依赖审计与 whitelist 门禁全部通过。
- 因 `api:spi@v1` 的 trait 只读，`platform:git@v1` 的 SPI 实现被阻断；按 ICR 流程挂起，未自行修改冻结契约。
- ICR 将五个 trait 改为 `pub(open) trait` 后，恢复 5 个转发 impl 并补一条“trait 对象调用”用例即可收尾。
