# ModelProvider 接口

<cite>
**本文引用的文件**
- [src/api/spi/model.mbt](file://src/api/spi/model.mbt)
- [src/api/spi/error.mbt](file://src/api/spi/error.mbt)
- [src/platform/model_openai/provider.mbt](file://src/platform/model_openai/provider.mbt)
- [src/platform/model_openai/wire.mbt](file://src/platform/model_openai/wire.mbt)
- [src/platform/model_anthropic/provider.mbt](file://src/platform/model_anthropic/provider.mbt)
- [src/platform/model_anthropic/wire.mbt](file://src/platform/model_anthropic/wire.mbt)
- [src/platform/model_gemini/gemini.mbt](file://src/platform/model_gemini/gemini.mbt)
- [src/platform/model_gemini/gemini_wire.mbt](file://src/platform/model_gemini/gemini_wire.mbt)
- [src/api/session/assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心数据结构与契约](#核心数据结构与契约)
4. [ModelProvider 接口语义](#modelprovider-接口语义)
5. [取消令牌、预算控制与重试策略](#取消令牌预算控制与重试策略)
6. [具体提供商实现示例](#具体提供商实现示例)
7. [依赖关系分析](#依赖关系分析)
8. [性能与兼容性说明](#性能与兼容性说明)
9. [故障排查指南](#故障排查指南)
10. [结论](#结论)

## 简介

`ModelProvider` 是模型扩展边界，用于把上层应用与不同大语言模型提供商解耦。它定义了一组不可变的请求、响应和元数据对象，以及一个同步的 `complete` 方法。所有平台适配器都必须实现该接口，但不得自行决定重试：一次失败直接返回错误，由调用方负责预算、重试和事件上报。

本文件面向希望理解或实现 `ModelProvider` 接口的开发者，包括：

- 接口中每个数据结构的字段含义、取值约束和构造方式。
- `complete` 方法的调用顺序、参数校验、返回值格式和错误分类。
- 取消令牌如何影响单次调用。
- OpenAI、Anthropic、Gemini 等适配器的差异点。
- 版本兼容性、性能注意事项和常见问题处理建议。

## 项目结构

`ModelProvider` 相关代码分布在 SPI 定义层和各平台适配器层：

```mermaid
graph TB
Spi["SPI 定义<br/>Message / MessageRole / ModelRequest / ModelResponse / Usage / FinishReason / ModelCapabilities"]
Error["SPI 错误类型<br/>SpiError"]
OpenAi["OpenAI 适配器<br/>OpenAiProvider"]
Anthropic["Anthropic 适配器<br/>AnthropicProvider"]
Gemini["Gemini 适配器<br/>GeminiProvider"]
Local["本地网络抽象<br/>NetworkConfig / HttpRequest / HttpResponse / HttpError"]
Runner["调用方<br/>预算、重试、记录与回放"]
Spi --> OpenAi
Spi --> Anthropic
Spi --> Gemini
Error --> Spi
OpenAi --> Local
Anthropic --> Local
Gemini --> Local
Runner --> Spi
Runner --> OpenAi
Runner --> Anthropic
Runner --> Gemini
```

**图表来源**
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/platform/model_openai/provider.mbt:1-228](file://src/platform/model_openai/provider.mbt#L1-L228)
- [src/platform/model_anthropic/provider.mbt:1-324](file://src/platform/model_anthropic/provider.mbt#L1-L324)
- [src/platform/model_gemini/gemini.mbt:1-453](file://src/platform/model_gemini/gemini.mbt#L1-L453)

**章节来源**
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 核心数据结构与契约

### Message 与 MessageRole

`Message` 表示一条聊天消息，包含角色、内容和可选名称。`content` 不能为空；空内容会在构造时返回无效参数错误。`MessageRole` 支持 `System`、`User`、`Assistant`、`Tool` 四种角色，并提供字符串序列化方法。

| 字段 | 类型 | 是否必填 | 约束 |
|---|---|---|---|
| `role` | `MessageRole` | 是 | 必须为已定义的角色之一 |
| `content` | `String` | 是 | 长度必须大于零 |
| `name` | `String?` | 否 | 可选名称，部分提供商对工具消息不转发 |

**章节来源**
- [src/api/spi/model.mbt:10-64](file://src/api/spi/model.mbt#L10-L64)

### Usage

`Usage` 表示 token 用量。三个计数都非负，且由构造函数统一校验。若任一计数为负数，构造会返回无效参数错误。

| 字段 | 类型 | 约束 |
|---|---|---|
| `input_tokens` | `Int32` | 必须大于等于零 |
| `output_tokens` | `Int32` | 必须大于等于零 |
| `total_tokens` | `Int32` | 必须大于等于零 |

**章节来源**
- [src/api/spi/model.mbt:70-110](file://src/api/spi/model.mbt#L70-L110)

### FinishReason

`FinishReason` 描述模型完成原因。已知值包括停止、达到长度限制、内容过滤、工具调用，以及未知原因的扩展分支。

| 取值 | 含义 |
|---|---|
| `Stop` | 正常停止 |
| `Length` | 达到输出长度限制 |
| `ContentFilter` | 被内容安全策略拦截 |
| `ToolCalls` | 模型请求工具调用 |
| `Other(String)` | 提供商返回的未知原因 |

**章节来源**
- [src/api/spi/model.mbt:112-132](file://src/api/spi/model.mbt#L112-L132)

### ModelCapabilities

`ModelCapabilities` 是纯数据，声明提供商的能力上限。它没有内部不变量检查，但各适配器在构造时会拒绝负数的能力值。

| 字段 | 含义 |
|---|---|
| `max_input_tokens` | 最大输入 token 数 |
| `max_output_tokens` | 最大输出 token 数 |
| `context_window` | 上下文窗口大小 |
| `supports_tools` | 是否声明原生工具能力 |
| `supports_structured_output` | 是否声明结构化输出能力 |

**章节来源**
- [src/api/spi/model.mbt:134-143](file://src/api/spi/model.mbt#L134-L143)

### ModelRequest

`ModelRequest` 是一次完整补全请求，包含请求标识、模型名、可选修订、schema、语言、温度、最大输出 token 和消息列表。构造器会校验请求标识、模型名、消息列表、温度和最大输出 token。

| 字段 | 类型 | 约束 |
|---|---|---|
| `request_id` | `String` | 不能为空 |
| `model` | `String` | 不能为空 |
| `revision` | `String?` | 可选，仅用于记录与指纹 |
| `schema` | `String?` | 可选，仅用于记录与协议映射 |
| `language` | `String?` | 可选，仅用于记录与本地化 |
| `temperature` | `Double?` | 可选，必须在 `[0.0, 2.0]` |
| `max_output_tokens` | `Int32?` | 可选，必须大于等于零 |
| `messages` | `Array[Message]` | 不能为空 |

`ModelRequest::fingerprint` 生成确定性指纹，用于离线回放匹配。

**章节来源**
- [src/api/spi/model.mbt:149-283](file://src/api/spi/model.mbt#L149-L283)

### ModelResponse

`ModelResponse` 表示一次成功的补全结果。文本可以为空，但成功响应不会因错误而伪造空文本；空文本配合 `Length` 是合法响应。`usage` 和 `usage_estimated` 始终存在。

| 字段 | 类型 | 含义 |
|---|---|---|
| `text` | `String` | 模型输出文本 |
| `finish_reason` | `FinishReason` | 完成原因 |
| `usage` | `Usage` | 实际或估计用量 |
| `usage_estimated` | `Bool` | 用量是否为估计值 |

**章节来源**
- [src/api/spi/model.mbt:285-325](file://src/api/spi/model.mbt#L285-L325)

## ModelProvider 接口语义

`ModelProvider` 是一个开放包可见的 trait，允许下游平台适配器实现。它只暴露两个成员：

| 成员 | 签名要点 | 语义 |
|---|---|---|
| `capabilities` | 无参，返回 `ModelCapabilities` | 声明当前提供商或模型的能力 |
| `complete` | 接收 `ModelRequest` 和泛型取消令牌，返回 `Result[ModelResponse, SpiError]` | 执行一次补全 |

关键语义如下：

1. **一次调用对应一次尝试**。适配器不得自行重试。
2. **失败必须返回错误**。不得返回空文本的成功响应来掩盖失败。
3. **取消令牌优先**。如果令牌已取消，应在发起网络请求前返回 `Cancelled`。
4. **取消不是可重试提供者错误**。取消应返回 `SpiError::Cancelled`，而不是 `SpiError::Provider`。
5. **能力查询可以重复调用**。能力是静态声明，不应触发网络 I/O。
6. **泛型取消令牌**用于绕过 MoonBit trait 不能作为一等类型的限制。

```mermaid
classDiagram
class ModelProvider {
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse, SpiError~
}
class OpenAiProvider {
-config
-transport
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse, SpiError~
}
class AnthropicProvider {
-config
-transport
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse, SpiError~
}
class GeminiProvider {
-config
-transport
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse, SpiError~
}
ModelProvider <|.. OpenAiProvider
ModelProvider <|.. AnthropicProvider
ModelProvider <|.. GeminiProvider
```

**图表来源**
- [src/api/spi/model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)
- [src/platform/model_openai/provider.mbt:213-228](file://src/platform/model_openai/provider.mbt#L213-L228)
- [src/platform/model_anthropic/provider.mbt:211-308](file://src/platform/model_anthropic/provider.mbt#L211-L308)
- [src/platform/model_gemini/gemini.mbt:182-263](file://src/platform/model_gemini/gemini.mbt#L182-L263)

**章节来源**
- [src/api/spi/model.mbt:335-358](file://src/api/spi/model.mbt#L335-L358)

## 取消令牌、预算控制与重试策略

### 取消令牌使用方式

`complete` 的取消令牌是一个泛型类型，要求实现 `CancellationToken`。典型行为如下：

1. 进入 `complete` 后立即检查 `is_cancelled()`。
2. 如果已取消，立即返回 `SpiError::Cancelled`，不构建也不发送请求。
3. 将 `is_cancelled` 作为谓词传给底层 HTTP 客户端，使在途请求可以被中止。
4. 传输完成后再次检查取消状态；即使服务端返回了响应，只要调用方已取消，也应返回 `Cancelled`。

```mermaid
flowchart TD
Start["进入 complete"] --> CheckBefore["检查取消令牌"]
CheckBefore --> Cancelled{"已取消?"}
Cancelled --> |是| ReturnCancelled["返回 Cancelled"]
Cancelled --> |否| BuildRequest["构建并发送请求"]
BuildRequest --> Transport["底层 HTTP 交换"]
Transport --> CheckAfter["再次检查取消令牌"]
CheckAfter --> CancelledAfter{"已取消?"}
CancelledAfter --> |是| ReturnCancelled
CancelledAfter --> |否| ParseResponse["解析响应"]
ParseResponse --> Success["返回 ModelResponse"]
ParseResponse --> Failure["返回 Provider 或协议错误"]
```

**图表来源**
- [src/platform/model_openai/provider.mbt:120-162](file://src/platform/model_openai/provider.mbt#L120-L162)
- [src/platform/model_anthropic/provider.mbt:237-308](file://src/platform/model_anthropic/provider.mbt#L237-L308)
- [src/platform/model_gemini/gemini.mbt:202-251](file://src/platform/model_gemini/gemini.mbt#L202-L251)

### 预算控制机制

预算控制不在 `ModelProvider` 内部实现。适配器只报告 `Usage` 和 `usage_estimated`。上层 runner 根据用量决定是否继续分配预算。

- 精确用量：当提供商返回有效 token 计数时，`usage_estimated` 为假。
- 估计用量：当缺少或无法解析用量时，适配器返回零用量并标记为估计，而不是抛出异常或伪造精确数字。
- 某些提供商对缺失的 `max_output_tokens` 有额外要求，例如 Anthropic 要求请求或配置中至少有一个正的最大输出 token。

**章节来源**
- [src/api/spi/model.mbt:70-110](file://src/api/spi/model.mbt#L70-L110)
- [src/platform/model_anthropic/provider.mbt:166-201](file://src/platform/model_anthropic/provider.mbt#L166-L201)
- [src/platform/model_anthropic/wire.mbt:240-275](file://src/platform/model_anthropic/wire.mbt#L240-L275)

### 重试策略

重试策略属于调用方，不属于适配器：

- 适配器只做一次网络交换。
- 超时、连接失败、非 2xx 状态、协议解析失败都会返回 `SpiError`。
- 取消单独归类为 `Cancelled`。
- 其他失败通常归类为 `SpiError::Provider`，其中包含可被上层解析的错误编码。

**章节来源**
- [src/api/spi/model.mbt:1-4](file://src/api/spi/model.mbt#L1-L4)
- [src/platform/model_openai/provider.mbt:1-14](file://src/platform/model_openai/provider.mbt#L1-L14)
- [src/platform/model_anthropic/provider.mbt:1-21](file://src/platform/model_anthropic/provider.mbt#L1-L21)
- [src/platform/model_gemini/gemini.mbt:1-8](file://src/platform/model_gemini/gemini.mbt#L1-L8)

## 具体提供商实现示例

### OpenAI 兼容适配器

OpenAI 适配器通过 `OpenAiProvider` 实现 `ModelProvider`。它使用 Chat Completions 端点，并在构造时验证 API key、默认模型和能力值。

| 关注点 | 行为 |
|---|---|
| 端点 | 追加 `/chat/completions` |
| 认证 | 可选 `Authorization: Bearer` 头 |
| 消息 | 转发 role、content，非 Tool 消息转发 name |
| schema | 存在时发送保守的 `json_object` response format |
| 取消 | 入参前检查、传输中传递、出参后重检 |
| 错误 | 取消返回 `Cancelled`，其他错误包装为 `Provider` |

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Provider as "OpenAiProvider"
participant Wire as "OpenAI 协议映射"
participant Transport as "HTTP 传输"
Caller->>Provider : complete(request, cancel)
Provider->>Provider : 检查取消令牌
Provider->>Wire : encode_chat_request(request, model)
Wire-->>Provider : JSON 请求体
Provider->>Transport : send_http(network, request, is_cancelled)
Transport-->>Provider : HttpResponse 或 HttpError
Provider->>Wire : parse_chat_response(body, status)
Wire-->>Provider : ModelResponse 或 ProtocolError
Provider-->>Caller : Result[ModelResponse, SpiError]
```

**图表来源**
- [src/platform/model_openai/provider.mbt:120-162](file://src/platform/model_openai/provider.mbt#L120-L162)
- [src/platform/model_openai/wire.mbt:65-91](file://src/platform/model_openai/wire.mbt#L65-L91)
- [src/platform/model_openai/wire.mbt:128-176](file://src/platform/model_openai/wire.mbt#L128-L176)

**章节来源**
- [src/platform/model_openai/provider.mbt:1-228](file://src/platform/model_openai/provider.mbt#L1-L228)
- [src/platform/model_openai/wire.mbt:1-337](file://src/platform/model_openai/wire.mbt#L1-L337)

### Anthropic 适配器

Anthropic 适配器使用 Messages API。它对 `max_tokens` 的要求更严格：请求中的 `max_output_tokens` 为正数时优先使用，否则回退到配置中的能力默认值；两者都不可用则返回无效参数错误。

| 关注点 | 行为 |
|---|---|
| 端点 | 追加 `/v1/messages` |
| 认证 | 可选 `x-api-key` 头 |
| System 消息 | 合并到顶层 `system` 字段 |
| Tool 消息 | 转为 user 文本，因为 SPI 不携带工具定义 |
| 结构化输出 | 不声明，始终报告 `supports_structured_output = false` |
| 取消 | 入参前、传输中、出参后均检查 |
| 错误 | 取消返回 `Cancelled`，其他错误包装为 `Provider` |

**章节来源**
- [src/platform/model_anthropic/provider.mbt:1-324](file://src/platform/model_anthropic/provider.mbt#L1-L324)
- [src/platform/model_anthropic/wire.mbt:1-276](file://src/platform/model_anthropic/wire.mbt#L1-L276)

### Gemini 适配器

Gemini 适配器使用 `generateContent`。模型名会被规范化为单个 URL 路径段，防止路径注入。API key 必须存在，且不能包含空白或控制字符。

| 关注点 | 行为 |
|---|---|
| 端点 | 追加 `/v1beta/models/{model}:generateContent` |
| 认证 | 必须使用 `x-goog-api-key` 头 |
| 模型名 | 去除 `models/` 前缀，限制长度和字符集 |
| System 消息 | 放入 `systemInstruction.parts[0].text` |
| Tool 消息 | 不支持，直接返回无效参数错误 |
| 结构化输出 | 提供 schema 时设置 `responseMimeType = application/json` |
| 取消 | 入参前、传输中、出参后均检查 |
| 错误 | 取消返回 `Cancelled`，其他错误按 Google 错误信封分类 |

**章节来源**
- [src/platform/model_gemini/gemini.mbt:1-453](file://src/platform/model_gemini/gemini.mbt#L1-L453)
- [src/platform/model_gemini/gemini_wire.mbt:1-361](file://src/platform/model_gemini/gemini_wire.mbt#L1-L361)

### 自定义提供商实现步骤

若要新增一个提供商，建议遵循以下流程：

1. 定义私有配置结构，保存网络配置、密钥、默认模型和能力。
2. 在构造阶段校验密钥、默认模型和能力，返回 `InvalidArgument` 而不是 panic。
3. 实现 `capabilities`，如实声明能力，不要谎报未支持的特性。
4. 实现 `complete`，保持“一次尝试、先查取消、再建请求、再发请求、最后解析”的顺序。
5. 将取消令牌传递给底层 HTTP 客户端。
6. 将取消映射为 `SpiError::Cancelled`。
7. 将其他错误映射为 `SpiError::Provider`，并确保错误信息不包含密钥、完整 URL、请求头或响应体。
8. 将提供商特有的 finish reason 映射到 SPI 的 `FinishReason`。
9. 将 token 计数映射到 `Usage`，缺失时标记为估计。

**章节来源**
- [src/platform/model_openai/provider.mbt:53-103](file://src/platform/model_openai/provider.mbt#L53-L103)
- [src/platform/model_anthropic/provider.mbt:52-108](file://src/platform/model_anthropic/provider.mbt#L52-L108)
- [src/platform/model_gemini/gemini.mbt:88-152](file://src/platform/model_gemini/gemini.mbt#L88-L152)

## 依赖关系分析

`ModelProvider` 位于 SPI 层，平台适配器依赖它，而调用方通过装配层选择具体提供商。

```mermaid
graph LR
Assembly["装配层<br/>ProviderKind / ModelDispatcher"]
Spi["SPI<br/>ModelProvider"]
OpenAi["OpenAI 适配器"]
Anthropic["Anthropic 适配器"]
Gemini["Gemini 适配器"]
Ollama["Ollama 适配器"]
Azure["Azure 适配器"]
Assembly --> Spi
Assembly --> OpenAi
Assembly --> Anthropic
Assembly --> Gemini
Assembly --> Ollama
Assembly --> Azure
OpenAi --> Spi
Anthropic --> Spi
Gemini --> Spi
```

**图表来源**
- [src/api/session/assembly_trusted.mbt:29-42](file://src/api/session/assembly_trusted.mbt#L29-L42)
- [src/api/session/assembly_trusted.mbt:219-241](file://src/api/session/assembly_trusted.mbt#L219-L241)

**章节来源**
- [src/api/session/assembly_trusted.mbt:29-77](file://src/api/session/assembly_trusted.mbt#L29-L77)
- [src/api/session/assembly_trusted.mbt:219-241](file://src/api/session/assembly_trusted.mbt#L219-L241)

## 性能与兼容性说明

### 性能建议

1. **避免在 `complete` 中重试**。重试应由上层 runner 控制，以便统一预算、退避和指标。
2. **尽早检查取消令牌**。减少不必要的请求构建和网络 I/O。
3. **复用能力查询结果**。`capabilities` 是静态声明，适合缓存。
4. **谨慎处理大响应**。token 计数可能很大，适配器应做范围校验，避免溢出。
5. **不要在错误信息中打印敏感数据**。密钥、URL、请求头和响应体都应被忽略或脱敏。
6. **JSON 解析失败应视为协议错误**。不要静默降级为成功响应。

### 版本兼容性

- `ModelProvider` 在 `api:spi@v2` 下冻结。trait 的方法集合和语义保持不变。
- `pub(open)` 允许下游 `platform/**` 适配器实现 trait，同时阻止普通包随意替换。
- 各适配器的 wire 格式是平台特定契约，但对外统一收敛到 SPI DTO。
- 上游不应依赖某个提供商特有的字段；跨提供商差异应通过 `ModelCapabilities` 和 `FinishReason::Other` 表达。

**章节来源**
- [src/api/spi/model.mbt:339-347](file://src/api/spi/model.mbt#L339-L347)

## 故障排查指南

### 常见错误及处理方式

| 现象 | 可能原因 | 建议处理 |
|---|---|---|
| 返回 `Cancelled` | 取消令牌已触发，或传输中被取消 | 上层应视为本次尝试失败，不消费预算 |
| 返回 `InvalidArgument` | 请求标识、模型、消息、温度或 token 超限 | 检查调用方构造逻辑 |
| 返回 `Provider` | 网络错误、非 2xx、协议解析失败 | 由上层根据错误编码决定重试或放弃 |
| 用量为估计值 | 提供商未返回或无法解析 token 计数 | 预算层应按估计值保守结算 |
| Gemini 报模型名非法 | 模型名包含不允许的字符或超过长度 | 规范化后再传入 |
| Anthropic 报 `max_output_tokens` 必需 | 请求和配置都没有正的最大输出 token | 显式传入或使用能力默认值 |
| Gemini 报不支持 tool 消息 | 适配器未声明工具能力 | 移除 Tool 消息或改用支持的工具适配器 |

### 调试建议

1. 先判断错误类别：`Cancelled`、`InvalidArgument`、`Provider`。
2. 如果是 `Provider`，查看错误编码中的状态码和重试类别。
3. 检查 `usage_estimated`，确认预算层是否收到精确用量。
4. 检查 `finish_reason`，区分正常停止、长度限制和内容过滤。
5. 对于协议解析失败，不要重新发送相同请求，应先修复请求构造。

**章节来源**
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/platform/model_openai/wire.mbt:128-260](file://src/platform/model_openai/wire.mbt#L128-L260)
- [src/platform/model_anthropic/wire.mbt:180-276](file://src/platform/model_anthropic/wire.mbt#L180-L276)
- [src/platform/model_gemini/gemini_wire.mbt:78-246](file://src/platform/model_gemini/gemini_wire.mbt#L78-L246)

## 结论

`ModelProvider` 通过一组不可变 DTO 和一个同步 `complete` 方法，把模型调用从上层应用中剥离出来。它明确划分了职责：

- SPI 层定义数据契约和错误类型。
- 平台适配器负责协议映射、取消传播和安全错误编码。
- 调用方负责预算、重试、记录和回放。

实现新提供商时，应坚持一次尝试、严格校验、取消优先、错误透明、用量诚实的原则。这样既能保证多提供商一致性，也能让上层以稳定方式管理成本、性能和可靠性。