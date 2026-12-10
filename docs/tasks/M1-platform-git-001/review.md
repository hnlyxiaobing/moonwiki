# Review: M1-platform-git-001

- 评审人: moonbit-reviewer
- 结论: PASS（第 2 轮：3 个 major 全部闭环，0 blocker；未发现回归；残留均为 minor）
- 白名单审计: PASS（`merge-base(main, HEAD)..HEAD` 共 18 个文件，全部命中 `paths_write`，越界 0）
- 构建与测试: PASS（`moon check -d` exit 0；`moon test src/platform/git -v` → 64/64；`scripts/gate.mbtx` → `[GATE] PASS`）

---

## 第 1 轮评审记录（原文保留）

- 评审人: moonbit-reviewer
- 第 1 轮结论: PASS（0 blocker；3 项 major 需在下游集成前修正或显式声明）
- 白名单审计: PASS（`main..HEAD` 共 17 个文件，全部命中 `paths_write`，越界 0）
- 构建与测试: PASS（命令与结果见下）

### 0 复核基线（实测）

- HEAD `f6f4d3689118ed1d9d1a58aa5c0575610d3e0758`；base `main` = `1f22ea73e85a51940261ccfa952b2869e77aad88`；M1 `5f08d97`；M2 `5c9dc4d`。
- 白名单：`git diff --name-only main..HEAD` → 17 个文件（3 个本任务 docs + 14 个 `src/platform/git/**`），与 `paths_write` 求差集为空；gate 的 merge-base 白名单审计同样 `[PASS] whitelist audit (17 changed files, all within paths_write)`。
- `moon check -d` → exit 0。
- `moon test src/platform/git -v` → `Total tests: 55, passed: 55, failed: 0`（≥ 25）。
- `moon run scripts/gate.mbtx --task M1-platform-git-001 --base main` → exit 0，逐步 `[PASS] fmt --check` / `[PASS] check --deny-warn` / `[PASS] test` / `[PASS] dependency audit` / `[PASS] whitelist audit`，末行 `[GATE] PASS`。
- `moon info src/platform/git` 后 `git diff --stat -- src/platform/git/pkg.generated.mbti` 为空（`.mbti` 为生成物、未手改）；`git diff --numstat 5f08d97..HEAD -- pkg.generated.mbti` = `3 0`（相对 M1 删除行 0）。
- 依赖：`moon.pkg` 仅 import `api/spi`、`core/model`、`moonbitlang/core/encoding/utf8`，未 import `app` / `cli` / 根 `api` / `eval`。

### 发现（第 1 轮）

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| major | [manifest.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/manifest.mbt#L308-L323) | `manifest_hash` 只折叠 path / size / content_hash，未纳入 `FileEntry` 的 `kind`（类型）。当前 `file_kind_of` 是 path 的纯函数，暂无可见碰撞；但一旦分类规则随版本演进，同一 commit 的 `manifest_hash` 不变而 entries 的 kind 已变，下游增量/缓存会把"清单已变"误判为"未变"；实现本身还是 31 进制 `Int32`，抗碰撞弱。 | §5.1（manifest_hash 明确定义为"排序后的路径、类型、大小和内容哈希"）；§13-4（manifest/fingerprint 为最终依据） | 把 `kind`（建议并附算法/版本前缀）纳入折叠输入；在 doc 注释中声明非加密哈希的碰撞假设，避免"身份"被当作安全哈希。 |
| major | [git_access.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/git_access.mbt#L253-L293)、[diff.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/diff.mbt#L15-L60)、[diff.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/diff.mbt#L125-L182) | `read` / `compare` / `churn` 各自执行 `cat-file` / `diff` / `log` plumbing，但签名不含 `CancellationToken`，也没有任何取消观测点。任务书 §2.6 要求"在每个 plumbing 调用前后检查注入的 CancellationToken"，验收 §5.5 要求"取消在 plumbing 各阶段可观察"；而冻结的 `api:spi@v2` 这三个方法没有 token 参数，本包无法实现，`report.md` §5 也未把该缺口列为偏差。 | §5.4（`RunControl` 含取消令牌）、§8.1（取消：所有路径都要可停止）、任务书 §2.6/§5.5 | 评审裁决：接受为冻结契约限制（不得私改 SPI），但必须在 `report.md` §5 增补偏差声明；若产品要求这三处可取消，由主控开 ICR 扩展 SPI 签名。 |
| major | [command.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command.mbt#L209-L217)、[stub.c](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/stub.c#L339)、[stub.c](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/stub.c#L490) | 子进程继承完整父环境且未清理：`CreateProcessW(..., NULL /*env*/, ...)`、POSIX `execvp` 均沿用 `environ`。若环境设置了 `GIT_DIR`、`GIT_WORK_TREE`、`GIT_COMMON_DIR`、`GIT_OBJECT_DIRECTORY`、`GIT_CONFIG_*`、`GIT_TERMINAL_PROMPT`，`git -C <repo>` 可能操作另一个仓库或改变配置发现，破坏"快照身份与 git 记录一致"的承诺（`GIT_TERMINAL_PROMPT` 另可能触发凭据提示）。 | §5.4（"所有路径显式传入；无隐式网络、无全局配置、无环境后门"）、§13-1（信任通道） | 为子进程构造最小环境，或在 stub 中显式清除上述 `GIT_*` 变量；补一条 native 探针测试证明有效 repo 由 `-C` 唯一决定。 |
| minor | [diff.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/diff.mbt#L85-L110) | "缺少路径"判定使用 `tokens.length()`，未排除 `split("\0")` 产生的尾部空 token：`R100\0old\0` 会把空串当新路径 push 到 `added`，`M\0` 会把空串推入 `modified`，而不是返回文档承诺的 `malformed git diff output` 错误。真实 git 不会产生该输出，但验收 §5.5 要求"输出不可解析 → SpiError"。 | §5.4（SPI 错误语义）、任务书 §2.5/§5.5 | 解析前去掉尾部空 token，或要求状态后的路径 token 非空，否则返回 `Provider` 错误。 |
| minor | [command.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command.mbt#L265-L289) | `decode_frame` 只读取 `stdout_truncated`（offset 12），忽略 `stub.c` 在 offset 20 写入的 `stderr_truncated`；stderr 超过 8 MiB 时被静默截断，错误诊断可能不完整且无标志。 | §5.1（所有读取有字节上限）、§5.4 | 解码该字段，超限时映射为显式错误或至少暴露标志。 |
| minor | [git_access.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/git_access.mbt#L356-L368) | `git_error` 把 git stderr 原文（仅做 userinfo 脱敏）拼进 `SpiError`，未过滤 ANSI 转义/控制字符/内嵌换行；仓库可控的错误文本可污染 CLI/日志输出（日志注入）。`redact_userinfo` 也不处理无 scheme 的凭据形态。 | §13-1（诊断文本属信任域通道）、任务书 §2.7 | 对诊断文本做控制字符过滤；更强保证应放在 CLI/reporting 统一脱敏层。 |
| minor | [pkg.generated.mbti](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/pkg.generated.mbti#L34-L53) | 导出 `GitCommand` / `GitCommandOutput` / `GitRunner` 的 pub 构造与访问器，超出任务书 §2.4"包内命令执行器"的措辞，扩大了包的公共表面（虽非 SPI/Port，同包黑盒测试确实需要 pub）。 | §13-8（新增并非产品所需的公共面） | 在 `report.md` §4 明确这是测试接缝、"非公共 SPI、无兼容承诺"；若工具链支持，改用仅测试可见属性。 |
| minor | [prepare_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/prepare_test.mbt#L210-L233) | 取消用例只覆盖"prepare 前"与"rev-parse 期间"；实现中 `ls-tree` 之后、build 之后的取消分支无直接用例，也未断言取消后 `prepared_count` 仍为 0（不发布半成品）。验收 §5.5 要求"各阶段可观察"。 | 任务书 §5.5、§8.1 | 补 `ls-tree` 阶段取消用例与"取消不发布快照"断言。 |
| minor | [git_access.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/git_access.mbt#L114-L125) | `prepare` 硬编码 `"HEAD"`，且不校验 `source.branch()/tag()/commit()` 为空。当前 `Source::make_local` 不携带 revision（report §5.8 已声明），但若上游未来允许本地 Source 携带 revision，本实现会静默返回 HEAD 快照而非报错。 | §5.1（Source 的 revision 语义）、§5.4 | 当 `branch/tag/commit` 任一非 `None` 时返回 `InvalidSource`，避免未来的静默错快照。 |
| minor | [manifest.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/manifest.mbt#L282-L302) | `glob_at` 的 `*` / `**` 回溯无记忆化，最坏情况呈指数级；pattern 来自用户配置、path 来自仓库内容，极端组合可让 `prepare` 长时间占用 CPU。 | §13-11（恶意仓库夹具/资源边界）、§8.1（有界任务） | 加回溯步数上限并返回显式错误，或改用 DP/记忆化匹配。 |
| minor | [report.md](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/docs/tasks/M1-platform-git-001/report.md#L112-L116) | 声称"L0 用例全部使用脚本化假执行器"，但 `command_test.mbt:155-171` 调用 `GitRunner::system()` 运行不存在的程序，实际走 native 捕获路径（仍离线、不读开发机 git 状态）。表述与实测不符。 | §13-12（实测证据准确） | 改为"除 1 个 native 缺失程序探针外全部脚本化"，并把该探针标为 native 路径的 L0 冒烟。 |
| minor | [checklist.md](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/docs/tasks/M1-platform-git-001/checklist.md#L13-L14) | §5.6 条目用"见 report.md §5.8"解释 whitelist base，但 report §5.8 是"快照能力边界"，真实依据在 report §3 第 6 行。 | §13-12（追踪记录一致） | 修正交叉引用。 |
| minor | [task.md](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/docs/tasks/M1-platform-git-001/task.md#L26-L29) | task.md frontmatter 仍写 `api:spi@v1`，与 task.yaml 的 `requires: api:spi@v2` 不一致；该不一致在 main 上已存在，非本任务引入（task.md 仅允许追加 §7）。 | §13-12（契约版本一致性） | 由主控同步 task.md frontmatter，避免后续任务/评审被误导。 |

blocker：0（未发现白名单越界、门禁不可复现或 §13 红线违反）。

### 红线探针（第 1 轮，七项）

| 探针 | 结论 | 依据 |
|---|---|---|
| `abort` / panic 位置 | PASS：生产代码 0 处 `abort`/`panic`/`try!`；全部 `abort` 位于 `*_test.mbt`（fixture 与断言），预期失败均以 `Result` + `match` 表达。 | grep `src/platform/git`；`git_access.mbt` 错误路径全部 `return Err(...)`。 |
| 模块级可变状态 / 全局单例 | PASS：无顶层 `let mut`、无全局实例。`GitCliAccess.prepared/counter` 为实例内 `Array` 单元（MoonBit `self` 按值传递的已知手法），与冻结的 `FakeGitAccess` 完全同构，生命周期属于单个 Session。 | `git_access.mbt:28-44`；`api/spi/fake_git.mbt:9-12`。 |
| 凭据进入 URL / 日志 / 缓存 | PASS（附 minor）：本包没有任何凭据输入通道（远程 `Source` 直接 `InvalidSource`、`Source::make_git` 拒绝 userinfo），argv 只含 `git` 与本地路径/提交号；错误文本经 `redact_userinfo`。 | `prepare_test.mbt:165-207`、`command_test.mbt:102-133`。 |
| 公共 `.mbti` 泄漏第 5 类 Port / 具体 provider / 实验 runtime | PASS（附 minor）：仅导出 `GitCliAccess`、`GitCommand`/`GitCommandOutput`/`GitRunner`（测试接缝）与常量；未泄漏 experimental runtime，也没有其它 3 类 SPI 的空实现占位。 | `pkg.generated.mbti:10-53`；`report.md` §5.1。 |
| 关键事件是否可能丢失 | PASS / N/A：本包不实现 `ProgressSink`、不产生也不转发事件；`GitAccess` SPI 无 sink 参数。 | `moon.pkg`；`api/spi/git.mbt:408-453`。 |
| 警告是否被忽略或压制 | PASS：非测试源码无 `@alert`/`warnings`/`unsafe` 压制；`moon check -d` 实测 exit 0。 | gate 输出 `[PASS] check --deny-warn`。 |
| Recording/Replay 的 miss / 重复消费 / 脚本耗尽 | PASS：本包无录制回放。脚本化 runner 对"未脚本化命令""命令不匹配""脚本耗尽"均返回 `Err`；`ManifestStream` 耗尽按 SPI 约定返回空批。 | `support_test.mbt:78-110`、`command_test.mbt:88-99`。 |

### 测试期望变更审计（第 1 轮，第 8 步）

- `git diff main..HEAD -- '*_test.mbt'` 无任何删除行；6 个测试文件全部为新增（`numstat` 均为 `N 0`）。
- 未修改其它包的既有测试或夹具；diff 中 7 行删除仅来自 `report.md`/`checklist.md` 从 blocked 状态改写。
- 结论：未发现"改测试掩盖缺陷"，无相关 blocker。

### 总结（第 1 轮）

实现整体符合 platform 适配器纪律——离线、无 shell、无重试、无网络、凭据脱敏、manifest 为权威，门禁与白名单可复现（55 例全过、`moon check -d` 0 警告、`.mbti` 只增不删）；3 项 major 需在下游集成前修正或补偏差声明，均不构成 blocker。

---

## 第 2 轮复审（2026-12-10，HEAD `40cd609`）

### 0 复核基线（实测）

- HEAD `40cd609ef6808a1080476bf8084ca0681c0dc3bc`（`fix(platform/git): close G3 round-1 majors`）；base `main` = `1f22ea73e85a51940261ccfa952b2869e77aad88`；修复提交相对 `f6f4d36` 为 14 个文件、`916 insertions / 49 deletions`。
- 白名单：`git diff --name-only main..HEAD` → 18 个文件（15 个 `src/platform/git/**` + 3 个本任务 docs），与 `paths_write` 求差集为空；gate 实测 `[PASS] whitelist audit (18 changed files, all within paths_write)`。
- `moon check -d` → exit 0。
- `moon test src/platform/git -v` → `Total tests: 64, passed: 64, failed: 0`（第 1 轮 55 → 本轮 64，新增 9 例且无删除）。
- `moon run scripts/gate.mbtx --task M1-platform-git-001 --base main` → 逐步 `[PASS] fmt --check` / `[PASS] check --deny-warn` / `[PASS] test`（全模块 `total=754 passed=754 failed=0`）/ `[PASS] dependency audit` / `[PASS] whitelist audit`，末行 `[GATE] PASS`。唯一 `[WARN] working tree is not clean` 由评审者自身未跟踪的 `review.md` 引起，非执行者缺陷。
- `moon info src/platform/git` 后 `git diff --stat -- src/platform/git/pkg.generated.mbti` 为空（`.mbti` 与源码同步、未手改）；`git diff --numstat 5f08d97..HEAD -- pkg.generated.mbti` = `13 0`（相对 M1 删除行 0）。
- 依赖：`moon.pkg` 仍只 import `api/spi`、`core/model`、`encoding/utf8`，新增 `moonbitlang/core/env` 且仅 `for "test"`；未 import `app` / `cli` / 根 `api` / `eval`，无重试逻辑。

### 1 三个 major 的闭环验证

| # | 第 1 轮 major | 本轮实测证据 | 结论 |
|---|---|---|---|
| 1 | `manifest_hash` 漏 `FileKind` | [manifest.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/manifest.mbt#L385-L402) 的 `manifest_fingerprint` 按 path → `kind_label(kind)` → size → content_hash 折叠，字段间 NUL 分隔、记录间 `\n`，输出带 `mh2-` 版本前缀；doc 明示"非加密哈希、碰撞不在威胁模型"；[prepare_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/prepare_test.mbt#L293-L323) 断言"仅 kind 变化即改变指纹 + 相同输入稳定 + `mh2-` 前缀"。`build_snapshot` 已改用该函数（manifest.mbt:192）。 | 闭合 |
| 2 | `read`/`compare`/`churn` 无取消观测 | 冻结契约实测：[git.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/api/spi/git.mbt#L420-L453) 仅 `prepare` 带 `T : CancellationToken`，其余三方法无 token；本包未改 `api/spi`。[report.md](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/docs/tasks/M1-platform-git-001/report.md#L139-L144) §5 第 9 条已显式声明偏差、影响与 ICR 需求并标 `unverified`，checklist B 段与 task.md §7 同步记录。 | 闭合（按第 1 轮裁决：声明偏差、不私改 SPI） |
| 3 | 子进程完整继承环境 | MoonBit 侧 [command.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command.mbt#L255-L257) 定义丢弃前缀 `["GIT_"]` + 强制 `GIT_TERMINAL_PROMPT=0`，[run_without_shell](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command.mbt#L289-L308) 将两份 NUL 列表传入 native；Windows 端 [stub.c:337-455](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/stub.c#L337-L455) 从父环境大小写不敏感过滤并重建块，[CreateProcessW](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/stub.c#L511-L513) 传入该块并补 `CREATE_UNICODE_ENVIRONMENT`；POSIX 端 [stub.c:687-738](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/stub.c#L687-L738) 构造过滤后的 `envp`，[execve](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/stub.c#L838-L839) 使用它。真实子进程用例 [environment_test.mbt:37-92](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/environment_test.mbt#L37-L92) 设置 `GIT_DIR`/`GIT_WORK_TREE`/`GIT_CONFIG_GLOBAL`/`GIT_TERMINAL_PROMPT=1` 后断言子进程看不到毒值且 prompt 为 0。 | 闭合 |

回归检查：第 1 轮已修的 minor 均已落地并有对应用例——diff 空路径/空 rename 目标（[diff.mbt:90-109](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/diff.mbt#L90-L109) + [compare_churn_test.mbt:234-255](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/compare_churn_test.mbt#L234-L255)）、`stderr_truncated` 显式报错（[command.mbt:351-357](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command.mbt#L351-L357)）、诊断控制字符展平（[security.mbt:83-100](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/security.mbt#L83-L100)）、`ls-tree` 阶段取消与"不发布半成品"断言（[prepare_test.mbt:238-253](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/prepare_test.mbt#L238-L253)）、glob 记忆化与模式长度上限（[manifest.mbt:270-274](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/manifest.mbt#L270-L274)、[manifest.mbt:346-372](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/manifest.mbt#L346-L372)）。64/64 与全模块 754/754 通过，未见行为回归。

### 发现（第 2 轮）

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | [command.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command.mbt#L255-L257)、[stub.c](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/stub.c#L337-L455) | 环境净化只覆盖 `GIT_*` 前缀；git 仍会读取用户/系统 `gitconfig`。`git diff` 的 rename 判定受 `diff.renames` 影响、`git log` 受 `log.showSignature` 等影响，`compare`/`churn` 的候选集可随机器配置变化。因 `diff.mbt` 已声明候选非权威、manifest/fingerprint 才是依据，§13-4 未被违反；但 §5.4「无全局配置」只满足一半。非本轮引入。 | §5.4、§13-1 | 在 `overrides` 中追加 `GIT_CONFIG_NOSYSTEM=1` 与 `GIT_CONFIG_GLOBAL=<os null device>`（或对 plumbing 显式 `-c`），并在 report §5 声明残余；否则应把「仍读取用户/系统 gitconfig」写入偏差表。 |
| minor | [report.md](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/docs/tasks/M1-platform-git-001/report.md#L79) | 第 6 行写「17 个文件」，实测 `git diff --name-only main..HEAD` 与 gate 均为 18 个（本轮新增 `environment_test.mbt`）。 | §13-12（实测证据准确） | 改为 18。 |
| minor | [checklist.md](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/docs/tasks/M1-platform-git-001/checklist.md#L29)、[report.md](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/docs/tasks/M1-platform-git-001/report.md#L124-L127) | 「L0 全用脚本化假执行器」与两处 native 探针矛盾：[environment_test.mbt:37-92](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/environment_test.mbt#L37-L92)、[command_test.mbt:155-171](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command_test.mbt#L155-L171)。report §5.2 已局部说明，但 checklist 与「其余 L0 用例全部使用脚本化」总句未同步。 | §13-12 | 统一改为「除 2 个 native 探针（缺失程序 / 环境净化）外全部脚本化」。 |
| minor | [command.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command.mbt#L231-L243) | 新增 `pub fn is_git_env_name` 在生产代码中无调用者，仅测试使用；且它与 `stub.c` 的前缀过滤是同一规则的两份实现。单测只验证 MoonBit 镜像，C 侧仅靠 4 个变量的 Windows 子进程探针覆盖，规则演进时二者可能漂移。 | §13-8（非产品所需公共面）、§13-12 | 删除该 pub 函数、由单一策略常量驱动，或让测试只断言真实子进程行为而非镜像实现。 |
| minor | [manifest.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/manifest.mbt#L382-L384)、[manifest.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/manifest.mbt#L419-L427) | doc 称「31-based rolling hash modulo 1_000_000_007」，但 `acc * 31` 在 `Int32` 上先回绕再取模（路径长度 > 约 11 字符即溢出），实际身份是 32 位回绕值。确定性成立，但文档描述与实现不符。 | §5.1、§13-12 | 改用 `Int64` 累加后取模，或修正 doc 为「32 位回绕哈希」。 |
| minor | [security.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/security.mbt#L83-L100) | `sanitize_diagnostic` 在 512 个 code unit 处硬截断，可能切断 UTF-16 代理对（产出半个字符）；且 `trim()` 在截断之后执行。 | §13-1（诊断通道） | 按字符边界截断，先 trim 再计上限。 |
| minor | [git_access.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/git_access.mbt#L174)、[git_access.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/git_access.mbt#L196) | core/model 的错误文本（如 `DuplicatePath(path)` 会回显仓库路径）经 `@spi.Provider(e.message())` 直接进入诊断，未过 `sanitize_diagnostic`。`ls-tree` 不产生重复路径，当前实际不可达，属纵深防御缺口。 | §13-1 | 统一经 `sanitize_diagnostic` 后再包装为 `Provider`。 |
| minor | [environment_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/environment_test.mbt#L37-L92) | 测试修改进程级环境；恢复在断言前执行，但夹具构造失败会经 `abort`（:73）先中断、不恢复，污染同一测试进程后续用例；`text.contains("0")` 断言过弱（可能匹配任意数字），应断言 `[0]`。 | §8.4（分层测试）、§13-12 | 先构造夹具、再设毒值并用 `defer` 式恢复；收紧断言。 |
| minor | [stub.c](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/stub.c#L839) | POSIX 分支 `_exit(127);  }` 两个语句同一行、右括号错位，属格式化噪声（不影响编译，POSIX 分支本身仍 unverified）。 | §13-12（追踪记录/代码卫生） | 拆行并对齐括号。 |
| minor | [prepare_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/prepare_test.mbt#L238-L253)、[git_access.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/git_access.mbt#L167-L169) | 取消已覆盖 before / rev-parse / ls-tree 三处；`parse_ls_tree` 之后、发布前的取消检查分支（:167）无直接用例（受脚本 runner 只在调用时注入限制，优先级低）。 | §8.1 | 可选：补一个"调用返回后再取消"的用例。 |
| minor | [git_access.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/git_access.mbt#L118) | 仍硬编码 `revision = "HEAD"`，不拒绝 `Source::branch()/tag()/commit()` 非 `None`；当前 `Source::make_local` 不携带 revision（report §5.8 已声明），但契约未来放宽时会静默返回 HEAD。 | §5.1、§5.4 | 任一 revision 字段非 `None` 时返回 `InvalidSource`。 |
| minor | [pkg.generated.mbti](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/pkg.generated.mbti#L44-L63) | `GitCommand` / `GitCommandOutput` / `GitRunner` 及 `GitCliAccess::snapshot_of/resolved_commit/prepared_count` 仍以 pub 形式暴露（测试接缝）。report §4 已列出、§6.4 声明延后，但 §5 未统一标注"非公共 SPI、无兼容承诺"。 | §13-8 | 在 report §5 补一句统一声明。 |

blocker：0；major：0（第 1 轮 3 个 major 已闭环，见 §1）。以上 12 条均为 minor，不阻塞合并；其中前两条文档一致性问题建议合并前顺手修正。

### 红线探针（第 2 轮，逐项）

| 探针 | 结论 | 依据 |
|---|---|---|
| `abort` / panic 位置 | PASS：非测试源码 0 处 `abort`/`panic`/`try!`；新增 native 用例的 `abort` 仅用于 fixture 构造（environment_test.mbt:73、prepare_test.mbt:296/310/324），业务失败全部 `Result` + `match`。 | `grep` 非 `*_test.mbt` 源码；`git_access.mbt` 全部 `return Err(...)`。 |
| 模块级可变状态 / 全局单例 | PASS：仍无顶层 `let mut`；新增 `git_environment_policy()` 每次返回新数组，无共享单例。`GitCliAccess` 的 `prepared/counter` 为实例内 `Array` 单元（与冻结 fake 同构）。测试对进程环境的临时修改不算生产状态（见 minor）。 | [command.mbt:255-257](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command.mbt#L255-L257)；`grep '^let mut'` 为空。 |
| 凭据进入 URL / 日志 / 缓存 | PASS：本包无凭据输入；`GIT_TERMINAL_PROMPT=0` 强制关闭提示；argv 只含 `git`/`-C`/本地路径/提交号；诊断先 `redact_userinfo` 再 `sanitize_diagnostic`。未见凭据写入 URL/argv/缓存键。 | [command.mbt:213-218](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/command.mbt#L213-L218)、[git_access.mbt:360-372](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/git_access.mbt#L360-L372)。 |
| 公共 `.mbti` 泄漏第 5 类 Port / 具体 provider / 实验 runtime | PASS（附 minor）：仅多出 `git_environment_policy`/`is_git_env_name`/`manifest_fingerprint`/`MAX_GLOB_PATTERN`/`MAX_DIAGNOSTIC` 等测试接缝，无 runtime、无其它 SPI 占位实现。 | [pkg.generated.mbti](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-git-001/src/platform/git/pkg.generated.mbti#L9-L68)。 |
| 关键事件是否可能丢失 | PASS / N/A：本包不产生事件、不实现 `ProgressSink`，SPI 无 sink 参数，不存在丢弃 sink 失败路径。 | `moon.pkg`；`api/spi/git.mbt:420-454`。 |
| 警告是否被忽略或压制 | PASS：非测试源码无 `@alert`/`unsafe`/warnings 压制；`moon check -d` 与 gate 的 `check --deny-warn` 实测 exit 0（唯一口径）。 | 本轮实测 `CHECK_EXIT=0`、gate `[PASS] check --deny-warn`。 |
| Recording/Replay 的 miss / 重复消费 / 脚本耗尽 | PASS：无录制回放。脚本化 runner 对未脚本化/不匹配/耗尽均 `Err`；`ManifestStream` 耗尽按 SPI 返回空批；`next_batch(0)` 不推进游标有专门用例。 | `support_test.mbt:78-110`、`prepare_test.mbt` manifest 用例。 |

### 测试期望变更审计（第 2 轮，第 8 步）

- `git diff --numstat main..HEAD -- '*_test.mbt'`：7 个测试文件全部为 `N 0`（`command_test 172/0`、`compare_churn_test 253/0`、`environment_test 92/0`、`prepare_test 413/0`、`read_test 145/0`、`spi_trait_test 85/0`、`support_test 232/0`），无任何删除行。
- 本轮修复提交 `40cd609` 对测试文件同样是 `+22/0`、`+99/0`、`+92/0`，即只追加、未改写既有断言；新增断言均为收紧（空路径/空 rename 必须报错、kind-only 必变指纹、毒环境不可见）。
- 未修改其它包测试或夹具，未发现"改测试掩盖缺陷"。
- 结论：PASS，无相关 blocker；本任务不存在需要评审者裁决的期望变更。

### 总结（第 2 轮）

第 1 轮 3 个 major 已全部闭环且证据可复现（指纹含 `FileKind` 并有 `mh2-` 版本化与 kind-only 用例；取消缺口按裁决在 report §5.9/checklist/task 显式声明为冻结契约限制、未私改 SPI；子进程环境在 Windows 与 POSIX 两端按 `GIT_*` 前缀过滤并强制 `GIT_TERMINAL_PROMPT=0`，有真实子进程毒值用例），未引入回归（64/64、全模块 754/754、`moon check -d` 0 警告、`.mbti` 只增不删、白名单 18/18），结论 PASS；剩余 12 条 minor 中仅「report 文件数 17→18」与「checklist 脚本化措辞」建议合并前顺手修正，其余可随下游任务处理（§5.4 全局 gitconfig 残余建议补入偏差表）。
