# Review: M1-core-context-001
- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（工作区变更 13 文件全部落在 paths_write 白名单内；无越界）
- 构建与测试: PASS（gate.mbtx → [GATE] PASS；moon check -d → 0 error 0 warning；moon test → 33/33 passed；audit_deps → violations=0）

## 发现
| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | src/core/context/evidence_table.mbt:73-74 | `EvidenceItem::make` 对空 text 校验返回 `Err(MissingEvidenceId)`，与缺失 evidence_id 使用同一错误变体，调用方无法区分两类失败。error.mbt 现有 8 个变体均无对应语义，但返回值本身合法（函数签名未承诺区分）。 | 无直接违反，但降低错误诊断信噪比 | 若后续迭代可考虑新增 `MissingText` 变体或让 `MissingEvidenceId` 的 message 含额外诊断信息（例如复用 MissingEvidenceId 但在 message 中标注 "evidence_id or text missing"） |
| minor | src/core/context/prompt.mbt:124 | `validate_param_value` 的 `javascript:` 检测使用大小写敏感的 `String::contains`，而同一包 safety.mbt 的 `contains_javascript_uri` 为 case-insensitive。攻击者可通过 `JaVaScRiPt:alert(1)` 绕过 prompt 参数校验，但证据安全探针不会放过（因 content 最终会进入 probe_item）。策略不一致，防御纵深存在空窗。 | 无直接违反红线，但 §13-2（evidence_id 白名单与对抗性矩阵）的防御粒度应统一 | 将 `validate_param_value` 的 `contains("javascript:")` 替换为与 safety.mbt 相同的 case-insensitive 检测；或直接复用 `safety::contains_javascript_uri` |
| info | src/core/context/context_test.mbt:182,571,620 | 测试 fixture 中 RepoPath::parse 失败时使用 `abort("bad test fixture")`。按红线规则 abort 仅允许在测试或不可达分支——此处符合，但与源码"零 panic/abort"风格不一致。 | 无违反，仅供信息 | 可选：统一改为 `assert_true(false, msg="fixture broken")` 风格以保持全包"无 abort"的视觉一致性 |

## 七项红线探针逐项结论

1. **abort/panic 位置**：核心源码（error.mbt、evidence_table.mbt、safety.mbt、selector.mbt、context_pack.mbt、prompt.mbt、hash.mbt、reporting_adapter.mbt）零 panic/abort。`context_test.mbt` 有 3 处 abort 仅用于 fixture 构造失败终止——属于红线允许范围。全部预期失败路径返回 `Result[_, ContextError]`，无 `try!` 或隐式 panic。✅
2. **模块级可变状态/全局单例**：无。所有结构体（EvidenceItem、EvidenceTable、ContextPack、SelectorPolicy、VersionedPrompt）均为值类型且不可变；包内无 `var`、`ref` 或模块级可变变量；`DEFAULT_*` 常量为只读 `String`。✅
3. **凭据进入 URL/日志/缓存**：包内完全不处理凭据、API key、token 或 proxy 配置；无 URL 拼接或日志输出函数；ContextPack::to_text 仅序列化 evidence_id + score + kind + text 四段。✅
4. **公共 .mbti 泄漏 Port/provider/实验 runtime**：pkg.generated.mbti 仅暴露 ContextError（8 variants）、EvidenceKind（3 variants）、EvidenceItem、EvidenceTable、SelectorPolicy、VersionedPrompt、ContextPack 六个结构体及其构造器/getter，两个安全探针函数，一个选择器函数，哈希函数集。无 Port/SPI/trait 定义，无具体 provider 类型泄漏。✅
5. **关键事件丢失**：本包为纯数据转换层，不产生事件或 sink，不适用。N/A
6. **警告被忽略/压制**：`moon check -d` 实测 0 error 0 warning。全部 .mbt 文件通过格式检查（gate fmt --check PASS）。✅
7. **Recording/Replay 严格性**：本包不涉及 Recording/Replay 机制，不适用。N/A

## 测试期望变更审计

本包为全新新增（paths_write 允许 `src/core/context/**`），git diff 在该路径下无任何既有文件修改或删除。diff 中 `docs/tasks/M1-core-context-001/checklist.md` 与 `report.md` 同为新填执行文档，不涉及修改/删除既有测试断言或夹具期望。无"改测试掩盖缺陷"风险。

## 架构 §13 检查清单（core zone 必查）

| §13 编号 | 检查项 | 结论 |
|---|---|---|
| §13-2 | 是否允许模型绕开 evidence_id 直接制造路径、行号、HTML、链接或 Mermaid 指令 | PASS — EvidenceTable::filter_by_whitelist 强制白名单过滤；safety::probe_item 拦截 javascript:/script/.moonwiki.toml/受限 Mermaid；context_pack 只引用 evidence_id，to_text 不暴露真实路径文本 |
| §13-3 | 是否任何模型/embedding 尝试未经预算预留 | N/A — 本包纯函数，不调用模型/embedding；选择器字符预算（DEFAULT_PAGE_CHAR_BUDGET=8000）由调用方注入 |
| §13-4 | 是否用 Git diff 或 commit 代替 manifest/fingerprint 做最终正确性判断 | N/A — 本包为数据转换层，不涉及增量正确性判断 |
| §13-5 | 是否可能让 preserved、pending、placeholder 或失败页永久跳过 | N/A — 本包不涉及页面生命周期管理 |
| §13-8 | 是否新增并非产品所需的公共 Port、全局状态、隐式环境开关或通用插件体系 | PASS — 无 Port/SPI/trait；无全局可变状态；无环境开关；全部为值类型纯函数 |
| §13-12 | 是否更新契约版本、追踪矩阵和实测证据 | PASS — 新增契约 core:context@v1；pkg.generated.mbti 由 moon info 自动生成；checklist.md 全部勾选；report.md 含实测命令与偏差声明；本包为新增，删除行=0 |

## 总结

`core:context@v1` 包交付质量扎实——职责边界清晰、纯函数无副作用、安全探针四层覆盖（javascript/script/config path/受限 Mermaid）、证据白名单强制注入、prompt 哈希隔离真实路径、全部预期失败走 Result。架构红线无违反，依赖方向纯净，测试 33/33 覆盖全部公开函数与不变量。发现的 3 项 minor 均为错误分类粒度与防御纵深一致性建议，不影响交付质量。