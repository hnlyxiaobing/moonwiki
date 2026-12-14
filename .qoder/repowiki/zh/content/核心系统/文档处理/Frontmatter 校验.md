# Frontmatter 校验

<cite>
**本文引用的文件**   
- [frontmatter_validation.mbt](file://src/core/document/frontmatter_validation.mbt)
- [frontmatter_test.mbt](file://src/core/document/frontmatter_test.mbt)
- [frontmatter_validation_test.mbt](file://src/core/document/frontmatter_validation_test.mbt)
- [error.mbt](file://src/core/document/error.mbt)
- [ir.mbt](file://src/core/document/ir.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构定位](#项目结构定位)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与批量处理](#性能与批量处理)
8. [故障诊断与修复](#故障诊断与修复)
9. [结论](#结论)

## 简介

Frontmatter 校验是 MoonWiki 文档管线中的安全边界。它把模型或外部输入产生的 YAML frontmatter 草稿，与系统注入的 `RenderContext` 进行严格比对，确保标题、路径、排序、时间戳、提交标识、模型名称、语言、置信度和来源列表完全由系统控制。任何字段缺失、类型错误、值域非法、顺序不规范、未知字段或系统字段被覆盖，都会生成确定性错误报告，阻止不可信页面发布。

该机制的核心目标包括：

- 解析未经验证的 frontmatter 草稿。
- 检查必填字段是否存在。
- 校验字段类型、格式和取值范围。
- 强制 sources 的字典序与去重。
- 拒绝 schema 之外的额外字段。
- 将草稿字段与系统上下文逐项比较，防止模型覆盖系统字段。
- 输出可比较、可渲染、可测试的错误报告。

## 项目结构定位

Frontmatter 校验位于 `core/document` 包中，属于纯领域逻辑层。它不访问文件系统、网络、时钟或随机源，只依赖文档 IR、错误类型和仓库路径等契约类型。

```mermaid
graph TB
A["调用方<br/>页面组装与发布流程"] --> B["frontmatter_validation.mbt<br/>校验入口"]
B --> C["FrontmatterDraft<br/>原始草稿"]
B --> D["RenderContext<br/>系统上下文"]
B --> E["ValidationReport<br/>校验报告"]
B --> F["DocumentError<br/>错误消息"]
B --> G["Confidence<br/>置信度枚举"]
B --> H["RepoPath<br/>仓库相对路径"]
G --> F
```

**图表来源**
- [frontmatter_validation.mbt:1-548](file://src/core/document/frontmatter_validation.mbt#L1-L548)
- [error.mbt:1-119](file://src/core/document/error.mbt#L1-L119)
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)

**章节来源**
- [frontmatter_validation.mbt:1-20](file://src/core/document/frontmatter_validation.mbt#L1-L20)
- [error.mbt:1-10](file://src/core/document/error.mbt#L1-L10)

## 核心组件

### 原始草稿结构

`FrontmatterDraft` 表示一份未验证的 frontmatter 草稿。每个字段都是可选字符串或字符串数组，用于保留“模型是否提供了该键”的信息。`extra_fields` 记录 schema 之外的未知键，按出现顺序保存，便于后续报错。

| 字段 | 类型 | 含义 |
|---|---|---|
| `title` | `String?` | 模型提供的标题 |
| `slug` | `String?` | 模型提供的 slug |
| `order` | `String?` | 模型提供的排序值，保留为文本以便暴露类型错误 |
| `generated_at` | `String?` | 模型提供的时间戳 |
| `commit` | `String?` | 模型提供的提交标识 |
| `model` | `String?` | 模型提供的模型名称 |
| `language` | `String?` | 模型提供的语言代码 |
| `confidence` | `String?` | 模型提供的置信度 |
| `sources` | `Array[String]?` | 模型提供的来源路径列表 |
| `extra_fields` | `Array[String]` | 不在固定 schema 中的键 |

**章节来源**
- [frontmatter_validation.mbt:9-38](file://src/core/document/frontmatter_validation.mbt#L9-L38)

### 校验入口

`validate_frontmatter` 是公开校验入口。它接收 `FrontmatterDraft` 和 `RenderContext`，依次检查每个字段，最后检查未知字段，并返回 `ValidationReport`。

校验规则包括：

- 所有必需字段必须存在。
- `order` 必须是非负整数。
- `generated_at` 必须是 `YYYY-MM-DDTHH:MM:SSZ`。
- `confidence` 必须是 `high`、`medium` 或 `low`。
- `slug` 和每个 source 必须是仓库相对路径。
- 标量字段必须是单行可打印文本。
- `sources` 必须严格升序且去重。
- 所有字段都属于系统，与 `RenderContext` 不一致即视为系统字段覆盖。
- 超出固定 schema 的键会被拒绝。

**章节来源**
- [frontmatter_validation.mbt:179-232](file://src/core/document/frontmatter_validation.mbt#L179-L232)

### 字段校验器

每个字段都有专用校验函数，职责单一、错误位置明确：

| 校验函数 | 主要约束 | 典型错误 |
|---|---|---|
| `validate_text_field` | 必填、非空、单行可打印、与系统值相等 | 缺少字段、值为空、包含控制字符、系统字段被覆盖 |
| `validate_slug_field` | 非空、单行可打印、合法仓库路径、与系统 slug 相等 | 路径非法、包含控制字符、slug 被覆盖 |
| `validate_order_field` | 非负整数、与系统 order 相等 | 类型不匹配、负数、order 被覆盖 |
| `validate_generated_at_field` | RFC 3339 UTC、与系统时间相等 | 时间格式非法、时间被覆盖 |
| `validate_confidence_field` | 合法置信度、与系统置信度相等 | 置信度非法、置信度被覆盖 |
| `validate_sources_field` | 元素合法、严格升序、去重、与系统 sources 相等 | 元素非法、未排序、重复、sources 被覆盖 |

**章节来源**
- [frontmatter_validation.mbt:234-290](file://src/core/document/frontmatter_validation.mbt#L234-L290)
- [frontmatter_validation.mbt:292-343](file://src/core/document/frontmatter_validation.mbt#L292-L343)
- [frontmatter_validation.mbt:345-392](file://src/core/document/frontmatter_validation.mbt#L345-L392)
- [frontmatter_validation.mbt:394-430](file://src/core/document/frontmatter_validation.mbt#L394-L430)
- [frontmatter_validation.mbt:432-472](file://src/core/document/frontmatter_validation.mbt#L432-L472)
- [frontmatter_validation.mbt:474-547](file://src/core/document/frontmatter_validation.mbt#L474-L547)

### 值域与格式工具

校验过程使用若干内部工具函数：

- `parse_int_token`：解析带符号十进制整数，拒绝小数、指数、字母和溢出值。
- `is_digits`：判断字符串是否全部为 ASCII 数字。
- `digits_value`：从子串解析非负整数。
- `is_rfc3339_utc`：严格校验 `YYYY-MM-DDTHH:MM:SSZ`，拒绝偏移、毫秒和日期-only 形式。
- `is_canonical_sources`：要求严格升序，同时实现排序与去重。
- `sources_match_context`：要求 sources 与系统 sources 顺序和值完全一致。

这些函数保证 frontmatter 是字节级规范化的，避免不同等价写法产生不同输出。

**章节来源**
- [frontmatter_validation.mbt:40-76](file://src/core/document/frontmatter_validation.mbt#L40-L76)
- [frontmatter_validation.mbt:78-91](file://src/core/document/frontmatter_validation.mbt#L78-L91)
- [frontmatter_validation.mbt:93-103](file://src/core/document/frontmatter_validation.mbt#L93-L103)
- [frontmatter_validation.mbt:105-143](file://src/core/document/frontmatter_validation.mbt#L105-L143)
- [frontmatter_validation.mbt:145-157](file://src/core/document/frontmatter_validation.mbt#L145-L157)
- [frontmatter_validation.mbt:159-177](file://src/core/document/frontmatter_validation.mbt#L159-L177)

### 错误与报告

校验结果通过 `ValidationReport` 表达，包含错误列表、警告列表和来源豁免信息。当前 frontmatter 校验始终返回空警告和空来源豁免，但接口保留了扩展点。

错误消息来自 `DocumentError.message`，例如：

- JSON 语法错误。
- JSON 重复键。
- JSON 类型不匹配。
- 缺少必填字段。
- 未知字段。
- 不支持的 schema 版本。
- 空的 page_id。
- 非法 page_id。
- 非法 confidence。
- 未知 block 类型。
- heading level 越界。
- claim kind 非法。
- 空文本。
- 文本含控制字符。
- 证据 id 非法。
- 各种 RenderContext 字段为空。
- 链接模式非法。
- 远程链接需要 commit。
- 不安全链接。
- Mermaid 相关错误。

**章节来源**
- [frontmatter_validation.mbt:196-232](file://src/core/document/frontmatter_validation.mbt#L196-L232)
- [error.mbt:1-77](file://src/core/document/error.mbt#L1-L77)
- [error.mbt:79-119](file://src/core/document/error.mbt#L79-L119)

### 置信度与 IR 的关系

`Confidence` 是 IR 层的枚举，允许 `high`、`medium`、`low`。frontmatter 中的 `confidence` 是字符串，由校验器先解析为 `Confidence`，再与 `RenderContext.confidence()` 比较。IR 中的 `PageIr.confidence` 不会进入 frontmatter；frontmatter 的置信度只能来自系统上下文。

**章节来源**
- [ir.mbt:1-40](file://src/core/document/ir.mbt#L1-L40)
- [frontmatter_validation.mbt:432-472](file://src/core/document/frontmatter_validation.mbt#L432-L472)
- [frontmatter_test.mbt:242-268](file://src/core/document/frontmatter_test.mbt#L242-L268)

## 架构总览

Frontmatter 校验处于“模型输入 → 系统上下文 → 发布前校验”的关键位置。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Draft as "FrontmatterDraft"
participant Validator as "validate_frontmatter"
participant Context as "RenderContext"
participant Report as "ValidationReport"
Caller->>Draft : "构造未验证草稿"
Caller->>Validator : "传入草稿与上下文"
Validator->>Context : "读取 title、slug、order、generated_at、commit、model、language、confidence、sources"
Validator->>Validator : "检查必填字段"
Validator->>Validator : "检查类型与值域"
Validator->>Validator : "检查 sources 排序与去重"
Validator->>Validator : "检查未知字段"
Validator->>Context : "逐项比较系统值"
Validator-->>Caller : "返回 ValidationReport"
```

**图表来源**
- [frontmatter_validation.mbt:179-232](file://src/core/document/frontmatter_validation.mbt#L179-L232)
- [frontmatter_validation.mbt:234-547](file://src/core/document/frontmatter_validation.mbt#L234-L547)

## 详细组件分析

### 字段类型检查

字段类型检查分为三类：

1. **标量文本字段**：`title`、`commit`、`model`、`language` 使用通用文本校验器。它们必须存在、不能为空、不能包含控制字符，并且必须等于系统值。
2. **结构化值字段**：`order` 必须能解析为非负整数；`generated_at` 必须满足严格的 RFC 3339 UTC 格式；`confidence` 必须能解析为 `high`、`medium` 或 `low`。
3. **列表字段**：`sources` 必须存在，每项必须是单行可打印文本和合法仓库路径，整体必须严格升序且去重，最终必须与系统 sources 完全一致。

这种分层设计让类型错误、值域错误和系统覆盖错误可以被区分到不同错误码和位置。

**章节来源**
- [frontmatter_validation.mbt:234-290](file://src/core/document/frontmatter_validation.mbt#L234-L290)
- [frontmatter_validation.mbt:345-392](file://src/core/document/frontmatter_validation.mbt#L345-L392)
- [frontmatter_validation.mbt:394-430](file://src/core/document/frontmatter_validation.mbt#L394-L430)
- [frontmatter_validation.mbt:432-472](file://src/core/document/frontmatter_validation.mbt#L432-L472)
- [frontmatter_validation.mbt:474-547](file://src/core/document/frontmatter_validation.mbt#L474-L547)

### 必填字段验证

所有九个 frontmatter 字段都被视为必填。如果草稿中某个字段为 `None`，校验器会立即追加一个“缺少必填字段”的错误，并继续检查其他字段。测试断言了九个字段全部缺失时会产生九个错误，且错误位置按固定顺序排列。

**章节来源**
- [frontmatter_validation.mbt:196-232](file://src/core/document/frontmatter_validation.mbt#L196-L232)
- [frontmatter_validation_test.mbt:65-94](file://src/core/document/frontmatter_validation_test.mbt#L65-L94)

### 值域约束

值域约束集中在以下位置：

- `order` 必须是非负整数。
- `generated_at` 必须是 `YYYY-MM-DDTHH:MM:SSZ`。
- `confidence` 必须是 `high`、`medium` 或 `low`。
- `slug` 必须能通过仓库路径解析。
- `sources` 每项必须能通过仓库路径解析。
- 所有单行字段不得包含控制字符。
- `sources` 必须严格升序且无重复。

测试覆盖了非法时间、非法 slug、非法 confidence、未排序 sources、重复 sources、负数 order 和非整数 order。

**章节来源**
- [frontmatter_validation.mbt:105-143](file://src/core/document/frontmatter_validation.mbt#L105-L143)
- [frontmatter_validation.mbt:145-157](file://src/core/document/frontmatter_validation.mbt#L145-L157)
- [frontmatter_validation.mbt:292-343](file://src/core/document/frontmatter_validation.mbt#L292-L343)
- [frontmatter_validation.mbt:345-392](file://src/core/document/frontmatter_validation.mbt#L345-L392)
- [frontmatter_validation.mbt:394-430](file://src/core/document/frontmatter_validation.mbt#L394-L430)
- [frontmatter_validation.mbt:432-472](file://src/core/document/frontmatter_validation.mbt#L432-L472)
- [frontmatter_validation.mbt:474-547](file://src/core/document/frontmatter_validation.mbt#L474-L547)
- [frontmatter_validation_test.mbt:96-168](file://src/core/document/frontmatter_validation_test.mbt#L96-L168)
- [frontmatter_validation_test.mbt:170-269](file://src/core/document/frontmatter_validation_test.mbt#L170-L269)

### Schema 版本兼容性与迁移支持

当前 frontmatter 校验本身没有独立的 schema 版本字段。它针对固定的九个字段和固定顺序执行校验。IR 层中的 `PageIr` 带有 `schema_version`，其注释说明当前包只解析受支持的版本。

这意味着：

- frontmatter 校验采用固定 schema，新增字段必须先扩展 `FrontmatterDraft` 和校验逻辑。
- 未知字段会被拒绝，因此向后兼容策略偏向“默认拒绝”，而不是静默忽略。
- IR 的 schema 版本与 frontmatter 的字段集合是两个独立契约；frontmatter 目前不读取 `schema_version`。
- 若未来需要 frontmatter 版本兼容，应在 `FrontmatterDraft` 中增加版本字段，并在 `validate_frontmatter` 中根据版本选择校验策略。

**章节来源**
- [frontmatter_validation.mbt:9-38](file://src/core/document/frontmatter_validation.mbt#L9-L38)
- [frontmatter_validation.mbt:179-232](file://src/core/document/frontmatter_validation.mbt#L179-L232)
- [ir.mbt:146-164](file://src/core/document/ir.mbt#L146-L164)

### 自定义校验规则

当前校验规则以函数式拆分方式组织，每个字段对应一个校验函数。若要添加自定义规则，推荐做法是：

1. 在 `FrontmatterDraft` 中增加新字段。
2. 编写新的字段校验函数。
3. 在 `validate_frontmatter` 中按固定顺序调用。
4. 使用 `ValidationIssue::make` 生成带位置的消息。
5. 补充 L0 测试，断言错误码、错误位置和确定性输出。

由于错误按固定字段顺序追加，新增校验函数会影响错误报告的索引顺序，因此测试必须同步更新。

**章节来源**
- [frontmatter_validation.mbt:179-232](file://src/core/document/frontmatter_validation.mbt#L179-L232)
- [frontmatter_validation.mbt:234-547](file://src/core/document/frontmatter_validation.mbt#L234-L547)
- [frontmatter_validation_test.mbt:65-94](file://src/core/document/frontmatter_validation_test.mbt#L65-L94)

### 错误消息本地化

当前错误消息是硬编码英文字符串，通过 `DocumentError.message` 统一渲染。frontmatter 校验直接使用 `ValidationIssue::make` 生成错误，没有走多语言资源表。

如果需要本地化，建议：

- 将错误码与人类可读消息分离。
- 在 `ValidationIssue` 或 `ValidationReport` 中增加语言参数。
- 将 `message` 改为查表函数。
- 保持错误码稳定，只替换显示文本。
- 用测试断言错误码，而不是直接断言完整消息。

**章节来源**
- [error.mbt:79-119](file://src/core/document/error.mbt#L79-L119)
- [frontmatter_validation.mbt:196-232](file://src/core/document/frontmatter_validation.mbt#L196-L232)

### 调试信息

调试信息主要来自三部分：

- 错误位置，例如 `frontmatter.title`、`frontmatter.slug`、`frontmatter.order`、`frontmatter.generated_at`、`frontmatter.commit`、`frontmatter.model`、`frontmatter.language`、`frontmatter.confidence`、`frontmatter.sources` 以及 `frontmatter.sources[i]`。
- 错误码，用于程序化判断失败原因。
- 确定性报告，相同输入一定产生相同错误顺序和渲染结果。

测试还断言了相同输入两次调用会得到相等的报告，这对回归测试和 CI 非常关键。

**章节来源**
- [frontmatter_validation.mbt:196-232](file://src/core/document/frontmatter_validation.mbt#L196-L232)
- [frontmatter_validation.mbt:234-547](file://src/core/document/frontmatter_validation.mbt#L234-L547)
- [frontmatter_validation_test.mbt:332-340](file://src/core/document/frontmatter_validation_test.mbt#L332-L340)

## 依赖关系分析

Frontmatter 校验对外部包的依赖很窄，主要集中在错误类型、IR 枚举和仓库路径解析。

```mermaid
classDiagram
class FrontmatterDraft {
+title
+slug
+order
+generated_at
+commit
+model
+language
+confidence
+sources
+extra_fields
}
class ValidationReport {
+errors
+warnings
+source_exemption
}
class DocumentError {
+message()
}
class Confidence {
+High
+Medium
+Low
+to_string()
+parse()
}
class PageIr {
+schema_version
+page_id
+confidence
+blocks
}
FrontmatterDraft --> ValidationReport : "产出"
ValidationReport --> DocumentError : "包含错误"
Confidence --> DocumentError : "解析失败时返回"
PageIr --> Confidence : "IR 层使用"
```

**图表来源**
- [frontmatter_validation.mbt:9-38](file://src/core/document/frontmatter_validation.mbt#L9-L38)
- [frontmatter_validation.mbt:196-232](file://src/core/document/frontmatter_validation.mbt#L196-L232)
- [error.mbt:1-77](file://src/core/document/error.mbt#L1-L77)
- [ir.mbt:1-40](file://src/core/document/ir.mbt#L1-L40)
- [ir.mbt:146-183](file://src/core/document/ir.mbt#L146-L183)

**章节来源**
- [frontmatter_validation.mbt:1-548](file://src/core/document/frontmatter_validation.mbt#L1-L548)
- [error.mbt:1-119](file://src/core/document/error.mbt#L1-L119)
- [ir.mbt:1-183](file://src/core/document/ir.mbt#L1-L183)

## 性能与批量处理

### 复杂度特征

- 标量字段校验是 O(n)，n 为字符串长度。
- `generated_at` 校验是固定长度检查，接近常数时间。
- `sources` 校验是 O(m)，m 为来源数量。
- `is_canonical_sources` 是 O(m)。
- `sources_match_context` 是 O(m)。
- 整体单次校验是 O(n + m)，空间开销主要是错误数组和临时字符串。

### 批量处理建议

虽然当前模块没有内置批量 API，但调用方可以按以下模式批量处理多个页面的 frontmatter：

1. 预构建 `RenderContext`。
2. 对每个页面构造 `FrontmatterDraft`。
3. 调用 `validate_frontmatter`。
4. 收集 `ValidationReport.errors()`。
5. 按页面分组输出诊断。
6. 对失败页面跳过发布，对成功页面继续渲染。

由于报告是确定性的，批量结果可以在 CI 中缓存或 diff。

### 优化技巧

- 优先检查必填字段，尽早短路。
- 对 `sources` 提前做空值和长度检查。
- 对长字符串先做控制字符扫描，再尝试路径解析。
- 对 `generated_at` 先做长度检查，再逐位校验。
- 对 `order` 先做长度和首字符检查，再逐位解析。
- 对 `sources` 先做元素级校验，再统一做排序与去重检查。
- 避免在循环中重复拼接错误位置字符串；可在外层复用位置前缀。

[本节为通用性能指导，不直接分析具体实现细节]

## 故障诊断与修复

### 常见错误与修复方法

| 错误现象 | 可能原因 | 修复方法 |
|---|---|---|
| 缺少必填字段 | 草稿中缺少 `title`、`slug`、`order`、`generated_at`、`commit`、`model`、`language`、`confidence` 或 `sources` | 补全字段，并确保每个字段都来自系统上下文 |
| 类型不匹配 | `order` 不是整数 | 使用非负整数，不要写浮点数、科学计数法或字母 |
| 值非法 | `order` 为负数 | 使用大于等于零的整数 |
| 时间格式非法 | `generated_at` 不是 `YYYY-MM-DDTHH:MM:SSZ` | 使用 UTC Z 结尾的固定格式，不要使用时区偏移、毫秒或日期-only 值 |
| 置信度非法 | `confidence` 不是 `high`、`medium` 或 `low` | 使用小写标准值 |
| slug 非法 | slug 包含控制字符、反斜杠、路径穿越或无法解析为仓库路径 | 使用合法的仓库相对路径，且不包含控制字符 |
| sources 非法 | 元素为空、含控制字符、不是仓库路径 | 修正每个 source 为合法仓库相对路径 |
| sources 未排序或未去重 | sources 不是严格升序或存在重复 | 按字典序排序并去重 |
| 系统字段被覆盖 | 模型试图修改 `title`、`slug`、`order`、`generated_at`、`commit`、`model`、`language`、`confidence` 或 `sources` | 删除模型提供的值，让系统注入值生效 |
| 未知字段 | 草稿中包含 schema 之外的键 | 删除 `base_url`、`api_key_env` 等额外字段 |

**章节来源**
- [frontmatter_validation_test.mbt:65-94](file://src/core/document/frontmatter_validation_test.mbt#L65-L94)
- [frontmatter_validation_test.mbt:96-168](file://src/core/document/frontmatter_validation_test.mbt#L96-L168)
- [frontmatter_validation_test.mbt:170-269](file://src/core/document/frontmatter_validation_test.mbt#L170-L269)
- [frontmatter_validation_test.mbt:271-330](file://src/core/document/frontmatter_validation_test.mbt#L271-L330)

### 校验流程图

```mermaid
flowchart TD
Start(["开始"]) --> ReadDraft["读取 FrontmatterDraft"]
ReadDraft --> CheckRequired{"必填字段齐全?"}
CheckRequired --> |否| AddMissing["记录缺少必填字段"]
CheckRequired --> |是| CheckScalar["检查标量字段"]
AddMissing --> CheckScalar
CheckScalar --> CheckOrder["检查 order"]
CheckOrder --> CheckTime["检查 generated_at"]
CheckTime --> CheckConfidence["检查 confidence"]
CheckConfidence --> CheckSlug["检查 slug"]
CheckSlug --> CheckSources["检查 sources"]
CheckSources --> CheckExtra{"存在未知字段?"}
CheckExtra --> |是| AddUnknown["记录未知字段"]
CheckExtra --> |否| CompareSystem["与 RenderContext 逐项比较"]
AddUnknown --> CompareSystem
CompareSystem --> Report["生成 ValidationReport"]
Report --> End(["结束"])
```

**图表来源**
- [frontmatter_validation.mbt:179-232](file://src/core/document/frontmatter_validation.mbt#L179-L232)
- [frontmatter_validation.mbt:234-547](file://src/core/document/frontmatter_validation.mbt#L234-L547)

### 调试建议

1. 先看错误位置，确认是哪个 frontmatter 字段。
2. 再看错误码，区分缺少字段、类型不匹配、值非法、未规范化或系统覆盖。
3. 对比 `RenderContext` 的实际值，找出模型草稿与系统值的差异。
4. 对 `sources` 单独打印排序后的列表，确认是否重复或未排序。
5. 对 `generated_at` 打印长度和末尾字符，确认是否为 `Z`。
6. 对 `order` 打印原始字符串，确认是否包含空格、引号或非数字字符。
7. 对 `slug` 和每个 source 使用仓库路径解析器单独测试。
8. 使用确定性报告 diff，避免只依赖控制台输出。

**章节来源**
- [frontmatter_validation.mbt:196-232](file://src/core/document/frontmatter_validation.mbt#L196-L232)
- [frontmatter_validation_test.mbt:332-340](file://src/core/document/frontmatter_validation_test.mbt#L332-L340)

## 结论

MoonWiki 的 frontmatter 校验是一个强约束、低耦合、高确定性的安全层。它不信任模型输出的元数据，而是把 frontmatter 当作待确认草稿，逐项与系统上下文比对。校验覆盖必填性、类型、值域、格式、排序、去重、路径安全和系统字段保护，并通过固定顺序的错误报告保证可测试性和可复现性。

对于未来演进，建议：

- 如需扩展字段，先定义 `FrontmatterDraft` 字段，再实现字段校验函数，最后补充确定性测试。
- 如需 schema 版本兼容，先在 IR 或 frontmatter 中引入版本字段，再按版本分支校验。
- 如需本地化，先稳定错误码，再把消息渲染与业务校验分离。
- 如需批量处理，在调用层聚合 `ValidationReport`，并按页面维度输出诊断。
- 如需性能优化，优先减少无效解析、提前短路和复用位置字符串。

这套设计使 frontmatter 成为 MoonWiki 页面发布前的最后一道可信边界，既防止模型篡改系统元数据，也为后续增量更新、引用校验和发布审计提供稳定基础。