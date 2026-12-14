# AI 模型提供商

<cite>
**本文引用的文件**   
- [src/api/spi/model.mbt](file://src/api/spi/model.mbt)
- [src/platform/model_openai/provider.mbt](file://src/platform/model_openai/provider.mbt)
- [src/platform/model_openai/config.mbt](file://src/platform/model_openai/config.mbt)
- [src/platform/model_anthropic/provider.mbt](file://src/platform/model_anthropic/provider.mbt)
- [src/platform/model_anthropic/config.mbt](file://src/platform/model_anthropic/config.mbt)
- [src/platform/model_gemini/gemini.mbt](file://src/platform/model_gemini/gemini.mbt)
- [src/platform/model_ollama/ollama_provider.mbt](file://src/platform/model_ollama/ollama_provider.mbt)
- [src/platform/model_ollama/ollama_config.mbt](file://src/platform/model_ollama/ollama_config.mbt)
- [src/platform/model_azure/azure_provider.mbt](file://src/platform/model_azure/azure_provider.mbt)
- [src/platform/model_azure/azure_config.mbt](file://src/platform/model_azure/azure_config.mbt)
- [src/app/usecases/dto.mbt](file://src/app/usecases/dto.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与可靠性考虑](#性能与可靠性考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：注册与使用示例路径](#附录注册与使用示例路径)

## 简介

本文件面向 MoonBit 项目中“AI 模型提供商”的设计与实现，重点解释 `ModelProvider` SPI 接口、统一的请求响应抽象、错误处理机制，以及 OpenAI 兼容、Anthropic、Gemini、Ollama、Azure OpenAI 等适配器的策略差异。文档同时说明模型选择逻辑、取消与失败语义、重试与预算归属，并给出如何注册和使用不同提供商、以及如何扩展自定义提供商的指引。

整体设计遵循以下原则：

- **SPI 边界清晰**：`api:spi@v2` 暴露 `ModelProvider` 扩展点，平台适配器在 `platform/**` 中实现。
- **一次调用一次尝试**：每个 `complete` 只发起一次网络交换；重试、退避、预算结算和事件上报由上层 `app/runner` 负责。
- **统一错误编码**：所有提供者失败都通过 `SpiError` 表达，HTTP 层失败使用固定格式进行分类，避免泄露密钥或完整 URL。
- **安全优先**：API 密钥仅存在于内存请求头中，不进入日志、URL、查询串或错误详情。
- **能力声明透明**：`ModelCapabilities` 由可信配置声明，适配器不硬编码模型名、价格或隐式能力。

## 项目结构

模型相关代码主要分布在两个层次：

| 层次 | 职责 | 典型位置 |
|---|---|---|
| SPI 定义层 | 定义消息、用量、完成原因、请求响应、能力声明和 `ModelProvider` 接口 | `src/api/spi/model.mbt` |
| 平台适配器层 | 将 SPI 请求映射到具体厂商 API，处理认证、URL、请求体、响应解析和错误分类 | `src/platform/model_*` |
| 应用装配层 | 注入 `Services`，把 Git、模型、嵌入、进度和睡眠函数组合为一次用例运行所需的服务集合 | `src/app/usecases/dto.mbt` |

```mermaid
graph TB
SPI["SPI 接口<br/>Message / ModelRequest / ModelResponse / ModelProvider"] --> OpenAI["OpenAI 兼容适配器"]
SPI --> Anthropic["Anthropic Messages 适配器"]
SPI --> Gemini["Gemini generateContent 适配器"]
SPI --> Ollama["Ollama /api/chat 适配器"]
SPI --> Azure["Azure OpenAI 适配器"]
OpenAI --> LocalHTTP["本地 HTTP 客户端"]
Anthropic --> LocalHTTP
Gemini --> LocalHTTP
Ollama --> LocalHTTP
Azure --> LocalHTTP
Services["应用服务注入<br/>model / embedding / git / progress / sleeper"] --> SPI
```

**图表来源**
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/platform/model_openai/provider.mbt:1-228](file://src/platform/model_openai/provider.mbt#L1-L228)
- [src/platform/model_anthropic/provider.mbt:1-324](file://src/platform/model_anthropic/provider.mbt#L1-L324)
- [src/platform/model_gemini/gemini.mbt:1-453](file://src/platform/model_gemini/gemini.mbt#L1-L453)
- [src/platform/model_ollama/ollama_provider.mbt:1-210](file://src/platform/model_ollama/ollama_provider.mbt#L1-L210)
- [src/platform/model_azure/azure_provider.mbt:1-251](file://src/platform/model_azure/azure_provider.mbt#L1-L251)
- [src/app/usecases/dto.mbt:20-41](file://src/app/usecases/dto.mbt#L20-L41)

**章节来源**
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/app/usecases/dto.mbt:20-41](file://src/app/usecases/dto.mbt#L20-L41)

## 核心组件

### SPI 数据模型

SPI 层定义了跨提供商的统一抽象，包括：

- **消息角色**：`System`、`User`、`Assistant`、`Tool`。
- **消息**：包含角色、非空内容和可选名称。
- **用量**：输入 token、输出 token 和总 token，全部为非负整数。
- **完成原因**：`Stop`、`Length`、`ContentFilter`、`ToolCalls` 或扩展字符串。
- **模型能力**：最大输入 token、最大输出 token、上下文窗口、是否支持工具、是否支持结构化输出。
- **请求**：携带请求 ID、模型名、版本、schema、语言、温度、最大输出 token 和消息列表。
- **响应**：文本、完成原因、用量和用量是否估计值。

这些类型保证请求可离线重放，并提供确定性指纹用于记录回放匹配。

**章节来源**
- [src/api/spi/model.mbt:10-143](file://src/api/spi/model.mbt#L10-L143)
- [src/api/spi/model.mbt:149-325](file://src/api/spi/model.mbt#L149-L325)

### `ModelProvider` 接口

`ModelProvider` 是模型扩展边界，只有两个方法：

| 方法 | 语义 |
|---|---|
| `capabilities` | 返回该提供商或模型的声明能力，不推断也不硬编码模型名或价格。 |
| `complete` | 执行一次完成调用，接收 `ModelRequest` 和取消令牌，返回成功响应或 `SpiError`。 |

关键约束：

- 不提供 `retry` 方法。
- 失败必须作为 `Err` 返回，不能静默生成空响应。
- `complete` 检查取消令牌，已取消时返回 `Cancelled`。
- 接口以 `pub(open)` 暴露，允许 `platform/**` 中的适配器实现。

**章节来源**
- [src/api/spi/model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)

### 应用服务注入

应用层通过 `Services` 注入 Git、模型、嵌入、进度和睡眠函数。模型字段是泛型，因此用例层对具体提供商保持无关；运行时由装配根注入平台适配器，测试可以注入假实现。

**章节来源**
- [src/app/usecases/dto.mbt:20-41](file://src/app/usecases/dto.mbt#L20-L41)

## 架构总览

下图展示一次模型调用的端到端流程：应用层构造 `ModelRequest`，SPI 层提供统一抽象，平台适配器完成协议映射，底层 HTTP 客户端执行单次请求，错误被分类后回传。

```mermaid
sequenceDiagram
participant App as "应用用例"
participant SPI as "ModelProvider SPI"
participant Adapter as "平台适配器"
participant HTTP as "本地 HTTP 客户端"
participant Provider as "外部模型服务"
App->>SPI : "调用 complete(request, cancel)"
SPI->>Adapter : "转发 ModelRequest 和取消令牌"
Adapter->>Adapter : "校验模型、token、消息"
Adapter->>HTTP : "发送一次 POST 请求"
HTTP->>Provider : "网络请求"
Provider-->>HTTP : "HTTP 响应"
HTTP-->>Adapter : "HttpResponse 或 HttpError"
Adapter->>Adapter : "状态分类、响应解析、错误编码"
Adapter-->>SPI : "ModelResponse 或 SpiError"
SPI-->>App : "结果或失败"
```

**图表来源**
- [src/api/spi/model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [src/platform/model_openai/provider.mbt:113-162](file://src/platform/model_openai/provider.mbt#L113-L162)
- [src/platform/model_anthropic/provider.mbt:224-308](file://src/platform/model_anthropic/provider.mbt#L224-L308)
- [src/platform/model_gemini/gemini.mbt:188-251](file://src/platform/model_gemini/gemini.mbt#L188-L251)
- [src/platform/model_ollama/ollama_provider.mbt:130-185](file://src/platform/model_ollama/ollama_provider.mbt#L130-L185)
- [src/platform/model_azure/azure_provider.mbt:92-125](file://src/platform/model_azure/azure_provider.mbt#L92-L125)

## 详细组件分析

### OpenAI 兼容提供商

OpenAI 兼容适配器负责 Chat Completions 协议映射。其核心行为如下：

- **配置**：持有已验证的网络配置、可选 API 密钥、可选默认模型和声明能力。未显式传入能力时使用保守默认值。
- **认证**：API 密钥仅在内存中处理，并通过 `Authorization` 头发送；空密钥表示无认证头。
- **模型选择**：请求模型优先；若为空则回退到配置的默认模型；两者都为空时报错。
- **请求构建**：拼接 `/chat/completions` 路径，构造 JSON 请求体。
- **响应解析**：成功响应解析为 `ModelResponse`；非成功状态码通过固定格式编码为 `SpiError::Provider`。
- **错误处理**：取消令牌提前触发返回 `Cancelled`；网络错误映射为 `Cancelled` 或 `Provider`；错误信息不包含密钥、完整 URL 或响应体。
- **能力声明**：默认保守，不承诺工具或结构化输出。

```mermaid
flowchart TD
Start["开始 complete"] --> CheckCancel["检查取消令牌"]
CheckCancel --> Cancelled{"已取消?"}
Cancelled --> |是| ReturnCancelled["返回 Cancelled"]
Cancelled --> |否| ResolveModel["解析有效模型名"]
ResolveModel --> BuildRequest["构建 Chat Completions 请求"]
BuildRequest --> SendHTTP["发送一次 HTTP 请求"]
SendHTTP --> Success{"HTTP 成功?"}
Success --> |否| EncodeError["编码 Provider 错误"]
Success --> |是| ParseResponse["解析响应"]
ParseResponse --> ReturnResponse["返回 ModelResponse"]
EncodeError --> ReturnError["返回 SpiError"]
```

**图表来源**
- [src/platform/model_openai/provider.mbt:113-162](file://src/platform/model_openai/provider.mbt#L113-L162)
- [src/platform/model_openai/provider.mbt:164-197](file://src/platform/model_openai/provider.mbt#L164-L197)
- [src/platform/model_openai/config.mbt:11-74](file://src/platform/model_openai/config.mbt#L11-L74)

**章节来源**
- [src/platform/model_openai/provider.mbt:1-228](file://src/platform/model_openai/provider.mbt#L1-L228)
- [src/platform/model_openai/config.mbt:1-74](file://src/platform/model_openai/config.mbt#L1-L74)

### Anthropic 提供商

Anthropic 适配器实现 Messages API，具有以下特点：

- **版本头**：固定 API 版本头。
- **路径**：基于 `NetworkConfig.base_url()` 拼接 `/v1/messages`。
- **认证**：可选 `x-api-key` 头；空密钥会被拒绝。
- **模型选择**：请求模型优先，否则回退到配置的默认模型。
- **最大 token**：请求中的 `max_output_tokens` 优先；否则使用声明能力中的默认值；两者不可用时报错。
- **消息映射**：系统消息合并，用户和助手消息映射为 wire 消息；至少需要一个用户或助手消息。
- **能力声明**：不声明工具或结构化输出，因为 Messages API 没有原生 JSON schema 模式。
- **取消**：请求前、传输中和请求后均检查取消令牌。

**章节来源**
- [src/platform/model_anthropic/provider.mbt:1-324](file://src/platform/model_anthropic/provider.mbt#L1-L324)
- [src/platform/model_anthropic/config.mbt:1-78](file://src/platform/model_anthropic/config.mbt#L1-L78)

### Gemini 提供商

Gemini 适配器实现 `generateContent`，重点包括：

- **路径**：`/v1beta/models/{model}:generateContent`。
- **模型名规范化**：去除空白、可选 `models/` 前缀，要求单段 URL 安全字符，长度受限。
- **认证**：必须提供 `x-goog-api-key` 头。
- **消息映射**：`user` 和 `model` 角色；多个系统消息合并为 `systemInstruction`；不支持 `Tool` 消息。
- **生成配置**：可选温度、最大输出 token；当存在 schema 时设置 `responseMimeType`。
- **错误处理**：取消、HTTP 失败、协议解析失败分别映射为 `Cancelled` 或 `Provider`。

**章节来源**
- [src/platform/model_gemini/gemini.mbt:1-453](file://src/platform/model_gemini/gemini.mbt#L1-L453)

### Ollama 提供商

Ollama 适配器实现本地或网关部署的 `/api/chat`：

- **端点**：从 `base_url` 去掉尾部斜杠后追加 `/api/chat`。
- **认证**：可选 Bearer Token；空或含控制字符的 token 会被拒绝。
- **请求体**：包含模型、消息、流关闭、可选温度和预测数，以及可选 JSON 格式。
- **响应解析**：`message.content` 转为文本；`done_reason` 映射为完成原因；token 用量来自 `prompt_eval_count` 和 `eval_count`。
- **能力声明**：来自可信配置，不硬编码模型表。
- **取消**：请求前检查，并将取消探测传递给底层 HTTP 客户端。

**章节来源**
- [src/platform/model_ollama/ollama_provider.mbt:1-210](file://src/platform/model_ollama/ollama_provider.mbt#L1-L210)
- [src/platform/model_ollama/ollama_config.mbt:1-147](file://src/platform/model_ollama/ollama_config.mbt#L1-L147)

### Azure OpenAI 提供商

Azure OpenAI 适配器使用部署名而非直接模型名：

- **端点**：`POST {base_url}/openai/deployments/{deployment}/chat/completions?api-version={api_version}`。
- **部署解析优先级**：
  1. 配置中的 `deployment`。
  2. 请求中的非空模型名。
  3. 配置中的 `default_model`。
- **认证**：使用 `api-key` 请求头，不使用 `Authorization`。
- **参数校验**：`api_key`、`api_version`、`deployment`、`default_model` 均需满足 URL 安全片段规则。
- **取消**：请求前、传输中、响应后均检查取消令牌。

**章节来源**
- [src/platform/model_azure/azure_provider.mbt:1-251](file://src/platform/model_azure/azure_provider.mbt#L1-L251)
- [src/platform/model_azure/azure_config.mbt:1-157](file://src/platform/model_azure/azure_config.mbt#L1-L157)

### 模型选择与负载均衡

当前代码库中，模型选择主要由各适配器的“有效模型”逻辑决定：

| 提供商 | 选择策略 |
|---|---|
| OpenAI | 请求模型优先，否则回退到配置的默认模型。 |
| Anthropic | 请求模型优先，否则回退到配置的默认模型。 |
| Gemini | 请求模型优先，否则回退到配置的默认模型，并进行 URL 安全规范化。 |
| Ollama | 请求模型优先，否则回退到配置的默认模型。 |
| Azure | 配置部署名优先，其次请求模型，最后配置默认模型。 |

负载均衡和故障转移不在适配器内部实现：

- 适配器只做一次尝试。
- 重试、退避、预算结算和事件上报属于 `app/runner`。
- 多提供商切换应由上层装配或服务编排器根据能力、成本、延迟和可用性策略决定。

**章节来源**
- [src/platform/model_openai/provider.mbt:164-184](file://src/platform/model_openai/provider.mbt#L164-L184)
- [src/platform/model_anthropic/provider.mbt:140-201](file://src/platform/model_anthropic/provider.mbt#L140-L201)
- [src/platform/model_gemini/gemini.mbt:269-298](file://src/platform/model_gemini/gemini.mbt#L269-L298)
- [src/platform/model_ollama/ollama_provider.mbt:130-185](file://src/platform/model_ollama/ollama_provider.mbt#L130-L185)
- [src/platform/model_azure/azure_provider.mbt:169-206](file://src/platform/model_azure/azure_provider.mbt#L169-L206)

### 错误处理与速率限制

错误处理遵循统一约定：

- **取消**：取消令牌提前触发或传输返回取消错误时，返回 `SpiError::Cancelled`。
- **HTTP 失败**：非成功状态码通过 `classify_status` 和 `encode_provider_failure` 编码为 `SpiError::Provider`。
- **协议失败**：JSON 解析失败或缺少必填字段时，也返回 `SpiError::Provider`，但使用协议类错误。
- **速率限制**：HTTP 层会携带 `retry_after_ms`，上层可根据该值决定退避；适配器本身不做重试。

```mermaid
flowchart TD
Call["complete 调用"] --> PreCheck["请求前取消检查"]
PreCheck --> Build["构建请求"]
Build --> Transport["发送一次 HTTP"]
Transport --> Status{"HTTP 状态"}
Status --> |成功| Parse["解析响应"]
Status --> |失败| Classify["分类并编码 Provider 错误"]
Parse --> PostCheck["请求后取消检查"]
PostCheck --> Result["返回响应或 Cancelled"]
Classify --> Error["返回 SpiError"]
```

**图表来源**
- [src/platform/model_openai/provider.mbt:113-162](file://src/platform/model_openai/provider.mbt#L113-L162)
- [src/platform/model_anthropic/provider.mbt:224-308](file://src/platform/model_anthropic/provider.mbt#L224-L308)
- [src/platform/model_gemini/gemini.mbt:188-251](file://src/platform/model_gemini/gemini.mbt#L188-L251)
- [src/platform/model_ollama/ollama_provider.mbt:130-185](file://src/platform/model_ollama/ollama_provider.mbt#L130-L185)
- [src/platform/model_azure/azure_provider.mbt:92-125](file://src/platform/model_azure/azure_provider.mbt#L92-L125)

**章节来源**
- [src/api/spi/model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [src/platform/model_openai/provider.mbt:186-197](file://src/platform/model_openai/provider.mbt#L186-L197)
- [src/platform/model_anthropic/provider.mbt:310-324](file://src/platform/model_anthropic/provider.mbt#L310-L324)

## 依赖关系分析

```mermaid
classDiagram
class ModelProvider {
+capabilities() ModelCapabilities
+complete(request, cancel) Result[ModelResponse, SpiError]
}
class OpenAiProvider {
-config
-transport
+capabilities() ModelCapabilities
+complete(request, cancel) Result[ModelResponse, SpiError]
}
class AnthropicProvider {
-config
-transport
+capabilities() ModelCapabilities
+complete(request, cancel) Result[ModelResponse, SpiError]
}
class GeminiProvider {
-config
-transport
+capabilities() ModelCapabilities
+complete(request, cancel) Result[ModelResponse, SpiError]
}
class OllamaProvider {
-config
-chat_url
-headers
-transport
+capabilities() ModelCapabilities
+complete(request, cancel) Result[ModelResponse, SpiError]
}
class AzureProvider {
-config
-transport
+capabilities() ModelCapabilities
+complete(request, cancel) Result[ModelResponse, SpiError]
}
ModelProvider <|.. OpenAiProvider
ModelProvider <|.. AnthropicProvider
ModelProvider <|.. GeminiProvider
ModelProvider <|.. OllamaProvider
ModelProvider <|.. AzureProvider
```

**图表来源**
- [src/api/spi/model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [src/platform/model_openai/provider.mbt:16-29](file://src/platform/model_openai/provider.mbt#L16-L29)
- [src/platform/model_anthropic/provider.mbt:23-50](file://src/platform/model_anthropic/provider.mbt#L23-L50)
- [src/platform/model_gemini/gemini.mbt:68-86](file://src/platform/model_gemini/gemini.mbt#L68-L86)
- [src/platform/model_ollama/ollama_provider.mbt:42-53](file://src/platform/model_ollama/ollama_provider.mbt#L42-L53)
- [src/platform/model_azure/azure_provider.mbt:30-43](file://src/platform/model_azure/azure_provider.mbt#L30-L43)

适配器之间的耦合较低，共同依赖 SPI 和数据类型，并通过统一的 HTTP 错误分类与上层交互。

**章节来源**
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/platform/model_openai/provider.mbt:1-228](file://src/platform/model_openai/provider.mbt#L1-L228)
- [src/platform/model_anthropic/provider.mbt:1-324](file://src/platform/model_anthropic/provider.mbt#L1-L324)
- [src/platform/model_gemini/gemini.mbt:1-453](file://src/platform/model_gemini/gemini.mbt#L1-L453)
- [src/platform/model_ollama/ollama_provider.mbt:1-210](file://src/platform/model_ollama/ollama_provider.mbt#L1-L210)
- [src/platform/model_azure/azure_provider.mbt:1-251](file://src/platform/model_azure/azure_provider.mbt#L1-L251)

## 性能与可靠性考虑

- **同步单次调用**：`complete` 是同步方法，每次调用只做一次 HTTP 交换，避免适配器内部隐藏异步循环或重试。
- **取消优先**：取消令牌在请求前、传输中和请求后都被检查，确保取消语义不被响应掩盖。
- **错误分类稳定**：HTTP 失败使用固定格式，便于上层按类别决策，例如区分超时、限流、认证失败和协议错误。
- **能力保守声明**：OpenAI 默认能力保守，避免误报工具或结构化输出；其他适配器也只在协议确实支持时才声明能力。
- **资源上限保护**：模型名、API 密钥、部署名等输入都有长度和字符集校验，防止路径注入或过大负载。
- **重试归属明确**：重试、退避、预算和事件上报由 `app/runner` 负责，适配器不越权。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南

常见问题和定位建议：

| 现象 | 可能原因 | 排查方向 |
|---|---|---|
| 立即返回 `Cancelled` | 取消令牌已触发 | 检查调用方是否过早取消或取消传播是否正确。 |
| 返回 `InvalidArgument` | 模型名、API 密钥、默认模型或能力非法 | 查看对应适配器的构造函数和校验逻辑。 |
| 返回 `Provider` 且带 HTTP 状态 | 远端返回非成功状态 | 检查 `retry_after_ms` 和状态分类，结合上层重试策略。 |
| 返回 `Provider` 且协议错误 | JSON 解析失败或缺少必填字段 | 检查请求体和响应结构是否符合适配器映射。 |
| 认证失败 | API 密钥缺失、为空或含控制字符 | 检查配置和请求头注入逻辑。 |
| 模型名被拒绝 | 不是安全的 URL 片段 | 检查 Gemini 规范化、Azure 部署名或 OpenAI 默认模型。 |

**章节来源**
- [src/platform/model_openai/provider.mbt:53-103](file://src/platform/model_openai/provider.mbt#L53-L103)
- [src/platform/model_anthropic/provider.mbt:52-108](file://src/platform/model_anthropic/provider.mbt#L52-L108)
- [src/platform/model_gemini/gemini.mbt:88-152](file://src/platform/model_gemini/gemini.mbt#L88-L152)
- [src/platform/model_ollama/ollama_provider.mbt:55-113](file://src/platform/model_ollama/ollama_provider.mbt#L55-L113)
- [src/platform/model_azure/azure_provider.mbt:65-80](file://src/platform/model_azure/azure_provider.mbt#L65-L80)

## 结论

MoonBit 的模型提供商体系以 `ModelProvider` SPI 为核心，将统一请求响应抽象、取消语义、错误分类和能力声明集中在接口层，而将协议细节收敛在各平台适配器中。OpenAI、Anthropic、Gemini、Ollama 和 Azure OpenAI 适配器共享相同的调用契约，但在认证方式、模型或部署名解析、消息映射和响应解析上各有适配策略。重试、负载均衡和故障转移应放在上层编排，而不是适配器内部。这样既保证了安全性、可测试性和可观测性，也为新增提供商提供了清晰的扩展点。

[本节为总结，不直接分析具体文件]

## 附录：注册与使用示例路径

由于本仓库未提供完整的装配入口文件，以下给出在现有代码结构中注册和使用不同提供商的推荐路径：

| 目标 | 参考文件 |
|---|---|
| 理解 SPI 接口 | [src/api/spi/model.mbt](file://src/api/spi/model.mbt) |
| 注册 OpenAI 兼容提供商 | [src/platform/model_openai/provider.mbt](file://src/platform/model_openai/provider.mbt)、[src/platform/model_openai/config.mbt](file://src/platform/model_openai/config.mbt) |
| 注册 Anthropic 提供商 | [src/platform/model_anthropic/provider.mbt](file://src/platform/model_anthropic/provider.mbt)、[src/platform/model_anthropic/config.mbt](file://src/platform/model_anthropic/config.mbt) |
| 注册 Gemini 提供商 | [src/platform/model_gemini/gemini.mbt](file://src/platform/model_gemini/gemini.mbt) |
| 注册 Ollama 提供商 | [src/platform/model_ollama/ollama_provider.mbt](file://src/platform/model_ollama/ollama_provider.mbt)、[src/platform/model_ollama/ollama_config.mbt](file://src/platform/model_ollama/ollama_config.mbt) |
| 注册 Azure OpenAI 提供商 | [src/platform/model_azure/azure_provider.mbt](file://src/platform/model_azure/azure_provider.mbt)、[src/platform/model_azure/azure_config.mbt](file://src/platform/model_azure/azure_config.mbt) |
| 注入模型服务 | [src/app/usecases/dto.mbt](file://src/app/usecases/dto.mbt) |

### 自定义提供商开发指南

若要新增一个模型提供商，建议遵循以下步骤：

1. **实现 `ModelProvider`**：提供 `capabilities` 和 `complete`。
2. **保持单次尝试**：不要在适配器内重试；让上层决定重试和退避。
3. **使用统一错误**：取消返回 `Cancelled`，其他失败返回 `SpiError::Provider`。
4. **安全处理密钥**：密钥只放入内存请求头，不进入日志、URL、查询串或错误详情。
5. **声明真实能力**：不要硬编码模型名、价格或隐式能力。
6. **提供私有传输接缝**：生产使用 `@local.send_http`，测试注入假传输。
7. **在装配层注册**：将新提供商实例注入 `Services.model`，使用例层保持无关。

**章节来源**
- [src/api/spi/model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [src/platform/model_openai/provider.mbt:16-29](file://src/platform/model_openai/provider.mbt#L16-L29)
- [src/platform/model_anthropic/provider.mbt:23-50](file://src/platform/model_anthropic/provider.mbt#L23-L50)
- [src/platform/model_gemini/gemini.mbt:68-86](file://src/platform/model_gemini/gemini.mbt#L68-L86)
- [src/platform/model_ollama/ollama_provider.mbt:42-53](file://src/platform/model_ollama/ollama_provider.mbt#L42-L53)
- [src/platform/model_azure/azure_provider.mbt:30-43](file://src/platform/model_azure/azure_provider.mbt#L30-L43)
- [src/app/usecases/dto.mbt:20-41](file://src/app/usecases/dto.mbt#L20-L41)