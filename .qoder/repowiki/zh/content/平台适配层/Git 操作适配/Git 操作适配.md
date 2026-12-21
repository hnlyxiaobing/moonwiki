# Git 操作适配器

<cite>
**本文档引用的文件**
- [git_access.mbt](file://src/platform/git/git_access.mbt)
- [bulk.mbt](file://src/platform/git/bulk.mbt)
- [local_dir.mbt](file://src/platform/git/local_dir.mbt)
- [git.mbt](file://src/api/spi/git.mbt)
- [remote.mbt](file://src/platform/git/remote.mbt)
- [command.mbt](file://src/platform/git/command.mbt)
- [security.mbt](file://src/platform/git/security.mbt)
- [diff.mbt](file://src/platform/git/diff.mbt)
- [manifest.mbt](file://src/platform/git/manifest.mbt)
- [assembly_test.mbt](file://src/api/session/assembly_test.mbt)
</cite>

## 更新摘要

本次更新反映以下已应用变更：Git 适配器新增批量操作优化和本地目录快照支持，大幅提升了大规模仓库的处理性能和内存效率。主要改动包括：

1. **本地目录快照支持**：当本地路径不是 git 仓库时，自动降级为内容寻址的本地目录快照
2. **批量 blob 预取优化**：使用 `git cat-file --batch` 批量读取，减少子进程启动开销
3. **内存缓存机制**：每快照 64 MiB 的 blob 内容缓存，提升重复读取性能
4. **命令执行增强**：支持 stdin 数据传递，用于批量请求流
5. **差异比较保护**：本地目录快照不支持 compare/churn 操作
6. **语言标签修复**：未知扩展名返回 "text" 而非空字符串

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与优化](#性能与优化)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：配置、认证与扩展开发](#附录配置认证与扩展开发)

## 简介

Git 操作适配器负责把上层应用对"仓库快照"的抽象，落地到本地或 bare 仓库，并在显式启用时安全地访问远程仓库。它通过 `GitAccess` SPI 暴露统一接口，同时封装命令执行、环境隔离、错误分类、撤销支持和可选的差异比较能力。

关键设计要点如下：

- **SPI 边界清晰**：`api:spi@v2` 中的 `GitAccess` trait 定义方法契约；`platform/git` 提供具体实现。
- **本地路径仅使用 plumbing**：通过 `rev-parse` 和 `ls-tree` 构建快照，不 checkout、不执行 hook、不触发 smudge filter。
- **本地目录自动降级**：非 git 本地目录自动转换为内容寻址快照，无需提交历史。
- **批量操作优化**：使用 `git cat-file --batch` 批量读取 blob，显著减少子进程启动开销。
- **内存缓存机制**：每快照 64 MiB 的 blob 内容缓存，避免重复读取相同文件。
- **远程路径可选项开启**：只有使用带远程配置的构造器才会允许远程 URL；离线构造器会明确拒绝远程来源。
- **命令执行注入**：`GitRunner` 让生产代码直接调用系统 `git`，测试可以注入脚本化 runner，避免真实网络和本地仓库状态。
- **无重试语义**：适配器本身不重试；失败以 `Err` 返回一次，由上层决定是否重试。
- **安全优先**：URL userinfo 脱敏、环境变量白名单、子进程超时、输出捕获上限、缓存容量限制、凭据仅通过环境传递。

## 项目结构

Git 相关代码集中在 `src/platform/git`，SPI 定义在 `src/api/spi`。

```mermaid
graph TB
SPI["SPI 定义<br/>src/api/spi/git.mbt"]
Adapter["Git 适配器实现<br/>src/platform/git/git_access.mbt"]
Bulk["批量操作优化<br/>src/platform/git/bulk.mbt"]
LocalDir["本地目录快照<br/>src/platform/git/local_dir.mbt"]
Remote["远程准备逻辑<br/>src/platform/git/remote.mbt"]
Command["命令封装与安全执行<br/>src/platform/git/command.mbt"]
Diff["差异与变更候选<br/>src/platform/git/diff.mbt"]
Manifest["清单处理<br/>src/platform/git/manifest.mbt"]
Security["凭据脱敏与安全诊断<br/>src/platform/git/security.mbt"]
SessionTest["会话装配测试<br/>src/api/session/assembly_test.mbt"]
SPI --> Adapter
Adapter --> Bulk
Adapter --> LocalDir
Adapter --> Remote
Adapter --> Command
Adapter --> Diff
Adapter --> Manifest
Adapter --> Security
SessionTest --> SPI
```

**图表来源**
- [git.mbt:410-455](file://src/api/spi/git.mbt#L410-L455)
- [git_access.mbt:35-89](file://src/platform/git/git_access.mbt#L35-L89)
- [bulk.mbt:1-450](file://src/platform/git/bulk.mbt#L1-L450)
- [local_dir.mbt:1-178](file://src/platform/git/local_dir.mbt#L1-L178)
- [remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [command.mbt:1-17](file://src/platform/git/command.mbt#L1-L17)
- [diff.mbt:1-7](file://src/platform/git/diff.mbt#L1-L7)
- [manifest.mbt:1-10](file://src/platform/git/manifest.mbt#L1-L10)
- [security.mbt:1-8](file://src/platform/git/security.mbt#L1-L8)
- [assembly_test.mbt:193-240](file://src/api/session/assembly_test.mbt#L193-L240)

**章节来源**
- [git_access.mbt:1-18](file://src/platform/git/git_access.mbt#L1-L18)
- [git.mbt:1-28](file://src/api/spi/git.mbt#L1-L28)

## 核心组件

### GitAccess SPI

`GitAccess` 是 Git 扩展边界，包含以下方法：

| 方法 | 输入 | 输出 | 语义 |
|---|---|---|---|
| `prepare` | `Source`、`InventoryPolicy`、取消令牌 | `SnapshotHandle` 或错误 | 准备快照；支持本地、bare 仓库和可选远程 |
| `manifest` | `SnapshotHandle` | `ManifestStream` | 按路径排序拉取文件清单 |
| `read` | `SnapshotHandle`、路径、字节上限 | `ReadOutput` | 读取快照内容，不超过上限 |
| `compare` | 前一个快照、当前快照 | 变更候选或不可用 | 候选级差异枚举 |
| `churn` | 快照、时间窗口 | 变更数据或不可用 | 窗口内变更路径统计 |

`Source` 支持两种来源：

- 远程 URL：必须不含 userinfo，分支、标签、提交三者最多设置一个。
- 本地路径：不能为空，子目录需通过 `RepoPath` 校验。

`InventoryPolicy` 控制 include/exclude 模式以及最大文件数、最大字节数，用于约束清单和读取工作。

**章节来源**
- [git.mbt:21-28](file://src/api/spi/git.mbt#L21-L28)
- [git.mbt:33-74](file://src/api/spi/git.mbt#L33-L74)
- [git.mbt:200-257](file://src/api/spi/git.mbt#L200-L257)
- [git.mbt:420-455](file://src/api/spi/git.mbt#L420-L455)

### GitCliAccess 适配器

`GitCliAccess` 是 `GitAccess` 的具体实现，内部维护已准备快照、单调计数器、远程配置、诊断警告和远程槽位计数器。

主要构造方式包括：

- `make(runner)`：从注入的 runner 构建离线适配器。
- `system()`：使用系统 `git` 的二进制，仍为离线。
- `with_remote(runner, config)`：从注入 runner 和可信远程配置构建远程可用适配器。
- `system_remote(config)`：使用系统 `git` 并启用远程能力。

适配器对外还提供观察方法，例如获取警告、已准备快照数量、根据 handle 取出快照或解析出的 commit。

**章节来源**
- [git_access.mbt:35-45](file://src/platform/git/git_access.mbt#L35-L45)
- [git_access.mbt:48-89](file://src/platform/git/git_access.mbt#L48-L89)
- [git_access.mbt:91-126](file://src/platform/git/git_access.mbt#L91-L126)

### 批量操作优化

批量操作模块实现了 ADR-019 G-BULK 规范，提供高效的 blob 内容预取和缓存机制：

- **批量大小限制**：单个 blob 最大 2 MiB，累计原始内容最大 4 MiB，每批最多 256 个 oid
- **超时保护**：单批命令 30 秒超时，超时后禁用批量模式
- **内存缓存**：每快照 64 MiB 的 blob 内容缓存，键值为验证过的 git blob oid
- **协议异常处理**：任何协议异常都会禁用该快照的批量模式，回退到逐文件读取
- **严格解析**：对 `git cat-file --batch` 输出进行严格解析，确保 oid 和 size 匹配

**章节来源**
- [bulk.mbt:1-450](file://src/platform/git/bulk.mbt#L1-L450)

### 本地目录快照支持

本地目录快照模块实现了 ADR-015 规范，为非 git 本地目录提供内容寻址快照：

- **自动降级**：当 `rev-parse` 失败且目录不是 git 仓库时，自动切换到本地目录模式
- **内容寻址**：使用 FNV-1a 64-bit 哈希作为 blob oid，生成确定性快照 ID
- **同步扫描**：原生 stub 同步扫描目录，不经过 shell
- **策略验证**：应用 inventory policy 过滤，支持 max_files 和 max_bytes 限制
- **语言标签**：未知扩展名返回 "text" 标签，避免索引导出问题

**章节来源**
- [local_dir.mbt:1-178](file://src/platform/git/local_dir.mbt#L1-L178)

### 命令执行封装

命令层定义了：

- `GitEnvPolicy`：被丢弃的环境名前缀和强制覆盖项。
- `GitCommandLimits`：子进程墙钟上限。
- `GitCommand`：程序、参数、工作目录、环境策略和执行限制。
- `GitCommandOutput`：退出码、标准输出、标准错误、输出是否被截断、是否因超时终止。
- `GitRunner`：同步运行器，生产使用 `system()`，测试可注入脚本 runner。

生产 runner 不经过 shell，直接执行命令；`GIT_` 命名空间默认被丢弃，`GIT_TERMINAL_PROMPT=0` 被强制，从而防止仓库重定向、系统配置干扰和交互式凭据提示。

**新增功能**：现在支持 stdin 数据传递，用于批量请求流，数据通过临时文件传递，不经过 shell 或 argv。

**章节来源**
- [command.mbt:22-38](file://src/platform/git/command.mbt#L22-L38)
- [command.mbt:193-232](file://src/platform/git/command.mbt#L193-L232)
- [command.mbt:238-291](file://src/platform/git/command.mbt#L238-L291)
- [command.mbt:356-445](file://src/platform/git/command.mbt#L356-L445)
- [command.mbt:476-521](file://src/platform/git/command.mbt#L476-L521)
- [command.mbt:545-585](file://src/platform/git/command.mbt#L545-L585)

### 安全与凭据处理

安全模块提供：

- `redact_userinfo`：替换 URL authority 中的 `user[:password]`，保留 scheme 和 host。
- `sanitize_diagnostic`：扁平化并限制诊断文本长度，替换控制字符，防止日志伪造。

远程路径还会对 stderr 进行分类，区分超时、认证失败、仓库不存在、网络不可达、协议被拒绝等类别，并在生成错误前清除配置的密钥。

**章节来源**
- [security.mbt:1-15](file://src/platform/git/security.mbt#L1-L15)
- [security.mbt:16-55](file://src/platform/git/security.mbt#L16-L55)
- [security.mbt:75-101](file://src/platform/git/security.mbt#L75-L101)
- [remote.mbt:206-270](file://src/platform/git/remote.mbt#L206-L270)

## 架构总览

```mermaid
classDiagram
class GitAccess {
+prepare(source, policy, cancel) SnapshotHandle
+manifest(snapshot) ManifestStream
+read(snapshot, path, byte_limit) ReadOutput
+compare(previous, current) ChangeCandidates
+churn(snapshot, window) ChurnData
}
class GitCliAccess {
-runner GitRunner
-prepared Array
-counter Int32
-remote RemoteGitConfig
-warnings Array
-remote_counter Int32
+make(runner) GitCliAccess
+system() GitCliAccess
+with_remote(runner, config) GitCliAccess
+system_remote(config) GitCliAccess
+prepare(source, policy, cancel) SnapshotHandle
+manifest(snapshot) ManifestStream
+read(snapshot, path, byte_limit) ReadOutput
+compare(previous, current) ChangeCandidates
+churn(snapshot, window) ChurnData
}
class PreparedSnapshot {
-id String
-repo_dir String
-commit String?
-local_root String?
-snapshot @model.Snapshot
-blobs Array
-cache BlobCache
}
class BlobCache {
-data Array[BlobCacheData]
}
class Source {
+url String
+local_path String
+branch String
+tag String
+commit String
+subdir String
}
class InventoryPolicy {
+includes Array
+exclude Array
+max_files Int32
+max_bytes Int32
}
class GitCommand {
+program String
+args Array
+cwd String
+env GitEnvPolicy
+limits GitCommandLimits
+stdin Bytes
}
class GitRunner {
+run(command) GitCommandOutput
+system() GitRunner
}
GitAccess <|.. GitCliAccess : "实现"
GitCliAccess --> GitRunner : "使用"
GitCliAccess --> Source : "消费"
GitCliAccess --> InventoryPolicy : "消费"
PreparedSnapshot --> BlobCache : "包含"
GitRunner --> GitCommand : "执行"
```

**图表来源**
- [git.mbt:420-455](file://src/api/spi/git.mbt#L420-L455)
- [git_access.mbt:35-89](file://src/platform/git/git_access.mbt#L35-L89)
- [git_access.mbt:21-30](file://src/platform/git/git_access.mbt#L21-L30)
- [bulk.mbt:63-65](file://src/platform/git/bulk.mbt#L63-L65)
- [command.mbt:238-291](file://src/platform/git/command.mbt#L238-L291)
- [command.mbt:476-521](file://src/platform/git/command.mbt#L476-L521)

## 详细组件分析

### 本地与 bare 仓库快照流程

本地路径的 `prepare` 会：

1. 检查取消令牌。
2. 若来源是远程且未启用远程配置，则返回离线错误。
3. 解析本地路径并校验子目录。
4. 校验 inventory 模式。
5. 使用 `rev-parse --verify <revision>^{commit}` 解析 commit。
6. 使用 `ls-tree -r -l -z --full-tree` 列出树节点。
7. 构建快照并记录 blob 信息。
8. 返回 `SnapshotHandle`。

**新增**：如果 `rev-parse` 失败，适配器会检查是否为本地目录快照场景：
- 检查目录是否存在、是否可读
- 验证是否包含 `.git` 标记（损坏的 git 仓库）
- 如果没有 revision 选择器，则降级为本地目录快照
- 如果有 revision 选择器但非 git 仓库，返回明确的源错误

`read` 通过 `cat-file blob` 读取 blob，并按 `byte_limit` 截断结果。

**新增**：现在支持本地目录快照的读取，直接从文件系统读取文件内容。

```mermaid
flowchart TD
Start(["prepare 入口"]) --> CheckCancel["检查取消令牌"]
CheckCancel --> IsRemote{"是否远程来源？"}
IsRemote --> |是且未启用远程| OfflineError["返回离线远程错误"]
IsRemote --> |否| ParseLocal["解析本地路径并校验子目录"]
ParseLocal --> ValidatePolicy["校验库存策略"]
ValidatePolicy --> ResolveCommit["rev-parse 解析提交"]
ResolveCommit --> CommitSuccess{"解析成功？"}
CommitSuccess --> |是| LsTree["ls-tree 列出树"]
CommitSuccess --> |否| CheckLocalDir["检查本地目录状态"]
CheckLocalDir --> HasGitMarker{".git 存在？"}
HasGitMarker --> |是| GitError["返回 git 错误"]
HasGitMarker --> |否| HasRevision{"有 revision 选择器？"}
HasRevision --> |是| InvalidSource["返回无效源错误"]
HasRevision --> |否| PrepareLocalDir["准备本地目录快照"]
PrepareLocalDir --> BuildLocalSnapshot["构建本地快照"]
BuildLocalSnapshot --> ReturnHandle["返回 SnapshotHandle"]
LsTree --> BuildSnapshot["构建快照并记录 blob"]
BuildSnapshot --> ReturnHandle
ReturnHandle --> End(["结束"])
OfflineError --> End
GitError --> End
InvalidSource --> End
```

**图表来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:191-219](file://src/platform/git/git_access.mbt#L191-L219)
- [git_access.mbt:221-288](file://src/platform/git/git_access.mbt#L221-L288)
- [git_access.mbt:349-389](file://src/platform/git/git_access.mbt#L349-L389)
- [git_access.mbt:183-349](file://src/platform/git/git_access.mbt#L183-L349)

**章节来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:191-219](file://src/platform/git/git_access.mbt#L191-L219)
- [git_access.mbt:221-288](file://src/platform/git/git_access.mbt#L221-L288)
- [git_access.mbt:349-389](file://src/platform/git/git_access.mbt#L349-L389)
- [git_access.mbt:183-349](file://src/platform/git/git_access.mbt#L183-L349)

### 远程仓库 clone、fetch 与缓存管理

远程 `prepare` 的流程如下：

1. 校验 revision 选择：branch、tag、commit 最多一个。
2. 校验 URL 协议。
3. 计算用户 OS 缓存根目录下的 per-repository bare 缓存路径。
4. 分配私有 run 目录和临时 clone 目录。
5. 写入空 gitconfig 和 askpass 脚本（当配置了凭据）。
6. 构建加固环境和命令限制。
7. 探测已有缓存是否为可用的 bare 仓库。
8. 需要时执行 `clone --bare`，否则执行 `fetch`。
9. 检查缓存大小和文件数上限。
10. 解析 branch/tag/default 或按需 fetch 指定 commit。
11. 复用共享的 `snapshot_from_commit` 构建快照。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Adapter as "GitCliAccess"
participant Remote as "远程准备"
participant Runner as "GitRunner"
participant Cache as "Bare 缓存"
Caller->>Adapter : prepare(Source, Policy, Cancel)
Adapter->>Remote : prepare_remote(...)
Remote->>Remote : 校验 revision 与 URL
Remote->>Cache : 计算缓存路径并分配槽位
Remote->>Runner : 探测缓存可用性
alt 缓存不可用
Remote->>Runner : clone --bare
Runner-->>Remote : 成功或失败
else 缓存可用
Remote->>Runner : fetch origin
Runner-->>Remote : 成功或失败
end
Remote->>Remote : 检查缓存上限
Remote->>Runner : rev-parse 解析提交
Runner-->>Remote : 提交 ID
Remote->>Adapter : snapshot_from_commit(...)
Adapter-->>Caller : SnapshotHandle
```

**图表来源**
- [remote.mbt:41-95](file://src/platform/git/remote.mbt#L41-L95)
- [remote.mbt:320-349](file://src/platform/git/remote.mbt#L320-L349)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [remote.mbt:495-528](file://src/platform/git/remote.mbt#L495-L528)
- [remote.mbt:550-620](file://src/platform/git/remote.mbt#L550-L620)
- [remote.mbt:626-792](file://src/platform/git/remote.mbt#L626-L792)

**章节来源**
- [remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [remote.mbt:41-95](file://src/platform/git/remote.mbt#L41-L95)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [remote.mbt:550-620](file://src/platform/git/remote.mbt#L550-L620)
- [remote.mbt:626-792](file://src/platform/git/remote.mbt#L626-L792)

### 差异比较与变更统计

`compare` 基于 `git diff --name-status -z`，返回新增、删除、修改路径候选；不同仓库的快照不允许比较。

**新增保护**：现在会检查快照是否有 git commit，本地目录快照不支持 compare 操作。

`churn` 基于 `git log --since=<window> --name-only -z`，统计窗口内变更路径数量和去重后的路径集合。窗口参数会被严格校验，防止注入或过长值。

**新增保护**：现在会检查快照是否有 git commit，本地目录快照不支持 churn 操作。

```mermaid
flowchart TD
CompareStart["compare 入口"] --> LookupPrev["查找前一个快照"]
LookupPrev --> LookupCur["查找当前快照"]
LookupCur --> SameRepo{"同一仓库？"}
SameRepo --> |否| RepoError["返回 Provider 错误"]
SameRepo --> |是| HasCommit{"都有 commit？"}
HasCommit --> |否| NoCommitError["返回缺少 commit 错误"]
HasCommit --> |是| DiffCmd["git diff --name-status -z"]
DiffCmd --> ParseDiff["解析 NUL 分隔输出"]
ParseDiff --> CompareEnd["返回变更候选"]
ChurnStart["churn 入口"] --> ValidateWindow["校验时间窗口"]
ValidateWindow --> HasCommit2{"有 commit？"}
HasCommit2 --> |否| NoCommitError2["返回缺少 commit 错误"]
HasCommit2 --> |是| LogCmd["git log --since=window --name-only -z"]
LogCmd --> ParseLog["解析路径并计数"]
ParseLog --> ChurnEnd["返回变更数据"]
```

**图表来源**
- [diff.mbt:15-60](file://src/platform/git/diff.mbt#L15-L60)
- [diff.mbt:62-126](file://src/platform/git/diff.mbt#L62-L126)
- [diff.mbt:135-192](file://src/platform/git/diff.mbt#L135-L192)
- [diff.mbt:194-220](file://src/platform/git/diff.mbt#L194-L220)
- [diff.mbt:30-46](file://src/platform/git/diff.mbt#L30-L46)
- [diff.mbt:154-172](file://src/platform/git/diff.mbt#L154-L172)

**章节来源**
- [diff.mbt:1-7](file://src/platform/git/diff.mbt#L1-L7)
- [diff.mbt:15-60](file://src/platform/git/diff.mbt#L15-L60)
- [diff.mbt:62-126](file://src/platform/git/diff.mbt#L62-L126)
- [diff.mbt:135-192](file://src/platform/git/diff.mbt#L135-L192)
- [diff.mbt:194-220](file://src/platform/git/diff.mbt#L194-L220)
- [diff.mbt:30-46](file://src/platform/git/diff.mbt#L30-L46)
- [diff.mbt:154-172](file://src/platform/git/diff.mbt#L154-L172)

### 错误处理与重试策略

适配器遵循"不重试"原则：

- 任何失败都作为 `Err` 返回一次。
- 本地路径将 git 失败映射为 `Provider` 错误，并脱敏 stderr。
- 远程路径对 stderr 进行分类，得到超时、认证失败、仓库不存在、网络不可达、协议被拒绝等类别。
- 输出捕获有硬上限；超过上限时返回明确的 `LimitExceeded` 或 `Provider` 错误。
- 子进程超时由 `timed_out` 标记，远程路径将其转换为带超时时长的错误消息。

**新增**：本地目录扫描失败现在映射为明确的 SPI 错误类型，包括路径不存在、非目录、过大、IO 错误和格式错误。

```mermaid
flowchart TD
Call["调用 Git 命令"] --> Run["执行命令"]
Run --> ExitCode{"退出码为零？"}
ExitCode --> |否| Classify["分类 stderr"]
Classify --> Redact["脱敏并扁平化诊断"]
Redact --> Error["返回 SpiError"]
ExitCode --> |是| OutputCheck{"输出是否超限？"}
OutputCheck --> |是| LimitError["返回 LimitExceeded 或 Provider"]
OutputCheck --> |否| Success["返回成功结果"]
```

**图表来源**
- [git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)
- [remote.mbt:166-204](file://src/platform/git/remote.mbt#L166-L204)
- [remote.mbt:206-270](file://src/platform/git/remote.mbt#L206-L270)
- [command.mbt:356-445](file://src/platform/git/command.mbt#L356-L445)
- [local_dir.mbt:24-38](file://src/platform/git/local_dir.mbt#L24-L38)

**章节来源**
- [git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)
- [remote.mbt:166-204](file://src/platform/git/remote.mbt#L166-L204)
- [remote.mbt:206-270](file://src/platform/git/remote.mbt#L206-L270)
- [command.mbt:356-445](file://src/platform/git/command.mbt#L356-L445)
- [local_dir.mbt:24-38](file://src/platform/git/local_dir.mbt#L24-L38)

## 依赖关系分析

```mermaid
graph LR
SPI["GitAccess SPI"]
Adapter["GitCliAccess"]
Bulk["批量操作"]
LocalDir["本地目录"]
Remote["远程准备"]
Command["命令封装"]
Diff["差异与 churn"]
Manifest["清单处理"]
Security["安全脱敏"]
Runner["GitRunner"]
Output["GitCommandOutput"]
SPI --> Adapter
Adapter --> Bulk
Adapter --> LocalDir
Adapter --> Remote
Adapter --> Diff
Adapter --> Manifest
Adapter --> Security
Adapter --> Command
Command --> Runner
Runner --> Output
```

**图表来源**
- [git.mbt:420-455](file://src/api/spi/git.mbt#L420-L455)
- [git_access.mbt:35-89](file://src/platform/git/git_access.mbt#L35-L89)
- [bulk.mbt:1-450](file://src/platform/git/bulk.mbt#L1-L450)
- [local_dir.mbt:1-178](file://src/platform/git/local_dir.mbt#L1-L178)
- [command.mbt:476-521](file://src/platform/git/command.mbt#L476-L521)

适配器依赖 SPI 定义、命令封装、远程准备和安全工具。命令层依赖原生捕获函数，但对外只暴露 MoonBit 类型，使测试可以注入 runner 而不依赖真实 git 状态。

**新增依赖**：现在依赖批量操作模块和本地目录模块，提供更丰富的快照处理能力。

**章节来源**
- [git_access.mbt:420-430](file://src/platform/git/git_access.mbt#L420-L430)
- [command.mbt:476-521](file://src/platform/git/command.mbt#L476-L521)

## 性能与优化

- **本地快照零 checkout**：`rev-parse` 和 `ls-tree` 只读取对象数据库元数据，避免工作区写入和钩子执行。
- **流式清单**：`manifest` 返回拉取式流，每次批量返回有限条目，避免一次性加载全部清单。
- **读取上限**：`read` 保证返回内容不超过 `byte_limit`，大文件可按需截断。
- **远程缓存**：bare 缓存减少重复 clone；`probe_remote_cache` 验证缓存有效性，损坏缓存会被隔离并重新克隆。
- **输出捕获上限**：stdout/stderr 有硬上限，避免超大输出拖慢进程。
- **命令超时**：远程路径可通过 `GitCommandLimits` 设置墙钟上限，超时后终止整个进程树。
- **缓存容量限制**：远程缓存可按字节数和文件数限制，超限则隔离缓存并返回 `LimitExceeded`。

**新增优化**：

- **批量 blob 预取**：使用 `git cat-file --batch` 批量读取，减少子进程启动开销，每批最多 256 个 oid。
- **内存缓存**：每快照 64 MiB 的 blob 内容缓存，避免重复读取相同文件。
- **本地目录快照**：非 git 目录自动降级为内容寻址快照，避免 git 命令失败。
- **快照缓存复用**：相同 (repo_dir, commit, subdir, policy_hash) 的本地 git 快照会复用已准备的实例。
- **语言标签优化**：未知扩展名返回 "text" 而非空字符串，避免索引导出失败。

建议：

- 对大型仓库优先使用 `max_bytes` 和 `max_files` 限制。
- 对远程仓库合理设置 `command_timeout_ms`。
- 对频繁访问的远程仓库保持 bare 缓存有效，避免反复 clone。
- 对差异比较和 churn 注意输出上限，避免解析超大 diff 或 log。
- 对大量小文件的仓库，批量操作优化能显著提升性能。
- 对本地目录快照，注意文件大小限制和扫描深度限制。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南

常见问题及定位方向：

| 现象 | 可能原因 | 排查方向 |
|---|---|---|
| 远程来源被拒绝 | 使用了离线构造器 | 确认是否使用 `with_remote` 或 `system_remote` |
| URL 包含用户名密码 | `Source::make_git` 拒绝 userinfo | 移除 URL 中 userinfo，改用受信任配置注入凭据 |
| 认证失败 | 凭据缺失、token 无效、权限不足 | 检查远程配置、askpass 脚本、环境变量 |
| 仓库不存在 | 分支、标签或提交不在远端 | 确认 ref 是否存在；commit 路径会尝试单独 fetch |
| 网络不可达 | DNS、代理、TLS 证书问题 | 检查代理、CA bundle、协议白名单 |
| 输出超限 | diff/log/cat-file 输出过大 | 降低查询范围或增加捕获上限 |
| 超时 | 子进程超过墙钟限制 | 调整 `command_timeout_ms` 或优化仓库规模 |
| 缓存损坏 | 部分 clone 或异常退出 | 缓存会被探测并隔离，随后重新 clone |
| 本地目录无法读取 | 路径不存在或非目录 | 检查路径权限和存在性 |
| 批量操作失效 | 协议异常或超时 | 检查 git 版本和网络稳定性 |
| 内存占用过高 | 大量小文件导致缓存膨胀 | 调整 `max_bytes` 限制或使用 exclude 模式 |
| 本地快照无 commit | 非 git 目录正常行为 | 这是预期行为，compare/churn 不支持 |

**新增**：本地目录相关的错误现在有更明确的错误消息，便于快速定位问题。

**章节来源**
- [git_access.mbt:181-188](file://src/platform/git/git_access.mbt#L181-L188)
- [git.mbt:33-51](file://src/api/spi/git.mbt#L33-L51)
- [remote.mbt:206-270](file://src/platform/git/remote.mbt#L206-L270)
- [remote.mbt:320-349](file://src/platform/git/remote.mbt#L320-L349)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [local_dir.mbt:24-38](file://src/platform/git/local_dir.mbt#L24-L38)

## 结论

Git 操作适配器以 SPI 为边界，把本地和 bare 仓库的安全快照能力与可选远程能力统一起来。它通过 plumbing 命令、加固环境、输出上限、缓存限制和错误分类，在保证安全性的前提下提供稳定的快照、清单、读取、差异和变更统计能力。适配器不重试，失败语义清晰，适合由上层编排重试、降级和监控策略。

**新增能力**：现在支持本地目录快照和批量操作优化，大幅提升了大规模仓库的处理性能和内存效率。本地目录自动降级机制使得适配器能够处理更广泛的输入场景，而批量 blob 预取和内存缓存则显著减少了 I/O 开销。

## 附录：配置、认证与扩展开发

### 配置选项说明

| 配置项 | 作用 | 注意事项 |
|---|---|---|
| 远程缓存根目录 | 存放 per-repository bare 缓存 | 位于用户 OS 缓存目录，不进入被测仓库 |
| 命令超时毫秒 | 子进程墙钟上限 | 正整数，超出上限会终止进程树 |
| 最大缓存字节数 | 限制裸缓存总大小 | 超限隔离缓存并返回 `LimitExceeded` |
| 最大缓存文件数 | 限制裸缓存文件数量 | 超限隔离缓存并返回 `LimitExceeded` |
| 凭据 | 通过环境注入，不放入 argv | 远程路径使用 askpass 脚本和环境变量 |
| 代理 | 通过环境覆盖 | 远程环境策略会清理不受信代理变量 |
| CA 与 TLS | 通过环境覆盖 | 远程环境策略会清理不受信 TLS 变量 |
| 协议白名单 | 控制允许的远程协议 | 非法协议返回 `ProtocolRejected` |

**新增**：批量操作配置项：

| 配置项 | 默认值 | 说明 |
|---|---|---|
| 单 blob 最大大小 | 2 MiB | 超过此大小的 blob 不使用批量读取 |
| 批量累计大小 | 4 MiB | 单批次的累计原始内容上限 |
| 每批最大 oid 数 | 256 | 单次批量请求的最大 oid 数量 |
| 批量超时 | 30 秒 | 单批命令的超时限制 |
| 每快照缓存大小 | 64 MiB | 每快照的 blob 内容缓存上限 |

**章节来源**
- [remote.mbt:296-317](file://src/platform/git/remote.mbt#L296-L317)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [command.mbt:193-232](file://src/platform/git/command.mbt#L193-L232)
- [command.mbt:559-585](file://src/platform/git/command.mbt#L559-L585)
- [bulk.mbt:15-33](file://src/platform/git/bulk.mbt#L15-L33)

### 认证方式：SSH 与 HTTPS

- HTTPS：URL 不得携带 userinfo；凭据通过受信任配置注入，并通过 child 环境变量传递。
- SSH：通过 `GIT_ASKPASS` 和相关环境变量控制；远程环境策略会清理不受信的 `SSH_ASKPASS`，避免外部脚本接管认证。
- 明文 HTTP：仅在显式 opt-in 时允许，并记录警告；若同时配置凭据，会额外警告凭据在明文 HTTP 上发送。

**章节来源**
- [remote.mbt:657-673](file://src/platform/git/remote.mbt#L657-673)
- [command.mbt:559-585](file://src/platform/git/command.mbt#L559-L585)
- [assembly_test.mbt:218-240](file://src/api/session/assembly_test.mbt#L218-L240)

### 代理支持与网络安全

远程环境策略会丢弃以下环境变量：

- `GIT_`
- `LD_`
- `DYLD_`
- `PYTHON`
- `HTTP_PROXY`
- `HTTPS_PROXY`
- `ALL_PROXY`
- `NO_PROXY`
- `CURL_CA_BUNDLE`
- `SSL_CERT_FILE`
- `SSL_CERT_DIR`
- `SSH_ASKPASS`

然后强制设置：

- `GIT_TERMINAL_PROMPT=0`
- `GIT_CONFIG_NOSYSTEM=1`
- `GIT_ATTR_NOSYSTEM=1`

每调用附加覆盖项时使用 `GitEnvPolicy::with_overrides`，确保同名环境变量唯一，避免 native 环境块中出现重复名称。

**章节来源**
- [command.mbt:90-128](file://src/platform/git/command.mbt#L90-L128)
- [command.mbt:559-585](file://src/platform/git/command.mbt#L559-L585)

### 自定义 Git 提供商开发指南

要扩展新的 Git 提供商，应遵循以下步骤：

1. 在 `platform/**` 下实现 `@spi.GitAccess` trait。
2. 使用 `Source` 和 `InventoryPolicy` 作为输入，返回 `SnapshotHandle`。
3. 实现 `manifest`、`read`，保证清单和读取有界。
4. 可选实现 `compare` 和 `churn`，但不得替代 manifest/fingerprint 的正确性权威。
5. 不重试、不读时钟、不自行读取配置；所有失败以 `Result` 返回。
6. 如需远程能力，使用加固环境、输出上限、超时和凭据注入。
7. 通过测试注入 runner 或 fake 实现，避免依赖真实 git 状态。

**新增**：对于本地目录支持，可以参考 `local_dir.mbt` 的实现模式，提供内容寻址的快照能力。

**章节来源**
- [git.mbt:410-455](file://src/api/spi/git.mbt#L410-L455)
- [git_access.mbt:470-500](file://src/platform/git/git_access.mbt#L470-L500)
- [command.mbt:1-17](file://src/platform/git/command.mbt#L1-L17)
- [local_dir.mbt:1-178](file://src/platform/git/local_dir.mbt#L1-L178)

### 常见问题排查

- **离线适配器访问远程 URL**：使用 `GitCliAccess::make` 或 `system` 时，远程来源会被拒绝。改用 `with_remote` 或 `system_remote`。
- **URL userinfo 被拒绝**：`Source::make_git` 会拒绝包含 `@` 的用户信息；请通过配置注入凭据。
- **分支、标签、提交冲突**：三者只能设置一个；否则返回 `InvalidSource`。
- **commit 不在缓存**：commit 路径会尝试一次独立 fetch；仍缺失则返回仓库不存在。
- **诊断泄露凭据**：所有诊断先经 `redact_userinfo`，再经 `sanitize_diagnostic`。
- **测试依赖真实 git**：使用 `GitRunner::make` 注入脚本 runner，避免真实仓库和网络。
- **本地目录快照不支持 compare**：这是预期行为，本地目录没有 git commit 历史。
- **批量操作性能不佳**：检查是否有协议异常导致批量模式被禁用。
- **内存占用过高**：考虑调整 `max_bytes` 限制或使用 exclude 模式减少扫描范围。

**章节来源**
- [git_access.mbt:141-188](file://src/platform/git/git_access.mbt#L141-L188)
- [git.mbt:33-51](file://src/api/spi/git.mbt#L33-L51)
- [remote.mbt:550-620](file://src/platform/git/remote.mbt#L550-L620)
- [security.mbt:1-15](file://src/platform/git/security.mbt#L1-L15)
- [command.mbt:476-521](file://src/platform/git/command.mbt#L476-L521)
- [diff.mbt:30-46](file://src/platform/git/diff.mbt#L30-L46)
- [bulk.mbt:388-431](file://src/platform/git/bulk.mbt#L388-L431)