# ADR-024：PageIr 块字段契约对齐

<cite>
**本文引用的文件**   
- [decisions.md](file://docs/decisions.md)
- [project-status.md](file://docs/project-status.md)
- [operations-and-release.md](file://docs/operations-and-release.md)
- [wiki-generation-design.md](file://docs/wiki-generation-design.md)
- [README.md](file://README.md)
- [AGENTS.md](file://AGENTS.md)
- [SKILL.md](file://.trae/skills/moonwiki-dev/SKILL.md)
- [development-guide.md](file://docs/development-guide.md)
- [page_contract_test.mbt](file://src/core/document/page_contract_test.mbt)
- [fixture.mbt](file://src/eval/fixture.mbt)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与预算考量](#性能与预算考量)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录](#附录)

## 引言
ADR-024 的目标是把“提示词—JSON Schema—严格解析器”三者统一到 PageIr 块字段契约这一单一真源，修复真实模型验证中发现的矛盾、语言不一致与诊断不可审计问题；同时提供受限的规范化恢复入口，使精确且语义无害的 `paragraph.evidence_ids` 可被安全地转换为 `claim(kind=fact)`，并输出内容无关的诊断与定向修复指令。该变更随 v0.1.8 发布到 mooncakes，并在有限真实模型复跑中验证了英文正文生效、en strict validate 通过等关键结果。

本次更新把 ADR-026 的实现校准纳入本页面：结构化输出结构开销由 1200 校准为 2400，Flow/Api 请求上限不再停留在 2750 tokens；引用泄漏诊断按 code 聚合重复计数，并提供专用修复禁令；页面失败改用 `mark_settled` 隔离自身节点，根 `overview` 不再因叶子失败被级联取消；敏感扫描对无大写字母的小写斜杠路径降误报，CLI warning 按 info/warn/actionable 分级，info 与恢复细节默认仅 `--verbose` 可见。这些改动不改变 ADR-024 建立的块字段契约、受限规范化与内容无关诊断原则，也不扩大报告 schema 或 auto 页数策略。

## 项目结构
本次 ADR 的影响面集中在文档契约、上下文风格约束、错误诊断与恢复入口，以及生成/更新流程中的提示词装配与报告写入；ADR-026 进一步收敛结构化输出预算、引用修复、失败隔离与安全告警噪声。相关实现落点包括 `core:document`（块字段表、严格解析、错误诊断、页面契约、输出预算）、`core:context`（风格约束、必需章节标题、敏感扫描）、`app/usecases`（生成/更新流程、截断与引用修复）以及相关测试与文档。

```mermaid
graph TB
A["core:document<br/>块字段契约/严格解析/错误诊断/输出预算"] --> B["core:context<br/>风格约束/必需章节标题/敏感扫描"]
A --> C["app/usecases<br/>generate/update 流程"]
C --> D["报告与警告<br/>schema-normalized / malformed-json diagnostic / verbose-only 分类"]
E["测试与夹具<br/>page_contract_test / fixture / safety_test / truncation_test"] --> A
E --> C
```

**图示来源** 
- [decisions.md:671-713](file://docs/decisions.md#L671-L713)
- [decisions.md:743-775](file://docs/decisions.md#L743-L775)
- [wiki-generation-design.md:130-165](file://docs/wiki-generation-design.md#L130-L165)

**章节来源**
- [decisions.md:671-713](file://docs/decisions.md#L671-L713)
- [decisions.md:743-775](file://docs/decisions.md#L743-L775)
- [wiki-generation-design.md:130-165](file://docs/wiki-generation-design.md#L130-L165)

## 核心组件
- 块字段契约单一真源：新增块字段规格与允许字段表，驱动严格解析器的未知字段校验，并通过 whitebox 测试锁定与 JSON Schema、解析器的一致性。
- 提示词修正：修正系统提示词中关于证据字段的规则，明确 `paragraph`/`heading`/`toc` 不接受 `evidence_ids`，需要证据时使用 `claim`/`citation`；在协议段后附带逐块字段表。
- 受限规范化恢复：仅在恢复入口对精确形状的 `paragraph + evidence_ids` 做确定性转换，保留 text 与 ids，计数并写 warning，仍经严格重解析与证据白名单校验。
- 语言一致性：`--lang` 进入风格约束与必需章节标题选择，非 zh/en 标签安全化；已知残留限制不在本次范围。
- 内容无关诊断：诊断只包含固定类别与白名单 schema 字段名，不回显模型文本；定向修复指令针对具体诊断码给出最小修复动作。
- ADR-026 收敛：结构开销校准为 2400 tokens，Flow/Api 请求下限提升；`citation_id_leaked` 诊断按 code 汇总重复计数并给出专用修复禁令；页面失败用 `mark_settled` 隔离，根 overview 不被级联取消；敏感扫描排除小写斜杠路径，CLI warning 区分 actionable 与 verbose-only。

**章节来源**
- [decisions.md:671-713](file://docs/decisions.md#L671-L713)
- [decisions.md:743-775](file://docs/decisions.md#L743-L775)
- [wiki-generation-design.md:130-165](file://docs/wiki-generation-design.md#L130-L165)

## 架构总览
下图展示 ADR-024 在生成链路中的位置，并叠加 ADR-026 的结构化预算校准、引用修复、失败隔离与 warning 可见性门控：从上下文装配风格约束与必需章节，到模板化的 PageIr 侧车，再到严格解析、受限规范化恢复、五类校验与渲染引用审计，最后写入报告与分级警告。

```mermaid
sequenceDiagram
participant CLI as "CLI"
participant Gen as "生成/更新流程"
participant Ctx as "上下文(风格/章节/敏感扫描)"
participant Doc as "文档契约/解析/输出预算"
participant Rpt as "报告/警告"
CLI->>Gen : 调用 generate/update
Gen->>Ctx : 构造 page_json_style_constraint(language)<br/>required_sections_for_language(language)
Ctx-->>Gen : 风格约束与必需章节标题
Gen->>Doc : 模板化 PageIr 侧车
Doc->>Doc : 严格解析/未知字段校验(块字段表)
Doc->>Doc : parse_json_recovering 受限规范化
Doc->>Doc : PAGE_OUTPUT_STRUCTURE_OVERHEAD=2400<br/>计算 required/preferred
Doc-->>Rpt : schema-normalized / malformed-json diagnostic
Gen->>Gen : 五类校验 + 渲染引用审计
Gen->>Gen : citation_id_leaked 专用修复<br/>同 code 聚合诊断
Gen->>Gen : 失败分支 mark_settled(node_id)
Gen-->>CLI : 产物与 warnings(actionable/verbose-only)
```

**图示来源** 
- [decisions.md:671-713](file://docs/decisions.md#L671-L713)
- [decisions.md:743-775](file://docs/decisions.md#L743-L775)
- [wiki-generation-design.md:130-165](file://docs/wiki-generation-design.md#L130-L165)

## 详细组件分析

### 块字段契约单一真源
- 新增块字段规格与允许字段表，作为 10 种 block 的 closed key set 唯一表。
- 严格解析器的未知字段校验改为使用该表；whitebox 测试断言字段表与 JSON Schema 的 properties/required、以及严格解析器逐块接受/拒绝行为完全一致。
- 修正系统提示词规则，删除“其他内容块可携带 evidence_ids”的矛盾表述，明确 paragraph/heading/toc 不接受 evidence_ids，并提供 claim/citation 的正确用法。
- 页面请求的协议段在 JSON Schema 之后附带逐块字段表，确保模型侧可见同一真源。

```mermaid
flowchart TD
Start(["开始"]) --> BuildSpec["构建块字段规格表"]
BuildSpec --> StrictParse["严格解析器使用字段表进行未知字段校验"]
StrictParse --> WhiteboxTest{"whitebox 测试是否一致?"}
WhiteboxTest --> |是| PromptFix["修正提示词规则并附带字段表"]
WhiteboxTest --> |否| Fail["阻断提交"]
PromptFix --> End(["结束"])
Fail --> End
```

**图示来源** 
- [decisions.md:686-690](file://docs/decisions.md#L686-L690)
- [development-guide.md:93](file://docs/development-guide.md#L93)

**章节来源**
- [decisions.md:686-690](file://docs/decisions.md#L686-L690)
- [development-guide.md:93](file://docs/development-guide.md#L93)

### 受限规范化恢复：paragraph.evidence_ids → claim(fact)
- 仅在恢复入口执行：block 为 `paragraph`、字段恰为 `type,text,evidence_ids`、text 通过严格校验、evidence_ids 为非空合法字符串数组时，确定性规范化为 `claim(kind=fact)`，原样保留 text 与 ids，并计数 `normalized_paragraphs`。
- 规范化后的页面仍走严格重解析幂等校验、模板、五类校验、渲染引用审计与证据白名单校验；伪造或池外 id 仍失败为 `invalid-references`。
- 边界处理：空数组、非法 id、其他额外字段、heading/toc 等其他块携带 evidence_ids 一律仍拒绝；不引入 schema v2，不改 `page-json@1` 协议 token，不改渲染器/模板语义。

```mermaid
flowchart TD
S(["进入恢复入口"]) --> CheckBlock{"block == paragraph ?"}
CheckBlock --> |否| Reject["拒绝"]
CheckBlock --> |是| CheckFields{"字段恰为 type,text,evidence_ids ?"}
CheckFields --> |否| Reject
CheckFields --> |是| ValidateText{"text 严格校验通过 ?"}
ValidateText --> |否| Reject
ValidateText --> |是| ValidateIds{"evidence_ids 非空且均为合法字符串 ?"}
ValidateIds --> |否| Reject
ValidateIds --> |是| Normalize["规范化为 claim(kind=fact)<br/>保留 text 与 ids"]
Normalize --> ReParse["严格重解析幂等校验"]
ReParse --> Audit["五类校验 + 渲染引用审计"]
Audit --> Warn["写入 warning: schema-normalized"]
Warn --> Done(["完成"])
Reject --> Done
```

**图示来源** 
- [decisions.md:691-694](file://docs/decisions.md#L691-L694)
- [operations-and-release.md:58](file://docs/operations-and-release.md#L58)

**章节来源**
- [decisions.md:691-694](file://docs/decisions.md#L691-L694)
- [operations-and-release.md:58](file://docs/operations-and-release.md#L58)

### 输出语言进入提示词与必需章节标题
- 新增风格约束函数：zh* 或空标签沿用既有中文约束句；en* 使用英文约束句；其他合法短标签仅保留 ASCII 字母/数字/-/_（≤16 字符），并以固定模板说明 BCP 47 标签。
- 新增必需章节标题函数：zh*/空标签返回中文 canonical，其余语言返回已接受的英文 canonical 章节标题；页面契约提示的必需章节列表、锚定章节名称、系统图锚定说明与行号示例按语言本地化。
- 已知残留限制：apply_page_template 的补充说明附录标题与缺节注入骨架仍为中文；完整多语言本地化属后续独立事项。

```mermaid
flowchart TD
LStart(["输入 language"]) --> Classify{"语言分类"}
Classify --> |zh* 或空| ZhStyle["中文风格约束<br/>中文 canonical 章节标题"]
Classify --> |en*| EnStyle["英文风格约束<br/>英文 canonical 章节标题"]
Classify --> |其他| SafeLabel["安全化标签(ASCII/长度限制)<br/>固定模板说明"]
ZhStyle --> Apply["应用到提示词与契约提示"]
EnStyle --> Apply
SafeLabel --> Apply
Apply --> LEnd(["完成"])
```

**图示来源** 
- [decisions.md:695-698](file://docs/decisions.md#L695-L698)

**章节来源**
- [decisions.md:695-698](file://docs/decisions.md#L695-L698)

### 内容无关的解析诊断与定向修复
- 诊断码只包含固定类别与白名单 schema 字段名（例如 `unknown-field:evidence_ids`），不回显模型文本、路径或任意未知键。
- 针对 `malformed-json` 的修正指令：当诊断码为 `unknown-field:evidence_ids` 时明确指出 paragraph 只接受 `type,text`，应改用 `claim`/`citation`；其他类别附安全诊断码并要求遵循字段表。
- 保留原有顶层扣留 reason 标签与既有 warning 行文本，另加一行 `malformed-json diagnostic <code>`（不进入报告 JSON schema，仅 warnings）。
- ADR-026 扩展：`blocking_validation_diagnostic` 对首个阻塞 category/code 汇总所有同项 count，如 `[references:citation_id_leaked x7]`；`citation_id_leaked` 的修复指令点名禁止正文裸 evidence id、`#Lx-Ly`、`path:Lx-Ly`，引用只能通过 `claim.evidence_ids` 或 citation block。

```mermaid
flowchart TD
DStart(["解析错误或引用泄漏"]) --> Code["生成固定类别诊断码"]
Code --> FieldCheck{"字段名在白名单内 ?"}
FieldCheck --> |是| AppendField["追加 :field 后缀"]
FieldCheck --> |否| KeepCode["仅固定类别"]
AppendField --> Aggregate["同 category/code 汇总 count"]
KeepCode --> Aggregate
Aggregate --> Instruction["生成定向修复指令"]
Instruction --> Report["写入 warnings 与诊断行"]
Report --> DEnd(["完成"])
```

**图示来源** 
- [decisions.md:699-701](file://docs/decisions.md#L699-L701)
- [decisions.md:764-766](file://docs/decisions.md#L764-L766)
- [operations-and-release.md:58](file://docs/operations-and-release.md#L58)

**章节来源**
- [decisions.md:699-701](file://docs/decisions.md#L699-L701)
- [decisions.md:764-766](file://docs/decisions.md#L764-L766)
- [operations-and-release.md:58](file://docs/operations-and-release.md#L58)

### 结构化输出预算校准与截断恢复
- ADR-024 保持 ADR-022 的语言 token 系数、未知 provider 8192 回退、compact 判定与 Architecture 8000 字或小作用域缩放公式；本次不修改这些阈值。
- ADR-026 把 `PAGE_OUTPUT_STRUCTURE_OVERHEAD` 由 1200 校准为 2400：中文 Module `required=6400`、`preferred=8000`，Flow/Api `required=3400`、`preferred=4250`（≥4096），Architecture `required=10400`、`preferred=13000`（保持 compact）；此前 Flow/Api 请求上限 2750 不再普遍截断。
- 截断 compact 告警在 provider capability 未知且无显式覆盖时附加声明 `model.max_output_tokens` 或 `--max-output-tokens` 的可操作提示；显式覆盖仍不被自动抬高，未知 provider 能力探测留待后续设计。
- 自适应恢复回合数、reserve/settle 账本与 `--strict-quality`/`validate --strict` 严格门保持不变；真实 provider 的新预算恢复率/质量/成本仍标记为未验证，不做真实网络请求。

**章节来源**
- [decisions.md:702-703](file://docs/decisions.md#L702-L703)
- [decisions.md:761-763](file://docs/decisions.md#L761-L763)
- [wiki-generation-design.md:159-165](file://docs/wiki-generation-design.md#L159-L165)

### 页面失败隔离与 root overview 可用性
- ADR-024 本身不改变 DAG 取消语义；AAR-026 把 generate/update 中所有页面级失败、扣留、预算耗尽与合成页失败分支由 `cancel_node` 改为 `mark_settled(node_id)`，仅用户取消或运行级取消令牌调用 `cancel_all`。
- 叶子页面失败终结自身节点并解除对其后代的阻塞；根 `overview` 在前置节点全部 settled 后仍可基于已接受摘要/证据继续生成或自身失败，最终 `report.pages` 与终端 accepted/failed 计数覆盖全部 included 页面。
- 自跑观测显示此前 `src/eval` 的 `citation_id_leaked` 会级联取消根 overview，导致 18 planned 只尝试 17 页；本次修复后 overview 不再因叶子失败变成不可解释的 pending。

**章节来源**
- [decisions.md:757-768](file://docs/decisions.md#L757-L768)
- [wiki-generation-design.md:56-58](file://docs/wiki-generation-design.md#L56-L58)

### 敏感扫描降误报与 warning 可见性
- `high_entropy_string` 排除“包含 `/` 且不含大写字母”的小写路径/模块标识符，避免把 `moonbitlang/core/encoding/utf8` 等合法证据脱敏；mixed-case、无斜杠高熵串、token、PEM、dotenv 检测仍保留。
- 安全测试夹具中的假凭据/私钥字面量改为运行时拼接，避免测试源自身触发 warn。
- CLI warning 分类扩展：info 级 sensitive 汇总、截断重试中间行、malformed-json 诊断明细、coverage 阈值提示归为 `VerboseOnly`；warn 级 sensitive、最终 withheld/失败、预算耗尽等保持 actionable；`report.warnings` 原样保留全部条目，`emit_sensitive_verbose_line` 调用点按 `--verbose` 门控。

**章节来源**
- [decisions.md:769-771](file://docs/decisions.md#L769-L771)
- [wiki-generation-design.md:84-86](file://docs/wiki-generation-design.md#L84-L86)
- [wiki-generation-design.md:130-135](file://docs/wiki-generation-design.md#L130-L135)

## 依赖关系分析
- 模块耦合：`core:document` 提供块字段契约、严格解析、错误诊断与结构化输出预算；`core:context` 提供风格约束、必需章节标题与敏感扫描；`app/usecases` 将二者装配进生成/更新流程，并把失败分支收敛为 `mark_settled`。
- 外部依赖：JSON Schema 与严格解析器必须与块字段表保持一致，由 whitebox 测试保障；报告与警告写入遵循内容无关原则，warning 分级不影响 `report.warnings` 全量保留。
- 潜在循环：无直接循环依赖；契约表单向驱动解析与提示词，预算与诊断信息单向流向报告。

```mermaid
graph LR
BlockSpec["块字段契约(core:document)"] --> Parser["严格解析器(core:document)"]
BlockSpec --> PromptGuide["提示词字段指南(core:document)"]
Budget["输出预算(core:document)"] --> Gen["生成/更新(app/usecases)"]
Style["风格约束(core:context)"] --> Gen
Sections["必需章节标题(core:context)"] --> Gen
Safety["敏感扫描(core:context)"] --> Gen
Parser --> Audit["五类校验+引用审计(app/usecases)"]
Gen --> Report["报告与警告(app/usecases)"]
```

**图示来源** 
- [decisions.md:671-713](file://docs/decisions.md#L671-L713)
- [decisions.md:743-775](file://docs/decisions.md#L743-L775)
- [development-guide.md:93](file://docs/development-guide.md#L93)

**章节来源**
- [decisions.md:671-713](file://docs/decisions.md#L671-L713)
- [decisions.md:743-775](file://docs/decisions.md#L743-L775)
- [development-guide.md:93](file://docs/development-guide.md#L93)

## 性能与预算考量
- ADR-024 不调整预算系数与阈值，保持 ADR-022 口径；compact 模式下的完整性问题仍为 advisory。
- ADR-026 把结构开销由 1200 校准为 2400，解决 Flow/Api 2750 请求上限普遍截断的问题，但不提高 auto 页数档位与硬上限 30，也不自动探测未知 provider 输出能力。
- 受限规范化、内容无关诊断、`mark_settled` 失败隔离与 verbose-only warning 不会引入额外网络调用；自适应恢复回合数与 reserve/settle 账本沿用既有流程。
- 语言本地化仅影响提示词与契约提示，不改变模板/渲染产物字节规则；真实 provider 的新预算恢复率/质量/成本仍为未验证项。

[本节为通用指导，无需列出具体文件来源]

## 故障排查指南
- 现象：`malformed-json` 导致整页扣留。
  - 检查诊断码是否为 `unknown-field:evidence_ids`；若是，确认 paragraph 只接受 `type,text`，应改用 `claim`/`citation`。
  - 若确认为精确 `paragraph + non-empty valid evidence_ids`，恢复入口会将其规范化为 `claim(kind=fact)` 并记录 `schema-normalized` warning。
- 现象：Flow/Api 页面频繁 `truncated-output`。
  - 当前结构开销已校准为 2400，Flow/Api preferred 不低于 4096；若仍截断，按 compact 告警声明 `model.max_output_tokens` 或传入 `--max-output-tokens`，不要依赖未知 provider 自动探测。
- 现象：`--lang en` 仍产出中文页面。
  - 确认 `page_json_style_constraint` 与 `required_sections_for_language` 已生效；检查 workspace 的 `generation_policy_hash` 是否需要 `--force`/重新生成以吃到新提示词。
- 现象：`src/eval` 报 `citation_id_leaked x1`，但 report 显示多条。
  - 终端诊断现在按首个阻塞 code 汇总同 category/code 的 count，如 `[references:citation_id_leaked x7]`；修复正文中的裸 evidence id、`#Lx-Ly`、`path:Lx-Ly`，引用只通过 `claim.evidence_ids` 或 citation block。
- 现象：根 `overview` 处于 pending 或未被尝试。
  - 叶子页面失败现在用 `mark_settled` 隔离，不再 `cancel_node` 级联取消；overview 应在前置节点 settled 后进入 ready 并生成。
- 现象：strict validate 因篇幅不足 exit 6。
  - 这是 ADR-022 的已知设计取舍；本次不改估算系数或阈值，如需校准另立 ADR。
- 现象：终端打印过多 sensitive 或恢复细节。
  - 默认只显示 actionable warning；info 级 sensitive 汇总、截断重试、malformed 诊断明细与 coverage 阈值提示需 `--verbose` 展开，`report.warnings` 仍保留全部条目。

**章节来源**
- [operations-and-release.md:58](file://docs/operations-and-release.md#L58)
- [decisions.md:699-703](file://docs/decisions.md#L699-L703)
- [decisions.md:747-775](file://docs/decisions.md#L747-L775)
- [wiki-generation-design.md:130-165](file://docs/wiki-generation-design.md#L130-L165)

## 结论
ADR-024 通过建立 PageIr 块字段契约单一真源、修正提示词矛盾、引入受限规范化恢复、将语言参数纳入提示词与必需章节标题、以及提供内容无关的诊断与定向修复，显著提升了生成链路的可审计性与一致性。配合 ADR-022 的预算与恢复机制，系统在真实模型场景下具备更稳健的容错能力。v0.1.8 已发布到 mooncakes，有限真实模型复跑验证了关键行为。

ADR-026 在不改变产品规范与系统架构基线的前提下，对 ADR-022/012/015 的实现做了收敛校准：结构开销校准为 2400 tokens，Flow/Api 不再停留在 2750 请求上限；引用泄漏诊断按 code 聚合并给出专用修复禁令；页面失败隔离自身节点，根 overview 不再被级联取消；敏感扫描降低 import 路径误报，CLI warning 按 actionable 与 verbose-only 分级。这些改动不扩大报告 schema、不削弱引用信任门禁、不自动抬高 auto 页数或未知 provider 能力，也未改变 `api:spi@v2` 与 `api:session@v2`。后续如需真实 provider 预算恢复率/质量/成本基准、复合规模评分或多语言本地化完善，将另立变更。

[本节为总结性内容，无需列出具体文件来源]

## 附录
- 版本与发布状态：当前源码版本为 0.1.8，已随 ADR-022/023/024 发布到 mooncakes；registry checksum 与安装验证见操作与发布文档。
- 验收清单：whitebox 测试锁住字段表与 schema/解析器一致性；规范化边界/幂等、语言安全化、诊断内容无关与端到端定向修复回归；预算新值、Flow/Api 下限、citation leak 聚合、失败隔离、import/test 路径误报、warning 分级与 verbose 门控均已覆盖；全仓 `moon run scripts/gate.mbtx` PASS。
- 决策范围：ADR-026 明确不修改 `product-spec.md` / `system-architecture.md` 规范条款，不提高 auto 10/18/25 与硬上限 30，不做未知 provider 能力探测，不改 report JSON schema 与覆盖率分母，不弱化 `citation_id_leaked` 信任门禁。

**章节来源**
- [operations-and-release.md:123](file://docs/operations-and-release.md#L123)
- [project-status.md:7-8](file://docs/project-status.md#L7-L8)
- [README.md:9](file://README.md#L9)
- [AGENTS.md:45](file://AGENTS.md#L45)
- [decisions.md:743-775](file://docs/decisions.md#L743-L775)