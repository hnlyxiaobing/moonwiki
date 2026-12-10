# M1-core-document-002 交付报告

- 任务：引用/链接/frontmatter/Mermaid 四类校验并冻结 `core:document@v1`（document 第二段）
- 分支：`task/M1-core-document-002`
- worktree：`D:\MoonBit\moonwiki\.worktrees\M1-core-document-002`（main = `a3ee86c`，001 已合并）
- 源码 + 测试 + `.mbti` 提交：`860f6e0`（`feat(core/document): reference, link, frontmatter and Mermaid validation`）
- G3 major 修复提交：`b7027d7`（`fix(core/document): narrow raw HTML detection and reject URL userinfo`）
- 本报告、`checklist.md` 与 `task.md §7` 随后以文档提交追加到同一分支（G3 修复证据见 §8）。

## 1 上游契约核对

`requires: core:model@v1` 已冻结：`src/core/model/pkg.generated.mbti` 与源码一致，本任务使用
`Snapshot`、`Snapshot::check_evidence`、`Evidence`、`RepoPath`、`ModelError`。
`M1-core-document-001` 已合并，`src/core/document` 的 IR/渲染公开 API 与 `.mbti` 一致；
本任务只新增公开符号，未改义或删除任何 001 公开 API（`.mbti` 删除行 = 0，见 §3）。

## 2 实现内容

| 文件 | 内容 |
|---|---|
| `src/core/document/validation.mbt` | `ValidationSeverity`、`ValidationCode`、`ValidationIssue`、`SourceExemption`、`ValidationReport`（errors/warnings 分级、稳定顺序、`merge`、`render`） |
| `src/core/document/references.mbt` | `validate_references`：fact 必须有证据、inference 可无证据、evidence 白名单 + `Snapshot::check_evidence`、5 个不同源文件规则与显式豁免 |
| `src/core/document/links.mbt` | `SourceLinkMode`（relative/remote/none）、`LinkResolver`（remote 强制 commit + 绝对 http(s) base）、`Citation`、`validate_markdown_links`（HTML/图片/scheme/白名单） |
| `src/core/document/frontmatter_validation.mbt` | `FrontmatterDraft`、`validate_frontmatter`：必填、类型、slug、order、generated_at、confidence、sources 规范序、系统字段覆盖、未知字段 |
| `src/core/document/mermaid.mbt` | `MermaidKind`、`MermaidDiagram`、`parse_mermaid`：五类白名单、click/directive/回调/HTML/URI 拒绝、规范化序列化与 ```mermaid 围栏 |
| `src/core/document/*_test.mbt` | 6 个新增黑盒测试文件，全部 `@document.` 限定；含 4 个 001 G3 回归用例 |
| `src/core/document/error.mbt` | 追加 `InvalidPageId`、`InvalidLinkMode`、`RemoteLinkRequiresCommit`、`UnsafeLink`、`MermaidEmpty`、`MermaidUnsupportedKind`、`MermaidForbidden` 及稳定 `message()` |
| `src/core/document/parse.mbt` | 001 G3 修复：块路径进入 claim kind/unknown block type、证据 id 空/控制字符区分、`page_id` 路径形态校验 |
| `src/core/document/json.mbt` | 001 G3 修复：容器深度在打开容器时判定，64 层通过、65 层拒绝 |
| `src/core/document/pkg.generated.mbti` | `moon info` 生成，未手改，与源码同一提交 |

确定性规则：

- 所有校验为纯函数；时间、commit、证据与快照均由调用方注入；本包不读盘、不读时钟、无网络。
- `ValidationReport` 追加顺序固定（引用按块/证据顺序，frontmatter 按字段固定序，链接先 HTML/图片再扫描序），
  同输入两次校验 `Eq` 相等，`render()` 字节稳定。
- Mermaid 行去空白、丢空行、CRLF 归一，序列化与输入书写风格无关。
- 未调用任何真实模型/embedding API。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-core-document-002 --base main` | `[GATE] PASS`；`[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`、`[PASS] dependency audit`、`[PASS] whitelist audit (15 changed files, all within paths_write)`；`[INFO] isolation: worktree` |
| 2 | `moon test src/core/document -v` | `Total tests: 118, passed: 118, failed: 0`（001 基线 56 + 本任务 62） |
| 3 | `moon info` + `git diff main -- src/core/document/pkg.generated.mbti` | 删除行 `0`、新增 141 行（脚本统计排除 `---` 头） |
| 4 | `moon run scripts/audit_deps.mbtx --root .` | 退出 0：`audit: packages=6 violations=0`；本包 import 仅 `core/model` |
| 5 | `moon check -d` | 0 错误、0 警告 |
| 6 | `moon test`（全仓） | `Total tests: 426, passed: 426, failed: 0` |
| 7 | `git diff --name-only main..HEAD` | 19 个文件：`src/core/document/**` 源码与测试 16 个 + 3 个白名单任务文档，全部在 `paths_write` 内 |

契约子集覆盖（每条不变量都有 L0 用例）：

- 引用：fact 无 evidence_id 被拒；inference 无证据通过；unknown evidence_id 被拒；content_hash 不匹配被拒；
  路径不在 snapshot 被拒；5 个不同源通过；快照仅 3 个可用文件时记录 `SourceExemption` 与 warning 而不报错；
  快照有 6 个文件但只引 3 个时报 `InsufficientSources`；重复引用同一文件只计一次。
- 链接：三档输出正确；remote 缺 commit 被拒；`javascript:`/data URI/原始 HTML/协议相对/非绝对 base 被拒；
  远程图片与白名单外“模型自创链接”被拒；含空格路径解析出的 href 被二次校验拒绝。
- frontmatter：缺字段、非整数/负数 order、非法 generated_at（6 种）、非法 slug（4 种）、非法 confidence、
  sources 未排序/重复、系统字段覆盖（title/commit/confidence）、未知字段全部被拒；匹配 context 的 draft 通过。
- Mermaid：五类合法图通过；`graph`/`stateDiagram-v2` 被拒；`click`/`callback`/`href`/`%%{init}`/其他 directive/
  `javascript:`/`data:`/原始 HTML 被拒；`<|--` 继承箭头不误判；空图被拒；CRLF 与缩进归一后 `Eq`；围栏输出精确。
- `ValidationReport`：分级、渲染顺序、merge 顺序、同输入 `Eq` 均有断言。

## 4 关键决策

1. **引用计数以“通过 check_evidence 的不同路径”为准**：未知 id、被拒证据不计入 5 源；同一路径重复引用只算一次。
   豁免只在 `snapshot` 的 eligible 文件数 < 5 时记录，且写入结构化 `SourceExemption`，绝不补造引用。
2. **链接只由可信坐标生成**：`PageIr` 不含任何链接字段；`LinkResolver` 仅从 `Evidence` 生成
   `path:Lx-Ly` 与 href，并在解析后再次校验 href。`relative` 默认前缀 `../`、非空前缀自动补 `/`；
   `remote` 必须同时提供已解析 commit 与绝对 http(s) base（base 去掉尾部 `/` 后再拼接）。
   “模型自创链接”通过 `validate_markdown_links(markdown, allowed_hrefs)` 的白名单扫描拒绝。
3. **frontmatter 校验消费原始 draft**：`FrontmatterDraft` 保留“键缺失”语义，逐字段校验后再与
   `RenderContext` 比较；九个字段全部为系统所有，任何不一致都是 `FrontmatterSystemOverride`。
   不实现 YAML 解析器（core 无该依赖，生成侧由 001 负责）。
4. **Mermaid 采用安全子集 + 规范化**：首行首 token 决定五类图；整行大小写不敏感地拒绝
   `click`/`callback`/`onclick`/`href`/`javascript:`/`data:`/`%%{`，并用“`<` 后接字母/`/`/`!”判定裸 HTML，
   避免把 `-->`、`<|--` 等合法 Mermaid 语法误判为 HTML。
5. **G3 修复保持 001 公开签名**：证据 id 与块路径信息通过既有 `String` payload 携带，未新增/删除枚举构造器；
   JSON 深度在 `parse_array`/`parse_object` 入口判断，语义修正为“恰好 64 个容器通过”。

## 5 001 G3 minor 处理结果

| G3 minor | 状态 | 证据 |
|---|---|---|
| (1) block 级 schema 错误未携带索引路径（`let _ = path`） | 已修复（claim kind、unknown block type） | `InvalidClaimKind("guess (at blocks[1].kind)")`、`UnknownBlockType("html (at blocks[0])")`；`parse_hardening_test.mbt` 断言消息含块路径 |
| (2) `InvalidEvidenceId` 未区分空/控制字符 | 已修复 | 消息分别为 `invalid evidence id: blocks[0]... is empty` 与 `... contains control characters`；回归用例同时断言互斥 |
| (3) JSON 上限 64 实际允许 65 层空容器 | 已修复 | 深度检查移入容器入口；回归用例 `nested_array_pairs(63)` 通过（schema 错误）、`nested_array_pairs(64)` 返回 `nesting depth` |
| (4) `page_id` 未做路径形态校验 | 已修复 | 新增 `InvalidPageId`，对 `../escape`、`a\b`、`/absolute`、`a//b`、`C:/drive` 全部拒绝；合法 `modules/auth` 通过 |

## 6 偏差声明

1. **heading level 错误仍不带块路径**：`HeadingLevelOutOfRange(Int32)` 的 payload 是 `Int32`，要携带路径必须改公开签名，
   而本任务禁止改义/删除 001 公开 API 且要求 `.mbti` 删除行 = 0；因此只对该变体保留原 payload（消息仍含 level），
   并在 `parse_hardening_test.mbt` 之外未伪造路径。claim kind 与 unknown block type 已完整携带块路径。
2. **`InvalidEvidenceId` / `UnknownBlockType` / `InvalidClaimKind` 的 payload 文本格式变化**：签名未变，
   但 payload 现在包含原因或 `(at path)`，属于诊断信息增强；001 既有断言只匹配稳定关键词，全部仍通过。
3. **frontmatter 校验不解析 YAML 文本**：输入是调用方构造的 `FrontmatterDraft`。仓库内生成侧（001）已保证
   YAML 单行与转义；本段负责“候选 frontmatter 是否合规/是否覆盖系统字段”。
4. **Mermaid 禁用词按大小写不敏感子串匹配**：`click`/`callback`/`href`/`data:` 出现在普通节点标签中也会被拒绝，
   属于安全优先的刻意收紧（产品规格要求“不输出坏图”）；已在文档注释中说明。
5. **`stateDiagram-v2` 不被接受**：任务书与产品规格只列 `stateDiagram`，本实现严格按五类白名单。
6. 未新增 `moon.pkg` import；未修改 `moon.mod`、`INDEX.md`、`scripts/**`、`.trae/**`、其他包。
7. **G3 major 修复带来的语义收紧/放宽**（详见 §8）：raw HTML 判定从“任意 `<`/`>`”改为“HTML 标签起始”，
   裸 `>`、blockquote、Mermaid `-->` 不再误拒；绝对 `http(s)` target 的 authority 含 `@` 一律拒绝，
   防止凭据进入 URL/citation。两项均为安全与正确性修复，未改变公开签名。

## 7 结论

任务范围内四类校验与 `core:document@v1` 新增 API 实现完成；G3 major 修复后包内 118 个 L0 用例全部通过，
`moon check -d` 零诊断，依赖审计与白名单审计通过，`[GATE] PASS`；`.mbti` 相对 001 删除行 0。

## 8 G3 major 修复记录（用户裁决：先修后合）

### 8.1 问题

`validate_markdown_links` 旧实现把任意 `>` 与 `<` 都判为 raw HTML。这与同包合法输出冲突：

- `render.mbt` 对 inference 固定输出 `> 推断：…`（产品规格 §8.2）；
- Mermaid 围栏内的箭头 `-->`。

对整页调用该函数会把这些合法内容判成 `UnsafeLink`（过拒绝）。

### 8.2 修复

1. **只识别真正的 HTML 标签起始**：复用 `has_raw_html`（`<` 后接 ASCII 字母、`/` 或 `!`）判定
   `<script`、`<img`、`<a `、`</div>`、`<!--`。裸 `>`、blockquote、`-->`、以及 `1 < 2` 这类裸 `<` 不再误判。
2. **拒绝 URL userinfo 凭据**（reviewer 标记的凭据红线）：新增 `authority_has_userinfo`，
   `check_link_target` 对绝对 `http(s)` target 检查 authority，含 `@` 的 `https://user:token@host/...`
   直接 `UnsafeLink`。因此 `LinkResolver::make(Remote, remote_base=...)` 无法把带 token 的 URL 写进 citation；
   即使调用方把该 URL 放进 `allowed_hrefs`，Markdown 扫描仍拒绝。
3. 未改动任何既有断言；仅追加 7 个新 L0 用例（`links_regression_test.mbt`）。

### 8.3 新增 L0

- inference blockquote `> 推断：…` 通过；
- Mermaid `flowchart TD` + `A --> B` 通过；
- `1 < 2 and 3 > 2 and a < b` 通过；
- `<script>`、`<img src=...>`、`<a href=...>`、`<!-- -->`、`</div>` 仍被拒；
- `javascript:`、data URI 仍被拒；
- `https://token@...`、`https://user:secret@...` 作为 remote base 被拒；
- 被 allowlist 的 userinfo URL 仍被拒。

### 8.4 修复后门禁（commit `b7027d7`）

| 命令 | 结果 |
|---|---|
| `moon check -d` | 退出 0，零错误零警告 |
| `moon test src/core/document -v` | `Total tests: 118, passed: 118, failed: 0` |
| `moon run scripts/gate.mbtx --task M1-core-document-002 --base main` | `[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`、`[PASS] dependency audit`、`[PASS] whitelist audit (19 changed files, all within paths_write)`、`[GATE] PASS` |
| `moon info` + `git diff main -- .../pkg.generated.mbti` | 本次修复未改公开签名，`.mbti` 无变化；相对上一提交与 001 基线删除行均为 0 |

范围外 minor（`click`/`data:` 子串过宽、`is_rfc3339_utc` 月日校验、`order` 字面量）按指示未改。
