# Facts 处理管道

<cite>
**本文引用的文件**   
- [types.mbt](file://src/core/facts/types.mbt)
- [build.mbt](file://src/core/facts/build.mbt)
- [slots.mbt](file://src/core/facts/slots.mbt)
- [cache_key.mbt](file://src/core/facts/cache_key.mbt)
- [deterministic.mbt](file://src/core/facts/deterministic.mbt)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与确定性特征](#性能与确定性特征)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 引言

Facts 处理管道是 MoonWiki 确定性文档生成路径的核心。它把页面证据转换为不可变的 `PageFacts` 事实卡片，再由确定性块编译器生成严格的结构化 `PageIr`；可选的混合插槽解析器再按槽位规范合并模型响应中的受控叙述块。整个管道不引入可执行内容、凭据或模型自由叙述，所有输出都绑定到白名单证据标识，从而保证结果可缓存、可审计、可复现。

该管道的关键设计目标包括：

- 只从已清洗的证据派生事实，不伪造路径、符号、行号或证据标识。
- 使用长度前缀的规范化序列化作为缓存键，任何输入变化都会自动失效缓存。
- 将结构化表格、图表、引用和摘录与证据坐标关联。
- 为模块、架构、概览、流程、配置、运维和索引等文档类型提供确定的章节模板。
- 在插槽模式下对模型响应进行严格校验，失败时回退而不污染其他槽位。

## 项目结构

Facts 处理管道位于 `src/core/facts`，由五个主要模块组成：

| 文件 | 职责 |
|---|---|
| [types.mbt](file://src/core/facts/types.mbt) | 定义 `PageFacts`、`FactPackage`、`FactFile`、`FactSymbol`、`FactDependency`、`FactEntry`、`FactConfigKey`、`FactTest`、`FactCoverage`、`FactExcerpt`、`FactEvidenceCoord` 以及构建器和确定性编译器的输入输出类型。 |
| [build.mbt](file://src/core/facts/build.mbt) | 实现 `build_page_facts`，从清洗后的证据项和包图构造 `PageFacts`，并提取文件、符号、依赖、入口点、配置键、测试、覆盖率、摘要和警告。 |
| [slots.mbt](file://src/core/facts/slots.mbt) | 实现槽位注册表、每槽预算、严格 JSON 解析、块类型校验、证据白名单校验、未知字段收集，以及将接受槽位合并进确定性 `PageIr`。 |
| [cache_key.mbt](file://src/core/facts/cache_key.mbt) | 实现 `deterministic_cache_key`，把 `PageFacts`、语言、协议版本、结构版本和槽位版本序列化为稳定缓存键。 |
| [deterministic.mbt](file://src/core/facts/deterministic.mbt) | 实现确定性块编译器，把 `PageFacts` 转换为严格 `PageIr`，并为不同 `DocKind` 生成标题、表格、列表、代码摘录、Mermaid 图和引用。 |

```mermaid
graph TB
Types["types.mbt<br/>PageFacts 与输入输出类型"]
Build["build.mbt<br/>build_page_facts"]
Slots["slots.mbt<br/>槽位注册与严格解析"]
CacheKey["cache_key.mbt<br/>deterministic_cache_key"]
Deterministic["deterministic.mbt<br/>确定性块编译器"]
Evidence["页面证据与包图"] --> Build
Build --> Types
Build --> Deterministic
Types --> Deterministic
Types --> Slots
Types --> CacheKey
Deterministic --> PageIr["严格 PageIr"]
Slots --> Deterministic
Slots --> PageIr
CacheKey --> Cache["确定性缓存键"]
```

**图示来源**   
- [types.mbt:130-215](file://src/core/facts/types.mbt#L130-L215)
- [build.mbt:383-807](file://src/core/facts/build.mbt#L383-L807)
- [slots.mbt:100-144](file://src/core/facts/slots.mbt#L100-L144)
- [cache_key.mbt:98-219](file://src/core/facts/cache_key.mbt#L98-L219)
- [deterministic.mbt:1-10](file://src/core/facts/deterministic.mbt#L1-L10)

**本节来源**   
- [types.mbt:1-268](file://src/core/facts/types.mbt#L1-L268)
- [build.mbt:1-999](file://src/core/facts/build.mbt#L1-L999)
- [slots.mbt:1-663](file://src/core/facts/slots.mbt#L1-L663)
- [cache_key.mbt:1-220](file://src/core/facts/cache_key.mbt#L1-L220)
- [deterministic.mbt:1-1691](file://src/core/facts/deterministic.mbt#L1-L1691)

## 核心组件

### 事实类型层

`PageFacts` 是管道中间数据载体。它包含页面标识、包根、文档类型、语言、包事实、文件、符号、依赖、入口点、配置键、测试、覆盖率、证据坐标、摘要、支持语言、不支持语言、警告和敏感项丢弃计数。每个具体事实都携带 `evidence_ids`，用于追踪数据来源。

`PageFactsInput` 是构建器的输入，包含页面身份、包根、文档类型、语言、证据项数组和包图。`DeterministicInput` 是确定性编译器的输入，包含 `PageFacts` 和目标语言。`DeterministicPage` 是编译器输出，包含严格 `PageIr`、原始 `PageFacts` 和固定标签形式的警告。

```mermaid
classDiagram
class PageFacts {
+string page_id
+string package_root
+DocKind doc_kind
+string language
+FactPackage package_fact
+String[] package_evidence_ids
+FactFile[] files
+FactSymbol[] symbols
+FactDependency[] dependencies
+FactEntry[] entries
+FactConfigKey[] config_keys
+FactTest[] tests
+FactCoverage[] coverage
+FactEvidenceCoord[] evidence_coords
+FactExcerpt[] excerpts
+String[] supported_languages
+String[] unsupported_languages
+String[] warnings
+Int32 dropped_sensitive_items
}
class FactFile {
+string path
+string language
+string role
+Int32 start_line
+Int32 end_line
+String[] evidence_ids
}
class FactSymbol {
+string path
+string name
+string kind
+string container
+Int32 start_line
+Int32 end_line
+string signature
+string language
+String[] evidence_ids
}
class FactDependency {
+string from_path
+string from_package
+string to_package
+string specifier
+string to_path
+string kind
+Int32 line
+String[] evidence_ids
}
class FactEntry {
+string package_root
+string kind
+string path
+String[] evidence_ids
}
class FactConfigKey {
+string path
+string key
+string value
+Int32 line
+Bool is_default
+String[] evidence_ids
}
class FactTest {
+string path
+string name
+Int32 line
+String[] evidence_ids
}
class FactCoverage {
+string label
+string text
+String[] evidence_ids
}
class FactExcerpt {
+string path
+string language
+string category
+string evidence_id
+string text
}
class FactEvidenceCoord {
+string evidence_id
+string path
+Int32 start_line
+Int32 end_line
}
PageFacts --> FactFile
PageFacts --> FactSymbol
PageFacts --> FactDependency
PageFacts --> FactEntry
PageFacts --> FactConfigKey
PageFacts --> FactTest
PageFacts --> FactCoverage
PageFacts --> FactExcerpt
PageFacts --> FactEvidenceCoord
```

**图示来源**   
- [types.mbt:10-150](file://src/core/facts/types.mbt#L10-L150)

**本节来源**   
- [types.mbt:130-268](file://src/core/facts/types.mbt#L130-L268)

### 事实构建器

`build_page_facts` 是纯函数，接收 `PageFactsInput`，先通过证据表安全入口清洗证据，再遍历清洗后的证据项：

1. 解析元数据中的 `lines` 范围。
2. 归一化语言标签。
3. 记录证据坐标。
4. 合并同一文件的起始行、结束行和证据标识。
5. 根据路径角色、扩展名和证据类型分类为 `coverage`、`manifest`、`config`、`doc`、`test`、`code` 或 `other`。
6. 生成清洗后的摘要文本。
7. 对配置类证据提取键值。
8. 对非文档、非配置且具备符号解析能力的语言提取符号和导入边。
9. 从包图推导包事实、入口点和包级依赖边。
10. 汇总测试、符号、依赖、入口、配置、覆盖率和证据坐标，并按确定顺序排序。

```mermaid
flowchart TD
Start["开始 build_page_facts"] --> Sanitize["清洗证据表"]
Sanitize --> LoopItems["遍历清洗后证据项"]
LoopItems --> Classify["分类为覆盖率/清单/配置/文档/测试/代码/其他"]
Classify --> Excerpt["生成清洗摘要"]
Excerpt --> ConfigCheck{"是否配置类?"}
ConfigCheck --> |是| ExtractConfig["提取配置键值"]
ConfigCheck --> |否| SymbolCheck{"是否代码类且有解析能力?"}
ExtractConfig --> SymbolCheck
SymbolCheck --> |是| ExtractSymbols["提取符号和导入边"]
SymbolCheck --> |否| NextItem["下一个证据项"]
ExtractSymbols --> NextItem
NextItem --> MoreItems{"还有证据项?"}
MoreItems --> |是| LoopItems
MoreItems --> |否| PackageGraph["从包图推导包事实、入口点和包边"]
PackageGraph --> Aggregate["汇总并排序各类事实"]
Aggregate --> End["返回 PageFacts"]
```

**图示来源**   
- [build.mbt:383-807](file://src/core/facts/build.mbt#L383-L807)

**本节来源**   
- [build.mbt:1-999](file://src/core/facts/build.mbt#L1-L999)

### 槽位注册与严格解析

槽位系统为收敛的 `DocKind` 定义固定的叙事槽位。每个槽位包含槽标识、章节索引、允许块类型、令牌预算、最大块数和是否需要证据。允许的块类型只有 `claim`、`paragraph`、`callout` 和 `list`，其余块类型由确定性层负责。

`parse_slot_response` 对模型响应做严格解析：

1. 空响应直接让所有请求槽位回退。
2. 解析 JSON，失败则标记全局原因。
3. 按注册表顺序遍历请求槽位。
4. 检查槽是否存在、是否为数组、块数量是否超限。
5. 用包装对象重新解析为严格 `PageIr`。
6. 校验字符预算、证据白名单、禁止形状和必填证据。
7. 接受槽位进入结果，失败槽位记录固定原因。
8. 收集未知顶层键，但不接受它们。

```mermaid
flowchart TD
Start["开始 parse_slot_response"] --> EmptyCheck{"响应为空?"}
EmptyCheck --> |是| FallbackAll["所有请求槽位回退"]
EmptyCheck --> |否| ParseJson["解析 JSON"]
ParseJson --> JsonOk{"JSON 有效?"}
JsonOk --> |否| GlobalReason["设置全局原因"]
JsonOk --> |是| IterateSpecs["按注册表顺序遍历槽位"]
IterateSpecs --> SlotExists{"槽存在且为数组?"}
SlotExists --> |否| FallbackSlot["槽回退"]
SlotExists --> |是| ValidateBlocks["校验块类型、证据、大小和禁止形状"]
ValidateBlocks --> Valid{"全部合法?"}
Valid --> |是| AcceptSlot["接受槽位"]
Valid --> |否| FallbackSlot
AcceptSlot --> UnknownKeys["收集未知顶层键"]
FallbackSlot --> UnknownKeys
UnknownKeys --> Result["返回解析结果"]
```

**图示来源**   
- [slots.mbt:413-583](file://src/core/facts/slots.mbt#L413-L583)

**本节来源**   
- [slots.mbt:1-663](file://src/core/facts/slots.mbt#L1-L663)

### 确定性缓存键

`deterministic_cache_key` 把 `PageFacts`、语言、槽位模式版本、槽位协议版本、结构版本、页面协议版本和所有事实字段序列化为长度前缀的稳定字符串。任何字段变化都会产生新键，因此缓存条目可以自动失效。

键中包含的关键信息包括：

- 缓存键版本。
- 槽位模式版本和槽位协议版本。
- 文档结构版本和页面协议版本。
- 输出语言和页面标识。
- 包根、文档类型、事实语言。
- 包事实、包证据标识。
- 文件、符号、依赖、入口点、配置键、测试、覆盖率、证据坐标、摘要。
- 支持语言、不支持语言、警告和敏感项丢弃计数。

**本节来源**   
- [cache_key.mbt:1-220](file://src/core/facts/cache_key.mbt#L1-L220)

### 确定性块编译器

确定性块编译器接收 `DeterministicInput`，把 `PageFacts` 转换为严格 `PageIr`。它只输出结构块、查找表和基于证据的图表、引用及摘录，不输出模型叙述性断言，也不填充缺失数据。

编译器维护一个上下文，包含事实、中文语言判断、警告数组、已使用的摘要标记和剩余摘要字符配额。它为不同 `DocKind` 提供章节构建函数：

- 模块：模块图、包表、文件表、符号表、签名表、依赖表、入口表、测试列表、配置表和证据表。
- 架构：架构图、包表、文件表、覆盖率表、依赖表、入口表、测试列表和证据表。
- 概览：包表、文件表、符号表、依赖表、命令列表、入口表、测试列表和证据表。
- 流程：流程图、文件表、导入依赖表、入口列表、证据表和引用。
- 配置：配置表、默认值表、安全相关配置和安全摘录。
- 运维：构建命令、运行命令、测试列表、配置表和证据表。
- 索引：目录、文件、符号、依赖、入口、测试、命令和证据表。

所有表格都有行数上限，超出时会追加截断提示。所有块都通过严格构造函数创建，失败时记录固定警告标签而不是抛出非法结构。

**本节来源**   
- [deterministic.mbt:1-1691](file://src/core/facts/deterministic.mbt#L1-L1691)

## 架构总览

Facts 处理管道分为三个阶段：

1. **事实构建阶段**：`build_page_facts` 从清洗后的证据和包图生成 `PageFacts`。
2. **确定性编译阶段**：`deterministic_cache_key` 生成缓存键，`deterministic.mbt` 生成严格 `PageIr`。
3. **混合插槽阶段**：`slots.mbt` 解析并校验模型响应，再把接受槽位合并进确定性 `PageIr`。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Builder as "build_page_facts"
participant Key as "deterministic_cache_key"
participant Compiler as "确定性块编译器"
participant Slots as "parse_slot_response"
participant Merger as "merge_hybrid_page"
participant Output as "严格 PageIr"
Caller->>Builder : "传入 PageFactsInput"
Builder-->>Caller : "返回 PageFacts"
Caller->>Key : "传入 PageFacts 和语言"
Key-->>Caller : "返回稳定缓存键"
Caller->>Compiler : "传入 DeterministicInput"
Compiler-->>Caller : "返回 DeterministicPage"
Caller->>Slots : "传入模型响应、DocKind、语言、页标识和白名单"
Slots-->>Caller : "返回接受槽位和回退原因"
Caller->>Merger : "传入 PageFacts、语言、接受槽位和块"
Merger->>Compiler : "重新编译确定性基础"
Compiler-->>Merger : "返回确定性 PageIr"
Merger-->>Output : "返回合并后的严格 PageIr"
```

**图示来源**   
- [build.mbt:383-807](file://src/core/facts/build.mbt#L383-L807)
- [cache_key.mbt:98-219](file://src/core/facts/cache_key.mbt#L98-L219)
- [deterministic.mbt:1-10](file://src/core/facts/deterministic.mbt#L1-L10)
- [slots.mbt:413-583](file://src/core/facts/slots.mbt#L413-L583)
- [slots.mbt:589-632](file://src/core/facts/slots.mbt#L589-L632)

## 详细组件分析

### 事实构建器内部逻辑

`build_page_facts` 的行为可以分为证据扫描、分类、抽取、聚合和排序五部分。

证据扫描阶段会读取证据项的路径、元数据和文本。如果路径属于当前包根，则把证据标识加入包证据集合。路径会被归类为代码、文档、配置、清单、测试或覆盖率。

分类阶段决定后续处理路径。覆盖率证据生成覆盖率事实；配置类证据进入配置提取；代码类证据进入符号和依赖提取；文档和清单证据主要用于摘要和命令抽取。

抽取阶段调用符号提取器，得到符号条目、引用边和警告。如果语言没有受支持的符号解析器，则记录不支持语言并跳过符号导出。

聚合阶段从包图中推导包事实、入口点和包边。包边只在涉及当前包时加入，并且最多保留一定数量的依赖边。

排序阶段对文件、符号、依赖、入口、配置、测试、覆盖率和证据坐标进行稳定排序，保证相同输入产生相同输出。

```mermaid
flowchart TD
Scan["扫描证据"] --> Category["分类证据"]
Category --> Coverage["覆盖率抽取"]
Category --> Config["配置抽取"]
Category --> Code["符号与依赖抽取"]
Category --> Doc["文档与清单摘要"]
Coverage --> Aggregate["聚合包事实、入口和包边"]
Config --> Aggregate
Code --> Aggregate
Doc --> Aggregate
Aggregate --> Sort["稳定排序"]
Sort --> Result["返回 PageFacts"]
```

**图示来源**   
- [build.mbt:383-807](file://src/core/facts/build.mbt#L383-L807)

**本节来源**   
- [build.mbt:1-999](file://src/core/facts/build.mbt#L1-L999)

### 槽位验证规则

槽位验证拒绝以下形状：

- 原始 HTML。
- Markdown 链接和图片语法。
- HTTP、HTTPS 和 JavaScript URL。
- 空白或待补充占位文本。
- 裸证据标识、schema_version、slot_id、token budget、page_id 等关键字段。
- 已知路径片段。
- 页标识本身。
- `#L<数字>` 和 `:L<数字>` 引用锚点形状。

块级别验证要求：

- 块类型必须在允许列表中。
- claim、callout 和 list 必须携带白名单内的证据标识。
- 段落不能包含禁止形状。
- 列表项不能包含禁止形状。
- 字符数不能超过槽位预算。
- 需要证据的槽位必须至少有一个块携带证据。

**本节来源**   
- [slots.mbt:185-329](file://src/core/facts/slots.mbt#L185-L329)
- [slots.mbt:413-583](file://src/core/facts/slots.mbt#L413-L583)

### 确定性编译器输出控制

确定性编译器通过多个常量控制输出规模：

| 常量 | 作用 |
|---|---|
| `DET_PAGE_EXCERPT_CHARS` | 单页中清洗摘要的最大字符数。 |
| `DET_MAX_TABLE_ROWS` | 单个查找表的最大行数。 |
| `FACT_EXCERPT_MAX_CHARS` | 单条清洗摘要的最大字符数。 |
| `FACT_SIGNATURE_MAX_CHARS` | 单条签名单元格的最大字符数。 |

所有表格在达到行数上限后会追加截断提示。所有单元格文本经过扁平化处理，去除控制字符、多余空白，并限制最大长度。代码块、表格、列表、引用和 Mermaid 图都通过严格构造函数创建，失败时记录固定警告标签。

**本节来源**   
- [deterministic.mbt:13-19](file://src/core/facts/deterministic.mbt#L13-L19)
- [deterministic.mbt:97-119](file://src/core/facts/deterministic.mbt#L97-L119)
- [deterministic.mbt:1049-1097](file://src/core/facts/deterministic.mbt#L1049-L1097)

### 混合插槽合并流程

`merge_hybrid_page` 先编译确定性基础 `PageIr`，再按 H2 标题划分章节。每个章节末尾追加该章节对应槽位的接受块。未知槽位不会破坏确定性基础，也不会被接受。

```mermaid
flowchart TD
Base["编译确定性 PageIr"] --> ScanHeadings["扫描 H2 标题"]
ScanHeadings --> FlushSection["刷新当前章节槽位"]
FlushSection --> AppendBlocks["追加接受槽位块"]
AppendBlocks --> NextHeading{"还有 H2?"}
NextHeading --> |是| ScanHeadings
NextHeading --> |否| Finalize["构造最终 PageIr"]
Finalize --> Output["返回严格 PageIr"]
```

**图示来源**   
- [slots.mbt:589-632](file://src/core/facts/slots.mbt#L589-L632)

**本节来源**   
- [slots.mbt:589-663](file://src/core/facts/slots.mbt#L589-L663)

## 依赖关系分析

Facts 处理管道对外部模块的依赖如下：

| 依赖模块 | 用途 |
|---|---|
| `@context` | 证据表、证据清洗、证据项访问。 |
| `@document` | 文档类型、输出格式、PageIr、块类型、结构版本。 |
| `@graph` | 包图、包路径、入口类型、包类型、路径角色、清单类型、包图和文件图。 |
| `@retrieval` | 符号提取、引用边、符号条目。 |
| `@json` | 严格 JSON 解析。 |

```mermaid
graph LR
Facts["facts 管道"] --> Context["@context 证据清洗"]
Facts --> Document["@document PageIr 与块"]
Facts --> Graph["@graph 包图与路径"]
Facts --> Retrieval["@retrieval 符号与引用"]
Facts --> Json["@json 严格解析"]
```

**图示来源**   
- [build.mbt:383-807](file://src/core/facts/build.mbt#L383-L807)
- [slots.mbt:413-583](file://src/core/facts/slots.mbt#L413-L583)
- [deterministic.mbt:1049-1097](file://src/core/facts/deterministic.mbt#L1049-L1097)

**本节来源**   
- [build.mbt:1-999](file://src/core/facts/build.mbt#L1-L999)
- [slots.mbt:1-663](file://src/core/facts/slots.mbt#L1-L663)
- [deterministic.mbt:1-1691](file://src/core/facts/deterministic.mbt#L1-L1691)

## 性能与确定性特征

Facts 处理管道在性能和确定性方面采取以下措施：

1. **纯函数设计**：`build_page_facts`、`deterministic_cache_key`、`parse_slot_response` 和 `merge_hybrid_page` 都是纯函数，便于测试、缓存和复用。
2. **长度前缀序列化**：缓存键使用长度前缀而非哈希，避免碰撞风险，同时保证任何输入变化都会产生新键。
3. **稳定排序**：文件、符号、依赖、入口、配置、测试、覆盖率和证据坐标都按确定规则排序。
4. **行数上限**：所有查找表最多保留固定行数，超出时追加提示。
5. **字符配额**：摘要、签名、单元格和单页摘录都有字符上限。
6. **唯一去重**：支持语言、不支持语言、警告、包证据标识和证据标识都去重。
7. **证据绑定**：所有输出块、表格、图表和引用都绑定白名单证据标识。
8. **失败降级**：槽位解析失败、块校验失败和表格为空时，管道记录原因或提示，而不是中断整体流程。

**本节来源**   
- [cache_key.mbt:1-220](file://src/core/facts/cache_key.mbt#L1-L220)
- [build.mbt:317-327](file://src/core/facts/build.mbt#L317-L327)
- [build.mbt:700-785](file://src/core/facts/build.mbt#L700-L785)
- [deterministic.mbt:13-19](file://src/core/facts/deterministic.mbt#L13-L19)
- [deterministic.mbt:358-383](file://src/core/facts/deterministic.mbt#L358-L383)

## 故障排查指南

### 常见问题与定位方式

| 现象 | 可能原因 | 排查位置 |
|---|---|---|
| 页面没有符号表 | 语言不在受支持列表，或符号解析器未启用 | [build.mbt:67-93](file://src/core/facts/build.mbt#L67-L93)、[build.mbt:529-566](file://src/core/facts/build.mbt#L529-L566) |
| 依赖表为空 | 没有导入边，或包边未落在当前包范围内 | [build.mbt:638-670](file://src/core/facts/build.mbt#L638-L670) |
| 配置表为空 | 键不符合语法，或值为空、括号、花括号 | [build.mbt:883-920](file://src/core/facts/build.mbt#L883-L920)、[build.mbt:922-999](file://src/core/facts/build.mbt#L922-L999) |
| 槽位全部回退 | JSON 无效、不是对象、块类型不允许、缺少证据或触发禁止形状 | [slots.mbt:428-478](file://src/core/facts/slots.mbt#L428-L478)、[slots.mbt:489-544](file://src/core/facts/slots.mbt#L489-L544) |
| 部分槽位回退 | 单个槽位非法，其他槽位仍可接受 | [slots.mbt:546-558](file://src/core/facts/slots.mbt#L546-L558) |
| 确定性输出缺少某章节 | 章节数据为空，或触发了“未检测到”提示 | [deterministic.mbt:347-355](file://src/core/facts/deterministic.mbt#L347-L355) |
| 表格行数不足 | 超过 `DET_MAX_TABLE_ROWS` | [deterministic.mbt:17-18](file://src/core/facts/deterministic.mbt#L17-L18) |
| 摘要未出现 | 摘要字符配额耗尽，或类别不匹配 | [deterministic.mbt:1049-1097](file://src/core/facts/deterministic.mbt#L1049-L1097) |

### 调试建议

1. 先确认 `PageFacts` 中的 `files`、`symbols`、`dependencies`、`entries`、`config_keys`、`tests`、`coverage` 和 `evidence_coords` 是否非空。
2. 检查 `unsupported_languages` 是否包含当前语言。
3. 检查 `warnings` 中的固定标签，例如 `symbol-extract:unsupported:`、`deterministic-block-skipped:` 或槽位回退原因。
4. 检查 `dropped_sensitive_items` 是否大于零，说明有敏感证据被丢弃。
5. 对于槽位问题，优先查看 `fallback_slot_ids` 和 `reasons`。
6. 对于缓存问题，比较 `deterministic_cache_key` 的输出是否因语言、事实或版本变化而改变。

**本节来源**   
- [build.mbt:67-93](file://src/core/facts/build.mbt#L67-L93)
- [build.mbt:529-566](file://src/core/facts/build.mbt#L529-L566)
- [build.mbt:883-999](file://src/core/facts/build.mbt#L883-L999)
- [slots.mbt:428-583](file://src/core/facts/slots.mbt#L428-L583)
- [deterministic.mbt:347-383](file://src/core/facts/deterministic.mbt#L347-L383)
- [deterministic.mbt:1049-1097](file://src/core/facts/deterministic.mbt#L1049-L1097)

## 结论

Facts 处理管道以 `PageFacts` 为中心，把页面证据转化为可缓存、可审计、可复现的结构化文档。事实构建器负责清洗、分类、抽取和聚合；槽位系统负责严格校验模型响应；确定性编译器负责生成严格 `PageIr`；缓存键保证输入变化自动失效缓存。整个管道强调证据绑定、失败降级、输出限流和确定性排序，适合用于模块、架构、概览、流程、配置、运维和索引等文档类型的稳定生成。