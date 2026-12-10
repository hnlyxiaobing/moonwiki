# M1-platform-local-001 交付报告

- 任务：实现本地 FS 原子写、路径安全、进程/锁/journal 与 HTTP-TLS 配置
- 分支：`task/M1-platform-local-001`
- 工作树：`.worktrees/M1-platform-local-001`
- 里程碑提交：`dd37770`（M1）、`d6f0ee0`（M2）、G3 第 1 轮修复见 `git log`

## 1 上游契约核对

- `requires: none`：本任务不消费任何已冻结契约。`src/api/spi/**` 仅作对照阅读，未 import。
- 实现包 `src/platform/local` 的 import 只有标准库：`moonbitlang/core/async/fs`、`async/process`、`encoding/utf8`、`env`（测试额外 import `moonbitlang/core/async` 作为 `async test` 运行时）。
- `moon run scripts/audit_deps.mbtx --root .` 实测 `packages=7 violations=0`，本包不 import `app` / 根 `api` / `cli` / `eval`。
- 未新增公共 Port / SPI；FS、Process、HTTP 配置均为包内实现细节。

## 2 实现内容（公开 API 清单）

所有公开项均有文档注释；错误一律 `Result`，无 `panic`/`try!`（测试夹具中的不可达分支使用 `fail`）。

### 2.1 路径安全 `path.mbt`

- `enum PathError { Empty, NulByte, UncPath, AbsolutePath, DriveLetter, DotDotSegment, ReservedName(String), TrailingDotOrSpace(String), IllegalChar(String) }` + `PathError::message`
- `normalize(input) -> Result[String, PathError]`：`\` 与 `/` 统一为 `/`，丢弃空段与 `.` 段，输出无尾分隔符的规范形式；拒绝 `..`、绝对路径、盘符、UNC、NUL、Windows 保留名（CON/PRN/AUX/NUL/COM1-9/LPT1-9，含带扩展名）、尾随点/空格、控制字符与 `: < > " | ? *`。
- `is_safe_relative(input) -> Bool`
- `is_reserved_name(segment) -> Bool`（大小写无关、按首个 `.` 前的 stem 判定）

### 2.2 文件系统 `fs.mbt`

- `enum FsError { Io(String), NotSafePath(String), AlreadyExists(String), TooLarge(String, Int32, Int64) }` + `message`
- `resolve_under(root, relative) -> Result[String, PathError]`
- `atomic_write_text(path, content, overwrite?=false) -> Result[Unit, FsError]`：同目录 `<path>.moonwiki-tmp` + `sync=Full` 写 + 原子 rename；`overwrite=false` 先查存在并复用 rename 的失败语义；任何失败清理临时文件。固定临时名要求调用方持有 `WorkspaceLock`（公开文档已写明并发前置条件）。
- `read_text_bounded(path, max_bytes) -> Result[String, FsError]`：先查大小，超限返回 `TooLarge`，不整体加载。
- `read_text_head(path, limit) -> Result[(String, Bool), FsError]`：只读前 `limit` 字节并返回截断标记（供进程捕获复用）。

### 2.3 文件锁 `lock.mbt`

- `enum LockError { Busy(String), Io(String) }` + `message`
- `WorkspaceLock::{acquire(path) -> Result[WorkspaceLock, LockError], release(), is_held(), path()}`
- 无模块级可变状态：互斥只依赖 OS advisory 文件锁（独占打开 + `try_lock(Exclusive)`）；同进程两个独立 handle 与跨进程共用同一 OS 原语。获取不阻塞、不重试；释放幂等；公开文档写明必须 `defer release` 的生命周期契约。

### 2.4 journal `journal.mbt`

- `struct JournalRecord { seq : Int64, kind : String, payload : String }`
- `enum JournalError { Io(String), Corrupt(String, Int32), InvalidRecord(String), TooLarge(Int32, Int64) }` + `message`
- `Journal::{open(path, max_bytes?=16 MiB) -> Result[Journal, JournalError], append(kind, payload) -> Result[JournalRecord, JournalError], entries(), length(), next_seq()}`
- 行格式 `<seq>\t<escaped kind>\t<escaped payload>`；每次 append 全量重写 `<path>.tmp` 后原子 rename；open 删除崩溃残留的 `<path>.tmp`；读取严格校验行数、转义、序号严格递增，损坏返回带行号的错误，不静默丢记录。
- 自写必可读：append 拒绝 NUL 与除 tab/newline/CR 之外的 C0 控制字符（`InvalidRecord`），因此 `open` 的严格 raw-control 拒绝不会被自己的写入触发。
- 预算闭环：`open` 先按 `file_size` 拒绝超大文件，并把 `max_bytes` 保存在 `Journal` 中；`append` 在写盘前按序列化后字节数检查，超限返回 `TooLarge` 且不写任何内容。

### 2.5 进程 `process.mbt`

- `enum ProcessError { Spawn(String), Io(String), InvalidLimit(Int) }` + `message`
- `struct CommandOutput { exit_code, stdout, stderr, stdout_truncated, stderr_truncated }` + `succeeded()`
- `run_command(program, args, cwd?, output_limit_bytes~=1 MiB) -> Result[CommandOutput, ProcessError]`
- 每次执行使用独立临时目录，`ToFile` 重定向后只回读每路前 N 字节（内存与返回值有界）；超限置截断标记；退出码原样返回；不重试、不隐式调用 shell。公开文档明确：输出先落盘，字节上限不保护磁盘，且无超时/kill（L2，`unverified`）。

### 2.6 用户目录 `userdirs.mbt`

- `enum HomeError { MissingHome, InvalidHome(String) }` + `message`
- `UserDirs::{resolve(home_override?), resolve_with(home_override?, lookup), home(), config_dir(), cache_dir()}`
- `resolve` 通过 `@env.get_env_vars()` 一次边界读取；home 顺序 override → `HOME` → `USERPROFILE`；config/cache 顺序平台环境（Windows `APPDATA`/`LOCALAPPDATA`，其他 `XDG_CONFIG_HOME`/`XDG_CACHE_HOME`）→ home 下平台默认；home 与 config/cache 环境值都拒绝 NUL/C0 控制字符；分隔符统一为 `/`、去尾分隔符；缺失/非法返回 `Result`。

### 2.7 HTTP/TLS 配置 `network_config.mbt`

- `enum HttpConfigError { InvalidBaseUrl(String), CredentialsInUrl, InvalidProxy(String), InvalidCaBundle(String), InvalidTimeout(Int), InvalidApiKeyEnv(String) }` + `message`
- `NetworkConfig::{new, with_proxy, with_ca_bundle, with_timeout_ms, with_api_key_env, with_proxy_password, base_url, proxy, ca_bundle, timeout_ms, api_key_env, proxy_password, has_proxy_password, describe}`
- 只校验并持有配置：base/proxy 必须是绝对 http(s) URL、禁止 URL 内嵌凭据、base 禁止 fragment 与 query（query 常携带凭据，拒绝后 `describe` 输出 `base_url` 才可安全入日志）；timeout `1..=600000`；API key 只存环境变量名；代理密码只经内存 setter 进入，`describe` 与错误消息均不含密码；该类型不派生 `Debug`。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-platform-local-001 --base main` | `[GATE] PASS`，退出 0；whitelist audit 通过 |
| 2 | `moon test src/platform/local -v` | 83 通过 / 0 失败（G3 前 74；M1 时点 43） |
| 3 | `moon check -d` | 退出 0 |
| 4 | `moon info src/platform/local` | 生成 `pkg.generated.mbti`；相对上一提交仅新增 `TooLarge` 一行，删除行 0 |
| 5 | `moon run scripts/audit_deps.mbtx --root .` | 退出 0，`packages=7 violations=0` |
| 6 | `git diff --name-only` 与 paths_write | 差集为空（gate whitelist audit 通过） |

## 4 G3 第 1 轮发现处置

| 级别 | 发现 | 处置 |
|---|---|---|
| blocker | `append` 可写出 `open` 拒绝的 C0 控制字符，导致自写不可读；`Journal` 不保存/不执行 `max_bytes` | `append` 在写入前拒绝除 tab/newline/CR 外的 C0（`InvalidRecord`）；`open` 保存预算，`append` 写盘前按序列化字节数检查，超限返回 `TooLarge` 且不写。新增 `\u{1}`/`\u{0B}` 拒绝 + 旧记录仍可读、append 超预算两条 L0。`parse_seq` 溢出边界同时修正。 |
| major | `open` 全量 `read_text` 后才查预算 | 先 `file_size` 判断并 `TooLarge` 拒绝，再读取；读取后二次校验防御并发增长。 |
| major | 模块级可变 `lock_registry` 全局单例 | 删除注册表与 `lock_key`，互斥完全由 OS 文件锁（两个独立 handle）承担；新增"OS handle 互斥"L0 并断言 `path()`/`Busy.message`。 |
| major | 进程输出 `ToFile` 无磁盘上限、无超时/kill | 公开文档明确"落盘不受字节上限保护、无 timeout/kill"，报告标注 `unverified`，列为 L2 跟踪项（见 §5）。未声称已解决。 |
| major | OS 锁跨进程互斥未实测 | 同进程双 handle 实测通过（无注册表后只能由 OS 锁拒绝）；真正第二进程夹具未实现，明确标注 `unverified`（见 §5）。 |
| minor | `describe` 输出含 query 的 base_url 可能泄漏凭据 | base URL 拒绝 query string；新增含 `?api_key=...` 的用例，断言错误消息不回显秘密。 |
| minor | `parse_seq` 溢出诊断 | 改为 `value > max/10 || (value == max/10 && digit > 7)`。 |
| minor | `fs.mbt` 死分支 `limit > 2147483647` | 删除，直接 `read_exactly(limit)`。 |
| minor | `WorkspaceLock::path` / `LockError::message` 无 L0 | 新增 path 与 Busy 消息断言用例。 |
| minor | `process_test` 缺 stderr 截断/非法 cwd | 新增两条 L0。 |
| minor | 固定临时名的并发前置条件未写明 | `atomic_write_text`、`Journal::append` 公开文档写明必须持有 `WorkspaceLock`；报告 §5 声明。 |
| minor | userdirs 环境目录值未拒绝 NUL | config/cache 环境值经 `checked_dir` 拒绝 NUL/C0；新增 L0。 |
| minor | report 缺不变量→用例映射 | 见 §6。 |

## 5 偏差与未验证声明

1. 网络能力范围：只实现配置构造与校验，未做真实握手/TLS 校验/代理连接（任务书 §2 明确 out of scope，`unverified`，留 L2）。
2. 进程资源保护：输出经临时文件落盘后回读前 N 字节，`output_limit_bytes` 只约束内存与返回值，不约束磁盘；本层无 timeout/kill。磁盘满与 kill 语义 `unverified`，L2 跟踪。
3. 跨进程锁互斥：依赖平台 advisory 文件锁；L0 只实测同进程两个独立 handle，真正第二进程的互斥路径 `unverified`（无子进程夹具，L2 补）。
4. 固定临时名（`<target>.moonwiki-tmp`、`<journal>.tmp`）要求调用方持有 `WorkspaceLock`；该前置条件写入公开文档，但签名不强制。崩溃残留由下一次写覆盖 / journal open 清理。
5. `normalize` 比任务书最低要求更严：额外拒绝 `: < > " | ? *`（Windows 不可移植字符），已在文档注释声明。
6. base URL 拒绝 query string：为避免日志泄漏凭据的选择，比任务书更严；查询参数如需支持应走独立字段（L2）。
7. `resolve_under` 只做字符串层规范化，不解析符号链接/reparse point；输出根目录由调用方可信配置决定，快照外链接防护属 inventory/输出层（架构 §5.1）。
8. M1/M2 两个里程碑按序提交；`.mbti` 随源码提交，G3 修复后仅新增 `TooLarge` 一行，删除行 0。

## 6 不变量 → L0 用例映射

| 不变量（任务书 §5.5） | L0 用例（文件::用例名） |
|---|---|
| 原子写成功 | `fs_test.mbt::atomic write creates a new file with exact content` |
| 失败清理临时文件 | `fs_test.mbt::atomic write cleans the temporary file when rename fails` |
| 覆盖语义明确 | `fs_test.mbt::atomic write refuses to overwrite by default` / `atomic write replaces when overwrite is explicit` |
| 路径穿越/绝对/盘符/UNC/NUL/保留名拒绝 | `path_test.mbt::normalize rejects parent traversal` / `... rejects absolute path` / `... rejects drive letter prefixes` / `... rejects UNC path with forward slashes` / `... with backslashes` / `... rejects NUL byte` / `... rejects Windows reserved device names` |
| 进程输出超限截断并标记、退出码正确 | `process_test.mbt::process truncates output above the byte budget and flags it` / `process truncates stderr independently and flags it` / `process passes a non-zero exit code through unchanged` |
| 锁互斥且释放幂等 | `lock_test.mbt::workspace lock rejects a second live acquisition` / `workspace lock mutual exclusion comes from the OS handle` / `workspace lock release is idempotent` |
| journal 崩溃残留可恢复、损坏内容被拒绝 | `journal_test.mbt::journal recovers from a stale temporary file` / `journal rejects a corrupt line instead of dropping it` / `journal rejects unescaped C0 payloads...` / `journal append enforces the open-time byte budget` |
| home 注入优先、边界读取失败返回错误而非 panic | `userdirs_test.mbt::injected home takes precedence over the environment` / `missing home variables report an error instead of panicking` / `config environment values with NUL are rejected` |
| CA/proxy 只进入内存配置、不进入日志或 argv | `network_config_test.mbt::describe redacts the proxy password and never echoes secrets` / `base URL with embedded credentials is rejected without echoing them` / `base URL with a query is rejected to keep describe log-safe` |
| 测试不发起真实网络调用 | 本包测试仅使用临时目录与 shell 内建命令；无 HTTP/TLS 客户端代码 |

## 7 关键决策

1. 工具链只提供 `async/fs`、`async/process`，故本包公开函数为 `async`；测试使用 `async test`（需 import `moonbitlang/core/async`）。
2. journal 采用「全量重写 + 原子替换」满足任务书"追加记录 + 临时文件 + 原子替换"；读取严格失败而不是跳过损坏行；写入侧拒绝无法往返的内容，保证"自写必可读"。
3. 进程输出上限采用「临时文件 + 只回读前 N 字节」而不是全量 `Collect`：内存与返回值有界，但磁盘与 kill 属 L2（明确 `unverified`）。
4. 锁删除进程内注册表后只保留 OS 文件锁：消除模块级可变单例，同进程双 handle 与跨进程共用同一原语；跨进程路径标注未实测。
5. URL 凭据检测覆盖 authority userinfo 与 base query；错误消息不回显 URL，避免密码进入日志；代理密码只能内存注入。
6. 用户目录解析把 home 与 config/cache 环境值统一做 NUL/C0 校验后再规范化，边界读取一次。

## 8 结论

`platform:local@v1` 的路径安全、原子写、锁、journal、有界进程执行（内存侧）、用户目录与 HTTP/TLS 配置已实现；G3 第 1 轮 blocker 已修复并补齐往返/预算 L0，83 个 L0 用例通过，G1 门禁通过。跨进程锁、进程磁盘/kill 与真实网络/TLS 明确标注 `unverified`；未引入公共 SPI，未修改包外代码，未发起任何真实网络或模型调用。
