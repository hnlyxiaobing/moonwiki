# M1-core-retrieval-001 交付报告

## 1 基本信息

| 项 | 值 |
|---|---|
| 任务 | M1-core-retrieval-001（retrieval 第一段：chunk 切分与确定性分词） |
| 区域 / 包 | `zone: core` / `src/core/retrieval` |
| 工作树 | `d:\MoonBit\moonwiki\.worktrees\M1-core-retrieval-001` |
| 分支 | `task/M1-core-retrieval-001` |
| 实现提交 | `0136a0da1e8fe8618423d325d45208a7236438a5` |
| 契约声明 | `provides: none`（`core:retrieval@v1` 由 M1-core-retrieval-002 冻结） |

## 2 上游契约核对（`core:model@v1`）

- 基线 `main` 已包含冻结包 `src/core/model`，`pkg.generated.mbti` 导出 `RepoPath`、`FileEntry`、`FileKind`、`ModelError`。
- 抽查 `path.mbt`、`enums.mbt`、`error.mbt` 与 `.mbti` 一致：`RepoPath::parse/to_string/compare`、`FileKind` 六个变体、`ModelError::message` 均可用，未发现实现与 `.mbti` 的偏差。
- `moon check -d` 在 worktree 上通过，未触发 ICR。

## 3 交付物

| 文件 | 说明 |
|---|---|
| `src/core/retrieval/moon.pkg` | 仅 import `core/model` 与 `moonbitlang/core/encoding/utf8` |
| `src/core/retrieval/errors.mbt` | `RetrievalError` 与稳定诊断 |
| `src/core/retrieval/chunk.mbt` | `Chunk`、`ChunkKind`、`ChunkInput`、`CHUNK_SCHEMA_VERSION` |
| `src/core/retrieval/chunk_split.mbt` | `ChunkPolicy`、`chunk_file`、行切分、heading 追踪 |
| `src/core/retrieval/token.mbt` | `Token`、`TokenPolicy`、`tokenize`、标识符拆分 |
| `src/core/retrieval/chunk_test.mbt` | chunk 模型 / 策略 / 切分黑盒 L0 用例（33 个） |
| `src/core/retrieval/token_test.mbt` | 分词黑盒 L0 用例（28 个） |
| `src/core/retrieval/fixtures_test.mbt` | 测试夹具（仅 `*_test.mbt`，不进库） |
| `src/core/retrieval/pkg.generated.mbti` | `moon info` 生成，随源码同一提交，未手工编辑 |

## 4 验收命令与结果

| 命令 | 退出码 | 结果 |
|---|---|---|
| `moon fmt --check` | 0 | 通过（先执行 `moon fmt`） |
| `moon check -d` | 0 | 零错误零警告 |
| `moon test src/core/retrieval -v` | 0 | `Total tests: 61, passed: 61, failed: 0`（≥ 30） |
| `moon test` | 0 | `Total tests: 170, passed: 170, failed: 0` |
| `moon info` | 0 | 生成 `pkg.generated.mbti`；新包首次生成，无删除行 |
| `moon run scripts/audit_deps.mbtx --root .` | 0 | `packages=3 violations=0`，本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval` |
| `moon run scripts/gate.mbtx --task M1-core-retrieval-001 --base main` | 0 | `[PASS] fmt --check`、`check --deny-warn`、`test`、`dependency audit`、`whitelist audit (12 changed files)`；`[GATE] PASS` |
| `git diff --name-only main..HEAD` | 0 | 9 个源码/测试文件 + 3 个任务文档，全部匹配 `paths_write` |

不变量覆盖（均为例可用例）：

- 行号覆盖连续无缝、无越界、无重叠：`chunk_file ranges are contiguous and cover every line`；
- 单行超长与最大字节上限：`chunk_file emits an over-long single line as its own chunk`、`chunk_file respects the byte limit between lines`、`chunk_file accepts an exact byte boundary`；
- `id` 稳定性与 `schema_version = 1`：`chunk make derives id and schema version`、`chunk_file identifiers follow path#Lstart-Lend`；
- heading 层级与无 heading 情形：`chunk_file tracks the markdown heading hierarchy`、`chunk_file leaves the heading path empty without headings`、`chunk_file ignores headings in code files`；
- kind 映射：`chunk kind maps every inventory kind`、`chunk_file maps documentation to the doc kind`；
- 分词 camelCase/snake_case、大小写、Unicode：对应 6 个分词用例；
- 分词确定性、最小长度：`tokenize is deterministic for the same input`、`tokenize applies the minimum length threshold`；
- 空文本与非法行区间：`chunk input rejects empty text`、`chunk make rejects a zero start line`、`chunk make rejects an inverted line range`。

## 5 关键设计与决策

### 5.1 chunk 切分

- 行模型：按 `\n` 切分，丢弃文件末尾换行产生的空尾行，每行去掉一个尾部 `\r`；`"\n"` 视为一个空行，空字符串被 `ChunkInput::make` 拒绝。
- 边界：从当前行向后取满足 `max_lines` 与 `max_bytes`（UTF-8 字节）的最长前缀；块与块之间用 `\n` 连接行文本，无尾换行。每块至少一行；单行本身超过 `max_bytes` 时独占一块，保证行区间连续且不会死循环。
- 标识：`id = path#Lstart-Lend`，`schema_version` 固定为 `1`。
- 内容哈希：完全由调用方注入，本包不读盘、不计算 SHA-256。

### 5.2 heading 追踪

- 仅 `Documentation` 类型追踪 ATX 标题：`#`..`######` 且后接空白或行尾；7 个及以上 `#`、`#no-space`、空标题不计为 heading。
- 层级栈在出现 `level <= 栈顶` 时弹栈；标题行属于自身小节，chunk 记录其首行生效的完整层级。代码与其他类型 `heading_path` 恒为空。

### 5.3 分词

- 词字符：ASCII 字母数字；Unicode 数字（`Char::is_numeric`）；非 ASCII 可打印字符中排除显式标点/符号区块（General Punctuation、CJK Symbols and Punctuation、全角标点、emoji 等）。该规则保留 CJK 与带音标拉丁字母，同时让中文标点仍能分词。
- 标识符拆分：`lower→Upper` 与 `Upper…Upper+lower`（如 `HTTPServer` → `http` + `server`）两种边界；`_` 在拆分开启时作为分隔符，关闭时保留在 token 内。
- 大小写：`lowercase` 策略字段显式；实现调用标准库 `String::to_lower`，其行为为 ASCII 折叠，非 ASCII 字母原样保留。
- 停用词：仅使用调用方传入的列表，按规范化后的 token 精确匹配；空列表表示无停用词。
- 输出按出现顺序排列，重复词重复出现，频次可由数组直接统计。

### 5.4 确定性

- 全部上限与策略字段显式传入；未访问环境变量、时钟、随机源、文件系统或网络；同输入同输出（`chunk_file is deterministic for the same input`、`tokenize is deterministic for the same input`）。

## 6 偏差与限制（已声明）

1. `chunk_file` 内保留一个防御性 `EmptyText` 分支：公开构造器 `ChunkInput::make` 已先拒绝空文本，因此该分支经公开 API 不可达。它是显式防御而非未完成实现。
2. 大小写折叠为 ASCII：MoonBit 标准库 `String::to_lower` 只折叠 ASCII 大写字母，本包不引入外部 Unicode 大小写表。非 ASCII 字母按原样保留，已在 `TokenPolicy` 文档中说明。
3. “Unicode 字母”判定采用显式标点/符号区块排除的启发式（标准库无字母类别 API）：区块外的可打印非 ASCII 字符视为词字符，可能把个别生僻符号并入 token；该行为确定且已在代码注释中列明区块范围。
4. 最大字节上限在“单行独占一块”时允许被该行突破；这是为保证行区间连续、避免切行而记录在 `ChunkPolicy` 文档中的确定性下限。
5. 本任务不实现 BM25、倒排索引、RRF、embedding（按任务书属于 M1-core-retrieval-002）。

除上述声明外，无其他偏差；代码中无未完成实现，报告中无未声明项。

## 7 提交记录

| 提交 | 内容 |
|---|---|
| `0136a0da1e8fe8618423d325d45208a7236438a5` | 源码、测试、`moon.pkg`、`pkg.generated.mbti` |
| 紧随其后的文档提交 | `task.md §7`、`checklist.md`、`report.md` |

分支保持在 `task/M1-core-retrieval-001`，未合并、未更新 `INDEX.md` 或任务状态；交回主控处理。
