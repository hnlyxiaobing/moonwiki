# Review: M1-core-retrieval-001

- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（`git diff --name-only main..HEAD` 共 12 个文件，全部落在 `paths_write`：`src/core/retrieval/**` 与三份任务文档；与 `main...HEAD` 求差集为空，无未跟踪文件）
- 构建与测试: PASS（在 `d:\MoonBit\moonwiki\.worktrees\M1-core-retrieval-001`、branch `task/M1-core-retrieval-001`、base `main=fee35df` 上复跑）

## 复跑证据（G1 可复现）

| 命令 | 退出码 | 结果 |
|---|---|---|
| `moon run scripts/gate.mbtx --task M1-core-retrieval-001 --base main` | 0 | `[PASS] fmt --check` / `check --deny-warn` / `test` / `dependency audit` / `whitelist audit (12 changed files)`；`[GATE] PASS` |
| `moon test src/core/retrieval -v` | 0 | `Total tests: 61, passed: 61, failed: 0`（满足 ≥ 30） |
| `moon test`（gate 内） | 0 | `total=170 passed=170 failed=0` |
| `moon check -d` | 0 | 无 error / warning 输出 |
| `moon fmt --check` | 0 | `no work to do` |
| `git status --porcelain` | 0 | 空（工作树干净，无未跟踪文件） |

门禁结果与 `report.md` 声明一致，G1 自检可复现。基线核对：`HEAD=c3f6d52`、`main=fee35df`、`merge-base=fee35df`；提交为 `0136a0d`（源码/测试/mbti）+ `c3f6d52`（任务文档），未合并、未改 `INDEX.md`、未改 `moon.mod`。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | [chunk.mbt:87-127](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-001/src/core/retrieval/chunk.mbt#L87-L127) | 公开构造器 `Chunk::make` 仅校验 `start_line >= 1` 与 `end_line >= start_line`，未用其入参 `text` 交叉校验 `end_line` 是否落在文本真实行范围内。`chunk_file` 自身保证一致，但直接调用 `Chunk::make` 的下游可构造出与 `text` 行数不符的 chunk，削弱“行号为 1-based 闭区间且落在真实行范围内”的契约不变量。 | §13-12（契约不变量完整性） | 在 `make` 内按 `text` 行数校验 `end_line`，或在文档中明确该构造器只保证区间形态、行数约束由调用方承担；建议随 002 冻结契约时一并明确。 |
| minor | [token.mbt:243-253](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-001/src/core/retrieval/token.mbt#L243-L253) | 大小写折叠依赖 `String::to_lower`，实际仅折叠 ASCII；`CAFÉ` 会产出 `cafÉ`（非 ASCII 大写字母不折叠）。`report.md` 第 6 节已声明该偏差，但任务书 §2.6/§5.4 “统一小写 / 大小写归一”若按 Unicode 口径理解则存在规格落差，且当前无对应 L0 用例覆盖非 ASCII 大写折叠。 | §13-12（追踪矩阵需记录已声明限制） | 若产品规格要求 Unicode 大小写归一，需在 `M1-core-retrieval-002` 冻结 `core:retrieval@v1` 前明确口径或走 ICR；否则在 `TokenPolicy` 文档与追踪记录中固化“ASCII-only”契约并补一条边界用例。 |
| minor | [chunk_split.mbt:197-222](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-001/src/core/retrieval/chunk_split.mbt#L197-L222) | heading 识别只支持列首 ATX（`#` 前出现空格即不识别，最多 3 个前导空格与 setext 标题均不支持），且不跳过 fenced code block，代码块中的 `# foo` 会被当作 heading，导致 `heading_path` 归属可能偏差。行覆盖本身不受影响（不丢行）。 | §13-12（文档化范围限制） | 当前实现与 `report.md` §5.2“仅 ATX”一致，可接受为 v1 范围；建议在 002 评估前导空格/围栏代码块/setext 支持，或在契约文档中显式排除。 |

补充说明（非发现项）：`§13-12` 的“追踪矩阵”一项，本任务 `provides: none`、`core:retrieval@v1` 明确延后到 002 冻结，故 `INDEX.md`/契约登记未更新属任务书授权范围，非缺陷。

## zone 映射核对（core：§13-2/3/4/5/8，全部：§13-12）

- §13-2（模型绕过 `evidence_id` 造路径/行号/HTML/链接）：不适用。本包不产生 `Evidence`/渲染引用；`Chunk.id` 为 `path#Lstart-Lend`，由调用方注入的 `RepoPath` 与行区间确定性派生，无模型参与。PASS。
- §13-3（模型/embedding 未预留预算）：不适用。本包无任何模型/embedding 调用，纯计算。PASS。
- §13-4（用 git diff/commit 代替 manifest/fingerprint）：不适用。本包无增量判定逻辑，输入由调用方完整注入。PASS。
- §13-5（preserved/pending/placeholder/失败页永久跳过）：PASS。[chunk_split.mbt:85-143](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-001/src/core/retrieval/chunk_split.mbt#L85-L143) 对 `1..=n` 每行恰好归属一个 chunk；单行超 `max_bytes` 时独占一块而非丢弃；空文本经 `ChunkInput::make`/`chunk_file` 返回 `Err(EmptyText)` 而非静默产出 0 chunk；用例 `ranges are contiguous and cover every line`、`emits an over-long single line as its own chunk` 覆盖。
- §13-8（新增非产品所需公共 Port/全局状态/隐式环境开关/插件体系）：PASS。`pkg.generated.mbti` 仅导出数据模型与纯函数；无公开 SPI Port；无模块级可变状态或单例（全部 `let mut` 均为函数内局部变量）；策略上限/小写/停用词均为显式入参，默认值为编译期常量，不读环境变量/时钟/随机源。
- §13-12（契约版本、追踪矩阵、实测证据）：PASS（附注）。`moon.pkg` 仅 import `core/model` 与 `encoding/utf8`；`audit_deps` 通过；`pkg.generated.mbti` 与源码同提交（`0136a0d`），人工比对公开符号无漂移；`report.md`/`checklist.md` 记录实测命令与用例数。契约登记延后至 002，符合任务书 `provides: none`。

## 依赖方向与测试核对

- 依赖方向：`src/core/retrieval/moon.pkg` 仅 import `moonbitlang/core/encoding/utf8` 与 `hnlyxiaobing/moonwiki/src/core/model`，不含 `app`/`api`/`cli`/`platform`/`eval`；`audit_deps.mbtx` 实测 `violations=0`。PASS。
- 测试：61 个黑盒 L0 用例（`@retrieval.`/`@model.` 限定），覆盖全部公开构造器/访问器、`chunk_file`/`tokenize` 正常路径、边界（CRLF、尾换行、前导空行、超长单行、精确字节边界）与错误分支（空文本/空语言/空哈希/非法行区间/非法策略）；期望失败均用 `Result` + `match`，未用 `assert` 断言错误路径的 panic。PASS。
- 占位实现：源码与测试中无 `TODO`/`FIXME`/`placeholder`/`unimplemented`/“待补/占位”字样；`chunk_file` 内防御性 `EmptyText` 分支已在 `report.md` 声明为不可达防御而非未完成实现。PASS。
- 测试期望审计（第 8 步）：本任务为新包，diff 中 `*_test.mbt`/`fixtures_test.mbt` 均为新增文件，未修改或删除任何既有断言/夹具；全仓其它测试文件不在 diff 内。无“改测试掩盖缺陷”迹象。PASS。

## 七项红线探针（逐项结论）

1. `abort`/panic 位置：`abort` 仅出现在 [fixtures_test.mbt:9-52](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-retrieval-001/src/core/retrieval/fixtures_test.mbt#L9-L52) 的测试夹具（仅 `*_test.mbt`，不进库），且为字面量夹具校验的不可达分支；生产代码无 `abort`/`panic`/`try!`，预期失败全部走 `RetrievalError`。PASS。
2. 模块级可变状态/全局单例：无。所有 `let mut` 均为函数内局部变量；`.mbti` 无全局状态。PASS。
3. 凭据进入 URL/日志/缓存：无网络、无日志、无缓存；`RepoPath`/`content_hash` 由调用方注入且不拼接 URL，`Chunk.id` 仅含路径与行号。PASS。
4. 公共 `.mbti` 泄漏第 5 类 Port/provider/实验 runtime：`pkg.generated.mbti` 仅含数据模型、纯函数与 `@debug.Debug` derive，import 仅 `debug`+`model`，无 Port/provider/runtime。PASS。
5. 关键事件丢失：不适用（本包无事件/进度 sink）。PASS。
6. 警告忽略/压制：`moon check -d`（警告即错误）退出 0 且无输出，gate `check --deny-warn` 通过。PASS。
7. Recording/Replay 的 miss/重复消费/脚本耗尽：不适用（本包无 Recording/Replay 组件）。PASS。

## 总结

交付落地于白名单内、构建与 61 个 L0 用例可复现、契约与依赖方向符合 core 区规范，未发现 blocker；三项 minor 均为已声明偏差或 v1 范围限制，建议在 `M1-core-retrieval-002` 冻结 `core:retrieval@v1` 时一并明确口径并补充边界用例。
