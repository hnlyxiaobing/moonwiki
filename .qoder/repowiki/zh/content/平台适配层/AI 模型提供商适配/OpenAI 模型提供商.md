# OpenAI 模型提供商

<cite>
**本文引用的文件**   
- [provider.mbt](file://src/platform/model_openai/provider.mbt)
- [config.mbt](file://src/platform/model_openai/config.mbt)
- [wire.mbt](file://src/platform/model_openai/wire.mbt)
- [model.mbt](file://src/api/spi/model.mbt)
- [http.mbt](file://src/platform/local/http.mbt)
- [network_config.mbt](file://src/platform/local/network_config.mbt)
- [assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt)
- [retry.mbt](file://src/app/usecases/retry.mbt)
- [pipeline.mbt](file://src/app/usecases/pipeline.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与网络配置](#性能与网络配置)
8. [安全与隐私](#安全与隐私)
9. [重试、取消与预算控制](#重试取消与预算控制)
10. [故障排除指南](#故障排除指南)
11. [最佳实践](#最佳实践)
12. [结论](#结论)

## 简介

OpenAI 模型提供商是 MoonWiki 平台中实现 `@spi.ModelProvider` SPI 接口的适配器，负责把内部统一的聊天请求转换为 OpenAI 兼容的 Chat Completions HTTP 调用，并把成功响应解析为 SPI 响应。该实现遵循“适配器不重试”的设计：每次 `complete` 只发起一次 HTTP 交换，重试、退避、预算结算和事件上报由应用层运行器负责。

本文件面向两类读者：

- **使用者**：需要配置 `api_key`、`default_model`、`capabilities`、代理、CA 证书、超时和取消令牌的应用集成者。
- **维护者**：需要理解请求/响应映射、错误分类、取消传播、预算预留与重试边界的代码维护者。

## 项目结构

OpenAI 提供商相关代码集中在 `platform/model_openai` 包中，并与 `api/spi`、`platform/local` 以及 `app/usecases` 协作：

```mermaid
graph TB
SPI["SPI 模型接口<br/>Message / ModelRequest / ModelResponse"] --> Provider["OpenAiProvider<br/>SPI 适配器"]
Config["OpenAiConfig<br/>可信配置"] --> Provider
Wire["Wire 映射<br/>Chat Completions 编解码"] --> Provider
LocalHttp["本地 HTTP 客户端<br/>send_http / HttpRequest / HttpResponse"] --> Provider
Network["NetworkConfig<br/>base_url / proxy / timeout / CA"] --> LocalHttp
Assembly["会话装配根<br/>构建 OpenAiConfig 与 Provider"] --> Provider
Runner["应用运行器<br/>重试 / 预算 / 取消"] --> Provider
```

**图表来源**
- [provider.mbt:16-29](file://src/platform/model_openai/provider.mbt#L16-L29)
- [config.mbt:31-52](file://src/platform/model_openai/config.mbt#L31-L52)
- [wire.mbt:1-13](file://src/platform/model_openai/wire.mbt#L1-L13)
- [http.mbt:1-35](file://src/platform/local/http.mbt#L1-L35)
- [network_config.mbt:1-14](file://src/platform/local/network_config.mbt#L1-L14)
- [assembly_trusted.mbt:305-330](file://src/api/session/assembly_trusted.mbt#L305-L330)
- [retry.mbt:1-18](file://src/app/usecases/retry.mbt#L1-L18)

**章节来源**
- [provider.mbt:1-29](file://src/platform/model_openai/provider.mbt#L1-L29)
- [config.mbt:1-10](file://src/platform/model_openai/config.mbt#L1-L10)
- [wire.mbt:1-13](file://src/platform/model_openai/wire.mbt#L1-L13)

## 核心组件

OpenAI 提供商由三个职责清晰的模块组成：

| 组件 | 职责 | 关键行为 |
|---|---|---|
| `OpenAiConfig` | 保存可信配置 | 持有已验证的网络配置、内存 API key、可选默认模型和声明能力；不读取环境变量或文件系统 |
| `OpenAiProvider` | 实现 `@spi.ModelProvider` | 校验配置、构造请求、发起单次 HTTP 调用、解析响应、映射错误 |
| `wire` | 协议映射 | 编码 Chat Completions 请求、解析 JSON 响应、提取文本/工具调用/用量/结束原因 |

### 配置对象

`OpenAiConfig` 是适配器的可信输入。它包含：

- `network`：已验证的 `@local.NetworkConfig`。
- `api_key`：内存中的 API key；`None` 表示不发送 `Authorization` 头。
- `default_model`：当请求未提供模型时的防御性回退。
- `capabilities`：对外暴露给调用方的模型能力。

若未显式传入 `capabilities`，则使用保守默认值：最大输入 token、最大输出 token、上下文窗口采用保守占位值，且明确不承诺工具调用和结构化输出。

**章节来源**
- [config.mbt:11-29](file://src/platform/model_openai/config.mbt#L11-L29)
- [config.mbt:31-73](file://src/platform/model_openai/config.mbt#L31-L73)

### 提供者对象

`OpenAiProvider` 持有配置和一个私有传输函数。生产环境使用 `@local.send_http`；白盒测试可以注入内存 fake，从而在不启动真实网络的情况下验证协议映射。

**章节来源**
- [provider.mbt:16-29](file://src/platform/model_openai/provider.mbt#L16-L29)
- [provider.mbt:31-51](file://src/platform/model_openai/provider.mbt#L31-L51)

### 协议映射

`wire` 模块只做纯协议转换：

- 请求侧：写入 `model`、`messages`，并在存在时写入 `temperature`、`max_tokens`、`response_format`。
- 响应侧：从 `choices[0].message.content` 或 `tool_calls` 提取结果，解析 `usage` 和 `finish_reason`。

**章节来源**
- [wire.mbt:1-13](file://src/platform/model_openai/wire.mbt#L1-L13)
- [wire.mbt:55-91](file://src/platform/model_openai/wire.mbt#L55-L91)
- [wire.mbt:120-176](file://src/platform/model_openai/wire.mbt#L120-L176)

## 架构总览

下图展示一次聊天补全请求在系统内的完整路径：

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Assembly as "会话装配根"
participant Provider as "OpenAiProvider"
participant Wire as "Wire 映射"
participant Http as "本地 HTTP 客户端"
participant Server as "OpenAI 兼容服务"
Caller->>Assembly : "构建 OpenAiConfig 并创建 Provider"
Assembly-->>Caller : "返回 ModelProvider"
Caller->>Provider : "complete(request, cancel)"
Provider->>Provider : "检查取消令牌"
Provider->>Wire : "编码 Chat Completions 请求"
Wire-->>Provider : "JSON 请求体"
Provider->>Http : "send_http(network, request, is_cancelled)"
Http->>Server : "POST /chat/completions"
Server-->>Http : "HTTP 响应"
Http-->>Provider : "HttpResponse"
Provider->>Wire : "解析响应"
Wire-->>Provider : "ModelResponse"
Provider-->>Caller : "Result[ModelResponse, SpiError]"
```

**图表来源**
- [assembly_trusted.mbt:305-330](file://src/api/session/assembly_trusted.mbt#L305-L330)
- [provider.mbt:113-162](file://src/platform/model_openai/provider.mbt#L113-L162)
- [wire.mbt:55-91](file://src/platform/model_openai/wire.mbt#L55-L91)
- [wire.mbt:120-176](file://src/platform/model_openai/wire.mbt#L120-L176)
- [http.mbt:498-524](file://src/platform/local/http.mbt#L498-L524)

## 详细组件分析

### SPI 接口与数据模型

`@spi.ModelProvider` 定义了两个方法：

- `capabilities`：返回模型能力。
- `complete`：执行一次补全，返回 `Result[ModelResponse, SpiError]`。

SPI 层还定义了消息角色、消息、用量、结束原因、请求和响应等数据结构。这些类型是适配器与上层之间的稳定契约。

```mermaid
classDiagram
class MessageRole {
+System
+User
+Assistant
+Tool
+to_string() String
}
class Message {
+role : MessageRole
+content : String
+name : String?
+make(role, content, name) Result
+role() MessageRole
+content() String
+name() String?
}
class Usage {
+input_tokens : Int32
+output_tokens : Int32
+total_tokens : Int32
+make(input, output, total) Result
+input_tokens() Int32
+output_tokens() Int32
+total_tokens() Int32
}
class FinishReason {
+Stop
+Length
+ContentFilter
+ToolCalls
+Other(String)
+to_string() String
}
class ModelCapabilities {
+max_input_tokens : Int32
+max_output_tokens : Int32
+context_window : Int32
+supports_tools : Bool
+supports_structured_output : Bool
}
class ModelRequest {
+request_id : String
+model : String
+revision : String?
+schema : String?
+language : String?
+temperature : Double?
+max_output_tokens : Int32?
+messages : Array[Message]
+make(...) Result
+fingerprint() String
}
class ModelResponse {
+text : String
+finish_reason : FinishReason
+usage : Usage
+usage_estimated : Bool
+make(text, finish_reason, usage, estimated) ModelResponse
}
class ModelProvider {
<<trait>>
+capabilities() ModelCapabilities
+complete(request, cancel) Result
}
ModelProvider --> ModelRequest : "接收"
ModelProvider --> ModelResponse : "返回"
ModelProvider --> ModelCapabilities : "声明"
ModelRequest --> Message : "包含"
ModelResponse --> FinishReason : "携带"
ModelResponse --> Usage : "携带"
```

**图表来源**
- [model.mbt:10-49](file://src/api/spi/model.mbt#L10-L49)
- [model.mbt:70-143](file://src/api/spi/model.mbt#L70-L143)
- [model.mbt:149-209](file://src/api/spi/model.mbt#L149-L209)
- [model.mbt:285-325](file://src/api/spi/model.mbt#L285-L325)
- [model.mbt:335-357](file://src/api/spi/model.mbt#L335-L357)

**章节来源**
- [model.mbt:1-5](file://src/api/spi/model.mbt#L1-L5)
- [model.mbt:335-357](file://src/api/spi/model.mbt#L335-L357)

### OpenAiProvider 实现细节

`OpenAiProvider::new` 执行本地配置校验：

- 若提供了 `api_key`，必须非空且不包含 ASCII 控制字符。
- 若提供了 `default_model`，必须非空。
- 声明的能力字段不得为负数。

`complete` 的核心流程如下：

1. 如果取消令牌已经触发，直接返回 `SpiError::Cancelled`。
2. 确定最终模型名：请求中的模型优先，否则回退到配置的默认模型。
3. 拼接 `/chat/completions` URL。
4. 编码请求体并构造请求头。
5. 通过传输函数发起单次 HTTP 调用。
6. 非成功状态码被编码为 `SpiError::Provider`。
7. 成功响应交给 `parse_chat_response` 解析。

```mermaid
flowchart TD
Start(["complete 入口"]) --> CheckCancel["检查取消令牌"]
CheckCancel --> Cancelled{"已取消?"}
Cancelled --> |是| ReturnCancelled["返回 Cancelled"]
Cancelled --> |否| ResolveModel["解析有效模型名"]
ResolveModel --> BuildUrl["拼接 Chat Completions URL"]
BuildUrl --> EncodeBody["编码请求体"]
EncodeBody --> BuildHeaders["构造请求头"]
BuildHeaders --> MakeRequest["构造 HttpRequest"]
MakeRequest --> SendHttp["调用 send_http"]
SendHttp --> Success{"HTTP 成功?"}
Success --> |否| EncodeFailure["编码 Provider 失败"]
Success --> |是| ParseResponse["解析 JSON 响应"]
ParseResponse --> ResponseOk{"解析成功?"}
ResponseOk --> |是| ReturnResponse["返回 ModelResponse"]
ResponseOk --> |否| ProtocolFailure["返回协议失败"]
EncodeFailure --> End(["结束"])
ReturnCancelled --> End
ReturnResponse --> End
ProtocolFailure --> End
```

**图表来源**
- [provider.mbt:113-162](file://src/platform/model_openai/provider.mbt#L113-L162)
- [provider.mbt:164-184](file://src/platform/model_openai/provider.mbt#L164-L184)
- [provider.mbt:186-197](file://src/platform/model_openai/provider.mbt#L186-L197)

**章节来源**
- [provider.mbt:53-103](file://src/platform/model_openai/provider.mbt#L53-L103)
- [provider.mbt:113-162](file://src/platform/model_openai/provider.mbt#L113-L162)
- [provider.mbt:164-197](file://src/platform/model_openai/provider.mbt#L164-L197)
- [provider.mbt:199-228](file://src/platform/model_openai/provider.mbt#L199-L228)

### Chat Completions 请求编码

请求编码遵循以下规则：

| 字段 | 是否发送 | 说明 |
|---|---|---|
| `model` | 始终 | 来自请求或默认模型 |
| `messages` | 始终 | 每个消息至少包含 `role` 和 `content` |
| `temperature` | 条件 | 请求提供时才发送 |
| `max_tokens` | 条件 | 请求提供时才发送 |
| `response_format` | 条件 | 存在 schema 时发送 `json_object` |
| `revision` | 不发送 | 属于缓存指纹和提示组装层 |
| `language` | 不发送 | 不属于协议字段 |
| 完整 JSON Schema | 不发送 | 仅发送保守的 `json_object` |

消息编码对 `tool` 角色不发送 `name`，因为 OpenAI tool-message 形状不接受 `name` 和 `tool_call_id`。

**章节来源**
- [wire.mbt:18-27](file://src/platform/model_openai/wire.mbt#L18-L27)
- [wire.mbt:39-53](file://src/platform/model_openai/wire.mbt#L39-L53)
- [wire.mbt:55-91](file://src/platform/model_openai/wire.mbt#L55-L91)
- [wire.mbt:93-114](file://src/platform/model_openai/wire.mbt#L93-L114)

### Chat Completions 响应解析

响应解析关注 `choices[0].message`：

- 如果 `content` 是字符串，则作为文本结果。
- 如果 `content` 为空但存在 `tool_calls`，则返回空文本并标记 `FinishReason::ToolCalls`。
- 如果既无文本也无工具调用，则返回协议失败。
- `usage` 缺失或字段不完整时，返回零用量并标记 `usage_estimated = true`。
- `finish_reason` 未知或缺失时，映射为 `FinishReason::Other`。

```mermaid
flowchart TD
Start(["解析响应"]) --> ParseJson["解析 JSON"]
ParseJson --> HasChoices{"存在 choices?"}
HasChoices --> |否| ErrorNoChoices["协议失败"]
HasChoices --> |是| FirstChoice["取 choices[0]"]
FirstChoice --> HasMessage{"存在 message?"}
HasMessage --> |否| ErrorNoMessage["协议失败"]
HasMessage --> |是| HasContent{"有 content?"}
HasContent --> |是| TextResult["文本结果"]
HasContent --> |否| HasToolCalls{"有 tool_calls?"}
HasToolCalls --> |是| ToolResult["工具调用结果"]
HasToolCalls --> |否| ErrorNeither["协议失败"]
TextResult --> ParseUsage["解析用量"]
ToolResult --> ParseUsage
ParseUsage --> FinishReason["映射结束原因"]
FinishReason --> ReturnResponse["返回 ModelResponse"]
ErrorNoChoices --> End(["结束"])
ErrorNoMessage --> End
ErrorNeither --> End
ReturnResponse --> End
```

**图表来源**
- [wire.mbt:120-176](file://src/platform/model_openai/wire.mbt#L120-L176)
- [wire.mbt:178-200](file://src/platform/model_openai/wire.mbt#L178-L200)
- [wire.mbt:202-245](file://src/platform/model_openai/wire.mbt#L202-L245)

**章节来源**
- [wire.mbt:120-176](file://src/platform/model_openai/wire.mbt#L120-L176)
- [wire.mbt:178-200](file://src/platform/model_openai/wire.mbt#L178-L200)
- [wire.mbt:202-260](file://src/platform/model_openai/wire.mbt#L202-L260)

### 错误处理与 Provider 失败编码

适配器不会把敏感信息放入错误字符串。所有 provider 失败都通过 `encode_provider_failure` 编码为固定格式：

```
<class>|<http_status>|<retry_after_ms>|<redacted_detail>
```

其中：

- `<class>` 来自 `RetryClass`。
- `<http_status>` 为 HTTP 状态码，没有响应时为 `0`。
- `<retry_after_ms>` 来自 `Retry-After`，受上限保护。
- `<redacted_detail>` 经过清理，不包含控制字符、换行符，且长度受限。

```mermaid
flowchart TD
Start(["Provider 失败"]) --> Classify["分类 RetryClass"]
Classify --> Encode["编码 Provider 失败"]
Encode --> Sanitize["清理 detail"]
Sanitize --> SpiError["包装为 SpiError::Provider"]
SpiError --> Runner["应用层按 class 决定重试"]
```

**图表来源**
- [http.mbt:313-344](file://src/platform/local/http.mbt#L313-L344)
- [http.mbt:366-398](file://src/platform/local/http.mbt#L366-L398)
- [http.mbt:416-455](file://src/platform/local/http.mbt#L416-L455)
- [provider.mbt:186-197](file://src/platform/model_openai/provider.mbt#L186-L197)

**章节来源**
- [provider.mbt:186-197](file://src/platform/model_openai/provider.mbt#L186-L197)
- [http.mbt:275-344](file://src/platform/local/http.mbt#L275-L344)
- [http.mbt:366-455](file://src/platform/local/http.mbt#L366-L455)

## 依赖关系分析

OpenAI 提供商依赖以下外部组件：

| 依赖 | 用途 | 耦合方式 |
|---|---|---|
| `@spi.ModelProvider` | 适配器契约 | 实现 trait |
| `@spi.ModelRequest` / `ModelResponse` | 请求与响应 | 数据转换 |
| `@local.NetworkConfig` | 网络配置 | 只读访问 |
| `@local.HttpRequest` / `HttpResponse` / `HttpError` | HTTP 抽象 | 构造与解析 |
| `@local.send_http` | 同步 HTTP 桥接 | 传输 seam |
| `@json.Json` | JSON 序列化与反序列化 | 协议映射 |

```mermaid
graph LR
SPI["@spi"] --> Provider["OpenAiProvider"]
Config["OpenAiConfig"] --> Provider
Wire["wire.mbt"] --> Provider
LocalHttp["@local.http"] --> Provider
Network["@local.network_config"] --> LocalHttp
Json["@json"] --> Wire
```

**图表来源**
- [provider.mbt:23-29](file://src/platform/model_openai/provider.mbt#L23-L29)
- [wire.mbt:55-91](file://src/platform/model_openai/wire.mbt#L55-L91)
- [http.mbt:498-524](file://src/platform/local/http.mbt#L498-L524)
- [network_config.mbt:52-66](file://src/platform/local/network_config.mbt#L52-L66)

**章节来源**
- [provider.mbt:1-29](file://src/platform/model_openai/provider.mbt#L1-L29)
- [wire.mbt:1-13](file://src/platform/model_openai/wire.mbt#L1-L13)
- [http.mbt:1-35](file://src/platform/local/http.mbt#L1-L35)

## 性能与网络配置

### 网络配置参数

`NetworkConfig` 支持以下配置项：

| 参数 | 类型 | 默认值 | 说明 |
|---|---|---:|---|
| `base_url` | 字符串 | 必填 | 必须以 `http://` 或 `https://` 开头，不能嵌入用户信息 |
| `proxy` | 字符串 | 无 | 可选代理地址 |
| `ca_bundle` | 字符串 | 无 | PEM CA 证书路径 |
| `timeout_ms` | 整数 | 30000 | 取值范围 `1..=600000` |
| `api_key_env` | 字符串 | 无 | API key 环境变量名称，不在此处读取值 |
| `proxy_username` | 字符串 | 无 | 代理用户名，内存持有 |
| `proxy_password` | 字符串 | 无 | 代理密码，内存持有 |

**章节来源**
- [network_config.mbt:52-66](file://src/platform/local/network_config.mbt#L52-L66)
- [network_config.mbt:68-90](file://src/platform/local/network_config.mbt#L68-L90)
- [network_config.mbt:92-170](file://src/platform/local/network_config.mbt#L92-L170)
- [network_config.mbt:172-227](file://src/platform/local/network_config.mbt#L172-L227)
- [network_config.mbt:238-272](file://src/platform/local/network_config.mbt#L238-L272)

### 超时与取消

`send_http` 在同步上下文中桥接异步 HTTP 客户端。取消令牌会以约每 100 毫秒的频率轮询；如果取消发生，请求会被取消并返回 `HttpError::Cancelled`。

超时由 `NetworkConfig::timeout_ms` 控制；超时后返回 `HttpError::Timeout`。

**章节来源**
- [http.mbt:486-496](file://src/platform/local/http.mbt#L486-L496)
- [http.mbt:498-524](file://src/platform/local/http.mbt#L498-L524)
- [http.mbt:526-551](file://src/platform/local/http.mbt#L526-L551)
- [http.mbt:648-692](file://src/platform/local/http.mbt#L648-L692)

### 性能建议

- 合理设置 `timeout_ms`，避免长时间阻塞同步 SPI 调用。
- 在生产环境中启用 TLS 验证，不要关闭证书校验。
- 使用代理时，将用户名和密码以内存方式传入，不要放入 URL。
- 为不同模型配置准确的 `capabilities`，避免上层误判模型能力。
- 对高频调用场景，应在应用层复用 `NetworkConfig`，而不是每次重建。

## 安全与隐私

OpenAI 提供商在多个层面防止敏感信息泄露：

| 安全措施 | 位置 | 效果 |
|---|---|---|
| API key 不进入 URL | `wire` | 仅通过 `Authorization: Bearer` 头传递 |
| API key 不打印 | `OpenAiConfig` | 类型不派生 `Debug` |
| API key 校验 | `OpenAiProvider::new` | 拒绝空值和含控制字符的值 |
| 错误字符串清理 | `http.mbt` | 控制字符替换、`|` 转义、长度限制 |
| 请求描述不含值 | `http.mbt` | 只记录方法、来源、路径、头部名称和 body 长度 |
| 响应描述不含内容 | `http.mbt` | 只记录状态、头部数量和 body 长度 |
| 基础 URL 校验 | `network_config.mbt` | 拒绝查询串、片段和用户信息 |

**章节来源**
- [config.mbt:31-52](file://src/platform/model_openai/config.mbt#L31-L52)
- [provider.mbt:53-103](file://src/platform/model_openai/provider.mbt#L53-L103)
- [provider.mbt:199-210](file://src/platform/model_openai/provider.mbt#L199-L210)
- [wire.mbt:39-53](file://src/platform/model_openai/wire.mbt#L39-L53)
- [http.mbt:67-120](file://src/platform/local/http.mbt#L67-L120)
- [http.mbt:146-179](file://src/platform/local/http.mbt#L146-L179)
- [http.mbt:181-273](file://src/platform/local/http.mbt#L181-L273)
- [http.mbt:416-484](file://src/platform/local/http.mbt#L416-L484)
- [network_config.mbt:15-14](file://src/platform/local/network_config.mbt#L15-L14)
- [network_config.mbt:300-357](file://src/platform/local/network_config.mbt#L300-L357)

## 重试、取消与预算控制

### 重试边界

适配器本身不重试。`complete` 只发起一次 HTTP 交换。重试决策位于应用层：

- 可重试类别包括速率限制、服务器错误和超时。
- 认证失败、配置错误、请求错误、协议错误和传输错误不可重试。
- 取消不是可重试错误。

**章节来源**
- [provider.mbt:1-14](file://src/platform/model_openai/provider.mbt#L1-L14)
- [http.mbt:313-344](file://src/platform/local/http.mbt#L313-L344)
- [retry.mbt:1-18](file://src/app/usecases/retry.mbt#L1-L18)

### 取消令牌支持

取消令牌在三个位置生效：

1. `complete` 入口：已取消则立即返回 `Cancelled`。
2. HTTP 层：轮询取消令牌，取消后返回 `Cancelled`。
3. 应用层重试循环：重试前检查取消令牌。

**章节来源**
- [provider.mbt:113-127](file://src/platform/model_openai/provider.mbt#L113-L127)
- [http.mbt:498-524](file://src/platform/local/http.mbt#L498-L524)
- [http.mbt:533-551](file://src/platform/local/http.mbt#L533-L551)
- [retry.mbt:114-187](file://src/app/usecases/retry.mbt#L114-L187)

### 预算控制机制

预算控制遵循“每次尝试独立预留”的规则：

- 每次尝试使用唯一 reserve id。
- 调用前先预留最坏情况 token 和成本。
- 成功后按实际用量结算。
- 失败或取消时取消预留，避免预算泄漏。

```mermaid
flowchart TD
Start(["页面模型调用"]) --> Reserve["预留 token 和成本"]
Reserve --> Call["调用 complete"]
Call --> Success{"成功?"}
Success --> |是| Settle["按实际用量结算"]
Success --> |否| CancelReserve["取消预留"]
Settle --> Done(["完成"])
CancelReserve --> RetryCheck{"可重试?"}
RetryCheck --> |是| NextAttempt["下一次尝试"]
RetryCheck --> |否| Fail(["失败"])
NextAttempt --> Reserve
```

**图表来源**
- [pipeline.mbt:327-357](file://src/app/usecases/pipeline.mbt#L327-L357)
- [retry.mbt:1-18](file://src/app/usecases/retry.mbt#L1-L18)
- [retry.mbt:114-187](file://src/app/usecases/retry.mbt#L114-L187)

**章节来源**
- [pipeline.mbt:327-357](file://src/app/usecases/pipeline.mbt#L327-L357)
- [retry.mbt:1-18](file://src/app/usecases/retry.mbt#L1-L18)
- [retry.mbt:114-187](file://src/app/usecases/retry.mbt#L114-L187)

## 故障排除指南

### 常见错误及处理方式

| 现象 | 可能原因 | 处理方式 |
|---|---|---|
| `api_key must not be empty when provided` | 传入了空 API key | 检查装配层是否正确传入密钥 |
| `api_key must not contain control characters` | API key 包含控制字符 | 清理密钥来源，避免换行或不可见字符 |
| `default_model must not be empty when provided` | 默认模型为空 | 检查配置或请求模型是否为空 |
| `declared model capabilities must be non-negative` | 能力字段为负数 | 修正 `ModelCapabilities` |
| `model is empty and no default model is configured` | 请求模型为空且未配置默认模型 | 在请求或配置中提供模型 |
| `response has no choices array` | 服务端返回缺少 choices | 视为协议失败，不重试 |
| `completion choice has no message object` | 响应结构不符合预期 | 检查网关或代理改写响应 |
| `response contains no completion choice` | choices 为空 | 检查服务端日志 |
| `response body is not valid JSON` | 响应不是合法 JSON | 检查中间件、代理或网关 |
| `response usage token counts are invalid` | 用量字段非法 | 视为协议失败 |
| `request timed out after ... ms` | 网络或服务慢 | 调整超时或排查下游 |
| `TLS error` | 证书或信任链问题 | 检查 CA bundle 或系统根证书 |
| `transport error` | DNS、连接被拒、代理失败 | 检查网络、代理和防火墙 |

### 调试建议

1. 先确认 `NetworkConfig::describe` 输出是否符合预期。
2. 检查 `HttpRequest::describe` 和 `HttpResponse::describe`，注意它们不会打印敏感值。
3. 查看 `SpiError::Provider` 中的 `RetryClass`，判断是否可重试。
4. 对于 429、5xx 和超时，检查应用层重试策略和 `Retry-After`。
5. 对于协议错误，重点检查上游网关、代理和 OpenAI 兼容服务的响应结构。

**章节来源**
- [provider.mbt:53-103](file://src/platform/model_openai/provider.mbt#L53-L103)
- [provider.mbt:164-184](file://src/platform/model_openai/provider.mbt#L164-L184)
- [wire.mbt:120-176](file://src/platform/model_openai/wire.mbt#L120-L176)
- [wire.mbt:202-260](file://src/platform/model_openai/wire.mbt#L202-L260)
- [http.mbt:275-344](file://src/platform/local/http.mbt#L275-L344)
- [http.mbt:366-455](file://src/platform/local/http.mbt#L366-L455)
- [network_config.mbt:238-272](file://src/platform/local/network_config.mbt#L238-L272)

## 最佳实践

### 配置模板要点

- 使用 HTTPS 作为 `base_url`。
- 不在 URL 中嵌入用户名、密码或 token。
- 通过内存 API key 或环境变量名称传入密钥。
- 为生产环境设置合理的 `timeout_ms`。
- 在企业代理环境下同时配置代理地址、用户名和密码。
- 在自定义 CA 环境下指定 CA bundle 路径。
- 为具体模型传入准确 `capabilities`，不要依赖保守默认值做功能判断。

### 调用模式

- 始终传入取消令牌，以便在长时间任务中及时中断。
- 在上层统一处理 `SpiError::Provider`，根据 `RetryClass` 决定是否重试。
- 不要把适配器当作重试引擎；重试逻辑应放在应用层。
- 对结构化输出需求，确保上层语义校验 schema，适配器只发送保守的 `json_object`。
- 对高并发场景，复用 `NetworkConfig` 和 Provider，避免重复建立连接。

### 运维建议

- 监控 429、5xx、超时和协议错误比例。
- 对 `usage_estimated = true` 的响应单独统计，便于发现上游用量上报异常。
- 对 `FinishReason::Other` 进行采样分析，识别非标准网关行为。
- 在日志中保留 `RetryClass`、HTTP 状态码和 `Retry-After`，但不要记录密钥、请求头和响应体。

## 结论

OpenAI 模型提供商是一个职责清晰、边界明确的适配器实现。它专注于三件事：把 SPI 请求转换为 Chat Completions 请求、把成功响应解析为 SPI 响应、把失败编码为稳定的 provider 失败字符串。重试、取消、预算和事件由更上层的运行器负责，从而保证适配器保持简单、可测试、可预测。

对于使用者，最重要的配置点是 `api_key`、`default_model`、`capabilities`、`base_url`、代理、CA 证书和超时。对于维护者，最重要的是遵守“适配器不重试”“错误不泄露敏感信息”“取消必须传播”三条约束。