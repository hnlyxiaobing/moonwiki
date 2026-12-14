# Git 访问适配器

<cite>
**本文引用的文件**   
- [git_access.mbt](file://src/platform/git/git_access.mbt)
- [command.mbt](file://src/platform/git/command.mbt)
- [remote.mbt](file://src/platform/git/remote.mbt)
- [manifest.mbt](file://src/platform/git/manifest.mbt)
- [remote_config.mbt](file://src/platform/git/remote_config.mbt)
- [security.mbt](file://src/platform/git/security.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [关键组件详解](#关键组件详解)
6. [依赖关系分析](#依赖关系分析)
7. [性能考量](#性能考量)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介

Git 访问适配器是 MoonBit Wiki 平台中负责把本地仓库、裸仓库以及远程 Git 仓库转换为内部快照的底层实现。它对外暴露 `GitAccess` SPI，对内通过 `git` 命令的 plumbing 接口完成快照准备、清单流式读取和文件内容读取。

该适配器的设计重点包括：

- **只读与无副作用**：本地路径使用 `rev-parse` 和 `ls-tree`，不检出工作树，不执行钩子或脚本。
- **可注入的命令执行层**：所有 `git` 调用都经过 `GitRunner`，使单元测试可以在离线环境下运行。
- **可选远程能力**：只有显式构建带远程配置的适配器才允许远程 URL；默认适配器拒绝网络。
- **安全边界清晰**：凭据仅通过子进程环境传递，URL userinfo 在诊断信息中被脱敏，错误分类稳定。
- **取消语义明确**：每次外部命令前后都会检查取消令牌，避免长时间阻塞。

## 项目结构

`platform/git` 包围绕“适配器 + 命令执行 + 清单解析 + 远程配置”四个层次组织：

```mermaid
graph TB
A["GitCliAccess<br/>Git 访问适配器"] --> B["GitRunner<br/>命令执行注入点"]
A --> C["Manifest 构建<br/>ls-tree 解析与策略过滤"]
A --> D["远程 prepare<br/>clone / fetch / 缓存校验"]
D --> E["RemoteGitConfig<br/>协议、代理、CA、凭据、超时、缓存上限"]
D --> F["安全工具<br/>URL 脱敏、诊断清洗"]
B --> G["GitCommand<br/>程序、参数、工作目录、环境变量策略、限制"]
B --> H["GitCommandOutput<br/>退出码、标准输出、标准错误、超时标记"]
```

**图表来源**
- [git_access.mbt:19-45](file://src/platform/git/git_access.mbt#L19-L45)
- [command.mbt:235-256](file://src/platform/git/command.mbt#L235-L256)
- [command.mbt:356-372](file://src/platform/git/command.mbt#L356-L372)
- [remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [remote_config.mbt:269-288](file://src/platform/git/remote_config.mbt#L269-L288)
- [security.mbt:1-8](file://src/platform/git/security.mbt#L1-L8)

从职责上看：

| 模块 | 主要职责 | 是否对外暴露 |
|---|---|---|
| `GitCliAccess` | 实现 `GitAccess` SPI，处理本地、裸仓库和远程仓库的快照生命周期 | 是 |
| `GitRunner` | 封装一次同步命令执行，支持生产实现和测试注入 | 否 |
| `GitCommand` | 描述一次命令的程序、参数、工作目录、环境变量策略和执行限制 | 否 |
| `GitCommandOutput` | 描述命令结果，包括退出码、标准输出、标准错误、截断和超时 | 否 |
| Manifest 构建逻辑 | 解析 `ls-tree` 输出，应用库存策略，生成快照和 blob 索引 | 否 |
| 远程逻辑 | 校验 URL、管理裸缓存、执行 clone/fetch、解析引用 | 否 |
| 远程配置 | 管理缓存根、代理、CA、凭据、协议白名单、超时和缓存上限 | 部分 |
| 安全工具 | 脱敏 URL userinfo、清洗诊断文本 | 部分 |

**章节来源**
- [git_access.mbt:19-45](file://src/platform/git/git_access.mbt#L19-L45)
- [command.mbt:235-256](file://src/platform/git/command.mbt#L235-L256)
- [command.mbt:356-372](file://src/platform/git/command.mbt#L356-L372)
- [remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [remote_config.mbt:269-288](file://src/platform/git/remote_config.mbt#L269-L288)
- [security.mbt:1-8](file://src/platform/git/security.mbt#L1-L8)

## 核心组件

### GitCliAccess：Git 访问适配器

`GitCliAccess` 是适配器的主结构体。它保存命令执行器、已准备的快照列表、实例计数器、可选远程配置和诊断警告。

其关键设计点如下：

- **状态通过数组单元共享**：MoonBit 按值传递 `self`，因此可变字段使用单元素数组，保证修改不会丢失。
- **离线优先**：`make` 和 `system` 构造的适配器没有远程配置，遇到远程源直接返回错误。
- **远程可选**：`with_remote` 和 `system_remote` 接受 `RemoteGitConfig`，启用 `clone --bare`、`fetch` 和受控缓存。
- **快照缓存**：`prepared` 保存 `PreparedSnapshot`，包含快照 ID、仓库目录、提交 ID、模型快照和 blob 记录。
- **取消令牌贯穿**：`prepare`、远程路径和快照构建过程中多次检查取消令牌。
- **SPI 转发**：最终通过 `impl @spi.GitAccess for GitCliAccess` 把 `prepare`、`manifest`、`read` 转发到具体方法。

```mermaid
classDiagram
class GitCliAccess {
-runner : GitRunner
-prepared : Array[PreparedSnapshot]
-counter : Array[Int32]
-remote : RemoteGitConfig?
-warnings : Array[String]
-remote_counter : Array[Int32]
+make(runner) GitCliAccess
+system() GitCliAccess
+with_remote(runner, config) GitCliAccess
+system_remote(config) GitCliAccess
+warnings(self) ArrayView[String]
+prepared_count(self) Int32
+snapshot_of(self, handle) Result[Snapshot, SpiError]
+resolved_commit(self, handle) Result[String, SpiError]
+prepare(self, source, policy, cancel) Result[SnapshotHandle, SpiError]
+manifest(self, snapshot) Result[ManifestStream, SpiError]
+read(self, snapshot, path, byte_limit) Result[ReadOutput, SpiError]
}
class PreparedSnapshot {
-id : String
-repo_dir : String
-commit : String
-snapshot : Snapshot
-blobs : Array[BlobRecord]
}
class GitRunner {
-run_fn : Function
+make(run_fn) GitRunner
+run(command) Result[GitCommandOutput, SpiError]
+system() GitRunner
}
class RemoteGitConfig {
-cache_root : String?
-proxy_url : String?
-credential : RemoteCredential?
-allow_insecure_http : Bool
-allow_file_protocol : Bool
-command_timeout_ms : Int32
-max_cache_bytes : Int64
-max_cache_files : Int32
}
GitCliAccess --> GitRunner : "使用"
GitCliAccess --> PreparedSnapshot : "缓存"
GitCliAccess --> RemoteGitConfig : "可选远程配置"
```

**图表来源**
- [git_access.mbt:19-45](file://src/platform/git/git_access.mbt#L19-L45)
- [git_access.mbt:47-89](file://src/platform/git/git_access.mbt#L47-L89)
- [git_access.mbt:91-126](file://src/platform/git/git_access.mbt#L91-L126)
- [git_access.mbt:470-499](file://src/platform/git/git_access.mbt#L470-L499)
- [command.mbt:477-521](file://src/platform/git/command.mbt#L477-L521)
- [remote_config.mbt:269-288](file://src/platform/git/remote_config.mbt#L269-L288)

**章节来源**
- [git_access.mbt:19-45](file://src/platform/git/git_access.mbt#L19-L45)
- [git_access.mbt:47-89](file://src/platform/git/git_access.mbt#L47-L89)
- [git_access.mbt:91-126](file://src/platform/git/git_access.mbt#L91-L126)
- [git_access.mbt:470-499](file://src/platform/git/git_access.mbt#L470-L499)

### GitRunner：命令执行注入模式

`GitRunner` 是适配器与真实 `git` 二进制之间的唯一执行边界。生产实现通过 `GitRunner::system()` 创建，测试可以通过 `GitRunner::make()` 注入脚本化函数。

这种注入带来以下好处：

- **测试隔离**：L0 测试不需要开发者机器上存在真实的 Git 仓库或网络。
- **行为可预测**：测试可以固定退出码、标准输出、标准错误和截断标记。
- **无重试语义**：文档明确要求 runner 不得重试，失败以 `Err` 返回，由上层决定如何分类。
- **无 shell 解释**：生产实现直接执行程序，避免 shell 注入风险。

```mermaid
flowchart TD
Start["调用 GitRunner.run"] --> Build["构造 GitCommand"]
Build --> Validate["验证程序、参数、工作目录和环境策略"]
Validate --> Native["调用原生捕获函数"]
Native --> Decode["解码退出码、标准输出、标准错误、超时标记"]
Decode --> Return["返回 GitCommandOutput"]
```

**图表来源**
- [command.mbt:477-521](file://src/platform/git/command.mbt#L477-L521)
- [command.mbt:596-640](file://src/platform/git/command.mbt#L596-L640)
- [command.mbt:677-722](file://src/platform/git/command.mbt#L677-L722)

**章节来源**
- [command.mbt:477-521](file://src/platform/git/command.mbt#L477-L521)
- [command.mbt:596-640](file://src/platform/git/command.mbt#L596-L640)
- [command.mbt:677-722](file://src/platform/git/command.mbt#L677-L722)

### GitCommand 与 GitCommandOutput：命令描述与结果

`GitCommand` 描述一次命令的全部输入：

- 程序名
- 参数向量
- 工作目录
- 环境变量策略
- 执行限制

`GitCommandOutput` 描述一次命令的结果：

- 退出码
- 标准输出字节
- 标准错误字节
- 标准输出是否被硬限制截断
- 是否因墙钟超时终止

其中 `GitEnvPolicy` 控制哪些继承环境变量被丢弃、哪些强制覆盖。本地路径会丢弃整个 `GIT_` 命名空间并强制关闭终端提示；远程路径还会额外丢弃加载器变量、Python 变量、代理变量、TLS 相关变量和 SSH askpass 变量。

**章节来源**
- [command.mbt:22-38](file://src/platform/git/command.mbt#L22-L38)
- [command.mbt:40-75](file://src/platform/git/command.mbt#L40-L75)
- [command.mbt:90-128](file://src/platform/git/command.mbt#L90-L128)
- [command.mbt:190-232](file://src/platform/git/command.mbt#L190-L232)
- [command.mbt:235-256](file://src/platform/git/command.mbt#L235-L256)
- [command.mbt:356-372](file://src/platform/git/command.mbt#L356-L372)
- [command.mbt:545-585](file://src/platform/git/command.mbt#L545-L585)

### Manifest 构建：快照准备与清单流

Manifest 构建负责把 `git ls-tree` 的输出转换为内部快照。它不引入页面规划或分块等业务规则，只做仓库级数据转换。

核心流程如下：

1. 调用 `git ls-tree -r -l -z --full-tree <commit>`。
2. 按 NUL 分隔符解析每条记录。
3. 过滤子目录范围。
4. 根据模式匹配判断文件是否可纳入快照。
5. 统计候选文件数量和字节数，超过策略上限时报错。
6. 生成 `FileEntry`，并把 OID 作为内容哈希。
7. 生成排序后的快照，并计算清单指纹。

`manifest` 方法则基于已准备好的快照，返回一个分批拉取的清单流。每次调用 `next(limit)` 只推进当前游标，避免一次性加载全部元数据。

```mermaid
flowchart TD
Entry["prepare 进入"] --> Resolve["解析 HEAD 提交"]
Resolve --> LsTree["执行 git ls-tree"]
LsTree --> Parse["解析 NUL 分隔记录"]
Parse --> Filter["过滤子目录"]
Filter --> Classify["分类：符号链接、子模块、策略排除"]
Classify --> Count["统计候选文件和字节数"]
Count --> Policy{"超过策略上限？"}
Policy --> |是| Error["返回 Provider 错误"]
Policy --> |否| Build["构建 FileEntry 和 Snapshot"]
Build --> Store["缓存 PreparedSnapshot"]
Store --> Handle["返回 SnapshotHandle"]
```

**图表来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:221-288](file://src/platform/git/git_access.mbt#L221-L288)
- [manifest.mbt:33-83](file://src/platform/git/manifest.mbt#L33-L83)
- [manifest.mbt:107-199](file://src/platform/git/manifest.mbt#L107-L199)
- [manifest.mbt:211-253](file://src/platform/git/manifest.mbt#L211-L253)
- [manifest.mbt:374-402](file://src/platform/git/manifest.mbt#L374-L402)

**章节来源**
- [manifest.mbt:1-8](file://src/platform/git/manifest.mbt#L1-L8)
- [manifest.mbt:33-83](file://src/platform/git/manifest.mbt#L33-L83)
- [manifest.mbt:107-199](file://src/platform/git/manifest.mbt#L107-L199)
- [manifest.mbt:211-253](file://src/platform/git/manifest.mbt#L211-L253)
- [manifest.mbt:374-402](file://src/platform/git/manifest.mbt#L374-L402)

### read：文件内容读取

`read` 方法用于读取指定路径的文件内容，最多读取 `byte_limit` 字节。

其处理顺序为：

1. 校验 `byte_limit` 非负。
2. 查找已准备的快照。
3. 校验路径是否为合法仓库相对路径。
4. 在 blob 索引中查找路径。
5. 如果路径不在快照中或被策略排除，返回 `PathNotFound`。
6. 通过 `git cat-file blob <oid>` 读取内容。
7. 如果标准输出被硬限制截断且达到捕获上限，返回 `Provider` 错误。
8. 按 `byte_limit` 裁剪内容，并设置 `truncated` 标记。

```mermaid
flowchart TD
Start["read 入口"] --> Limit{"byte_limit >= 0？"}
Limit --> |否| Invalid["返回 InvalidArgument"]
Limit --> |是| Lookup["查找已准备快照"]
Lookup --> Found{"找到快照？"}
Found --> |否| NotFound["返回 SnapshotNotFound"]
Found --> |是| PathParse["解析仓库相对路径"]
PathParse --> Valid{"路径合法？"}
Valid --> |否| ArgError["返回 InvalidArgument"]
Valid --> |是| FindBlob["查找 blob 记录"]
FindBlob --> Eligible{"路径可用？"}
Eligible --> |否| PathMissing["返回 PathNotFound"]
Eligible --> |是| CatFile["执行 git cat-file blob"]
CatFile --> Truncated{"输出被截断？"}
Truncated --> |是| CapError["返回 Provider 错误"]
Truncated --> |否| Slice["按 byte_limit 裁剪内容"]
Slice --> Output["返回 ReadOutput"]
```

**图表来源**
- [git_access.mbt:342-389](file://src/platform/git/git_access.mbt#L342-L389)
- [git_access.mbt:395-417](file://src/platform/git/git_access.mbt#L395-L417)

**章节来源**
- [git_access.mbt:342-389](file://src/platform/git/git_access.mbt#L342-L389)
- [git_access.mbt:395-417](file://src/platform/git/git_access.mbt#L395-L417)

### 远程仓库支持机制

远程路径只在适配器通过 `with_remote` 或 `system_remote` 构建时才启用。否则任何远程源都会被显式拒绝。

远程 prepare 的主要步骤如下：

1. 校验分支、标签、提交三者最多只能设置一个。
2. 校验分支、标签、提交的字符集合，防止选项注入和 `rev-parse` 歧义。
3. 校验 URL 协议白名单。
4. 解析用户缓存目录，派生裸仓库缓存路径。
5. 分配私有运行目录和临时克隆目录。
6. 探测已有缓存是否仍是可用的裸仓库。
7. 不存在或不可用时执行 `git clone --bare`。
8. 存在时执行 `git fetch origin`，更新分支和标签引用。
9. 检查缓存大小和文件数量上限。
10. 解析请求的分支、标签或提交。
11. 复用共享的 `snapshot_from_commit` 构建快照。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Adapter as "GitCliAccess"
participant Remote as "远程逻辑"
participant Runner as "GitRunner"
participant Cache as "用户缓存目录"
Caller->>Adapter : prepare(remote_source, policy, cancel)
Adapter->>Remote : prepare_remote(source, policy, cancel, config)
Remote->>Remote : select_remote_revision
Remote->>Remote : validate_remote_url
Remote->>Cache : resolve cache root and repo path
Remote->>Cache : allocate run slot and temp directory
Remote->>Cache : probe existing bare cache
alt 缓存不可用
Remote->>Runner : git clone --bare
Runner-->>Remote : clone 结果
Remote->>Cache : atomic move to final path
else 缓存可用
Remote->>Runner : git fetch origin
Runner-->>Remote : fetch 结果
end
Remote->>Remote : check cache limits
Remote->>Runner : rev-parse branch/tag/commit
Runner-->>Remote : commit id
Remote->>Adapter : snapshot_from_commit
Adapter-->>Caller : SnapshotHandle
```

**图表来源**
- [remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [remote.mbt:29-95](file://src/platform/git/remote.mbt#L29-L95)
- [remote.mbt:152-204](file://src/platform/git/remote.mbt#L152-L204)
- [remote.mbt:276-317](file://src/platform/git/remote.mbt#L276-L317)
- [remote.mbt:320-349](file://src/platform/git/remote.mbt#L320-L349)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [remote.mbt:495-620](file://src/platform/git/remote.mbt#L495-L620)
- [remote.mbt:626-792](file://src/platform/git/remote.mbt#L626-L792)

**章节来源**
- [remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [remote.mbt:29-95](file://src/platform/git/remote.mbt#L29-L95)
- [remote.mbt:152-204](file://src/platform/git/remote.mbt#L152-L204)
- [remote.mbt:276-317](file://src/platform/git/remote.mbt#L276-L317)
- [remote.mbt:320-349](file://src/platform/git/remote.mbt#L320-L349)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [remote.mbt:495-620](file://src/platform/git/remote.mbt#L495-L620)
- [remote.mbt:626-792](file://src/platform/git/remote.mbt#L626-L792)

### 安全配置与凭据传递

远程安全模型的核心原则是：**凭从不进入 URL、命令行参数、缓存键、日志或错误消息**。

具体实现包括：

- URL 不允许携带 userinfo，必须通过配置中的凭据对象提供。
- HTTPS 是默认允许协议。
- HTTP 需要显式开启，并在每次使用时记录明文传输警告。
- `file:` 协议默认禁用，仅用于离线测试。
- 凭据通过 `GIT_ASKPASS` 和子进程环境变量传递。
- 子进程标准错误中的敏感值会被替换为占位符。
- URL userinfo 会在诊断信息中统一脱敏。
- 诊断文本会被扁平化为单行并限制长度。

```mermaid
flowchart TD
Config["RemoteGitConfig"] --> Protocol["协议白名单"]
Config --> Proxy["代理与 CA"]
Config --> Credential["内存凭据"]
Config --> Limits["超时与缓存上限"]
Protocol --> Validate["validate_remote_url"]
Validate --> AllowHttps["https 默认允许"]
Validate --> AllowHttp["http 需显式允许"]
Validate --> AllowFile["file 需显式允许"]
Credential --> Askpass["GIT_ASKPASS 环境变量"]
Askpass --> Child["git 子进程"]
Child --> Stderr["stderr 可能回显"]
Stderr --> Scrub["scrub_secrets"]
Stderr --> Redact["redact_userinfo"]
```

**图表来源**
- [remote_config.mbt:1-9](file://src/platform/git/remote_config.mbt#L1-L9)
- [remote_config.mbt:116-131](file://src/platform/git/remote_config.mbt#L116-L131)
- [remote_config.mbt:162-212](file://src/platform/git/remote_config.mbt#L162-L212)
- [remote_config.mbt:434-462](file://src/platform/git/remote_config.mbt#L434-L462)
- [remote_config.mbt:570-668](file://src/platform/git/remote_config.mbt#L570-L668)
- [security.mbt:9-55](file://src/platform/git/security.mbt#L9-L55)
- [security.mbt:75-101](file://src/platform/git/security.mbt#L75-L101)

**章节来源**
- [remote_config.mbt:1-9](file://src/platform/git/remote_config.mbt#L1-L9)
- [remote_config.mbt:116-131](file://src/platform/git/remote_config.mbt#L116-L131)
- [remote_config.mbt:162-212](file://src/platform/git/remote_config.mbt#L162-L212)
- [remote_config.mbt:434-462](file://src/platform/git/remote_config.mbt#L434-L462)
- [remote_config.mbt:570-668](file://src/platform/git/remote_config.mbt#L570-L668)
- [security.mbt:9-55](file://src/platform/git/security.mbt#L9-L55)
- [security.mbt:75-101](file://src/platform/git/security.mbt#L75-L101)

## 架构总览

整体架构分为四层：

1. **SPI 层**：`GitAccess` 定义 `prepare`、`manifest`、`read` 等契约。
2. **适配器层**：`GitCliAccess` 实现契约，协调本地路径、远程路径和快照构建。
3. **命令层**：`GitRunner`、`GitCommand`、`GitCommandOutput` 封装命令执行、环境变量策略和执行限制。
4. **数据层**：Manifest 构建负责 `ls-tree` 解析、策略过滤、快照生成和清单指纹。

```mermaid
graph TB
subgraph "SPI 层"
SPI["GitAccess 接口"]
end
subgraph "适配器层"
Access["GitCliAccess"]
Local["本地 prepare"]
Remote["远程 prepare"]
Snapshot["snapshot_from_commit"]
end
subgraph "命令层"
Runner["GitRunner"]
Command["GitCommand"]
Output["GitCommandOutput"]
end
subgraph "数据层"
Manifest["ls-tree 解析"]
Policy["库存策略"]
Model["Snapshot 与 FileEntry"]
end
SPI --> Access
Access --> Local
Access --> Remote
Access --> Snapshot
Local --> Runner
Remote --> Runner
Snapshot --> Runner
Runner --> Command
Runner --> Output
Snapshot --> Manifest
Manifest --> Policy
Manifest --> Model
```

**图表来源**
- [git_access.mbt:1-17](file://src/platform/git/git_access.mbt#L1-L17)
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:221-288](file://src/platform/git/git_access.mbt#L221-L288)
- [command.mbt:1-17](file://src/platform/git/command.mbt#L1-L17)
- [manifest.mbt:1-8](file://src/platform/git/manifest.mbt#L1-L8)

## 关键组件详解

### prepare：快照准备

`prepare` 是适配器最重要的入口。它同时承担本地路径和远程路径的分发职责。

对于本地路径：

1. 检查取消令牌。
2. 如果源是远程，而适配器没有远程配置，返回离线错误。
3. 解析本地仓库路径。
4. 校验子目录是否为合法仓库路径。
5. 校验库存策略模式。
6. 通过 `git rev-parse --verify HEAD^{commit}` 解析提交。
7. 再次检查取消令牌。
8. 调用共享的 `snapshot_from_commit`。

对于远程路径：

1. 校验分支、标签、提交选择。
2. 校验子目录和策略。
3. 校验 URL 协议。
4. 解析缓存根和仓库缓存路径。
5. 分配私有运行目录和临时目录。
6. 探测或克隆裸仓库。
7. 更新现有缓存。
8. 检查缓存上限。
9. 解析目标提交。
10. 复用 `snapshot_from_commit`。

```mermaid
flowchart TD
Start["prepare 入口"] --> Cancel{"已取消？"}
Cancel --> |是| Cancelled["返回 Cancelled"]
Cancel --> |否| IsRemote{"是远程源？"}
IsRemote --> |是| HasRemote{"有远程配置？"}
HasRemote --> |否| Offline["返回离线远程错误"]
HasRemote --> |是| RemotePath["prepare_remote"]
IsRemote --> |否| LocalPath["解析本地仓库路径"]
LocalPath --> Subdir["校验子目录"]
Subdir --> Policy["校验策略模式"]
Policy --> RevParse["解析 HEAD 提交"]
RevParse --> CancelCheck{"已取消？"}
CancelCheck --> |是| Cancelled
CancelCheck --> |否| Shared["snapshot_from_commit"]
RemotePath --> Shared
Shared --> Handle["返回 SnapshotHandle"]
```

**图表来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:190-219](file://src/platform/git/git_access.mbt#L190-L219)
- [git_access.mbt:221-288](file://src/platform/git/git_access.mbt#L221-L288)
- [remote.mbt:626-792](file://src/platform/git/remote.mbt#L626-L792)

**章节来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:190-219](file://src/platform/git/git_access.mbt#L190-L219)
- [git_access.mbt:221-288](file://src/platform/git/git_access.mbt#L221-L288)
- [remote.mbt:626-792](file://src/platform/git/remote.mbt#L626-L792)

### manifest：清单流式读取

`manifest` 方法不一次性返回全部文件元数据，而是返回一个可分批拉取的流。

其内部维护一个游标，每次调用 `next(limit)` 只推进有限数量的条目。这样适合大型仓库，可以避免一次性加载大量元数据。

需要注意：

- 流基于已准备的快照，因此必须先调用 `prepare`。
- 如果快照不存在，返回 `SnapshotNotFound`。
- 元数据来自 `ls-tree` 输出的路径、大小、语言、文件类型和内容 OID。
- 快照已经按路径排序，因此流也是有序输出。

**章节来源**
- [git_access.mbt:311-336](file://src/platform/git/git_access.mbt#L311-L336)
- [manifest.mbt:107-199](file://src/platform/git/manifest.mbt#L107-L199)

### read：文件内容读取

`read` 方法强调最小读取和安全校验。

关键点包括：

- `byte_limit` 必须非负。
- 路径必须通过 `RepoPath` 校验。
- 路径必须在快照中且未被策略排除。
- 内容通过 `git cat-file blob` 获取。
- 输出可能被硬限制截断，此时应视为错误而不是静默截断。
- 返回结果不超过 `byte_limit`，并通过 `truncated` 标记说明原始内容更大。

**章节来源**
- [git_access.mbt:342-389](file://src/platform/git/git_access.mbt#L342-L389)
- [git_access.mbt:395-417](file://src/platform/git/git_access.mbt#L395-L417)

### 取消令牌集成方式

取消令牌通过泛型参数传入，类型约束为 `@spi.CancellationToken`。适配器在多个边界处检查取消状态：

- `prepare` 开始
- `resolve_commit_revision` 之后
- `snapshot_from_commit` 中 `ls-tree` 前后
- 远程 `prepare_remote` 的关键阶段
- 远程缓存检查和提交解析后

这种设计让长时间运行的 `rev-parse`、`ls-tree`、`clone`、`fetch` 都能在下一个检查点响应取消。

**章节来源**
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:221-288](file://src/platform/git/git_access.mbt#L221-L288)
- [remote.mbt:626-792](file://src/platform/git/remote.mbt#L626-L792)

### 适配器使用模式

典型使用模式如下：

1. **离线本地仓库**：使用 `GitCliAccess::system()` 或 `GitCliAccess::make(GitRunner::system())`。
2. **远程仓库**：先构造 `RemoteGitConfig`，再使用 `GitCliAccess::with_remote` 或 `GitCliAccess::system_remote`。
3. **准备快照**：调用 `prepare`，传入源、库存策略和取消令牌。
4. **遍历清单**：调用 `manifest`，循环调用流的 `next`。
5. **读取文件**：调用 `read`，传入快照句柄、路径和字节上限。
6. **观察诊断**：通过 `warnings` 和 `prepared_count` 获取诊断信息。

**章节来源**
- [git_access.mbt:47-89](file://src/platform/git/git_access.mbt#L47-L89)
- [git_access.mbt:91-126](file://src/platform/git/git_access.mbt#L91-L126)
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:311-336](file://src/platform/git/git_access.mbt#L311-L336)
- [git_access.mbt:342-389](file://src/platform/git/git_access.mbt#L342-L389)

## 依赖关系分析

适配器对内部模块的依赖呈现清晰的单向结构：

- `GitCliAccess` 依赖命令执行、清单构建和远程逻辑。
- 远程逻辑依赖远程配置、命令执行和安全工具。
- 清单构建依赖模型类型和库存策略。
- 命令执行依赖原生捕获函数，但不直接依赖文件系统或网络。

```mermaid
graph LR
GitAccess["GitCliAccess"] --> Command["command.mbt"]
GitAccess --> Manifest["manifest.mbt"]
GitAccess --> Remote["remote.mbt"]
Remote --> RemoteConfig["remote_config.mbt"]
Remote --> Security["security.mbt"]
Command --> Native["原生捕获"]
Manifest --> Model["core/model"]
RemoteConfig --> UserDirs["platform/local/UserDirs"]
```

**图表来源**
- [git_access.mbt:1-17](file://src/platform/git/git_access.mbt#L1-L17)
- [command.mbt:1-17](file://src/platform/git/command.mbt#L1-L17)
- [manifest.mbt:1-8](file://src/platform/git/manifest.mbt#L1-L8)
- [remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [remote_config.mbt:1-9](file://src/platform/git/remote_config.mbt#L1-L9)
- [security.mbt:1-8](file://src/platform/git/security.mbt#L1-L8)

**章节来源**
- [git_access.mbt:1-17](file://src/platform/git/git_access.mbt#L1-L17)
- [command.mbt:1-17](file://src/platform/git/command.mbt#L1-L17)
- [manifest.mbt:1-8](file://src/platform/git/manifest.mbt#L1-L8)
- [remote.mbt:1-24](file://src/platform/git/remote.mbt#L1-L24)
- [remote_config.mbt:1-9](file://src/platform/git/remote_config.mbt#L1-L9)
- [security.mbt:1-8](file://src/platform/git/security.mbt#L1-L8)

## 性能考量

Git 访问适配器在性能设计上采取“按需、有界、可观测”的策略。

主要优化点包括：

| 优化点 | 实现方式 | 收益 |
|---|---|---|
| 不检出工作树 | 使用 `rev-parse` 和 `ls-tree` | 避免完整 checkout 开销 |
| 清单分批读取 | `manifest` 返回流，`next` 带 limit | 避免一次性加载全部元数据 |
| 内容按需读取 | `read` 只读取请求路径 | 避免预读整个仓库 |
| 捕获上限 | 标准输出硬限制为 8 MiB | 防止异常输出耗尽内存 |
| 策略提前校验 | 长 glob 模式在命令前拒绝 | 避免昂贵匹配 |
| 缓存裸仓库 | 用户缓存目录 + `rev-parse` 校验 | 重复远程访问更快 |
| 墙钟超时 | 子进程树可被终止 | 防止长时间挂起 |
| 取消令牌 | 每个外部命令前后检查 | 快速响应取消 |
| 快照缓存 | `prepared` 列表 | 同一适配器内重复查询更快 |

需要注意的是，当前 `read` 是一次路径一次 `git cat-file`。未来批量读取方案建议按批启动一次 `git cat-file --batch`，从而把进程数从 O(文件数) 降低到 O(批次数)。

**章节来源**
- [git_access.mbt:1-17](file://src/platform/git/git_access.mbt#L1-L17)
- [git_access.mbt:311-336](file://src/platform/git/git_access.mbt#L311-L336)
- [git_access.mbt:342-389](file://src/platform/git/git_access.mbt#L342-L389)
- [manifest.mbt:10-12](file://src/platform/git/manifest.mbt#L10-L12)
- [manifest.mbt:343-372](file://src/platform/git/manifest.mbt#L343-L372)
- [remote.mbt:357-451](file://src/platform/git/remote.mbt#L357-L451)
- [remote.mbt:453-489](file://src/platform/git/remote.mbt#L453-L489)
- [command.mbt:190-232](file://src/platform/git/command.mbt#L190-L232)

## 故障排查指南

### 常见错误分类

适配器将错误分为几类，便于上层决定退出码和用户提示：

| 错误场景 | 典型错误类型 | 说明 |
|---|---|---|
| 本地适配器收到远程源 | `InvalidSource` | 适配器未启用远程能力 |
| 路径不存在 | `PathNotFound` | 路径不在快照中或被策略排除 |
| 路径非法 | `InvalidArgument` | 绝对路径、驱动器盘符、UNC、反斜杠、`.` 或 `..` 段 |
| 字节上限非法 | `InvalidArgument` | `byte_limit` 小于 0 |
| 快照不存在 | `SnapshotNotFound` | 句柄不属于已准备快照 |
| 命令失败 | `Provider` | `git` 退出码非 0 |
| 输出被截断 | `Provider` | 标准输出超过捕获上限 |
| 远程网络失败 | `remote-network-unreachable` | DNS、TCP、TLS 失败 |
| 认证失败 | `remote-authentication-failed` | 用户名、密码或权限问题 |
| 仓库不存在 | `remote-repository-not-found` | 仓库或引用缺失 |
| 超时 | `remote-timed-out` | 墙钟限制触发 |
| 缓存超限 | `remote-limit-exceeded` | 缓存字节或文件数超限 |
| 协议被拒绝 | `remote-protocol-rejected` | HTTP 或 file 协议未显式允许 |

### 调试建议

1. **确认适配器类型**：如果是远程 URL，必须使用 `with_remote` 或 `system_remote`。
2. **查看警告**：明文 HTTP 或凭据明文传输会通过 `warnings` 报告。
3. **检查策略**：`max_files` 和 `max_bytes` 会导致快照构建失败。
4. **检查 URL**：HTTP 和 `file:` 协议需要显式允许。
5. **检查凭据**：凭据不能出现在 URL 中，必须通过配置传入。
6. **检查超时**：远程命令默认有 5 分钟墙钟限制。
7. **检查缓存**：损坏缓存会被隔离并重新克隆。
8. **检查取消**：长时间操作应在调用方及时取消。

**章节来源**
- [git_access.mbt:181-188](file://src/platform/git/git_access.mbt#L181-L188)
- [git_access.mbt:342-389](file://src/platform/git/git_access.mbt#L342-L389)
- [git_access.mbt:450-464](file://src/platform/git/git_access.mbt#L450-L464)
- [remote_config.mbt:15-38](file://src/platform/git/remote_config.mbt#L15-L38)
- [remote_config.mbt:100-114](file://src/platform/git/remote_config.mbt#L100-L114)
- [remote_config.mbt:434-462](file://src/platform/git/remote_config.mbt#L434-L462)
- [remote_config.mbt:570-668](file://src/platform/git/remote_config.mbt#L570-L668)
- [security.mbt:9-55](file://src/platform/git/security.mbt#L9-L55)
- [security.mbt:75-101](file://src/platform/git/security.mbt#L75-L101)

## 结论

Git 访问适配器通过清晰的职责分层、严格的输入校验、安全的凭据传递和明确的取消语义，实现了本地、裸仓库和远程仓库的统一快照访问。

其核心价值在于：

- **安全性优先**：不执行钩子、不信任环境变量、不打印凭据、不信任 URL userinfo。
- **可测试性优先**：命令执行完全注入，L0 测试无需真实 Git 状态。
- **可观测性优先**：警告、计数、快照 ID、提交 ID 和错误分类都为诊断和上层决策提供依据。
- **性能可控**：清单分批、内容按需、捕获上限、墙钟超时和缓存上限共同防止资源失控。

对于使用者而言，推荐做法是：

- 本地仓库使用系统适配器。
- 远程仓库显式构造远程配置。
- 始终传入取消令牌。
- 使用 `manifest` 流遍历大仓库。
- 使用 `byte_limit` 保护单次读取。
- 根据错误分类决定用户提示和退出码。
- 关注 `warnings` 中的明文 HTTP 和凭据传输告警。