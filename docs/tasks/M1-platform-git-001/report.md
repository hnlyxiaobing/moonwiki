# M1-platform-git-001 交付报告

- 任务：实现 GitAccess 本地/bare 快照、plumbing 与 diff/churn
- 分支：`task/M1-platform-git-001`
- 工作树：`.worktrees/M1-platform-git-001`
- **结论：G3 第 1 轮 3 个 major 已闭环。** ICR `M1-contract-spi-002` 将五类 SPI trait 改为
  `pub(open) trait`（`api:spi@v2`，`1f22ea7`；merge `7acbbd9` 已把 main 合入本分支），
  本包已补 `impl @spi.GitAccess`；本轮修复 manifest 指纹字段、子进程环境净化，并在本报告
  §5/§6 显式声明 `read`/`compare`/`churn` 的取消观测缺口。最终 64 个 L0 用例与全部门禁通过。

## 1 上游契约核对

- `api:spi@v2`（`src/api/spi/pkg.generated.mbti:386-410`）：五类边界现为 `pub(open) trait`，
  `GitAccess`、`Source`、`InventoryPolicy`、`SnapshotHandle`、`ManifestStream`、`FileMetadata`、
  `ReadOutput`、`ChangeCandidates`、`ChurnData`、`SpiError`、`CancellationToken` 签名与本任务书一致。
- `core:model@v1`：`RepoPath`、`FileEntry`、`Snapshot`、`FileKind`、`Sensitivity` 未变。
- 任务书 `requires` 已是 `api:spi@v2` / `core:model@v1`（由主控更新，本任务未改 task.yaml）。

### 1.1 blocker 与 ICR 结论（历史记录）

`api:spi@v1` 的五个 trait 为 `pub trait`（跨包只读），`pub impl @spi.GitAccess for GitCliAccess`
曾触发：

```
Error: [4145] Cannot implement trait '@hnlyxiaobing/moonwiki/src/api/spi.GitAccess' because it is readonly.
```

独立两包最小复现确认；ICR 请求为“五类 trait 改 `pub(open) trait`，签名不变”。
ICR `M1-contract-spi-002` 已按此落地（`1f22ea7`），本分支 merge `7acbbd9` 后编译通过，
`src/platform/git/pkg.generated.mbti` 现包含：

```
pub impl @spi.GitAccess for GitCliAccess
```

**范围说明**：`platform/git` 只提供 `GitAccess` 一种能力，因此只实现该 trait 的 5 个方法
（prepare / manifest / read / compare / churn）。其余 4 类 trait 分别属于 model / embedding /
progress 适配器，本包不实现（在该包加空实现会违反“适配器只实现自己声明的能力”且产生占位实现）。

## 2 实现内容

| 文件 | 职责 |
|---|---|
| `moon.pkg` | import `api/spi`、`core/model`、`encoding/utf8`；`native-stub` 注册 `stub.c` |
| `command.mbt` | `GitCommand`（程序 / argv / cwd 校验）、`GitCommandOutput`、注入式 `GitRunner`、`GitRunner::system`、子进程环境策略 `git_environment_policy` 与本机捕获帧解码 |
| `stub.c` | 无 shell 的同步子进程捕获（Windows `CreateProcessW` / POSIX `fork+execve`）：从父环境过滤 `GIT_*` 并强制 `GIT_TERMINAL_PROMPT=0`，stdout/stderr 双流并发读取，8 MiB 上限 |
| `manifest.mbt` | `ls-tree -r -l -z` 解析、glob（`*` / `?` / `**`，记忆化 + 模式长度上限）、policy 过滤、上限、`FileEntry`/`Snapshot` 构造、含 kind 的 manifest 指纹 |
| `git_access.mbt` | `GitCliAccess` 构造、`prepare` / `manifest` / `read`、错误映射、取消传播、诊断可见性、**`impl @spi.GitAccess` 转发** |
| `diff.mbt` | `compare`（`diff --name-status -z`）与 `churn`（`log --name-only -z --since=`）解析、窗口校验、**`impl @spi.GitAccess` 转发** |
| `security.mbt` | URL userinfo 脱敏（`user:secret@host` → `***@host`）、诊断控制字符展平与长度上限 |
| `*_test.mbt` | 同包黑盒 L0 用例（`@git.` 限定），脚本化假执行器，全程离线 |

设计要点：

- **无 shell**：`stub.c` 直接以 argv 数组启动 `git`，仓库路径 / revision 不会被解释为 shell 语法；
  Windows 端按 `CreateProcessW` 规则转义参数并设置 `CREATE_UNICODE_ENVIRONMENT`，POSIX 端 `execve`。
- **子进程环境不可劫持**：`git_environment_policy()` 声明“丢弃 `GIT_` 前缀 + 强制
  `GIT_TERMINAL_PROMPT=0`”；C 端从父进程环境过滤后构造子环境（Windows
  `GetEnvironmentStringsW` / POSIX `environ`），因此父进程的 `GIT_DIR`、`GIT_WORK_TREE`、
  `GIT_CONFIG_*` 无法改变目标仓库或配置。
- **不看 checkout**：只用 `rev-parse` / `ls-tree` / `cat-file`，不触发 smudge filter 或 hook。
- **内容身份**：`content_hash` 直接采用 git blob object id；`manifest_fingerprint` 覆盖架构 §5.1
  要求的路径、类型（`FileKind`）、大小与内容哈希，并以 `mh2-` 前缀标识输入格式版本。
- **不静默排除**：符号链接、submodule、policy 未命中 / 被排除的路径都进入 Snapshot，`eligible=false`
  且带非空 `skip_reason`；`max_files` / `max_bytes` 只统计 eligible 文件。
- **不重试 / 无时钟 / 无网络**：runner 与适配器均单次调用；快照 id 由实例计数 + 内容指纹生成；
  远程 `Source` 直接 `InvalidSource` 且零命令调用。
- **trait 实现零逻辑**：5 个 `pub impl` 方法仅转发到 inherent 实现，不新增重试、预算或事件旁路。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-platform-git-001 --base main` | `[GATE] PASS`，exit 0（fmt / check -d / test / audit / whitelist 全 PASS） |
| 2 | `moon test src/platform/git -v` | 64 passed, 0 failed（≥ 25；含 1 个 SPI trait-bound 用例、1 个真实子进程环境净化用例） |
| 3 | `moon check -d` | exit 0，0 error / 0 warning |
| 4 | `moon info` | 生成 `src/platform/git/pkg.generated.mbti`；相对 M1 提交 `numstat = 3 0`（删除行 0） |
| 5 | `moon run scripts/audit_deps.mbtx --root .` | exit 0，`packages=7 violations=0` |
| 6 | `git diff --name-only main..HEAD` ∩ `paths_write` | 空（17 个文件，均在本任务 `paths_write` 内） |
| 7 | `moon fmt --check`（gate 第 1 步） | PASS（仅对 `src/platform/git` 执行过格式化） |

机器：Windows / `x86_64-pc-windows-msvc`，`moon` 0.1.20261207（本机实测输出）。

## 4 公开 API 与不变量映射

`mbti` 公开面（节选，完整见生成文件）：

- `pub impl @spi.GitAccess for GitCliAccess`（prepare / manifest / read / compare / churn）
- `CAPTURE_LIMIT`、`MAX_GLOB_PATTERN`、`MAX_DIAGNOSTIC`、`redact_userinfo`
- `manifest_fingerprint`、`git_environment_policy`、`is_git_env_name`
- `GitCliAccess::{make, system, prepared_count, snapshot_of, resolved_commit, prepare, manifest, read, compare, churn}`
- `GitCommand::{make, program, args, cwd}`
- `GitCommandOutput::{make, from_text, exit_code, stdout, stderr, stdout_truncated, stdout_text, stderr_text}`
- `GitRunner::{make, run, system}`（类型本身非 `pub`，不上升为公共 SPI）

构造入口：`GitCliAccess::make(GitRunner)`（测试注入）与 `GitCliAccess::system()`（生产）。

| 不变量（任务书 §5.5） | 用例 |
|---|---|
| SPI 五方法可经 trait bound 调用 | `GitCliAccess satisfies the frozen GitAccess SPI for all five methods` |
| `prepare` | `prepare records rev-parse then ls-tree plumbing`、`prepare yields the standard manifest...`、`subdir scope...` |
| `manifest` | `manifest entries agree with the snapshot...`、`manifest next_batch(0)...` |
| `read` | `read returns the full blob...`、`read truncates...`、`read with a zero limit...` |
| `compare` | `compare parses added / removed / modified and sorts them`、`compare uses the resolved commits...` |
| `churn` | `churn counts occurrences...`、`churn is stable across repeated calls...` |
| manifest / Snapshot 一致（path/size/hash） | `manifest entries agree with the snapshot (path, size, content hash)` |
| manifest 指纹覆盖 path / kind / size / content_hash | `manifest fingerprint includes kind and is stable`（仅 kind 变化即改变指纹） |
| 子进程环境不可被 `GIT_*` 劫持 | `git environment policy drops GIT_* and forces prompt=0`、`git environment names are matched case-insensitively`、`spawned child cannot observe repository-redirection variables` |
| glob 回溯成本有界 | `over-long glob patterns are rejected as an invalid policy` |
| 诊断无控制字符且不泄漏凭据 | `diagnostics are flattened and control characters removed` |
| 非法 / 越界 / 绝对路径拒绝 | `read rejects absolute paths` / `dot-dot` / `backslash`；`read rejects a negative byte limit...` |
| `read` 截断与上限 | `read truncates at the byte limit and marks it`、`read with a zero limit...` |
| diff 解析 | `compare parses added / removed / modified and sorts them` |
| churn 计数与窗口稳定 | `churn counts occurrences...`、`churn is stable across repeated calls...` |
| 取消可观察 | `cancellation before prepare...`、`cancellation during rev-parse stops before ls-tree` |
| 凭据不泄漏 | `redact_userinfo*`（4 个）、`non-repository input maps to a redacted provider error`、`cat-file failure maps to a redacted provider error`、`remote sources are rejected without executing git` |
| 远程 Source 明确报错且不联网 | `remote sources are rejected without executing git`（0 次命令调用） |

## 5 偏差与 unverified 声明

1. **只实现 `GitAccess`。** 本包能力是 git 快照读取；`ModelProvider` / `EmbeddingProvider` /
   `ProgressSink` / `CancellationToken` 由对应适配器实现。ICR 已开放五类 trait 的可实现性，
   但本包不提供其它 4 类（不写无关占位实现）。
2. **真实 git runner 未纳入 L0（环境净化除外）。** `GitRunner::system` + `stub.c` 随 native 构建编译并链接；
   本轮新增的 `spawned child cannot observe repository-redirection variables` 会真实启动
   `cmd.exe` / `/bin/sh` 验证 `GIT_*` 已被剥离，但**真实 `git` 输出路径**的运行期质量仍标注 **unverified**，
   其余 L0 用例全部使用脚本化假执行器。
3. **POSIX 分支未实机编译。** 本机为 Windows/MSVC，`stub.c` 的 `fork/execve/poll` 分支（含本轮新增的
   `environ` 过滤）未经本机编译验证，标注 **unverified**（Windows 分支已由 native 构建与真实子进程用例验证）。
4. **大 blob 读取上限。** 捕获硬上限 8 MiB；`byte_limit >= 8 MiB` 且实际输出更大会返回显式 `Provider` 错误，
   不做流式分段读取（超出 L0 范围，标注 unverified）。小于上限时按 `byte_limit` 正常截断。
5. **manifest 包含 ineligible 条目。** 为满足“不得静默排除”，符号链接 / submodule / policy 排除项保留在
   Snapshot 与 manifest 中（`eligible=false` + `skip_reason`），上限只统计 eligible 文件。
6. **分类为适配器本地启发式。** `FileKind` / `language` 仅按路径与扩展名推导，`Sensitivity` 恒为 `Normal`；
   不读取文件内容、不做秘密扫描。
7. **远程能力 out of scope。** 不实现 clone/fetch/鉴权，`Source::is_remote` 一律 `InvalidSource` 且零命令调用。
8. **快照能力边界。** 本地路径以 `HEAD` 为快照点（`Source::make_local` 不携带 branch/tag/commit，
   远程 `Source` 在任何 revision 解析前即被拒绝），因此不存在可传入的任意 revision。
9. **`read` / `compare` / `churn` 不响应取消（契约缺口，unverified）。** 冻结的 `api:spi` 只在
   `prepare` 上声明 `T : CancellationToken` 参数，`read` / `compare` / `churn` 的签名没有 token，
   适配器无法在不修改冻结契约的前提下观测取消。影响：这三个方法执行单个同步 git 命令期间不可取消，
   只能在其返回后由调用方丢弃结果；`prepare` 的两个 plumbing 阶段仍逐阶段检查取消。
   本任务**未修改 `api/spi`**；补全该能力需要 ICR 为这三个方法增加可选的
   `CancellationToken` 参数（或由 app/runner 层在调用侧控制），在此之前该项标注 **unverified**。

## 6 G3 第 1 轮裁决闭环记录

G3 第 1 轮结论 PASS，但主控要求 3 个 major 在合并前闭环。本轮处理如下。

### 6.1 Major 1：manifest 指纹漏掉 `FileKind`

- 问题：原 `manifest_hash` 只折叠 path / size / content_hash，与架构 §5.1“排序后的路径、类型、大小和内容哈希”不符。
- 修复：重命名并改语义为 `pub fn manifest_fingerprint`，排序后依次折叠
  `path`、`kind_label(kind)`、`size`、`content_hash`，字段间用 `\u{0}` 分隔，记录间用 `\n` 分隔；
  输出加 `mh2-` 前缀，显式作废旧输入格式的指纹。
- 用例：`manifest fingerprint includes kind and is stable` 断言“仅 kind 变化必须改变指纹”、
  相同输入稳定、且前缀为 `mh2-`。

### 6.2 Major 2：`read` / `compare` / `churn` 无取消观测

- 结论：这是**冻结契约缺口**，不是适配器实现遗漏。`api:spi@v2` 只在 `prepare` 上带
  `T : CancellationToken`；`read`、`compare`、`churn` 无 token 参数。
- 处理：**不修改 `api/spi`**；在 §5 第 9 条显式声明偏差与影响，标注 **unverified**，并指出补全需 ICR。
  `prepare` 的 rev-parse / ls-tree 两个阶段仍逐阶段检查取消（3 个取消用例覆盖）。
- checklist 已同步记录该缺口。

### 6.3 Major 3：子进程完整继承环境可被 `GIT_*` 劫持

- 问题：原实现把父进程环境整块传给子进程，`GIT_DIR` / `GIT_WORK_TREE` / `GIT_CONFIG_*` /
  `GIT_TERMINAL_PROMPT` 可改变目标仓库、配置或触发凭据提示。
- 修复：MoonBit 侧新增 `pub fn git_environment_policy() -> (Array[String], Array[String])`
  （丢弃前缀 `["GIT_"]`，强制覆盖 `["GIT_TERMINAL_PROMPT=0"]`）；C 端不再接收整块环境，
  而是读取**父进程环境**（Windows `GetEnvironmentStringsW` / POSIX `environ`），
  大小写不敏感地过滤前缀、去掉同名覆盖项、追加覆盖项并排序后交给子进程。
  Windows 侧同时补上 `CREATE_UNICODE_ENVIRONMENT`（此前缺失会导致 `CreateProcessW` 返回
  `ERROR_INVALID_PARAMETER 87`）。
- 用例：`git environment policy drops GIT_* and forces prompt=0`、
  `git environment names are matched case-insensitively`、
  `spawned child cannot observe repository-redirection variables`（真实启动 `cmd.exe` / `/bin/sh`，
  设置 `GIT_DIR` / `GIT_WORK_TREE` / `GIT_CONFIG_GLOBAL` / `GIT_TERMINAL_PROMPT=1` 后断言子进程看不到毒值且提示被关闭）。

### 6.4 其余 minor

已修复：diff 尾部空 token / rename 空目标路径显式报错；`stderr_truncated` 解码为显式错误；
诊断控制字符展平与 512 字符上限；取消用例补齐到 rev-parse / ls-tree 两阶段；
glob 指数回溯改为记忆化并限制模式长度；报告/清单措辞与交叉引用。

延后（已声明）：公共测试接缝（`GitCliAccess::snapshot_of` / `resolved_commit` / `prepared_count`）仅用于 L0 诊断，
不上升为 SPI；`Source::make_local` 不带 revision，远程在解析前即拒绝（HEAD 硬编码为快照点）；
`task.md` frontmatter 仍写 `requires: api:spi@v1`（由主控同步，本任务未改任务书）；POSIX stub 实机验证留 L2（unverified）。

## 7 结论

- 契约 blocker 已由 ICR `api:spi@v2` 解除；`impl @spi.GitAccess` 跨包编译通过并被 trait-bound 用例覆盖。
- G3 第 1 轮的 3 个 major 已闭环：manifest 指纹纳入 `FileKind`；环境净化阻止 `GIT_*` 劫持；
  取消缺口在 §5 第 9 条显式声明并标注 unverified。
- 64 个黑盒 L0 用例、`moon check -d`、依赖审计与 gate whitelist 全部通过；`.mbti` 相对 M1 只增不删。
- 远程鉴权 / 网络、POSIX stub 实机验证、`read`/`compare`/`churn` 取消留待后续（unverified），已逐条声明。
