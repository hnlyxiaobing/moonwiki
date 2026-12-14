# AI 模型提供商适配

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
- [src/cli/assembly.mbt](file://src/cli/assembly.mbt)
- [src/api/session/assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt)
- [README.md](file://README.md)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与成本考量](#性能与成本考量)
8. [故障排除指南](#故障排除指南)
9. [结论](#结论)
10. [附录：自定义模型提供商开发指南](#附录自定义模型提供商开发指南)

## 引言

本仓库中的 MoonWiki 是一个以 MoonBit 编写的离线优先 Wiki 生成工具。它把 Git 仓库转换为可评审、可增量更新、带证据引用的 Markdown 页面，并通过 `api:spi@v2` 暴露一个冻结的模型扩展边界。模型提供商适配器位于 `platform/model_*` 目录中，实现统一的 `ModelProvider` SPI，负责把内部请求转换为 OpenAI、Anthropic、Gemini、Ollama 和 Azure OpenAI 的具体 HTTP 调用。

本文聚焦以下目标：

- 解释 `ModelProvider` SPI 接口规范及其设计约束。
- 说明各提供商的请求响应格式转换方式。
- 说明取消令牌、错误分类、重试归属、流式处理现状。
- 汇总配置参数、API 密钥管理、速率限制、成本估算与性能调优建议。
- 提供自定义提供商的开发步骤和常见故障排查方法。

## 项目结构

MoonWiki 按依赖方向划分为 `core` → `app` → `api` → `platform` / 入口。模型适配属于 `platform` 层，只实现 `api:spi@v2` 声明的 SPI，不反向依赖应用层或 CLI。

```mermaid
graph TB
A["cli<br/>命令行入口"] --> B["api/session<br/>可信组装根"]
B --> C["api/spi<br/>冻结的 ModelProvider SPI"]
B --> D["platform/model_openai<br/>OpenAI 兼容适配器"]
B --> E["platform/model_anthropic<br/>Anthropic Messages 适配器"]
B --> F["platform/model_gemini<br/>Gemini generateContent 适配器"]
B --> G["platform/model_ollama<br/>Ollama /api/chat 适配器"]
B --> H["platform/model_azure<br/>Azure OpenAI 适配器"]
D --> I["platform/local<br/>HTTP/TLS/代理/CA"]
E --> I
F --> I
G --> I
H --> I
```

**图示来源**

- [src/cli/assembly.mbt:26-63](file://src/cli/assembly.mbt#L26-L63)
- [src/api/session/assembly_trusted.mbt:150-213](file://src/api/session/assembly_trusted.mbt#L150-L213)
- [src/api/session/assembly_trusted.mbt:400-422](file://src/api/session/assembly_trusted.mbt#L400-L422)
- [src/api/spi/model.mbt:335-357](file://src/api/spi/model.mbt#L335-L357)

**章节来源**

- [README.md:23-58](file://README.md#L23-L58)
- [src/cli/assembly.mbt:26-63](file://src/cli/assembly.mbt#L26-L63)
- [src/api/session/assembly_trusted.mbt:150-213](file://src/api/session/assembly_trusted.mbt#L150-L213)

## 核心组件

### 模型 SPI 契约

`ModelProvider` 是模型扩展边界。它只暴露两个能力：

| 成员 | 作用 |
|---|---|
| `capabilities` | 返回当前提供商/模型的声明能力，包括最大输入 token、最大输出 token、上下文窗口、是否支持工具调用和结构化输出。 |
| `complete` | 执行一次完整补全。失败返回 `SpiError`；成功返回 `ModelResponse`。 |

SPI 明确禁止在适配器内部做隐藏重试：一次 `complete` 只做一次尝试，取消令牌会提前短路并返回 `Cancelled`，而不是伪造空响应。

**章节来源**

- [src/api/spi/model.mbt:1-5](file://src/api/spi/model.mbt#L1-L5)
- [src/api/spi/model.mbt:134-143](file://src/api/spi/model.mbt#L134-L143)
- [src/api/spi/model.mbt:149-209](file://src/api/spi/model.mbt#L149-L209)
- [src/api/spi/model.mbt:285-325](file://src/api/spi/model.mbt#L285-L325)
- [src/api/spi/model.mbt:335-357](file://src/api/spi/model.mbt#L335-L357)

### 请求与响应数据模型

| 类型 | 关键字段 | 语义 |
|---|---|---|
| `MessageRole` | `System`、`User`、`Assistant`、`Tool` | 消息角色。 |
| `Message` | `role`、`content`、`name` | 单条聊天消息，内容不能为空。 |
| `Usage` | `input_tokens`、`output_tokens`、`total_tokens` | Token 用量，全部非负。 |
| `FinishReason` | `Stop`、`Length`、`ContentFilter`、`ToolCalls`、`Other` | 结束原因。 |
| `ModelCapabilities` | `max_input_tokens`、`max_output_tokens`、`context_window`、`supports_tools`、`supports_structured_output` | 提供商声明的能力上限。 |
| `ModelRequest` | `request_id`、`model`、`revision`、`schema`、`language`、`temperature`、`max_output_tokens`、`messages` | 一次离线可重放的补全请求。 |
| `ModelResponse` | `text`、`finish_reason`、`usage`、`usage_estimated` | 补全结果；即使内容为空，只要状态合法也是成功响应。 |

**章节来源**

- [src/api/spi/model.mbt:10-37](file://src/api/spi/model.mbt#L10-L37)
- [src/api/spi/model.mbt:70-121](file://src/api/spi/model.mbt#L70-L121)
- [src/api/spi/model.mbt:149-209](file://src/api/spi/model.mbt#L149-L209)
- [src/api/spi/model.mbt:285-325](file://src/api/spi/model.mbt#L285-L325)

### 统一传输抽象

所有提供商适配器都使用相同的私有传输形状：

```mermaid
classDiagram
class ModelProvider {
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse,SpiError~
}
class OpenAiProvider {
-config : OpenAiConfig
-transport : NetworkConfig,HttpRequest,(()->Bool)? -> Result~HttpResponse,HttpError~
+new(config) Result~OpenAiProvider,SpiError~
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse,SpiError~
}
class AnthropicProvider {
-config : AnthropicConfig
-transport : NetworkConfig,HttpRequest,(()->Bool)? -> Result~HttpResponse,HttpError~
+new(config) Result~AnthropicProvider,SpiError~
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse,SpiError~
}
class GeminiProvider {
-config : GeminiConfig
-transport : NetworkConfig,HttpRequest,(()->Bool)? -> Result~HttpResponse,HttpError~
+new(config) Result~GeminiProvider,SpiError~
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse,SpiError~
}
class OllamaProvider {
-config : OllamaConfig
-chat_url : String
-headers : String,String[]
-transport : OllamaTransport
+new(config) Result~OllamaProvider,SpiError~
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse,SpiError~
}
class AzureProvider {
-config : AzureConfig
-transport : NetworkConfig,HttpRequest,(()->Bool)? -> Result~HttpResponse,HttpError~
+new(config) Result~AzureProvider,SpiError~
+capabilities() ModelCapabilities
+complete(request, cancel) Result~ModelResponse,SpiError~
}
ModelProvider <|.. OpenAiProvider
ModelProvider <|.. AnthropicProvider
ModelProvider <|.. GeminiProvider
ModelProvider <|.. OllamaProvider
ModelProvider <|.. AzureProvider
```

**图示来源**

- [src/api/spi/model.mbt:335-357](file://src/api/spi/model.mbt#L335-L357)
- [src/platform/model_openai/provider.mbt:16-29](file://src/platform/model_openai/provider.mbt#L16-L29)
- [src/platform/model_anthropic/provider.mbt:23-50](file://src/platform/model_anthropic/provider.mbt#L23-L50)
- [src/platform/model_gemini/gemini.mbt:68-86](file://src/platform/model_gemini/gemini.mbt#L68-L86)
- [src/platform/model_ollama/ollama_provider.mbt:13-53](file://src/platform/model_ollama/ollama_provider.mbt#L13-L53)
- [src/platform/model_azure/azure_provider.mbt:30-43](file://src/platform/model_azure/azure_provider.mbt#L30-L43)

## 架构总览

模型调用从 CLI 或应用编排进入 `api/session` 的可信组装根，再分发到具体提供商适配器。每个适配器只做三件事：

1. 校验本地配置与请求。
2. 构造一次 HTTP 请求。
3. 把网络响应映射为 `ModelResponse`，把错误映射为 `SpiError`。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Dispatcher as "ModelDispatcher"
participant Provider as "ModelProvider 适配器"
participant Transport as "platform/local send_http"
participant API as "外部模型服务"
Caller->>Dispatcher : "构建 ProviderSettings"
Dispatcher->>Provider : "new(已验证配置)"
Provider-->>Dispatcher : "适配器实例"
Caller->>Provider : "complete(ModelRequest, CancellationToken)"
Provider->>Provider : "检查取消令牌"
Provider->>Provider : "解析模型名与请求体"
Provider->>Transport : "POST 一次请求"
Transport->>API : "HTTP 请求"
API-->>Transport : "HTTP 响应"
Transport-->>Provider : "HttpResponse 或 HttpError"
Provider->>Provider : "分类错误并解析响应"
Provider-->>Caller : "ModelResponse 或 SpiError"
```

**图示来源**

- [src/cli/assembly.mbt:26-63](file://src/cli/assembly.mbt#L26-L63)
- [src/api/session/assembly_trusted.mbt:400-422](file://src/api/session/assembly_trusted.mbt#L400-L422)
- [src/platform/model_openai/provider.mbt:113-162](file://src/platform/model_openai/provider.mbt#L113-L162)
- [src/platform/model_anthropic/provider.mbt:224-308](file://src/platform/model_anthropic/provider.mbt#L224-L308)
- [src/platform/model_gemini/gemini.mbt:188-251](file://src/platform/model_gemini/gemini.mbt#L188-L251)
- [src/platform/model_ollama/ollama_provider.mbt:130-185](file://src/platform/model_ollama/ollama_provider.mbt#L130-L185)
- [src/platform/model_azure/azure_provider.mbt:92-125](file://src/platform/model_azure/azure_provider.mbt#L92-L125)

## 详细组件分析

### OpenAI 兼容提供商

OpenAI 兼容适配器通过 `/chat/completions` 发送 Chat Completions 请求。它接受可选的 `Authorization` 头，因此既可用于官方 OpenAI，也可用于其他兼容网关。

| 关注点 | 实现要点 |
|---|---|
| 端点 | 基于 `NetworkConfig::base_url()` 追加固定路径。 |
| 认证 | 可选 `api_key`；未设置时不发送认证头，适合无鉴权网关。 |
| 模型解析 | 请求中的 `model` 优先；为空时使用配置的 `default_model`。 |
| 能力声明 | 默认保守能力，不承诺工具调用或结构化输出。 |
| 错误编码 | 非成功状态码被编码为 `<class>|<status>|<retry_after_ms>|<redacted_detail>`。 |
| 取消 | 调用前检查；飞行中取消通过 `is_cancelled` 谓词传递给底层 HTTP 客户端。 |
| 重试 | 适配器不做重试；重试由 `app/runner` 决定。 |

**章节来源**

- [src/platform/model_openai/config.mbt:1-74](file://src/platform/model_openai/config.mbt#L1-L74)
- [src/platform/model_openai/provider.mbt:1-29](file://src/platform/model_openai/provider.mbt#L1-L29)
- [src/platform/model_openai/provider.mbt:53-103](file://src/platform/model_openai/provider.mbt#L53-L103)
- [src/platform/model_openai/provider.mbt:113-162](file://src/platform/model_openai/provider.mbt#L113-L162)
- [src/platform/model_openai/provider.mbt:164-197](file://src/platform/model_openai/provider.mbt#L164-L197)
- [src/platform/model_openai/provider.mbt:199-228](file://src/platform/model_openai/provider.mbt#L199-L228)

### Anthropic 提供商

Anthropic 适配器实现 Messages API，使用固定的 API 版本头和 `x-api-key` 头。它不声明工具调用或结构化输出能力，因为该适配器不发送工具定义，也不使用原生 JSON schema 模式。

| 关注点 | 实现要点 |
|---|---|
| 端点 | 基于 `base_url()` 追加 `/v1/messages`，并去除多余尾部斜杠。 |
| 认证 | 可选 `x-api-key`；空字符串会被拒绝。 |
| 模型解析 | 请求模型优先；否则回退到配置的 `default_model`。 |
| 最大输出 token | 请求中的 `max_output_tokens` 优先；否则使用能力默认值；两者都不满足时报错。 |
| 消息集合 | 至少需要一条 user 或 assistant 消息。 |
| 取消 | 调用前、飞行中、响应后都会检查取消。 |
| 错误 | 非成功状态码使用平台错误分类器编码。 |
| 重试 | 适配器只做一次交换。 |

**章节来源**

- [src/platform/model_anthropic/config.mbt:1-78](file://src/platform/model_anthropic/config.mbt#L1-L78)
- [src/platform/model_anthropic/provider.mbt:1-22](file://src/platform/model_anthropic/provider.mbt#L1-L22)
- [src/platform/model_anthropic/provider.mbt:52-108](file://src/platform/model_anthropic/provider.mbt#L52-L108)
- [src/platform/model_anthropic/provider.mbt:110-201](file://src/platform/model_anthropic/provider.mbt#L110-L201)
- [src/platform/model_anthropic/provider.mbt:203-308](file://src/platform/model_anthropic/provider.mbt#L203-L308)
- [src/platform/model_anthropic/provider.mbt:310-324](file://src/platform/model_anthropic/provider.mbt#L310-L324)

### Gemini 提供商

Gemini 适配器直接调用 Google 的 `generateContent` 接口。它对模型名称做了严格的 URL 安全校验，避免模型名注入新的路径段或查询参数。

| 关注点 | 实现要点 |
|---|---|
| 端点 | 基于 `base_url()` 拼接 `/v1beta/models/<model>:generateContent`。 |
| 认证 | 必须提供 `x-goog-api-key`；缺失或不可用会拒绝。 |
| 模型名称 | 允许 `models/` 前缀，最终归一化为单个安全 URL 路径段。 |
| 系统消息 | 多个 system 消息合并到 `systemInstruction.parts[0].text`。 |
| Tool 消息 | 不支持，遇到 tool 消息直接报错。 |
| 结构化输出 | 当请求携带 schema 时设置 `responseMimeType = application/json`，但 schema 文本本身不转发。 |
| 取消 | 调用前、飞行中、响应后均检查取消。 |
| 错误 | 非成功状态、协议解析失败、取消分别映射为不同 `SpiError`。 |
| 重试 | 适配器只做一次交换。 |

**章节来源**

- [src/platform/model_gemini/gemini.mbt:1-44](file://src/platform/model_gemini/gemini.mbt#L1-L44)
- [src/platform/model_gemini/gemini.mbt:45-108](file://src/platform/model_gemini/gemini.mbt#L45-L108)
- [src/platform/model_gemini/gemini.mbt:110-177](file://src/platform/model_gemini/gemini.mbt#L110-L177)
- [src/platform/model_gemini/gemini.mbt:179-251](file://src/platform/model_gemini/gemini.mbt#L179-L251)
- [src/platform/model_gemini/gemini.mbt:265-354](file://src/platform/model_gemini/gemini.mbt#L265-L354)
- [src/platform/model_gemini/gemini.mbt:356-453](file://src/platform/model_gemini/gemini.mbt#L356-L453)

### Ollama 提供商

Ollama 适配器调用本地或网关上的 `/api/chat`。默认情况下它是无认证的，也可以通过 bearer token 访问受保护网关。

| 关注点 | 实现要点 |
|---|---|
| 端点 | 去掉 `base_url()` 尾部斜杠后追加 `/api/chat`。 |
| 认证 | 可选 `Authorization: Bearer <token>`；空 token 会被拒绝。 |
| 模型解析 | 请求模型优先；否则使用配置的 `default_model`。 |
| 请求体 | 包含 `model`、`messages`、`stream:false`、可选 `options.temperature` 等。 |
| 响应解析 | `message.content` 作为文本；`done_reason` 映射为结束原因；token 计数缺失时标记为估计用量。 |
| 取消 | 调用前检查；飞行中取消通过 `send_http` 的谓词传递。 |
| 错误 | 取消、传输错误、非成功状态、协议错误分别编码。 |
| 重试 | 适配器只做一次交换。 |

**章节来源**

- [src/platform/model_ollama/ollama_config.mbt:1-147](file://src/platform/model_ollama/ollama_config.mbt#L1-L147)
- [src/platform/model_ollama/ollama_provider.mbt:1-40](file://src/platform/model_ollama/ollama_provider.mbt#L1-L40)
- [src/platform/model_ollama/ollama_provider.mbt:42-113](file://src/platform/model_ollama/ollama_provider.mbt#L42-L113)
- [src/platform/model_ollama/ollama_provider.mbt:115-185](file://src/platform/model_ollama/ollama_provider.mbt#L115-L185)
- [src/platform/model_ollama/ollama_provider.mbt:187-210](file://src/platform/model_ollama/ollama_provider.mbt#L187-L210)

### Azure OpenAI 提供商

Azure OpenAI 适配器使用部署名而非裸模型名，并在查询参数中携带 `api-version`。部署名解析优先级为：显式配置 > 请求模型 > 默认模型。

| 关注点 | 实现要点 |
|---|---|
| 端点 | `{base_url}/openai/deployments/<deployment>/chat/completions?api-version=<version>`。 |
| 认证 | 使用 `api-key` 请求头，不使用 Bearer。 |
| 部署解析 | 显式配置优先；请求模型次之；默认模型兜底。 |
| 安全校验 | 部署名、默认模型、`api_version` 必须是安全的 URL 片段。 |
| 取消 | 调用前、飞行中、响应后检查取消。 |
| 错误 | 配置错误、HTTP 错误、协议错误分别映射。 |
| 重试 | 适配器只做一次交换。 |

**章节来源**

- [src/platform/model_azure/azure_config.mbt:1-157](file://src/platform/model_azure/azure_config.mbt#L1-L157)
- [src/platform/model_azure/azure_provider.mbt:1-29](file://src/platform/model_azure/azure_provider.mbt#L1-L29)
- [src/platform/model_azure/azure_provider.mbt:30-80](file://src/platform/model_azure/azure_provider.mbt#L30-L80)
- [src/platform/model_azure/azure_provider.mbt:82-125](file://src/platform/model_azure/azure_provider.mbt#L82-L125)
- [src/platform/model_azure/azure_provider.mbt:127-227](file://src/platform/model_azure/azure_provider.mbt#L127-L227)
- [src/platform/model_azure/azure_provider.mbt:229-251](file://src/platform/model_azure/azure_provider.mbt#L229-L251)

### 配置装配与凭据读取

CLI 层负责把用户参数转换为可信的 `ProviderSettings`。对于真实运行，`--model` 是必需的；没有内置默认模型。Ollama 在未显式指定 `--base-url` 时会回退到本地回环地址，其他提供商则要求显式 base URL。

`api/session` 的可信组装根负责根据 `ProviderKind` 创建对应适配器：

- OpenAI 兼容适配器可以不带内存 API key。
- Anthropic 适配器允许网关场景下不发送 `x-api-key`。
- Gemini 和 Azure 适配器要求内存中的 API key。
- Azure 额外需要 `api_version` 和可选的显式 `deployment`。

```mermaid
flowchart TD
Start["CLI 参数"] --> Resolve["解析 provider、model、base_url、token_env"]
Resolve --> Settings["构建 ProviderSettings"]
Settings --> Kind{"ProviderKind"}
Kind --> |"OpenAI 兼容"| OpenAI["OpenAiProvider"]
Kind --> |"Anthropic"| Anthropic["AnthropicProvider"]
Kind --> |"Gemini"| Gemini["GeminiProvider"]
Kind --> |"Ollama"| Ollama["OllamaProvider"]
Kind --> |"Azure"| Azure["AzureProvider"]
OpenAI --> Ready["ModelDispatcher"]
Anthropic --> Ready
Gemini --> Ready
Ollama --> Ready
Azure --> Ready
```

**图示来源**

- [src/cli/assembly.mbt:26-63](file://src/cli/assembly.mbt#L26-L63)
- [src/api/session/assembly_trusted.mbt:150-213](file://src/api/session/assembly_trusted.mbt#L150-L213)
- [src/api/session/assembly_trusted.mbt:400-422](file://src/api/session/assembly_trusted.mbt#L400-L422)

**章节来源**

- [src/cli/assembly.mbt:26-63](file://src/cli/assembly.mbt#L26-L63)
- [src/api/session/assembly_trusted.mbt:150-213](file://src/api/session/assembly_trusted.mbt#L150-L213)
- [src/api/session/assembly_trusted.mbt:400-422](file://src/api/session/assembly_trusted.mbt#L400-L422)

## 依赖关系分析

模型适配器的依赖方向严格单向：

- `platform/model_*` 只依赖 `api:spi@v2` 和 `platform/local`。
- 适配器不 import `app`、`cli` 或 `core`。
- 重试、预算、取消传播、事件上报由 `app/runner` 负责。
- 所有适配器共享同一错误编码约定，使上层无需解析提供商自然语言。

```mermaid
graph LR
SPI["api/spi<br/>ModelProvider"] --> OpenAI["platform/model_openai"]
SPI --> Anthropic["platform/model_anthropic"]
SPI --> Gemini["platform/model_gemini"]
SPI --> Ollama["platform/model_ollama"]
SPI --> Azure["platform/model_azure"]
OpenAI --> Local["platform/local"]
Anthropic --> Local
Gemini --> Local
Ollama --> Local
Azure --> Local
```

**图示来源**

- [src/api/spi/model.mbt:335-357](file://src/api/spi/model.mbt#L335-L357)
- [src/platform/model_openai/provider.mbt:1-15](file://src/platform/model_openai/provider.mbt#L1-L15)
- [src/platform/model_anthropic/provider.mbt:1-22](file://src/platform/model_anthropic/provider.mbt#L1-L22)
- [src/platform/model_gemini/gemini.mbt:1-9](file://src/platform/model_gemini/gemini.mbt#L1-L9)
- [src/platform/model_ollama/ollama_provider.mbt:1-12](file://src/platform/model_ollama/ollama_provider.mbt#L1-L12)
- [src/platform/model_azure/azure_provider.mbt:1-29](file://src/platform/model_azure/azure_provider.mbt#L1-L29)

**章节来源**

- [README.md:23-58](file://README.md#L23-L58)
- [src/api/spi/model.mbt:335-357](file://src/api/spi/model.mbt#L335-L357)

## 性能与成本考量

### 流式处理

当前 SPI 的 `complete` 是同步方法，适配器对每个调用只做一次完整 HTTP 交换。代码注释明确指出：适配器不实现流式处理，`stream` 始终为 `false`，也没有流式事件通道。因此，流式输出不是当前 SPI 的职责范围。

### 重试与速率限制

适配器不缓存重试次数，也不做指数退避。失败直接返回 `SpiError`，由 `app/runner` 决定是否需要保留预算并重试。这意味着：

- 适配器不应自行 sleep。
- 适配器不应维护全局计数器。
- 速率限制、超时、退避策略应集中在调用方。

### 成本估算

`ModelResponse` 同时携带实际用量和估计用量标志。当提供商返回部分 token 计数时，适配器应把缺失字段视为估计值，而不是伪造完整计数。成本结算应由上层结合价格表完成，适配器不硬编码价格。

### 性能调优建议

| 优化项 | 建议 |
|---|---|
| 连接复用 | 由 `platform/local` 的 HTTP 客户端负责；适配器只构造单次请求。 |
| 超时控制 | 通过 `NetworkSettings::with_timeout_ms` 传入，避免长时间阻塞。 |
| 代理与 CA | 通过 `NetworkSettings` 配置，适配器不直接读取环境变量。 |
| 请求体积 | 避免发送不必要的 `revision`、`language`、`request_id` 字段。 |
| 能力声明 | 保守声明能力，避免上层误判上下文窗口或工具能力。 |
| 取消传播 | 尽早检查取消令牌，避免无效网络请求。 |

**章节来源**

- [src/api/spi/model.mbt:335-357](file://src/api/spi/model.mbt#L335-L357)
- [src/platform/model_ollama/ollama_provider.mbt:1-12](file://src/platform/model_ollama/ollama_provider.mbt#L1-L12)
- [src/platform/model_openai/provider.mbt:1-15](file://src/platform/model_openai/provider.mbt#L1-L15)
- [src/platform/model_anthropic/provider.mbt:1-22](file://src/platform/model_anthropic/provider.mbt#L1-L22)
- [src/platform/model_gemini/gemini.mbt:1-9](file://src/platform/model_gemini/gemini.mbt#L1-L9)
- [src/platform/model_azure/azure_provider.mbt:1-29](file://src/platform/model_azure/azure_provider.mbt#L1-L29)
- [src/api/session/assembly_trusted.mbt:141-148](file://src/api/session/assembly_trusted.mbt#L141-L148)

## 故障排除指南

### 常见错误分类

| 错误类别 | 触发条件 | 处理方式 |
|---|---|---|
| `InvalidArgument` | 空 model、空 api_key、非法能力、非法 URL 片段、缺少必填字段 | 在构造或请求前快速失败，不发起网络请求。 |
| `Cancelled` | 取消令牌已触发或飞行中被取消 | 立即返回，不报告成功响应。 |
| `Provider` | HTTP 非成功状态、传输错误、协议解析失败 | 使用 `<class>|<status>|<retry_after_ms>|<redacted_detail>` 编码，供上层分类重试。 |

### 凭据泄露防护

所有适配器都遵循相同的安全原则：

- API key 只存在于内存中。
- 认证信息只放入请求头。
- 错误消息不包含完整 URL、请求头、响应体或密钥。
- 配置类型不派生 `Debug`，防止日志意外打印密钥。
- Gemini、Azure、Anthropic、OpenAI、Ollama 都在各自构造函数或 `complete` 中校验密钥可用性。

### 典型问题定位

| 现象 | 可能原因 | 排查方向 |
|---|---|---|
| 提示 model 为空 | 请求未携带 model，且未配置 default_model | 检查 `ModelRequest::make` 和装配逻辑。 |
| Gemini 报模型名不安全 | 模型名包含 `/`、`:`、空格或非 ASCII 字符 | 检查 `normalize_model_name` 规则。 |
| Azure 报部署名不安全 | deployment、default_model 或 api_version 含非法字符 | 检查 `is_safe_segment`。 |
| Anthropic 报 max_output_tokens 必填 | 请求和配置都没有正数输出 token | 检查 `resolve_max_tokens`。 |
| Ollama 报 bearer token 为空 | 配置了空 token | 检查 `OllamaProvider::new_with_transport`。 |
| 非 2xx 状态码 | 提供商限流、鉴权失败或路由错误 | 查看 `classify_status` 和 `encode_provider_failure`。 |
| 取消后仍收到响应 | 飞行中取消未正确传播 | 检查 `is_cancelled` 谓词和后响应检查。 |

**章节来源**

- [src/platform/model_openai/provider.mbt:186-197](file://src/platform/model_openai/provider.mbt#L186-L197)
- [src/platform/model_anthropic/provider.mbt:166-201](file://src/platform/model_anthropic/provider.mbt#L166-L201)
- [src/platform/model_anthropic/provider.mbt:293-324](file://src/platform/model_anthropic/provider.mbt#L293-L324)
- [src/platform/model_gemini/gemini.mbt:127-169](file://src/platform/model_gemini/gemini.mbt#L127-L169)
- [src/platform/model_gemini/gemini.mbt:300-341](file://src/platform/model_gemini/gemini.mbt#L300-L341)
- [src/platform/model_ollama/ollama_provider.mbt:73-113](file://src/platform/model_ollama/ollama_provider.mbt#L73-L113)
- [src/platform/model_azure/azure_config.mbt:59-157](file://src/platform/model_azure/azure_config.mbt#L59-L157)
- [src/platform/model_azure/azure_provider.mbt:169-227](file://src/platform/model_azure/azure_provider.mbt#L169-L227)

## 结论

MoonWiki 的模型提供商适配采用清晰的 SPI 分层：`api:spi@v2` 冻结契约，`platform/model_*` 提供零重试、零假成功的单一尝试适配器，`platform/local` 负责 HTTP、TLS、代理和 CA，`api/session` 负责可信装配，`app/runner` 负责重试、预算和取消传播。

这种设计的优点是：

- 适配器职责单一，易于测试和替换。
- 错误编码统一，上层无需解析提供商文案。
- 凭据只在内存中流动，不会进入日志、URL 或报告。
- 能力声明保守，避免上层误判模型特性。

缺点是：

- 当前 SPI 不支持流式响应。
- 重试和速率限制不在适配器内，需要调用方正确实现。
- 价格和能力必须由可信装配层传入，适配器不硬编码。

## 附录：自定义模型提供商开发指南

### 第一步：理解 SPI 边界

新增提供商必须实现 `ModelProvider` 的两个方法：

- `capabilities` 返回保守且真实的模型能力。
- `complete` 只做一次尝试，返回 `Result[ModelResponse, SpiError]`。

不要添加 `retry` 方法，也不要引入隐藏的重试策略。

### 第二步：选择传输方式

推荐复用 `platform/local` 的 `send_http`，并把取消谓词传给底层 HTTP 客户端。如果需要在白盒测试中注入 fake，可以使用包私有的 transport seam，但不要把它加入公共 `.mbti`。

### 第三步：构造安全配置

配置对象应：

- 不派生 `Debug`。
- 不公开 API key 字段。
- 只接受来自可信装配层的值。
- 在构造阶段校验长度、空白字符和控制字符。
- 对 URL 片段执行白名单校验。

### 第四步：实现请求映射

映射时应遵守以下规则：

- 不发送 `revision`、`language`、`request_id` 等本地元数据。
- 不发送 schema 原文，除非目标 API 明确要求。
- 不伪造空成功响应。
- 不假设工具调用一定可用。
- 对 system、user、assistant、tool 消息做显式分支处理。

### 第五步：实现响应映射

响应映射应：

- 把文本、结束原因、token 用量分离。
- 对缺失的 token 计数设置 `usage_estimated = true`。
- 对未知结束原因使用 `Other(String)`。
- 对非 2xx 状态码使用平台错误分类器。
- 对协议错误使用 `fatal_protocol` 类。

### 第六步：实现取消与错误

`complete` 应：

- 在发起任何工作前检查取消。
- 把取消谓词传给传输层。
- 在响应返回后再检查一次取消。
- 把 `HttpError::Cancelled` 映射为 `SpiError::Cancelled`。
- 把其他错误映射为 `SpiError::Provider`。

### 第七步：编写测试

测试应覆盖：

- 有效请求的正常响应。
- 空 model、空 key、非法 URL 片段的快速失败。
- 非 2xx 状态码的错误编码。
- 取消令牌在调用前、飞行中、响应后的行为。
- 凭据不出现在错误消息、日志或描述中。
- 通过注入的 fake transport 进行离线 L0 测试。

### 第八步：接入装配层

在 `api/session` 的可信装配根中添加新的 `ProviderKind`，并根据现有模式创建配置和适配器。确保：

- 凭据只从 `ProviderSettings::with_token_env` 读取。
- 能力由可信装配层传入。
- 日志描述不包含密钥。
- 错误信息可读但不泄露敏感字段。

**章节来源**

- [src/api/spi/model.mbt:335-357](file://src/api/spi/model.mbt#L335-L357)
- [src/platform/model_openai/provider.mbt:16-51](file://src/platform/model_openai/provider.mbt#L16-L51)
- [src/platform/model_anthropic/provider.mbt:23-50](file://src/platform/model_anthropic/provider.mbt#L23-L50)
- [src/platform/model_gemini/gemini.mbt:68-125](file://src/platform/model_gemini/gemini.mbt#L68-L125)
- [src/platform/model_ollama/ollama_provider.mbt:13-53](file://src/platform/model_ollama/ollama_provider.mbt#L13-L53)
- [src/platform/model_azure/azure_provider.mbt:30-80](file://src/platform/model_azure/azure_provider.mbt#L30-L80)
- [src/api/session/assembly_trusted.mbt:150-213](file://src/api/session/assembly_trusted.mbt#L150-L213)