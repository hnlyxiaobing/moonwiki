# EmbeddingProvider SPI 接口

<cite>
**本文引用的文件**
- [embedding.mbt](file://src/api/spi/embedding.mbt)
- [fake_embedding.mbt](file://src/api/spi/fake_embedding.mbt)
- [embedding.mbt](file://src/platform/embedding/embedding.mbt)
- [bm25.mbt](file://src/core/retrieval/bm25.mbt)
- [chunk.mbt](file://src/core/retrieval/chunk.mbt)
- [token.mbt](file://src/core/retrieval/token.mbt)
- [system-architecture.md](file://docs/system-architecture.md)
- [M1-contract-spi-002\task.md](file://docs/tasks/M1-contract-spi-002/task.md)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与批量处理](#性能与批量处理)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 引言

`EmbeddingProvider` 是 MoonWiki 搜索索引构建中的扩展边界。它把“如何把文本变成向量”这一平台相关能力，从应用用例和检索算法中解耦出来：上层只负责构造批量请求、检查取消令牌、消费响应，而具体模型、网络、重试策略和降级决策由 `platform/**` 适配器或测试替身实现。

该接口的关键设计目标是：

- 明确嵌入能力的声明式契约，包括最大批次大小、向量维度上限和是否支持归一化。
- 用强校验的数据类型约束空内容、空批次、维度不一致等错误，而不是返回静默成功。
- 通过泛型取消令牌让调用方控制长时间 HTTP 调用的可取消性。
- 为 BM25 提供明确的降级路径：嵌入失败不得伪装成混合索引，只能由上层决定回退。
- 通过 `RecordingEmbeddingProvider` 和 `ReplayEmbeddingProvider` 支持离线回放、录制和确定性测试。

当前系统默认使用 BM25 作为检索基础；嵌入能力属于可扩展的 v0.2 能力，嵌入失败时应显式降级，而不是掩盖错误。

**章节来源**
- [embedding.mbt:1-17](file://src/api/spi/embedding.mbt#L1-L17)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [embedding.mbt:1-17](file://src/platform/embedding/embedding.mbt#L1-L17)
- [system-architecture.md:139-158](file://docs/system-architecture.md#L139-L158)
- [system-architecture.md:535-542](file://docs/system-architecture.md#L535-L542)

## 项目结构

`EmbeddingProvider` 涉及三个层次：

| 层次 | 职责 | 主要文件 |
|---|---|---|
| SPI 契约层 | 定义 DTO、能力声明、批处理数据和 trait 可见性 | `src/api/spi/embedding.mbt` |
| 测试替身层 | 提供录制、回放和取消行为，用于 L0/L1 离线测试 | `src/api/spi/fake_embedding.mbt` |
| 平台适配器层 | 将 OpenAI 兼容 `/embeddings` 协议映射到 SPI | `src/platform/embedding/embedding.mbt` |
| 检索协作层 | BM25 索引、分词、切块和降级语义 | `src/core/retrieval/bm25.mbt`、`chunk.mbt`、`token.mbt` |

```mermaid
graph TB
SPI["SPI 契约<br/>EmbeddingProvider"]
Fake["测试替身<br/>Recording / Replay"]
Adapter["平台适配器<br/>OpenAI 兼容嵌入"]
BM25["BM25 检索<br/>倒排索引"]
Chunk["文档切块<br/>Chunk"]
Token["分词策略<br/>TokenPolicy"]
Fake --> SPI
Adapter --> SPI
SPI --> BM25
BM25 --> Chunk
BM25 --> Token
```

**图表来源**
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [fake_embedding.mbt:1-15](file://src/api/spi/fake_embedding.mbt#L1-L15)
- [embedding.mbt:47-64](file://src/platform/embedding/embedding.mbt#L47-L64)
- [bm25.mbt:147-154](file://src/core/retrieval/bm25.mbt#L147-L154)
- [chunk.mbt:67-79](file://src/core/retrieval/chunk.mbt#L67-L79)
- [token.mbt:46-52](file://src/core/retrieval/token.mbt#L46-L52)

**章节来源**
- [embedding.mbt:1-291](file://src/api/spi/embedding.mbt#L1-L291)
- [fake_embedding.mbt:1-216](file://src/api/spi/fake_embedding.mbt#L1-L216)
- [embedding.mbt:1-582](file://src/platform/embedding/embedding.mbt#L1-L582)
- [bm25.mbt:1-436](file://src/core/retrieval/bm25.mbt#L1-L436)
- [chunk.mbt:1-324](file://src/core/retrieval/chunk.mbt#L1-L324)
- [token.mbt:1-254](file://src/core/retrieval/token.mbt#L1-L254)

## 核心组件

### EmbeddingCapabilities：能力声明

`EmbeddingCapabilities` 是一个纯数据对象，描述嵌入提供者能做什么，不携带任何不变量：

| 字段 | 含义 | 使用位置 |
|---|---|---|
| `max_batch_size` | 单次 `embed` 允许的最大条目数 | 适配器拒绝超出限制 |
| `max_dimensions` | 支持的向量维度上限 | 可选维度校验 |
| `supports_normalization` | 是否声明支持向量归一化 | 下游消费者判断是否需要额外处理 |

该结构没有方法，也不隐藏状态，因此可以安全地在 SPI、配置、缓存键和测试夹具之间传递。

**章节来源**
- [embedding.mbt:10-17](file://src/api/spi/embedding.mbt#L10-L17)

### EmbeddingItem：规范化内容项

`EmbeddingItem` 表示一个待嵌入的内容单元。其构造函数会先对输入做 `trim()`，再要求结果非空；空内容返回 `InvalidArgument`。

这意味着：

- 调用方不应传入空白字符串。
- 内容在构造时已经规范化，避免下游重复 trim。
- 空内容不是静默忽略，而是立即失败。

**章节来源**
- [embedding.mbt:19-40](file://src/api/spi/embedding.mbt#L19-L40)

### EmbeddingBatch：批处理请求

`EmbeddingBatch` 是嵌入调用的核心请求对象，包含：

| 字段 | 说明 |
|---|---|
| `request_id` | 请求标识，不能为空 |
| `model` | 模型名称，不能为空 |
| `revision` | 可选模型版本 |
| `dimensions` | 可选目标维度，若存在必须大于等于 1 |
| `items` | 内容项数组 |

构造时会校验 `request_id`、`model` 和 `dimensions`，但不会立即检查 `items` 是否为空；空批次会在 `embed` 阶段被明确拒绝。

`fingerprint()` 生成确定性指纹，用于回放匹配和缓存身份。它包含模型、可选 revision、可选 dimensions 以及所有内容的顺序，但不包含时钟或随机值。

**章节来源**
- [embedding.mbt:42-126](file://src/api/spi/embedding.mbt#L42-L126)

### EmbeddingVector：向量与维度约束

`EmbeddingVector` 保存浮点值数组和可选维度：

- 如果 `dimension` 为 `Some(d)`，则必须等于 `values.length()`，否则返回 `DimensionMismatch`。
- 如果 `dimension` 为 `None`，表示维度未知，但不能伪造为 0。
- `values()` 返回只读视图，避免外部修改内部数组。

这种设计让“维度未知”和“维度不一致”成为两种不同错误，便于上层区分协议问题、实现问题和配置问题。

**章节来源**
- [embedding.mbt:132-173](file://src/api/spi/embedding.mbt#L132-L173)

### EmbeddingResponse：批量响应与一致性校验

`EmbeddingResponse` 包含：

- `request_id`
- `model`
- `vectors`
- `usage`
- `usage_estimated`

构造时会执行以下校验：

1. `request_id` 和 `model` 不能为空。
2. 所有已知维度的向量必须一致；未知维度不参与比较。
3. `usage` 和 `usage_estimated` 始终存在。

这保证了上层消费响应时无需处理“部分向量有维度、部分没有”的不确定状态。

**章节来源**
- [embedding.mbt:175-259](file://src/api/spi/embedding.mbt#L175-L259)

### EmbeddingProvider：trait 设计与可见性

`EmbeddingProvider` 暴露两个方法：

| 方法 | 语义 |
|---|---|
| `capabilities()` | 声明当前 provider 或模型的能力 |
| `embed(batch, cancel)` | 嵌入一个批次，可能返回 `SpiError` |

关键设计要点：

- trait 使用 `pub(open) trait`，使 `platform/**` 包可以实现它，同时保持方法签名和语义不变。
- `embed` 没有内置重试逻辑；重试策略由 `app/runner` 根据 `SpiError` 分类决定。
- `embed` 必须检查取消令牌；已取消的请求应返回 `Cancelled`，而不是返回虚假响应。
- 空批次应返回 `EmptyBatch`，而不是空成功。

**章节来源**
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [M1-contract-spi-002\task.md:31-42](file://docs/tasks/M1-contract-spi-002/task.md#L31-L42)

## 架构总览

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Provider as "EmbeddingProvider"
participant Adapter as "EmbeddingProviderImpl"
participant Transport as "HTTP 传输"
participant Response as "EmbeddingResponse"
Caller->>Provider : embed(batch, cancel)
Provider->>Adapter : 分发到具体实现
Adapter->>Adapter : 检查取消令牌
Adapter->>Adapter : 校验空批次和批次大小
Adapter->>Adapter : 校验维度限制
Adapter->>Transport : POST /embeddings
Transport-->>Adapter : HttpResponse
Adapter->>Adapter : 解析 JSON 并校验向量维度
Adapter->>Response : 构造 EmbeddingResponse
Response-->>Caller : vectors + usage
```

**图表来源**
- [embedding.mbt:118-125](file://src/platform/embedding/embedding.mbt#L118-L125)
- [embedding.mbt:129-221](file://src/platform/embedding/embedding.mbt#L129-L221)
- [embedding.mbt:303-440](file://src/platform/embedding/embedding.mbt#L303-L440)

整体流程如下：

1. 调用方构造 `EmbeddingBatch`，其中每个 `EmbeddingItem` 已经是规范化后的非空内容。
2. `embed` 首先检查取消令牌。
3. 适配器校验空批次、批次大小、维度上限。
4. 构建 HTTP 请求，并在发送前再次检查取消。
5. 网络失败映射为 `SpiError::Provider` 或 `SpiError::Cancelled`。
6. 成功响应按协议严格解析，维度不一致返回 `DimensionMismatch`。
7. 上层根据错误决定是否降级到 BM25。

**章节来源**
- [embedding.mbt:129-221](file://src/platform/embedding/embedding.mbt#L129-L221)
- [embedding.mbt:303-501](file://src/platform/embedding/embedding.mbt#L303-L501)

## 详细组件分析

### EmbeddingProviderImpl：OpenAI 兼容适配器

`EmbeddingProviderImpl` 是 `EmbeddingProvider` 的具体实现，负责：

- 将 `EmbeddingBatch` 映射为 OpenAI 兼容的 `/embeddings` 请求。
- 只在 `config.supports_dimensions` 且请求携带 `dimensions` 时才发送维度字段。
- 保证每次 `embed` 只有一次 HTTP 尝试。
- 不自行降级到 BM25。
- 不记录 API key。
- 在多个关键点检查取消令牌。

```mermaid
flowchart TD
Start["进入 embed"] --> CancelCheck["检查取消令牌"]
CancelCheck --> EmptyCheck{"批次为空？"}
EmptyCheck --> |是| EmptyErr["返回 EmptyBatch"]
EmptyCheck --> |否| SizeCheck{"超过 max_batch_size？"}
SizeCheck --> |是| SizeErr["返回 InvalidArgument"]
SizeCheck --> DimCheck{"维度超过 max_dimensions？"}
DimCheck --> |是| DimErr["返回 InvalidArgument"]
DimCheck --> BuildReq["构建 HTTP 请求"]
BuildReq --> Send["发送一次 HTTP"]
Send --> Status{"HTTP 成功？"}
Status --> |否| ProviderErr["返回 Provider 错误"]
Status --> |是| Parse["解析 data 数组"]
Parse --> Sort["按 index 排序"]
Sort --> Validate["校验向量长度和维度"]
Validate --> Usage["解析 usage"]
Usage --> Response["构造 EmbeddingResponse"]
```

**图表来源**
- [embedding.mbt:129-221](file://src/platform/embedding/embedding.mbt#L129-L221)
- [embedding.mbt:303-440](file://src/platform/embedding/embedding.mbt#L303-L440)
- [embedding.mbt:449-501](file://src/platform/embedding/embedding.mbt#L449-L501)

#### 请求映射规则

| 规则 | 行为 |
|---|---|
| URL | 去除末尾斜杠后拼接 `/embeddings` |
| 方法 | `POST` |
| `input` | 始终为数组，即使只有一个条目 |
| `model` | 来自 `batch.model()` |
| `dimensions` | 仅在配置允许且请求携带时发送 |
| 鉴权 | API key 放入 `Authorization` 头，不写入日志或错误详情 |

#### 响应映射规则

| 规则 | 行为 |
|---|---|
| `data` | 必须是数组，长度必须等于批次条目数 |
| `embedding` | 必须是数字数组，不能为空 |
| `index` | 可选；缺失时使用数组位置 |
| 排序 | 按 `index` 排序后再构造向量 |
| 维度 | 所有向量长度必须一致；若请求了维度，则必须匹配 |
| `usage` | 缺失或不一致时标记 `usage_estimated = true` |

**章节来源**
- [embedding.mbt:1-38](file://src/platform/embedding/embedding.mbt#L1-L38)
- [embedding.mbt:242-287](file://src/platform/embedding/embedding.mbt#L242-L287)
- [embedding.mbt:303-440](file://src/platform/embedding/embedding.mbt#L303-L440)
- [embedding.mbt:449-559](file://src/platform/embedding/embedding.mbt#L449-L559)

### RecordingEmbeddingProvider：录制替身

`RecordingEmbeddingProvider` 适合需要验证调用顺序、参数和取消行为的测试：

- 构造时声明 `EmbeddingCapabilities` 和一组预置响应。
- 每次 `embed` 记录实际收到的 `EmbeddingBatch`。
- 按顺序消费脚本响应。
- 脚本耗尽时返回 `ScriptExhausted`。
- 空批次返回 `EmptyBatch`。
- 已取消请求返回 `Cancelled`。

它同时提供 `pub fn` 和 `impl EmbeddingProvider`，因此测试可以直接调用方法，也可以通过 trait bound 注入。

**章节来源**
- [fake_embedding.mbt:1-15](file://src/api/spi/fake_embedding.mbt#L1-L15)
- [fake_embedding.mbt:21-111](file://src/api/spi/fake_embedding.mbt#L21-L111)

### ReplayEmbeddingProvider：回放替身

`ReplayEmbeddingProvider` 适合基于固定请求身份的确定性回放：

- 通过 `add(key, response)` 注册响应。
- `key` 通常是 `request_id` 或 `EmbeddingBatch::fingerprint()`。
- 查找顺序是先 `request_id`，再 `fingerprint()`。
- 同一响应只能消费一次，重复消费返回 `ReplayConsumed`。
- 找不到匹配时返回 `ReplayMiss`。
- 空批次返回 `EmptyBatch`。
- 已取消请求返回 `Cancelled`。

```mermaid
flowchart TD
Start["replay.embed"] --> Cancel{"已取消？"}
Cancel --> |是| Cancelled["返回 Cancelled"]
Cancel --> |否| Empty{"批次为空？"}
Empty --> |是| EmptyErr["返回 EmptyBatch"]
Empty --> |否| FindId["按 request_id 查找"]
FindId --> FoundId{"找到？"}
FoundId --> |是| CheckUsed{"已消费？"}
FoundId --> |否| FindFp["按 fingerprint 查找"]
FindFp --> FoundFp{"找到？"}
FoundFp --> |否| Miss["返回 ReplayMiss"]
FoundFp --> |是| CheckUsed
CheckUsed --> |是| Consumed["返回 ReplayConsumed"]
CheckUsed --> |否| Return["返回响应并标记已消费"]
```

**图表来源**
- [fake_embedding.mbt:117-203](file://src/api/spi/fake_embedding.mbt#L117-L203)

**章节来源**
- [fake_embedding.mbt:117-216](file://src/api/spi/fake_embedding.mbt#L117-L216)

### 与 BM25 的协作模式

BM25 是当前的默认检索算法，嵌入适配器并不替代它，而是与其并列：

- BM25 基于 `Chunk` 和 `Token` 构建倒排索引。
- 嵌入适配器基于 `EmbeddingBatch` 生成向量。
- 嵌入失败时，系统应降级为 BM25，而不是返回混合索引。
- 混合检索的合并策略由上层决定，当前代码重点在于保证嵌入错误可分类。

```mermaid
graph LR
Chunks["Chunk 列表"] --> BM25Index["BM25Index"]
Tokens["Token 策略"] --> BM25Index
BM25Index --> Search["BM25 搜索"]
Batch["EmbeddingBatch"] --> Embedding["EmbeddingProvider"]
Embedding --> Vectors["EmbeddingResponse"]
Vectors --> Hybrid["可选混合检索"]
Embedding --> |失败| Fallback["降级为 BM25"]
Fallback --> Search
```

**图表来源**
- [bm25.mbt:147-154](file://src/core/retrieval/bm25.mbt#L147-L154)
- [bm25.mbt:288-348](file://src/core/retrieval/bm25.mbt#L288-L348)
- [embedding.mbt:1-17](file://src/platform/embedding/embedding.mbt#L1-L17)
- [system-architecture.md:535-542](file://docs/system-architecture.md#L535-L542)

**章节来源**
- [bm25.mbt:1-436](file://src/core/retrieval/bm25.mbt#L1-L436)
- [embedding.mbt:1-17](file://src/platform/embedding/embedding.mbt#L1-L17)
- [system-architecture.md:535-542](file://docs/system-architecture.md#L535-L542)

## 依赖关系分析

```mermaid
classDiagram
class EmbeddingCapabilities {
+Int32 max_batch_size
+Int32 max_dimensions
+Bool supports_normalization
}
class EmbeddingItem {
+String content
+make(content) Result
+content() String
}
class EmbeddingBatch {
+String request_id
+String model
+String? revision
+Int32? dimensions
+Array items
+make(...) Result
+fingerprint() String
}
class EmbeddingVector {
+Array values
+Int32? dimension
+make(values, dimension) Result
+values() ArrayView
+dimension() Int32?
}
class EmbeddingResponse {
+String request_id
+String model
+Array vectors
+Usage usage
+Bool usage_estimated
+make(...) Result
}
class EmbeddingProvider {
<<trait>>
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result
}
class RecordingEmbeddingProvider {
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result
}
class ReplayEmbeddingProvider {
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result
}
class EmbeddingProviderImpl {
-EmbeddingConfig config
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result
}
EmbeddingBatch --> EmbeddingItem : "包含"
EmbeddingResponse --> EmbeddingVector : "包含"
EmbeddingProvider <|.. RecordingEmbeddingProvider : "实现"
EmbeddingProvider <|.. ReplayEmbeddingProvider : "实现"
EmbeddingProvider <|.. EmbeddingProviderImpl : "实现"
```

**图表来源**
- [embedding.mbt:10-17](file://src/api/spi/embedding.mbt#L10-L17)
- [embedding.mbt:19-40](file://src/api/spi/embedding.mbt#L19-L40)
- [embedding.mbt:42-126](file://src/api/spi/embedding.mbt#L42-L126)
- [embedding.mbt:132-173](file://src/api/spi/embedding.mbt#L132-L173)
- [embedding.mbt:175-259](file://src/api/spi/embedding.mbt#L175-L259)
- [embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)
- [fake_embedding.mbt:21-111](file://src/api/spi/fake_embedding.mbt#L21-L111)
- [fake_embedding.mbt:117-203](file://src/api/spi/fake_embedding.mbt#L117-L203)
- [embedding.mbt:47-64](file://src/platform/embedding/embedding.mbt#L47-L64)

### 直接依赖

- `EmbeddingBatch` 依赖 `EmbeddingItem`。
- `EmbeddingResponse` 依赖 `EmbeddingVector`。
- `EmbeddingProvider` 是所有 provider 实现的公共抽象。
- `platform/embedding` 依赖 `api/spi` 和 `local` HTTP 客户端。
- `api/spi` 不依赖 `platform`，从而保持契约稳定。

### 间接依赖

- 上层用例依赖 `Session` 和 `RunControl`。
- 测试依赖 `RecordingEmbeddingProvider` 和 `ReplayEmbeddingProvider`。
- 降级路径依赖 BM25 索引和分词策略。

**章节来源**
- [embedding.mbt:1-291](file://src/api/spi/embedding.mbt#L1-L291)
- [fake_embedding.mbt:1-216](file://src/api/spi/fake_embedding.mbt#L1-L216)
- [embedding.mbt:1-582](file://src/platform/embedding/embedding.mbt#L1-L582)

## 性能与批量处理

### 批量处理约束

| 约束 | 说明 |
|---|---|
| 空批次 | 不允许静默成功，必须返回 `EmptyBatch` |
| `max_batch_size` | 超出时返回 `InvalidArgument`，不得截断 |
| `max_dimensions` | 超出时返回 `InvalidArgument` |
| 向量维度 | 所有已知维度必须一致 |
| 响应长度 | `data` 长度必须等于批次条目数 |
| 取消令牌 | 构建请求前、发送前、接收后都要检查 |

### 性能建议

1. **优先使用批量**：单个条目也应放在批次中，以减少 HTTP 往返。
2. **不要绕过 `max_batch_size`**：适配器不会自动拆分，调用方应主动分批。
3. **复用 `EmbeddingBatch` 构造逻辑**：避免手动拼接导致 `request_id`、`model` 或 `dimensions` 不一致。
4. **利用 `fingerprint()` 做缓存键**：它是确定性指纹，不含时间戳或随机值。
5. **尊重 `usage_estimated`**：当 provider 未返回完整用量时，估算费用仍应计入预算。
6. **失败后立即降级**：不要在持续失败的嵌入调用上浪费更多预算。
7. **结合 BM25 做兜底**：嵌入失败时保留 BM25 搜索结果，而不是返回空结果。

### 与 BM25 的性能权衡

BM25 不需要网络调用，适合快速召回；嵌入可以提供语义相似度，但受模型延迟、配额和网络稳定性影响。最佳实践是：

- 冷启动和增量重建优先保证 BM25 可用。
- 嵌入失败时明确记录降级原因。
- 混合检索只有在嵌入成功且向量维度一致时才启用。
- 成本上限应同时覆盖模型生成和嵌入调用。

**章节来源**
- [embedding.mbt:42-126](file://src/api/spi/embedding.mbt#L42-L126)
- [embedding.mbt:175-259](file://src/api/spi/embedding.mbt#L175-L259)
- [embedding.mbt:129-221](file://src/platform/embedding/embedding.mbt#L129-L221)
- [embedding.mbt:303-501](file://src/platform/embedding/embedding.mbt#L303-L501)
- [system-architecture.md:535-542](file://docs/system-architecture.md#L535-L542)

## 故障排查指南

### 常见错误及处理方式

| 错误 | 触发条件 | 推荐处理 |
|---|---|---|
| `InvalidArgument` | `request_id`、`model` 为空，或 `dimensions < 1` | 检查批次构造参数 |
| `EmptyBatch` | `items` 长度为 0 | 检查上游分块逻辑 |
| `DimensionMismatch` | 向量维度与值长度不一致，或已知维度不一致 | 检查 provider 返回和 `dimensions` 配置 |
| `Cancelled` | 取消令牌已设置 | 停止新任务并释放预算预留 |
| `ScriptExhausted` | 录制替身的脚本响应已用完 | 检查测试脚本数量 |
| `ReplayMiss` | 回放替身找不到 `request_id` 或 `fingerprint` | 检查注册键 |
| `ReplayConsumed` | 同一回放响应被重复消费 | 检查测试调用顺序 |
| `Provider` | HTTP 非成功状态或协议解析失败 | 查看分类、状态码和重试策略 |

### 调试步骤

1. 打印 `EmbeddingBatch::fingerprint()`，确认请求是否稳定。
2. 检查 `EmbeddingCapabilities.max_batch_size` 与实际批次大小。
3. 检查 `EmbeddingBatch::dimensions()` 是否与 provider 配置一致。
4. 检查 `EmbeddingResponse::usage_estimated()`，确认用量是否可信。
5. 如果是回放测试，确认 `ReplayEmbeddingProvider::add()` 使用的 key。
6. 如果是录制测试，检查 `recorded_batches()` 和 `scripted_remaining()`。
7. 如果是真实 adapter，检查 HTTP 状态码、`Retry-After` 和 provider 消息。

### 与 BM25 的降级检查

如果嵌入失败，应确认：

- BM25 索引是否已构建。
- 查询是否仍能命中 `chunks.jsonl`。
- 报告是否显示 `index_mode=bm25`。
- 错误是否被正确分类，而不是被静默吞掉。

**章节来源**
- [embedding.mbt:55-77](file://src/api/spi/embedding.mbt#L55-L77)
- [embedding.mbt:141-161](file://src/api/spi/embedding.mbt#L141-L161)
- [embedding.mbt:188-207](file://src/api/spi/embedding.mbt#L188-L207)
- [fake_embedding.mbt:82-111](file://src/api/spi/fake_embedding.mbt#L82-L111)
- [fake_embedding.mbt:169-203](file://src/api/spi/fake_embedding.mbt#L169-L203)
- [embedding.mbt:224-234](file://src/platform/embedding/embedding.mbt#L224-L234)
- [embedding.mbt:290-299](file://src/platform/embedding/embedding.mbt#L290-L299)

## 结论

`EmbeddingProvider` 的核心价值在于把嵌入实现从业务逻辑中剥离，同时用强类型和显式错误保证嵌入过程可预测、可测试、可降级。

实现自定义 provider 时应遵循以下原则：

1. 通过 `capabilities()` 如实声明批次大小、维度上限和归一化支持。
2. 在 `embed` 中先检查取消令牌，再校验空批次和容量限制。
3. 不静默截断批次，不返回空成功。
4. 保证所有已知向量维度一致。
5. 将网络失败映射为 `SpiError`，不自行降级到 BM25。
6. 在测试中使用 `RecordingEmbeddingProvider` 验证调用顺序，使用 `ReplayEmbeddingProvider` 验证请求身份。
7. 将嵌入视为可选增强能力，BM25 仍是可靠的默认检索基础。

这样，嵌入能力可以在不影响 BM25 正确性的前提下逐步演进，同时保持成本、取消、重试和降级行为清晰可控。