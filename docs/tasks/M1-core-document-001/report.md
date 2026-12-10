# M1-core-document-001 交付报告

- 任务：PageIR 严格解析、Markdown 渲染与 frontmatter 生成（document 第一段）
- 分支：`task/M1-core-document-001`
- worktree：`D:\MoonBit\moonwiki\.worktrees\M1-core-document-001`
- 交付源码提交：`5d643355d690ee1af1f39386a138107897e9eb97`
  （`feat(core): document PageIR strict parsing, rendering and frontmatter`）
- G3 修复提交：`834053f99bc9a49854851e03e370d17d03347f61`
  （`fix(core): bound JSON nesting depth and validate slug/sources lines`）
- 本报告、`checklist.md` 与 `task.md §7` 随后以文档提交追加；源码、测试与
  `pkg.generated.mbti` 均在上述提交内，符合“同一提交”要求。

## 1 上游契约核对

`requires: core:model@v1` 已冻结：`src/core/model/pkg.generated.mbti` 存在，包含
`RepoPath`、`Evidence`、`ModelError`，且 `src/core/model/*.mbt` 与接口一致。
本包只 import `hnlyxiaobing/moonwiki/src/core/model`。

## 2 实现内容

| 文件 | 内容 |
|---|---|
| `src/core/document/moon.pkg` | 仅依赖 `core/model` |
| `src/core/document/error.mbt` | `DocumentError` 及稳定 `message()` |
| `src/core/document/ir.mbt` | `Confidence`、`ClaimKind`、`HeadingBlock`、`ClaimBlock`、`ParagraphBlock`、`Block`、`PageIr` 及访问器 |
| `src/core/document/json.mbt` | 手写严格 JSON 读取器：重复键拒绝、RFC 8259 语法、精确偏移诊断、`\uXXXX`/代理对解码 |
| `src/core/document/parse.mbt` | PageIR schema 映射：未知字段、缺失字段、类型、范围、空文本校验 |
| `src/core/document/render.mbt` | `escape_text`、`PageIr::render_body`、`RenderContext`、frontmatter、`render_page` |
| `src/core/document/pkg.generated.mbti` | `moon info` 生成，未手改 |
| `*_test.mbt` | 同包黑盒 L0 测试，全部使用 `@document.` 限定 |

确定性规则：

- 块按 IR 顺序渲染，块间恰好一个空行，正文以恰好一个 `\n` 结尾；空块列表渲染为 `""`。
- heading 输出 `#` × level + 空格 + 转义文本。
- inference 输出 `> 推断：` 前缀；fact 输出纯文本。
- frontmatter 字段顺序固定，`sources` 按 `RepoPath` 码元序排序去重；空列表输出 `sources: []`。
- `render_page = frontmatter + "\n" + body`。
- 哈希/输出不包含时间戳；本包不读时钟。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-core-document-001 --base main` | `[GATE] PASS`；`[PASS] fmt --check`、`check --deny-warn`、`test`、`dependency audit`；源码提交时 `[PASS] whitelist audit (12 changed files, all within paths_write)`，最终 HEAD（含 3 个任务文档）复跑为 `15 changed files, all within paths_write`；`[INFO] isolation: worktree` |
| 2 | `moon test src/core/document -v` | 首版 `50/50`；G3 修复后 `Total tests: 56, passed: 56, failed: 0` |
| 3 | `moon info` | 生成 `src/core/document/pkg.generated.mbti`（新包首次为新文件，删除行 0），未手改；G3 修复后无差异 |
| 4 | 契约子集 | 56 个用例覆盖：合法 IR、未知字段、重复键、heading 越界、空 text、非法 confidence、fact/inference 保留、HTML/link/URI 中和、heading 层级、frontmatter 顺序、IR 无法覆盖系统字段、重复渲染字节相等、嵌套深度上限、slug/sources 控制字符 |
| 5 | `moon run scripts/audit_deps.mbtx --root .` | 退出 0：`audit: packages=3 violations=0`；本包 import 无 `app`/`api`/`cli`/`platform`/`eval` |
| 6 | `git diff --name-only main..HEAD` | 15 个文件，全部位于 `src/core/document/**` 与 3 个白名单任务文档 |
| 7 | `moon check -d` / `moon test`（全仓） | 0 错误/警告；G3 修复后 `Total tests: 165, passed: 165, failed: 0` |

## 4 关键决策

1. **手写严格 JSON 读取器**：项目内 `@json` 解码不保证重复键/未知字段拒绝，
   为满足架构 §5.3 的“严格解析、不用正则抢救”，在包内实现 RFC 8259 读取器，
   对象保留键插入顺序，重复键在读取阶段即失败；容器嵌套深度上限 64，超过即
   返回 `JsonSyntax`，杜绝对抗性输入触发栈溢出。
2. **纯文本转义**：`&`/`<`/`>` 转 HTML 实体；其余全部 ASCII 标点加 CommonMark
   反斜杠转义。由此 `![x](...)`、`javascript:`、`data:`、`https://` 等均无法形成
   链接/图片/URI，渲染后的可见文本与原文一致。
3. **frontmatter 只取 `RenderContext`**：九个系统字段全部由调用方注入；`PageIr`
   的 `confidence` 仅作为模型自报值保留，frontmatter 的 confidence 来自
   `RenderContext`，从签名上杜绝模型覆盖。
4. **文本单行约束**：text/page_id/元数据字段拒绝 C0/C1 控制字符、DEL 与
   U+2028/U+2029。G3 复核发现首版遗漏了 `slug` 与 `sources`：二者只经过
   `RepoPath::parse`（仅拒绝 NUL/反斜杠），含换行的值会进入 YAML 并被解析器
   静默改写；现已在 `RenderContext::make` 对 slug 与每个 source 应用同一控制
   字符集合，失败返回 `InvalidText("slug")` / `InvalidText("sources[i]")`。
5. **evidence 结构保留**：`fact` 的空 `evidence_ids` 不在此段裁决（按任务书由
   002 校验）；解析只保留 kind、text、ids 及顺序。

## 5 偏差声明

1. **未输出 `path:Lx-Ly` 证据占位**：`PageIr` 只携带 `evidence_ids`，不含
   path/line；凭空生成 `path:Lx-Ly` 会伪造位置。按任务书“可先输出”的可选语义，
   本段不输出占位，evidence ids 完整保留在 IR 中供 002 的 `LinkResolver`
   生成引用文本/链接。
2. **inference 渲染前缀**：采用产品规格 §8.2 的 `> 推断：` 标注，属于渲染层
   的显式不确定性标识，不改变 IR 数据。
3. **空 blocks 被接受**：任务书未要求拒绝空块列表；渲染为 `""`。若后续契约要求
   “至少一个块”，需在 002 或 ICR 中裁决。
4. **claim 内重复 evidence_id 原样保留**：本段不静默去重、不额外拒绝，交由 002
   的引用校验判定。
5. **未实现四类校验**：引用存在性、链接解析、frontmatter 合规、Mermaid AST
   校验均不在本段（属 `M1-core-document-002`），也未实现“每页至少 5 个源文件”
   与 `fact` 必须有证据的裁决。
6. `moon fmt` 只影响本任务新增目录；`git status` 确认无白名单外文件改动。
7. **G3 返工**：首版报告“所有元数据字段拒绝 C0 控制字符”与实测不符——
   `slug`/`sources` 当时未校验；JSON 读取器也无嵌套上限（8000 层 debug 构建
   栈溢出）。两项均已在 `834053f99bc9a49854851e03e370d17d03347f61` 修复，并
   新增 6 个 L0 用例锁定（3 个嵌套深度、3 个 slug/sources/输出控制字符）。

## 6 结论

本任务范围内实现完成（含 G3 两项 blocker 修复），`moon check -d` 零错误零警告，
56 个包内 L0 用例与 165 个全仓用例全部通过，依赖审计与白名单审计通过，
G1 `[GATE] PASS`。

## 7 G3 修复记录（BLOCKED → 修复）

评审结论：BLOCKED，2 个 blocker。修复提交：
`834053f99bc9a49854851e03e370d17d03347f61`。未修改或删除任何既有断言，只新增：

### Blocker 1：JSON 递归无深度上限

- 修复：`json.mbt` 新增 `max_json_nesting_depth = 64`；`parse_value` /
  `parse_array` / `parse_object` 携带 `depth` 参数，超过上限返回
  `JsonSyntax("nesting depth exceeds 64 at offset ...")`，不再继续递归。
- 新增 L0：
  - `parse rejects 1000 nested arrays instead of overflowing the stack`
  - `parse rejects 1000 nested objects instead of overflowing the stack`
  - `parse stays within the depth limit below the cap and reports a schema error`
- 实测：1000 层数组/对象均返回 `DocumentError`（断言消息含 `nesting depth`），
  进程未退出；32 层输入正常返回 schema 类型错误。

### Blocker 2：slug/sources 控制字符导致 YAML 值被改写

- 修复：`RenderContext::make` 在 `RepoPath::parse` 之前校验 `slug`，并对每个
  `source` 校验；控制字符集合扩展为 C0、DEL、C1（含 NEL）与 U+2028/U+2029。
  `yaml_quote` 文档同步说明“所有字段已保证单行”。
- 新增 L0：
  - `render context rejects control characters in slug`（含上游
    `RepoPath::parse("a\nb")` 返回 `Ok` 的对照断言）
  - `render context rejects control characters in sources`
  - `frontmatter output contains no control characters or Unicode line breaks`
- 实测：`slug="a\nb"`、`"a\tb"`、`"a\u007Fb"`、`"a\u2028b"` 与对应 source 路径
  全部返回 `InvalidText`（消息含 `single printable line`）；正常 context 的
  frontmatter 仅含 LF 换行。

### G3 门禁复跑

| 命令 | 结果 |
|---|---|
| `moon check -d` | 0 错误、0 警告 |
| `moon test src/core/document -v` | `Total tests: 56, passed: 56, failed: 0` |
| `moon test`（全仓） | `Total tests: 165, passed: 165, failed: 0` |
| `moon run scripts/gate.mbtx --task M1-core-document-001 --base main` | `[GATE] PASS`；fmt/check -d/test/audit/whitelist 全 PASS（15 文件均在 `paths_write`） |
| `moon info` | `pkg.generated.mbti` 无差异（公开 API 未变，相对上一提交删除行 0） |
