# Review: M1-core-retrieval-002

- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（越界文件：无。`git diff --name-only main..HEAD` 共 15 个文件，全部落在 `paths_write`：`src/core/retrieval/**` 12 个 + `docs/tasks/M1-core-retrieval-002/{task,checklist,report}.md` 3 个）
- 构建与测试: PASS（worktree `d:\MoonBit\moonwiki\.worktrees\M1-core-retrieval-002`，branch `task/M1-core-retrieval-002`，`main=a3ee86c`，`merge-base=a3ee86c`；gate `[GATE] PASS`，`moon check -d` 退出 0，`moon test src/core/retrieval` 111/111，全量 421/421）

## 复跑证据（G1 可复现）

| 命令（cwd = worktree 绝对路径） | 退出码 | 结果 |
|---|---|---|
| `moon run scripts/gate.mbtx --task M1-core-retrieval-002 --base main` | 0 | `[INFO] isolation: worktree (.../M1-core-retrieval-002)`；`[PASS] fmt --check`、`check --deny-warn`、`test`、`dependency audit`、`whitelist audit (15 changed files, all within paths_write)`；`[GATE] PASS` |
| `moon check -d` | 0 | `Finished. moon: no work to do`，无 warning/error |
| `moon test src/core/retrieval` | 0 | `Total tests: 111, passed: 111, failed: 0`（001 的 61 + 新增 50） |
| gate 内 `moon test` | 0 | `total=421 passed=421 failed=0` |
| `moon info` + `git diff` 校验 | 0 | 重新生成后 `pkg.generated.mbti` 与提交内容无差异（校验后已还原，工作树 `git status --porcelain` 为空） |
| `git diff --numstat main..HEAD -- '*_test.mbt'` | 0 | 新增测试文件与追加块均为 `N 0`，测试文件删除行 = 0 |
| `git diff main..HEAD -- src/core/retrieval/pkg.generated.mbti` | 0 | 删除行 = 0（只增不改） |

执行者 `report.md` 第 4/9 节的 G1 数字与本复跑一致，可复现。

## 数学与确定性核对（BM25 / RRF）

- IDF：`ln(1 + (N - df + 0.5) / (df + 0.5))`，对 `df` 严格单调递减；`rare(df=1) > common(df=3)` 的 L0 断言成立（[bm25.mbt:391-395](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/bm25.mbt#L391-L395)）。
- TF 饱和与长度归一：分母为 `tf + k1 * (1 - b + b * len / avg_len)`，分子为 `idf * tf * (k1 + 1)`，为标准 Okapi BM25；`k1 = 0` 时分母退化为 `tf`、分数退化为 IDF，与文档和 L0 一致。
- 除零不可达：`avg_len = 0` 仅当索引内所有 chunk 的 token 数为 0，此时 `document_frequencies` 必为空，任何查询词在进入评分前就 `continue`，不会执行除法（[bm25.mbt:383-410](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/bm25.mbt#L383-L410)）。
- 排序确定性：同分按 `id` 升序，比较器统一使用 `String::lexical_compare`；已核对 MoonBit 标准库 `builtin/string.mbt:838-870` 明确其为逐 UTF-16 code unit 的字典序（不同于 `Compare` 的 shortlex），实现与契约一致（[bm25.mbt:422-430](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/bm25.mbt#L422-L430)）。
- 索引确定性：chunk 按 `id` 去重（首现优先）后排序，term frequency 与 document frequency 均排序后存储，`Eq` 可复现；`build index is deterministic` 断言成立。
- RRF：贡献为 `1 / (k + rank)`，列表内重复 id 只取首现 rank，跨列表求和，负 `k` 夹到 0，结果按 score 降序、同分 id 字典序；`k=0` 时为纯 reciprocal rank；默认 `DEFAULT_RRF_K = 60`（[rrf.mbt:42-75](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/rrf.mbt#L42-L75)）。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | [bm25.mbt:162-166](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/bm25.mbt#L162-L166) | 新增公开访问器 `Bm25Index::params()` 没有直接 L0 断言（测试中 `\.params\(` 出现 0 次），仅被 `search` 间接使用。任务书 §4.8/验收 §5.4 要求“全部新增公开类型/函数”有 L0 用例。 | §13-12 | 在 `build index ...` 或 `build index is deterministic` 用例中补一条 `index.params() == params` 断言。 |
| minor | [chunk_split.mbt:237-259](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/chunk_split.mbt#L237-L259) | `fence_run` 把所有“3 个以上反引号开头”的行都视为围栏起点，未执行 CommonMark “反引号围栏的 info string 不得包含反引号”规则。例如行 ```` ``` `x` ```` 会被误当作开启围栏，导致其后真实 ATX 标题被抑制、`heading_path` 偏差；同时缺少波浪线围栏与“关闭围栏长度必须不小于开启长度”的 L0。 | §13-12 | 对反引号围栏，若 run 之后出现反引号则不视为围栏；补 `~~~` 与关闭围栏长度不足的 L0 用例，或在 v1 文档中显式声明该边界不在范围内。 |
| minor | [bm25_test.mbt:70-81](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/bm25_test.mbt#L70-L81) | “索引记录与产品规格 §8.4 对齐”的用例只断言了 `schema_version`/`id`/`path`/`text`/`kind`，未直接断言 `language`/`heading_path`/`content_hash`；`search result chunks keep schema v1 identities` 只补了行区间。由于索引按值保存 001 的 `Chunk` 且 001 用例已覆盖这些字段，实际风险低，但“每条不变量有对应 L0”仍不完整。 | §13-12 | 在该用例中补 `language`、`heading_path`、`content_hash` 断言，使 §8.4 字段对齐有直接证据。 |

无 blocker、无 major。

## zone 映射核对（core：§13-2/3/4/5/8，全部：§13-12）

- §13-2（模型绕过 `evidence_id` 造路径/行号/HTML/链接）：不适用。本包无模型、无 `Evidence`、无渲染；`Chunk.id` 由调用方注入的 `RepoPath` 与闭区间确定性派生，模型不参与。
- §13-3（模型/embedding 尝试未经预算预留）：不适用。本包无模型/embedding 调用，向量排名仅作为 `fuse` 的纯数据入参。
- §13-4（用 Git diff/commit 代替 manifest/fingerprint）：不适用。本包无增量判定，输入由调用方完整注入。
- §13-5（preserved/pending/placeholder/失败页永久跳过）：PASS。`chunk_file` 对每一行恰好归属一个 chunk，单行超限独占一块而非丢弃；`build_index`/`search` 只过滤“不含查询词”的 chunk，属检索语义而非状态跳过；无页面状态机。
- §13-8（新增非产品所需公共 Port/全局状态/隐式环境开关/插件体系）：PASS。`.mbti` 仅新增数据模型与纯函数，无第 5 类 Port、无 provider、无 experimental runtime；源码无模块级 `let`/`let mut`，全部 `let mut` 为函数内局部变量；`k1`/`b`/`k`/`TokenPolicy` 均为显式入参，默认值为编译期常量，不读环境变量/时钟/随机源。
- §13-12（契约版本、追踪矩阵、实测证据）：PASS。`provides: core:retrieval@v1` 已由本任务声明；`pkg.generated.mbti` 与源码同一提交（`97630b8`）且复核无差异，相对 `main` 删除行 = 0；`report.md`/`checklist.md` 记录实测命令与用例数。`INDEX.md` 未更新属任务书授权（由主控在合并时登记契约），非缺陷。

## 依赖方向与测试核对

- 依赖方向：`src/core/retrieval/moon.pkg` 仅新增标准库 `double`/`hashmap`/`math`（既有 `encoding/utf8`、`core/model` 不变），不含 `app`/`api`/`cli`/`platform`/`eval`；gate `dependency audit` 通过。源码无 `@fs`/`@env`/`@time`/随机源访问。PASS。
- 测试：新增 50 条黑盒 L0（bm25 30 + rrf 12 + chunk 7 + token 1），全部使用 `@retrieval.`/`@model.` 限定；覆盖 BM25 参数/索引/评分/排序/边界、RRF 多列表/`k`/重复 id/确定性、`make_checked`、fenced heading、ASCII-only 折叠。期望失败均走 `Result` + `match`，未对错误路径使用 panic/assert。PASS。
- 占位实现：变更源码与文档无 `TODO`/`FIXME`/`placeholder`/`待补/占位`（仅 task.md 验收条款中出现这些词）；`report.md` §8 已声明 Setext、`Chunk::make` 宽松语义、Unicode 分词启发式等偏差。PASS。

## 001 三项 minor 处置复核

1. `Chunk` 行区间与 `text` 交叉校验：新增 `Chunk::make_checked`（[chunk.mbt:143-173](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/chunk.mbt#L143-L173)），`chunk_file` 已改用（[chunk_split.mbt:123-135](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/chunk_split.mbt#L123-L135)），并补 5 条 L0。`Chunk::make` 保持“仅校验区间形态”，文档显式声明严格路径由 `make_checked` 承担——这正是 001 review 给出的可接受选项之一。PASS（已声明偏差）。
2. ASCII-only 大小写折叠：`token.mbt` 文档在 `main`（001 基线）中已明确“只折叠 ASCII `A–Z`，非 ASCII 原样保留”（[token.mbt:41-43](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/token.mbt#L41-L43)），本任务补 `CAFÉ -> cafÉ` L0 固化口径。本任务 diff 未修改 `token.mbt`，`report.md` §6.2 的“文档固化”措辞指既有文档口径，内容属实。PASS。
3. heading fenced code block：`heading_paths` 按反引号/波浪线围栏跳过围栏内 `# ...`，并支持 0–3 个前导空格的 ATX（[chunk_split.mbt:274-330](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/chunk_split.mbt#L274-L330)），补 2 条 L0。PASS；反引号 info string 边界见上文 minor。

## 测试期望变更审计（第 8 步）

PASS。`git diff --numstat main..HEAD` 显示所有 `*_test.mbt` 删除行均为 0：`bm25_test.mbt 437/0`、`rrf_test.mbt 99/0`、`chunk_test.mbt 138/0`、`token_test.mbt 9/0`、`fixtures_test.mbt 92/0`。仅 `chunk_split.mbt` 有 18 行删除，属内部实现重构（`parse_heading`/`heading_paths`/`chunk_file` 改用严格构造器），不是测试断言；`task.md` 的 7/7 行变更全部位于 §7 执行记录模板内。未发现修改或删除既有测试断言/夹具期望以掩盖缺陷。

## 七项红线探针（逐项结论）

1. `abort`/panic 位置：生产源码无 `abort`/`panic`/`try!`；`abort` 仅出现在 [fixtures_test.mbt:9-130](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-002/src/core/retrieval/fixtures_test.mbt#L9-L130) 的测试夹具不可达分支（字面量夹具校验），且不进库。预期失败全部返回 `RetrievalError`。PASS。
2. 模块级可变状态/全局单例：无。源码无顶层 `let`/`let mut`，所有可变状态均为函数内局部变量；`.mbti` 无全局状态。PASS。
3. 凭据进入 URL/日志/缓存：无网络、无日志、无缓存、无凭据字段；`content_hash` 为调用方注入的不透明字符串，不拼 URL，`Chunk.id` 仅含路径与行号。PASS。
4. 公共 `.mbti` 泄漏第 5 类 Port/provider/实验 runtime：无。`pkg.generated.mbti` 仅含数据模型、纯函数、`@debug.Debug` derive，import 仅 `debug` + `core/model`。PASS。
5. 关键事件丢失（sink 失败是否返回错误）：不适用。本包无事件、进度 sink 或发布事务。
6. 警告忽略/压制：`moon check -d` 退出 0 且无 warning；gate `check --deny-warn` 通过；变更源码无 `#allow`/`#warnings`/suppress 属性。PASS。
7. Recording/Replay 的 miss、重复消费、脚本耗尽：不适用。本包无 Recording/Replay、无文件/网络回放组件。

## 总结

交付严格落在白名单内，G1 门禁、`moon check -d`、retrieval 包 111 个 L0 与全量 421 个测试均可复现；`core:retrieval@v1` 相对 001 基线为纯 additive（`.mbti` 删除行 = 0），BM25/RRF 数学与排序确定性经源码核对正确，未发现 blocker 或 major。三项 minor 为公开访问器测试缺口、反引号围栏 info string 边界与 §8.4 字段断言不完整，建议在合并后或 v2 前补齐，不影响本任务 PASS。
