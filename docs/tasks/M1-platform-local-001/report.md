# M1-platform-local-001 交付报告

- 任务：实现本地 FS 原子写、路径安全、进程/锁/journal 与 HTTP-TLS 配置
- 分支：`task/M1-platform-local-001`
- 工作树：`.worktrees/M1-platform-local-001`
- 里程碑提交：`dd37770`（M1）、`d6f0ee0`（M2）

## 1 上游契约核对

- `requires: none`：本任务不消费任何已冻结契约。`src/api/spi/**` 仅作对照阅读，未 import。
- 实现包 `src/platform/local` 的 import 只有标准库：`moonbitlang/core/async/fs`、`async/process`、`encoding/utf8`、`env`（测试额外 import `moonbitlang/core/async` 作为 `async test` 运行时）。
- `moon run scripts/audit_deps.mbtx --root .` 实测 `packages=7 violations=0`，本包不 import `app` / 根 `api` / `cli` / `eval`。
- 未新增公共 Port / SPI；FS、Process、HTTP 配置均为包内实现细节。

## 2 实现内容（公开 API 清单）

所有公开项均有文档注释；错误一律 `Result`，无 `panic`/`try!`（仅测试夹具中不可达分支使用 `fail`）。

### 2.1 路径安全 `path.mbt`

- `enum PathError { Empty, NulByte, UncPath, AbsolutePath, DriveLetter, DotDotSegment, ReservedName(String), TrailingDotOrSpace(String), IllegalChar(String) }` + `PathError::message`
- `normalize(input) -> Result[String, PathError]`：`\` 与 `/` 统一为 `/`，丢弃空段与 `.` 段，输出无尾分隔符的规范形式；拒绝 `..`、绝对路径、盘符、UNC、NUL、Windows 保留名（CON/PRN/AUX/NUL/COM1-9/LPT1-9，含带扩展名）、尾随点/空格、控制字符与 `: < > " | ? *`。
- `is_safe_relative(input) -> Bool`
- `is_reserved_name(segment) -> Bool`（大小写无关、按首个 `.` 前的 stem 判定）

### 2.2 文件系统 `fs.mbt`

- `enum FsError { Io(String), NotSafePath(String), AlreadyExists(String), TooLarge(String, Int, Int64) }` + `message`
- `resolve_under(root, relative) -> Result[String, PathError]`
- `atomic_write_text(path, content, overwrite?=false) -> Result[Unit, FsError]`：同目录 `<path>.moonwiki-tmp` + `sync=Full` 写 + 原子 rename；`overwrite=false` 先查存在并复用 rename 的失败语义；任何失败清理临时文件。
- `read_text_bounded(path, max_bytes) -> Result[String, FsError]`：先查大小，超限返回 `TooLarge`，不整体加载。
- `read_text_head(path, limit) -> Result[(String, Bool), FsError]`：只读前 `limit` 字节并返回截断标记（供进程捕获复用）。

### 2.3 文件锁 `lock.mbt`

- `enum LockError { Busy(String), Io(String) }` + `message`
- `WorkspaceLock::{acquire(path) -> Result[WorkspaceLock, LockError], release(), is_held(), path()}`
- 双层互斥：进程内注册表（路径折叠 `\`→`/`、去重分隔符、小写）+ OS `try_lock(Exclusive)`；获取不阻塞、不重试；释放幂等。

### 2.4 journal `journal.mbt`

- `struct JournalRecord { seq : Int64, kind : String, payload : String }`
- `enum JournalError { Io(String), Corrupt(String, Int), InvalidRecord(String) }` + `message`
- `Journal::{open(path, max_bytes?=16 MiB) -> Result[Journal, JournalError], append(kind, payload) -> Result[JournalRecord, JournalError], entries(), length(), next_seq()}`
- 行格式 `<seq>\t<escaped kind>\t<escaped payload>`；每次 append 全量重写 `<path>.tmp` 后原子 rename；open 删除崩溃残留的 `<path>.tmp`；读取严格校验行数、转义、序号严格递增，损坏返回带行号的错误，不静默丢记录。

### 2.5 进程 `process.mbt`

- `enum ProcessError { Spawn(String), Io(String), InvalidLimit(Int) }` + `message`
- `struct CommandOutput { exit_code, stdout, stderr, stdout_truncated, stderr_truncated }` + `succeeded()`
- `run_command(program, args, cwd?, output_limit_bytes~=1 MiB) -> Result[CommandOutput, ProcessError]`
- 每次执行使用独立临时目录，`ToFile` 重定向后只回读每路前 N 字节（内存有界）；超限置截断标记；退出码原样返回；不重试、不隐式调用 shell。

### 2.6 用户目录 `userdirs.mbt`

- `enum HomeError { MissingHome, InvalidHome(String) }` + `message`
- `UserDirs::{resolve(home_override?), resolve_with(home_override?, lookup), home(), config_dir(), cache_dir()}`
- `resolve` 通过 `@env.get_env_vars()` 一次边界读取；home 顺序 override → `HOME` → `USERPROFILE`；config/cache 顺序平台环境（Windows `APPDATA`/`LOCALAPPDATA`，其他 `XDG_CONFIG_HOME`/`XDG_CACHE_HOME`）→ home 下平台默认；分隔符统一为 `/`、去尾分隔符；缺失/非法返回 `Result`。

### 2.7 HTTP/TLS 配置 `network_config.mbt`

- `enum HttpConfigError { InvalidBaseUrl(String), CredentialsInUrl, InvalidProxy(String), InvalidCaBundle(String), InvalidTimeout(Int), InvalidApiKeyEnv(String) }` + `message`
- `NetworkConfig::{new, with_proxy, with_ca_bundle, with_timeout_ms, with_api_key_env, with_proxy_password, base_url, proxy, ca_bundle, timeout_ms, api_key_env, proxy_password, has_proxy_password, describe}`
- 只校验并持有配置：base/proxy 必须是绝对 http(s) URL、禁止 URL 内嵌凭据、base 禁止 fragment；timeout `1..=600000`；API key 只存环境变量名；代理密码只经内存 setter 进入，`describe` 与错误消息均不含密码；该类型不派生 `Debug`，避免误打印。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-platform-local-001 --base main` | `[GATE] PASS`，退出 0；whitelist：17 changed files 全部在 paths_write 内 |
| 2 | `moon test src/platform/local -v` | 74 通过 / 0 失败（M1 时点 43）；`total=74 passed=74 failed=0` |
| 3 | `moon check -d` | 退出 0 |
| 4 | `moon info src/platform/local` | 生成 `src/platform/local/pkg.generated.mbti`；相对 M1 提交删除行 = 0（仅新增 68 行） |
| 5 | `moon run scripts/audit_deps.mbtx --root .` | 退出 0，`packages=7 violations=0` |
| 6 | `git diff --name-only` 与 paths_write | 差集为空（gate whitelist audit 通过） |

M1 里程碑实测：`moon check -d` 退出 0，`moon test src/platform/local` 43 通过；M2 里程碑实测：74 通过。

## 4 关键决策

1. 工具链只提供 `async/fs`、`async/process`，故本包公开函数为 `async`；测试使用 `async test`（需 import `moonbitlang/core/async`）。
2. FS 临时文件名固定为 `<target>.moonwiki-tmp`：单 workspace 单写者由 `WorkspaceLock` 保证，固定名让失败清理与崩溃残留可预测；journal 同理使用 `<path>.tmp` 并在 open 时清理。
3. 进程输出上限采用「临时文件 + 只回读前 N 字节」而不是先全量 `Collect` 再截断，内存与返回值同时有界；截断只按字节边界切割，UTF-8 用 `decode_lossy` 保证结果始终合法。
4. 锁使用「进程内注册表 + OS 文件锁」双层：OS 锁覆盖跨进程，注册表保证同进程内不同 handle 也不会误判成功；获取永不阻塞。
5. 锁 key 在所有平台统一小写：case-sensitive 文件系统上只会保守地"多判占用"，不会放行两个写者进入同一 workspace。
6. URL 凭据检测在 authority 段内进行，错误消息不回显 URL，避免密码进入日志；代理密码只能通过 `with_proxy_password`（内存）提供。
7. journal 采用「全量重写 + 原子替换」满足任务书"追加记录 + 临时文件 + 原子替换"；读取严格失败而不是跳过损坏行。

## 5 偏差声明

1. 网络能力范围：本任务只实现配置构造与校验，未做真实握手/TLS 校验/代理连接（任务书 §2 明确 out of scope，状态 `unverified`，留 L2）。
2. `normalize` 比任务书最低要求更严：额外拒绝 `: < > " | ? *`（Windows 不可移植字符），以便输出文件名在目标平台可用；已在文档注释声明。
3. M1/M2 两个里程碑在同一工作树按序提交，但 `.mbti` 在 M1 提交时由 M1 源码生成、M2 提交时重新生成；两次生成之间删除行为 0（`git diff dd37770 -- pkg.generated.mbti` 统计为 0）。
4. `resolve_under` 只做字符串层规范化，不解析符号链接/reparse point；输出根目录由调用方提供的可信配置决定，快照外链接防护属 inventory/输出层（架构 §5.1）职责，本层不越权实现。
5. `@env.get_env_vars()` 为一次边界读取；测试通过 `resolve_with` 注入查找函数，避免依赖开发机环境。

## 6 结论

`platform:local@v1` 的路径安全、原子写、锁、journal、有界进程执行、用户目录与 HTTP/TLS 配置已实现并通过 74 个 L0 用例与 G1 门禁；未引入公共 SPI，未修改包外代码，未发起任何真实网络或模型调用。
