# Git 批量操作优化

<cite>
**本文引用的文件**
- [README.md](file://README.md)
- [系统架构设计](file://docs/system-architecture.md)
- [src/platform/git/bulk.mbt](file://src/platform/git/bulk.mbt)
- [src/platform/git/bulk_test.mbt](file://src/platform/git/bulk_test.mbt)
- [src/platform/git/bulk_wbtest.mbt](file://src/platform/git/bulk_wbtest.mbt)
- [src/platform/git/bulk_real_wbtest.mbt](file://src/platform/git/bulk_real_wbtest.mbt)
- [src/platform/git/c0_git_text_wbtest.mbt](file://src/platform/git/c0_git_text_wbtest.mbt)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能特征与优化效果](#性能特征与优化效果)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 引言

MoonWiki 的目标是把 Git 仓库转换为可提交、可评审、可增量更新的 Markdown Wiki，并以“证据可核对”作为核心契约。Git 快照读取是生成流程的输入起点：清单枚举、内容切块、BM25 索引和页面上下文打包都依赖从 Git blob 中按路径读取源码或文档内容。

当仓库包含大量小文件时，逐文件调用 `git cat-file blob` 会产生大量子进程启动、参数构造、标准输入输出解析和状态同步开销。G-BULK 通过 `git cat-file --batch` 预取、每快照内存缓存、严格帧校验与安全降级，把这一路径从“每次读一个文件”升级为“按预算批量拉取”，从而显著降低大仓库索引与生成的冷启动成本。

本文件聚焦 Git 批量读取优化，说明其设计目标、数据流、边界条件、失败回退方式以及测试如何保证字节级等价性。

## 项目结构

Git 批量读取能力位于平台适配区的 Git 实现中，属于 MoonWiki 三层依赖模型中的平台层。它不直接依赖应用用例、CLI 或 Session 业务逻辑，而是通过 Git 访问接口参与快照准备与文件读取流程。

```mermaid
graph TB
A["应用用例<br/>generate / update / index"] --> B["Git 访问抽象"]
B --> C["本地 Git 快照<br/>清单与 Blob 记录"]
C --> D["批量预取模块<br/>cat-file --batch"]
D --> E["每快照内存缓存<br/>OID → 原始字节"]
C --> F["单文件读取路径<br/>cat-file blob"]
E --> G["统一读取输出<br/>截断语义一致"]
F --> G
```

**图表来源**
- [src/platform/git/bulk.mbt:1-450](file://src/platform/git/bulk.mbt#L1-L450)
- [src/platform/git/c0_git_text_wbtest.mbt:1-75](file://src/platform/git/c0_git_text_wbtest.mbt#L1-L75)

**章节来源**
- [README.md:23-65](file://README.md#L23-L65)
- [系统架构设计:124-201](file://docs/system-architecture.md#L124-L201)

## 核心组件

G-BULK 的核心由五个部分组成：

| 组件 | 职责 | 关键约束 |
|---|---|---|
| 批量计划收集器 | 从已准备快照中筛选 eligible、未缓存、OID 合法且大小受控的 blob，并按顺序分组 | 保持 manifest 顺序；去重；跳过超大 blob |
| 请求封装器 | 把 OID 列表编码为 `<oid>\n` 行，写入标准输入 | 不以命令行参数传递 OID |
| 批量命令执行器 | 调用 `git -C <repo> cat-file --batch`，带超时限制 | 单次批处理最多 30 秒 |
| 响应解析器 | 严格按帧格式校验 oid、type、size 和内容长度 | 任何缺失、多余、截断或不匹配都会拒绝整批 |
| 每快照内存缓存 | 以 verified OID 为键保存原始字节，并维护字节预算 | 单快照最多 64 MiB；超预算后标记 full 并停止插入 |

这些组件共同保证：批量路径更快，但不会引入不可信字节；一旦协议异常、超时、退出码非零或捕获输出被截断，就关闭该快照的批量能力，退回逐文件路径。

**章节来源**
- [src/platform/git/bulk.mbt:1-450](file://src/platform/git/bulk.mbt#L1-L450)

## 架构总览

G-BULK 不是独立服务，也不是持久化缓存。它是 Git 快照读取路径上的可选加速层，并在失败时自动退化。

```mermaid
flowchart TD
Start["开始读取快照中的文件"] --> CheckCache["检查每快照内存缓存"]
CheckCache --> CacheHit{"命中缓存?"}
CacheHit --> |是| ReturnCached["返回缓存字节<br/>按 byte_limit 截断"]
CacheHit --> |否| CheckBatch["检查批量是否可用"]
CheckBatch --> BatchDisabled{"批量已禁用?"}
BatchDisabled --> |是| PerFile["走单文件 cat-file blob"]
BatchDisabled --> |否| Prefetch["按预算批量预取"]
Prefetch --> RunBatch["执行 git cat-file --batch"]
RunBatch --> BatchOk{"退出码为零<br/>未超时且未截断?"}
BatchOk --> |否| DisableBatch["禁用该快照批量"]
DisableBatch --> PerFile
BatchOk --> Parse["严格解析帧"]
Parse --> ParseOk{"所有帧匹配?"}
ParseOk --> |否| DisableBatch
ParseOk --> Store["按 OID 存入内存缓存"]
Store --> ReadFromCache["再次从缓存读取"]
ReadFromCache --> ReturnCached
PerFile --> CachePerFile["单文件结果也进入缓存"]
CachePerFile --> ReturnCached
ReturnCached --> End["返回统一读取输出"]
```

**图表来源**
- [src/platform/git/bulk.mbt:186-450](file://src/platform/git/bulk.mbt#L186-L450)

## 详细组件分析

### 批量常量与预算

批量路径使用一组显式常量控制行为，避免运行时动态猜测：

| 常量 | 含义 | 影响 |
|---|---|---|
| `BATCH_MAX_BLOB_BYTES` | 单个 blob 最大 2 MiB | 更大文件直接进入单文件路径 |
| `BATCH_MAX_RAW_BYTES` | 单批原始内容最大 4 MiB | 为 `--batch` 头部和换行留出空间，低于原生 8 MiB 捕获上限 |
| `BATCH_MAX_BLOBS` | 单批最多 256 个 OID | 控制命令输入规模 |
| `BATCH_TIMEOUT_MS` | 单批最多 30 秒 | 超时即禁用该快照批量 |
| `BLOB_CACHE_MAX_BYTES` | 每快照内存缓存最多 64 MiB | 超出后标记 full，后续读取回退 |

这些常量使批量路径在吞吐、内存、命令长度和子进程生命周期之间取得平衡。

**章节来源**
- [src/platform/git/bulk.mbt:12-34](file://src/platform/git/bulk.mbt#L12-L34)

### 批量计划收集

`collect_batch_plan` 遍历已准备快照中的 blob 记录，只选择满足以下条件的条目：

1. 处于 eligible 集合。
2. size 非负且不大于 2 MiB。
3. OID 是合法的 40 位或 64 位十六进制字符串。
4. 尚未出现在当前批次中。
5. 尚未存在于内存缓存。

收集过程保持 manifest 顺序，并在达到 OID 数量或原始字节预算时切分批次。重复 OID 会被忽略，因此同一 blob 不会被重复请求。

```mermaid
flowchart TD
Begin["遍历快照 blob 列表"] --> Filter["过滤 eligible、大小、OID、缓存"]
Filter --> Seen{"OID 已见?"}
Seen --> |是| Skip["跳过"]
Seen --> |否| Add["加入当前批次"]
Add --> Budget{"达到 OID 数或原始字节预算?"}
Budget --> |是| Split["提交当前批次"]
Budget --> |否| Next["继续添加"]
Split --> Next
Next --> More{"还有 blob?"}
More --> |是| Filter
More --> |否| Final["提交剩余批次"]
```

**图表来源**
- [src/platform/git/bulk.mbt:186-224](file://src/platform/git/bulk.mbt#L186-L224)

### 批量命令执行

批量请求以 UTF-8 编码的标准输入发送，而不是放入命令行参数。命令固定为 `git -C <repo> cat-file --batch`，并通过 Git 命令限制设置 30 秒超时。

这种设计避免长 OID 列表污染 argv，同时让 Git 一次性接收多个对象请求。

**章节来源**
- [src/platform/git/bulk.mbt:226-255](file://src/platform/git/bulk.mbt#L226-L255)

### 响应解析与安全性

`parse_batch_response` 对 `git cat-file --batch` 的输出做严格解析。每一帧必须满足：

- 一行包含 `<oid> blob <size>`。
- oid 与请求顺序一致。
- type 必须是 `blob`。
- size 是非负十进制整数，且不超过 Int32 范围。
- 内容长度与 size 完全一致。
- 内容后紧跟换行。
- 输出末尾没有多余字节。

任何一帧缺失、类型错误、size 不一致、截断或尾部残留都会导致整个批次解析失败。此时批量能力被禁用，但已经成功验证并缓存的内容仍然有效。

```mermaid
flowchart TD
Input["批量 stdout"] --> Line["定位行尾"]
Line --> Header["解析 oid、type、size"]
Header --> TypeCheck{"type 是 blob?"}
TypeCheck --> |否| Reject["拒绝整批"]
TypeCheck --> SizeCheck{"size 合法?"}
SizeCheck --> |否| Reject
SizeCheck --> Content["定位内容区"]
Content --> LengthCheck{"长度等于 size?"}
LengthCheck --> |否| Reject
LengthCheck --> Trailing{"内容后是换行?"}
Trailing --> |否| Reject
Trailing --> Accept["接受该帧"]
Accept --> More{"还有请求?"}
More --> |是| Line
More --> |否| AllOK["全部帧匹配"]
```

**图表来源**
- [src/platform/git/bulk.mbt:300-381](file://src/platform/git/bulk.mbt#L300-L381)

### 预取与缓存写入

`prefetch_blobs` 负责协调批量预取。它会先检查批量是否已被禁用或缓存是否已满，再依次执行每个批次。每个批次成功后才把对应 blob 写入每快照内存缓存。

如果某次执行失败、超时、输出被截断或解析失败，代码会立即禁用该快照的批量能力，并停止后续批次。这样做的目的是防止部分成功状态误导后续读取。

**章节来源**
- [src/platform/git/bulk.mbt:383-431](file://src/platform/git/bulk.mbt#L383-L431)

### 统一读取输出

无论数据来源是批量缓存还是单文件路径，最终都会经过 `cached_read_output`。它根据 manifest 中的 blob size 和传入的 `byte_limit` 计算是否截断，并返回统一的读取输出。

这保证了两种路径在截断语义上保持一致，不会因为底层实现不同而改变上层切块、索引或校验逻辑。

**章节来源**
- [src/platform/git/bulk.mbt:433-450](file://src/platform/git/bulk.mbt#L433-L450)

### 类关系与数据结构

```mermaid
classDiagram
class BlobCacheData {
+entries
+total_bytes
+batch_disabled
+full
}
class BlobCache {
+data
}
class BatchOid {
+oid
+size
}
class BatchBlob {
+oid
+content
}
class GitCliAccess {
+runner
+prefetch_blobs()
}
BlobCache --> BlobCacheData : "持有"
GitCliAccess --> BlobCache : "共享每快照缓存"
GitCliAccess --> BatchOid : "构建请求"
GitCliAccess --> BatchBlob : "解析响应"
```

**图表来源**
- [src/platform/git/bulk.mbt:36-65](file://src/platform/git/bulk.mbt#L36-L65)
- [src/platform/git/bulk.mbt:38-48](file://src/platform/git/bulk.mbt#L38-L48)
- [src/platform/git/bulk.mbt:388-431](file://src/platform/git/bulk.mbt#L388-L431)

## 依赖关系分析

G-BULK 的依赖方向清晰：

- 它依赖 Git 命令运行器和 Git 命令限制。
- 它依赖已准备的快照结构，包括 repo_dir、blobs 列表和每快照缓存。
- 它不依赖模型、Session、CLI 或应用用例。
- 它通过返回值和副作用影响 Git 读取路径，但不直接修改工作区或 state。

```mermaid
graph LR
A["Git 命令运行器"] --> B["批量预取模块"]
C["Git 命令限制"] --> B
D["已准备快照<br/>blobs 与缓存"] --> B
B --> E["每快照内存缓存"]
B --> F["统一读取输出"]
```

**图表来源**
- [src/platform/git/bulk.mbt:226-255](file://src/platform/git/bulk.mbt#L226-L255)
- [src/platform/git/bulk.mbt:388-450](file://src/platform/git/bulk_mbt#L388-L450)

**章节来源**
- [src/platform/git/bulk.mbt:1-450](file://src/platform/git/bulk.mbt#L1-L450)

## 性能特征与优化效果

G-BULK 的性能收益主要来自三个方面：

1. **减少子进程启动次数。** 原本每个文件一次 `git cat-file blob`，现在可以合并为若干次 `git cat-file --batch`。
2. **减少参数构造与标准输入输出解析次数。** OID 列表通过 stdin 发送，响应按帧解析。
3. **复用已验证内容。** 同一 snapshot 内重复读取相同 OID 不再重新调用 Git。

README 中记录的基准表明，G-BULK 落地后，400 个混合文件的 `index rebuild` 从约 79–81 秒下降到约 0.9–1.1 秒。这是针对索引重建场景的实测对比，不代表所有命令、所有仓库规模或所有模型调用路径都有相同倍数提升。

需要注意的关键点：

- 批量路径是可选加速，不是唯一路径。
- 协议异常、超时、退出码非零、输出截断都会禁用该快照的批量能力。
- 超大 blob 始终走单文件路径。
- 内存缓存有 64 MiB 硬预算，超出后不再插入新条目。
- 缓存只在进程内存中存在，不落盘，也不携带凭据。

**章节来源**
- [README.md:275](file://README.md#L275)
- [src/platform/git/bulk.mbt:12-34](file://src/platform/git/bulk.mbt#L12-L34)
- [src/platform/git/bulk.mbt:107-150](file://src/platform/git/bulk.mbt#L107-L150)

## 故障排查指南

### 批量被静默禁用

如果日志或测试显示批量未被使用，常见原因包括：

| 现象 | 可能原因 | 处理方式 |
|---|---|---|
| 仍出现大量 `cat-file blob` | 批量已被禁用 | 检查上一次批量是否失败、超时或被截断 |
| 超大文件不走批量 | 超过 2 MiB | 这是预期行为，应走单文件路径 |
| 非十六进制 OID 不走批量 | OID 不合法 | 由清单提供，不应进入批量计划 |
| 缓存已满 | 单快照累计超过 64 MiB | 后续读取回退到单文件路径 |
| 解析失败 | 帧格式、size 或尾部不匹配 | 整批被拒绝，但已缓存内容仍有效 |

排查时应优先确认：

1. 快照是否首次读取。
2. 是否存在协议异常或超时。
3. 是否已达到缓存预算。
4. 单文件路径是否仍能正确读取。
5. 读取结果是否与预期字节一致。

### 字节一致性验证

批量路径必须与单文件路径产生相同的读取输出，包括截断行为。测试覆盖了：

- 正常批量帧。
- 超大 blob 回退。
- 重复 OID。
- 非十六进制 OID。
- 退出码、超时、输出截断。
- 真实 Git 仓库中的文本、JSON、Markdown、二进制等混合内容。

若怀疑批量路径破坏兼容性，应重点复现：

- 空内容。
- NUL 字节。
- `\r\n` 与 `\n`。
- 恰好等于 `byte_limit` 的大小。
- 略大于 `byte_limit` 的大小。
- 同一 OID 多次读取。

**章节来源**
- [src/platform/git/bulk_test.mbt:314-366](file://src/platform/git/bulk_test.mbt#L314-L366)
- [src/platform/git/bulk_wbtest.mbt:269-320](file://src/platform/git/bulk_wbtest.mbt#L269-L320)
- [src/platform/git/bulk_real_wbtest.mbt:44-88](file://src/platform/git/bulk_real_wbtest.mbt#L44-L88)
- [src/platform/git/c0_git_text_wbtest.mbt:1-75](file://src/platform/git/c0_git_text_wbtest.mbt#L1-L75)

## 结论

G-BULK 是 MoonWiki Git 快照读取路径上的安全加速层。它通过 `git cat-file --batch` 批量预取、严格帧校验、每快照内存缓存和安全降级，把大量小文件的读取成本从“逐进程”降为“按预算批处理”。

其核心价值不是追求无限吞吐，而是在不牺牲安全性和字节等价性的前提下降低冷启动成本。任何协议异常、超时、退出码错误或输出截断都会立即关闭该快照的批量能力，并退回已验证的单文件路径。

对于仓库规模较大、eligible 文件较多、索引重建频繁的场景，G-BULK 能带来显著改善；对于协议不稳定、网络受限、快照损坏或超大 blob 较多的场景，它也能保证稳定退化，而不返回未经验证的数据。