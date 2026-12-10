# Review: M1-core-document-002

- 评审人: moonbit-reviewer
- 结论: PASS（无 blocker / 无 major；上一轮 major 与凭据项均已实测修复，剩余 9 条 minor）
- 白名单审计: PASS。`git diff --name-status main..HEAD` 共 19 个文件：`src/core/document/**` 16 个（含 `pkg.generated.mbti`）+ `docs/tasks/M1-core-document-002/{checklist,report}.md`（A）与 `task.md`（M），全部落在 `paths_write` 内，差集为空；`task.md` 相对 `main` 仅 §7 执行记录被填写（frontmatter 与正文未改）。`moon.mod`、`moon.pkg`、`INDEX.md`、`.trae/**`、`scripts/**`、其他包均不在 diff 中。
- 构建与测试: PASS（worktree `D:\MoonBit\moonwiki\.worktrees\M1-core-document-002`，branch `task/M1-core-document-002`，`main` = `a3ee86c` = merge-base；全部命令以该目录为 cwd 复跑）
  - `moon run scripts/gate.mbtx --task M1-core-document-002 --base main` → `[GATE] PASS`
    - `[INFO] isolation: worktree (git-dir .../.git/worktrees/M1-core-document-002)`
    - `[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`（`test run completed total=433 passed=433 failed=0`）、`[PASS] dependency audit`、`[PASS] whitelist audit (19 changed files, all within paths_write)`、`[SKIP] coverage ratchet (no --coverage-max given)`
  - `moon check -d` → 退出码 0，零错误零警告（`Finished. moon: no work to do`）
  - `moon test src/core/document -v` → `Total tests: 118, passed: 118, failed: 0.`（退出码 0；G3 修复后新增 7 个 L0，报告 §3 的 118 可复现）
  - `moon run scripts/audit_deps.mbtx --root .` → 退出码 0，`audit: packages=6 violations=0`
  - `git diff main..HEAD --numstat -- src/core/document/pkg.generated.mbti` → `141 0`（新增 141、删除 0），`.mbti` 与源码同在 `860f6e0`，G3 修复提交 `b7027d7` 未改签名、未改 `.mbti`
  - 过程说明：首次复跑门禁时评审者向 worktree 写入了临时日志，触发一次 `[WARN] working tree is not clean`；删除该日志后复跑为干净 `[GATE] PASS`，最终工作树 `git status --porcelain` 为空。仓库源码未被评审者改动。

## 上一轮 blocker/major 与凭据项复核（读源码 + 复跑用例，不采信 report 结论）

| 上一轮问题 | 复核结论 | 证据 |
|---|---|---|
| major：`validate_markdown_links` 把裸 `>`（inference 引用块、Mermaid `-->`）判为 raw HTML，会拒绝本包自己的合法产物 | **已修复**。判定改为复用 `has_raw_html`：仅当 `<` 后接 ASCII 字母、`/` 或 `!` 才算 HTML 标签起始；裸 `>`、`-->`、`1 < 2` 均通过 | [links.mbt:L418-L442](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links.mbt#L418-L442)、[mermaid.mbt:L146-L159](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/mermaid.mbt#L146-L159)；7 条新 L0 在 [links_regression_test.mbt:L9-L41](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links_regression_test.mbt#L9-L41)，包内 118/118 通过 |
| 凭据：`remote_base` 未拒绝 userinfo，带 token 的 base 会被写进 citation | **已修复**（标准 `scheme://` 形式）。新增 `authority_has_userinfo`，在 `check_link_target` 中对 http(s) 绝对 target 的 authority 检查 `@`；`LinkResolver::make`、`resolve` 生成的 href 与 `validate_markdown_links` 的 allowlist 扫描共用该检查 | [links.mbt:L95-L134](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links.mbt#L95-L134)、[links.mbt:L169-L180](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links.mbt#L169-L180)；反例 [links_regression_test.mbt:L56-L80](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links_regression_test.mbt#L56-L80)（base 与 allowlisted URL 双向断言） |

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | [links.mbt:L95-L134](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links.mbt#L95-L134) | `authority_has_userinfo` 依赖 `://` 字面量定位 authority。`https:/user:token@host/x`、`https:user:token@host/x` 这类单斜杠/无斜杠写法不含 `://`，检查返回 false，`check_link_target` 放行；按 WHATWG 特殊 scheme 归一化，这类 URL 仍可能带 userinfo。可信调用方若把畸形 base 传给 `LinkResolver::make`，token 仍可能进入 citation。 | 红线“凭据不得写入 URL、argv、日志、缓存键或报告”；架构 §9.2 | 对 http(s) target 改为“scheme 之后、首个 `/`/`?`/`#` 之前出现 `@` 即拒绝”，不依赖 `://`；补上述两种写法的反例。 |
| minor | [validation.mbt:L131-L135](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/validation.mbt#L131-L135)、[links.mbt:L337-L339](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links.mbt#L337-L339)、[validation.mbt:L183-L197](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/validation.mbt#L183-L197) | 公开访问器 `ValidationIssue::detail`（仅经 `render()` 间接覆盖）、`LinkResolver::mode`（无任何用例调用）、`SourceExemption::cited/required/available`（仅经 `render()` 间接覆盖）仍缺直接 L0；上一轮 minor 未在 G3 范围内处理。 | core 区规范“每个公共函数配套 L0”；§13-12 | 各补最小断言（`detail()` 等于构造值；`make(Remote,...).mode()==Remote`；三个 exemption 访问器等于构造值）。 |
| minor | [frontmatter_validation.mbt:L111-L143](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/frontmatter_validation.mbt#L111-L143) | `is_rfc3339_utc` 只检查 day `1..31`，不校验月日组合/闰年（`2026-02-31T10:00:00Z` 通过格式校验），year 未限范围；由于还须与可信 `RenderContext.generated_at` 相等，实际风险受调用方约束。 | §5.3；§13-12 | 补月/日/闰年校验，或在文档注释中明确“只校验形状，日历合法性由调用方保证”。 |
| minor | [mermaid.mbt:L163-L181](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/mermaid.mbt#L163-L181) | `click`/`callback`/`onclick`/`href`/`javascript:`/`data:` 为大小写不敏感子串匹配，普通节点标签（`A[Click here]`、`B[data: mapping]`）会被拒（过拒绝，方向安全）。report §6.4 已声明为“安全优先的刻意收紧”。 | §5.3、§13-2 | 冻结前把“词出现即拒绝”写入文档注释作为显式契约，或按行首 token/词边界收窄并补正反例。 |
| minor | [links.mbt:L443-L499](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links.mbt#L443-L499) | 扫描只识别行内 `](` 目标；引用式定义（`[id]: javascript:...`）与 GFM 裸 autolink 不进入 allowlist 检查。001 `escape_text` 会转义 `[`/`:`，模型文字暂无法形成这类语法，属纵深防御缺口而非可利用通道。 | §5.3；红线“引用必须走 `evidence_id` 白名单” | 在函数文档写明“上游文本必须已经纯文本转义”，或把引用式定义/裸 autolink 纳入扫描。 |
| minor | [validation.mbt:L281-L285](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/validation.mbt#L281-L285) | `merge` 的豁免合并仍是“第一个存在者胜出”，第二份报告的 `source_exemption` 被静默丢弃；现有 merge 用例只断言“first exemption is preserved”，未覆盖双豁免。 | §5.3；§13-9（审计/诊断事实不丢） | 双豁免时保留两者（数组）或在 `render()` 显式提示丢弃；补一条双豁免用例。 |
| minor | [parse.mbt:L221](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/parse.mbt#L221) | `HeadingLevelOutOfRange(Int32)` 仍不带块路径；report §6.1 以“禁止改义 001 公开 API、`.mbti` 删除行 = 0”为依据声明偏差，理由成立。 | §5.3（可诊断失败） | 若要闭合，用**新增**变体（如 `HeadingLevelOutOfRangeAt`）而非改旧变体；本轮接受偏差。 |
| minor | [links.mbt:L423-L426](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links.mbt#L423-L426)、[mermaid.mbt:L146-L159](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/mermaid.mbt#L146-L159) | 修为“`<` + 字母”即判 raw HTML 后，`a <b`、`x<y` 这类并非合法 HTML 标签的文本仍会被拒（比修复前窄，但仍属过拒绝）；因 001 `escape_text` 已把 `<` 转成 `&lt;`，产品页面不受影响。 | §5.3、§13-2（不构成放行） | 可接受；若追求精确，要求 `<` 前为行首/空白且 tag 名后有合法终止符。 |
| minor | [moon.pkg:L1-L3](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/moon.pkg#L1-L3) | 头注释仍写 “(M1-core-document-001 subset)”，`core:document@v1` 冻结后已不准确（本任务未改 `moon.pkg`）。 | §13-12（契约/追踪与文档一致） | 主控合并簿记时顺手更新注释，非阻断。 |

## 分区核对（zone=core，§13 条目 2、3、4、5、8、12）

- **§13-2 模型绕开 `evidence_id` 制造路径/行号/HTML/链接/Mermaid 指令**：PASS。`PageIr`/`Block` 不含 path/line/link/HTML 字段；引用以 `evidence_pool` id 白名单 + `@model.Snapshot::check_evidence`（路径存在、eligible、`content_hash` 匹配）为准（[references.mbt:L71-L174](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/references.mbt#L71-L174)）；链接只由 `Evidence` 生成并二次校验 href（[links.mbt:L360-L399](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links.mbt#L360-L399)）；Mermaid 五类白名单 + 禁止 click/directive/回调/`javascript:`/`data:`/HTML（[mermaid.mbt:L198-L221](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/mermaid.mbt#L198-L221)）。未发现放行通道；发现 1/4/8 均为过拒绝或纵深防御类。
- **§13-3 模型/embedding 尝试未经预算预留**：PASS / N/A。本包不调用模型/embedding，不 import provider，`moon.pkg` 仅 `core/model`。
- **§13-4 用 Git diff/commit 代替 manifest/fingerprint**：PASS / N/A。证据有效性由调用方 `Snapshot` 的 `content_hash` 判定；本包无增量判定、不读 git。
- **§13-5 preserved/pending/placeholder/失败页永久跳过**：PASS / N/A。本包无页面状态机与缓存；5 源不足时记录结构化 `SourceExemption` + `SourcesWaived` warning，不伪造引用（[references.mbt:L137-L173](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/references.mbt#L137-L173)），与产品规格 §8.2 一致。
- **§13-8 新增非产品所需公共 Port、全局状态、隐式环境开关、插件体系**：PASS。新增公开面仅为值类型、校验函数与 `LinkResolver`；无 `let mut`、`Ref`、单例、环境开关，唯一模块级 `let` 为只读常量 [`min_distinct_sources`](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/references.mbt#L11)。
- **§13-12 契约版本、追踪矩阵、实测证据**：PASS（附 minor 2/9）。`.mbti` 相对 001 删除行 0、新增 141，未手改；`task.md §7`、`report.md`、`checklist.md` 记录实测命令/退出码/用例数/偏差，`report.md §6` 偏差与 §8 G3 修复记录齐全，无“占位/TODO”；`core:document@v1` 在 `INDEX.md` 的登记属主控合并簿记，不在本任务 `paths_write`。
- **§13-11（附加）恶意输入夹具**：PASS。深嵌套 64/65、`page_id` 路径形态、未知 evidence、hash 不匹配、`javascript:`/`data:`/HTML/远程图片、Mermaid click/init/HTML，以及本轮新增的 userinfo 与 blockquote/箭头正例均有 L0。

## 依赖方向与纯度

- [moon.pkg](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/moon.pkg) 仅 import `hnlyxiaobing/moonwiki/src/core/model`（`.mbti` 另含标准库 `core/debug`）；无 `app`/根 `api`/`cli`/`platform`/`eval`。
- 全包 grep 无 `@fs`/`@env`/`@net`/`@time`/`@random`/`now()`；时间、commit、证据、快照、remote base、相对前缀全部由调用方注入（[links.mbt:L256-L333](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links.mbt#L256-L333)）。
- 同输入同输出：报告按固定遍历序追加，Mermaid 行归一化，L0 以 `Eq` 与 `render()` 字节稳定性断言（`validation_test.mbt:89-96`、`references_test.mbt:306-314`、`links_test.mbt:282-289`、`mermaid_test.mbt:149-162`、`frontmatter_validation_test.mbt:333-340`）。

## 测试审查

- 包内 118 个 L0 全部通过；四类校验的关键不变量均有直接用例：fact 无证据 / inference 显式通过 / 未知 id / hash 不匹配 / 5 源通过/豁免/不足/重复只计一次（[references_test.mbt:L116-L314](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/references_test.mbt#L116-L314)）；三档链接、remote 缺 commit、危险 base/prefix、远程图片、白名单外链接、`javascript:`/`data:`（[links_test.mbt:L32-L289](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/links_test.mbt#L32-L289)）；frontmatter 缺字段/类型/slug/order/generated_at/sources 规范序/系统字段覆盖/未知字段（[frontmatter_validation_test.mbt:L58-L340](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/frontmatter_validation_test.mbt#L58-L340)）；Mermaid 五类、click/init/callback/HTML/URI、确定性与围栏（[mermaid_test.mbt:L13-L180](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/mermaid_test.mbt#L13-L180)）。
- 期望失败均返回 `Result` 或进入 `ValidationReport`，测试用 `match` 检查；源码无 `panic`/`abort`/`try!`；`abort` 只出现在测试夹具不可达分支与“期望失败却成功”的断言分支（`helpers_test.mbt` 有注释说明），符合红线。
- 缺口：发现 2 的三个访问器族无直接用例；发现 1 的单斜杠 userinfo 无反例。

## 测试期望变更审计（第 8 步）

- `git diff --name-status main..HEAD -- 'src/core/document/*_test.mbt'`：7 个全部为 `A`（frontmatter_validation / links / links_regression / mermaid / parse_hardening / references / validation），**无任何既有测试文件被修改或删除**。
- 001 既有测试 `frontmatter_test.mbt`、`parse_test.mbt`、`render_test.mbt`、`ir_test.mbt`、`helpers_test.mbt` 均不在 diff 中；G3 修复提交 `b7027d7` 只改 `links.mbt` 并新增 `links_regression_test.mbt`，未动任何既有断言（`git show --stat b7027d7` 已核对）。
- 行为变化（`InvalidClaimKind`/`UnknownBlockType` 携带块路径、`InvalidEvidenceId` 区分空/控制字符、JSON 深度语义、`page_id` 路径校验）均由新增 `parse_hardening_test.mbt` 锁定；报告 §6.2 已声明 payload 文本格式变化，签名未变，001 既有断言只匹配稳定关键词且全部通过。不存在“改测试掩盖缺陷”。
- 结论：PASS。

## 七项红线探针

1. **abort/panic 位置**：PASS。非测试源码 grep 无 `abort`/`panic`/`try!`；所有 `abort` 位于 `*_test.mbt` 夹具与断言分支，README/注释中的 “never panics” 与实现一致。
2. **模块级可变状态/全局单例**：PASS。模块级仅只读 `let min_distinct_sources = 5`（[references.mbt:L11](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/references.mbt#L11)），无 `let mut`/`Ref`/单例。
3. **凭据进入 URL/日志/缓存**：PASS（附 minor 1）。包内不读取凭据、不写日志/缓存键；标准 userinfo 已在 base 与最终 href 两处拒绝，单斜杠畸形 URL 仍有残余缺口（可信调用方前提）。
4. **公共 `.mbti` 泄漏第 5 类 Port、provider、实验 runtime**：PASS。[pkg.generated.mbti](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-document-002/src/core/document/pkg.generated.mbti) 仅暴露 document 值类型、`@model` 值与 `@debug.Debug` derive；无 Port/provider/异步 runtime。
5. **关键事件丢失（sink 失败返回错误）**：PASS / N/A。本包无事件/sink/进度代码；`ValidationReport` 是纯值，error/warning 全量保留（`merge` 的 exemption 合并见 minor 6）。
6. **警告被忽略或压制**：PASS。无 `#[allow]`/warn 压制；`moon check -d` 退出 0，门禁以 `check --deny-warn` 为唯一口径，`fmt --check` 通过。
7. **Recording/Replay miss/重复消费/脚本耗尽**：PASS / N/A。本包无 Recording/Replay；`parse_mermaid`/`validate_*`/`LinkResolver` 的失败均显式返回 `Err` 或进入阻断级 report，不会静默产出坏图/坏链接。

## 总结

`core:document@v1` 按 additive 方式实现（`.mbti` 删除行 0），19 个变更文件全部在白名单内，门禁、`moon check -d`、包内 118 与全仓 433 个用例、依赖审计均可复现通过；上一轮 major（裸 `>` 误判 raw HTML）与 userinfo 凭据项已读源码并复跑 L0 确认真实修复，无 blocker/major，剩余 9 条为覆盖、诊断与纵深防御类 minor。
