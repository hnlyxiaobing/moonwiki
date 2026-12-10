# M1-core-retrieval-002 交付报告

## 1 基本信息

| 项 | 值 |
|---|---|
| 任务 | M1-core-retrieval-002（BM25 索引与 RRF 融合，冻结 `core:retrieval@v1`） |
| 区域 / 包 | `zone: core` / `src/core/retrieval` |
| 工作树 | `d:\MoonBit\moonwiki\.worktrees\M1-core-retrieval-002` |
| 分支 | `task/M1-core-retrieval-002` |
| 基线 | `main = a3ee86c`（含 `M1-core-retrieval-001` 合并提交） |
| 实现提交 | `97630b8c5fd9e11f345cca8e5be4ff6e96988244` |
| 契约声明 | `provides: core:retrieval@v1`（本次冻结） |

## 2 上游契约与 001 核对

- `requires: core:model@v1`：`src/core/model` 已在 `main` 冻结，`pkg.generated.mbti` 导出 `RepoPath`、`FileEntry`、`FileKind`、`ModelError`，与 001 报告及实现一致，未触发 ICR。
- `depends_on: M1-core-retrieval-001`：`main` 已包含该任务全部交付（`chunk.mbt`、`chunk_split.mbt`、`token.mbt`、`errors.mbt`、测试与 `.mbti`），基线 `.mbti` 的公开符号与源码一致。
- 本任务只做 additive 变更：001 既有公开符号全部保留，`.mbti` 相对基线删除行为 0；新增符号见第 3 节。

## 3 交付物

| 文件 | 说明 |
|---|---|
| `src/core/retrieval/bm25.mbt` | `Bm25Params`、`TermFrequency`、`ChunkEntry`、`Bm25Index`、`ScoredChunk`、`build_index`、`build_index_with_policy`、`search` |
| `src/core/retrieval/rrf.mbt` | `FusedResult`、`fuse`、`fuse_default`、`DEFAULT_RRF_K = 60` |
| `src/core/retrieval/bm25_test.mbt` | BM25 参数、索引构建、评分、排序、边界黑盒 L0（30 条） |
| `src/core/retrieval/rrf_test.mbt` | RRF 融合、`k`、重复 id、确定性黑盒 L0（11 条） |
| `src/core/retrieval/chunk.mbt` | 新增 `Chunk::make_checked` 与物理行数交叉校验；`Chunk::make` 文档明确“仅校验区间形态” |
| `src/core/retrieval/chunk_split.mbt` | `chunk_file` 改用 `make_checked`；heading 跳过 fenced code block，支持 0–3 个前导空格 |
| `src/core/retrieval/errors.mbt` | 新增 `InvalidBm25Params`、`InconsistentChunkText` 及稳定诊断 |
| `src/core/retrieval/chunk_test.mbt` | 新增 7 条 L0（`make_checked` 5 条、fenced/缩进 heading 2 条） |
| `src/core/retrieval/token_test.mbt` | 新增 1 条 ASCII-only 折叠 L0 |
| `src/core/retrieval/fixtures_test.mbt` | 新增 BM25/RRF/`make_checked` 测试夹具（仅 `*_test.mbt`，不进库） |
| `src/core/retrieval/moon.pkg` | 追加标准库 `hashmap`、`math`、`double` import（未改 `moon.mod`） |
| `src/core/retrieval/pkg.generated.mbti` | `moon info` 生成，与源码同一提交，未手工编辑 |

## 4 验收命令与结果

| 命令 | 退出码 | 结果 |
|---|---|---|
| `moon fmt --check` | 0 | 通过（先执行 `moon fmt`） |
| `moon check -d` | 0 | 零错误零警告 |
| `moon test src/core/retrieval -v` | 0 | `Total tests: 111, passed: 111, failed: 0`（001 的 61 + 新增 50） |
| `moon test` | 0 | `Total tests: 421, passed: 421, failed: 0` |
| `moon info` | 0 | 生成 `pkg.generated.mbti`；相对 `main` 的 `.mbti` 删除行 = 0 |
| `moon run scripts/audit_deps.mbtx --root .` | 0 | `audit: packages=6 violations=0`；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval` |
| `moon run scripts/gate.mbtx --task M1-core-retrieval-002 --base main` | 0 | `[PASS] fmt --check`、`check --deny-warn`、`test`、`dependency audit`、`whitelist audit`；`[GATE] PASS` |
| `git diff --name-only main..HEAD` | 0 | 12 个源码/测试文件 + 3 个任务文档，全部匹配 `paths_write` |

## 5 契约不变量覆盖

- BM25 IDF 随文档频率单调：`search inverse document frequency is monotone in document frequency`；同时断言 `document_frequency("rare")=1`、`document_frequency("common")=3`。
- TF 饱和：`search ranks higher term frequency first`、`search term frequency gains saturate`（`b=0` 消除长度影响，tf=3 相对 tf=2 的增量小于 tf=2 相对 tf=1）。
- `b` 控制长度归一：`search b zero disables document length normalisation`、`search b one favours shorter documents`。
- `k1` 边界：`search with k1 zero ignores term frequency`（tf=1 与 tf=3 同分）；正值见参数默认与 TF 饱和用例。
- 同分按 `id` 字典序：`search breaks score ties by id ascending`（短 id 在前，使用 `String::lexical_compare`）。
- 空索引 / 空查询 / 全未命中：`search on an empty index returns nothing`、`search with an empty query returns nothing`、`search with all query terms missing returns nothing`、`search with a non-positive limit returns nothing`。
- RRF 两列表顺序：`fuse two rankings orders by summed reciprocal rank`；单列表退化：`fuse single ranking preserves its order`。
- `k` 生效：`fuse k parameter changes scores but not single-list order`（`k=0` 得 1.0，`k=60` 得 1/61）；默认常量：`fuse default k equals the documented constant`。
- 重复 id：列表内首现计分 `fuse duplicate ids inside one list keep the first rank`；跨列表求和 `fuse sums the same id across lists`。
- 融合确定性：`fuse is deterministic`（两次结果 `Eq`）；索引确定性：`build index is deterministic`。
- schema v1 对齐：`build index stores schema v1 chunk records`、`search result chunks keep schema v1 identities`（`schema_version=1`、`id=path#Lstart-Lend`、行区间、kind、text）。
- 索引结构与统计：`build index records sorted term frequencies`、`build index document frequencies count chunks not occurrences`、`build index total and average token counts`、`build index de-duplicates ids keeping the first occurrence`、`build index sorts entries by id regardless of input order`。

## 6 001 G3 三项 minor 处置

1. `Chunk::make` 未用 `text` 交叉校验行范围
   - 新增纯函数 `Chunk::make_checked`：要求 `text` 物理行数恰好等于 `end_line - start_line + 1`（空串计一行），不一致返回 `InconsistentChunkText`。
   - `chunk_file` 改用 `make_checked`，因此包内产出的每个 chunk 都满足“文本行数与 1-based 闭区间一致”。
   - `Chunk::make` 保持 001 的“只校验区间形态”语义并在文档中显式声明；原因是 001 既有黑盒用例 `chunk make derives id and schema version` 以 42–78 区间配单行文本构造元数据块，若把 `make` 改严将迫使修改既有断言，违反“不得削弱或删除既有测试断言”。严格路径由 additive 的 `make_checked` 承担。
   - L0：`chunk make_checked accepts matching text lines`、`chunk make_checked treats empty text as one blank line`、`chunk make_checked rejects too few text lines`、`chunk make_checked rejects too many text lines`、`chunk make_checked propagates range errors`。

2. 大小写折叠仅 ASCII
   - 契约口径已固化：`TokenPolicy` / `tokenize` 文档明确只折叠 ASCII `A–Z`，非 ASCII 字母原样保留；本包不引入外部 Unicode 大小写表。
   - L0：`tokenize folds ASCII uppercase only` 断言 `CAFÉ -> cafÉ`。

3. heading 仅识别列首 ATX 且不跳过 fenced code block
   - `heading_paths` 现按 CommonMark 围栏规则跟踪反引号/波浪线 code fence，围栏内 `# ...` 不再进入 `heading_path`；同时支持 0–3 个前导空格的 ATX。
   - Setext 标题仍在 v1 范围之外，已在函数文档声明。
   - L0：`chunk_file ignores headings inside fenced code blocks`、`chunk_file recognises up to three leading spaces before ATX`。

## 7 关键设计与决策

- BM25 参数：`k1 = 1.2`、`b = 0.75`（公开常量，`Bm25Params::default`）；`k1` 必须有限且 `>= 0`，`b` 必须有限且在 `[0,1]`，非法值返回 `InvalidBm25Params`。
- IDF：`ln(1 + (N - df + 0.5) / (df + 0.5))`；TF 与长度归一使用标准 Okapi 公式，`k1 = 0` 时分数退化为 IDF、与词频无关。
- 索引键：`Bm25Index` 按 chunk `id` 去重（输入顺序首现优先）并升序保存；词频表与全局文档频率表按 term 升序保存，保证同一输入构造出 `Eq` 相等的索引。
- 排序口径：任务要求的“字典序”使用 `String::lexical_compare`；未使用 `String::compare`，因为后者是 shortlex（先长度后字符），会把 `beta` 排在 `alpha` 前，与字典序契约不符。
- 查询：`search` 接受已分词的 `Array[Token]`，同一 token 出现多次按次数累加；调用方应与建索引使用同一 `TokenPolicy`（`build_index` 使用文档化的 `TokenPolicy::default()`，显式策略用 `build_index_with_policy`）。
- RRF：`fuse(rankings, k)` 对每个 id 累加 `1/(k+rank)`；列表内重复 id 只取首次出现的 rank，跨列表累加；负 `k` 夹到 0；`DEFAULT_RRF_K = 60`，`fuse_default` 为其等价入口。
- 索引只存在于内存：不写盘、不做 embedding/向量计算，向量排名只作为 `fuse` 的纯数据输入。

## 8 偏差与限制（已声明）

1. Setext 标题（`Title` + `===`/`---`）不在 v1 heading 契约内；`heading_paths` 文档已声明，行为确定（不识别）。
2. `Chunk::make` 仍不检查 `text` 行数；严格校验由 `Chunk::make_checked` 提供，包内 `chunk_file` 已使用严格路径。此拆分是为了同时满足 001 既有测试契约与新增一致性不变量。
3. 分词的非 ASCII 字母判定沿用 001 的“显式标点/符号区块排除”启发式，本任务未改其语义。
4. `fuse` 的 `k` 为 `Int32`，负值确定为 0；重复 id 的规则为“列表内首现计分”，均在文档中显式声明。
5. 本任务不持久化索引、不实现 embedding，也不对性能/覆盖率作任何未实测声明。

除上述声明外无其他偏差；源码与报告中无未完成实现或未声明项。

## 9 G1 自检与提交

| 项 | 结果 |
|---|---|
| worktree 隔离 | `[INFO] isolation: worktree (D:/MoonBit/moonwiki/.git/worktrees/M1-core-retrieval-002)` |
| `moon check -d` | 0 错误 0 警告 |
| `moon test src/core/retrieval` | 111/111 通过 |
| 全量测试 | 421/421 通过 |
| `[GATE] PASS` | 是（fmt / check / test / dependency audit / whitelist audit） |
| `.mbti` 删除行 | 0（相对 `main`） |

| 提交 | 内容 |
|---|---|
| `97630b8c5fd9e11f345cca8e5be4ff6e96988244` | BM25/RRF 源码与测试、001 minor 修复、`moon.pkg`、`pkg.generated.mbti` |
| `2491fab1b6ca06ed2fef0ad7f9135fe33f0be7ec` | `task.md §7`、`checklist.md`、`report.md` |
| 本行所在的文档修订提交 | 在报告表格中补记文档提交 hash，不改变任何源码或验收结论 |

分支保持在 `task/M1-core-retrieval-002`，未合并、未更新 `INDEX.md` 或任务状态，交回主控处理。
