# MoonWiki 产物与 Schema 契约（ADR-070）

本文件记录 M2-3 输出格式与 schema 契约收敛决策：明确外部交付物、内部确定性格式与第三方集成接口的边界、版本/兼容规则和验证方式。机器可读最小字段契约见 [schemas/artifacts.schema.json](schemas/artifacts.schema.json)；精确行为仍以源码与测试为准。

## 1. 结论

**保留当前内部确定性 JSON/JSONL 格式，同时收敛外部产物的公开契约**（方案 A+B 的最小实施：外部契约文档 + JSON Schema；不实施方案 D 双写导出）：

- 外部/半外部产物（用户提交/评审/CI/第三方读取）公开字段契约与 schema 版本：`wiki/**/*.md`、`wiki/report.json`、`wiki/coverage.json`、`.moonwiki/scope.json`、`.moonwiki/index/chunks.jsonl`、`.moonwiki/index/manifest.json`、`.moonwiki/ir/**/*.json`（PageIr schema v1）。
- 内部确定性状态/索引继续使用 JSON/JSONL 私有物理格式，但明确边界、版本与不兼容升级规则：`.moonwiki/state.json`（schema_version 1）、`.moonwiki/index/bm25/{manifest.json,docs.jsonl,postings.jsonl}`（format_version 1、`schema_version` 1、`content_digest`）、OS 缓存目录的模型/确定性缓存（schema_version 1）。
- 本次不改变任何现有产物的字节、`content_digest`、`report_hash`、PageJson 协议 token、state v1 与可信配置六键；不引入运行时依赖。
- 新增公开字段契约测试（`src/core/reporting`、`src/core/retrieval`、`src/api/session`）与 JSON Schema 文件；对外兼容规则为 schema v1 内 additive 字段可接受（消费者应忽略未知字段），必需字段/语义的破坏性变更升级 schema 版本（BM25 物理格式升级 `format_version`），旧版本读取器对不支持版本给出确定性错误/重建指引。

## 2. 候选方案对比与依据

| 方案 | 效率 | 质量/正确性 | 复杂度/维护性 | 用户体验 | 安全/信任 | 结论 |
|---|---|---|---|---|---|---|
| A：保留内部确定性 JSON/JSONL，公开 schema/版本/校验与内外边界 | 现有预构建 BM25 与 JSON 直接读写无额外转换；400 混合文件 index rebuild 0.9–1.1s（G-BULK）、3,005 文件预构建搜索 239ms；state 直接按文件原子发布 | 确定性排序、无时间戳/随机；`content_digest`/`report_hash` 字节稳定；state v1 可审计、发布事务 last-terminal marker | 零新依赖、单二进制三平台；已有解析器/测试/格式不迁移 | Git diff 可读、CI 可直接 `mw validate --strict`/JSON 读取、无需额外工具 | 凭据不进入状态/缓存；无隐式外部服务/库 | **采纳（内部边界 + 公开契约文档）** |
| B：外部交付物统一标准 JSON Schema/标准格式，内部保留确定性格式 | 与 A 相同（不迁移内部）；外部 JSON 仍保持 v1 字节 | 公开字段 schema 化，契约测试可机器校验 | 增加 schema 文档与契约测试，无运行时依赖 | 与 A 相同，且第三方有机器可读契约 | 不新增依赖/服务 | **采纳（与 A 合并为本次最小实施）** |
| C：用 SQLite/外部检索库替换内部 BM25/IR/state | 需证明收益：现有 BM25 在离线基准与 qrels R@10 83.33%（path-code 加权后）无显著瓶颈；SQLite 引入 C 依赖/跨平台打包，需重写增量与原子发布 | 破坏字节确定性/`content_digest`/`report_hash`/现有测试，需状态迁移与兼容读取；发布事务/可审计性需重做 | 依赖数量与构建复杂度上升，偏离单二进制三平台与零运行时依赖约束 | 用户可能需迁移旧 state/index；调试工具更标准但引入版本/锁/并发语义 | 新增本地文件锁/扩展攻击面与跨平台失败模式，凭据边界需重审 | **否决**（无实测收益支持，成本/风险高；如未来替换须另立 ADR、先测基准/迁移/回滚，本次不改默认产物） |
| D：增加 `--format`/schema 导出而非改内部存储（可叠加 A/B） | 导出按需产生标准格式副本，额外 IO 但不变默认；当前无验收需求与基准 | 可复用已公开 JSON 契约，但需维护第二写路径/等价格式测试 | 增加 CLI/文档/测试表面 | 需要标准交换格式的用户可导出，但当前 CLI `--json`/MCP 已提供接口 | 不新增依赖 | **本次不实施**：公开 schema + 现有 JSON/NDJSON/MCP 已覆盖接口；若出现真实第三方消费缺口再 additive 添加，避免无需求双写路径 |

### 否决 SQLite/外部库（方案 C）的具体依据

- **效率**：`benchmarks/performance_baseline.md` 记录离线 `index rebuild` 400 混合文件由 79–81s 降至 0.9–1.1s；3,005 文件大目录离线 generate 19.1s、validate 8.6s、index 4.3s、prebuilt search 239ms；确定性检索 qrels（ADR-055～058）R@10 83.33%，`--embed` 因中文词元竞争/无路径加权等非语义瓶颈保持 No-Go（ADR-049）。没有证据表明 SQLite/FTS 能解决当前主要质量瓶颈，却会重构已验证的确定性索引管道。
- **质量/正确性**：`chunks.jsonl`/`manifest.json` 已承诺 schema v1 additive 兼容；BM25 `content_digest` 与 `report_hash` 不包含时间戳/随机/事件顺序，多个测试锁定字节与哈希（ADR-028/038/068/069）。SQLite 文件字节不稳定且需要 WAL/锁/迁移状态，破坏“确定性产物可审计/可提交”核心契约。
- **复杂度/维护性**：单二进制三平台发布（Windows/Linux x86_64、macOS arm64）与零额外运行时依赖是产品约束；SQLite 引入原生库/构建链与升级兼容面。现有 JSON/JSONL 解析器与顺序序列化代码量小、已有 L0/L1 回归。
- **用户体验**：`wiki/` 中 state/index 建议提交，JSON diff 可评审；SQLite 二进制不适合 Git 评审/合并。CI 直接读取 `wiki/report.json`/`coverage.json` 与 `chunks.jsonl`，无需安装数据库工具。
- **安全/信任**：新增本地数据库/文件锁与扩展面需重新审计凭据/状态/恢复语义；现有格式仅 JSON 文本且凭据边界/owner-only/校验和测试已覆盖。

## 3. 产物边界与版本/兼容规则

| 产物 | 消费者 | 版本字段 | 兼容规则 |
|---|---|---|---|
| `wiki/SUMMARY.md`、`wiki/**/*.md`、`.moonwiki/ir/**/*.json` | 用户/评审/CI/`mw validate --strict` | PageJson `schema_version=1`，协议 token `page-json@1+citation-render@1+structure@2` | 页面 IR 严格解析；未知字段拒绝（`PageJson` 契约）；协议 token 变更需 ADR/迁移门 |
| `wiki/report.json` | CI/用户/第三方 | `schema_version=1` | v1 内 additive 可选字段（如 `editorial_planning`/`generation`/`reasoning_diagnostics`，按既有 ADR 不入 `report_hash`）；必需字段/哈希语义变更升版本 |
| `wiki/coverage.json` | CI/工作区聚合/MCP | `schema_version=1` | v1 内 additive（如 ADR-042 分母字段、scope 摘要）；不得用 `eligible_supported_code` 替代目标分母 |
| `.moonwiki/scope.json` | CI/用户 | `schema_version=1` | v1 内 additive；读取器拒绝不支持版本（现有 `UnsupportedSchemaVersion`） |
| `.moonwiki/index/chunks.jsonl`、`index/manifest.json` | IDE/Agent/MCP/CLI `mw search` | `schema_version=1` | **公共索引契约**：v1 内 additive 字段不破坏旧消费者；必需字段/语义破坏性变更升 major；`content_digest` 与 schema/字节绑定 |
| `.moonwiki/state.json` | MoonWiki 增量更新/恢复 | `schema_version=1` | 可提交确定性状态；v1 内 additive 可选字段（`generator`/`slot_schema_version`/`compact_min_chars`），未知字段容忍；未来版本拒绝并给出重建指引 |
| `.moonwiki/index/bm25/*` | MoonWiki 内部预构建检索 | `format_version=1`、`schema_version=1`、`content_digest` | **私有确定性物理格式**，可演进但须 bump `format_version`；缺失/损坏/不兼容回退内存重建并告警；第三方不应依赖内部布局 |
| OS 缓存（模型/确定性） | MoonWiki 内部 | `schema_version=1` | 损坏/不兼容按 miss + 固定 warning，不执行缓存内容；凭据不入缓存 |

验证：`docs/schemas/artifacts.schema.json` 给出公开 JSON/JSONL 的最小必需字段与版本常量（schema v1 内允许额外字段）；契约测试在 `src/core/reporting/artifact_contract_test.mbt`、`src/core/retrieval/artifact_contract_test.mbt`、`src/api/session/artifact_contract_test.mbt` 对序列化器输出做纯函数字段/类型/排序/哈希不变校验；渲染产物由 `mw validate --strict` 与既有页面契约/引用审计门禁验证。本次契约测试不改变任何 serializer 输出字节。
