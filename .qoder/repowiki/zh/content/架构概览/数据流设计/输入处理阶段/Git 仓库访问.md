# Git 仓库访问

<cite>
**本文引用的文件**
- [git_access.mbt](file://src/platform/git/git_access.mbt)
- [command.mbt](file://src/platform/git/command.mbt)
- [remote.mbt](file://src/platform/git/remote.mbt)
- [security.mbt](file://src/platform/git/security.mbt)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考虑](#性能考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介
本文件面向 Git 仓库访问层，重点说明 `GitCliAccess` 适配器如何以只读方式构建不可变快照：本地仓库与裸仓库走纯 plumbing 路径，远程仓库通过 `clone --bare` / `fetch` 建立受控缓存后再复用同一快照构建逻辑。文档还解释命令注入模式 `GitRunner` 如何支持离线测试、取消令牌在每次 git 调用前后的检查机制、凭据与环境安全配置，以及从 `rev-parse`、`ls-tree`、`cat-file` 构造快照的错误恢复与诊断信息处理。

## 项目结构
Git 访问相关代码集中在 `src/platform/git` 包中，按职责划分为：
- 适配器与 SPI 实现：`git_access.mbt`
- 命令构造、环境策略、执行边界与输出解码：`command.mbt`
- 远程仓库准备、缓存管理、凭据与安全：`remote.mbt`
- 凭据脱敏与诊断清洗：`security.mbt`

```mermaid
graph TB
A["GitCliAccess<br/>git_access.mbt"] --> B["GitRunner<br/>command.mbt"]
A --> C["RemoteGitConfig<br/>remote.mbt"]
A --> D["GitCommand / GitEnvPolicy<br/>command.mbt"]
A --> E["GitCommandOutput<br/>command.mbt"]
A --> F["redact_userinfo / sanitize_diagnostic<br/>security.mbt"]
C --> G["clone --bare / fetch<br/>remote.mbt"]
C --> H["环境变量策略<br/>command.mbt"]
```

**图表来源**
- [git_access.mbt:35-89](file://src/platform/git/git_access.mbt#L35-L89)
- [command.mbt:250-291](file://src/platform/git/command.mbt#L250-L291)
- [command.mbt:366-445](file://src/platform/git/command.mbt#L366-L445)
- [remote.mbt:307-317](file://src/platform/git/remote.mbt#L307-L317)
- [security.mbt:16-55](file://src/platform/git/security.mbt#L16-L55)

**章节来源**
- [git_access.mbt:1-18](file://src/platform/git/git_access.mbt#L1-L18)
- [command.mbt:1-17](file://src/platform/git/command.mbt#L1-L17)
- [remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [security.mbt:1-8](file://src/platform/git/security.mbt#L1-L8)

## 核心组件
- `GitCliAccess`：SPI 的 Git 访问适配器，负责 prepare/manifest/read；内部维护已准备的快照列表和计数器。
- `PreparedSnapshot`：一次 prepare 的结果，包含 id、仓库目录、commit、模型快照和 blob 记录。
- `GitRunner`：可注入的命令执行器，生产使用系统 runner，测试可注入脚本 runner。
- `GitCommand` / `GitEnvPolicy` / `GitCommandLimits`：命令参数、子进程环境策略和执行上限。
- `GitCommandOutput`：命令结果（退出码、stdout/stderr、截断标志、超时标志）。
- 远程辅助：`prepare_remote`、`clone_remote_cache`、`fetch_remote_cache`、`probe_remote_cache`、`resolve_remote_commit`。
- 安全工具：`redact_userinfo`、`sanitize_diagnostic`。

关键行为要点：
- 本地/裸仓库只读：仅使用 `rev-parse`、`ls-tree`、`cat-file`，不 checkout，不触发 smudge 过滤器、钩子或仓库脚本。
- 远程仓库：仅在显式启用时允许，使用 `clone --bare` / `fetch` 到用户 OS 缓存目录下的私有裸缓存，再复用本地快照构建路径。
- 命令注入：`GitRunner` 使 L0 测试完全离线。
- 取消令牌：在每次 git 调用前后检查，失败立即返回 `Cancelled`。
- 错误与诊断：所有 git stderr 先脱敏 userinfo，再清洗控制字符并限制长度，避免日志注入。

**章节来源**
- [git_access.mbt:21-45](file://src/platform/git/git_access.mbt#L21-L45)
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:191-219](file://src/platform/git/git_access.mbt#L191-L219)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [git_access.mbt:349-389](file://src/platform/git/git_access.mbt#L349-L389)
- [command.mbt:250-291](file://src/platform/git/command.mbt#L250-L291)
- [command.mbt:366-445](file://src/platform/git/command.mbt#L366-L445)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [security.mbt:16-55](file://src/platform/git/security.mbt#L16-L55)

## 架构总览
下图展示从 `prepare` 到 snapshot 构建、再到 `read` 的端到端流程，包括本地与远程两条路径。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Access as "GitCliAccess"
participant Runner as "GitRunner"
participant Git as "git 二进制"
participant FS as "文件系统"
Caller->>Access : prepare(source, policy, cancel)
alt 本地或裸仓库
Access->>Access : validate source/subdir/policy
Access->>Runner : run(git rev-parse --verify HEAD^{commit})
Runner->>Git : 执行 rev-parse
Git-->>Runner : 输出 commit
Runner-->>Access : GitCommandOutput
Access->>Runner : run(git ls-tree -r -l -z --full-tree <commit>)
Runner->>Git : 执行 ls-tree
Git-->>Runner : 输出树记录
Runner-->>Access : GitCommandOutput
Access->>Access : 解析行、构建 Snapshot + blobs
Access-->>Caller : SnapshotHandle
else 远程仓库已启用
Access->>Access : select_remote_revision / validate URL
Access->>FS : 分配 run/tmp 目录
Access->>Runner : run(git clone --bare ...)
Runner->>Git : 克隆裸仓库到临时目录
Git-->>Runner : 输出
Runner-->>Access : GitCommandOutput
Access->>FS : 原子移动到最终缓存路径
Access->>Runner : run(git fetch origin refs/heads/* refs/tags/*)
Runner->>Git : 更新分支/标签
Git-->>Runner : 输出
Runner-->>Access : GitCommandOutput
Access->>Runner : run(git rev-parse --verify <ref>^{commit})
Runner->>Git : 解析引用
Git-->>Runner : 输出 commit
Runner-->>Access : GitCommandOutput
Access->>Access : 复用 snapshot_from_commit
Access-->>Caller : SnapshotHandle
end
```

**图表来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:191-219](file://src/platform/git/git_access.mbt#L191-L219)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [remote.mbt:497-528](file://src/platform/git/remote.mbt#L497-L528)
- [remote.mbt:559-620](file://src/platform/git/remote.mbt#L559-L620)
- [remote.mbt:628-792](file://src/platform/git/remote.mbt#L628-L792)

## 详细组件分析

### GitCliAccess 适配器与只读快照
- 构造函数：
  - `make(runner)`：仅注入 runner，禁用远程。
  - `system()`：基于系统 runner 的离线适配器。
  - `with_remote(runner, config)`：启用远程能力，携带缓存根、代理、CA、凭据、限制等配置。
  - `system_remote(config)`：系统 runner + 远程配置。
- `prepare`：
  - 若为远程且未启用远程，返回明确的离线错误。
  - 校验本地路径、子目录、策略模式。
  - 通过 `rev-parse --verify HEAD^{commit}` 解析提交。
  - 调用共享函数 `snapshot_from_commit` 构建快照。
- `snapshot_from_commit`：
  - 执行 `git ls-tree -r -l -z --full-tree <commit>`，解析 NUL 分隔记录，生成 `Snapshot` 与 `blobs`。
  - 生成确定性 `snapshot_id`，写入 `prepared` 列表，返回 `SnapshotHandle`。
- `manifest`：
  - 基于已构建的 `Snapshot.entries()` 提供有序流式读取。
- `read`：
  - 校验 `byte_limit`、路径合法性，查找 blob，执行 `git cat-file blob <oid>`，按 `byte_limit` 截断并返回 `truncated` 标志。

```mermaid
flowchart TD
Start(["prepare 入口"]) --> CheckCancel["检查取消令牌"]
CheckCancel --> IsRemote{"是否远程?"}
IsRemote --> |否| LocalPath["校验本地路径/子目录/策略"]
IsRemote --> |是| RemoteCheck{"是否启用远程?"}
RemoteCheck --> |否| OfflineErr["返回离线远程错误"]
RemoteCheck --> |是| RemoteFlow["进入远程 prepare_remote"]
LocalPath --> RevParse["git rev-parse --verify HEAD^{commit}"]
RevParse --> CancelAfterRev["检查取消令牌"]
CancelAfterRev --> Build["snapshot_from_commit"]
Build --> LsTree["git ls-tree -r -l -z --full-tree"]
LsTree --> Parse["解析行并构建 Snapshot + blobs"]
Parse --> Id["计算 snapshot_id"]
Id --> Store["写入 prepared 列表"]
Store --> Handle["返回 SnapshotHandle"]
```

**图表来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:191-219](file://src/platform/git/git_access.mbt#L191-L219)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)

**章节来源**
- [git_access.mbt:35-89](file://src/platform/git/git_access.mbt#L35-L89)
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [git_access.mbt:313-336](file://src/platform/git/git_access.mbt#L313-L336)
- [git_access.mbt:349-389](file://src/platform/git/git_access.mbt#L349-L389)

### 命令注入模式 GitRunner 与离线测试
- `GitRunner::make(run_fn)`：接受一个函数作为执行后端，测试可注入脚本 runner，无需真实 git 状态。
- `GitRunner::system()`：生产 runner，直接调用原生捕获函数，不经过 shell。
- 命令构造：
  - `GitCommand::make(...)`：本地 plumbing 默认环境策略（丢弃 `GIT_*`，强制 `GIT_TERMINAL_PROMPT=0`），无超时。
  - `GitCommand::with_environment(...)`：远程路径传入硬化的环境策略。
  - `GitCommand::with_limits(...)`：附加墙钟上限。
- 原生捕获：
  - `moonwiki_git_capture`：C 侧封装，NUL 分隔 argv/cwd/env，固定帧头解码，支持超时终止整个进程树。
  - `decode_frame`：将原始帧解码为 `GitCommandOutput`，区分超时、截断、spawn 错误。

```mermaid
classDiagram
class GitRunner {
+run(command) Result
}
class GitCommand {
+program() String
+args() ArrayView
+cwd() String
}
class GitEnvPolicy {
+prefixes() ArrayView
+overrides() ArrayView
+with_overrides(extra) Result
}
class GitCommandLimits {
+timeout_ms() Int32
}
class GitCommandOutput {
+exit_code() Int32
+stdout() Bytes
+stderr() Bytes
+stdout_truncated() Bool
+timed_out() Bool
}
GitRunner --> GitCommand : "执行"
GitCommand --> GitEnvPolicy : "携带"
GitCommand --> GitCommandLimits : "携带"
GitRunner --> GitCommandOutput : "返回"
```

**图表来源**
- [command.mbt:250-291](file://src/platform/git/command.mbt#L250-L291)
- [command.mbt:366-445](file://src/platform/git/command.mbt#L366-L445)
- [command.mbt:484-521](file://src/platform/git/command.mbt#L484-L521)
- [command.mbt:600-640](file://src/platform/git/command.mbt#L600-L640)
- [command.mbt:680-722](file://src/platform/git/command.mbt#L680-L722)

**章节来源**
- [command.mbt:250-291](file://src/platform/git/command.mbt#L250-L291)
- [command.mbt:366-445](file://src/platform/git/command.mbt#L366-L445)
- [command.mbt:484-521](file://src/platform/git/command.mbt#L484-L521)
- [command.mbt:600-640](file://src/platform/git/command.mbt#L600-L640)
- [command.mbt:680-722](file://src/platform/git/command.mbt#L680-L722)

### 远程仓库支持与凭据安全
- 选择修订：
  - `select_remote_revision`：最多设置 branch/tag/commit 之一，并对值做严格校验（长度、控制字符、保留字符、不以 `-` 开头、不含 `..`、非 `.lock` 后缀等）。
- 命令辅助：
  - `remote_git_command`：构造带硬化环境与限时的命令。
  - `run_remote_git`：统一分类超时与输出超限，其余错误交给调用方。
  - `classify_git_stderr`：根据 stderr 文本分类为超时、认证失败、仓库不存在、网络不可达、协议拒绝等。
  - `remote_command_failure`：脱敏后拼接错误消息。
- 缓存管理：
  - `allocate_remote_slot`：分配 per-run 的 run_dir 与 tmp_dir，避免残留冲突。
  - `remote_hardening_args`：禁用 hooksPath、credential.helper；有凭据时禁用重定向，否则限制最大重定向数。
  - `probe_remote_cache`：验证现有缓存是否为可用裸仓库，否则隔离并重克隆。
  - `clone_remote_cache`：`clone --bare --no-recurse-submodules --quiet` 到临时目录，成功后原子移动；失败清理临时目录。
  - `fetch_remote_cache`：`fetch --no-recurse-submodules --prune --quiet --no-tags origin refs/heads/* refs/tags/*`。
  - `check_remote_cache_limits`：按字节/文件上限检查，超限则隔离缓存并返回 `LimitExceeded`。
- 修订解析：
  - `rev_parse_commit`：`rev-parse --verify <ref>^{commit}`，返回 commit hex 或 None。
  - `resolve_remote_commit`：优先缓存中的 ref；对 commit 类型且缺失对象时尝试一次 distinct `git fetch origin <commit>`。
- 准备流程：
  - `prepare_remote`：校验 Source/URL/策略，警告明文 HTTP，创建空 gitconfig 与 askpass 脚本，构建硬化环境，执行 clone/fetch，检查缓存上限，解析 commit，最后复用 `snapshot_from_commit`。

```mermaid
flowchart TD
S(["prepare_remote 入口"]) --> Validate["校验 Source/URL/策略"]
Validate --> WarnHTTP{"是否明文 HTTP?"}
WarnHTTP --> |是| AddWarn["加入警告"]
WarnHTTP --> |否| CacheRoot["解析缓存根"]
AddWarn --> CacheRoot
CacheRoot --> Slot["分配 run/tmp 目录"]
Slot --> PrepareEnv["创建空 .gitconfig 与 askpass 脚本"]
PrepareEnv --> Env["构建硬化环境策略"]
Env --> Limits["构造命令超时上限"]
Limits --> Probe{"缓存存在且可用?"}
Probe --> |是| Fetch["git fetch origin refs/heads/* refs/tags/*"]
Probe --> |否| Clone["git clone --bare ... -> tmp -> 原子移动"]
Fetch --> LimitsCheck["检查缓存字节/文件上限"]
Clone --> LimitsCheck
LimitsCheck --> Resolve["rev-parse --verify <ref>^{commit}"]
Resolve --> Snapshot["复用 snapshot_from_commit"]
Snapshot --> Done(["返回 SnapshotHandle"])
```

**图表来源**
- [remote.mbt:41-95](file://src/platform/git/remote.mbt#L41-L95)
- [remote.mbt:152-204](file://src/platform/git/remote.mbt#L152-L204)
- [remote.mbt:207-270](file://src/platform/git/remote.mbt#L207-L270)
- [remote.mbt:276-317](file://src/platform/git/remote.mbt#L276-L317)
- [remote.mbt:320-349](file://src/platform/git/remote.mbt#L320-L349)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [remote.mbt:497-528](file://src/platform/git/remote.mbt#L497-L528)
- [remote.mbt:559-620](file://src/platform/git/remote.mbt#L559-L620)
- [remote.mbt:628-792](file://src/platform/git/remote.mbt#L628-L792)

**章节来源**
- [remote.mbt:41-95](file://src/platform/git/remote.mbt#L41-L95)
- [remote.mbt:152-204](file://src/platform/git/remote.mbt#L152-L204)
- [remote.mbt:207-270](file://src/platform/git/remote.mbt#L207-L270)
- [remote.mbt:276-317](file://src/platform/git/remote.mbt#L276-L317)
- [remote.mbt:320-349](file://src/platform/git/remote.mbt#L320-L349)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [remote.mbt:497-528](file://src/platform/git/remote.mbt#L497-L528)
- [remote.mbt:559-620](file://src/platform/git/remote.mbt#L559-L620)
- [remote.mbt:628-792](file://src/platform/git/remote.mbt#L628-L792)

### 取消令牌检查机制
- `prepare`：
  - 入口即检查取消令牌。
  - 解析 commit 后再次检查。
  - `snapshot_from_commit` 中，`ls-tree` 前后、计数递增前、构建快照后均检查。
- `prepare_remote`：
  - 入口、分配目录后、clone/fetch 后、检查缓存上限后、解析 commit 后均检查。
- 设计意图：任何长时间运行的 git 调用（如 `rev-parse`、`ls-tree`、`clone`、`fetch`）结束后，下一次检查点会立即返回 `Cancelled`，避免继续工作。

```mermaid
flowchart TD
PStart(["prepare 开始"]) --> C1["检查取消令牌"]
C1 --> Work["执行 git 调用"]
Work --> C2["检查取消令牌"]
C2 --> NextStep{"下一步?"}
NextStep --> |是| Work2["执行下一个 git 调用"]
Work2 --> C3["检查取消令牌"]
C3 --> End(["完成或返回 Cancelled"])
NextStep --> |否| End
```

**图表来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [remote.mbt:628-792](file://src/platform/git/remote.mbt#L628-L792)

**章节来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [remote.mbt:628-792](file://src/platform/git/remote.mbt#L628-L792)

### 从 Git plumbing 命令构造快照
- `rev-parse`：
  - 本地路径：`git -C <repo> rev-parse --verify HEAD^{commit}`。
  - 远程路径：`git -C <cache> rev-parse --verify <ref>^{commit}`，必要时额外 `git fetch origin <commit>`。
- `ls-tree`：
  - `git -C <repo> ls-tree -r -l -z --full-tree <commit>`，解析 NUL 分隔记录，得到路径、大小、blob oid。
- `cat-file`：
  - `git -C <repo> cat-file blob <oid>`，按 `byte_limit` 截断并返回 `truncated`。

```mermaid
flowchart TD
R["rev-parse"] --> T["ls-tree"]
T --> B["构建 Snapshot + blobs"]
B --> C["cat-file blob <oid>"]
C --> O["ReadOutput(content, truncated)"]
```

**图表来源**
- [git_access.mbt:191-219](file://src/platform/git/git_access.mbt#L191-L219)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [git_access.mbt:349-389](file://src/platform/git/git_access.mbt#L349-L389)
- [remote.mbt:497-528](file://src/platform/git/remote.mbt#L497-L528)
- [remote.mbt:559-620](file://src/platform/git/remote.mbt#L559-L620)

**章节来源**
- [git_access.mbt:191-219](file://src/platform/git/git_access.mbt#L191-L219)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [git_access.mbt:349-389](file://src/platform/git/git_access.mbt#L349-L389)
- [remote.mbt:497-528](file://src/platform/git/remote.mbt#L497-L528)
- [remote.mbt:559-620](file://src/platform/git/remote.mbt#L559-L620)

### 错误恢复与诊断信息
- 本地路径：
  - `git_error`：将 stderr 先 `redact_userinfo`，再 `sanitize_diagnostic`，拼接操作名与退出码或清洗后的 stderr。
  - `trim_text` / `trim_listing_text`：对 stdout 进行 UTF-8 解码与必要裁剪，非法 UTF-8 返回 Provider 错误。
  - `ls-tree` 输出超过捕获上限时返回 Provider 错误。
  - `cat-file` 输出超过捕获上限且请求较大时返回 Provider 错误。
- 远程路径：
  - `run_remote_git`：超时映射为 `TimedOut`，输出超限映射为 `LimitExceeded`。
  - `classify_git_stderr`：将 stderr 文本分类为超时、认证失败、仓库不存在、网络不可达、协议拒绝等。
  - `remote_command_failure`：脱敏后拼接错误消息。
  - `check_remote_cache_limits`：超限则隔离缓存并返回 `LimitExceeded`。
  - `map_remote_snapshot_error`：将共享快照构建器的 Provider 错误重新分类为 `LimitExceeded`（当涉及 max_bytes/max_files）。

```mermaid
flowchart TD
EStart(["git 调用失败"]) --> Decode["解码 stderr"]
Decode --> Redact["redact_userinfo"]
Redact --> Sanitize["sanitize_diagnostic"]
Sanitize --> Classify{"远程路径?"}
Classify --> |是| RemoteClass["classify_git_stderr"]
RemoteClass --> RemoteMsg["remote_command_failure"]
Classify --> |否| LocalMsg["git_error"]
RemoteMsg --> Return(["返回 SpiError"])
LocalMsg --> Return
```

**图表来源**
- [git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)
- [remote.mbt:166-204](file://src/platform/git/remote.mbt#L166-L204)
- [remote.mbt:207-270](file://src/platform/git/remote.mbt#L207-L270)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [remote.mbt:794-809](file://src/platform/git/remote.mbt#L794-L809)
- [security.mbt:16-55](file://src/platform/git/security.mbt#L16-L55)
- [security.mbt:75-102](file://src/platform/git/security.mbt#L75-L102)

**章节来源**
- [git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)
- [remote.mbt:166-204](file://src/platform/git/remote.mbt#L166-L204)
- [remote.mbt:207-270](file://src/platform/git/remote.mbt#L207-L270)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [remote.mbt:794-809](file://src/platform/git/remote.mbt#L794-L809)
- [security.mbt:16-55](file://src/platform/git/security.mbt#L16-L55)
- [security.mbt:75-102](file://src/platform/git/security.mbt#L75-L102)

## 依赖关系分析
- `GitCliAccess` 依赖：
  - `GitRunner`：命令执行边界，支持注入。
  - `GitCommand` / `GitEnvPolicy` / `GitCommandLimits`：命令参数与环境策略。
  - `GitCommandOutput`：命令结果。
  - `RemoteGitConfig`：远程缓存根、代理、CA、凭据、限制。
  - `security`：凭据脱敏与诊断清洗。
- 远程路径额外依赖：
  - 文件系统操作：目录分配、临时目录清理、原子移动、缓存测量与隔离。
  - 网络相关：`clone --bare`、`fetch`、URL 白名单与协议限制。

```mermaid
graph LR
GA["GitCliAccess"] --> GR["GitRunner"]
GA --> GC["GitCommand"]
GA --> GE["GitEnvPolicy"]
GA --> GL["GitCommandLimits"]
GA --> GO["GitCommandOutput"]
GA --> RG["RemoteGitConfig"]
GA --> SEC["security"]
RG --> CL["clone --bare"]
RG --> FE["fetch"]
RG --> FS["文件系统"]
```

**图表来源**
- [git_access.mbt:35-89](file://src/platform/git/git_access.mbt#L35-L89)
- [command.mbt:250-291](file://src/platform/git/command.mbt#L250-L291)
- [command.mbt:366-445](file://src/platform/git/command.mbt#L366-L445)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [security.mbt:16-55](file://src/platform/git/security.mbt#L16-L55)

**章节来源**
- [git_access.mbt:35-89](file://src/platform/git/git_access.mbt#L35-L89)
- [command.mbt:250-291](file://src/platform/git/command.mbt#L250-L291)
- [command.mbt:366-445](file://src/platform/git/command.mbt#L366-L445)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [security.mbt:16-55](file://src/platform/git/security.mbt#L16-L55)

## 性能考虑
- 只读快照：
  - 使用 `ls-tree` 一次性获取路径、大小、blob oid，避免逐文件 stat。
  - `cat-file` 按需读取，配合 `byte_limit` 控制内存占用。
- 远程缓存：
  - `clone --bare` 后原子移动，减少中间态风险。
  - `fetch` 增量更新分支/标签，避免重复全量克隆。
  - 缓存上限检查防止“克隆炸弹”留下半可信缓存。
- 命令执行：
  - 原生捕获避免 shell 开销。
  - 墙钟上限终止整个进程树，防止长时间挂起。
  - 输出捕获上限保护内存与解析稳定性。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南
- 常见错误分类：
  - 超时：`TimedOut`，消息包含墙钟上限毫秒数。
  - 输出超限：`LimitExceeded`，消息包含操作名与捕获上限提示。
  - 认证失败：`AuthenticationFailed`，来自 stderr 关键词匹配。
  - 仓库不存在：`RepositoryNotFound`，来自 stderr 关键词匹配。
  - 网络不可达：`NetworkUnreachable`，来自 stderr 关键词匹配。
  - 协议拒绝：`ProtocolRejected`，来自 stderr 关键词匹配。
- 诊断信息：
  - 所有 stderr 先 `redact_userinfo`，再 `sanitize_diagnostic`，限制长度并替换控制字符。
  - 本地路径使用 `git_error` 拼接操作名与退出码或清洗后的 stderr。
  - 远程路径使用 `remote_command_failure` 分类并脱敏。
- 常见问题定位：
  - `rev-parse` 失败：检查 revision 是否有效、仓库是否存在、权限是否正确。
  - `ls-tree` 失败：检查 commit 是否可达、输出是否被截断。
  - `cat-file` 失败：检查 blob oid 是否存在、输出是否被截断。
  - 远程 clone/fetch 失败：检查 URL 白名单、凭据、代理、CA、网络连通性。
  - 缓存超限：检查 `max_cache_bytes` / `max_cache_files`，确认缓存已被隔离。

**章节来源**
- [git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)
- [remote.mbt:166-204](file://src/platform/git/remote.mbt#L166-L204)
- [remote.mbt:207-270](file://src/platform/git/remote.mbt#L207-L270)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [security.mbt:16-55](file://src/platform/git/security.mbt#L16-L55)
- [security.mbt:75-102](file://src/platform/git/security.mbt#L75-L102)

## 结论
`GitCliAccess` 通过严格的只读 plumbing 路径与可注入的命令执行器，实现了安全、可测试、可诊断的 Git 仓库访问层。本地与裸仓库快照构建不触发任何 smudge 过滤器、钩子或仓库脚本；远程仓库在显式启用下通过 `clone --bare` / `fetch` 建立受控缓存，再复用同一快照构建逻辑。取消令牌在每个 git 调用前后被检查，确保长时间操作可被及时中断。凭据与环境安全通过硬化策略、argv 隔离、stderr 脱敏与诊断清洗共同保障。错误恢复与诊断信息清晰分类，便于上层应用做出针对性处理。