# GitAccess 接口

<cite>
**本文引用的文件**
- [src/api/spi/git.mbt](file://src/api/spi/git.mbt)
- [src/platform/git/git_access.mbt](file://src/platform/git/git_access.mbt)
- [src/platform/git/remote.mbt](file://src/platform/git/remote.mbt)
- [src/platform/git/command.mbt](file://src/platform/git/command.mbt)
- [src/platform/git/diff.mbt](file://src/platform/git/diff.mbt)
- [src/platform/git/security.mbt](file://src/platform/git/security.mbt)
- [src/platform/git/remote_config.mbt](file://src/platform/git/remote_config.mbt)
- [src/api/spi/fake_git.mbt](file://src/api/spi/fake_git.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考量](#性能考量)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介

`GitAccess` 是 MoonWiki 平台适配层的扩展边界，用于把“仓库快照”抽象为可测试、可替换的 SPI。它对外暴露五个方法：准备快照、列出清单、读取文件、候选差异比较和变更热区统计。本地实现 `GitCliAccess` 通过 `git` 子进程 plumbing 命令完成操作；远程路径通过受控缓存、硬化的环境变量、askpass 凭据注入和失败分类机制访问远端仓库。SPI 契约定义在 `api:spi`，真实实现位于 `platform/git`，离线测试双实现在 `api/spi/fake_git.mbt`。

该设计的关键约束包括：

- 适配器不自行重试、不直接读取时钟、不直接访问配置。
- 所有失败以 `Result` 返回，取消信号在关键边界被检查。
- 远程 URL 不得携带用户信息，凭据只通过环境变量注入。
- 诊断输出必须脱敏并限制长度。
- 清单与指纹是正确性权威，`compare` / `churn` 仅作为候选优化。

## 项目结构

`GitAccess` 相关代码分布在三个层次：

| 层次 | 职责 | 主要文件 |
|---|---|---|
| SPI 契约层 | 定义 `Source`、`InventoryPolicy`、`SnapshotHandle`、`ManifestStream`、`ReadOutput`、`ChangeCandidates`、`ChurnData` 和 `GitAccess` trait | [src/api/spi/git.mbt](file://src/api/spi/git.mbt) |
| 平台实现层 | 本地 plumbing、远程克隆与 fetch、命令执行、差异解析、安全脱敏、远程配置 | [src/platform/git/git_access.mbt](file://src/platform/git/git_access.mbt)、[src/platform/git/remote.mbt](file://src/platform/git/remote.mbt)、[src/platform/git/command.mbt](file://src/platform/git/command.mbt)、[src/platform/git/diff.mbt](file://src/platform/git/diff.mbt)、[src/platform/git/security.mbt](file://src/platform/git/security.mbt)、[src/platform/git/remote_config.mbt](file://src/platform/git/remote_config.mbt) |
| 测试双实现层 | 提供无网络、无文件系统、行为确定的 `FakeGitAccess` | [src/api/spi/fake_git.mbt](file://src/api/spi/fake_git.mbt) |

```mermaid
graph TB
SPI["SPI 契约<br/>GitAccess 与 DTO"] --> LocalImpl["本地实现<br/>GitCliAccess"]
SPI --> RemoteImpl["远程实现<br/>prepare_remote"]
SPI --> FakeImpl["测试双实现<br/>FakeGitAccess"]
LocalImpl --> CommandLayer["命令执行层<br/>GitCommand 与 GitRunner"]
RemoteImpl --> CommandLayer
RemoteImpl --> RemoteConfig["远程配置<br/>RemoteGitConfig"]
RemoteImpl --> Security["安全脱敏<br/>redact_userinfo"]
LocalImpl --> DiffParsing["差异解析<br/>compare 与 churn"]
```

**图表来源**
- [src/api/spi/git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)
- [src/platform/git/git_access.mbt:30-45](file://src/platform/git/git_access.mbt#L30-L45)
- [src/platform/git/remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [src/platform/git/command.mbt:235-256](file://src/platform/git/command.mbt#L235-L256)
- [src/platform/git/remote_config.mbt:275-288](file://src/platform/git/remote_config.mbt#L275-L288)
- [src/platform/git/security.mbt:1-15](file://src/platform/git/security.mbt#L1-L15)
- [src/platform/git/diff.mbt:1-14](file://src/platform/git/diff.mbt#L1-L14)
- [src/api/spi/fake_git.mbt:1-17](file://src/api/spi/fake_git.mbt#L1-L17)

**章节来源**
- [src/api/spi/git.mbt:1-455](file://src/api/spi/git.mbt#L1-L455)
- [src/platform/git/git_access.mbt:1-500](file://src/platform/git/git_access.mbt#L1-L500)
- [src/platform/git/remote.mbt:1-809](file://src/platform/git/remote.mbt#L1-L809)
- [src/platform/git/command.mbt:1-733](file://src/platform/git/command.mbt#L1-L733)
- [src/platform/git/diff.mbt:1-260](file://src/platform/git/diff.mbt#L1-L260)
- [src/platform/git/security.mbt:1-102](file://src/platform/git/security.mbt#L1-L102)
- [src/platform/git/remote_config.mbt:1-1031](file://src/platform/git/remote_config.mbt#L1-L1031)
- [src/api/spi/fake_git.mbt:1-390](file://src/api/spi/fake_git.mbt#L1-L390)

## 核心组件

### SPI 数据模型

`Source` 表示仓库内容来源，可以是远程 URL 或本地路径，二者只能设置其一。URL 不得包含用户信息，分支、标签和提交引用最多只能指定一个，子目录通过 `RepoPath` 校验。`InventoryPolicy` 控制包含模式、排除模式和文件数量、字节数上限，其哈希用于快照身份计算。`SnapshotHandle` 是已准备快照的不透明句柄，`ManifestStream` 提供有界拉取式清单流，`ReadOutput` 返回可能截断的内容和截断标志。

| 类型 | 用途 | 关键约束 |
|---|---|---|
| `Source` | 描述本地或远程仓库来源 | URL 与本地路径互斥；URL 不得含用户信息；子目录必须合法 |
| `InventoryPolicy` | 控制清单范围与容量上限 | 最大文件数和最大字节数不能为负 |
| `SnapshotHandle` | 引用已准备快照 | 快照 ID 不能为空 |
| `ManifestStream` | 分批拉取清单条目 | 批次大小不能为负；空批次表示耗尽 |
| `ReadOutput` | 返回文件内容和截断状态 | 返回字节数不能超过 `byte_limit` |
| `ChangeCandidates` | 两次快照之间的候选变更 | 不是最终正确性依据 |
| `ChurnData` | 时间窗口内的变更热区 | 变更计数按出现次数统计 |

**章节来源**
- [src/api/spi/git.mbt:11-125](file://src/api/spi/git.mbt#L11-L125)
- [src/api/spi/git.mbt:196-257](file://src/api/spi/git.mbt#L196-L257)
- [src/api/spi/git.mbt:277-382](file://src/api/spi/git.mbt#L277-L382)
- [src/api/spi/git.mbt:388-406](file://src/api/spi/git.mbt#L388-L406)

### GitAccess 接口契约

`GitAccess` 是 `pub(open)` trait，允许 `platform/**` 包实现。它声明五个方法：

| 方法 | 参数 | 返回值 | 语义 |
|---|---|---|---|
| `prepare` | 来源、策略、取消令牌 | 快照句柄或错误 | 准备本地或远程快照；取消时返回 `Cancelled` |
| `manifest` | 快照句柄 | 清单流或错误 | 按路径顺序分批返回文件元数据 |
| `read` | 快照句柄、路径、字节上限 | 读取结果或错误 | 读取不超过上限的文件内容 |
| `compare` | 前一个快照、当前快照 | 候选差异或错误 | 可选地返回新增、删除、修改路径 |
| `churn` | 快照句柄、时间窗口 | 热区数据或错误 | 可选地返回窗口内变更路径 |

适配器不得重试、不得读取时钟、不得自行访问配置。所有失败都以 `Result` 返回，调用方负责重试、超时和用户体验。

**章节来源**
- [src/api/spi/git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)

### 本地实现 GitCliAccess

`GitCliAccess` 是 `GitAccess` 的具体实现。它通过注入的 `GitRunner` 执行 `git` 命令，因此 L0 测试可以完全离线。本地快照使用 `rev-parse` 解析提交，再用 `ls-tree` 生成清单，最后用 `cat-file blob` 按需读取文件。远程能力由 `with_remote` 显式开启；未配置远程时，远程来源会返回明确的离线错误。

```mermaid
classDiagram
class GitAccess {
<<trait>>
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
class FakeGitAccess {
-template_files Array
-entries Array
-counter Int32
+default() FakeGitAccess
+make(files, compare, churn) FakeGitAccess
+prepare(source, policy, cancel) SnapshotHandle
+manifest(snapshot) ManifestStream
+read(snapshot, path, byte_limit) ReadOutput
+compare(previous, current) ChangeCandidates
+churn(snapshot, window) ChurnData
}
GitAccess <|.. GitCliAccess : "实现"
GitAccess <|.. FakeGitAccess : "实现"
```

**图表来源**
- [src/api/spi/git.mbt:412-454](file://src/api/spi/git.mbt#L412-L454)
- [src/platform/git/git_access.mbt:30-45](file://src/platform/git/git_access.mbt#L30-L45)
- [src/platform/git/git_access.mbt:47-89](file://src/platform/git/git_access.mbt#L47-L89)
- [src/api/spi/fake_git.mbt:46-96](file://src/api/spi/fake_git.mbt#L46-L96)

**章节来源**
- [src/platform/git/git_access.mbt:19-45](file://src/platform/git/git_access.mbt#L19-L45)
- [src/platform/git/git_access.mbt:47-126](file://src/platform/git/git_access.mbt#L47-L126)
- [src/platform/git/git_access.mbt:470-500](file://src/platform/git/git_access.mbt#L470-L500)
- [src/api/spi/fake_git.mbt:46-96](file://src/api/spi/fake_git.mbt#L46-L96)

## 架构总览

`GitAccess` 的调用流程分为本地路径和远程路径。本地路径只做 plumbing 操作，不会检出工作树，也不会执行钩子或脚本。远程路径先验证 URL 和协议白名单，再决定克隆已有缓存还是增量更新，随后解析提交并复用相同的 `ls-tree` 快照构建逻辑。

```mermaid
flowchart TD
Start["调用 prepare"] --> CheckCancel{"取消令牌已取消？"}
CheckCancel --> |是| Cancelled["返回 Cancelled"]
CheckCancel --> |否| IsRemote{"是否远程来源？"}
IsRemote --> |否| ValidateLocal["校验本地路径和子目录"]
ValidateLocal --> ResolveCommit["rev-parse 解析提交"]
ResolveCommit --> BuildSnapshot["ls-tree 构建快照"]
BuildSnapshot --> Handle["返回 SnapshotHandle"]
IsRemote --> RemoteAllowed{"是否启用远程？"}
RemoteAllowed --> |否| OfflineError["返回离线远程错误"]
RemoteAllowed --> |是| ValidateUrl["校验 URL 和协议"]
ValidateUrl --> CacheDecision{"缓存可用？"}
CacheDecision --> |否| CloneOrFetch["clone 或 fetch"]
CacheDecision --> |是| FetchExisting["fetch 增量更新"]
CloneOrFetch --> ResolveRemoteCommit["解析远程提交"]
FetchExisting --> ResolveRemoteCommit
ResolveRemoteCommit --> BuildSnapshot
BuildSnapshot --> Handle
```

**图表来源**
- [src/platform/git/git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [src/platform/git/remote.mbt:628-792](file://src/platform/git/remote.mbt#L628-L792)

**章节来源**
- [src/platform/git/git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [src/platform/git/remote.mbt:628-792](file://src/platform/git/remote.mbt#L628-L792)

## 详细组件分析

### 准备快照 prepare

`prepare` 是入口方法。它会先检查取消令牌，再判断来源类型。本地来源要求存在本地路径且子目录合法；远程来源要求适配器已通过 `with_remote` 或 `system_remote` 显式启用远程能力。提交解析使用 `git rev-parse --verify <revision>^{commit}`，快照构建使用 `git ls-tree -r -l -z --full-tree`，两者都检查取消令牌和输出上限。

| 输入 | 约束 | 成功输出 | 典型错误 |
|---|---|---|---|
| `source` | 本地路径非空，或远程 URL 非空且不包含用户信息 | 快照句柄 | `InvalidSource`、`Provider` |
| `policy` | 最大文件数和最大字节数非负 | 带策略哈希的快照 | `InvalidPolicy` |
| `cancel` | 可在任意 git 调用前后检查 | 取消时立即返回 | `Cancelled` |

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Access as "GitCliAccess"
participant Runner as "GitRunner"
participant Git as "git 子进程"
Caller->>Access : prepare(source, policy, cancel)
Access->>Access : 检查取消令牌
Access->>Access : 判断本地或远程
Access->>Runner : run(git rev-parse)
Runner->>Git : 执行命令
Git-->>Runner : 退出码与输出
Runner-->>Access : GitCommandOutput
Access->>Runner : run(git ls-tree)
Runner->>Git : 执行命令
Git-->>Runner : 退出码与输出
Runner-->>Access : GitCommandOutput
Access->>Access : 构建快照并返回句柄
```

**图表来源**
- [src/platform/git/git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [src/platform/git/git_access.mbt:191-219](file://src/platform/git/git_access.mbt#L191-L219)
- [src/platform/git/git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [src/platform/git/command.mbt:480-521](file://src/platform/git/command.mbt#L480-L521)

**章节来源**
- [src/platform/git/git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [src/platform/git/git_access.mbt:191-219](file://src/platform/git/git_access.mbt#L191-L219)
- [src/platform/git/git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)

### 清单 manifest

`manifest` 返回一个有界拉取流。内部维护一个游标，每次 `next_batch(limit)` 最多返回 `limit` 条 `FileMetadata`。当游标到达末尾时返回空数组，表示流已耗尽。清单顺序来自快照条目顺序，而快照由 `ls-tree` 生成，因此路径顺序稳定。

| 参数 | 约束 | 行为 |
|---|---|---|
| `snapshot` | 必须是已准备的快照 | 找不到时返回 `SnapshotNotFound` |
| `limit` | 必须大于等于零 | 负值返回 `InvalidArgument` |
| 返回 | 批次数组 | 空数组表示耗尽 |

**章节来源**
- [src/platform/git/git_access.mbt:311-336](file://src/platform/git/git_access.mbt#L311-L336)
- [src/api/spi/git.mbt:320-351](file://src/api/spi/git.mbt#L320-L351)

### 文件读取 read

`read` 先校验 `byte_limit`，再通过快照中的 blob 表查找路径。路径非法返回 `InvalidArgument`，路径不存在或不可用返回 `PathNotFound`。内容通过 `git cat-file blob` 获取，并按 `byte_limit` 截断。若底层输出超过捕获上限，则返回 `Provider` 错误。

| 参数 | 约束 | 成功输出 | 典型错误 |
|---|---|---|---|
| `path` | 必须是合法仓库相对路径 | 对应 blob 内容 | `InvalidArgument`、`PathNotFound` |
| `byte_limit` | 必须大于等于零 | 不超过上限的字节数组 | `InvalidArgument` |
| `truncated` | 源内容大于 `byte_limit` 时为真 | 指示是否截断 | — |

**章节来源**
- [src/platform/git/git_access.mbt:342-389](file://src/platform/git/git_access.mbt#L342-L389)
- [src/api/spi/git.mbt:353-382](file://src/api/spi/git.mbt#L353-L382)

### 差异比较 compare

`compare` 是可选能力。它要求两个快照来自同一个仓库，否则返回 `Provider` 错误。实现调用 `git diff --name-status -z`，并把 NUL 分隔的输出解析为新增、删除和修改路径。重命名报告为旧路径删除和新路径新增，未知状态视为修改。结果排序后返回，但文档明确说明它是候选枚举，清单和指纹才是正确性权威。

| 输入 | 约束 | 成功输出 | 典型错误 |
|---|---|---|---|
| `previous` | 必须是已准备快照 | 候选差异 | `SnapshotNotFound` |
| `current` | 必须是已准备快照 | 候选差异 | `SnapshotNotFound` |
| 仓库一致性 | 两个快照必须来自同一仓库 | 候选差异 | `Provider` |

**章节来源**
- [src/platform/git/diff.mbt:8-60](file://src/platform/git/diff.mbt#L8-L60)
- [src/platform/git/diff.mbt:62-126](file://src/platform/git/diff.mbt#L62-L126)
- [src/api/spi/git.mbt:388-397](file://src/api/spi/git.mbt#L388-L397)

### 变更热区 churn

`churn` 也是可选能力。它先校验时间窗口：不能为空、不能超过 64 个字符、不能包含空白或控制字符。随后调用 `git log --since=<window> --name-only -z --format=`，统计每个变更路径的出现次数，并返回去重后的排序路径集合。

| 参数 | 约束 | 成功输出 | 典型错误 |
|---|---|---|---|
| `snapshot` | 必须是已准备快照 | 热区数据 | `SnapshotNotFound` |
| `window` | 非空、不超过 64 字符、无空白和控制字符 | `ChurnData` | `InvalidArgument` |

**章节来源**
- [src/platform/git/diff.mbt:128-192](file://src/platform/git/diff.mbt#L128-L192)
- [src/platform/git/diff.mbt:194-220](file://src/platform/git/diff.mbt#L194-L220)
- [src/api/spi/git.mbt:399-406](file://src/api/spi/git.mbt#L399-L406)

### 远程准备 prepare_remote

远程路径是一个受控流水线：

1. 校验分支、标签、提交引用，三者最多选一个，且不能包含危险字符。
2. 校验 URL 协议，默认只允许 HTTPS；HTTP 和 `file:` 需要显式开启。
3. 解析缓存根目录，派生每仓库 bare 缓存路径。
4. 分配私有运行目录和临时克隆目录。
5. 探测现有缓存是否为可用的裸仓库。
6. 首次使用 `git clone --bare`，之后使用 `git fetch`。
7. 校验缓存字节数和文件数上限，超限则隔离缓存。
8. 解析目标提交，然后复用共享的 `ls-tree` 快照构建逻辑。

```mermaid
flowchart TD
Revision["选择分支、标签或提交"] --> Url["校验 URL 和协议"]
Url --> CacheRoot["解析缓存根目录"]
CacheRoot --> Slot["分配私有运行目录和临时目录"]
Slot --> Probe{"缓存可用？"}
Probe --> |否| Clone["clone --bare"]
Probe --> |是| Fetch["fetch 增量更新"]
Clone --> Limits["校验缓存上限"]
Fetch --> Limits
Limits --> Resolve["解析提交"]
Resolve --> Snapshot["复用 ls-tree 快照构建"]
```

**图表来源**
- [src/platform/git/remote.mbt:38-95](file://src/platform/git/remote.mbt#L38-L95)
- [src/platform/git/remote.mbt:276-489](file://src/platform/git/remote.mbt#L276-L489)
- [src/platform/git/remote.mbt:495-620](file://src/platform/git/remote.mbt#L495-L620)
- [src/platform/git/remote.mbt:628-792](file://src/platform/git/remote.mbt#L628-L792)

**章节来源**
- [src/platform/git/remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [src/platform/git/remote.mbt:38-95](file://src/platform/git/remote.mbt#L38-L95)
- [src/platform/git/remote.mbt:276-489](file://src/platform/git/remote.mbt#L276-L489)
- [src/platform/git/remote.mbt:495-620](file://src/platform/git/remote.mbt#L495-L620)
- [src/platform/git/remote.mbt:628-792](file://src/platform/git/remote.mbt#L628-L792)

### 命令执行与命令环境

命令执行层封装了程序名、参数、工作目录、环境变量策略和执行上限。生产实现通过原生捕获函数直接执行程序，不使用 shell。本地 plumbing 路径会丢弃整个 `GIT_` 环境变量命名空间，并强制 `GIT_TERMINAL_PROMPT=0`。远程路径进一步丢弃加载器变量、Python 变量、代理变量、TLS 证书变量和 SSH askpass 变量，同时注入系统配置禁用、askpass 路径、代理、CA 和协议白名单。

| 组件 | 作用 | 安全要点 |
|---|---|---|
| `GitCommand` | 描述一次命令调用 | 程序、参数和工作目录禁止控制字符 |
| `GitEnvPolicy` | 控制继承环境变量和覆盖项 | 覆盖项必须合法且长度受限 |
| `GitCommandLimits` | 控制子进程墙钟上限 | 正数时终止整个进程树 |
| `GitRunner` | 同步执行命令 | 不重试、不读时钟 |
| 原生捕获 | 无 shell 执行并捕获输出 | 输出有硬上限，超时标记独立于退出码 |

**章节来源**
- [src/platform/git/command.mbt:22-87](file://src/platform/git/command.mbt#L22-L87)
- [src/platform/git/command.mbt:190-232](file://src/platform/git/command.mbt#L190-L232)
- [src/platform/git/command.mbt:235-323](file://src/platform/git/command.mbt#L235-L323)
- [src/platform/git/command.mbt:356-445](file://src/platform/git/command.mbt#L356-L445)
- [src/platform/git/command.mbt:476-585](file://src/platform/git/command.mbt#L476-L585)
- [src/platform/git/command.mbt:596-733](file://src/platform/git/command.mbt#L596-L733)

### 远程配置与认证

`RemoteGitConfig` 集中管理缓存根、代理、CA 包、`NO_PROXY`、凭据、明文 HTTP、`file:` 协议、命令超时和缓存上限。凭据通过 `RemoteCredential` 构造，用户名和密钥必须为可打印的 token 文本，并通过长度限制防止异常值。凭密只在内存中持有，并通过 askpass 脚本和环境变量传给子进程，绝不进入 URL、命令行参数、缓存键或日志。

| 配置项 | 默认行为 | 安全影响 |
|---|---|---|
| 明文 HTTP | 拒绝 | 需显式开启，并记录警告 |
| `file:` 协议 | 拒绝 | 仅用于离线测试 |
| 命令超时 | 5 分钟 | 防止挂起子进程 |
| 缓存字节上限 | 1 GiB | 超限隔离缓存 |
| 缓存文件上限 | 50 万 | 超限隔离缓存 |
| 凭据 | 无 | 仅通过环境变量注入 |

**章节来源**
- [src/platform/git/remote_config.mbt:15-114](file://src/platform/git/remote_config.mbt#L15-L114)
- [src/platform/git/remote_config.mbt:158-245](file://src/platform/git/remote_config.mbt#L158-L245)
- [src/platform/git/remote_config.mbt:268-556](file://src/platform/git/remote_config.mbt#L268-L556)
- [src/platform/git/remote_config.mbt:570-682](file://src/platform/git/remote_config.mbt#L570-L682)

### 安全与诊断脱敏

安全模块提供 URL 用户信息脱敏和诊断规范化。`redact_userinfo` 只改写 `scheme://` URL 的 authority 部分，SCP 风格引用不会被误伤。`sanitize_diagnostic` 把控制字符替换为空格，并把结果限制在固定长度内，避免日志行被伪造。远程失败消息还会根据配置的密钥列表再次清洗子进程 stderr。

| 函数 | 输入 | 输出 | 用途 |
|---|---|---|---|
| `redact_userinfo` | 可能包含 URL 的文本 | 用户信息被替换为 `***` 的文本 | 防止凭据泄漏到日志 |
| `sanitize_diagnostic` | 可能含控制字符的诊断 | 单行、长度受限的文本 | 防止日志注入 |
| `scrub_secrets` | 子进程输出和已知密钥 | 密钥被替换为 `***` 的文本 | 防御未来 git 版本回显 |

**章节来源**
- [src/platform/git/security.mbt:1-15](file://src/platform/git/security.mbt#L1-L15)
- [src/platform/git/security.mbt:16-55](file://src/platform/git/security.mbt#L16-L55)
- [src/platform/git/security.mbt:75-102](file://src/platform/git/security.mbt#L75-L102)
- [src/platform/git/remote_config.mbt:116-156](file://src/platform/git/remote_config.mbt#L116-L156)

### 测试双实现 FakeGitAccess

`FakeGitAccess` 提供离线、无网络、无随机性的 `GitAccess` 实现。它从模板文件集构建快照，支持预置 `compare` 和 `churn` 输出。每个 `prepare` 产生新的快照 ID，`manifest` 和 `read` 基于内存中的模板数据。它既暴露内在方法供外部测试直接调用，也实现 `GitAccess` trait 以满足泛型绑定。

| 方法 | 行为 |
|---|---|
| `default` | 返回包含 README、源码和文档的小夹具 |
| `make` | 使用自定义文件集和可选差异、热区输出 |
| `prepare` | 构建快照并记录条目 |
| `manifest` | 按索引分批返回元数据 |
| `read` | 按路径查找并支持截断 |
| `compare` | 返回模板差异或 `None` |
| `churn` | 返回模板热区或 `None` |

**章节来源**
- [src/api/spi/fake_git.mbt:1-17](file://src/api/spi/fake_git.mbt#L1-L17)
- [src/api/spi/fake_git.mbt:46-96](file://src/api/spi/fake_git.mbt#L46-L96)
- [src/api/spi/fake_git.mbt:117-156](file://src/api/spi/fake_git.mbt#L117-L156)
- [src/api/spi/fake_git.mbt:168-288](file://src/api/spi/fake_git.mbt#L168-L288)

## 依赖关系分析

`GitAccess` 的实现依赖 SPI 契约、核心模型、平台本地路径服务和原生命令捕获。SPI 层不依赖具体平台；平台层依赖 SPI 和 core/model；测试双实现依赖 SPI 和 core/model。

```mermaid
graph LR
Spi["api:spi"] --> Model["core:model"]
Platform["platform:git"] --> Spi
Platform --> Model
Platform --> Local["platform:local"]
Platform --> Native["原生捕获 stub"]
TestDouble["api:spi/fake_git"] --> Spi
TestDouble --> Model
```

**图表来源**
- [src/api/spi/git.mbt:1-5](file://src/api/spi/git.mbt#L1-L5)
- [src/platform/git/git_access.mbt:1-17](file://src/platform/git/git_access.mbt#L1-L17)
- [src/platform/git/command.mbt:1-17](file://src/platform/git/command.mbt#L1-L17)
- [src/platform/git/remote_config.mbt:1-9](file://src/platform/git/remote_config.mbt#L1-L9)
- [src/api/spi/fake_git.mbt:1-17](file://src/api/spi/fake_git.mbt#L1-L17)

**章节来源**
- [src/api/spi/git.mbt:1-455](file://src/api/spi/git.mbt#L1-L455)
- [src/platform/git/git_access.mbt:1-500](file://src/platform/git/git_access.mbt#L1-L500)
- [src/platform/git/command.mbt:1-733](file://src/platform/git/command.mbt#L1-L733)
- [src/platform/git/remote_config.mbt:1-1031](file://src/platform/git/remote_config.mbt#L1-L1031)
- [src/api/spi/fake_git.mbt:1-390](file://src/api/spi/fake_git.mbt#L1-L390)

## 性能考量

`GitAccess` 的性能特征主要来自三次 git plumbing 调用：

1. `rev-parse` 解析提交。
2. `ls-tree` 生成完整清单。
3. `cat-file blob` 按需读取单个文件。

优化建议如下：

- 优先使用 `manifest` 流式遍历，避免一次性加载全部清单。
- 使用 `byte_limit` 限制大文件读取，避免内存膨胀。
- 对重复提交的远程仓库复用 bare 缓存，减少重复 clone。
- 合理设置 `max_cache_bytes` 和 `max_cache_files`，防止缓存炸弹。
- 将 `command_timeout_ms` 设置为符合网络环境的值，避免长时间挂起。
- 使用 `compare` 和 `churn` 做候选优化，但不要替代清单指纹的正确性检查。
- 在批量处理中复用同一个 `GitCliAccess` 实例，避免重复创建运行时资源。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南

常见错误及其定位方式如下：

| 现象 | 可能原因 | 排查方向 |
|---|---|---|
| `Cancelled` | 取消令牌在 `prepare` 过程中被设置 | 检查上层取消传播和长耗时 git 调用 |
| `InvalidSource` | 远程来源未启用远程适配器，或 URL 非法 | 确认是否使用 `with_remote`，检查协议白名单 |
| `InvalidArgument` | `byte_limit` 为负、路径非法、窗口过长 | 检查调用参数和路径格式 |
| `PathNotFound` | 路径不在快照中或不可用 | 检查 `subdir` 和 `includes` / `exclude` 策略 |
| `SnapshotNotFound` | 句柄已失效或不属于当前实例 | 检查句柄生命周期 |
| `Provider` | git 命令失败、输出超长、UTF-8 解码失败 | 查看脱敏后的诊断消息 |
| 远程网络失败 | DNS、TCP、TLS 或代理问题 | 检查 `RemoteFailure::NetworkUnreachable` |
| 认证失败 | 凭据缺失或无效 | 检查 `RemoteCredential` 和 askpass 环境 |
| 仓库不存在 | 分支、标签或提交不在远端 | 检查 `RepositoryNotFound` |
| 超时 | 子进程超出墙钟上限 | 调整 `command_timeout_ms` |
| 缓存超限 | 字节数或文件数超过配置 | 调整缓存上限或删除损坏缓存 |

远程失败会通过稳定 token 嵌入错误消息，CLI 层可据此映射产品退出码。诊断消息经过 URL 用户信息脱敏、控制字符清洗和长度限制，因此不应直接拼接原始 URL 或凭据。

**章节来源**
- [src/platform/git/git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)
- [src/platform/git/remote.mbt:206-270](file://src/platform/git/remote.mbt#L206-L270)
- [src/platform/git/remote_config.mbt:15-114](file://src/platform/git/remote_config.mbt#L15-L114)
- [src/platform/git/security.mbt:75-102](file://src/platform/git/security.mbt#L75-L102)

## 结论

`GitAccess` 以最小 SPI 契约解耦了仓库访问细节。本地实现通过 plumbing 命令完成快照准备、清单列举和文件读取；远程实现通过严格校验、私有缓存、硬化环境和 askpass 凭据注入保证安全；测试双实现提供确定性行为。`compare` 和 `churn` 作为候选优化，始终服从清单和指纹的正确性权威。

最佳实践包括：

- 始终通过 `Source::make_local` 或 `Source::make_git` 构造来源。
- 始终传入 `InventoryPolicy`，并设置合理的文件数和字节数上限。
- 始终传递取消令牌，并在上层处理 `Cancelled`。
- 远程场景使用 `with_remote` 或 `system_remote`，并通过 `RemoteGitConfig` 显式配置代理、CA、超时和缓存上限。
- 不要信任 `compare` 和 `churn` 的结果，始终以清单和指纹为准。
- 所有诊断输出必须经过脱敏，不得记录 URL 用户信息或凭据。

[本节为总结，不直接分析具体文件]