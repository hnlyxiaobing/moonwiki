# Azure OpenAI 提供商

<cite>
**本文引用的文件**   
- [azure_provider.mbt](file://src/platform/model_azure/azure_provider.mbt)
- [azure_config.mbt](file://src/platform/model_azure/azure_config.mbt)
- [azure_wire.mbt](file://src/platform/model_azure/azure_wire.mbt)
- [provider.mbt](file://src/platform/model_openai/provider.mbt)
- [config.mbt](file://src/platform/model_openai/config.mbt)
- [wire.mbt](file://src/platform/model_openai/wire.mbt)
- [assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt)
- [product-spec.md](file://docs/product-spec.md)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与重试特性](#性能与重试特性)
8. [企业安全、合规与监控](#企业安全合规与监控)
9. [配置模板与部署指南](#配置模板与部署指南)
10. [故障排除](#故障排除)
11. [结论](#结论)

## 简介

Azure OpenAI 提供商是 MoonWiki 模型适配层中的一个企业级适配器，用于把内部统一的 `@spi.ModelProvider` 调用转换为 Azure Cognitive Services 的 Chat Completions 请求。它不直接实现 OpenAI 原生 API，而是通过 Azure 特有的端点、部署名和 `api-key` 头完成认证与路由。

该适配器的设计目标是：

- 使用受信任的配置构建，不在运行时读取环境变量或仓库文件。
- 对 URL 段、API Key、错误码等输入做严格白名单校验。
- 只发送必要的字段，避免把本地元数据（如 `revision`、`language`）发送到远端。
- 失败信息保持脱敏，不泄露密钥、完整 URL、请求头或响应体。
- 单次网络尝试由适配器负责，重试、预算结算和事件上报由上层 runner 负责。

## 项目结构

Azure OpenAI 适配逻辑集中在 `platform/model_azure` 包中，并与标准 OpenAI 兼容适配器形成对照。

```mermaid
graph TB
A["应用层<br/>session / cli"] --> B["会话装配器<br/>assembly_trusted.mbt"]
B --> C["Azure 提供商<br/>azure_provider.mbt"]
C --> D["Azure 配置校验<br/>azure_config.mbt"]
C --> E["协议映射与错误分类<br/>azure_wire.mbt"]
C --> F["本地 HTTP 客户端<br/>@local.send_http"]
F --> G["Azure OpenAI 端点<br/>openai/deployments/{deployment}/chat/completions"]
B --> H["OpenAI 兼容提供商<br/>model_openai/provider.mbt"]
H --> I["OpenAI 配置<br/>model_openai/config.mbt"]
H --> J["OpenAI 协议映射<br/>model_openai/wire.mbt"]
```

**图表来源**
- [azure_provider.mbt:37-125](file://src/platform/model_azure/azure_provider.mbt#L37-L125)
- [azure_config.mbt:33-109](file://src/platform/model_azure/azure_config.mbt#L33-L109)
- [azure_wire.mbt:23-300](file://src/platform/model_azure/azure_wire.mbt#L23-L300)
- [provider.mbt:23-162](file://src/platform/model_openai/provider.mbt#L23-L162)
- [config.mbt:31-73](file://src/platform/model_openai/config.mbt#L31-L73)
- [wire.mbt:18-91](file://src/platform/model_openai/wire.mbt#L18-L91)
- [assembly_trusted.mbt:401-409](file://src/api/session/assembly_trusted.mbt#L401-L409)

**章节来源**
- [azure_provider.mbt:1-29](file://src/platform/model_azure/azure_provider.mbt#L1-L29)
- [azure_config.mbt:1-30](file://src/platform/model_azure/azure_config.mbt#L1-L30)
- [product-spec.md:791-798](file://docs/product-spec.md#L791-L798)

## 核心组件

Azure OpenAI 提供商由三个主要部分组成：

| 组件 | 职责 | 关键行为 |
|---|---|---|
| `AzureConfig` | 承载受信任配置并执行构造期校验 | 校验 `api_key`、`api_version`、`deployment`、`default_model` 的安全性和格式 |
| `AzureProvider` | 实现 `@spi.ModelProvider` | 解析部署名、构建请求、发起单次 HTTP 调用、解析响应 |
| `azure_wire` | 请求响应映射与错误分类 | 序列化消息、处理结构化输出、解析 `usage`、生成脱敏错误 |

### 配置对象

`AzureConfig` 是一个私有字段结构，包含网络配置、可选 API Key、可选部署名、API 版本、默认模型和声明的能力画像。它不导出调试表示，避免意外打印密钥。

构造函数只做数据组装，真正的校验发生在 `AzureProvider::new` 调用的验证流程中。

### 提供商对象

`AzureProvider` 持有配置和一个私有的传输 seam。生产路径使用同步的 `@local.send_http`；测试路径可以注入返回固定结果的 fake transport，从而在不打开网络的情况下验证协议映射。

### 协议映射模块

`azure_wire` 负责：

- 将 `ModelRequest` 序列化为 Azure Chat Completions 请求体。
- 从成功响应中提取文本、结束原因和用量。
- 将非 2xx 响应分类为可重试或致命错误。
- 从服务器错误体中抽取安全的 `error.code`，不暴露人类可读的错误消息。

**章节来源**
- [azure_config.mbt:33-109](file://src/platform/model_azure/azure_config.mbt#L33-L109)
- [azure_provider.mbt:37-125](file://src/platform/model_azure/azure_provider.mbt#L37-L125)
- [azure_wire.mbt:23-300](file://src/platform/model_azure/azure_wire.mbt#L23-L300)

## 架构总览

Azure OpenAI 适配器位于 SPI 适配层，向上暴露统一模型接口，向下对接本地 HTTP 客户端和 Azure 端点。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Provider as "AzureProvider"
participant Config as "AzureConfig"
participant Wire as "azure_wire"
participant Local as "@local.send_http"
participant Azure as "Azure OpenAI 服务"
Caller->>Provider : complete(request, cancel)
Provider->>Provider : 检查取消令牌
Provider->>Wire : build_http_request(config, request)
Wire->>Config : 读取 base_url、api_key、api_version、deployment
Wire-->>Provider : HttpRequest
Provider->>Local : send_http(network, request, is_cancelled)
Local->>Azure : POST openai/deployments/{deployment}/chat/completions
Azure-->>Local : HttpResponse
Local-->>Provider : HttpResponse 或 HttpError
Provider->>Wire : parse_response(response)
Wire-->>Provider : ModelResponse 或 SpiError
Provider-->>Caller : Result[ModelResponse, SpiError]
```

**图表来源**
- [azure_provider.mbt:100-125](file://src/platform/model_azure/azure_provider.mbt#L100-L125)
- [azure_provider.mbt:133-167](file://src/platform/model_azure/azure_provider.mbt#L133-L167)
- [azure_wire.mbt:87-160](file://src/platform/model_azure/azure_wire.mbt#L87-L160)
- [azure_wire.mbt:259-300](file://src/platform/model_azure/azure_wire.mbt#L259-L300)

## 详细组件分析

### Azure 配置与参数

`AzureConfig` 接受的配置项包括：

| 配置项 | 类型 | 是否必填 | 说明 |
|---|---|---|---|
| `network` | `@local.NetworkConfig` | 是 | 已验证的网络配置，包含 `base_url`、超时、代理和 CA 证书链 |
| `api_key` | `String?` | 是 | 内存中的 Azure API Key，仅作为 `api-key` 请求头发送 |
| `deployment` | `String?` | 否 | 显式部署名，优先级高于请求中的模型名 |
| `api_version` | `String` | 是 | 查询参数 `api-version`，必须是 URL 安全令牌 |
| `default_model` | `String?` | 否 | 当请求模型为空时的防御性回退 |
| `capabilities` | `@spi.ModelCapabilities` | 是 | 由可信装配层传入，适配器不硬编码模型名、价格或能力 |

配置校验规则如下：

- `api_key` 必须存在、非空、长度不超过上限且不含控制字符。
- `api_version` 必须是非空的 URL 安全段。
- `deployment` 和 `default_model` 若提供，也必须是 URL 安全段。
- URL 安全段只允许字母、数字、`.`、`-`、`_`，并拒绝 `.` 和 `..`。

```mermaid
flowchart TD
Start(["构建 AzureConfig"]) --> CheckKey{"是否存在 api_key"}
CheckKey --> |否| ErrorKey["返回 InvalidArgument"]
CheckKey --> |是| ValidateKey["校验 api_key 长度与控制字符"]
ValidateKey --> KeyValid{"api_key 有效?"}
KeyValid --> |否| ErrorKey
KeyValid --> |是| CheckVersion["校验 api_version"]
CheckVersion --> VersionValid{"api_version 有效?"}
VersionValid --> |否| ErrorVersion["返回 InvalidArgument"]
VersionValid --> |是| CheckDeployment["校验 deployment"]
CheckDeployment --> DeploymentValid{"deployment 有效?"}
DeploymentValid --> |否| ErrorDeployment["返回 InvalidArgument"]
DeploymentValid --> |是| CheckDefault["校验 default_model"]
CheckDefault --> DefaultValid{"default_model 有效?"}
DefaultValid --> |否| ErrorDefault["返回 InvalidArgument"]
DefaultValid --> |是| Ok(["配置可用"])
```

**图表来源**
- [azure_config.mbt:64-109](file://src/platform/model_azure/azure_config.mbt#L64-L109)
- [azure_config.mbt:119-156](file://src/platform/model_azure/azure_config.mbt#L119-L156)

**章节来源**
- [azure_config.mbt:1-157](file://src/platform/model_azure/azure_config.mbt#L1-L157)

### 部署名解析与端点构建

部署名解析遵循确定性的优先级：

1. 配置中的 `deployment`。
2. 请求中的 `model`。
3. 配置中的 `default_model`。

如果三者都无法提供合法的 URL 安全段，则返回 `InvalidArgument`，不会发起任何网络请求。

端点 URL 由以下部分组成：

- 来自 `NetworkConfig.base_url()` 的基础地址。
- 去除末尾 `/`。
- 追加 `/openai/deployments/{deployment}/chat/completions`。
- 追加查询参数 `api-version={api_version}`。

```mermaid
flowchart TD
Request(["complete 调用"]) --> Resolve["解析部署名"]
Resolve --> HasConfig{"配置中有 deployment?"}
HasConfig --> |是| UseConfig["使用配置的 deployment"]
HasConfig --> |否| HasModel{"请求 model 非空?"}
HasModel --> |是| UseModel["使用请求 model"]
HasModel --> |否| HasDefault{"配置有 default_model?"}
HasDefault --> |是| UseDefault["使用 default_model"]
HasDefault --> |否| Fail["返回 InvalidArgument"]
UseConfig --> SafeCheck{"URL 安全段校验"}
UseModel --> SafeCheck
UseDefault --> SafeCheck
SafeCheck --> |非法| Fail
SafeCheck --> |合法| BuildUrl["拼接 base_url + 固定路径 + api-version"]
BuildUrl --> Send["发起单次 HTTP 请求"]
```

**图表来源**
- [azure_provider.mbt:137-227](file://src/platform/model_azure/azure_provider.mbt#L137-L227)

**章节来源**
- [azure_provider.mbt:13-25](file://src/platform/model_azure/azure_provider.mbt#L13-L25)
- [azure_provider.mbt:133-227](file://src/platform/model_azure/azure_provider.mbt#L133-L227)

### 认证机制

Azure OpenAI 不使用标准的 `Authorization: Bearer` 头，而是使用 `api-key` 请求头。适配器在构建请求时：

- 从 `AzureConfig.api_key` 取出密钥。
- 设置 `api-key` 头。
- 设置 `content-type: application/json`。
- 不把密钥放入 URL、查询字符串、日志或错误详情。

这与标准 OpenAI 适配器不同：OpenAI 兼容适配器在存在 API Key 时发送 `Authorization: Bearer <key>`，而 Azure 适配器始终使用 `api-key`。

**章节来源**
- [azure_provider.mbt:142-166](file://src/platform/model_azure/azure_provider.mbt#L142-L166)
- [wire.mbt:39-53](file://src/platform/model_openai/wire.mbt#L39-L53)

### 请求体转换

Azure 适配器发送的是 Chat Completions 请求体，但不会重复发送 `model`，因为 Azure 通过 URL 中的部署名进行路由。

请求体包含：

- `messages`：每个消息至少包含 `role` 和 `content`。
- `name`：仅在非 `tool` 角色时转发。
- `temperature`：可选。
- `max_tokens`：可选。
- `response_format.type`：当请求携带 schema 时设置为 `json_object`。

本地元数据 `revision` 和 `language` 不会被发送到远端。

```mermaid
flowchart TD
Input(["ModelRequest"]) --> Messages["遍历 messages"]
Messages --> RoleCheck{"角色是否为 tool?"}
RoleCheck --> |是| ToolMessage["只发送 role 和 content"]
RoleCheck --> |否| NameCheck{"是否有 name?"}
NameCheck --> |是| WithName["发送 role、content、name"]
NameCheck --> |否| WithoutName["发送 role、content"]
ToolMessage --> Optional["添加 temperature 和 max_tokens"]
WithName --> Optional
WithoutName --> Optional
Optional --> SchemaCheck{"是否请求结构化输出?"}
SchemaCheck --> |是| JsonMode["添加 response_format.json_object"]
SchemaCheck --> |否| SkipJson["不发送 response_format"]
JsonMode --> Body["生成 JSON 请求体"]
SkipJson --> Body
```

**图表来源**
- [azure_wire.mbt:23-75](file://src/platform/model_azure/azure_wire.mbt#L23-L75)

**章节来源**
- [azure_wire.mbt:1-22](file://src/platform/model_azure/azure_wire.mbt#L1-L22)
- [azure_wire.mbt:23-75](file://src/platform/model_azure/azure_wire.mbt#L23-L75)

### 响应解析

成功响应需要满足以下条件：

- HTTP 状态为 2xx。
- 响应体是合法 JSON。
- 根对象包含 `choices` 数组。
- `choices` 非空。
- 第一个 choice 是对象。
- choice 中包含 `message` 对象。
- `message.content` 是字符串或有序文本部分数组。
- `finish_reason` 是字符串或 null。
- `usage` 可以是完整对象，也可以是缺失对象。

文本内容支持两种形状：

- 直接字符串。
- 有序数组，每个元素是 `{type:"text", text:...}`，按顺序拼接。

用量解析采用保守策略：只有当 `prompt_tokens`、`completion_tokens`、`total_tokens` 都是非负整数且能构成合法 `Usage` 时才视为精确用量；否则返回零用量并标记为估计值。

```mermaid
flowchart TD
Response(["HttpResponse"]) --> Status{"HTTP 成功?"}
Status --> |否| Classify["分类为非 2xx 错误"]
Status --> |是| ParseJson["解析 JSON"]
ParseJson --> Root{"根是对象?"}
Root --> |否| Protocol["fatal_protocol"]
Root --> |是| Choices{"存在 choices 数组?"}
Choices --> |否| Protocol
Choices --> |是| First{"第一个 choice 是对象?"}
First --> |否| Protocol
First --> Message{"存在 message 对象?"}
Message --> |否| Protocol
Message --> Content{"content 是字符串或文本数组?"}
Content --> |否| Protocol
Content --> Finish["解析 finish_reason"]
Finish --> Usage{"usage 完整且合法?"}
Usage --> |是| Exact["精确用量"]
Usage --> |否| Estimated["零用量并标记估计"]
Exact --> Ok(["ModelResponse"])
Estimated --> Ok
```

**图表来源**
- [azure_wire.mbt:87-160](file://src/platform/model_azure/azure_wire.mbt#L87-L160)
- [azure_wire.mbt:162-253](file://src/platform/model_azure/azure_wire.mbt#L162-L253)

**章节来源**
- [azure_wire.mbt:87-160](file://src/platform/model_azure/azure_wire.mbt#L87-L160)
- [azure_wire.mbt:162-253](file://src/platform/model_azure/azure_wire.mbt#L162-L253)

### 错误处理与重试分类

适配器不自行重试。每次 `complete` 只发起一次网络请求，失败结果以 `Result` 形式返回给上层。

错误分为两类：

- **取消**：`@local.Cancelled` 被映射为 `@spi.Cancelled`。
- **其他网络或协议错误**：被包装为 `@spi.Provider`，并附带编码后的失败信息。

非 2xx 响应的分类来自 `@local.classify_status`，典型语义包括：

- 429：可重试限流。
- 5xx：可重试服务端错误，但 501 除外。
- 401/403：致命认证错误。
- 其他 4xx：致命请求错误。

重试延迟优先读取 Azure 的 `retry-after-ms` 响应头，再回退到标准 `Retry-After` 解析。解析结果会被限制在 60,000 毫秒以内，防止服务器要求无限等待。

```mermaid
flowchart TD
Call(["complete 调用"]) --> CancelCheck{"取消令牌已触发?"}
CancelCheck --> |是| Cancelled["返回 Cancelled"]
CancelCheck --> |否| Build["构建请求"]
Build --> Transport{"transport 成功?"}
Transport --> |否| MapHttp["map_http_error"]
MapHttp --> CancelOrProvider{"是取消?"}
CancelOrProvider --> |是| Cancelled
CancelOrProvider --> |否| ProviderErr["返回 Provider 错误"]
Transport --> |是| SuccessCheck{"HTTP 成功?"}
SuccessCheck --> |否| StatusFail["http_status_failure"]
StatusFail --> RetryClass["分类 + retry_after_ms + 脱敏详情"]
RetryClass --> ProviderErr
SuccessCheck --> |是| Parse["parse_response"]
Parse --> ResponseOk(["ModelResponse"])
```

**图表来源**
- [azure_provider.mbt:100-125](file://src/platform/model_azure/azure_provider.mbt#L100-L125)
- [azure_wire.mbt:259-342](file://src/platform/model_azure/azure_wire.mbt#L259-L342)

**章节来源**
- [azure_wire.mbt:259-342](file://src/platform/model_azure/azure_wire.mbt#L259-L342)

### 与标准 OpenAI 适配器的差异

| 维度 | Azure OpenAI 适配器 | OpenAI 兼容适配器 |
|---|---|---|
| 认证头 | `api-key` | `Authorization: Bearer` |
| 模型路由 | URL 中的部署名 | 请求体中的 `model` |
| 端点路径 | `/openai/deployments/{deployment}/chat/completions?api-version=...` | `{base_url}/chat/completions` |
| API Key 位置 | 请求头 | 请求头 |
| 结构化输出 | 发送 `response_format.type=json_object` | 同样发送 `json_object` |
| 重试策略 | 单次尝试，由上层 runner 决定 | 单次尝试，由上层 runner 决定 |
| 取消传播 | 请求前、请求后均检查 | 请求前、请求后均检查 |

两者都遵循“适配器只做一次网络尝试”的原则，因此重试、指数退避、预算结算和事件上报不属于适配器职责。

**章节来源**
- [azure_provider.mbt:1-28](file://src/platform/model_azure/azure_provider.mbt#L1-L28)
- [provider.mbt:1-14](file://src/platform/model_openai/provider.mbt#L1-L14)
- [wire.mbt:18-91](file://src/platform/model_openai/wire.mbt#L18-L91)

## 依赖关系分析

Azure OpenAI 适配器依赖以下内部模块：

- `@local.NetworkConfig`：基础 URL、超时、代理和 CA 配置。
- `@local.HttpRequest`、`@local.HttpResponse`、`@local.HttpError`：HTTP 抽象。
- `@local.send_http`：同步网络客户端。
- `@local.classify_status`、`@local.encode_provider_failure`：错误分类与编码。
- `@spi.ModelProvider`、`@spi.ModelRequest`、`@spi.ModelResponse`、`@spi.SpiError`：SPI 契约。
- `@json.Json`：JSON 序列化与解析。

```mermaid
graph LR
AzureProvider["AzureProvider"] --> AzureConfig["AzureConfig"]
AzureProvider --> LocalHttp["@local.send_http"]
AzureProvider --> SpiContract["@spi.ModelProvider"]
AzureProvider --> Json["@json.Json"]
AzureWire["azure_wire"] --> LocalHttp
AzureWire --> SpiContract
AzureWire --> Json
Assembly["assembly_trusted.mbt"] --> AzureProvider
```

**图表来源**
- [azure_provider.mbt:37-125](file://src/platform/model_azure/azure_provider.mbt#L37-L125)
- [azure_wire.mbt:23-300](file://src/platform/model_azure/azure_wire.mbt#L23-L300)
- [assembly_trusted.mbt:401-409](file://src/api/session/assembly_trusted.mbt#L401-L409)

**章节来源**
- [azure_provider.mbt:37-125](file://src/platform/model_azure/azure_provider.mbt#L37-L125)
- [assembly_trusted.mbt:401-409](file://src/api/session/assembly_trusted.mbt#L401-L409)

## 性能与重试特性

### 单次尝试模型

Azure OpenAI 适配器明确不实现重试。`complete` 方法最多调用一次 `send_http`。这意味着：

- 网络超时、DNS 失败、TLS 握手失败、连接重置等都会立即返回错误。
- 适配器不会自动退避。
- 幂等性判断、重试次数、退避策略由 `app/runner` 决定。

这种设计使适配器保持简单、可测试，并且不会掩盖上层重试策略的意图。

### 取消感知

取消令牌在三个关键点被检查：

1. 构建请求之前。
2. 网络交换期间通过 `is_cancelled` probe 传递给传输层。
3. 收到响应之后再次检查。

只要任一阶段检测到取消，就返回 `SpiError::Cancelled`，而不是继续解析响应或伪装成成功。

### 响应解析成本

响应解析是纯 CPU 操作，不涉及 I/O。主要开销来自：

- JSON 解析。
- `choices`、`message`、`content` 的结构校验。
- 文本数组拼接。
- `usage` 字段校验。

对于长文本响应，文本拼接可能成为主要开销；对于大量短响应，JSON 解析和字段查找占主导。

### 建议

- 如果业务需要高可用，应在 runner 层配置重试和退避。
- 如果上游服务频繁返回 429，应结合 `retry-after-ms` 和 `Retry-After` 调整退避策略。
- 如果响应体很大，应关注应用层的 token 预算和输出长度限制。

**章节来源**
- [azure_provider.mbt:27-28](file://src/platform/model_azure/azure_provider.mbt#L27-L28)
- [azure_provider.mbt:92-125](file://src/platform/model_azure/azure_provider.mbt#L92-L125)
- [azure_wire.mbt:302-342](file://src/platform/model_azure/azure_wire.mbt#L302-L342)

## 企业安全、合规与监控

### 凭据安全

- `api_key` 只在内存中存在。
- 密钥只作为 `api-key` 请求头发送。
- 密钥不会出现在 URL、查询字符串、日志、错误详情或调试输出中。
- 配置结构不派生 `Debug`，避免意外打印敏感字段。
- 错误详情只保留固定的脱敏描述和安全的 `error.code`。

### URL 安全

所有可能被拼接到 URL 路径或查询段的值都必须通过 `is_safe_segment` 校验。允许的字符集非常窄，并显式拒绝 `.` 和 `..`，防止路径穿越或额外查询参数注入。

### 错误信息脱敏

服务器错误体被视为不可信输入。适配器只提取符合标识符规则的 `error.code`，不输出 `error.message`、请求头、完整 URL 或响应正文。

### 合规要点

- 不读取环境变量。
- 不从仓库配置文件读取密钥。
- 不记录请求体或响应体。
- 不记录完整 URL。
- 不记录 API Key。
- 不假设特定模型名称、价格或能力。
- 能力画像由可信装配层传入。

### 监控建议

虽然适配器本身不主动上报指标，但它提供了可用于监控的关键信号：

- `SpiError::Provider` 中的编码失败信息包含错误类别、HTTP 状态码和重试延迟。
- `usage_estimated` 可用于区分精确用量和估计用量。
- `FinishReason` 可用于统计停止、长度截断、内容过滤和工具调用。
- 上层 runner 应基于这些信号采集成功率、延迟、限流率和用量。

**章节来源**
- [azure_config.mbt:31-32](file://src/platform/model_azure/azure_config.mbt#L31-L32)
- [azure_config.mbt:64-109](file://src/platform/model_azure/azure_config.mbt#L64-L109)
- [azure_wire.mbt:15-21](file://src/platform/model_azure/azure_wire.mbt#L15-L21)
- [azure_wire.mbt:344-392](file://src/platform/model_azure/azure_wire.mbt#L344-L392)

## 配置模板与部署指南

### 最小配置要素

企业部署 Azure OpenAI 时，通常需要以下配置：

| 配置项 | 示例值 | 说明 |
|---|---|---|
| `base_url` | `https://{resource}.openai.azure.com` | Azure 资源端点或内部网关 |
| `api_key` | 内存中的 Azure API Key | 由可信装配层注入，不读环境变量 |
| `deployment` | `gpt-4o` 或自定义部署名 | 显式部署名优先于请求模型 |
| `api_version` | `2024-02-01` | 非空 URL 安全令牌 |
| `default_model` | 可选回退部署名 | 请求模型为空时使用 |
| `capabilities` | 由装配层提供 | 不硬编码模型名、价格或能力 |

### 端点形态

最终请求形如：

```
POST {base_url}/openai/deployments/{deployment}/chat/completions?api-version={api_version}
```

其中：

- `base_url` 来自 `NetworkConfig.base_url()`。
- 末尾 `/` 会被规范化。
- `/openai/deployments/{deployment}/chat/completions` 由适配器追加。
- `api-version` 来自配置。

### 企业部署步骤

1. 在 Azure 中创建 OpenAI 资源并部署模型。
2. 获取资源端点和 API Key。
3. 在可信装配层构造 `AzureConfig`。
4. 传入已验证的 `NetworkConfig`。
5. 传入内存中的 `api_key`。
6. 传入 `deployment` 或 `default_model`。
7. 传入 `api_version`。
8. 传入由业务决定的 `capabilities`。
9. 通过 `AzureProvider::new` 构建提供商。
10. 由上层 runner 管理重试、预算和事件。

### 与 OpenAI 兼容适配器的选择

如果企业使用内网 OpenAI 兼容网关，可以选择标准 OpenAI 适配器；如果明确要求 Azure 部署、部署名路由和 `api-key` 认证，则选择 Azure 适配器。两者在重试、取消和错误分类方面保持一致，差异主要体现在认证头和端点路径上。

**章节来源**
- [azure_provider.mbt:3-11](file://src/platform/model_azure/azure_provider.mbt#L3-L11)
- [azure_provider.mbt:151-166](file://src/platform/model_azure/azure_provider.mbt#L151-L166)
- [assembly_trusted.mbt:401-409](file://src/api/session/assembly_trusted.mbt#L401-L409)
- [product-spec.md:791-798](file://docs/product-spec.md#L791-L798)

## 故障排除

### 常见错误与排查方向

| 现象 | 可能原因 | 排查方法 |
|---|---|---|
| 构造提供商失败 | `api_key` 为空、为空字符串或含控制字符 | 检查可信装配层是否传入了有效的内存 API Key |
| 构造提供商失败 | `api_version` 不是 URL 安全段 | 检查是否包含空格、`&`、`#`、`/` 等非法字符 |
| 构造提供商失败 | `deployment` 或 `default_model` 非法 | 检查部署名是否只包含字母、数字、`.`、`-`、`_` |
| 请求前失败 | 没有可用的部署名 | 检查配置中的 `deployment`、请求中的 `model` 和 `default_model` |
| 网络失败 | DNS、TLS、代理或超时问题 | 检查 `NetworkConfig`、代理、CA 证书和超时 |
| 401/403 | 认证失败 | 检查 `api-key` 是否正确、权限是否足够 |
| 429 | 限流 | 检查 `retry-after-ms` 或 `Retry-After`，并在上层配置退避 |
| 5xx | 服务端错误 | 检查 Azure 服务状态，并在上层配置重试 |
| 协议失败 | 响应缺少 `choices`、`message` 或 `content` | 检查 Azure 返回体是否符合 Chat Completions 形状 |
| 用量为零 | `usage` 缺失或字段不完整 | 这是预期行为，`usage_estimated` 会标记为估计值 |

### 调试技巧

- 不要依赖错误消息中的原始响应体。适配器刻意脱敏。
- 查看 `SpiError::Provider` 中的编码字符串，确认错误类别、HTTP 状态码和重试延迟。
- 如果怀疑 URL 不安全，检查 `deployment`、`api_version` 和 `default_model`。
- 如果怀疑认证问题，确认使用的是 `api-key` 而不是 `Authorization: Bearer`。
- 如果怀疑结构化输出失败，确认请求携带 schema 且响应包含 `choices[0].message.content`。

### 重试决策

由于适配器不重试，出现 429、5xx 或网络错误时应由上层 runner 决定：

- 是否重试。
- 最大重试次数。
- 初始退避时间。
- 是否使用指数退避。
- 是否尊重 `retry-after-ms`。
- 是否在取消后停止重试。

**章节来源**
- [azure_config.mbt:64-109](file://src/platform/model_azure/azure_config.mbt#L64-L109)
- [azure_provider.mbt:137-206](file://src/platform/model_azure/azure_provider.mbt#L137-L206)
- [azure_wire.mbt:259-342](file://src/platform/model_azure/azure_wire.mbt#L259-L342)

## 结论

Azure OpenAI 提供商是一个边界清晰、安全优先的企业级适配器。它把内部统一的模型调用转换为 Azure 特有的部署名路由和 `api-key` 认证，同时保持对取消、错误分类、用量解析和脱敏输出的严格约束。

它的核心价值在于：

- 明确的配置边界：密钥和端点由可信装配层注入。
- 严格的输入校验：URL 段、API Key、错误码都有白名单保护。
- 清晰的职责划分：适配器只做一次网络尝试，重试和预算由上层负责。
- 可观测的错误格式：失败信息包含类别、状态码和重试延迟，便于企业监控。
- 与标准 OpenAI 适配器一致的调用体验，但适配 Azure 的认证和部署语义。

在企业环境中，建议配合代理、自定义 CA、部署名隔离、API 版本锁定、用量监控和上层重试策略，以获得稳定、可控、可审计的 Azure OpenAI 集成。