# Ollama 本地模型提供商

<cite>
**本文引用的文件**
- [ollama_provider.mbt](file://src/platform/model_ollama/ollama_provider.mbt)
- [ollama_config.mbt](file://src/platform/model_ollama/ollama_config.mbt)
- [ollama_wire.mbt](file://src/platform/model_ollama/ollama_wire.mbt)
- [test_support_wbtest.mbt](file://src/platform/model_ollama/test_support_wbtest.mbt)
- [ollama_mapping_wbtest.mbt](file://src/platform/model_ollama/ollama_mapping_wbtest.mbt)
- [ollama_errors_wbtest.mbt](file://src/platform/model_ollama/ollama_errors_wbtest.mbt)
- [assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt)
- [assembly_test.mbt](file://src/api/session/assembly_test.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与资源限制](#性能与资源限制)
8. [故障排除指南](#故障排除指南)
9. [结论](#结论)
10. [附录：配置模板与部署要点](#附录配置模板与部署要点)

## 简介

Ollama 本地模型提供商是 MoonBit Wiki 平台中用于调用本地或内网 Ollama 服务的适配器实现。它通过一次同步 HTTP 请求访问 Ollama 的 `/api/chat` 接口，将平台内部的 `ModelRequest` 转换为 Ollama JSON 请求体，再把响应解析为平台的 `ModelResponse`。该实现遵循“单次尝试、不重试、不流式、不伪造成功”的设计原则，把重试、预算和退避决策交给上层运行器负责。

本文件面向希望理解 OllamaProvider 实现细节、配置方式、错误分类、离线使用场景和本地化部署优势的读者。文档中的代码路径以源码文件引用形式给出，避免直接粘贴大段源码。

## 项目结构

Ollama 适配器的核心位于 `src/platform/model_ollama` 包中，主要包含以下职责清晰的模块：

| 文件 | 职责 |
|---|---|
| [ollama_config.mbt](file://src/platform/model_ollama/ollama_config.mbt) | 不可变配置对象，封装网络端点、可选 Bearer Token、默认模型和声明能力；提供日志安全的描述方法 |
| [ollama_provider.mbt](file://src/platform/model_ollama/ollama_provider.mbt) | 具体 Provider 实现，构造聊天 URL、组装请求头、发起单次 HTTP 交换并解析结果 |
| [ollama_wire.mbt](file://src/platform/model_ollama/ollama_wire.mbt) | 纯函数映射层，负责请求体构建、响应解析、结束原因映射、用量统计和错误分类 |
| [test_support_wbtest.mbt](file://src/platform/model_ollama/test_support_wbtest.mbt) | 测试支撑工具，提供假传输、请求构造、完成调用辅助函数 |
| [ollama_mapping_wbtest.mbt](file://src/platform/model_ollama/ollama_mapping_wbtest.mbt) | 覆盖端点归一化、请求体映射、响应解析、能力来源等映射行为 |
| [ollama_errors_wbtest.mbt](file://src/platform/model_ollama/ollama_errors_wbtest.mbt) | 覆盖状态码分类、重试策略、取消语义、凭据泄露防护和单次尝试保证 |

在应用装配层，[assembly_trusted.mbt](file://src/api/session/assembly_trusted.mbt) 根据提供者类型创建 `OllamaConfig` 和 `OllamaProvider`，并把其能力与描述暴露给调度器。

```mermaid
graph TB
A["会话装配层<br/>assembly_trusted.mbt"] --> B["OllamaConfig<br/>ollama_config.mbt"]
A --> C["OllamaProvider<br/>ollama_provider.mbt"]
C --> D["HTTP 传输<br/>@local.send_http"]
C --> E["协议映射层<br/>ollama_wire.mbt"]
E --> F["平台 SPI 请求与响应"]
E --> G["平台 SPI 错误分类"]
H["单元测试<br/>mapping / errors / test_support"] --> C
H --> E
```

**图表来源**
- [assembly_trusted.mbt:370-394](file://src/api/session/assembly_trusted.mbt#L370-L394)
- [ollama_config.mbt:14-147](file://src/platform/model_ollama/ollama_config.mbt#L14-L147)
- [ollama_provider.mbt:1-210](file://src/platform/model_ollama/ollama_provider.mbt#L1-L210)
- [ollama_wire.mbt:1-239](file://src/platform/model_ollama/ollama_wire.mbt#L1-L239)

**章节来源**
- [ollama_config.mbt:1-147](file://src/platform/model_ollama/ollama_config.mbt#L1-L147)
- [ollama_provider.mbt:1-210](file://src/platform/model_ollama/ollama_provider.mbt#L1-L210)
- [ollama_wire.mbt:1-239](file://src/platform/model_ollama/ollama_wire.mbt#L1-L239)
- [assembly_trusted.mbt:370-394](file://src/api/session/assembly_trusted.mbt#L370-L394)

## 核心组件

### OllamaConfig：不可变配置

`OllamaConfig` 是 Provider 的配置载体，包含：

- 网络配置：由可信装配层从用户配置构建，只消费不修改。
- 可选 Bearer Token：内存级凭据，仅用于构造 `Authorization` 请求头，不出现在 URL、错误详情或日志摘要中。
- 可选默认模型：当请求未携带模型名时作为防御性回退。
- 声明能力：来自可信配置，而非硬编码模型表。

公共构造流程是“先创建基础配置，再注入可选凭据和默认模型”。日志安全描述方法只输出网络描述和认证模式名称，不输出令牌值。

**章节来源**
- [ollama_config.mbt:14-147](file://src/platform/model_ollama/ollama_config.mbt#L14-L147)

### OllamaProvider：单次同步聊天调用

`OllamaProvider` 的核心行为如下：

- 构造阶段校验默认模型、Bearer Token 和可构造的请求头集合，失败时快速返回配置类错误。
- 聊天 URL 由 `base_url` 去掉尾部斜杠后追加 `/api/chat` 得到，因此支持网关路径前缀。
- 每次 `complete` 最多发起一次 HTTP 交换，不重试、不流式、不改写提示词。
- 取消令牌在发起任何工作前检查；传输层的取消会映射为平台取消错误。
- 非 2xx 响应进入 HTTP 状态分类；JSON 解析或字段缺失进入协议失败分类。

**章节来源**
- [ollama_provider.mbt:1-210](file://src/platform/model_ollama/ollama_provider.mbt#L1-L210)

### 协议映射层：请求与响应转换

`ollama_wire.mbt` 承担纯函数映射职责：

- 请求体包含 `model`、`messages`、`stream=false`、`options`，以及存在 schema 时的 `format="json"`。
- `temperature` 映射到 `options.temperature`。
- `max_output_tokens` 映射到 `options.num_predict`。
- `revision`、`language`、`request_id` 不上线，仅保留在平台请求中用于指纹或录制回放。
- 响应文本来自 `message.content`。
- `done_reason` 映射为 `Stop`、`Length` 或未知原始值；缺少 `done_reason` 时按 `done` 字段回退。
- `prompt_eval_count` 与 `eval_count` 合并为 `Usage`；任一缺失则标记用量估计。
- 非 2xx 响应、JSON 解析失败、结构缺失、字段类型错误均返回固定格式的 Provider 错误，不回显敏感内容。

**章节来源**
- [ollama_wire.mbt:1-239](file://src/platform/model_ollama/ollama_wire.mbt#L1-L239)

## 架构总览

下图展示从会话装配到 Ollama 服务的一次完整调用链路。

```mermaid
sequenceDiagram
participant App as "应用装配层"
participant Config as "OllamaConfig"
participant Provider as "OllamaProvider"
participant Wire as "协议映射层"
participant Local as "本地 HTTP 传输"
participant Server as "Ollama 服务"
App->>Config : "创建配置并注入默认模型与可选令牌"
App->>Provider : "构造 Provider"
Provider->>Local : "发送 POST /api/chat"
Local-->>Provider : "返回 HTTP 响应"
Provider->>Wire : "解析响应体"
Wire-->>Provider : "返回 ModelResponse 或 Provider 错误"
Provider-->>App : "返回结果或错误"
```

**图表来源**
- [assembly_trusted.mbt:370-394](file://src/api/session/assembly_trusted.mbt#L370-L394)
- [ollama_provider.mbt:152-185](file://src/platform/model_ollama/ollama_provider.mbt#L152-L185)
- [ollama_wire.mbt:28-57](file://src/platform/model_ollama/ollama_wire.mbt#L28-L57)
- [ollama_wire.mbt:89-124](file://src/platform/model_ollama/ollama_wire.mbt#L89-L124)

## 详细组件分析

### 配置参数与端点归一化

`base_url` 是 Ollama 服务根地址，例如本地 `http://127.0.0.1:11434` 或网关前缀 `https://gateway.internal/ollama/`。端点归一化规则是：

1. 去掉所有尾部斜杠。
2. 追加 `/api/chat`。

因此多种写法最终都指向同一个聊天端点，同时保留网关路径前缀。配置对象还提供认证模式名称，便于诊断而不泄露凭据。

```mermaid
flowchart TD
Start["输入 base_url"] --> Trim["去除尾部斜杠"]
Trim --> Append["追加 /api/chat"]
Append --> Result["得到聊天端点"]
```

**图表来源**
- [ollama_config.mbt:129-146](file://src/platform/model_ollama/ollama_config.mbt#L129-L146)

**章节来源**
- [ollama_config.mbt:35-147](file://src/platform/model_ollama/ollama_config.mbt#L35-L147)
- [ollama_mapping_wbtest.mbt:10-34](file://src/platform/model_ollama/ollama_mapping_wbtest.mbt#L10-L34)

### 请求体构建与选项映射

请求体始终包含模型、消息列表、`stream=false` 和 `options` 对象。可选字段包括：

- `options.temperature`：来自请求温度。
- `options.num_predict`：来自请求最大输出 token 数。
- `format="json"`：当请求携带 schema 时启用结构化输出。

消息条目只包含角色和内容，不包含额外字段。多字节文本和转义字符由标准 JSON 编码器处理，保证往返一致。

```mermaid
flowchart TD
Req["平台 ModelRequest"] --> Build["构建 messages 数组"]
Build --> Options["构建 options 对象"]
Options --> Payload["构建顶层 payload"]
Payload --> Schema{"是否携带 schema"}
Schema --> |是| AddFormat["添加 format=json"]
Schema --> |否| SkipFormat["不添加 format"]
AddFormat --> Json["序列化为 JSON 字符串"]
SkipFormat --> Json
```

**图表来源**
- [ollama_wire.mbt:28-57](file://src/platform/model_ollama/ollama_wire.mbt#L28-L57)

**章节来源**
- [ollama_wire.mbt:21-57](file://src/platform/model_ollama/ollama_wire.mbt#L21-L57)
- [ollama_mapping_wbtest.mbt:84-178](file://src/platform/model_ollama/ollama_mapping_wbtest.mbt#L84-L178)

### 响应解析与结束原因映射

响应解析流程如下：

1. 将响应体解析为 JSON 对象。
2. 提取 `message.content` 作为文本。
3. 解析结束原因：优先使用 `done_reason`，其次回退到 `done`。
4. 解析用量：合并 `prompt_eval_count` 与 `eval_count`，任一缺失则标记估计。
5. 构造平台 `ModelResponse`。

若 JSON 无效、字段缺失或类型错误，则返回协议失败错误，而不是空响应。

```mermaid
flowchart TD
Body["HTTP 响应体"] --> Parse["解析 JSON 对象"]
Parse --> Message{"是否存在 message"}
Message --> |否| ProtocolErr["协议失败"]
Message --> |是| Content{"是否存在 content"}
Content --> |否| ProtocolErr
Content --> |是| Finish["解析 done_reason 或 done"]
Finish --> Usage["解析 prompt_eval_count 与 eval_count"]
Usage --> Response["构造 ModelResponse"]
```

**图表来源**
- [ollama_wire.mbt:89-181](file://src/platform/model_ollama/ollama_wire.mbt#L89-L181)

**章节来源**
- [ollama_wire.mbt:82-181](file://src/platform/model_ollama/ollama_wire.mbt#L82-L181)
- [ollama_mapping_wbtest.mbt:218-318](file://src/platform/model_ollama/ollama_mapping_wbtest.mbt#L218-L318)

### 错误处理与重试策略

OllamaProvider 的错误处理遵循以下规则：

- 取消令牌在发起请求前检查，返回平台取消错误。
- 传输层取消也映射为平台取消错误。
- 非 2xx HTTP 状态进入 Provider 错误，并使用状态分类、状态码和 `Retry-After` 毫秒数。
- JSON 解析失败、结构缺失、字段类型错误进入协议失败错误。
- Provider 不重试；上层运行器负责重试、预算和退避。

测试覆盖了可重试状态码、429 的 `Retry-After`、认证与请求类致命状态、模型未找到、传输错误、取消语义和单次尝试保证。

```mermaid
flowchart TD
Call["complete 调用"] --> CancelCheck{"取消令牌已取消？"}
CancelCheck --> |是| Cancelled["返回取消错误"]
CancelCheck --> |否| Send["发起 HTTP 请求"]
Send --> Status{"HTTP 状态是否 2xx"}
Status --> |否| Classify["按状态分类并返回 Provider 错误"]
Status --> |是| Parse["解析 JSON 响应"]
Parse --> Valid{"结构有效且字段正确？"}
Valid --> |否| Protocol["返回协议失败错误"]
Valid --> |是| Success["返回 ModelResponse"]
```

**图表来源**
- [ollama_provider.mbt:152-185](file://src/platform/model_ollama/ollama_provider.mbt#L152-L185)
- [ollama_wire.mbt:203-239](file://src/platform/model_ollama/ollama_wire.mbt#L203-L239)
- [ollama_errors_wbtest.mbt:15-206](file://src/platform/model_ollama/ollama_errors_wbtest.mbt#L15-L206)

**章节来源**
- [ollama_provider.mbt:1-210](file://src/platform/model_ollama/ollama_provider.mbt#L1-L210)
- [ollama_wire.mbt:203-239](file://src/platform/model_ollama/ollama_wire.mbt#L203-L239)
- [ollama_errors_wbtest.mbt:1-286](file://src/platform/model_ollama/ollama_errors_wbtest.mbt#L1-L286)

### 凭据注入与安全边界

Bearer Token 的生命周期严格限定在内存中：

- 通过配置对象的私有字段注入。
- 仅在构造请求头时读取。
- 不出现在 URL、错误详情、日志摘要或调试输出中。
- 空令牌或含控制字符的令牌在构造阶段被拒绝。
- 无令牌时使用本地 Ollama 默认行为，不发送 `Authorization` 头。

**章节来源**
- [ollama_config.mbt:1-13](file://src/platform/model_ollama/ollama_config.mbt#L1-L13)
- [ollama_config.mbt:55-92](file://src/platform/model_ollama/ollama_config.mbt#L55-L92)
- [ollama_provider.mbt:91-113](file://src/platform/model_ollama/ollama_provider.mbt#L91-L113)
- [ollama_mapping_wbtest.mbt:37-77](file://src/platform/model_ollama/ollama_mapping_wbtest.mbt#L37-L77)
- [ollama_errors_wbtest.mbt:212-285](file://src/platform/model_ollama/ollama_errors_wbtest.mbt#L212-L285)

### 与云端模型的差异

与 OpenAI、Anthropic、Gemini、Azure 等云端模型相比，Ollama 适配器的关键差异包括：

| 维度 | Ollama 本地适配 | 典型云端模型 |
|---|---|---|
| 网络目标 | 本地或内网 `/api/chat` | 云端 API 域名 |
| 认证方式 | 可选 Bearer Token，默认无需密钥 | 通常需要 API Key 或云环境凭据 |
| 重试策略 | Provider 不重试，由上层决定 | 通常由 SDK 或上层统一处理 |
| 流式输出 | 固定关闭流式 | 部分云端支持服务端流式 |
| 模型管理 | 由 Ollama 进程管理，不在 Provider 内下载 | 通常由云端自动选择版本 |
| 离线使用 | 可在本地或内网完全离线运行 | 需要网络连接 |

**章节来源**
- [ollama_provider.mbt:1-12](file://src/platform/model_ollama/ollama_provider.mbt#L1-L12)
- [assembly_test.mbt:106-122](file://src/api/session/assembly_test.mbt#L106-L122)

## 依赖关系分析

OllamaProvider 对外暴露稳定的 SPI 实现，对内依赖本地网络抽象和平台 DTO。

```mermaid
classDiagram
class OllamaConfig {
-network
-bearer_token
-default_model
-capabilities
+new(network, capabilities)
+with_bearer_token(token)
+with_default_model(model)
+auth_mode()
+default_model()
+capabilities()
+describe()
}
class OllamaProvider {
-config
-chat_url
-headers
-transport
+new(config)
+capabilities()
+describe()
+complete(request, cancel)
}
class OllamaTransport {
+send(network, request, is_cancelled)
}
class ModelProvider {
<<interface>>
+capabilities()
+complete(request, cancel)
}
OllamaProvider --> OllamaConfig : "使用"
OllamaProvider --> OllamaTransport : "通过私有接缝调用"
OllamaProvider ..|> ModelProvider : "实现"
```

**图表来源**
- [ollama_config.mbt:14-147](file://src/platform/model_ollama/ollama_config.mbt#L14-L147)
- [ollama_provider.mbt:21-113](file://src/platform/model_ollama/ollama_provider.mbt#L21-L113)
- [ollama_provider.mbt:191-210](file://src/platform/model_ollama/ollama_provider.mbt#L191-L210)

**章节来源**
- [ollama_provider.mbt:1-210](file://src/platform/model_ollama/ollama_provider.mbt#L1-L210)
- [ollama_config.mbt:1-147](file://src/platform/model_ollama/ollama_config.mbt#L1-L147)

## 性能与资源限制

OllamaProvider 本身不做缓存、不维护全局状态、不进行重试，因此单次调用的性能主要由以下因素决定：

- 单次同步 HTTP 请求延迟。
- JSON 序列化与反序列化开销。
- 响应体大小和 token 数量。
- 底层网络超时、代理和连接池配置。
- Ollama 服务端的模型加载、上下文窗口和推理资源。

建议关注：

- 合理设置 `base_url`，避免不必要的网关跳转。
- 使用合适的 `temperature` 和 `num_predict`，避免过长输出。
- 在上层运行器中配置重试、预算和退避策略。
- 监控 Ollama 进程的 GPU/CPU、显存和磁盘 I/O。
- 对高频调用考虑在 Ollama 侧预加载常用模型。

本节为通用指导，不直接分析具体源码文件。

## 故障排除指南

常见问题和排查方向如下：

| 现象 | 可能原因 | 排查建议 |
|---|---|---|
| 构造 Provider 时报空默认模型 | 配置中设置了空字符串默认模型 | 检查默认模型是否为空 |
| 构造 Provider 时报空 Bearer Token | 配置中注入了空令牌 | 检查令牌来源和注入逻辑 |
| 请求失败但无重试 | Provider 设计为单次尝试 | 检查上层运行器是否配置重试 |
| 429 限流 | Ollama 或网关限流 | 查看 `Retry-After` 并调整调用频率 |
| 401 或 403 | 认证失败 | 检查 Bearer Token 是否正确注入 |
| 404 模型未找到 | Ollama 中未拉取对应模型 | 在 Ollama 侧执行模型拉取 |
| JSON 解析失败 | 服务端返回非 JSON 或结构异常 | 检查服务端响应格式 |
| 用量估计为真 | 响应缺少 token 计数 | 检查 Ollama 版本和响应字段 |
| 取消无效 | 取消令牌未在正确时机检查 | 检查调用链中的取消传播 |

**章节来源**
- [ollama_mapping_wbtest.mbt:37-77](file://src/platform/model_ollama/ollama_mapping_wbtest.mbt#L37-L77)
- [ollama_errors_wbtest.mbt:15-206](file://src/platform/model_ollama/ollama_errors_wbtest.mbt#L15-L206)
- [ollama_wire.mbt:203-239](file://src/platform/model_ollama/ollama_wire.mbt#L203-L239)

## 结论

Ollama 本地模型提供商是一个简洁、可测试、安全边界清晰的适配器实现。它把网络交换、协议映射和错误分类集中在少数文件中，并通过私有传输接缝让单元测试可以在离线环境下验证请求映射、响应解析、错误分类和凭据安全。Provider 不重试、不流式、不伪造成功，把可靠性决策交给上层运行器，从而保持职责单一、行为可预测。

对于本地化和离线部署，Ollama 的优势在于不需要云端密钥、可以完全在内网运行、并且模型生命周期由 Ollama 进程管理。生产使用时应重点关注端点配置、认证注入、超时与重试策略，以及 Ollama 服务端的资源容量。

## 附录：配置模板与部署要点

### 配置要点

- `base_url`：填写 Ollama 服务根地址，例如 `http://127.0.0.1:11434` 或网关前缀。
- `model`：填写要使用的模型名称，例如 `llama3.2`。
- `options`：通过平台请求传入 `temperature` 和 `max_output_tokens`，分别映射到 `options.temperature` 和 `options.num_predict`。
- 结构化输出：当请求携带 schema 时，请求体会包含 `format="json"`。
- 认证：如需内部网关保护，可通过配置注入 Bearer Token；否则默认不发送 `Authorization` 头。

**章节来源**
- [ollama_config.mbt:35-92](file://src/platform/model_ollama/ollama_config.mbt#L35-L92)
- [ollama_wire.mbt:28-57](file://src/platform/model_ollama/ollama_wire.mbt#L28-L57)
- [assembly_trusted.mbt:370-394](file://src/api/session/assembly_trusted.mbt#L370-L394)

### Docker 部署建议

Ollama 官方镜像适合在容器环境中运行本地模型。部署时应注意：

- 暴露 Ollama 端口供应用访问。
- 挂载持久卷保存模型数据。
- 通过环境变量或启动参数设置模型列表。
- 在应用侧将 `base_url` 指向容器 IP 或服务名。
- 如需网关保护，可在反向代理层校验 Bearer Token，并在应用侧注入相同令牌。

本节为通用部署指导，不直接分析具体源码文件。

### 与云端模型的使用差异

- 本地 Ollama 不需要 API Key，适合离线、内网和数据不出域的场景。
- 云端模型通常需要密钥、配额和网络连通性。
- Provider 层对两类模型采用统一的 SPI，上层调用方式一致。
- 重试、预算和观测应在上层统一处理，而不是依赖 Provider 内部逻辑。

**章节来源**
- [assembly_test.mbt:106-122](file://src/api/session/assembly_test.mbt#L106-L122)
- [ollama_provider.mbt:1-12](file://src/platform/model_ollama/ollama_provider.mbt#L1-L12)