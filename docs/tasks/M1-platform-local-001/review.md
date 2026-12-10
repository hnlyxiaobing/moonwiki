# Review: M1-platform-local-001

> 轮次说明：第 1 轮复审结论为 BLOCKED（正文见下）；本轮（第 2 轮）复审结论为 **PASS**（见文末「第 2 轮复审」）。当前交付状态以第 2 轮为准。

- 评审人: moonbit-reviewer
- 结论: BLOCKED
- 白名单审计: PASS（merge-base 口径 `9c841a6..HEAD` 共 20 个文件，全部落在 `paths_write` 内；越界清单为空）
- 构建与测试: PASS（`gate` 退出 0；`moon check -d` 退出 0；本包 74 通过 / 0 失败；全仓 557 通过 / 0 失败）

复跑环境：worktree `D:\MoonBit\moonwiki\.worktrees\M1-platform-local-001`，分支 `task/M1-platform-local-001`，`main=e3baab0`，`merge-base(main, HEAD)=9c841a6`，`moon 0.1.20261207 (454d7df 2026-12-07)`。评审过程除本文件外未修改任何源码或任务文档，`git status --porcelain` 为空。

| 命令 | 结果 |
|---|---|
| `moon run scripts/gate.mbtx --task M1-platform-local-001 --base main` | 退出码 0；`[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`（557/557）、`[PASS] dependency audit`、`[PASS] whitelist audit (20 changed files, all within paths_write)`、`[GATE] PASS` |
| `moon check -d` | 退出码 0，无 error / warning（`no work to do`） |
| `moon test src/platform/local -v` | 退出码 0；`Total tests: 74, passed: 74, failed: 0` |
| `moon run scripts/audit_deps.mbtx --root .` | 退出码 0；`packages=7 violations=0` |
| `moon info` 产物 | `pkg.generated.mbti` 随 M1 `dd37770`（+90）与 M2 `d6f0ee0`（+68）提交；两里程碑之间删除行 0，未发现手改痕迹 |

## 白名单与测试期望审计

- 分支实际变更 = `git diff --name-only 9c841a6..HEAD`，共 20 个文件：`src/platform/local/**` 17 个 + `docs/tasks/M1-platform-local-001/{task,checklist,report}.md` 3 个；与 `paths_write` 差集为空，与 gate 的 `20 changed files, all within paths_write` 一致。
- 说明：字面 `git diff --name-only main..HEAD` 为 27 个文件，多出的 7 个均来自 `main` 侧提交（6 个其他任务 task book，以及本任务 `task.yaml` 在 `e3baab0` 的状态变更），不是本分支引入；本分支提交只含 `dd37770`、`d6f0ee0`、`210e263`、`5c63e8d`。若主控坚持字面 `main..HEAD` 口径，需先合并 `main` 或修订任务书 §5.6，不应按本分支越界处理。
- `task.md` 相对 `9c841a6` 仅在 §7 追加 4 行执行记录，frontmatter 与 §1–§6 未变；`task.yaml` 不在本分支提交内。
- 第 8 步测试期望审计：本包为全新包，M1 提交创建测试；M2 提交对测试文件为纯新增（`git diff dd37770 d6f0ee0 --numstat -- '*_test.mbt'` 为 163/0、176/0、163/0，删除行为 0），未修改或删除任何既有断言/夹具期望；`.mbti` 同样为 68 插入 / 0 删除。不存在“改测试掩盖缺陷”。本项 PASS。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| blocker | [journal.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L131-L168)、[journal.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L262-L303)、[journal.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L82-L95) | `Journal::append` 接受除 NUL 外任意 `payload`：`escape_field` 只转义 `\\`/`\t`/`\n`/`\r`，其余 C0 控制字符（如 `\u{1}`、`\u{0B}`）原样写入；而 `unescape_field` 明确拒绝未转义的 raw control character。因此 `append` 返回 `Ok` 后，下一次 `Journal::open` 必然返回 `Corrupt("raw control character in field", n)`，整个 journal（含此前所有记录）不可读。另一个同源问题：`Journal` 不保存 `max_bytes`，`append` 不检查序列化后总大小；单条超大 payload 或长期累计超过默认 16 MiB 后，`open` 返回 `Io("journal exceeds byte budget …")`，同样使已成功写入的记录整体不可读。这两种路径都可由公开 API 正常触发，违反“不静默丢记录”的契约。 | §13-9（关键事件丢失）；任务书 §2.6“不静默丢记录”、§5.5“损坏内容被拒绝” | 二选一并补 L0：(a) `escape_field` 与 `unescape_field` 对称转义/拒绝所有 C0（NUL 除外）并在 `append` 前校验，或 (b) `append` 拒绝任何未转义控制字符；同时让 `Journal` 保存 `max_bytes`，在 `append` 写盘前检查序列化后的总字节数并返回明确的 `JournalError`，避免自造不可读 journal。补“payload 含 `\u{1}`”和“append 超过预算”两条 round-trip 用例。 |
| major | [journal.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L82-L95) | `open` 先用 `@fs.read_text(path)` 全量读取整个文件，再在第 85 行检查 `max_bytes`；公开文档（第 65 行“rejected without decoding”）与实现不符。被篡改或异常增长的 journal 可在检查前耗尽内存，`max_bytes` 作为资源上限失效。 | §13-11（磁盘满/资源耗尽）；产品规格 §12“资源耗尽” | 先用 `@fs.file_size` 判断大小，超过预算直接返回错误，再读取/解码；同步修正文档。 |
| major | [lock.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L44-L46)、[lock.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L86-L99) | 模块级可变 `Map[String, Unit]` `lock_registry` 是进程级全局单例。`WorkspaceLock` 没有析构/RAII 保证：调用方一旦在错误路径遗漏 `release()`，注册表条目在进程生命周期内永不清理，后续 `acquire` 会永久返回 `Busy`（即使 OS 锁已随句柄失效）；同时该全局 Map 与未来 Session 运行时/并发模型没有隔离。 | §4.3“没有全局可变单例”；§13-8（全局状态，附加核对） | 将注册表移入由 `api`/Session 显式拥有的锁管理器并注入；或在设计上保证句柄释放时清理注册表。至少在 `WorkspaceLock`/`acquire` 文档中写明“必须 defer release”的生命周期契约，并补一条泄漏场景测试或防御性清理。 |
| major | [process.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/process.mbt#L85-L128) | `stdout`/`stderr` 直接 `ToFile` 重定向到临时文件，子进程输出量不受 `output_limit_bytes` 约束；`output_limit_bytes` 只限制回读长度。runaway 子进程可在进程退出前写满磁盘，且没有超时/取消/终止路径。 | §13-11（磁盘满、kill） | 改为有界 pipe 读取并在超限时停止/终止子进程；若本轮不实现，至少在 `run_command` 文档中明确“输出先落盘、磁盘不受上限保护”的限制，并把磁盘满/kill 用例列为 L2 跟踪项。 |
| major | [lock_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock_test.mbt#L23-L33)、[lock_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock_test.mbt#L64-L73) | OS 层 `try_lock(Exclusive)` 的互斥路径没有被实测：第二条 `acquire` 在进程内注册表阶段就被拒绝，跨进程/跨 handle 的 `Busy` 分支从未执行；也没有第二个进程的夹具。任务要求“单 workspace 写锁”，当前只有进程内证据。 | §13-11（Windows 锁） | 增加一个子进程/独立可执行夹具，验证第二个进程对同一 lock 文件 `acquire` 返回 `Busy`；或明确记录“OS 锁层仅为防御，未实测”的残留风险。 |
| minor | [network_config.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/network_config.mbt#L208-L237)、[network_config.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/network_config.mbt#L269-L317) | `describe` 原样输出 `base_url`，而 `validate_http_url` 只拒绝 authority 中的 userinfo，不拒绝 query 里的凭据（如 `https://host/v1?api_key=…`）。文档称 `describe` “safe for logs”，在该输入下不成立。 | 工作区红线“凭据不得写入日志”；产品规格 §12 | 在 `new` 中拒绝 query 中疑似凭据键，或 `describe` 输出前剥离/脱敏 query；补一条含 query 的用例。 |
| minor | [journal.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L242-L258) | `parse_seq` 溢出判断为 `value > 922337203685477580`，当 `value == 922337203685477580` 且末位大于 7 时 `value * 10` 会溢出 Int64，错误被后续“序号必须递增”捕获，诊断误导。 | §13-12（可诊断失败） | 改为 `value > max/10 || (value == max/10 && digit > 7)`。 |
| minor | [fs.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/fs.mbt#L186) | `if limit > 2147483647` 对 `Int32` 恒假，是死分支。 | §13-12（代码可维护性） | 删除该分支或改用 `Int64` 比较。 |
| minor | [lock.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L103-L107)、[checklist.md](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/docs/tasks/M1-platform-local-001/checklist.md#L9) | 公开函数 `WorkspaceLock::path` 没有任何 L0 调用（全包 grep 只命中声明与 `.mbti`），`LockError::message` 也只在测试辅助函数中被调用而未断言；checklist “公开 API 均有文档注释与 L0 用例”的表述因此不准确。 | 任务书 §5.2/§5.5；§13-12 | 补 `path()` 与 `LockError::message` 的 L0 断言，并修正 checklist 措辞。 |
| minor | [process_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/process_test.mbt#L123-L136) | 只测了 stdout 截断，未测 stderr 截断、两路同时超限；也未测非法 `cwd` 的 spawn 错误分支。 | §13-11（测试覆盖） | 补 stderr 截断和非法 cwd 用例。 |
| minor | [report.md](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/docs/tasks/M1-platform-local-001/report.md#L15-L64) | 任务书 §5.5 要求“公开 API 清单（类型、函数、不变量）+ 每条不变量至少一个 L0 用例”，report §2 有 API 清单，但没有“不变量 → 测试名/文件:行”的映射；checklist 却称映射见 report §2、§5（§5 实际是偏差声明）。 | §13-12（追踪矩阵） | 在 report 增加不变量到 L0 用例的逐条映射表。 |
| minor | [fs.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/fs.mbt#L103-L120)、[journal.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L153-L165) | 固定临时名 `<path>.moonwiki-tmp` / `<path>.tmp` 依赖“单 workspace 单写者由 `WorkspaceLock` 保证”，但 `atomic_write_text`/`append` 的公开签名不强制该前置条件；并发调用（或调用方忘记加锁）会互相截断临时文件，可能 rename 出混合内容或覆盖对方结果。 | §13-11（并发/崩溃） | 使用每次调用唯一的临时名（含随机/PID 后缀）或 `CreateNew` + 重试；若坚持固定名，至少把“必须持有 WorkspaceLock”写成公开 API 的强制前置条件并在测试中锁定。 |
| minor | [userdirs.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/userdirs.mbt#L90-L97) | `home` 校验了 NUL，但 `APPDATA`/`LOCALAPPDATA`/`XDG_CONFIG_HOME`/`XDG_CACHE_HOME` 的值只经 `clean_dir`，未拒绝 NUL 或控制字符，可能把含 NUL 的路径传递到下游。 | 任务书 §2.7；§13-11 | 对 config/cache 的环境值复用与 home 相同的校验，或在文档中明确只接受可信环境。 |

## §13 条目核对（zone=platform：1、7、11；全部：12；附加核对 8、9）

| 条目 | 结论 | 依据 |
|---|---|---|
| 1（仓库内容进入可信配置/网络目标/输出路径/秘密选择） | PASS | 本包不读取仓库内容；`NetworkConfig`/`resolve_under` 的输入均来自调用方可信配置，`network_config.mbt:9-11` 明确写出信任边界；无模型输出通道。 |
| 7（缓存键包含 provider/endpoint/model revision/完整请求/schema/脱敏策略且权限安全） | PASS / N/A | 本包不生成缓存键；`UserDirs::cache_dir` 只解析路径；锁文件以 `0o600` 创建（`lock.mbt:68-73`）。 |
| 11（Windows 路径/锁/rename、非祖先历史、磁盘满、kill、429/5xx、恶意仓库夹具） | PARTIAL | Windows 路径/保留名、rename 失败清理、锁的进程内互斥均有 Windows 实测；OS 跨进程锁、磁盘满、kill 未覆盖（见 major 4、5）。429/5xx 与非祖先历史属 git/网络层，本包 N/A；恶意路径输入覆盖充分。 |
| 12（契约版本、追踪矩阵与实测证据） | PASS（有 minor 缺口） | `provides: platform:local@v1`；`.mbti` 与源码同提交；report/checklist 记录命令、退出码、用例数；`task.md` 仅 §7 追加；未越界改 `INDEX.md`。不变量→用例映射缺失见 minor。 |
| 8（附加：非产品所需公共 Port、全局状态、隐式环境开关） | PARTIAL | 无公共 Port/provider；无隐式环境开关；但存在模块级可变 `lock_registry`（major 3）。 |
| 9（附加：关键事件丢失） | FAIL | `Journal::append` 可写出自身 `open` 拒绝的内容，导致已承认的关键记录整体不可读（blocker）。 |

## 依赖方向审查

- [moon.pkg](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/moon.pkg) 主 import 仅 `moonbitlang/core/async/fs`、`async/process`、`encoding/utf8`、`env`；测试额外 import `async`、`async/fs`、`utf8`。不 import `app`、根 `api`、`cli`、`eval`，也不 import 其他 `core/*`；`scripts/audit_deps.mbtx` 实测 `packages=7 violations=0`。
- 未发现 cli 业务规则或 app 依赖 provider 的问题；本任务只新增 `src/platform/local`，不触及上层包。
- `platform/local` 的公开 API 均为 async（因工具链 FS/Process 只有 async 版本），但本包是内部实现细节、未新增公共 SPI；报告 §5.1 已声明真实握手/TLS 校验/代理连接为 `unverified`（L2），与任务书 §2 一致。

## 测试审查

- 74 个 L0 用例覆盖路径规范化、原子写、锁、journal、进程、用户目录与 HTTP/TLS 配置；无真实网络调用，进程测试仅使用 shell 内建命令。
- 期望失败均走 `Result` + `match`；生产源码无 `abort`/`panic`/`try!`，`fail` 仅出现在测试辅助函数（`fixtures_test.mbt:15` 等）。未发现 TODO/FIXME/占位实现。
- 覆盖缺口：`WorkspaceLock::path` 无调用；OS 锁跨进程互斥无实测；stderr 截断、非法 cwd、write 失败清理、journal 未知/悬挂转义与 raw control 均无用例；其中 journal raw control 正是 blocker 的触发路径。

## 七项红线探针

1. **`abort`/panic 位置**：生产源码无 `abort`/`panic`/`try!`；预期失败全部 `Result`；`fail` 只在测试夹具。PASS。
2. **模块级可变状态/全局单例**：存在 [lock.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L46) 的模块级可变 `Map` `lock_registry`（`acquire` set、`release` remove）。判定为 major（见发现 3）：它是包内实现细节且任务要求同进程互斥，但违反 §4.3“没有全局可变单例”，且有遗漏 `release` 后永久占用与未来 Session 隔离的风险。
3. **凭据进入 URL/日志/缓存**：`NetworkConfig` 不派生 `Debug`；`describe` 不输出 `proxy_password`，错误消息不回显 URL；`api_key_env` 只存变量名。PASS（minor：`describe` 会原样输出 `base_url`，含 query 凭据时可能泄漏，见发现 6；`ProcessError::Spawn` 透传 core 错误文本，未发现 argv 回显）。
4. **公共 `.mbti` 泄漏第 5 类 Port/provider/实验 runtime**：`pkg.generated.mbti` 仅导出本包值类型、`@debug.Debug` 与 async 签名；无 `api:spi`、无具体 provider、无 eval 依赖。PASS（async 属工具链内部能力，报告已标注 unverified）。
5. **关键事件是否可能丢失**：FAIL。`Journal::append` 成功后可使 journal 整体不可读（blocker）；除该缺陷外，append 写盘失败返回 `Io` 并清理临时文件，不会静默丢单条记录。
6. **警告是否被忽略/压制**：无 `#[allow]`/warn 压制；`moon check -d` 与 gate 的 `check --deny-warn` 均通过。PASS。
7. **Recording/Replay 的 miss、重复消费、脚本耗尽**：本包不含 Recording/Replay 实现。N/A。

## 总结

实现主体、依赖方向、门禁与 74 个 L0 用例均可独立复现，白名单（merge-base 口径）与测试期望审计通过；但 `Journal::append` 能写出自身 `open` 拒绝的控制字符或超预算内容，使已成功写入的全部记录不可读，属数据丢失级契约缺陷，按 blocker 退回修复；其余为 OS 锁未实测、journal 全量读取、进程输出无磁盘上限、全局锁注册表等 major/minor 改进项。

---

# 第 2 轮复审

- 评审人: moonbit-reviewer
- 复审对象: 修复提交 `398389f`（父提交 `5c63e8d`），分支 `task/M1-platform-local-001`
- 结论: **PASS**
- 白名单审计: PASS（merge-base `9c841a6..398389f` 共 20 个文件，全部落在 `paths_write` 内；越界清单为空）
- 构建与测试: PASS（gate `[GATE] PASS`；`moon check -d` 退出 0；本包 83/83；全仓 566/566；`audit_deps` violations=0）

复跑环境：worktree `D:\MoonBit\moonwiki\.worktrees\M1-platform-local-001`，`main=5b0c883`，`merge-base(main, HEAD)=9c841a6`；`git status --porcelain` 仅本文件（`?? docs/tasks/M1-platform-local-001/review.md`），源码与任务文档未被评审修改。

| 命令 | 结果 |
|---|---|
| `moon run scripts/gate.mbtx --task M1-platform-local-001 --base main` | 退出码 0；`[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`（566/566）、`[PASS] dependency audit`、`[PASS] whitelist audit (20 changed files, all within paths_write)`、`[GATE] PASS` |
| `moon check -d` | 退出码 0（`no work to do`，无 error/warning） |
| `moon test src/platform/local -v` | 退出码 0；`Total tests: 83, passed: 83, failed: 0` |
| `moon run scripts/audit_deps.mbtx --root .` | 退出码 0；`packages=7 violations=0` |
| `.mbti` 差异 | `5c63e8d..398389f` 仅新增 `JournalError::TooLarge(Int32, Int64)` 一行，删除行 0，与 report §3 一致 |

## 1. 上一轮 blocker 闭环核验（逐路径实测 + 源码论证）

| 上轮 blocker 触发路径 | 本轮实现 | 结论 |
|---|---|---|
| `append("note", "a\u{1}b")` 写入 C0，`open` 拒绝 raw control，导致整份 journal 不可读 | [journal.mbt:163-178](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L163-L178)：NUL 先行拒绝；`kind` 拒绝全部 `< 0x20`；`payload` 拒绝除 `\t`(9)/`\n`(10)/`\r`(13) 外的全部 `< 0x20`，返回 `InvalidRecord` | 已闭环 |
| 单条超大 payload 或累计超 `max_bytes` 后 `open` 返回 `Io`，使已写记录整体不可读 | [journal.mbt:64-69](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L64-L69) 新增 `priv max_bytes`；[journal.mbt:180-188](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L180-L188) 在写盘前对“全部旧记录 + 新记录”的序列化字节数校验，超限 `TooLarge` 且不写任何内容；[journal.mbt:97-109](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L97-L109) `open` 先 `file_size` 拒绝再做二次校验 | 已闭环 |

“自写必可读”的对称性论证（按当前实现穷举）：`escape_field`（[journal.mbt:298-314](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L298-L314)）只对 `\\`、tab、LF、CR 产生转义，其余字符原样输出；`append` 保证其余原样字符均 `>= 0x20`（`0x7F` 也 `>= 0x20`），而 `unescape_field`（[journal.mbt:319-348](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L319-L348)）只拒绝 `< 0x20` 的 raw 字符。因此任何被 `append` 接受的记录必能被 `open` 解析，不会再出现“append Ok、open Corrupt”的组合。`parse_seq` 溢出边界按上轮建议改为 `value > max/10 || (value == max/10 && digit > 7)`（[journal.mbt:288](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L288)），未引入新回归。

L0 证据（实际阅读并复跑，非仅信报告）：
- [journal_test.mbt:167-188](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal_test.mbt#L167-L188)：先写成功一条，再断言 `\u{1}`、`\u{0B}` 均 `InvalidRecord`，并重新 `open` 断言旧记录仍为 1 条、payload 未变——直接锁定上轮 blocker 的“旧记录一并不可读”场景。
- [journal_test.mbt:190-211](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal_test.mbt#L190-L211)：`max_bytes=40` 下超预算 append 返回 `TooLarge(40, _)`，且重新 `open` 仍可读、记录数不变——锁定“预算违规不得破坏既有记录”。
- [journal_test.mbt:214-240](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal_test.mbt#L214-L240)：raw control、未知转义、悬挂转义均 `Corrupt(_, 1)`。

结论：上轮 blocker 已在写入侧与读取侧闭合，且有可复现 L0。

## 2. 上一轮 major 处置核验

| 上轮 major | 本轮处置 | 复审结论 |
|---|---|---|
| `open` 全量 `read_text` 后才查 `max_bytes` | [journal.mbt:97-105](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L97-L105) 先 `@fs.file_size` 判断并返回 `TooLarge`，再读取；读取后再按实际字节二次校验（第 106-109 行）。用 `journal_test.mbt:140-149` 固定 `TooLarge(4, _)` 行为 | 已闭环 |
| 模块级可变 `lock_registry` 全局单例 | [lock.mbt:32-48](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L32-L48) 结构体仅含 `path/file/released`，全包 grep `lock_registry|lock_key` 无命中；`acquire` 只做 `open` + `try_lock(Exclusive)`（[lock.mbt:62-90](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L62-L90)） | 已闭环（附带文档 minor，见发现 3） |
| `ToFile` 输出无磁盘上限、无 timeout/kill | [process.mbt:71-76](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/process.mbt#L71-L76) 明确写出“字节上限不保护磁盘、本层无 timeout/kill”，report §5.2 标注 `unverified`、列为 L2 | 按要求标注 unverified（保留 major 跟踪项） |
| OS 锁跨进程互斥未实测 | [lock.mbt:59-61](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L59-L61) 声明同进程双 handle 已实测、第二进程 `unverified`；[lock_test.mbt:49-64](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock_test.mbt#L49-L64) 在无注册表前提下用两次独立 `open` 实测 OS `Busy`；report §5.3 记录 L2 | 按要求标注 unverified（保留 major 跟踪项） |

补充独立证据：工具链运行时的 `moonbit_rt_try_lock_file` 在 Windows 用 `LockFileEx(LOCKFILE_FAIL_IMMEDIATELY|LOCKFILE_EXCLUSIVE_LOCK)`、在 POSIX 用 `flock(LOCK_NB|LOCK_EX)`（[fs.c:1626-1648](file:///C:/Users/hnlyh/.moon/lib/runtime/fs.c#L1626-L1648)），两种语义都按“打开的文件描述”冲突，因此“同进程两个独立 handle 亦互斥”的测试结论不依赖已删除的注册表；但跨进程仍缺执行证据，维持 `unverified`。

上轮 minor 的处置：`describe` query 泄漏（`base URL` 现直接拒绝 query，[network_config.mbt:316-320](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/network_config.mbt#L316-L320)，并补 `network_config_test.mbt:78-88` 断言错误消息不含秘密）、`parse_seq` 溢出、`fs.mbt` 死分支、`WorkspaceLock::path`/`Busy.message` 用例、stderr 截断与非法 cwd 用例（[process_test.mbt:190-222](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/process_test.mbt#L190-L222)）、config/cache 环境值 NUL（[userdirs.mbt:155-165](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/userdirs.mbt#L155-L165)）、不变量→用例映射（report §6）均已落实。

## 3. 第 8 步：测试期望变更审计与裁决

修复提交 `5c63e8d..398389f` 对测试文件的 numstat 为：`journal_test 84/4`、`lock_test 25/5`、`network_config_test 11/0`、`process_test 46/0`、`userdirs_test 14/0`。存在两处对既有测试的修改/删除，逐条裁决如下（按工作区红线“测试期望即契约”，在此显式记录裁决依据）：

1. **删除** `lock_test.mbt::workspace lock registry folds separators and case`（旧文件 `5c63e8d:src/platform/local/lock_test.mbt` 第 49-61 行），替换为两条新用例（[lock_test.mbt:50-81](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock_test.mbt#L50-L81)）。
   - 裁决：**不构成 blocker**。该用例断言的是“进程内注册表会把分隔符/大小写折叠为同一 key”，而注册表正是第 1 轮 major 要求删除的实现；注册表删除后该断言失去被测对象。任务书 §2.5 只要求“单 workspace 写锁、占用返回错误、释放幂等”，从未把“路径别名折叠”列为契约；替代用例改测 OS 原语互斥（更强、更贴近真实约束）。删除是被评审指令驱动，不是为掩盖缺陷。
   - 残留：别名路径的行为变化（不再做进程内字符串归一）未在 report 显式声明，建议补记（发现 7）。
2. **修改** `journal_test.mbt::journal rejects an oversized file with an error` 的断言由 `Err(e) => assert_true(e is @local.Io(_))` 改为 `Err(e) => assert_true(e is @local.TooLarge(4, _))`，并改名为 `... before reading it`（[journal_test.mbt:140-149](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal_test.mbt#L140-L149)）。
   - 裁决：**不构成 blocker**。变更方向是“收紧”而非放宽：从任意 `Io` 收紧为携带预算/实际值的 `TooLarge`，同时用例名新增“before reading”对应第 1 轮 major 的修复点。依据为任务书 §2.6“读取时拒绝损坏内容并返回错误”、§5.5“损坏内容被拒绝”，以及 `JournalError::TooLarge` 在 M1 已存在的公开契约；旧 `Io` 期望从未写入任务书。不存在用改测试掩盖缺陷（实现确实先 `file_size` 再读，见 §2）。
3. 其余测试文件为纯新增，未修改/删除既有断言或夹具期望；`.mbti` 仅新增 `TooLarge` 一行。

## 4. 白名单与任务书审计

- `git diff --name-only 9c841a6..398389f` = 20 个文件：`src/platform/local/**` 17 个 + `docs/tasks/M1-platform-local-001/{task,checklist,report}.md` 3 个；与 `paths_write` 求差集为空，与 gate `20 changed files, all within paths_write` 一致。未修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 字面 `git diff --name-only main..HEAD` 为 34 个文件，多出的 14 个全部来自 `main` 侧（`5b0c883` 上其他任务的 task book、`src/core/change/**`、`INDEX.md` 等）；本分支 5 个提交（`dd37770`、`d6f0ee0`、`210e263`、`5c63e8d`、`398389f`）不含这些路径。按 gate 与第 1 轮一致的 merge-base 口径，本任务无越界；若主控改用字面 `main..HEAD` 口径，应先合并 `main`，不应判本任务越界。
- `task.md` 相对 `9c841a6` 仅在 §7 追加执行记录（含本轮修复两行），frontmatter 与 §1–§6 未变；`task.yaml` 不在本分支提交内（`git diff --name-only 9c841a6..HEAD -- docs/tasks/M1-platform-local-001/task.yaml` 为空）。
- 治理提示（非 blocker）：`docs/tasks/M1-platform-local-001/review.md` 是评审产物且未跟踪，不在 `paths_write` 列表内。若后续由执行者把它纳入提交，gate whitelist 会判越界；应在合并流程中由主控单独处理，或后续任务书补列该路径。

## 5. 发现（第 2 轮）

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| major（已按上轮裁决标注 `unverified`，L2 跟踪） | [process.mbt:71-76](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/process.mbt#L71-L76)、[process.mbt:99-121](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/process.mbt#L99-L121) | 子进程 stdout/stderr 仍以 `ToFile` 落盘，`output_limit_bytes` 只约束回读与内存，磁盘用量不受限；本层无 timeout/kill。现已在公开文档与 report §5.2 明确标注 `unverified` 并列为 L2，未再声称已解决。 | §13-11 | 维持 L2；实现有界 pipe + 取消/终止后，用超限/超时/磁盘满用例替换 `unverified` 声明。 |
| major（已按上轮裁决标注 `unverified`，L2 跟踪） | [lock.mbt:59-61](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L59-L61)、[lock_test.mbt:49-64](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock_test.mbt#L49-L64) | 无注册表后，同进程两个独立 handle 的互斥已由 OS 原语实测；真正“第二进程”的 `Busy` 路径仍无夹具，report §5.3 标注 `unverified`。 | §13-11 | 增加子进程夹具验证跨进程互斥，或维持 `unverified` 并在 L2 关闭前不得移除该标注。 |
| minor | [lock.mbt:1-11](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L1-L11) vs [lock.mbt:32-48](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/lock.mbt#L32-L48) | 文件头仍写“Mutual exclusion has two layers: 1. an in-process registry …”，与已删除注册表的实现及结构体文档（“no module-level mutable state”）直接矛盾，会误导后续维护者以为仍有全局状态。 | §13-12（证据/文档可核对）、§13-8 | 删除文件头第 1 层描述，改为“仅 OS advisory 锁；生命周期契约见 struct 文档”。 |
| minor | [journal.mbt:155-205](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L155-L205) | 同一进程内若存在两个指向同一路径的 `Journal` 句柄，后一次 `append` 会用自己陈旧的 `entries` 全量重写文件，静默覆盖另一句柄已落盘的记录；单写者约束只写在结构体文档，`append` 文档未重复，且实现没有文件大小/序号等陈旧性检测。 | §13-9、任务书 §2.6“不静默丢记录” | 在 `append` 前比较文件大小或末条 `seq`，发现外部变更返回明确错误；或在 `append` 文档重复“必须持有 WorkspaceLock”的前置条件。 |
| minor | [journal.mbt:179-188](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/journal.mbt#L179-L188) | 每次 `append` 都通过不可变字符串拼接重建“全部旧记录 + 新记录”，累计复制量随记录数呈平方级增长；在 16 MiB 预算下大量小记录时成本明显。 | §13-11（资源效率） | 用 Builder/`Array[Bytes]` 或缓存已序列化字节；如声称性能影响需以 `moon bench` 实测为据（本意见不构成性能结论）。 |
| minor | [userdirs.mbt:83-85](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/userdirs.mbt#L83-L85) | `home` 只拒绝 NUL，而 config/cache 经 `checked_dir` 拒绝全部 C0；同一函数内校验强度不一致，home 仍可能把 `\u{1}` 等控制字符传入下游路径。 | 任务书 §2.7；§13-11 | home 复用 `checked_dir`（或明确记录“home 只保证 NUL”这一更弱契约）。 |
| minor | [report.md:79-96](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/docs/tasks/M1-platform-local-001/report.md#L79-L96) | 第 8 步审计发现两处测试期望变更（删除 lock 别名用例、`Io`→`TooLarge`），report §4 只间接提到“删除注册表/新增用例”，未按“测试期望即契约”显式列出被删/改的断言与本轮 review 的裁决依据。 | §13-12（追踪矩阵） | 在 report 增加“测试期望变更与裁决”小节，引用第 2 轮 review §3。 |

## 6. §13 条目核对（zone=platform：1、7、11；全部：12；附加 8、9）

| 条目 | 结论 | 依据 |
|---|---|---|
| 1（仓库内容进入可信配置/网络目标/输出路径/秘密选择） | PASS | 本包不读取仓库内容；`NetworkConfig` 只接受可信配置/CLI 输入，`resolve_under` 根由调用方决定；无模型输出通道。 |
| 7（缓存键与物理权限） | PASS / N/A | 本包不生成缓存键；锁文件 `0o600`（`lock.mbt:71-75`）。 |
| 11（Windows 路径/锁/rename、磁盘满、kill 等） | PARTIAL（残余项已显式 `unverified`） | Windows 路径/保留名、rename 失败清理、同进程 OS 锁互斥均已实测；跨进程锁、磁盘满、kill 仍无执行证据，已在代码文档与 report §5 标注 `unverified`，按上轮裁决作为 L2 跟踪项。 |
| 12（契约版本、追踪矩阵、实测证据） | PASS（有 minor） | `provides: platform:local@v1`；`.mbti` 同提交且本轮仅 +1 行；report/checklist 记录命令、退出码、83 用例、不变量映射；`task.md` 仅 §7 追加；测试期望变更未逐条记录（发现 7）。 |
| 8（附加：公共 Port/全局状态/隐式环境开关） | PASS（文档 minor） | 无新增 Port/provider/隐式开关；`lock_registry` 已删除，全包无模块级 `let mut`；仅文件头注释残留旧描述（发现 3）。 |
| 9（附加：关键事件丢失） | PASS（残留 minor） | 上轮 blocker 已闭合：append 只接受可往返内容、超预算写前拒绝、写盘/rename 失败不更新内存并清理临时文件；残留“双句柄陈旧覆盖”仅在违反文档化单写者契约时出现（发现 4）。 |

## 7. 依赖方向审查

- [moon.pkg](file:///D:/MoonBit/moonwiki/.worktrees/M1-platform-local-001/src/platform/local/moon.pkg) 主 import 仍仅标准库 `async/fs`、`async/process`、`encoding/utf8`、`env`；不 import `app`、根 `api`、`cli`、`eval` 或其他 `core/*`；`audit_deps` 实测 `violations=0`。
- 未新增公共 SPI/Port；`src/platform/local` 仍是内部实现细节，平台适配器未自行重试（`run_command` 文档与实现均无重试）。

## 8. 测试审查

- 83 个 L0 全部通过；新增 9 个用例正好覆盖上轮 blocker/major/minor 的每条修复路径（journal 4、lock 1 净增、process 2、network 1、userdirs 1）。
- 期望失败均走 `Result` + `match`；生产源码无 `abort`/`panic`/`try!`、无 `#[allow]`；`fail` 仅在测试辅助函数。
- 覆盖缺口（不阻塞）：真正的跨进程锁、进程磁盘上限/kill、`atomic_write_text` 并发/固定临时名冲突仍无用例，均已与 `unverified`/文档前置条件对应。

## 9. 七项红线探针（第 2 轮）

1. **`abort`/panic 位置**：生产源码零 `abort`/`panic`/`try!`；`fail` 只在测试。PASS。
2. **模块级可变状态/全局单例**：全包 grep `lock_registry|lock_key` 为空；`WorkspaceLock` 状态均为实例字段。PASS（文件头注释矛盾见发现 3）。
3. **凭据进入 URL/日志/缓存**：`base_url` 拒绝 userinfo/fragment/query（`network_config.mbt:302-320`）；`describe` 只输出 `proxy=on` 与 `proxy_auth=memory`，不回显代理 URL/密码；错误消息不回显输入 URL；`api_key_env` 只存变量名。PASS。
4. **公共 `.mbti` 泄漏 Port/provider/runtime**：本轮 `.mbti` 仅新增 `JournalError::TooLarge`，仍无 `api:spi`、无具体 provider、无 eval。PASS。
5. **关键事件丢失**：上轮“append Ok → open 整体不可读”路径已消除；失败写盘不更新内存、不残留临时文件；残留风险仅为违反单写者契约的双句柄覆盖（发现 4，minor）。PASS。
6. **警告忽略/压制**：无 `#[allow]`；`moon check -d` 与 gate `check --deny-warn` 均退出 0。PASS。
7. **Recording/Replay 严格性**：本包无 Recording/Replay 代码。N/A。

## 总结

第 1 轮 blocker（journal 自写不可读 + 预算失效）已在写入侧拒绝 C0/超预算、读取侧先查大小，并以 4 条 round-trip L0 锁定，源码与用例双重验证闭环；4 项 major 中 2 项修复、2 项（进程磁盘/kill、跨进程锁）按要求显式标注 `unverified` 并留 L2。两处既有测试期望变更经审计均属评审指令驱动或收紧断言，不构成掩盖缺陷。白名单（merge-base 口径）、门禁、警告与依赖方向全部可复现。剩余 5 项 minor（锁文件头注释、journal 双句柄陈旧覆盖、append 平方级拼接、home C0 校验不一致、report 测试期望变更未显式记录）不影响本轮交付，建议后续任务一并处理。**第 2 轮结论：PASS。**
