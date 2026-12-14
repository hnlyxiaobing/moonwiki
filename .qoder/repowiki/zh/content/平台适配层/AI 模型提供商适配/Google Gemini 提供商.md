# Google Gemini 提供商

<cite>
**本文引用的文件**   
- [gemini.mbt](file://src/platform/model_gemini/gemini.mbt)
- [gemini_wire.mbt](file://src/platform/model_gemini/gemini_wire.mbt)
- [gemini_wbtest.mbt](file://src/platform/model_gemini/gemini_wbtest.mbt)
- [assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与重试特性](#性能与重试特性)
8. [配置参数与模板](#配置参数与模板)
9. [API 限制与多模态现状](#api-限制与多模态现状)
10. [错误处理与故障排除](#错误处理与故障排除)
11. [结论](#结论)

## 简介

Google Gemini 提供商在本仓库中实现为 `platform/model_gemini` 包，用于把应用层统一的模型调用接口适配到 Google Gemini 原生 `generateContent` API。该适配器遵循“单次 HTTP 尝试、严格输入校验、安全头部传密钥、结构化失败分类”的设计原则：它不自行重试，也不把敏感信息写入 URL、日志或错误详情；重试策略由上层 `app/runner` 负责。

文档重点包括：

- `GeminiProvider` 的构造、能力声明和一次完整请求流程。
- 请求体如何把 SPI 消息映射为 Gemini `contents`、`systemInstruction` 和 `generationConfig`。
- 成功响应如何解析文本、结束原因和用量元数据。
- 非 2xx 响应的失败分类、可重试判定和安全日志。
- 配置项、安全性、与标准 Chat Completions 的差异以及常见故障排查。

## 项目结构

`model_gemini` 包包含三个主要源文件和测试文件：

| 文件 | 职责 |
|---|---|
| [gemini.mbt](file://src/platform/model_gemini/gemini.mbt) | 配置、提供者对象、URL 构建、请求体构建、取消传播、HTTP 调用入口。 |
| [gemini_wire.mbt](file://src/platform/model_gemini/gemini_wire.mbt) | JSON 字段读取、成功响应解析、失败分类、用量统计、安全错误字符串提取。 |
| [gemini_wbtest.mbt](file://src/platform/model_gemini/gemini_wbtest.mbt) | 白盒测试，覆盖配置校验、模型名规范化、请求映射、响应解析和错误分类。 |
| [assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt) | 受信任装配层，从命令行和环境变量组装 `GeminiConfig` 并创建 `GeminiProvider`。 |

```mermaid
graph TB
A["会话装配层<br/>assembly_trusted.mbt"] --> B["GeminiConfig<br/>gemini.mbt"]
B --> C["GeminiProvider<br/>gemini.mbt"]
C --> D["本地 HTTP 传输<br/>@local.send_http"]
C --> E["JSON 编解码<br/>gemini_wire.mbt"]
D --> F["Google Gemini generateContent"]
F --> E
E --> C
```

**图示来源**   
- [gemini.mbt:45-125](file://src/platform/model_gemini/gemini.mbt#L45-L125)
- [gemini_wire.mbt:78-116](file://src/platform/model_gemini/gemini_wire.mbt#L78-L116)
- [assembly_trusted.mbt:351-373](file://src/api/session/assembly_trusted.mbt#L351-L373)

**章节来源**   
- [gemini.mbt:1-125](file://src/platform/model_gemini/gemini.mbt#L1-L125)
- [gemini_wire.mbt:1-116](file://src/platform/model_gemini/gemini_wire.mbt#L1-L116)
- [assembly_trusted.mbt:351-373](file://src/api/session/assembly_trusted.mbt#L351-L373)

## 核心组件

### GeminiConfig

`GeminiConfig` 是内存中的可信配置对象，包含网络配置、API Key、默认模型和能力声明。所有字段都是私有的，构造函数只接受已验证值，避免在公开接口中暴露密钥。

| 字段 | 类型 | 说明 |
|---|---|---|
| `network` | `@local.NetworkConfig` | 基础 URL、超时、代理和 CA 证书等网络设置。 |
| `api_key` | `String?` | 内存中的 API Key，仅通过 `x-goog-api-key` 请求头发送。 |
| `default_model` | `String?` | 当请求未指定模型时的回退模型名。 |
| `capabilities` | `@spi.ModelCapabilities` | 由可信配置声明的能力，例如上下文窗口、最大输出 token 等。 |

**章节来源**   
- [gemini.mbt:25-66](file://src/platform/model_gemini/gemini.mbt#L25-L66)

### GeminiProvider

`GeminiProvider` 实现 `@spi.ModelProvider`，对外暴露两个关键方法：

- `capabilities()`：返回配置中声明的模型能力。
- `complete(request, cancel)`：发起一次 Gemini `generateContent` 调用，返回统一 SPI 响应或结构化错误。

内部还维护一个私有传输函数，生产环境绑定到 `@local.send_http`，测试环境可以注入假传输，从而避免真实网络访问。

**章节来源**   
- [gemini.mbt:68-125](file://src/platform/model_gemini/gemini.mbt#L68-L125)
- [gemini.mbt:179-263](file://src/platform/model_gemini/gemini.mbt#L179-L263)

## 架构总览

下图展示一次典型调用的端到端流程：装配层创建配置，提供者完成请求构建、HTTP 调用、响应解析和错误分类。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Assembly as "会话装配层"
participant Provider as "GeminiProvider"
participant Transport as "本地 HTTP 传输"
participant Gemini as "Google Gemini API"
participant Wire as "JSON 编解码"
Caller->>Assembly : "创建 Gemini 提供商"
Assembly->>Provider : "new(GeminiConfig)"
Provider-->>Assembly : "GeminiProvider 或 InvalidArgument"
Caller->>Provider : "complete(ModelRequest, CancellationToken)"
Provider->>Provider : "校验模型名、构建请求体"
Provider->>Transport : "POST generateContent"
Transport->>Gemini : "携带 x-goog-api-key 的请求"
Gemini-->>Transport : "HTTP 响应"
Transport-->>Provider : "HttpResponse 或 HttpError"
Provider->>Wire : "解析成功响应或分类失败"
Wire-->>Provider : "ModelResponse 或 SpiError"
Provider-->>Caller : "结果"
```

**图示来源**   
- [assembly_trusted.mbt:351-373](file://src/api/session/assembly_trusted.mbt#L351-L373)
- [gemini.mbt:202-251](file://src/platform/model_gemini/gemini.mbt#L202-L251)
- [gemini_wire.mbt:78-116](file://src/platform/model_gemini/gemini_wire.mbt#L78-L116)

## 详细组件分析

### 配置与构造流程

构造过程会执行以下校验：

1. `api_key` 必须存在且不含空白或控制字符。
2. `default_model` 如果存在，必须能被规范化为单个安全的 URL 路径段。
3. 网络基础 URL 由 `@local.NetworkConfig` 创建时校验。
4. 能力声明来自可信配置，适配器不会硬编码模型名称、限额或价格。

如果 API Key 缺失或不可用，构造直接返回 `InvalidArgument`；如果默认模型不安全，同样返回 `InvalidArgument`。

```mermaid
flowchart TD
Start(["构造 GeminiProvider"]) --> CheckKey["检查 api_key 是否存在且可用"]
CheckKey --> KeyValid{"api_key 有效?"}
KeyValid --> |否| ErrorKey["返回 InvalidArgument"]
KeyValid --> |是| CheckModel["检查 default_model"]
CheckModel --> ModelValid{"模型名安全?"}
ModelValid --> |否| ErrorModel["返回 InvalidArgument"]
ModelValid --> |是| BuildProvider["创建 GeminiProvider"]
BuildProvider --> End(["构造完成"])
ErrorKey --> End
ErrorModel --> End
```

**图示来源**   
- [gemini.mbt:88-152](file://src/platform/model_gemini/gemini.mbt#L88-L152)

**章节来源**   
- [gemini.mbt:88-152](file://src/platform/model_gemini/gemini.mbt#L88-L152)
- [gemini_wbtest.mbt:307-389](file://src/platform/model_gemini/gemini_wbtest.mbt#L307-L389)

### 模型名规范化与安全

模型名最终会成为 URL 路径段，因此适配器对输入做了严格规范化：

- 去除首尾空白。
- 可选去掉前缀 `models/`。
- 不允许空值、超过长度上限、包含 `..`、包含 `/`、`:`、`?`、`#`、`%`、空格或非 ASCII 字符。
- 只允许字母、数字、`.`、`_`、`-`。

这样做的目的是防止模型名被用来注入新的路径段、查询参数或片段。

**章节来源**   
- [gemini.mbt:269-341](file://src/platform/model_gemini/gemini.mbt#L269-L341)
- [gemini_wbtest.mbt:391-437](file://src/platform/model_gemini/gemini_wbtest.mbt#L391-L437)

### 请求构建与内容格式转换

适配器将 SPI 消息转换为 Gemini `generateContent` 请求体：

| SPI 角色 | Gemini 行为 |
|---|---|
| `System` | 合并为 `systemInstruction.parts[0].text`，多个系统消息以空行连接。 |
| `User` | 放入 `contents`，role 为 `user`。 |
| `Assistant` | 放入 `contents`，role 为 `model`。 |
| `Tool` | 明确拒绝，因为当前适配器没有声明工具。 |

生成配置部分只在请求提供对应值时才写入：

- `temperature`：当请求提供温度时写入。
- `maxOutputTokens`：当请求提供最大输出 token 时写入。
- `responseMimeType`：当请求提供 schema 时设置为 `application/json`。
- `revision` 和 `language`：仅作为 SPI 记账字段，不上网。

URL 由基础 URL、`/v1beta/models/`、规范化后的模型名和 `:generateContent` 后缀拼接而成，多余尾部斜杠会被归一化。

```mermaid
flowchart TD
Request["SPI ModelRequest"] --> Messages["遍历消息"]
Messages --> System["收集 System 消息"]
Messages --> User["加入 contents user"]
Messages --> Assistant["加入 contents model"]
Messages --> ToolCheck{"是否包含 Tool?"}
ToolCheck --> |是| Reject["返回 InvalidArgument"]
ToolCheck --> |否| Body["构建请求体"]
System --> Instruction["systemInstruction"]
Body --> Generation["generationConfig"]
Generation --> Temperature["temperature"]
Generation --> MaxTokens["maxOutputTokens"]
Generation --> MimeType["responseMimeType"]
Body --> Url["拼接 generateContent URL"]
Url --> Send["发送 POST 请求"]
```

**图示来源**   
- [gemini.mbt:371-422](file://src/platform/model_gemini/gemini.mbt#L371-L422)
- [gemini.mbt:343-354](file://src/platform/model_gemini/gemini.mbt#L343-L354)

**章节来源**   
- [gemini.mbt:371-422](file://src/platform/model_gemini/gemini.mbt#L371-L422)
- [gemini_wbtest.mbt:443-531](file://src/platform/model_gemini/gemini_wbtest.mbt#L443-L531)

### 成功响应解析

成功响应需要满足以下条件：

- `candidates` 是非空数组。
- 第一个候选项是对象。
- `content.parts` 是数组，其中的 `text` 字段按顺序拼接成最终文本。
- `finishReason` 映射到 SPI 结束原因。
- `usageMetadata` 解析出输入、输出和总 token 数。

如果缺少 `totalTokenCount`，会用 prompt 和 candidates token 之和推导，但整体用量会被标记为估计值。若元数据缺失或格式异常，则使用零用量并标记估计。

```mermaid
flowchart TD
Response["HTTP 2xx 响应"] --> Parse["解析 JSON"]
Parse --> Candidates{"candidates 非空数组?"}
Candidates --> |否| ProtocolError["返回 fatal_protocol"]
Candidates --> |是| First["取第一个候选项"]
First --> Text["拼接 content.parts.text"]
Text --> Finish["映射 finishReason"]
Finish --> Usage["解析 usageMetadata"]
Usage --> Estimated{"三个计数都完整?"}
Estimated --> |否| MarkEstimated["标记用量为估计"]
Estimated --> |是| ExactUsage["使用精确用量"]
MarkEstimated --> Result["返回 ModelResponse"]
ExactUsage --> Result
ProtocolError --> Result
```

**图示来源**   
- [gemini_wire.mbt:78-116](file://src/platform/model_gemini/gemini_wire.mbt#L78-L116)
- [gemini_wire.mbt:118-208](file://src/platform/model_gemini/gemini_wire.mbt#L118-L208)

**章节来源**   
- [gemini_wire.mbt:78-208](file://src/platform/model_gemini/gemini_wire.mbt#L78-L208)
- [gemini_wbtest.mbt:705-789](file://src/platform/model_gemini/gemini_wbtest.mbt#L705-L789)

### 错误处理与失败分类

非 2xx 响应不会直接暴露原始响应体。适配器会：

1. 根据状态码和响应体判断重试类别。
2. 提取安全的 Google 错误状态令牌。
3. 包装为 `SpiError::Provider`，其中包含类、状态码、重试间隔和脱敏详情。

关键规则如下：

| 状态码 | 条件 | 重试类别 |
|---|---|---|
| `429` | 总是 | 可重试限流 |
| `403` | 错误体包含配额或限流标记 | 可重试限流 |
| `403` | 其他情况 | 致命认证错误 |
| 其他 | 使用通用状态分类表 | 由通用分类决定 |

对于 `403`，适配器会从 `error.status`、`error.message` 和 `error.details[].reason` 中提取字符串，只要任一字符串包含 `resource_exhausted`、`quota`、`rate_limit` 或 `rate limit`，就视为配额或限流问题。

**章节来源**   
- [gemini_wire.mbt:214-361](file://src/platform/model_gemini/gemini_wire.mbt#L214-L361)
- [gemini_wbtest.mbt:791-800](file://src/platform/model_gemini/gemini_wbtest.mbt#L791-L800)

### 取消与单次尝试语义

`complete` 方法保证：

- 调用前检查取消标志，已取消则立即返回 `Cancelled`。
- 取消探针传递给底层 HTTP 传输，支持在飞行中取消。
- 传输返回后再次检查取消标志，避免虚假成功。
- 每次调用只做一次 HTTP 尝试，不自行重试。

这种设计让重试决策集中在上层编排器，而不是分散在每个模型适配器中。

**章节来源**   
- [gemini.mbt:188-251](file://src/platform/model_gemini/gemini.mbt#L188-L251)

## 依赖关系分析

`GeminiProvider` 依赖以下外部类型和模块：

- `@local.NetworkConfig`：网络基础配置。
- `@local.HttpRequest` / `@local.HttpResponse` / `@local.HttpError`：HTTP 抽象。
- `@json.Json`：JSON 构建与解析。
- `@spi.ModelProvider` / `@spi.ModelRequest` / `@spi.ModelResponse` / `@spi.SpiError`：统一模型接口。
- `@spi.FinishReason` / `@spi.Usage`：响应语义。

```mermaid
classDiagram
class GeminiConfig {
- network
- api_key
- default_model
- capabilities
}
class GeminiProvider {
- config
- transport
+ new(config)
+ capabilities()
+ complete(request, cancel)
}
class LocalNetworkConfig {
+ base_url()
}
class Json {
+ parse(text)
+ object(fields)
+ array(items)
+ string(value)
+ number(value)
}
class SpiModelProvider {
<<trait>>
+ capabilities()
+ complete(request, cancel)
}
GeminiProvider ..|> SpiModelProvider : "实现"
GeminiProvider --> GeminiConfig : "持有"
GeminiProvider --> LocalNetworkConfig : "使用"
GeminiProvider --> Json : "构建和解析"
```

**图示来源**   
- [gemini.mbt:45-86](file://src/platform/model_gemini/gemini.mbt#L45-L86)
- [gemini.mbt:179-263](file://src/platform/model_gemini/gemini.mbt#L179-L263)
- [gemini_wire.mbt:12-57](file://src/platform/model_gemini/gemini_wire.mbt#L12-L57)

**章节来源**   
- [gemini.mbt:45-86](file://src/platform/model_gemini/gemini.mbt#L45-L86)
- [gemini_wire.mbt:12-57](file://src/platform/model_gemini/gemini_wire.mbt#L12-L57)

## 性能与重试特性

### 性能特征

- **单次尝试**：适配器本身不重试，减少重复网络开销和幂等性风险。
- **同步传输**：通过 `@local.send_http` 进行同步 HTTP 调用，取消信号以轮询方式传递。
- **最小请求体**：只有实际提供的 `temperature`、`maxOutputTokens` 和 schema 才会进入 `generationConfig`。
- **确定性解析**：JSON 解析失败、字段缺失或类型不符都会转为结构化错误，而不是静默降级。

### 重试策略

重试不在适配器内实现，而是由上层 `app/runner` 管理。适配器只负责把错误分类为：

- `Cancelled`：用户或调度器取消。
- `InvalidArgument`：配置或请求参数非法。
- `Provider`：上游错误或协议错误，附带可重试分类。

可重试分类包括：

- 可重试限流：`429`，或带配额标记的 `403`。
- 致命认证错误：无法恢复的 `403`。
- 致命协议错误：响应结构不符合预期。
- 其他：由通用状态分类表决定。

**章节来源**   
- [gemini.mbt:1-8](file://src/platform/model_gemini/gemini.mbt#L1-L8)
- [gemini_wire.mbt:248-270](file://src/platform/model_gemini/gemini_wire.mbt#L248-L270)

## 配置参数与模板

### 配置参数

| 参数 | 位置 | 类型 | 说明 |
|---|---|---|---|
| `api_key` | `GeminiConfig::make` | `String?` | 内存中的 API Key，必须非空且不含空白或控制字符。 |
| `default_model` | `GeminiConfig::make` | `String?` | 请求未指定模型时的回退模型名，必须是安全 URL 路径段。 |
| `network.base_url` | `@local.NetworkConfig` | `String` | Gemini 服务根地址，例如官方网关或自定义代理。 |
| `capabilities` | `GeminiConfig::make` | `@spi.ModelCapabilities` | 由可信配置声明的能力，例如上下文窗口、最大输出 token、是否支持工具等。 |

### 装配示例路径

装配层要求 Gemini 提供商通过环境变量传入令牌，否则构造失败。配置完成后，`ModelDispatcher` 会把 `GeminiProvider` 包装进统一分发器，对外暴露 `provider_name`、`model`、`capabilities` 和 `complete`。

**章节来源**   
- [assembly_trusted.mbt:351-373](file://src/api/session/assembly_trusted.mbt#L351-L373)
- [assembly_trusted.mbt:455-511](file://src/api/session/assembly_trusted.mbt#L455-L511)

### 配置模板建议

以下为推荐配置思路，具体字段值应来自部署配置或环境变量：

```yaml
provider: gemini
model: gemini-1.5-pro
token_env: GEMINI_API_KEY
base_url: https://generativelanguage.googleapis.com
network_timeout_seconds: 60
proxy: null
```

注意事项：

- `token_env` 必须指向一个包含有效 API Key 的环境变量。
- `base_url` 可以是官方地址，也可以是带路径前缀的代理网关。
- `model` 应为规范化的模型名，例如 `gemini-1.5-pro`。
- 不要直接把 API Key 放在 URL、日志或错误消息中。

## API 限制与多模态现状

### 当前支持的请求格式

当前适配器主要支持纯文本对话：

- `contents` 中的每个条目只携带 `text` part。
- `systemInstruction` 支持多条系统消息合并。
- `generationConfig` 支持 `temperature`、`maxOutputTokens` 和 `responseMimeType`。
- `Tool` 消息被显式拒绝。

### 多模态支持现状

代码中没有看到图片、音频或其他媒体 part 的构建逻辑。当前 `gemini_content` 和 `gemini_part` 只构造纯文本 part。因此，虽然 Gemini API 本身支持多模态，本适配器的当前实现并未暴露图片、文件或函数调用等多模态能力。

### 结构化输出

当请求提供 schema 时，适配器会把 `responseMimeType` 设置为 `application/json`。这表示适配器支持“结构化输出”能力，但不会把 schema 文本本身发送到 Gemini；schema 只是向模型提示期望的输出格式。

**章节来源**   
- [gemini.mbt:371-439](file://src/platform/model_gemini/gemini.mbt#L371-L439)
- [gemini_wbtest.mbt:601-663](file://src/platform/model_gemini/gemini_wbtest.mbt#L601-L663)

## 错误处理与故障排除

### 常见错误及含义

| 错误场景 | 表现 | 排查方向 |
|---|---|---|
| API Key 缺失或无效 | 构造阶段返回 `InvalidArgument` | 检查环境变量、密钥是否为空、是否包含空白或控制字符。 |
| 默认模型不安全 | 构造阶段返回 `InvalidArgument` | 检查模型名是否包含 `/`、`:`、`?`、`#`、`%`、空格或非 ASCII 字符。 |
| 请求缺少用户或助手消息 | `complete` 返回 `InvalidArgument` | 确保至少有一条 `User` 或 `Assistant` 消息。 |
| 请求包含 Tool 消息 | `complete` 返回 `InvalidArgument` | 当前适配器不支持工具消息。 |
| 非 2xx 响应 | 返回 `SpiError::Provider` | 查看状态码、重试类别和脱敏错误详情。 |
| 响应结构异常 | 返回 `fatal_protocol` | 检查 Gemini 返回的 `candidates`、`content.parts` 和 `usageMetadata`。 |
| 配额耗尽 | `403` 且错误体含配额标记 | 归类为可重试限流，由上层重试或降速。 |
| 认证失败 | `403` 且无配额标记 | 检查 API Key、权限和项目配额。 |

### 排查步骤

1. 确认 `api_key` 非空且不含空白或控制字符。
2. 确认 `default_model` 是单个安全 URL 路径段。
3. 确认请求至少包含一条 `User` 或 `Assistant` 消息。
4. 确认没有 `Tool` 消息。
5. 检查 HTTP 状态码和错误体中的 `error.status`、`error.message`、`error.details[].reason`。
6. 如果是 `429` 或带配额标记的 `403`，交给上层重试策略处理。
7. 如果是 `fatal_protocol`，检查 Gemini 响应是否符合 `candidates`、`content.parts`、`usageMetadata` 的预期结构。

### 日志安全

适配器刻意避免把以下内容写入错误详情：

- API Key。
- 完整请求体。
- 完整响应体。
- 完整 URL。

错误详情只包含安全的 Google 错误状态令牌或固定占位符。

**章节来源**   
- [gemini.mbt:127-169](file://src/platform/model_gemini/gemini.mbt#L127-L169)
- [gemini_wire.mbt:214-361](file://src/platform/model_gemini/gemini_wire.mbt#L214-L361)
- [gemini_wbtest.mbt:307-347](file://src/platform/model_gemini/gemini_wbtest.mbt#L307-L347)
- [gemini_wbtest.mbt:573-599](file://src/platform/model_gemini/gemini_wbtest.mbt#L573-L599)

## 结论

Google Gemini 提供商在本仓库中是一个轻量、安全、可测试的适配器。它把 SPI 的统一模型接口映射到 Gemini 原生 `generateContent` API，同时做到：

- 单次 HTTP 尝试，不隐藏重试责任。
- 严格校验 API Key 和模型名。
- 通过请求头传递密钥，不污染 URL、日志或错误详情。
- 把 Gemini 的错误分类为可重试或致命错误。
- 支持纯文本对话、系统指令、温度、最大输出 token 和结构化输出提示。
- 当前不发送图片、音频或函数调用等多模态 part。

对于希望扩展多模态、工具调用或更细粒度生成配置的开发者，建议在保持现有安全边界的前提下，先扩展请求体构建和响应解析，再补充对应的白盒测试。