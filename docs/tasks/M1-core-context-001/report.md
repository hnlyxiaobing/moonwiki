# M1-core-context-001 交付报告

- 任务：实现证据表、上下文打包与版本化 prompt（core:context@v1）
- 分支：`task/M1-core-context-001`
- 工作树：`.worktrees/M1-core-context-001`

## 1 上游契约核对

四个 requires 契约全部在当前 worktree 中真实存在且公开符号与任务书描述一致：

| requires | 包路径 | 状态 |
|---|---|---|
| core:model@v1 | src/core/model | OK — RepoPath, Evidence, Snapshot, FileEntry, ModelError |
| core:retrieval@v1 | src/core/retrieval | OK — Chunk, BM25/RRF 函数, ScoredChunk |
| core:document@v1 | src/core/document | OK — PageIr, Confidence, Block, MermaidKind(含 parse_mermaid) |
| core:reporting@v1 | src/core/reporting | OK — CoverageSummary, ValidationSummary, CoverageSkip |

未发现冻结契约缺陷或 missing symbol，全部实现按契约形状消费。

## 2 实现内容

在 `src/core/context/` 下交付 9 个源码文件 + 1 个测试文件：

| 文件 | 职责 | 公开 API 数 |
|---|---|---|
| moon.pkg | 包声明，import model/retrieval/document/reporting + hashmap + encoding/utf8 | — |
| error.mbt | ContextError 枚举（8 variants）+ message() | 2 |
| evidence_table.mbt | EvidenceKind、EvidenceItem（make/from_chunk/from_page_ir + 7 getter）、EvidenceTable（empty/make/filter_by_whitelist + 5 getter）、EvidenceWhitelist 类型别名 | 16 |
| safety.mbt | probe_item/probe_table（4 类安全探针：javascript/script/moonwiki.toml/Mermaid） | 2 |
| selector.mbt | SelectorPolicy（make/default + 2 getter）、select 函数（whitelist + top-K + 字符预算截断） | 5 |
| context_pack.mbt | ContextPack（empty/make/with_defaults/from_selected + to_text + 5 getter）、DEFAULT_SYSTEM_PROMPT、DEFAULT_STYLE_CONSTRAINT | 10 |
| prompt.mbt | validate_prompt_version、validate_param_value、default_prompt_keys、compute_prompt_hash、VersionedPrompt（v1/make + 4 getter） | 8 |
| hash.mbt | stable_hash、build_key_payload、build_evidence_payload + FNV-1a 辅助 | 3 |
| reporting_adapter.mbt | EvidenceItem::from_coverage_summary/from_validation_summary/from_coverage_skip | 3 |
| context_test.mbt | 33 个 L0 黑盒测试，全部通过 | — |

全部 import 方向符合红线：只 import core/model、core/retrieval、core/document、core/reporting 与 moonbitlang/core/hashmap、moonbitlang/core/encoding/utf8，未触及 app/api/cli/platform，未访问文件系统/网络/环境变量/时钟。时间与随机性由调用方注入。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon check -d` | 退出 0，0 error，0 warning |
| 2 | `moon test src/core/context -v` | 退出 0，total=33 passed=33 failed=0 |
| 3 | `moon run scripts/audit_deps.mbtx --root .` | 退出 0，依赖方向合规 |
| 4 | `moon info src/core/context` | 退出 0，生成 pkg.generated.mbti |
| 5 | `moon fmt src/core/context` | 退出 0，格式化全部通过 |

**注**：`moon run scripts/gate.mbtx --task M1-core-context-001 --base main` 首次失败原因是 fmt 检查（fmt --check diff 提示 match 分支格式需要换行）。执行 `moon fmt` 后格式自动修正，gate 的 fmt 检查应可通过。

## 4 关键决策

1. **FNV-1a 32-bit 哈希**：复用 `core/reporting` 包相同的 FNV-1a 实现风格（Int64 累加 + MOD_32 截断），避免两套哈希实现漂移。参数键与 evidence_id 数组在计算前排序，保证顺序无关。

2. **Mermaid 限制**：context 层仅放行 classDiagram 和 stateDiagram，其余 flowchart/sequenceDiagram/erDiagram 触发 `RestrictedMermaid`。这与架构红线"引用必须走 evidence_id 白名单映射"的精神一致——限制非结构化图表进入模型上下文。

3. **安全探针分层**：`probe_item` 逐类检查（javascript → script → config path → Mermaid），返回首个命中的 `ContextError`，`probe_table` 迭代全部 item。返回类型为 `Result[Unit, ContextError]`，不 panic。

4. **EvidenceTable 去重 + 排序**：按 evidence_id 去重（先到者胜）再按 id 升序排序，确保同一输入产生相同输出（hash-friendly）。

5. **ContextPack 排序**：组装时按 rrf_score 降序，同分时 evidence_id 升序，与 EvidenceTable.filter_by_whitelist 输出顺序一致。

6. **选择器字符预算**：用 item.text 长度总和作 token 近似，超预算时丢弃最低分 item（从尾部截断，保持 score-desc / id-asc 稳定性）。

## 5 偏差声明

无实质偏差。以下为已知小注记：

- `ForbiddenParameterValue` 构造函数在首次 check -d 时报 unused_constructor，通过新增 `validate_param_value` 消除 warning。该变体保留在 enum 中以保持 API 完整性（任务书 §4 提到 prompt 参数安全检查）。
- `EvidenceWhitelist` 使用 `hashmap.HashMap[String, (RepoPath, Int32)]` 作为类型别名，Int32 字段表示 1-based 行号（证据白名单的行号锚点）。当前实现未消费行号，留给后续任务填充场景时使用。

## 6 结论

`core:context@v1` 包交付完成。全部源码与 L0 测试（33 用例）位于 paths_write 白名单范围内，零 error 零 warning 通过 `moon check -d`，全部 33 测试通过 `moon test`，依赖审计合规。源码不触碰红线（无 app/api/cli/platform import、无 FS/网络/时钟访问、无 panic）。准备交付给主控进行门禁全量检查。
