# GitAccess SPI 接口

<cite>
**本文引用的文件**   
- [git.mbt](file://src/api/spi/git.mbt)
- [error.mbt](file://src/api/spi/error.mbt)
- [fake_git.mbt](file://src/api/spi/fake_git.mbt)
- [git_access.mbt](file://src/platform/git/git_access.mbt)
- [command.mbt](file://src/platform/git/command.mbt)
- [manifest.mbt](file://src/platform/git/manifest.mbt)
- [diff.mbt](file://src/platform/git/diff.mbt)
- [fssync.mbt](file://src/platform/git/fssync.mbt)
- [task.md](file://docs/tasks/M1-platform-git-001/task.md)
- [task.md](file://docs/tasks/M1-contract-spi-002/task.md)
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
10. [附录](#附录)

## 简介
本文件系统化说明 GitAccess SPI 接口的设计目标、抽象层次与平台适配实现，覆盖仓库准备、清单枚举、内容读取、差异比较与变更统计等关键能力。重点解释：
- GitAccess trait 的职责边界与原子性、事务性语义
- 分支、标签、提交历史查询的接口约定
- 差异比较与变更检测算法要求
- 自定义实现与测试模拟（FakeGitAccess）
- 错误处理策略与网络异常处理
- 与平台适配层的集成模式

## 项目结构
GitAccess SPI 由两部分组成：
- 契约层：定义 Source、InventoryPolicy、SnapshotHandle、ManifestStream、FileMetadata、ReadOutput、ChangeCandidates、ChurnData、SpiError 以及 GitAccess trait
- 平台适配层：基于本地 git 二进制进行 plumbing 操作，提供 GitCliAccess 实现；并提供 FakeGitAccess 作为离线测试替身

```mermaid
graph TB
subgraph "SPI 契约"
A["GitAccess<br/>trait"]
B["Source / InventoryPolicy<br/>SnapshotHandle / ManifestStream<br/>FileMetadata / ReadOutput"]
C["ChangeCandidates / ChurnData"]
D["SpiError"]
end
subgraph "平台适配"
E["GitCliAccess<br/>prepare / manifest / read"]
F["compare / churn"]
G["命令执行与沙箱<br/>GitRunner / GitCommand / GitEnvPolicy"]
H["清单构建与 glob 匹配<br/>ls-tree 解析 / 指纹"]
I["远程缓存文件系统<br/>fssync"]
end
subgraph "测试替身"
J["FakeGitAccess"]
end
A --> E
A --> F
B --> E
B --> F
C --> F
D --> E
D --> F
G --> E
G --> F
H --> E
I --> E
J --> A
```

图示来源
- [git.mbt:410-454](file://src/api/spi/git.mbt#L410-L454)
- [git_access.mbt:1-18](file://src/platform/git/git_access.mbt#L1-L18)
- [command.mbt:1-17](file://src/platform/git/command.mbt#L1-L17)
- [manifest.mbt:1-12](file://src/platform/git/manifest.mbt#L1-L12)
- [diff.mbt:1-7](file://src/platform/git/diff.mbt#L1-L7)
- [fssync.mbt:1-13](file://src/platform/git/fssync.mbt#L1-L13)
- [fake_git.mbt:1-17](file://src/api/spi/fake_git.mbt#L1-L17)

章节来源
- [git.mbt:1-455](file://src/api/spi/git.mbt#L1-L455)
- [git_access.mbt:1-500](file://src/platform/git/git_access.mbt#L1-L500)
- [command.mbt:1-733](file://src/platform/git/command.mbt#L1-L733)
- [manifest.mbt:1-512](file://src/platform/git/manifest.mbt#L1-L512)
- [diff.mbt:1-260](file://src/platform/git/diff.mbt#L1-L260)
- [fssync.mbt:1-210](file://src/platform/git/fssync.mbt#L1-L210)
- [fake_git.mbt:1-390](file://src/api/spi/fake_git.mbt#L1-L390)

## 核心组件
- GitAccess trait：定义 prepare、manifest、read、compare、churn 五个方法，作为扩展边界；不重试、不读时钟、不自行访问配置
- Source：描述仓库来源（本地路径或远端 URL），支持 branch/tag/commit/subdir 选择
- InventoryPolicy：包含 include/exclude 模式与 max_files/max_bytes 上限
- SnapshotHandle：快照句柄，贯穿 prepare/manifest/read/compare/churn
- ManifestStream：有界拉取流，next_batch(limit) 返回批次
- FileMetadata：包装 core/model.FileEntry，避免重复定义 path/hash/size
- ReadOutput：读取结果，含 content 与 truncated 标记
- ChangeCandidates：候选变更集合（added/removed/modified）
- ChurnData：窗口内变更路径与次数
- SpiError：统一错误类型，包含 Cancelled、InvalidSource、InvalidPolicy、InvalidArgument、PathNotFound、SnapshotNotFound、Provider 等

章节来源
- [git.mbt:11-190](file://src/api/spi/git.mbt#L11-L190)
- [git.mbt:192-257](file://src/api/spi/git.mbt#L192-L257)
- [git.mbt:273-406](file://src/api/spi/git.mbt#L273-L406)
- [git.mbt:409-454](file://src/api/spi/git.mbt#L409-L454)
- [error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 架构总览
GitAccess 是跨包可实现的 SPI（pub(open) trait），平台适配层通过 GitCliAccess 实现；命令执行被注入为 GitRunner，生产环境调用系统 git，测试使用脚本化 runner。清单构建采用 ls-tree plumbing，避免 checkout 与 smudge/hook。差异比较与变更统计分别基于 diff --name-status 与 log --name-only。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant GA as "GitAccess(GitCliAccess)"
participant Runner as "GitRunner"
participant Git as "git 子进程"
participant FS as "本地缓存FS(可选)"
Caller->>GA : prepare(Source, Policy, Token)
GA->>Runner : run(git rev-parse)
Runner->>Git : -C repo rev-parse --verify HEAD^{commit}
Git-->>Runner : commit id
Runner-->>GA : 成功/失败
GA->>Runner : run(git ls-tree -r -l -z)
Runner->>Git : -C repo ls-tree ...
Git-->>Runner : NUL 分隔记录
Runner-->>GA : 输出
GA->>GA : 构建 Snapshot + BlobRecord
GA-->>Caller : SnapshotHandle
Caller->>GA : manifest(SnapshotHandle)
GA-->>Caller : ManifestStream
Caller->>GA : read(SnapshotHandle, path, byte_limit)
GA->>Runner : run(git cat-file blob oid)
Runner->>Git : -C repo cat-file blob <oid>
Git-->>Runner : 字节流
Runner-->>GA : 输出
GA-->>Caller : ReadOutput(content, truncated)
Caller->>GA : compare(prev, current)
GA->>Runner : run(git diff --name-status -z)
Runner->>Git : -C repo diff ...
Git-->>Runner : NUL 分隔状态+路径
Runner-->>GA : 输出
GA-->>Caller : ChangeCandidates?
Caller->>GA : churn(snapshot, window)
GA->>Runner : run(git log --since=window --name-only -z)
Runner->>Git : -C repo log ...
Git-->>Runner : NUL 分隔路径
Runner-->>GA : 输出
GA-->>Caller : ChurnData?
```

图示来源
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [git_access.mbt:313-336](file://src/platform/git/git_access.mbt#L313-L336)
- [git_access.mbt:349-389](file://src/platform/git/git_access.mbt#L349-L389)
- [diff.mbt:15-60](file://src/platform/git/diff.mbt#L15-L60)
- [diff.mbt:135-192](file://src/platform/git/diff.mbt#L135-L192)
- [command.mbt:480-521](file://src/platform/git/command.mbt#L480-L521)

## 详细组件分析

### GitAccess trait 设计目标与抽象层次
- 职责边界：仅暴露仓库快照与内容访问能力；不提供网络克隆、鉴权与重试逻辑
- 原子性与事务性语义：
  - prepare 在内部完成“解析提交 → 列出树对象 → 构建快照”的不可分割流程；取消检查点在每次 git 调用前后
  - manifest 以有序流形式暴露条目，保证消费者按批拉取且不会超过 limit
  - read 严格遵循 byte_limit，截断时设置 truncated=true，绝不返回超出限制的内容
- 分支、标签、提交历史查询：
  - Source 支持 branch/tag/commit 选择；subdir 限定范围
  - churn 基于 --since 窗口统计变更路径与次数
- 差异比较与变更检测：
  - compare 基于 diff --name-status -z，将 R/A/D/C 映射为 added/removed/modified
  - churn 基于 log --name-only -z，统计窗口内变更路径与出现次数

章节来源
- [git.mbt:409-454](file://src/api/spi/git.mbt#L409-L454)
- [git_access.mbt:1-18](file://src/platform/git/git_access.mbt#L1-L18)
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [diff.mbt:1-7](file://src/platform/git/diff.mbt#L1-L7)
- [diff.mbt:15-60](file://src/platform/git/diff.mbt#L15-L60)
- [diff.mbt:135-192](file://src/platform/git/diff.mbt#L135-L192)

### 仓库准备与清单枚举（prepare / manifest）
- prepare 流程：
  - 校验 Source、InventoryPolicy、subdir
  - 通过 rev-parse 解析提交
  - 通过 ls-tree -r -l -z --full-tree 获取对象列表
  - 构建 Snapshot 与 BlobRecord 表，生成 SnapshotHandle
- manifest 流：
  - 基于已构建的 Snapshot.entries 顺序拉取
  - next_batch(limit) 返回最多 limit 条 FileMetadata
- 安全与幂等：
  - 子进程环境过滤 GIT_* 变量，禁止交互式提示
  - 快照 ID 由实例计数器 + commit + policy_hash + subdir 决定，确保确定性

```mermaid
flowchart TD
Start(["进入 prepare"]) --> Validate["校验 Source / Policy / subdir"]
Validate --> Resolve["rev-parse 解析提交"]
Resolve --> CheckCancel{"取消?"}
CheckCancel --> |是| ReturnCancelled["返回 Cancelled"]
CheckCancel --> |否| ListTree["ls-tree -r -l -z --full-tree"]
ListTree --> Parse["解析 NUL 分隔记录"]
Parse --> Build["构建 Snapshot + BlobRecord"]
Build --> Handle["创建 SnapshotHandle"]
Handle --> End(["返回句柄"])
```

图示来源
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [manifest.mbt:34-83](file://src/platform/git/manifest.mbt#L34-L83)
- [manifest.mbt:115-199](file://src/platform/git/manifest.mbt#L115-L199)

章节来源
- [git_access.mbt:141-179](file://src/platform/git/git_access.mbt#L141-L179)
- [git_access.mbt:227-288](file://src/platform/git/git_access.mbt#L227-L288)
- [manifest.mbt:1-12](file://src/platform/git/manifest.mbt#L1-L12)
- [manifest.mbt:34-83](file://src/platform/git/manifest.mbt#L34-L83)
- [manifest.mbt:115-199](file://src/platform/git/manifest.mbt#L115-L199)

### 内容读取（read）
- 输入校验：byte_limit >= 0，path 必须为合法 RepoPath
- 查找 Blob：根据 path 在 BlobRecord 中查找，不存在或 ineligible 返回 PathNotFound
- 读取与截断：cat-file blob 获取字节，若大于 byte_limit 则截断并设置 truncated=true
- 捕获限制：stdout 超过硬上限时返回 Provider 错误

章节来源
- [git_access.mbt:349-389](file://src/platform/git/git_access.mbt#L349-L389)
- [command.mbt:360-467](file://src/platform/git/command.mbt#L360-L467)

### 差异比较（compare）
- 前提：两个快照必须来自同一仓库
- 命令：git diff --name-status -z
- 解析：R 表示重命名（old→new），A/D/C 分别表示新增/删除/修改；未知状态视为修改
- 输出：ChangeCandidates{added, removed, modified}，均为排序后的数组

```mermaid
flowchart TD
S(["compare 入口"]) --> Lookup["查找 prev/current 快照"]
Lookup --> SameRepo{"同一仓库?"}
SameRepo --> |否| ErrRepo["返回 Provider 错误"]
SameRepo --> |是| DiffCmd["git diff --name-status -z"]
DiffCmd --> Parse["解析 NUL 分隔 token"]
Parse --> Classify["分类为 A/D/R/C"]
Classify --> Sort["排序 added/removed/modified"]
Sort --> Out(["返回 ChangeCandidates"])
```

图示来源
- [diff.mbt:15-60](file://src/platform/git/diff.mbt#L15-L60)
- [diff.mbt:67-126](file://src/platform/git/diff.mbt#L67-L126)

章节来源
- [diff.mbt:1-7](file://src/platform/git/diff.mbt#L1-L7)
- [diff.mbt:15-60](file://src/platform/git/diff.mbt#L15-L60)
- [diff.mbt:67-126](file://src/platform/git/diff.mbt#L67-L126)

### 变更统计（churn）
- 窗口校验：非空、无空白与控制字符、长度不超过 64
- 命令：git log --since=<window> --name-only -z --format=
- 统计：change_count 计算窗口内每个变更路径的出现次数；changed_paths 为去重排序后的唯一集合

```mermaid
flowchart TD
S(["churn 入口"]) --> Validate["校验 window"]
Validate --> LogCmd["git log --since=window --name-only -z"]
LogCmd --> Split["按 NUL 切分路径"]
Split --> Count["计数 + 去重"]
Count --> Sort["排序 changed_paths"]
Sort --> Out(["返回 ChurnData"])
```

图示来源
- [diff.mbt:135-192](file://src/platform/git/diff.mbt#L135-L192)
- [diff.mbt:198-220](file://src/platform/git/diff.mbt#L198-L220)

章节来源
- [diff.mbt:135-192](file://src/platform/git/diff.mbt#L135-L192)
- [diff.mbt:198-220](file://src/platform/git/diff.mbt#L198-L220)

### 命令执行与沙箱（GitRunner / GitCommand / GitEnvPolicy）
- GitRunner：同步执行器，生产环境调用系统 git，测试注入脚本化 runner
- GitCommand：封装 program/args/cwd/env/limits，参数与 cwd 均做控制字符/NUL 校验
- GitEnvPolicy：定义要丢弃的环境名前缀与强制覆盖项；远程路径额外丢弃 LD_/DYLD_/PYTHON*/代理/TLS/SSH_ASKPASS 等
- 原生捕获：moonwiki_git_capture 无 shell 执行，带超时终止与输出硬上限

章节来源
- [command.mbt:1-17](file://src/platform/git/command.mbt#L1-L17)
- [command.mbt:22-187](file://src/platform/git/command.mbt#L22-L187)
- [command.mbt:190-232](file://src/platform/git/command.mbt#L190-L232)
- [command.mbt:235-323](file://src/platform/git/command.mbt#L235-L323)
- [command.mbt:480-521](file://src/platform/git/command.mbt#L480-L521)
- [command.mbt:524-585](file://src/platform/git/command.mbt#L524-L585)
- [command.mbt:596-733](file://src/platform/git/command.mbt#L596-L733)

### 清单构建与指纹（manifest_fingerprint / glob 匹配）
- ls-tree 解析：NUL 分隔记录，mode/type/oid/size/path
- 策略过滤：include/exclude glob 匹配，symlink/submodule 不跟随
- 上限约束：max_files/max_bytes 在 eligible 计数阶段即拦截
- 指纹：mh2- 前缀版本化，包含 path/kind/size/content_hash，用于增量标识

```mermaid
flowchart TD
S(["build_snapshot"]) --> Filter["筛选 subdir 内路径"]
Filter --> Classify["classify(mode/policy)"]
Classify --> CapCheck{"超 max_files/max_bytes?"}
CapCheck --> |是| ErrCap["返回 Provider 错误"]
CapCheck --> |否| Entry["构造 FileEntry + BlobRecord"]
Entry --> Hash["计算 manifest_fingerprint"]
Hash --> Snap["构造 Snapshot"]
Snap --> Out(["返回 (blobs, snapshot)"])
```

图示来源
- [manifest.mbt:34-83](file://src/platform/git/manifest.mbt#L34-L83)
- [manifest.mbt:115-199](file://src/platform/git/manifest.mbt#L115-L199)
- [manifest.mbt:213-253](file://src/platform/git/manifest.mbt#L213-L253)
- [manifest.mbt:256-341](file://src/platform/git/manifest.mbt#L256-L341)
- [manifest.mbt:374-402](file://src/platform/git/manifest.mbt#L374-L402)

章节来源
- [manifest.mbt:1-12](file://src/platform/git/manifest.mbt#L1-L12)
- [manifest.mbt:34-83](file://src/platform/git/manifest.mbt#L34-L83)
- [manifest.mbt:115-199](file://src/platform/git/manifest.mbt#L115-L199)
- [manifest.mbt:213-253](file://src/platform/git/manifest.mbt#L213-L253)
- [manifest.mbt:256-341](file://src/platform/git/manifest.mbt#L256-L341)
- [manifest.mbt:374-402](file://src/platform/git/manifest.mbt#L374-L402)

### 远程缓存文件系统（fssync）
- 提供 ensure_dir/remove_tree/rename/write_file/exists/make_private_executable 等同步原语
- 测量目录树（bytes/files），跳过符号链接与重解析点
- 原子 rename 用于将临时缓存移动到最终位置

章节来源
- [fssync.mbt:1-13](file://src/platform/git/fssync.mbt#L1-L13)
- [fssync.mbt:76-156](file://src/platform/git/fssync.mbt#L76-L156)
- [fssync.mbt:158-210](file://src/platform/git/fssync.mbt#L158-L210)

### 测试替身（FakeGitAccess）
- 离线模板文件集，prepare 生成确定性的 SnapshotHandle
- manifest/read/compare/churn 直接操作模板数据
- 默认 fixture 包含 README、源码与文档，预置 compare 与 churn 输出

章节来源
- [fake_git.mbt:1-17](file://src/api/spi/fake_git.mbt#L1-L17)
- [fake_git.mbt:46-96](file://src/api/spi/fake_git.mbt#L46-L96)
- [fake_git.mbt:118-156](file://src/api/spi/fake_git.mbt#L118-L156)
- [fake_git.mbt:169-190](file://src/api/spi/fake_git.mbt#L169-L190)
- [fake_git.mbt:201-242](file://src/api/spi/fake_git.mbt#L201-L242)
- [fake_git.mbt:245-288](file://src/api/spi/fake_git.mbt#L245-L288)

## 依赖关系分析
- SPI 契约与模型：
  - GitAccess 依赖 core:model 的 FileEntry/Snapshot/RepoPath/FileKind/Sensitivity
  - Source/InventoryPolicy 等 DTO 位于 api/spi，供 platform 适配器实现
- 平台适配：
  - GitCliAccess 依赖 command.mbt 的命令执行与沙箱
  - manifest.mbt 负责 ls-tree 解析与策略过滤
  - diff.mbt 负责 compare/churn 解析
  - fssync.mbt 提供远程缓存的文件系统原语

```mermaid
graph LR
SPI["api/spi/git.mbt"] --> Model["core/model"]
Impl["platform/git/git_access.mbt"] --> SPI
Impl --> Cmd["platform/git/command.mbt"]
Impl --> Man["platform/git/manifest.mbt"]
Impl --> Diff["platform/git/diff.mbt"]
Impl --> FS["platform/git/fssync.mbt"]
Test["api/spi/fake_git.mbt"] --> SPI
```

图示来源
- [git.mbt:1-455](file://src/api/spi/git.mbt#L1-L455)
- [git_access.mbt:1-500](file://src/platform/git/git_access.mbt#L1-L500)
- [command.mbt:1-733](file://src/platform/git/command.mbt#L1-L733)
- [manifest.mbt:1-512](file://src/platform/git/manifest.mbt#L1-L512)
- [diff.mbt:1-260](file://src/platform/git/diff.mbt#L1-L260)
- [fssync.mbt:1-210](file://src/platform/git/fssync.mbt#L1-L210)
- [fake_git.mbt:1-390](file://src/api/spi/fake_git.mbt#L1-L390)

章节来源
- [git.mbt:1-455](file://src/api/spi/git.mbt#L1-L455)
- [git_access.mbt:1-500](file://src/platform/git/git_access.mbt#L1-L500)
- [command.mbt:1-733](file://src/platform/git/command.mbt#L1-L733)
- [manifest.mbt:1-512](file://src/platform/git/manifest.mbt#L1-L512)
- [diff.mbt:1-260](file://src/platform/git/diff.mbt#L1-L260)
- [fssync.mbt:1-210](file://src/platform/git/fssync.mbt#L1-L210)
- [fake_git.mbt:1-390](file://src/api/spi/fake_git.mbt#L1-L390)

## 性能考量
- 命令输出硬上限：CAPTURE_LIMIT 防止大输出导致内存膨胀
- Glob 匹配复杂度：memoized 实现 O(pattern_len * path_len)，避免指数回溯
- 清单指纹：mh2- 前缀版本化，字段稳定，便于增量识别
- 子进程超时：GitCommandLimits 支持毫秒级墙钟上限，超时后终止整个进程树
- 环境过滤：丢弃 GIT_* 及远程相关环境变量，减少不必要开销与安全面

章节来源
- [manifest.mbt:10-12](file://src/platform/git/manifest.mbt#L10-L12)
- [manifest.mbt:256-341](file://src/platform/git/manifest.mbt#L256-L341)
- [manifest.mbt:374-402](file://src/platform/git/manifest.mbt#L374-L402)
- [command.mbt:190-232](file://src/platform/git/command.mbt#L190-L232)
- [command.mbt:524-585](file://src/platform/git/command.mbt#L524-L585)

## 故障排查指南
- 常见错误类型：
  - Cancelled：取消传播到各 git 调用边界
  - InvalidSource/InvalidPolicy/InvalidArgument：参数校验失败
  - PathNotFound/SnapshotNotFound：路径或句柄不存在
  - Provider：git 非零退出、输出不可解析、捕获超限等
- 诊断建议：
  - 检查 Source 的 url/local_path/subdir 是否合法
  - 确认 InventoryPolicy 的 includes/exclude 与上限
  - 查看 git 子进程的 stderr 脱敏信息
  - 对 compare/churn 检查窗口与仓库一致性
- 网络异常：
  - 离线适配器显式拒绝远端 Source
  - 远程路径需通过 with_remote/system_remote 启用，凭据仅经环境注入

章节来源
- [error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [git_access.mbt:181-188](file://src/platform/git/git_access.mbt#L181-L188)
- [git_access.mbt:451-464](file://src/platform/git/git_access.mbt#L451-L464)
- [diff.mbt:198-220](file://src/platform/git/diff.mbt#L198-L220)

## 结论
GitAccess SPI 以最小、稳定的契约定义了仓库快照与内容访问能力，平台适配层通过 plumbing 与严格的沙箱实现原子性、可取消与资源受限的执行语义。差异比较与变更统计以候选输出形式提供，最终正确性仍由清单与指纹保障。FakeGitAccess 为离线测试提供了完整的行为模拟，便于上层用例在不依赖真实 git 的状态下验证业务逻辑。

## 附录

### 代码示例路径（自定义实现与测试）
- 自定义 GitAccess 实现：参考 GitCliAccess 的方法签名与错误返回方式
  - 实现路径：[git_access.mbt:470-500](file://src/platform/git/git_access.mbt#L470-L500)
  - 命令执行注入：[command.mbt:480-521](file://src/platform/git/command.mbt#L480-L521)
- 测试中使用 FakeGitAccess：
  - 默认夹具与 make：[fake_git.mbt:57-96](file://src/api/spi/fake_git.mbt#L57-L96)
  - prepare/manifest/read/compare/churn 的 trait impl：[fake_git.mbt:159-288](file://src/api/spi/fake_git.mbt#L159-L288)

章节来源
- [git_access.mbt:470-500](file://src/platform/git/git_access.mbt#L470-L500)
- [command.mbt:480-521](file://src/platform/git/command.mbt#L480-L521)
- [fake_git.mbt:57-96](file://src/api/spi/fake_git.mbt#L57-L96)
- [fake_git.mbt:159-288](file://src/api/spi/fake_git.mbt#L159-L288)

### 任务与契约修订背景
- M1-platform-git-001：实现 GitAccess 本地/bare 快照、plumbing 与 diff/churn，错误映射到 SpiError，取消传播，不自行重试
- M1-contract-spi-002：将五类 SPI trait 改为 pub(open) trait，以支持跨包适配器实现

章节来源
- [task.md:32-67](file://docs/tasks/M1-platform-git-001/task.md#L32-L67)
- [task.md:83-133](file://docs/tasks/M1-platform-git-001/task.md#L83-L133)
- [task.md:29-55](file://docs/tasks/M1-contract-spi-002/task.md#L29-L55)
- [task.md:64-88](file://docs/tasks/M1-contract-spi-002/task.md#L64-L88)