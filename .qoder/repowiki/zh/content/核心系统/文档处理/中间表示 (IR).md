# 中间表示 (IR)

<cite>
**本文引用的文件**
- [ir.mbt](file://src/core/document/ir.mbt)
- [json.mbt](file://src/core/document/json.mbt)
- [validation.mbt](file://src/core/document/validation.mbt)
- [enums.mbt](file://src/core/model/enums.mbt)
- [ir_test.mbt](file://src/core/document/ir_test.mbt)
- [generate.mbt](file://src/app/usecases/generate.mbt)
- [commands.mbt](file://src/cli/commands.mbt)
- [README.md](file://README.md)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心数据结构](#核心数据结构)
4. [架构总览](#架构总览)
5. [关键组件详解](#关键组件详解)
6. [依赖关系分析](#依赖关系分析)
7. [性能与安全特性](#性能与安全特性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：使用模式与示例路径](#附录使用模式与示例路径)

## 简介

MoonWiki 的页面中间表示，即 PageIr，是模型生成内容进入 Wiki 页面的唯一受控通道。它把“页面元数据、置信度、标题、事实声明、推理声明和段落”统一为不可变的值类型，并通过严格 JSON 解析、结构化验证和渲染上下文注入，防止可执行代码、供应商特定字段或伪造引用进入最终 Markdown。

PageIr 的设计目标包括：

- 只允许产品规格允许的三种块类型：标题、声明、段落。
- 用枚举表达置信度和声明类型，避免自由字符串污染。
- 通过专用 JSON 解析器拒绝重复键、未知字段、非法数值和嵌套过深输入。
- 将系统元数据与模型输出分离，确保 frontmatter 由可信上下文构造。
- 提供确定性验证报告，使错误与警告可比较、可审计。

**章节来源**
- [README.md:1-21](file://README.md#L1-L21)
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)

## 项目结构

PageIr 相关实现集中在 `core/document` 包中，并与 `core/model` 中的通用枚举配合。整体职责划分如下：

| 模块 | 职责 |
|---|---|
| `document/ir.mbt` | 定义 PageIr、Block、HeadingBlock、ClaimBlock、ParagraphBlock、Confidence、ClaimKind |
| `document/json.mbt` | 手写严格 JSON 解析器，负责语法、嵌套深度、重复键和尾随字符检查 |
| `document/validation.mbt` | 定义验证严重级别、错误码、问题项、豁免记录和报告合并 |
| `model/enums.mbt` | 定义快照来源、文件类别、敏感级别等通用枚举 |
| `app/usecases/generate.mbt` | 调用 PageIr 解析、引用校验并渲染 Markdown |
| `cli/commands.mbt` | 查找与 PageIr 关联的 JSON sidecar，供校验流程使用 |

```mermaid
graph TB
IR["文档中间表示<br/>ir.mbt"]
JSON["严格 JSON 解析器<br/>json.mbt"]
VALID["验证报告与错误码<br/>validation.mbt"]
ENUMS["通用领域枚举<br/>enums.mbt"]
GENERATE["生成用例<br/>generate.mbt"]
CLI["命令行入口<br/>commands.mbt"]
JSON --> IR
IR --> VALID
IR --> GENERATE
ENUMS --> VALID
GENERATE --> CLI
```

**图表来源**
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)
- [json.mbt:1-529](file://src/core/document/json.mbt#L1-L529)
- [validation.mbt:1-314](file://src/core/document/validation.mbt#L1-L314)
- [enums.mbt:1-50](file://src/core/model/enums.mbt#L1-L50)
- [generate.mbt:799-993](file://src/app/usecases/generate.mbt#L799-L993)
- [commands.mbt:1412-1421](file://src/cli/commands.mbt#L1412-L1421)

**章节来源**
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)
- [json.mbt:1-529](file://src/core/document/json.mbt#L1-L529)
- [validation.mbt:1-314](file://src/core/document/validation.mbt#L1-L314)
- [enums.mbt:1-50](file://src/core/model/enums.mbt#L1-L50)
- [generate.mbt:799-993](file://src/app/usecases/generate.mbt#L799-L993)
- [commands.mbt:1412-1421](file://src/cli/commands.mbt#L1412-L1421)

## 核心数据结构

PageIr 是一个轻量级、不可变、仅包含白名单字段的页面描述对象。它不携带任何系统注入的 frontmatter 元数据；frontmatter 在渲染阶段由 `RenderContext` 从可信输入构造。

### PageIr

PageIr 包含四个字段：

| 字段 | 含义 | 安全意义 |
|---|---|---|
| `schema_version` | 当前包解析的 schema 版本，固定为 `1` | 用于未来版本演进时的兼容性判断 |
| `page_id` | 由规划阶段提供的页面标识，例如 `modules/auth` | 作为页面稳定标识，不参与内容信任判定 |
| `confidence` | 模型报告的页面置信度 | 属于模型输出，但不会覆盖系统 frontmatter |
| `blocks` | 按模型顺序排列的块数组 | 只允许标题、声明、段落三种块 |

PageIr 实例只能由 `PageIr::parse_json` 产生。该入口会拒绝未知字段、重复对象键和越界值，因此类型本身已经代表一份经过严格约束的数据。

### Block

`Block` 是一个封闭枚举，只允许以下三种变体：

| 变体 | 承载结构 | 用途 |
|---|---|---|
| `Heading` | `HeadingBlock` | 表示 Markdown 标题层级和纯文本标题 |
| `Claim` | `ClaimBlock` | 表示事实或推理声明及其证据 id |
| `Paragraph` | `ParagraphBlock` | 表示普通段落文本 |

由于枚举是封闭的，任何试图插入脚本、HTML、图片语法或供应商扩展块的尝试都会在类型层面被阻止。

### HeadingBlock

`HeadingBlock` 只有两个字段：

| 字段 | 类型 | 说明 |
|---|---|---|
| `level` | `Int32` | 已验证的标题层级，取值范围 `1..=6` |
| `text` | `String` | 原始标题文本，转义发生在渲染阶段 |

### ClaimBlock

`ClaimBlock` 表示一条带类型的断言：

| 字段 | 类型 | 说明 |
|---|---|---|
| `kind` | `ClaimKind` | 区分事实与推理 |
| `text` | `String` | 原始声明文本 |
| `evidence_ids` | `Array[String]` | 按模型顺序排列的证据 id |

`fact` 是否真的携带证据，不在解析阶段强制，而是在文档验证阶段检查。解析器只保留结构，包括空证据数组。

### ParagraphBlock

`ParagraphBlock` 是最简单的块，只保存一段原始文本。

```mermaid
classDiagram
class PageIr {
+Int32 schema_version
+String page_id
+Confidence confidence
+Block[] blocks
+schema_version() Int32
+page_id() String
+confidence() Confidence
+blocks() ArrayView~Block~
}
class Block {
<<enumeration>>
Heading
Claim
Paragraph
}
class HeadingBlock {
+Int32 level
+String text
+level() Int32
+text() String
}
class ClaimBlock {
+ClaimKind kind
+String text
+String[] evidence_ids
+kind() ClaimKind
+text() String
+evidence_ids() ArrayView~String~
}
class ParagraphBlock {
+String text
+text() String
}
class Confidence {
<<enumeration>>
High
Medium
Low
+to_string() String
+parse(input) Result
}
class ClaimKind {
<<enumeration>>
Fact
Inference
+to_string() String
}
PageIr --> Confidence : "使用"
PageIr --> Block : "包含"
Block --> HeadingBlock : "标题"
Block --> ClaimBlock : "声明"
Block --> ParagraphBlock : "段落"
ClaimBlock --> ClaimKind : "分类"
```

**图表来源**
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)

**章节来源**
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)

## 架构总览

PageIr 的生命周期可以概括为：严格 JSON 解析 → 类型化 IR → 引用与证据校验 → 渲染上下文注入 → Markdown 输出。

```mermaid
sequenceDiagram
participant Provider as "模型提供方"
participant Parser as "严格 JSON 解析器"
participant IR as "PageIr"
participant Validator as "引用与证据校验"
participant Renderer as "渲染上下文与渲染器"
participant Output as "Markdown 页面"
Provider-->>Parser : "JSON 形状响应"
Parser->>Parser : "检查嵌套深度"
Parser->>Parser : "检查重复键"
Parser->>Parser : "检查未知字段"
Parser->>Parser : "检查数值范围"
Parser-->>IR : "构造 PageIr"
IR->>Validator : "validate_references"
Validator-->>IR : "ValidationReport"
IR->>Renderer : "构建 RenderContext"
Renderer->>Renderer : "注入 title、slug、order、generated_at、commit、model、language、confidence、sources"
Renderer-->>Output : "Markdown 页面"
```

**图表来源**
- [json.mbt:1-529](file://src/core/document/json.mbt#L1-L529)
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)
- [validation.mbt:1-314](file://src/core/document/validation.mbt#L1-L314)
- [generate.mbt:799-993](file://src/app/usecases/generate.mbt#L799-L993)

**章节来源**
- [json.mbt:1-529](file://src/core/document/json.mbt#L1-L529)
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)
- [validation.mbt:1-314](file://src/core/document/validation.mbt#L1-L314)
- [generate.mbt:799-993](file://src/app/usecases/generate.mbt#L799-L993)

## 关键组件详解

### 置信度 Confidence

`Confidence` 表示模型对整页内容的信心等级，取值为 `High`、`Medium`、`Low`。

它的语义不是“正确性保证”，而是模型自我评估的可信程度。更重要的是，注释明确指出：写入页面 frontmatter 的是系统注入的 `RenderContext` 字段，而不是模型 IR 直接覆盖。这样即使模型返回任意置信度，也不会篡改系统元数据。

| 值 | JSON 形式 | 行为 |
|---|---|---|
| `High` | `high` | 模型认为页面内容可信度高 |
| `Medium` | `medium` | 中等可信度 |
| `Low` | `low` | 低可信度 |

解析函数只接受小写规范形式。大小写不一致或未知值都会返回 `InvalidConfidence`。测试覆盖了 `high`、`medium`、`low` 的往返，以及 `High` 和未知值的拒绝路径。

**章节来源**
- [ir.mbt:1-40](file://src/core/document/ir.mbt#L1-L40)
- [ir_test.mbt:1-42](file://src/core/document/ir_test.mbt#L1-L42)

### 声明类型 ClaimKind

`ClaimKind` 区分事实声明与显式标注的推理。

这个区分是结构性的，不会被折叠。解析时保留差异，渲染时会明确标记推理。对于 `Fact`，期望其携带证据 id；但是否真正携带证据由文档验证段负责，而不是由解析器强制。

| 值 | JSON 形式 | 语义 |
|---|---|---|
| `Fact` | `fact` | 事实声明，预期携带证据 id |
| `Inference` | `inference` | 显式推理声明 |

**章节来源**
- [ir.mbt:42-62](file://src/core/document/ir.mbt#L42-L62)

### 块类型设计

三种块类型共同构成页面正文的最小安全集合。

| 块 | 字段 | 安全边界 |
|---|---|---|
| `HeadingBlock` | `level`、`text` | `level` 已由解析器验证为 `1..=6`；文本在渲染时转义 |
| `ClaimBlock` | `kind`、`text`、`evidence_ids` | 证据 id 后续由引用校验器核对 |
| `ParagraphBlock` | `text` | 普通段落，无额外结构 |

由于 `Block` 是封闭枚举，无法新增可执行块、HTML 块、脚本块或供应商扩展块。这是防止恶意内容进入页面的第一道类型屏障。

**章节来源**
- [ir.mbt:64-144](file://src/core/document/ir.mbt#L64-L144)

### 严格 JSON 解析器

`json.mbt` 是一个手写的字节级 JSON 解析器，而不是宽松的反序列化库。它的设计目标是满足架构 §5.3 的契约：

- 拒绝重复对象键。
- 拒绝未知字段。
- 拒绝越界值。
- 返回诊断失败，而不是尽力恢复。
- 精确支持 RFC 8259 JSON。
- 保留对象键插入顺序。
- 不使用正则表达式“拯救”畸形内容。

#### 嵌套深度限制

解析器维护一个最大嵌套深度常量，当前为 `64`。这个限制用于防止对抗性输入耗尽进程栈。注释记录了真实发现：未受限递归在调试构建中约 8000 层容器时溢出。64 远大于 PageIr 的实际形状，但足以阻断深层嵌套攻击。

#### 数字处理

数字以原始 token 保存，而不是立即转换为浮点数。这样可以拒绝分数和指数，避免整数字段被静默截断。解析器还检查前导零、小数点后必须有数字、指数部分必须有数字等细节。

#### 字符串处理

字符串解析会解码标准转义序列，包括 Unicode 转义和代理对。控制字符必须转义，否则报错。这有助于防止不可见字符绕过校验。

#### 对象键检查

对象解析过程中，每个新键都会与已有键比较。如果重复，返回 `JsonDuplicateKey`。这保证了 JSON 中的键顺序和数量可以被下游确定性地消费。

```mermaid
flowchart TD
Start["开始解析 JSON"] --> Whitespace["跳过空白"]
Whitespace --> Value{"识别值类型"}
Value --> |对象| Object["解析对象"]
Value --> |数组| Array["解析数组"]
Value --> |字符串| String["解析字符串"]
Value --> |数字| Number["解析数字"]
Value --> |布尔| Bool["解析布尔"]
Value --> |null| Null["解析 null"]
Object --> CheckDepth["检查嵌套深度"]
CheckDepth --> ParseKey["解析键"]
ParseKey --> DuplicateCheck{"键是否重复"}
DuplicateCheck --> |是| Error["返回重复键错误"]
DuplicateCheck --> |否| ParseValue["解析值"]
ParseValue --> MoreKeys{"还有键吗"}
MoreKeys --> |是| ParseKey
MoreKeys --> |否| Done["完成对象"]
Array --> CheckDepth
Array --> ParseItem["解析元素"]
ParseItem --> MoreItems{"还有元素吗"}
MoreItems --> |是| ParseItem
MoreItems --> |否| Done
String --> Escape["解码转义"]
Escape --> ControlCheck{"是否含未转义控制字符"}
ControlCheck --> |是| Error
ControlCheck --> |否| Done
Number --> RangeCheck["检查整数范围与格式"]
RangeCheck --> Done
Done --> Trailing["检查尾随字符"]
Trailing --> |有| Error
Trailing --> |无| End["返回完整 JSON 值"]
```

**图表来源**
- [json.mbt:1-529](file://src/core/document/json.mbt#L1-L529)

**章节来源**
- [json.mbt:1-529](file://src/core/document/json.mbt#L1-L529)

### 版本管理

PageIr 的 schema 版本由 `schema_version` 字段表达，当前包解析的版本固定为 `1`。

这种设计的实际效果是：

- 新版本可以在不破坏旧消费者前提下引入新字段。
- 当前实现要求严格匹配已知字段，因此未知字段会被拒绝。
- 未来升级时，可以通过版本号决定解析策略，而不是猜测字段含义。

需要注意的是，当前实现强调“拒绝未知字段”，所以 schema 演进需要同时更新解析逻辑，而不能只增加字段。

**章节来源**
- [ir.mbt:146-164](file://src/core/document/ir.mbt#L146-L164)

### 内容安全性机制

PageIr 的安全性来自多个层次：

| 层次 | 机制 | 防护目标 |
|---|---|---|
| 类型层 | `Block` 只允许三种块 | 阻止脚本、HTML、供应商扩展 |
| 解析层 | 严格 JSON 解析器 | 阻止畸形输入、重复键、未知字段、深层嵌套 |
| 字段层 | `Confidence`、`ClaimKind` 使用枚举 | 阻止自由字符串污染 |
| 验证层 | 引用与证据校验 | 阻止伪造或缺失证据 |
| 渲染层 | `RenderContext` 注入 frontmatter | 阻止模型覆盖系统元数据 |
| 输出层 | 渲染器转义文本 | 防止原始 JSON 或危险标记进入 Markdown |

生成用例中的注释进一步说明：非可解析 IR 的 body 永远不会到达渲染函数，因此原始 provider JSON 不会被发布。若 body 形似 JSON，则必须成功解析为严格 PageIr，否则视为 `malformed-json`。

**章节来源**
- [ir.mbt:131-151](file://src/core/document/ir.mbt#L131-L151)
- [generate.mbt:799-993](file://src/app/usecases/generate.mbt#L799-L993)

### 验证与错误处理

验证模块定义了统一的分级报告模型。

#### 严重级别

| 级别 | 含义 |
|---|---|
| `Blocking` | 页面不得发布，直到问题解决或修复 |
| `Warning` | 可降级、修复一次，或记录为豁免 |

#### 验证错误码

| 错误码 | 含义 |
|---|---|
| `FactWithoutEvidence` | 事实声明没有证据 id |
| `UnknownEvidenceId` | 引用了证据池中没有的证据 id |
| `EvidenceRejected` | 引用证据未通过快照检查 |
| `InsufficientSources` | 引用源文件不足 |
| `SourcesWaived` | 因可用源不足而显式豁免 |
| `FrontmatterMissingField` | 缺少必需 frontmatter 字段 |
| `FrontmatterTypeMismatch` | frontmatter 字段类型错误 |
| `FrontmatterInvalidValue` | frontmatter 字段值非法 |
| `FrontmatterSourcesNotCanonical` | sources 列表未按规范排序 |
| `FrontmatterSystemOverride` | 模型字段与系统注入值冲突 |
| `FrontmatterUnknownField` | frontmatter 存在未知字段 |
| `UnsafeLink` | 渲染片段包含不安全或非白名单链接 |

#### 报告结构

`ValidationReport` 包含：

- `errors`：阻塞发布的错误列表。
- `warnings`：建议性警告列表。
- `source_exemption`：可选的独立源豁免记录。

报告是确定性的：验证器按固定遍历顺序追加问题，相同输入会产生相等报告。报告支持合并、渲染和空报告构造。

**章节来源**
- [validation.mbt:1-314](file://src/core/document/validation.mbt#L1-L314)

## 依赖关系分析

PageIr 的依赖方向清晰且单向：

```mermaid
graph LR
JSON["json.mbt"] --> IR["ir.mbt"]
IR --> VALID["validation.mbt"]
ENUMS["enums.mbt"] --> VALID
IR --> GEN["generate.mbt"]
GEN --> CLI["commands.mbt"]
```

**图表来源**
- [json.mbt:1-529](file://src/core/document/json.mbt#L1-L529)
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)
- [validation.mbt:1-314](file://src/core/document/validation.mbt#L1-L314)
- [enums.mbt:1-50](file://src/core/model/enums.mbt#L1-L50)
- [generate.mbt:799-993](file://src/app/usecases/generate.mbt#L799-L993)
- [commands.mbt:1412-1421](file://src/cli/commands.mbt#L1412-L1421)

主要依赖特征：

- `ir.mbt` 不依赖文件系统、网络或时钟，符合 core 层的隔离原则。
- `json.mbt` 是内部实现，对外暴露严格解析能力。
- `validation.mbt` 提供跨验证器的共享报告模型。
- `generate.mbt` 是 PageIr 的主要消费者，负责解析、校验和渲染。
- `commands.mbt` 负责在 CLI 层查找与页面关联的 PageIr JSON sidecar。

**章节来源**
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)
- [json.mbt:1-529](file://src/core/document/json.mbt#L1-L529)
- [validation.mbt:1-314](file://src/core/document/validation.mbt#L1-L314)
- [generate.mbt:799-993](file://src/app/usecases/generate.mbt#L799-L993)
- [commands.mbt:1412-1421](file://src/cli/commands.mbt#L1412-L1421)

## 性能与安全特性

### 性能特性

- 嵌套深度上限为 `64`，可防止递归爆炸。
- JSON 解析器使用字节游标，避免不必要的字符串复制。
- `PageIr::blocks` 和 `ClaimBlock::evidence_ids` 返回视图而非副本，减少内存拷贝。
- 验证报告按固定顺序追加，便于确定性比较和增量合并。

### 安全特性

- 类型层禁止非白名单块。
- 解析层拒绝重复键、未知字段、非法数字、未转义控制字符和深层嵌套。
- 枚举层限制置信度和声明类型。
- 验证层检查证据 id 是否存在、是否被快照拒绝、是否引用足够源文件。
- 渲染层由可信上下文注入 frontmatter，模型不能覆盖系统字段。
- 生成层对疑似 JSON 的 body 做严格解析，失败时返回 `malformed-json`。

**章节来源**
- [json.mbt:100-108](file://src/core/document/json.mbt#L100-L108)
- [ir.mbt:112-116](file://src/core/document/ir.mbt#L112-L116)
- [ir.mbt:131-151](file://src/core/document/ir.mbt#L131-L151)
- [validation.mbt:9-17](file://src/core/document/validation.mbt#L9-L17)
- [generate.mbt:958-975](file://src/app/usecases/generate.mbt#L958-L975)

## 故障排查指南

### 常见解析错误

| 现象 | 可能原因 | 处理方式 |
|---|---|---|
| 解析失败并提示嵌套深度超限 | JSON 容器嵌套超过 `64` 层 | 简化响应结构，避免深层数组或对象 |
| 提示重复键 | JSON 中存在同名对象键 | 修正上游 JSON 生成逻辑 |
| 提示尾随字符 | JSON 值后仍有非空白内容 | 清理响应尾部 |
| 数字解析失败 | 出现前导零、小数点后无数字或指数格式错误 | 使用合法整数或规范数字格式 |
| 字符串解析失败 | 包含未转义控制字符或非法转义 | 转义控制字符，修正 `\uXXXX` 代理对 |

### 常见验证错误

| 现象 | 可能原因 | 处理方式 |
|---|---|---|
| `fact_without_evidence` | 事实声明没有证据 id | 补充证据 id 或将声明改为推理 |
| `unknown_evidence_id` | 引用了不存在或未被接受的证据 | 检查证据池和快照 |
| `evidence_rejected` | 证据路径、文件或哈希不匹配 | 检查源码快照和内容指纹 |
| `insufficient_sources` | 引用源文件太少 | 调整页面范围或补充引用 |
| `frontmatter_system_override` | 模型试图覆盖系统字段 | 移除模型字段，由系统注入 |
| `unsafe_link` | 渲染片段包含非白名单链接 | 改用证据 id 白名单链接 |

### 生成阶段的典型失败

当 body 形似 JSON 但无法解析为 PageIr 时，生成流程会返回 `malformed-json`。当引用校验失败时，会返回 `invalid-references`。这两种情况都不会发布原始 provider JSON。

**章节来源**
- [json.mbt:100-108](file://src/core/document/json.mbt#L100-L108)
- [json.mbt:436-529](file://src/core/document/json.mbt#L436-L529)
- [validation.mbt:29-85](file://src/core/document/validation.mbt#L29-L85)
- [generate.mbt:958-975](file://src/app/usecases/generate.mbt#L958-L975)

## 结论

PageIr 是 MoonWiki 页面内容的安全中间表示。它通过封闭块类型、严格 JSON 解析、枚举化元数据、引用验证和系统注入的渲染上下文，形成多层防护。置信度与声明类型保持语义清晰，schema 版本为未来演进预留空间，验证报告提供确定性错误诊断。

对于使用者而言，PageIr 的价值在于：

- 模型输出被限制为标题、事实和推理、段落三类内容。
- 所有 JSON 输入都经过严格校验，不会静默降级。
- 证据引用必须通过验证，才能进入最终页面。
- 最终 Markdown 由可信上下文渲染，模型无法覆盖系统元数据。

对于维护者而言，扩展 PageIr 时应优先考虑类型安全、解析严格性和验证可观测性，而不是放宽输入约束。

[本节不直接分析具体文件，因此不列出章节来源]

## 附录：使用模式与示例路径

### 典型数据流

1. 模型返回 JSON 形状响应。
2. 严格 JSON 解析器构造 `JsonValue`。
3. 解析结果映射为 `PageIr`。
4. 引用校验器检查 `evidence_ids`。
5. 渲染上下文注入 frontmatter。
6. 渲染器输出 Markdown。

### 数据结构示例路径

由于本文不直接粘贴代码，以下给出可直接查看的实现路径：

| 示例 | 文件路径 |
|---|---|
| 置信度解析与往返测试 | [ir_test.mbt:4-29](file://src/core/document/ir_test.mbt#L4-L29) |
| 声明类型拼写测试 | [ir_test.mbt:31-41](file://src/core/document/ir_test.mbt#L31-L41) |
| PageIr 字段访问器 | [ir.mbt:160-182](file://src/core/document/ir.mbt#L160-L182) |
| 严格 JSON 对象解析 | [json.mbt:436-512](file://src/core/document/json.mbt#L436-L512) |
| 嵌套深度限制 | [json.mbt:100-108](file://src/core/document/json.mbt#L100-L108) |
| 生成用例中的 PageIr 渲染 | [generate.mbt:799-841](file://src/app/usecases/generate.mbt#L799-L841) |
| 生成用例中的 JSON 检测与校验 | [generate.mbt:958-975](file://src/app/usecases/generate.mbt#L958-L975) |
| CLI 查找 PageIr JSON sidecar | [commands.mbt:1412-1421](file://src/cli/commands.mbt#L1412-L1421) |

### 推荐实践

- 始终通过 `PageIr::parse_json` 进入 IR，不要自行构造不可信对象。
- 使用 `Confidence` 和 `ClaimKind` 枚举，不要使用自由字符串。
- 对 `fact` 声明补充证据 id，并在验证阶段确认有效性。
- 关注 `ValidationReport.errors`，阻塞错误必须解决后才能发布。
- 不要把原始 provider JSON 当作页面内容发布。
- 修改 schema 时同步更新解析器和验证器，保持向后兼容。

**章节来源**
- [ir_test.mbt:1-42](file://src/core/document/ir_test.mbt#L1-L42)
- [ir.mbt:160-182](file://src/core/document/ir.mbt#L160-L182)
- [json.mbt:100-108](file://src/core/document/json.mbt#L100-L108)
- [json.mbt:436-512](file://src/core/document/json.mbt#L436-L512)
- [generate.mbt:799-841](file://src/app/usecases/generate.mbt#L799-L841)
- [generate.mbt:958-975](file://src/app/usecases/generate.mbt#L958-L975)
- [commands.mbt:1412-1421](file://src/cli/commands.mbt#L1412-L1421)