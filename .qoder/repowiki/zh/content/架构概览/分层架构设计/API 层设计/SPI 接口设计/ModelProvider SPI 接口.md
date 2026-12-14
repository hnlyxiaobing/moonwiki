# ModelProvider SPI 接口

<cite>
**本文引用的文件**
- [src/api/spi/model.mbt](file://src/api/spi/model.mbt)
- [src/api/spi/error.mbt](file://src/api/spi/error.mbt)
- [src/api/spi/fake_model.mbt](file://src/api/spi/fake_model.mbt)
- [src/api/spi/fake_model_test.mbt](file://src/api/spi/fake_model_test.mbt)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与确定性](#性能与确定性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：实现示例与测试要点](#附录实现示例与测试要点)

## 简介
本文件围绕 ModelProvider SPI 接口进行系统化说明，涵盖设计契约、数据模型、消息角色语义、请求指纹与确定性控制、错误处理策略、取消令牌使用方式，以及基于 fake_model 的模拟与测试实践。该 SPI 位于 api:spi@v2 包中，作为平台适配层（platform/**）与上层应用之间的稳定扩展边界，用于统一调用不同大模型提供商的能力。

## 项目结构
ModelProvider SPI 的核心定义集中在 spi 包的 model 与 error 模块，fake_model 提供离线测试替身，fake_model_test 给出黑盒用例。

```mermaid
graph TB
A["api:spi@v2<br/>model.mbt"] --> B["api:spi@v2<br/>error.mbt"]
A --> C["api:spi@v2<br/>fake_model.mbt"]
C --> D["api:spi@v2<br/>fake_model_test.mbt"]
```

图表来源
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/api/spi/fake_model.mbt:1-206](file://src/api/spi/fake_model.mbt#L1-L206)
- [src/api/spi/fake_model_test.mbt:1-78](file://src/api/spi/fake_model_test.mbt#L1-L78)

章节来源
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/api/spi/fake_model.mbt:1-206](file://src/api/spi/fake_model.mbt#L1-L206)
- [src/api/spi/fake_model_test.mbt:1-78](file://src/api/spi/fake_model_test.mbt#L1-L78)

## 核心组件
- MessageRole：消息角色枚举，包含 System、User、Assistant、Tool。
- Message：单条聊天消息，包含 role、content、name；构造时校验 content 非空。
- Usage：token 用量统计，包含 input_tokens、output_tokens、total_tokens；构造时校验非负。
- FinishReason：完成原因枚举，包含 Stop、Length、ContentFilter、ToolCalls、Other。
- ModelCapabilities：模型能力声明，包含 max_input_tokens、max_output_tokens、context_window、supports_tools、supports_structured_output。
- ModelRequest：完整请求对象，包含 request_id、model、revision、schema、language、temperature、max_output_tokens、messages；构造时校验必填字段与取值范围。
- ModelResponse：响应对象，包含 text、finish_reason、usage、usage_estimated；文本可为空但 finish_reason 必须明确。
- ModelProvider trait：扩展边界，暴露 capabilities 与 complete 两个方法；complete 接受 CancellationToken 泛型参数并返回 Result[ModelResponse, SpiError]。

章节来源
- [src/api/spi/model.mbt:10-358](file://src/api/spi/model.mbt#L10-L358)
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 架构总览
ModelProvider 是跨平台的统一抽象，上层通过 ModelRequest 发起请求，Provider 返回 ModelResponse。错误以 SpiError 表达，取消通过 CancellationToken 传递。

```mermaid
classDiagram
class Message {
+role : MessageRole
+content : String
+name : String?
+make(role, content, name) Result[Message, SpiError]
+role() MessageRole
+content() String
+name() String?
}
class MessageRole {
<<enum>>
+System
+User
+Assistant
+Tool
+to_string() String
}
class Usage {
+input_tokens : Int32
+output_tokens : Int32
+total_tokens : Int32
+make(input, output, total) Result[Usage, SpiError]
+input_tokens() Int32
+output_tokens() Int32
+total_tokens() Int32
}
class FinishReason {
<<enum>>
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
+make(...) Result[ModelRequest, SpiError]
+fingerprint() String
+request_id() String
+model() String
+revision() String?
+schema() String?
+language() String?
+temperature() Double?
+max_output_tokens() Int32?
+messages() ArrayView[Message]
}
class ModelResponse {
+text : String
+finish_reason : FinishReason
+usage : Usage
+usage_estimated : Bool
+make(text, reason, usage, estimated) ModelResponse
+text() String
+finish_reason() FinishReason
+usage() Usage
+usage_estimated() Bool
}
class ModelProvider {
<<trait>>
+capabilities() ModelCapabilities
+complete(request, cancel) Result[ModelResponse, SpiError]
}
Message --> MessageRole : "使用"
ModelRequest --> Message : "包含"
ModelResponse --> FinishReason : "包含"
ModelResponse --> Usage : "包含"
ModelProvider --> ModelCapabilities : "声明"
ModelProvider --> ModelRequest : "消费"
ModelProvider --> ModelResponse : "产出"
```

图表来源
- [src/api/spi/model.mbt:10-358](file://src/api/spi/model.mbt#L10-L358)

## 详细组件分析

### 消息角色系统（System、User、Assistant、Tool）
- System：系统级提示或指令，通常用于设定行为、约束或上下文。
- User：用户输入，代表人类侧的对话轮次。
- Assistant：助手回复，模型生成的内容。
- Tool：工具调用结果或工具元信息，用于多轮工具交互场景。

语义要点
- 每条 Message 的 content 必须非空，否则构造失败。
- name 为可选字段，常用于标识工具名称或分组。
- 角色到字符串的转换由 to_string 提供，便于序列化与调试。

章节来源
- [src/api/spi/model.mbt:10-64](file://src/api/spi/model.mbt#L10-L64)

### 用量与完成原因（Usage、FinishReason）
- Usage：记录 input/output/total token 数，所有计数非负，构造时校验。
- FinishReason：描述完成原因，包括正常停止、长度限制、内容过滤、工具调用触发等；Other 支持扩展。

章节来源
- [src/api/spi/model.mbt:70-132](file://src/api/spi/model.mbt#L70-L132)

### 模型能力（ModelCapabilities）
- 声明 provider 的最大输入/输出 token、上下文窗口大小，以及是否支持工具与结构化输出。
- 纯数据结构，无不变量校验，供上层做能力探测与路由决策。

章节来源
- [src/api/spi/model.mbt:134-143](file://src/api/spi/model.mbt#L134-L143)

### 请求与响应（ModelRequest、ModelResponse）
- ModelRequest
  - 关键字段：request_id、model、revision、schema、language、temperature、max_output_tokens、messages。
  - 构造校验：request_id、model、messages 非空；temperature ∈ [0.0, 2.0]；max_output_tokens ≥ 0。
  - fingerprint：生成确定性、规范化指纹，不含时钟与随机性，用于离线回放匹配。
- ModelResponse
  - 关键字段：text、finish_reason、usage、usage_estimated。
  - 语义：即使文本为空且 finish_reason 为 Length，也视为有效成功响应；绝不伪造空成功来掩盖错误。

章节来源
- [src/api/spi/model.mbt:149-325](file://src/api/spi/model.mbt#L149-L325)

### 请求指纹与确定性控制
- 指纹组成：model、revision、schema、language、temperature、max_output_tokens、按序的消息（role、content、name）。
- 用途：在 request_id 不匹配时，仍可通过规范化指纹进行回放匹配，保证可重现性与幂等性。
- 重要性：避免时间戳、随机数等不稳定因素，确保相同逻辑请求产生相同指纹，利于录制/回放与回归测试。

章节来源
- [src/api/spi/model.mbt:251-283](file://src/api/spi/model.mbt#L251-L283)

### ModelProvider 契约与取消令牌
- capabilities：返回当前 provider 的声明能力。
- complete：执行一次补全；期望失败（取消、provider 错误等）以 Err 返回，绝不用空响应伪装成功；接收 CancellationToken 泛型参数，并在内部检查取消状态。
- 取消语义：若已取消，直接返回 Err(Cancelled)，不做任何副作用（如不记录请求）。

章节来源
- [src/api/spi/model.mbt:339-358](file://src/api/spi/model.mbt#L339-L358)

### 错误处理策略（SpiError）
- 统一错误类型，覆盖取消、无效参数、路径/快照未找到、provider 错误、回放命中/重复消费、脚本耗尽、维度不一致、空批次、进度写入失败等。
- message：提供稳定、可读的诊断信息，不包含敏感数据。

章节来源
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

## 依赖关系分析
- model.mbt 定义全部 DTO 与 trait，error.mbt 提供统一错误类型。
- fake_model.mbt 实现 RecordingModelProvider 与 ReplayModelProvider，二者均实现 ModelProvider。
- fake_model_test.mbt 对两个 Provider 进行黑盒测试，覆盖能力声明、脚本耗尽、取消短路、回放命中与指纹回退等场景。

```mermaid
graph LR
M["model.mbt<br/>DTOs + ModelProvider"] --> E["error.mbt<br/>SpiError"]
F["fake_model.mbt<br/>Recording/Replay"] --> M
T["fake_model_test.mbt<br/>测试用例"] --> F
```

图表来源
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/api/spi/fake_model.mbt:1-206](file://src/api/spi/fake_model.mbt#L1-L206)
- [src/api/spi/fake_model_test.mbt:1-78](file://src/api/spi/fake_model_test.mbt#L1-L78)

章节来源
- [src/api/spi/model.mbt:1-358](file://src/api/spi/model.mbt#L1-L358)
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/api/spi/fake_model.mbt:1-206](file://src/api/spi/fake_model.mbt#L1-L206)
- [src/api/spi/fake_model_test.mbt:1-78](file://src/api/spi/fake_model_test.mbt#L1-L78)

## 性能与确定性
- 指纹计算仅涉及字符串拼接与顺序遍历，复杂度与请求长度线性相关；适合在录制/回放阶段快速比对。
- 取消检查在 complete 入口尽早返回，避免不必要的 I/O 或计算开销。
- 响应中的 usage_estimated 标记用量是否为估算值，便于上层区分精确与近似统计。

章节来源
- [src/api/spi/model.mbt:251-283](file://src/api/spi/model.mbt#L251-L283)
- [src/api/spi/fake_model.mbt:82-106](file://src/api/spi/fake_model.mbt#L82-L106)
- [src/api/spi/fake_model.mbt:164-193](file://src/api/spi/fake_model.mbt#L164-L193)

## 故障排查指南
- ScriptExhausted：录制脚本耗尽，应检查脚本数量与调用次数是否一致。
- Cancelled：取消令牌已置位，complete 立即返回错误且不记录请求；确认取消时机与上游取消传播。
- ReplayMiss：回放未命中，优先检查 request_id 是否正确；若不匹配则回退到 normalized fingerprint。
- ReplayConsumed：同一回放条目被重复播放，需确保每个 key 只消费一次。
- InvalidArgument：常见于 temperature 越界、max_output_tokens 为负、request_id/model/messages 为空等；核对构造参数。
- Provider：下游 provider 的错误信息，结合日志定位具体网络或鉴权问题。

章节来源
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)
- [src/api/spi/fake_model.mbt:82-106](file://src/api/spi/fake_model.mbt#L82-L106)
- [src/api/spi/fake_model.mbt:164-193](file://src/api/spi/fake_model.mbt#L164-L193)
- [src/api/spi/fake_model_test.mbt:1-78](file://src/api/spi/fake_model_test.mbt#L1-L78)

## 结论
ModelProvider SPI 以最小而稳定的契约统一了不同模型提供商的调用方式：通过 ModelRequest 携带完整上下文，通过 ModelResponse 返回确定性的结果与用量，通过 SpiError 与 CancellationToken 表达错误与取消。fingerprint 机制为离线录制/回放提供了可靠的匹配键，配合 Recording/Replay 测试替身，使端到端测试具备高可重现性与稳定性。

## 附录：实现示例与测试要点

### 自定义 ModelProvider 实现要点
- 实现 capabilities：返回真实模型的声明能力，包括上下文窗口、工具与结构化输出支持等。
- 实现 complete：
  - 首先检查 CancellationToken.is_cancelled()，若已取消直接返回 Err(Cancelled)。
  - 将业务错误包装为 SpiError.Provider(...)，不要返回空响应伪装成功。
  - 返回 ModelResponse，确保 usage 非负、finish_reason 明确、usage_estimated 正确标注。
- 遵循不可变与校验原则：对外暴露的 DTO 尽量通过 make 构造器进行参数校验。

章节来源
- [src/api/spi/model.mbt:339-358](file://src/api/spi/model.mbt#L339-L358)
- [src/api/spi/error.mbt:1-58](file://src/api/spi/error.mbt#L1-L58)

### 使用 fake_model 进行测试
- RecordingModelProvider
  - 用 make 传入 ModelCapabilities 与一组 ModelResponse 脚本。
  - 每次 complete 会记录请求并按顺序返回脚本；脚本耗尽返回 ScriptExhausted。
  - 取消令牌置位后，complete 短路返回 Cancelled 且不记录请求。
- ReplayModelProvider
  - 用 add 注册 key（通常为 request_id 或 fingerprint）与响应。
  - complete 先按 request_id 匹配，再回退到 normalized fingerprint；首次命中返回响应，再次命中返回 ReplayConsumed；未命中返回 ReplayMiss。

```mermaid
sequenceDiagram
participant Test as "测试用例"
participant Rec as "RecordingModelProvider"
participant Rep as "ReplayModelProvider"
participant Token as "CancellationToken"
Test->>Rec : make(caps, script)
Test->>Token : create()
Test->>Rec : complete(request, token)
alt 已取消
Rec-->>Test : Err(Cancelled)
else 有脚本
Rec-->>Test : Ok(response)
Note over Rec : 记录本次请求
end
Test->>Rep : make(caps)
Test->>Rep : add(key, response)
Test->>Rep : complete(request, token)
alt 命中 request_id
Rep-->>Test : Ok(response)
else 回退到 fingerprint
Rep-->>Test : Ok(response)
else 未命中
Rep-->>Test : Err(ReplayMiss)
end
Test->>Rep : complete(request, token)
Rep-->>Test : Err(ReplayConsumed)
```

图表来源
- [src/api/spi/fake_model.mbt:20-106](file://src/api/spi/fake_model.mbt#L20-L106)
- [src/api/spi/fake_model.mbt:108-206](file://src/api/spi/fake_model.mbt#L108-L206)
- [src/api/spi/fake_model_test.mbt:1-78](file://src/api/spi/fake_model_test.mbt#L1-L78)

章节来源
- [src/api/spi/fake_model.mbt:1-206](file://src/api/spi/fake_model.mbt#L1-L206)
- [src/api/spi/fake_model_test.mbt:1-78](file://src/api/spi/fake_model_test.mbt#L1-L78)