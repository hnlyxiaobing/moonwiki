# EmbeddingProvider 接口

<cite>
**本文引用的文件**   
- [src/api/spi/embedding.mbt](file://src/api/spi/embedding.mbt)
- [src/platform/embedding/config.mbt](file://src/platform/embedding/config.mbt)
- [src/platform/embedding/embedding.mbt](file://src/platform/embedding/embedding.mbt)
- [src/api/spi/fake_embedding.mbt](file://src/api/spi/fake_embedding.mbt)
- [src/api/spi/model.mbt](file://src/api/spi/model.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与批量处理](#性能与批量处理)
8. [错误处理与故障排查](#错误处理与故障排查)
9. [嵌入质量评估、缓存与扩展指南](#嵌入质量评估缓存与扩展指南)
10. [结论](#结论)

## 简介

`EmbeddingProvider` 是 MoonWiki 中“文本嵌入服务提供商”的扩展边界。它把上层检索、索引和会话逻辑与具体向量模型实现解耦：调用方只构造 `EmbeddingBatch`，接收 `EmbeddingResponse`，并通过 `EmbeddingCapabilities` 了解批大小、维度上限和是否支持归一化等能力。

该接口的关键契约包括：

- **输入文本处理规则**：每个 `EmbeddingItem` 在构造时会被裁剪空白；空内容会返回 `InvalidArgument`。
- **批量请求规范**：`EmbeddingBatch` 携带 `request_id`、`model`、可选 `revision`、可选 `dimensions` 和若干 `EmbeddingItem`；空批次不是静默成功，而是明确失败。
- **输出向量格式**：`EmbeddingVector` 包含浮点数组和可选维度；当维度已知时必须等于值数组长度。
- **响应一致性**：`EmbeddingResponse` 中的向量数量必须等于请求项数；所有已知维度的向量必须一致。
- **使用量字段**：`usage` 和 `usage_estimated` 始终存在，用于预算、估算和可观测性。
- **取消语义**：`embed` 方法接受取消令牌；被取消时应返回 `Cancelled`，而不是伪造响应。

本接口通过 `pub(open)` trait 暴露给 `platform/**` 适配器实现，同时提供 `RecordingEmbeddingProvider` 和 `ReplayEmbeddingProvider` 作为离线测试替身。

## 项目结构

与 `EmbeddingProvider` 直接相关的代码分布在 SPI 定义层、平台适配层和测试替身层：

```mermaid
graph TB
spi["SPI 定义<br/>EmbeddingProvider 接口"]
config["平台配置<br/>EmbeddingConfig"]
impl["OpenAI 兼容适配器<br/>EmbeddingProviderImpl"]
fake["测试替身<br/>Recording / Replay"]
usage["共享使用量模型<br/>Usage"]
spi --> impl
spi --> fake
config --> impl
impl --> usage
```

**图表来源**
- [src/api/spi/embedding.mbt:281-291](file://src/api/spi/embedding.mbt#L281-L291)
- [src/platform/embedding/config.mbt:27-33](file://src/platform/embedding/config.mbt#L27-L33)
- [src/platform/embedding/embedding.mbt:58-64](file://src/platform/embedding/embedding.mbt#L58-L64)
- [src/api/spi/fake_embedding.mbt:23-28](file://src/api/spi/fake_embedding.mbt#L23-L28)
- [src/api/spi/model.mbt:73-94](file://src/api/spi/model.mbt#L73-L94)

**本节来源**
- [src/api/spi/embedding.mbt:1-292](file://src/api/spi/embedding.mbt#L1-L292)
- [src/platform/embedding/config.mbt:1-178](file://src/platform/embedding/config.mbt#L1-L178)
- [src/platform/embedding/embedding.mbt:1-582](file://src/platform/embedding/embedding.mbt#L1-L582)
- [src/api/spi/fake_embedding.mbt:1-216](file://src/api/spi/fake_embedding.mbt#L1-L216)
- [src/api/spi/model.mbt:73-94](file://src/api/spi/model.mbt#L73-L94)

## 核心组件

### EmbeddingProvider 接口

`EmbeddingProvider` 是一个 `pub(open)` trait，只暴露两个方法：

| 成员 | 作用 | 关键约束 |
|---|---|---|
| `capabilities` | 声明当前提供者或模型的嵌入能力 | 返回 `EmbeddingCapabilities` |
| `embed` | 对单个 `EmbeddingBatch` 执行一次嵌入 | 不重试；取消时返回 `Cancelled`；空批次返回 `EmptyBatch` |

接口注释明确指出：没有隐藏的重试策略，也没有静默降级。失败应通过 `Result` 返回，由上层决定重试、回退到 BM25 或其他应用层策略。

**本节来源**
- [src/api/spi/embedding.mbt:273-291](file://src/api/spi/embedding.mbt#L273-L291)

### EmbeddingCapabilities

`EmbeddingCapabilities` 是纯数据对象，描述提供者限制：

| 字段 | 含义 | 说明 |
|---|---|---|
| `max_batch_size` | 最大批大小 | 小于 1 的配置会在构建配置时被拒绝 |
| `max_dimensions` | 最大维度 | `0` 表示“未声明上限”，正整数表示显式限制 |
| `supports_normalization` | 是否支持归一化 | 当前为能力声明字段 |

**本节来源**
- [src/api/spi/embedding.mbt:10-17](file://src/api/spi/embedding.mbt#L10-L17)
- [src/platform/embedding/config.mbt:149-162](file://src/platform/embedding/config.mbt#L149-L162)

### EmbeddingItem

`EmbeddingItem` 表示一个待嵌入的内容项：

- 构造时会先裁剪空白。
- 裁剪后为空字符串会返回 `InvalidArgument`。
- 对外只暴露 `content()`，保证调用方看到的是规范化后的非空内容。

**本节来源**
- [src/api/spi/embedding.mbt:19-40](file://src/api/spi/embedding.mbt#L19-L40)

### EmbeddingBatch

`EmbeddingBatch` 是一次嵌入请求：

| 字段 | 类型 | 规则 |
|---|---|---|
| `request_id` | `String` | 不能为空 |
| `model` | `String` | 不能为空 |
| `revision` | `String?` | 可选版本标识 |
| `dimensions` | `Int32?` | 可选；若设置则必须大于等于 1 |
| `items` | `Array[EmbeddingItem]` | 可为空集合，但 `embed` 会拒绝空批次 |

此外，`fingerprint()` 生成确定性指纹，用于回放匹配和请求级去重。

**本节来源**
- [src/api/spi/embedding.mbt:42-126](file://src/api/spi/embedding.mbt#L42-L126)

### EmbeddingVector

`EmbeddingVector` 表示一个嵌入向量：

- `values` 是 `Array[Double]`。
- `dimension` 是可选维度；当已知时，必须等于 `values.length()`。
- 未知维度用 `None` 表示，不会伪造为 0。

**本节来源**
- [src/api/spi/embedding.mbt:132-173](file://src/api/spi/embedding.mbt#L132-L173)

### EmbeddingResponse

`EmbeddingResponse` 是一次批量嵌入的结果：

| 字段 | 含义 |
|---|---|
| `request_id` | 请求标识 |
| `model` | 实际使用的模型名 |
| `vectors` | 与请求项数一致的向量数组 |
| `usage` | 输入、输出、总计 token 使用量 |
| `usage_estimated` | 使用量是否为保守估计 |

构造时会校验：`request_id` 和 `model` 非空；所有已知维度的向量必须一致。

**本节来源**
- [src/api/spi/embedding.mbt:175-259](file://src/api/spi/embedding.mbt#L175-L259)

### Usage

`Usage` 是 SPI 层共享的使用量模型，包含 `input_tokens`、`output_tokens` 和 `total_tokens`。嵌入适配器会把 OpenAI 兼容响应中的 `prompt_tokens` 和 `total_tokens` 映射为 `Usage`，并在缺失或不一致时使用保守估计。

**本节来源**
- [src/api/spi/model.mbt:73-94](file://src/api/spi/model.mbt#L73-L94)
- [src/platform/embedding/embedding.mbt:503-559](file://src/platform/embedding/embedding.mbt#L503-L559)

## 架构总览

`EmbeddingProvider` 位于 SPI 层，平台适配器实现该接口，并通过 HTTP 与 OpenAI 兼容的 `/embeddings` 端点交互。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Provider as "EmbeddingProvider"
participant Adapter as "EmbeddingProviderImpl"
participant Config as "EmbeddingConfig"
participant Http as "本地 HTTP 客户端"
participant Endpoint as "嵌入端点"
Caller->>Provider : "embed(batch, cancel)"
Provider->>Adapter : "调用 embed"
Adapter->>Config : "读取 capabilities"
Adapter->>Adapter : "校验取消、空批次、批大小、维度"
Adapter->>Http : "POST /embeddings"
Http-->>Adapter : "HTTP 响应"
Adapter->>Adapter : "解析 data、embedding、usage"
Adapter-->>Caller : "EmbeddingResponse 或 SpiError"
```

**图表来源**
- [src/platform/embedding/embedding.mbt:118-221](file://src/platform/embedding/embedding.mbt#L118-L221)
- [src/platform/embedding/config.mbt:27-33](file://src/platform/embedding/config.mbt#L27-L33)

## 详细组件分析

### EmbeddingProviderImpl：OpenAI 兼容适配器

`EmbeddingProviderImpl` 是 `EmbeddingProvider` 的具体实现，负责：

1. 从 `EmbeddingConfig` 读取网络、API Key、默认模型、能力和 `supports_dimensions`。
2. 在 `embed` 中按固定顺序执行校验：取消检查、空批次、批大小、维度上限。
3. 构造 `POST {base_url}/embeddings` 请求。
4. 发送单次 HTTP 交换，不自行重试。
5. 将状态码、重试信息和详情编码为 `SpiError::Provider`。
6. 解析 JSON 响应，校验 `data` 数组、`embedding` 数组、`index` 排列、向量维度一致性和 `usage`。

#### 请求映射规则

- URL 尾部斜杠会被规范化。
- `input` 始终是字符串数组，即使只有一个条目。
- `dimensions` 只在 `batch.dimensions()` 存在且 `config.supports_dimensions()` 为真时才发送。
- API Key 仅放入内存中的 `Authorization` 头，不出现在日志或错误详情中。

#### 响应映射规则

- `data` 长度必须等于批项数。
- 每个元素必须有 `embedding` 数字数组。
- `index` 可选；缺失时使用数组位置。
- `index` 必须是 `0..count-1` 的排列。
- 所有向量长度必须相同且非零。
- 如果请求了 `dimensions`，返回值必须与之相等。
- `usage.prompt_tokens` 和 `usage.total_tokens` 映射为 `Usage`；缺失或不一致时标记 `usage_estimated = true`。

```mermaid
flowchart TD
Start(["进入 embed"]) --> CancelCheck["检查取消令牌"]
CancelCheck --> EmptyCheck{"批是否为空?"}
EmptyCheck --> |是| EmptyError["返回 EmptyBatch"]
EmptyCheck --> |否| SizeCheck{"超过 max_batch_size?"}
SizeCheck --> |是| SizeError["返回 InvalidArgument"]
SizeCheck --> DimCheck{"请求了 dimensions 且超过 max_dimensions?"}
DimCheck --> |是| DimError["返回 InvalidArgument"]
DimCheck --> BuildRequest["构造 POST /embeddings"]
BuildRequest --> Send["发送 HTTP 请求"]
Send --> Status{"状态码是否成功?"}
Status --> |否| ProviderError["返回 Provider 错误"]
Status --> |是| Parse["解析 data、embedding、index、usage"]
Parse --> ValidateDim["校验向量维度一致性"]
ValidateDim --> Response["构造 EmbeddingResponse"]
Response --> End(["返回结果"])
```

**图表来源**
- [src/platform/embedding/embedding.mbt:128-221](file://src/platform/embedding/embedding.mbt#L128-L221)
- [src/platform/embedding/embedding.mbt:303-440](file://src/platform/embedding/embedding.mbt#L303-L440)
- [src/platform/embedding/embedding.mbt:442-501](file://src/platform/embedding/embedding.mbt#L442-L501)
- [src/platform/embedding/embedding.mbt:503-559](file://src/platform/embedding/embedding.mbt#L503-L559)

**本节来源**
- [src/platform/embedding/embedding.mbt:1-582](file://src/platform/embedding/embedding.mbt#L1-L582)

### EmbeddingConfig：可信配置

`EmbeddingConfig` 保存嵌入适配器的可信配置：

| 配置项 | 用途 |
|---|---|
| `network` | base URL、代理、CA 证书、超时 |
| `api_key` | 内存中的 API Key，不导出、不打印 |
| `default_model` | 装配层使用的默认模型名 |
| `capabilities` | 声明的提供者能力 |
| `supports_dimensions` | 是否允许发送 `dimensions` 字段 |

构造函数只提供保守默认值：`max_batch_size = 1`、`max_dimensions = 0`、`supports_normalization = false`、`supports_dimensions = false`。真实值应由装配层通过 `with_*` 方法设置。

配置验证会检查：

- API Key 为空或包含控制字符时报错。
- 默认模型为空时报错。
- `max_batch_size < 1` 时报错。
- `max_dimensions < 0` 时报错。

**本节来源**
- [src/platform/embedding/config.mbt:10-33](file://src/platform/embedding/config.mbt#L10-L33)
- [src/platform/embedding/config.mbt:35-56](file://src/platform/embedding/config.mbt#L35-L56)
- [src/platform/embedding/config.mbt:85-122](file://src/platform/embedding/config.mbt#L85-L122)
- [src/platform/embedding/config.mbt:124-178](file://src/platform/embedding/config.mbt#L124-L178)

### 测试替身：RecordingEmbeddingProvider 与 ReplayEmbeddingProvider

`RecordingEmbeddingProvider` 记录每次调用的批次，并按脚本顺序返回预置响应。  
`ReplayEmbeddingProvider` 通过 `request_id` 或 `fingerprint()` 查找已注册响应，每条响应只能消费一次。

两者都：

- 遵循 `EmbeddingProvider` 接口。
- 拒绝空批次。
- 尊重取消令牌。
- 依赖 `EmbeddingVector::make` 和 `EmbeddingResponse::make` 做维度一致性校验。

```mermaid
classDiagram
class EmbeddingProvider {
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result
}
class EmbeddingProviderImpl {
-config EmbeddingConfig
-transport transport
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result
}
class RecordingEmbeddingProvider {
-caps EmbeddingCapabilities
-scripted Array
-recorded Array
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result
}
class ReplayEmbeddingProvider {
-caps EmbeddingCapabilities
-keys Array
-responses Array
-consumed Array
+add(key, response) Unit
+capabilities() EmbeddingCapabilities
+embed(batch, cancel) Result
}
EmbeddingProvider <|.. EmbeddingProviderImpl
EmbeddingProvider <|.. RecordingEmbeddingProvider
EmbeddingProvider <|.. ReplayEmbeddingProvider
```

**图表来源**
- [src/api/spi/embedding.mbt:281-291](file://src/api/spi/embedding.mbt#L281-L291)
- [src/platform/embedding/embedding.mbt:58-64](file://src/platform/embedding/embedding.mbt#L58-L64)
- [src/api/spi/fake_embedding.mbt:23-28](file://src/api/spi/fake_embedding.mbt#L23-L28)
- [src/api/spi/fake_embedding.mbt:117-124](file://src/api/spi/fake_embedding.mbt#L117-L124)

**本节来源**
- [src/api/spi/fake_embedding.mbt:1-216](file://src/api/spi/fake_embedding.mbt#L1-L216)

## 依赖关系分析

`EmbeddingProvider` 的依赖方向清晰：SPI 层只定义契约和数据模型；平台层实现契约并依赖本地 HTTP 客户端；测试替身复用同一契约。

```mermaid
graph LR
EmbeddingProvider["EmbeddingProvider 接口"]
EmbeddingCapabilities["EmbeddingCapabilities"]
EmbeddingBatch["EmbeddingBatch"]
EmbeddingVector["EmbeddingVector"]
EmbeddingResponse["EmbeddingResponse"]
Usage["Usage"]
EmbeddingConfig["EmbeddingConfig"]
EmbeddingProviderImpl["EmbeddingProviderImpl"]
EmbeddingProvider --> EmbeddingCapabilities
EmbeddingProvider --> EmbeddingBatch
EmbeddingProvider --> EmbeddingResponse
EmbeddingResponse --> EmbeddingVector
EmbeddingResponse --> Usage
EmbeddingProviderImpl --> EmbeddingConfig
EmbeddingProviderImpl --> EmbeddingProvider
```

**图表来源**
- [src/api/spi/embedding.mbt:10-17](file://src/api/spi/embedding.mbt#L10-L17)
- [src/api/spi/embedding.mbt:42-53](file://src/api/spi/embedding.mbt#L42-L53)
- [src/api/spi/embedding.mbt:132-139](file://src/api/spi/embedding.mbt#L132-L139)
- [src/api/spi/embedding.mbt:175-186](file://src/api/spi/embedding.mbt#L175-L186)
- [src/platform/embedding/config.mbt:27-33](file://src/platform/embedding/config.mbt#L27-L33)
- [src/platform/embedding/embedding.mbt:58-64](file://src/platform/embedding/embedding.mbt#L58-L64)

**本节来源**
- [src/api/spi/embedding.mbt:1-292](file://src/api/spi/embedding.mbt#L1-L292)
- [src/platform/embedding/config.mbt:1-178](file://src/platform/embedding/config.mbt#L1-L178)
- [src/platform/embedding/embedding.mbt:1-582](file://src/platform/embedding/embedding.mbt#L1-L582)

## 性能与批量处理

### 批量处理支持

- 批大小由 `EmbeddingCapabilities.max_batch_size` 声明。
- 适配器不会静默截断批次；超出限制会返回 `InvalidArgument`。
- `EmbeddingBatch::items()` 返回只读视图，避免不必要的拷贝。
- `EmbeddingBatch::item_count()` 用于快速判断空批次和容量限制。

### 维度限制

- `EmbeddingBatch::dimensions()` 可选；若设置则必须大于等于 1。
- 适配器仅在 `config.supports_dimensions()` 为真时发送 `dimensions`。
- 若请求了 `dimensions`，适配器会先检查 `max_dimensions`，再在网络层校验返回值是否一致。
- `max_dimensions = 0` 表示“未声明上限”，不应被当作硬性限制。

### 使用量与估算

- `usage.input_tokens`、`usage.output_tokens`、`usage.total_tokens` 来自 `Usage`。
- 如果响应缺少 `usage`、字段类型不一致或 `total_tokens < prompt_tokens`，适配器会保守填充并设置 `usage_estimated = true`。
- 上层可通过 `usage_estimated` 区分精确用量和估算用量。

### 取消与重试

- `embed` 在构建请求前、发送前、响应后都会检查取消令牌。
- 取消时返回 `Cancelled`。
- 适配器只做一次 HTTP 交换；重试、退避、预算结算属于上层编排器职责。

**本节来源**
- [src/api/spi/embedding.mbt:42-126](file://src/api/spi/embedding.mbt#L42-L126)
- [src/api/spi/embedding.mbt:175-259](file://src/api/spi/embedding.mbt#L175-L259)
- [src/platform/embedding/config.mbt:35-56](file://src/platform/embedding/config.mbt#L35-L56)
- [src/platform/embedding/embedding.mbt:113-221](file://src/platform/embedding/embedding.mbt#L113-L221)
- [src/platform/embedding/embedding.mbt:503-559](file://src/platform/embedding/embedding.mbt#L503-L559)

## 错误处理与故障排查

### 主要错误类型

| 错误场景 | 返回错误 | 说明 |
|---|---|---|
| 空批次 | `EmptyBatch` | 不允许静默成功 |
| 批大小超限 | `InvalidArgument` | 不得静默截断 |
| 维度超限 | `InvalidArgument` | 在发送前进行配置层检查 |
| 向量维度不一致 | `DimensionMismatch` | 已知维度必须一致 |
| 取消 | `Cancelled` | 取消令牌生效 |
| HTTP 失败 | `Provider` | 保留分类、状态码和重试信息 |
| JSON 或协议结构异常 | `Provider` | 以 `FatalProtocol` 编码，不泄露响应体 |

### 常见排查步骤

1. **确认批次非空**：空批次会立即返回 `EmptyBatch`。
2. **检查 `max_batch_size`**：如果批项数超过配置，适配器会返回 `InvalidArgument`。
3. **检查 `dimensions`**：如果设置了 `dimensions`，需确保不超过 `max_dimensions`，并且服务端返回值与请求一致。
4. **检查 `usage_estimated`**：如果为真，说明使用量是保守估计，可能来自本地网关或缺失字段。
5. **查看 `Provider` 错误详情**：错误中包含分类、状态码和重试时间，便于上层决定是否重试。
6. **检查取消令牌**：长时间请求应持续检查取消状态。

**本节来源**
- [src/api/spi/embedding.mbt:28-33](file://src/api/spi/embedding.mbt#L28-L33)
- [src/api/spi/embedding.mbt:55-77](file://src/api/spi/embedding.mbt#L55-L77)
- [src/api/spi/embedding.mbt:141-161](file://src/api/spi/embedding.mbt#L141-L161)
- [src/platform/embedding/embedding.mbt:128-234](file://src/platform/embedding/embedding.mbt#L128-L234)
- [src/platform/embedding/embedding.mbt:289-300](file://src/platform/embedding/embedding.mbt#L289-L300)
- [src/platform/embedding/embedding.mbt:303-440](file://src/platform/embedding/embedding.mbt#L303-L440)

## 嵌入质量评估、缓存与扩展指南

### 嵌入质量评估

当前仓库中，`EmbeddingProvider` 本身不实现相似度计算或质量评分。质量评估更适合放在检索层或评测层：

- 使用 `EmbeddingResponse.vectors()` 获取向量。
- 结合检索模块中的 BM25、RRF 等算法做相关性比较。
- 使用 `Usage` 和 `usage_estimated` 观察成本与稳定性。
- 使用 `EmbeddingBatch.fingerprint()` 做请求级回放和回归对比。

### 缓存策略建议

仓库中的嵌入适配器不做应用级缓存；`EmbeddingBatch.fingerprint()` 提供了稳定的请求指纹，适合在上层实现缓存：

- 键可以是 `request_id`、`fingerprint()` 或业务层组合键。
- 缓存命中时可直接返回 `EmbeddingResponse`。
- 缓存失效应考虑模型、revision、dimensions、内容和 provider 能力变化。
- 注意 `usage_estimated` 可能影响缓存命中率，因为不同 provider 或使用量来源会影响上层决策。

### 扩展开发指南

要新增一个嵌入服务提供商，建议遵循以下模式：

1. **实现 `EmbeddingProvider` 接口**：提供 `capabilities` 和 `embed`。
2. **保持单请求语义**：不要在适配器内部重试；让上层编排器管理重试、退避和预算。
3. **遵守输入输出契约**：
   - 空批次返回 `EmptyBatch`。
   - 向量数量必须等于请求项数。
   - 已知维度必须一致。
   - `usage` 和 `usage_estimated` 必须始终存在。
4. **安全处理密钥**：API Key 只放入内存头，不写入日志、错误详情或 URL。
5. **支持取消**：在请求前、传输中和响应后检查取消令牌。
6. **复用测试替身**：使用 `RecordingEmbeddingProvider` 记录调用，使用 `ReplayEmbeddingProvider` 回放响应。
7. **通过配置声明能力**：不要硬编码模型名称；使用 `EmbeddingCapabilities` 表达批大小、维度和归一化支持。

```mermaid
flowchart TD
NewProvider["新增嵌入提供商"] --> Implement["实现 EmbeddingProvider"]
Implement --> Capabilities["声明 EmbeddingCapabilities"]
Capabilities --> InputValidation["校验输入批次"]
InputValidation --> NetworkCall["执行单次网络调用"]
NetworkCall --> ResponseMapping["映射 EmbeddingResponse"]
ResponseMapping --> ErrorHandling["返回 SpiError 而非静默失败"]
ErrorHandling --> Testing["使用 Recording / Replay 测试"]
Testing --> Integration["接入上层编排器"]
```

**本节来源**
- [src/api/spi/embedding.mbt:10-17](file://src/api/spi/embedding.mbt#L10-L17)
- [src/api/spi/embedding.mbt:42-126](file://src/api/spi/embedding.mbt#L42-L126)
- [src/api/spi/embedding.mbt:175-259](file://src/api/spi/embedding.mbt#L175-L259)
- [src/api/spi/fake_embedding.mbt:1-216](file://src/api/spi/fake_embedding.mbt#L1-L216)
- [src/platform/embedding/embedding.mbt:1-17](file://src/platform/embedding/embedding.mbt#L1-L17)
- [src/platform/embedding/embedding.mbt:113-221](file://src/platform/embedding/embedding.mbt#L113-L221)

## 结论

`EmbeddingProvider` 是一个清晰、严格且可扩展的嵌入服务扩展边界。它通过 `EmbeddingBatch`、`EmbeddingVector`、`EmbeddingResponse` 和 `EmbeddingCapabilities` 定义了明确的输入、输出和能力契约；通过 `Usage` 和 `usage_estimated` 提供使用量与估算信号；通过 `Cancelled`、`EmptyBatch`、`InvalidArgument`、`DimensionMismatch` 和 `Provider` 错误类型统一错误语义。

平台适配器 `EmbeddingProviderImpl` 实现了 OpenAI 兼容的 `/embeddings` 协议映射，强调单次尝试、无静默降级、严格协议校验和安全密钥处理。测试替身 `RecordingEmbeddingProvider` 和 `ReplayEmbeddingProvider` 为离线测试、回放和回归验证提供了稳定基础。

对于后续扩展，建议优先完善上层缓存、质量评估和检索融合策略，而不是在适配器内部引入重试或降级逻辑。这样既能保持 SPI 契约稳定，也能让上层编排器统一管理并发、预算、重试和回退行为。