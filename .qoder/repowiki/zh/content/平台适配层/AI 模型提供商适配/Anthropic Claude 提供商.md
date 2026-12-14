# Anthropic Claude 提供商

<cite>
**本文引用的文件**   
- [provider.mbt](file://src/platform/model_anthropic/provider.mbt)
- [config.mbt](file://src/platform/model_anthropic/config.mbt)
- [wire.mbt](file://src/platform/model_anthropic/wire.mbt)
- [anthropic_wbtest.mbt](file://src/platform/model_anthropic/anthropic_wbtest.mbt)
- [model.mbt](file://src/api/spi/model.mbt)
- [assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt)
- [provider.mbt](file://src/platform/model_openai/provider.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与重试特性](#性能与重试特性)
8. [配置与使用指南](#配置与使用指南)
9. [故障排除](#故障排除)
10. [结论](#结论)

## 简介

Anthropic Claude 提供商是 MoonWiki 平台中面向 Anthropic Messages API 的模型适配层。它把应用层的 `@spi.ModelProvider` 抽象转换为一次同步 HTTP 调用，负责：

- 将 SPI 消息、系统提示词、温度、最大输出 token 等参数转换为 Anthropic Messages API 请求体；
- 通过 `platform:local` 的同步 HTTP 客户端发起单次网络交换；
- 解析成功响应中的文本块、停止原因和用量统计；
- 对取消、非法参数、非 2xx 状态码和协议错误进行分类；
- 不自行重试，也不伪造空响应，把重试、预算结算和事件上报交给上层 runner。

该实现强调安全与可测试性：API key 仅存在于内存请求头中，错误信息经过固定脱敏编码，传输通道通过私有字段注入以便离线白盒测试覆盖。

## 项目结构

Anthropic Claude 提供商位于 `src/platform/model_anthropic`，由三个职责清晰的模块组成：

| 文件 | 职责 |
|---|---|
| `config.mbt` | 不可打印的配置结构，持有网络配置、可选 API key、默认模型和声明能力 |
| `provider.mbt` | `AnthropicProvider` 实现，完成参数校验、URL/头部构建、HTTP 调用、错误分类 |
| `wire.mbt` | 请求体 JSON 构造、消息投影、系统提示词拼接、响应解析和用量估算标记 |
| `anthropic_wbtest.mbt` | 离线白盒测试，覆盖映射、错误分类、取消、凭据脱敏和路径前缀 |

```mermaid
graph TB
A["应用层<br/>ModelRequest / ModelResponse"] --> B["@spi.ModelProvider 接口"]
B --> C["AnthropicProvider<br/>provider.mbt"]
C --> D["AnthropicConfig<br/>config.mbt"]
C --> E["Wire 映射<br/>wire.mbt"]
C --> F["platform:local<br/>NetworkConfig / HttpRequest / send_http"]
F --> G["Anthropic Messages API<br/>/v1/messages"]
H["assembly_trusted.mbt"] --> C
I["anthropic_wbtest.mbt"] --> C
```

**图表来源**   
- [provider.mbt:44-108](file://src/platform/model_anthropic/provider.mbt#L44-L108)
- [config.mbt:28-77](file://src/platform/model_anthropic/config.mbt#L28-L77)
- [wire.mbt:41-70](file://src/platform/model_anthropic/wire.mbt#L41-L70)
- [assembly_trusted.mbt:333-339](file://src/api/session/assembly_trusted.mbt#L333-L339)

**章节来源**   
- [provider.mbt:1-324](file://src/platform/model_anthropic/provider.mbt#L1-L324)
- [config.mbt:1-78](file://src/platform/model_anthropic/config.mbt#L1-L78)
- [wire.mbt:1-276](file://src/platform/model_anthropic/wire.mbt#L1-L276)
- [anthropic_wbtest.mbt:1-1063](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L1-L1063)

## 核心组件

### AnthropicConfig

`AnthropicConfig` 是受信任的内存配置对象，包含：

- `network`：已验证的 `platform:local` 网络配置，用于推导 base URL、超时、代理和 CA 证书；
- `api_key`：可选的 Anthropic API key，仅在构造时拒绝空字符串，值本身不出现在公共访问器或日志中；
- `default_model`：当请求未提供模型时的防御性回退；
- `capabilities`：来自可信配置的上下文窗口、最大输入 token 和最大输出 token。

配置类型刻意不派生 `Debug`，避免密钥进入日志、命令行、缓存键或 URL。

**章节来源**   
- [config.mbt:1-78](file://src/platform/model_anthropic/config.mbt#L1-L78)

### AnthropicProvider

`AnthropicProvider` 实现 `@spi.ModelProvider`，公开：

- `new(config)`：从可信配置创建提供者，并绑定生产传输通道；
- `capabilities()`：返回声明限制，但始终声明不支持工具调用和原生结构化输出；
- `complete(request, cancel)`：执行一次 Messages API 调用。

内部维护一个私有传输函数，签名接收 `NetworkConfig`、`HttpRequest` 和可选的“是否已取消”谓词。生产实现直接调用 `@local.send_http`，测试可通过 `new_with_transport` 注入假响应。

**章节来源**   
- [provider.mbt:44-108](file://src/platform/model_anthropic/provider.mbt#L44-L108)
- [provider.mbt:211-222](file://src/platform/model_anthropic/provider.mbt#L211-L222)

### Wire 映射

`wire.mbt` 负责数据格式转换：

- `build_request_body`：生成 `model`、`max_tokens`、可选 `system`、`messages` 数组和可选 `temperature`；
- `join_system_messages`：按请求顺序用空行连接所有 System 角色内容；
- `collect_wire_messages`：过滤出 user、assistant 和 tool 消息，tool 消息被投影为 user 文本；
- `parse_model_response`：解析 `content` 文本块、`stop_reason`、`usage`，并在计数缺失或异常时标记 `usage_estimated = true`。

**章节来源**   
- [wire.mbt:41-70](file://src/platform/model_anthropic/wire.mbt#L41-L70)
- [wire.mbt:77-115](file://src/platform/model_anthropic/wire.mbt#L77-L115)
- [wire.mbt:180-275](file://src/platform/model_anthropic/wire.mbt#L180-L275)

## 架构总览

Anthropic Claude 提供商处于 SPI 与底层 HTTP 之间。它不实现流式 API，也不承担重试策略；重试、预算预留和事件发射属于 `app/runner`。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Provider as "AnthropicProvider"
participant Wire as "Wire 映射"
participant Local as "platform : local"
participant Anthropic as "Anthropic Messages API"
Caller->>Provider : "complete(ModelRequest, CancellationToken)"
Provider->>Provider : "检查取消令牌"
Provider->>Provider : "解析 model 与 max_tokens"
Provider->>Wire : "收集消息并拼接系统提示词"
Wire-->>Provider : "JSON 请求体"
Provider->>Local : "构造 HttpRequest 并发送"
Local->>Anthropic : "POST /v1/messages"
Anthropic-->>Local : "HTTP 响应"
Local-->>Provider : "HttpResponse 或 HttpError"
Provider->>Provider : "处理取消、状态码和响应体"
Provider-->>Caller : "ModelResponse 或 SpiError"
```

**图表来源**   
- [provider.mbt:237-308](file://src/platform/model_anthropic/provider.mbt#L237-L308)
- [wire.mbt:41-70](file://src/platform/model_anthropic/wire.mbt#L41-L70)
- [wire.mbt:180-275](file://src/platform/model_anthropic/wire.mbt#L180-L275)

## 详细组件分析

### 请求生命周期

`complete` 的执行顺序如下：

1. 若取消令牌已触发，立即返回 `SpiError::Cancelled`；
2. 解析有效模型 ID；
3. 解析必填的 `max_tokens`；
4. 收集 wire 消息，若没有 user 或 assistant 消息则返回 `InvalidArgument`；
5. 构建 JSON 请求体；
6. 构造 `HttpRequest`；
7. 调用传输函数，传入当前取消谓词；
8. 再次检查取消令牌；
9. 若非 2xx，使用 `encode_provider_failure` 生成固定编码的错误；
10. 否则解析响应体并返回 `ModelResponse`。

```mermaid
flowchart TD
Start["进入 complete"] --> CancelCheck["检查取消令牌"]
CancelCheck --> |已取消| ReturnCancelled["返回 Cancelled"]
CancelCheck --> |未取消| ResolveModel["解析 model"]
ResolveModel --> ResolveTokens["解析 max_tokens"]
ResolveTokens --> CollectMessages["收集 user/assistant/tool 消息"]
CollectMessages --> HasMessage{"存在非 system 消息?"}
HasMessage --> |否| ReturnInvalid["返回 InvalidArgument"]
HasMessage --> |是| BuildBody["构建 JSON 请求体"]
BuildBody --> MakeRequest["构造 HttpRequest"]
MakeRequest --> SendHttp["调用 platform:local 传输"]
SendHttp --> CheckCancelAgain["再次检查取消令牌"]
CheckCancelAgain --> |已取消| ReturnCancelled
CheckCancelAgain --> |未取消| IsSuccess{"HTTP 成功?"}
IsSuccess --> |否| EncodeFailure["编码 provider 失败"]
IsSuccess --> |是| ParseResponse["解析响应体"]
ParseResponse --> ReturnResponse["返回 ModelResponse"]
EncodeFailure --> ReturnError["返回 SpiError::Provider"]
```

**图表来源**   
- [provider.mbt:237-308](file://src/platform/model_anthropic/provider.mbt#L237-L308)
- [wire.mbt:180-275](file://src/platform/model_anthropic/wire.mbt#L180-L275)

**章节来源**   
- [provider.mbt:237-308](file://src/platform/model_anthropic/provider.mbt#L237-L308)

### 系统提示词处理

系统提示词不是普通消息的一部分，而是合并为一个顶层 `system` 字符串：

- 所有 `System` 角色消息按请求顺序拼接；
- 相邻系统提示词之间插入空行；
- 若没有系统消息，则不发送 `system` 字段；
- 系统消息不会出现在 `messages` 数组中。

这种设计符合 Anthropic Messages API 的 wire 约定，也保证测试可以断言拼接结果。

**章节来源**   
- [wire.mbt:77-94](file://src/platform/model_anthropic/wire.mbt#L77-L94)
- [anthropic_wbtest.mbt:353-439](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L353-L439)

### 消息格式转换

SPI 消息到 Anthropic wire 的映射规则如下：

| SPI 角色 | 行为 |
|---|---|
| `System` | 不参与 `messages`，合并到顶层 `system` |
| `User` | 映射为 `user` 消息 |
| `Assistant` | 映射为 `assistant` 消息 |
| `Tool` | 映射为 `user` 文本，因为 SPI 不携带工具定义和工具调用 id |

`schema`、`revision`、`language` 是 SPI 元数据，不会发送到 Messages API。`supports_structured_output` 因此声明为 `false`，严格 JSON 校验由 usecases 层在围栏提示词中完成。

**章节来源**   
- [wire.mbt:96-115](file://src/platform/model_anthropic/wire.mbt#L96-L115)
- [provider.mbt:203-222](file://src/platform/model_anthropic/provider.mbt#L203-L222)
- [anthropic_wbtest.mbt:353-439](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L353-L439)

### 请求参数解析

#### 模型解析

- 请求中的 `model` 优先；
- 若为空，则回退到 `config.default_model`；
- 两者都为空时返回 `InvalidArgument`。

#### 最大输出 token 解析

- 请求中的 `max_output_tokens` 必须为正数；
- 若未提供，则使用 `capabilities.max_output_tokens`；
- 若两者都不可用，则在发起网络请求前返回 `InvalidArgument`；
- 适配器从不编造 token 上限。

**章节来源**   
- [provider.mbt:147-201](file://src/platform/model_anthropic/provider.mbt#L147-L201)
- [anthropic_wbtest.mbt:441-517](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L441-L517)

### 响应解析

成功响应解析流程如下：

1. 将响应体解析为 JSON 对象；
2. 读取 `content` 数组；
3. 按顺序拼接 `type == "text"` 的文本块；
4. 忽略 `tool_use`、`thinking` 等非文本块；
5. 将 `stop_reason` 映射为 `FinishReason`；
6. 读取 `input_tokens` 和 `output_tokens`；
7. 任一计数缺失、非整数或超出范围时，标记 `usage_estimated = true`；
8. 计算 `total_tokens = input + output`。

```mermaid
flowchart TD
Body["响应体"] --> ParseJson["解析 JSON 对象"]
ParseJson --> GetContent["读取 content 数组"]
GetContent --> IterateBlocks["遍历内容块"]
IterateBlocks --> TextBlock{"type 是 text?"}
TextBlock --> |是| AppendText["拼接文本"]
TextBlock --> |否| IgnoreBlock["忽略非文本块"]
AppendText --> FinishReason["解析 stop_reason"]
IgnoreBlock --> FinishReason
FinishReason --> Usage["解析 usage"]
Usage --> ValidCount{"两个计数有效?"}
ValidCount --> |是| ExactUsage["精确用量"]
ValidCount --> |否| EstimatedUsage["标记 estimated"]
ExactUsage --> Response["构造 ModelResponse"]
EstimatedUsage --> Response
```

**图表来源**   
- [wire.mbt:180-275](file://src/platform/model_anthropic/wire.mbt#L180-L275)

**章节来源**   
- [wire.mbt:180-275](file://src/platform/model_anthropic/wire.mbt#L180-L275)
- [anthropic_wbtest.mbt:603-775](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L603-L775)

### 取消支持

取消令牌在以下位置检查：

- 进入 `complete` 后立即检查；
- 传输调用时传入 `() -> Bool` 谓词，供底层同步 HTTP 调用轮询；
- 网络交换完成后再次检查；
- 若取消发生在交换期间，最终返回 `SpiError::Cancelled`，而不是成功响应。

这是同步适配器的关键约束：`complete` 不能驱动异步事件循环，也不能自行重试。

**章节来源**   
- [provider.mbt:10-16](file://src/platform/model_anthropic/provider.mbt#L10-L16)
- [provider.mbt:243-292](file://src/platform/model_anthropic/provider.mbt#L243-L292)

### 错误处理与重试分类

错误分为四类：

| 类别 | 含义 | 典型场景 |
|---|---|---|
| `InvalidArgument` | 本地参数无效 | API key 为空、模型为空、`max_output_tokens` 非正、无 user/assistant 消息 |
| `Cancelled` | 调用方取消 | 取消令牌在请求前、请求中或请求后触发 |
| `Provider` | 网络或提供方错误 | 非 2xx 状态码、协议错误、传输错误 |
| `fatal_protocol` | 成功状态但响应不符合协议 | 非 JSON、缺少 `content`、`stop_reason` 类型错误 |

非 2xx 错误使用 `encode_provider_failure`，编码格式为 `<class>|<status>|<retry_after_ms>|<redacted_detail>`。上层 runner 只需解析前三个段即可决定重试策略，而无需解析提供方自然语言。

```mermaid
flowchart TD
Error["错误来源"] --> Transport["传输错误"]
Error --> Status["非 2xx 状态"]
Error --> Protocol["成功状态但协议错误"]
Error --> Cancel["取消令牌"]
Transport --> ProviderError["SpiError::Provider"]
Status --> ProviderError
Protocol --> FatalProtocol["SpiError::Provider(fatal_protocol)"]
Cancel --> Cancelled["SpiError::Cancelled"]
ProviderError --> Runner["app/runner 决定重试"]
FatalProtocol --> Runner
Cancelled --> Runner
```

**图表来源**   
- [provider.mbt:310-323](file://src/platform/model_anthropic/provider.mbt#L310-L323)
- [wire.mbt:135-141](file://src/platform/model_anthropic/wire.mbt#L135-L141)
- [anthropic_wbtest.mbt:781-800](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L781-L800)

**章节来源**   
- [provider.mbt:293-323](file://src/platform/model_anthropic/provider.mbt#L293-L323)
- [wire.mbt:135-141](file://src/platform/model_anthropic/wire.mbt#L135-L141)
- [anthropic_wbtest.mbt:781-800](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L781-L800)

### 安全与凭据处理

- API key 只作为 `x-api-key` 请求头传递；
- 若未配置 API key，则不发送该头，适用于认证网关注入凭据的场景；
- 空字符串 API key 在构造阶段被拒绝；
- 错误详情使用固定脱敏片段，不包含请求头、完整 URL 或响应体；
- 配置对象不派生 `Debug`，避免密钥进入日志或调试输出。

**章节来源**   
- [provider.mbt:18-21](file://src/platform/model_anthropic/provider.mbt#L18-L21)
- [provider.mbt:90-98](file://src/platform/model_anthropic/provider.mbt#L90-L98)
- [config.mbt:4-8](file://src/platform/model_anthropic/config.mbt#L4-L8)
- [anthropic_wbtest.mbt:563-576](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L563-L576)

### 与 OpenAI 兼容层的差异

OpenAI 适配器和 Anthropic 适配器共享相同 SPI 和传输模式，但在协议细节上存在明显差异：

| 维度 | Anthropic | OpenAI |
|---|---|---|
| API 名称 | Messages API | Chat Completions |
| 版本头 | 固定 `anthropic-version` | 不使用该固定版本头 |
| 认证头 | `x-api-key` | 通常使用 `Authorization` |
| 系统提示词 | 顶层 `system` 字符串 | 以 `role == "system"` 的消息形式发送 |
| 最大 token 字段 | `max_tokens` | 对应 OpenAI 的最大输出 token 语义 |
| 结构化输出 | 声明为不支持 | 由具体 OpenAI 适配层决定 |
| 工具调用 | 声明为不支持 | 由具体 OpenAI 适配层决定 |
| 取消语义 | 同步适配器，不重试 | 同步适配器，不重试 |

两者的共同点是：

- 都实现 `@spi.ModelProvider`；
- 都只做一次同步 HTTP 交换；
- 都把重试、预算和事件上报交给上层；
- 都用固定编码的 `SpiError::Provider` 错误串；
- 都不在错误信息中泄露凭据。

**章节来源**   
- [provider.mbt:1-324](file://src/platform/model_anthropic/provider.mbt#L1-L324)
- [provider.mbt:1-228](file://src/platform/model_openai/provider.mbt#L1-L228)

## 依赖关系分析

```mermaid
graph LR
SPI["@spi.ModelProvider"] --> ANTH["AnthropicProvider"]
ANTH --> CFG["AnthropicConfig"]
ANTH --> WIRE["wire.mbt"]
ANTH --> LOCAL["@local.NetworkConfig / HttpRequest / send_http"]
ASSEMBLY["assembly_trusted.mbt"] --> ANTH
TEST["anthropic_wbtest.mbt"] --> ANTH
```

**图表来源**   
- [provider.mbt:44-108](file://src/platform/model_anthropic/provider.mbt#L44-L108)
- [config.mbt:28-77](file://src/platform/model_anthropic/config.mbt#L28-L77)
- [assembly_trusted.mbt:333-339](file://src/api/session/assembly_trusted.mbt#L333-L339)

**章节来源**   
- [provider.mbt:44-108](file://src/platform/model_anthropic/provider.mbt#L44-L108)
- [config.mbt:28-77](file://src/platform/model_anthropic/config.mbt#L28-L77)
- [assembly_trusted.mbt:333-339](file://src/api/session/assembly_trusted.mbt#L333-L339)

## 性能与重试特性

### 同步单次调用

`complete` 是同步方法，内部调用 `platform:local` 的 `send_http`。这意味着：

- 每次调用最多一次网络交换；
- 适配器不实现指数退避、限流等待或自动重试；
- 取消令牌必须在调用期间持续可用；
- 长时间阻塞的请求会占用调用线程，直到 HTTP 完成或被取消。

### 重试归属

重试决策不在适配器内。失败会被编码为 `SpiError::Provider`，其中包含：

- 重试类别；
- HTTP 状态码；
- `retry-after` 毫秒；
- 脱敏后的摘要。

上层 runner 根据这些字段决定是否重试、等待多久以及是否消耗预算。

### 性能建议

- 合理设置 `max_output_tokens`，避免模型提前截断或产生不必要的长响应；
- 复用 `AnthropicConfig`，避免重复构造；
- 在批量调用中控制并发度，避免同时发起过多同步 HTTP 请求；
- 使用 `usage_estimated` 判断用量是否精确，必要时在上层做预算保护；
- 对高频调用启用合理的超时和代理配置。

[本节为通用指导，不直接分析具体代码文件]

## 配置与使用指南

### 配置参数

| 参数 | 类型 | 说明 |
|---|---|---|
| `network` | `@local.NetworkConfig` | 已验证的网络配置，包含 base URL、超时、代理和 CA 证书 |
| `api_key` | `String?` | 可选 API key；`None` 不发送 `x-api-key`，`Some("")` 被拒绝 |
| `default_model` | `String?` | 请求未提供模型时的防御性回退 |
| `capabilities` | `@spi.ModelCapabilities` | 声明的上下文窗口、最大输入 token 和最大输出 token |

### 请求参数

| 参数 | 来源 | 说明 |
|---|---|---|
| `model` | `ModelRequest.model` | 请求模型优先，否则回退到 `default_model` |
| `max_output_tokens` | `ModelRequest.max_output_tokens` | 必须为正数，否则回退到 `capabilities.max_output_tokens` |
| `temperature` | `ModelRequest.temperature` | 可选，未提供时不发送 |
| `messages` | `ModelRequest.messages` | 至少需要一个 user 或 assistant 消息 |
| `schema` | `ModelRequest.schema` | 不发送到 Messages API，由 usecases 层校验 |
| `revision` | `ModelRequest.revision` | 不发送到 Messages API |
| `language` | `ModelRequest.language` | 不发送到 Messages API |

### 配置模板

```json
{
  "base_url": "https://api.anthropic.com",
  "api_key": "sk-ant-...",
  "default_model": "claude-3-5-sonnet-20241022",
  "capabilities": {
    "context_window": 200000,
    "max_input_tokens": 180000,
    "max_output_tokens": 8192,
    "supports_tools": false,
    "supports_structured_output": false
  }
}
```

实际装配由 `assembly_trusted.mbt` 完成，它会创建 `AnthropicConfig` 并调用 `AnthropicProvider::new`。

**章节来源**   
- [config.mbt:11-33](file://src/platform/model_anthropic/config.mbt#L11-L33)
- [provider.mbt:60-108](file://src/platform/model_anthropic/provider.mbt#L60-L108)
- [assembly_trusted.mbt:333-339](file://src/api/session/assembly_trusted.mbt#L333-L339)

### API 版本兼容性

- 固定版本头为 `anthropic-version: 2023-06-01`；
- 请求路径为 `{base_url}/v1/messages`；
- base URL 允许带路径前缀，例如网关部署；
- 尾部斜杠会被归一化，但 origin 不会被替换；
- 适配器不随上游 API 动态切换版本，升级需要显式更新常量。

**章节来源**   
- [provider.mbt:23-29](file://src/platform/model_anthropic/provider.mbt#L23-L29)
- [provider.mbt:117-123](file://src/platform/model_anthropic/provider.mbt#L117-L123)
- [anthropic_wbtest.mbt:544-560](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L544-L560)

## 故障排除

### 常见错误及处理方式

| 错误 | 可能原因 | 处理方式 |
|---|---|---|
| `InvalidArgument: anthropic api_key must not be empty` | 显式传入了空 API key | 删除空 key 或由网关注入凭据 |
| `InvalidArgument: anthropic model is empty` | 请求和配置都没有模型 | 在请求或配置中提供模型 |
| `InvalidArgument: anthropic max_output_tokens is required...` | 请求和配置都没有正数 token 上限 | 设置 `max_output_tokens` 或 `capabilities.max_output_tokens` |
| `InvalidArgument: anthropic request needs at least one user or assistant message` | 只有 system 消息 | 添加 user 或 assistant 消息 |
| `SpiError::Cancelled` | 取消令牌已触发 | 检查上层取消逻辑，不要把它当作提供方错误 |
| `SpiError::Provider` | 非 2xx 状态或协议错误 | 查看编码串中的 class、status 和 retry-after |
| `fatal_protocol` | 成功状态但响应不符合协议 | 检查上游返回的 JSON 结构 |

### 诊断步骤

1. 确认 `base_url` 指向正确的 Anthropic 或网关地址；
2. 确认 `api_key` 不为空字符串；
3. 确认请求中包含至少一个 user 或 assistant 消息；
4. 确认 `max_output_tokens` 有明确正值；
5. 查看 `SpiError::Provider` 编码串的前三段；
6. 若出现 `fatal_protocol`，检查响应体是否包含 `content` 数组和 `stop_reason`；
7. 若频繁取消，检查上层取消令牌是否在长时间请求中被正确传播。

**章节来源**   
- [provider.mbt:90-108](file://src/platform/model_anthropic/provider.mbt#L90-L108)
- [provider.mbt:246-308](file://src/platform/model_anthropic/provider.mbt#L246-L308)
- [wire.mbt:135-141](file://src/platform/model_anthropic/wire.mbt#L135-L141)
- [anthropic_wbtest.mbt:463-542](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L463-L542)
- [anthropic_wbtest.mbt:746-800](file://src/platform/model_anthropic/anthropic_wbtest.mbt#L746-L800)

## 结论

Anthropic Claude 提供商是一个职责清晰、边界明确的同步适配器。它专注于：

- 将 SPI 请求安全、确定性地转换为 Anthropic Messages API 请求；
- 正确处理系统提示词、消息角色、温度和最大输出 token；
- 解析文本、停止原因和用量统计；
- 对取消、参数错误、网络错误和协议错误进行稳定分类；
- 不隐藏重试责任，也不伪造成功响应。

对于需要流式输出的场景，当前实现并不提供 SSE 或流式分片；如需流式能力，应在上层引入专门的流式适配层，或在现有同步适配之上封装增量消费逻辑。对于结构化输出和工具调用，Anthropic 适配层明确声明不支持，相关语义保留在 usecases 层和 SPI 元数据中。