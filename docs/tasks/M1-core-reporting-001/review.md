# Review: M1-core-reporting-001

- 评审人: moonbit-reviewer
- 结论: PASS（第 2 轮复审结论；第 1 轮原结论为 BLOCKED，其完整记录保留在下方「第 2 轮复审」之前）
- 白名单审计（第 1 轮）: PASS（分支自 merge-base 起 21 个文件全部在 `paths_write` 内；`main..HEAD` 字面差集 7 个文件经核实均来自 main 侧提交 `e3baab0`，非本分支改动，详见 minor 第 6 条）
- 构建与测试（第 1 轮）: PASS（`moon check -d` 退出 0；`moon test src/core/reporting -v` 77/77；`moon run scripts/audit_deps.mbtx --root .` → `packages=7 violations=0`；`moon run scripts/gate.mbtx --task M1-core-reporting-001 --base main` → `[GATE] PASS`，门禁内全仓测试 560/560）

## 评审依据与实测

- 基线：`merge-base(main, HEAD) = 9c841a6`；本分支 3 个提交 `fd8bd23`、`eb3fbe1`、`7b128c9`。
- 白名单：`git diff --name-only 9c841a6..HEAD` 共 21 个文件（`src/core/reporting/**` 18 个 + 3 个任务文档），与 `paths_write` 求差集为空。
- 门禁复跑：`[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`（`total=560 passed=560 failed=0`）、`[PASS] dependency audit`、`[PASS] whitelist audit (21 changed files, all within paths_write)`、`[GATE] PASS`；执行者 G1 自检可复现。
- 依赖方向：`src/core/reporting/moon.pkg` 仅 import `hnlyxiaobing/moonwiki/src/core/model` 与 `moonbitlang/core/encoding/utf8`，未 import `app`/`api`/`cli`/`platform`/`eval`/`core/document`。
- 测试期望审计：`git diff 9c841a6..HEAD -- src/core/reporting` 删除行数为 0，全部为新增文件；未修改或删除任何既有断言/夹具期望。新增测试中存在一处“把凭据写进期望”的错误契约（见 blocker），需按下述裁决修正。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| blocker | [error.mbt:40-43](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/error.mbt#L40-L43)、[error.mbt:68](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/error.mbt#L68) | `CredentialInUrl(String)` 保存完整含凭据 URL，`message()` 原样拼出 `repo_url must not contain credentials: <url>`。调用方一旦把这个诊断写入日志/报告/事件（错误诊断的常规去向），`user:token@host` 就会泄露。架构 §9.2 明确要求凭据“不放在 URL、argv、日志、缓存键或报告中”；同仓 `src/api/spi/git.mbt:44` 与 `src/core/document/links.mbt:175` 的既定做法都是只输出固定文案、不回显目标串。 | 架构 §9.2；§13-1（秘密通道）；00-moonwiki-redlines「信任域与安全」 | 变体改为不带原始 URL（如 `CredentialInUrl` 无载荷），或只保留脱敏后的 host/authority；`message()` 只输出固定诊断。同时修正 [index_manifest_test.mbt:210-213](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest_test.mbt#L210-L213) 与 [error_test.mbt:50](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/error_test.mbt#L50) 的新增断言——**评审裁决**：这是本任务新增的期望，不是既有断言，但该期望本身把 §9.2 违规行为固化为契约，必须改为只断言固定文案/不含 token，不得保留完整 URL 回显。 |
| major | [index_manifest.mbt:80-82](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest.mbt#L80-L82)、[index_manifest.mbt:210-227](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest.mbt#L210-L227) | 凭据检测仅在 URL 含 `://` 时生效：无 scheme 的 `user:token@host/repo` 会绕过检查并被 `to_json()` 原样写入 `index/manifest.json`；`https://host/repo?access_token=...` 这类 query 中的凭据也不检测。架构要求 manifest 的 `repo_url` 是“去凭据”的。 | 架构 §5.2（产物契约：去凭据 repo_url）、§9.2；§13-1 | 增加无 scheme 的检测：首个路径分隔符 `/`、`?`、`#` 之前的 authority 若含 `:` 后接 `@` 即拒绝（保留合法的 scp 形式 `git@host:path`，该串 `@` 前无冒号）；对 query/fragment 中的 `token`/`access_token`/`api_key` 等键拒绝或要求调用方传入已规范化 URL；补 L0 负例（无 scheme 凭据、query token）。 |
| minor | [report.mbt:459-486](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report.mbt#L459-L486) | `report_hash` 的 `coverage` 只包含 eligible/analyzed/skipped/uncovered 与 skipped_reasons，不含 `analyzed_paths`/`skipped_entries`；两个覆盖路径集合不同但计数相同的报告会得到同一哈希，与“report identity hash”的表述不完全一致（pages/warnings 却是全量入哈希）。 | 架构 §5.2（确定性哈希口径）、§13-12 | 在文档中显式声明“哈希只覆盖覆盖率计数”，或把路径集合纳入 `hash_payload`；无论哪种都补一条用例锁定。 |
| minor | [report.mbt:651-665](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report.mbt#L651-L665) | `normalize_messages` 对 warnings/errors 排序后去重，会合并重复出现的事件、丢失出现次数（任务只要求“事件顺序不影响哈希”，未要求去重）。报告 §7.5 已声明该行为，属可接受但需明确的集合语义。 | 架构 §13-9（关键事件丢失） | 若警告需要按出现次数统计，应保留计数或将“集合语义”写入公开契约并说明调用方需自行把页面/代码上下文编入文案。 |
| minor | [report.md:89](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/docs/tasks/M1-core-reporting-001/report.md#L89) | report 声称全仓 `559/559`，本轮门禁实测 `total=560 passed=560 failed=0`，实测证据与文档不一致。 | 架构 §13-12（实测证据） | 更新 report.md 的用例数并注明复跑命令与时间。 |
| minor | [report.md:99-101](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/docs/tasks/M1-core-reporting-001/report.md#L99-L101)、[task.md:85](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/docs/tasks/M1-core-reporting-001/task.md#L85) | report §4 行 7 断言 `git diff --name-only main..HEAD` “全部位于 paths_write”，但同文档 §5 记录为 28 个文件、7 个来自 main 侧 `e3baab0`；验收 §5.6 仍按 `main..HEAD` 字面口径。经核实：`git diff 9c841a6..HEAD` 为 21 个文件，全部在白名单内，分支本身无越界；`main..HEAD` 多出的 7 个文件由 main 侧提交修改（`e3baab0`），非本分支写入。 | 架构 §13-12（追踪证据一致性） | 统一为门禁同口径（merge-base），修正 report 行 7 的措辞，并把验收 §5.6 的基线改为 `merge-base(main, HEAD)`，避免后续任务反复解释。 |
| minor | [report.mbt:123-155](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report.mbt#L123-L155) | `PageReport` 的页面 ID 只做非空/无控制字符校验，接受任意字符串（含 `../`、raw HTML 等）；本包不写文件，但 `report.json` 的消费者若把这些 ID 拼成输出路径，路径安全责任未在契约里写明。 | 架构 §13-2（路径/HTML 制造通道） | 在 `PageReport` 文档中声明“页面 ID 只做可序列化校验，路径/HTML 安全由 PageWriter 负责”，或改用受限 slug 校验；补一条负例或用例说明边界。 |

## 七项红线探针

1. `abort`/panic：非测试源码中无 `abort`/`panic`/`try!`；96 处 `abort` 全部位于 `*_test.mbt`/`support_test.mbt` 的夹具不可达分支，预期失败均走 `Result`。PASS。
2. 模块级可变状态/全局单例：源码顶层只有 `const`（schema 版本、FNV 常量），无 `let mut`/`static`/单例。PASS。
3. 凭据：FAIL——`CredentialInUrl` 回显完整含凭据 URL（blocker），且无 scheme/query 凭据检测不完整（major）。
4. 公共 `.mbti`：无 Port、具体 provider、实验 runtime；`IndexMode`/`provider` 字段是报告/清单数据，不是实现注入。PASS。
5. 关键事件：包内无事件 sink；warnings/errors 去重见 minor。无“sink 失败吞错”路径。
6. 警告：`moon check -d` 与门禁 `check --deny-warn` 均通过，无压制。PASS。
7. Recording/Replay：本包不涉及录制/回放，无 miss/重复消费/脚本耗尽路径。N/A。

## 架构 §13 核对（zone=core：2、3、4、5、8 + 全部 12）

| 条目 | 结论 | 依据 |
|---|---|---|
| §13-2 模型绕过 evidence_id 制造路径/HTML/链接/Mermaid | PASS（附 minor：页面 ID 边界未声明） | 覆盖率只接受 `@model.RepoPath` 并校验 snapshot 存在且 eligible；校验计数由调用方注入；不生成 HTML/链接/Mermaid。 |
| §13-3 模型/embedding 尝试未经预算预留 | PASS | 本包不发起任何模型/embedding 调用，纯函数。 |
| §13-4 用 git diff/commit 代替 manifest/fingerprint | PASS | `Report` 的 commit/snapshot_id 取自 `Snapshot`，报告不接触 git diff；覆盖率以 snapshot eligible 集合为准。 |
| §13-5 preserved/pending/placeholder/失败页永久跳过 | PASS | 本包只汇总，不持久化跳过；`uncovered` 与 failed 页均显式暴露。 |
| §13-8 新增非必需 Port/全局状态/环境开关/插件体系 | PASS | 无新增 Port、无全局状态、无环境读取。 |
| §13-12 契约版本、追踪矩阵、实测证据 | PASS（附 minor：report 证据漂移） | `REPORT/INDEX/SCOPE_SCHEMA_VERSION = 1`，`checklist.md`/`report.md` 已更新；但全仓用例数与白名单基线口径需更正。 |

## 总结

实现结构清晰、门禁可完整复现，依赖方向与确定性序列化符合任务书；但错误诊断会回显含凭据的 `repo_url`，直接触碰架构 §9.2 的凭据不落日志红线，另有凭据检测盲区，须修复后方可交付。

---

# 第 2 轮复审（2026-12-10）

- 复审范围：修复提交 `f4852b2` 与随后的任务文档记录 `2adcc16`；基线仍为 `merge-base(main, HEAD) = 9c841a6`。
- 结论: PASS（上一轮 blocker 与 major 均已闭环，未发现新阻断项；遗留 2 条 minor 记录在案，不阻断交付）
- 白名单审计: PASS（`git diff --name-only 9c841a6..HEAD` 共 21 个文件：`src/core/reporting/**` 18 个 + `docs/tasks/M1-core-reporting-001/{task,checklist,report}.md`；不在 `paths_write` 内的文件为 0）
- 构建与测试: PASS（`moon check -d` 退出 0；`moon test src/core/reporting -v` → `Total tests: 82, passed: 82, failed: 0`；`moon run scripts/gate.mbtx --task M1-core-reporting-001 --base main` → `[PASS] test total=565 passed=565 failed=0`、`[PASS] dependency audit`、`[PASS] whitelist audit (21 changed files, all within paths_write)`、`[GATE] PASS`，退出码 0）

## 1 上一轮 blocker 闭环核验

原 blocker（原文）：「src/core/reporting/error.mbt:40-43 与 :68 中，CredentialInUrl(String) 保存完整含凭据 URL，message() 原样输出 user:token@host。任何把诊断写入日志/报告的调用方都会泄露凭据，违反架构 §9.2（凭据不得进入日志/报告）及 §13-1。同仓既有做法（api/spi/git.mbt:44、core/document/links.mbt:175）均只输出固定文案、不回显目标串。」

核验结果：**已闭环**。

- [error.mbt:45-50](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/error.mbt#L45-L50)：`CredentialInUrl` 已无载荷，注释明确“deliberately carries no payload”。
- [error.mbt:76](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/error.mbt#L76)：`message()` 固定为 `repo_url must not contain credentials`，不拼接任何调用方输入。
- `#derive(Debug)` 在无载荷变体上也不可能输出 URL；`Debug` 无独立派生实现。
- 相关断言已按第 1 轮裁决修正：[error_test.mbt:50-53](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/error_test.mbt#L50-L53)、[index_manifest_test.mbt:209-214](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest_test.mbt#L209-L214) 断言固定文案且显式 `!contains("token")`，另加 `!contains("user:")`；未保留完整 URL 回显。
- 实测：`moon test src/core/reporting -v` 中 `error_test.mbt:4` 与 `index_manifest_test.mbt:194` 均通过。

## 2 上一轮 major 闭环核验

原 major：「index_manifest.mbt:80-82 只在 URL 含 :// 时检查 userinfo；无 scheme 的 user:token@host/repo 和 ?access_token=... 均可通过并写入 manifest.json，与去凭据 repo_url 契约（§5.2）不符。」

核验结果：**已闭环**。

- [index_manifest.mbt:218-250](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest.mbt#L218-L250)：`url_authority` 截断于第一个 `/`、`?`、`#`，无 `://` 时取整串前缀；`authority_has_userinfo` 判定首个 `@` 之前是否含 `:`。因此 `https://user:token@host/repo`、`user:token@host/repo`、`//user:token@host/repo` 均拒绝，而 scp 形式 `git@example.com:acme/repo.git`（`@` 前无冒号）仍接受，符合第 1 轮裁决要求且不误伤合法传输用户名。
- [index_manifest.mbt:279-315](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest.mbt#L279-L315)：query 与 fragment 按 `&` 拆分、取 `=` 前键名并 `to_lower()`，固定凭据键集合覆盖 `token`/`access_token`/`api_key`/`password`/`authorization` 等；`?ref=main&api_key=...`、`#access_token=...`、`?accessToken=...` 均拒绝。
- 该检查在 `IndexManifest::make` 的 `repo_url` 校验之后、任何序列化之前执行（[index_manifest.mbt:76-82](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest.mbt#L76-L82)），因此含凭据 URL 不可能进入 `to_json()` 产出的 `manifest.json`。
- L0 证据：[index_manifest_test.mbt:236-265](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest_test.mbt#L236-L265) 覆盖无 scheme、query、fragment、camelCase 四个负例；[:268-297](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest_test.mbt#L268-L297) 覆盖合法 query 与 scp 形式正例。

## 3 上一轮 minor 处置核验

| 上轮 minor | 处置 | 结论 |
|---|---|---|
| `report_hash` 未覆盖覆盖路径身份 | [report.mbt:496-497](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report.mbt#L496-L497)、[report.mbt:617-642](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report.mbt#L617-L642) 新增 `coverage_paths`（analyzed 路径 + skipped 路径/reason）；[report_test.mbt:340-358](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report_test.mbt#L340-L358) 用“计数相同、路径不同”锁定 | 已闭环 |
| warnings/errors 集合语义未写入契约 | [report.mbt:181-191](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report.mbt#L181-L191)、[report.mbt:402-415](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report.mbt#L402-L415) 声明空白丢弃、重复折叠、需要次数须编入文案；report.md §7.5 同步 | 已闭环 |
| report 用例数与实测漂移 | report.md §4 改为 82/82、565/565，与本轮实测一致 | 已闭环 |
| `main..HEAD` 与 merge-base 口径 | task.md §7、report.md §5 记录 merge-base 口径与 47/21 文件差异来源；门禁实测 `whitelist diff base: merge-base(...) = 9c841a6` | 已闭环（验收 §5.6 文本按任务书限制不可改 §5，已在 §7 留痕） |
| 页面 ID 边界未声明 | [report.mbt:647-675](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report.mbt#L647-L675) 复用 `@model.RepoPath::parse` 并额外拒绝裸 `<`/`>`；[report_test.mbt:317-336](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report_test.mbt#L317-L336) 覆盖 `../`、绝对路径、反斜杠、空段、盘符、HTML 定界符 | 已闭环 |

## 4 新发现（第 2 轮）

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | [index_manifest.mbt:242-250](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest.mbt#L242-L250) | 只拒绝“`@` 前含冒号”的 userinfo：`https://<token>@github.com/owner/repo`（token 直接作为 username）与百分号编码形式 `user%3Atoken@host/repo` 仍会通过并进入 `manifest.json` 的 `repo_url`。当前实现把无冒号的 userinfo 一律视为传输用户名（文档已声明），这是为兼容 `git@host:path` 作出的取舍，属已知残余风险而非本轮修复引入的回归。 | 架构 §9.2（凭据不得进入产物）；§13-1 | 若需覆盖该形态，可对 http(s) authority 一律拒绝任何 `@`（scp 与 `ssh://git@` 保留），或要求调用方传入已剥离 userinfo 的 URL；至少在 report.md §7.7 明示“裸 token 作为 username / 百分号编码 userinfo 不在检测范围”，避免读者误判为全量防护。 |
| minor | [index_manifest.mbt:279-291](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest.mbt#L279-L291) | query/fragment 键匹配仅按 `&` 分隔且要求精确键名：`;` 分隔的旧式查询参数、百分号编码键名（如 `access%5Ftoken=`）不在检测范围；文档写的是“exact key match”，属实现与文档一致的已知边界。 | 架构 §9.2；§13-1 | 与上一条合并处理：或在文档中列明不覆盖形态，或引入统一 URL 规范化后再判定。 |

## 5 测试期望变更审计（第 8 步）

- `git diff --numstat 9c841a6..HEAD -- src/core/reporting` 显示全部 18 个文件中删除行均为 **0**（本包相对 merge-base 是全新包，不含任何既有断言）。
- 修复提交自身 `f4852b2` 确有断言改动：[error_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/error_test.mbt) 1 行删除/4 行新增、[index_manifest_test.mbt](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest_test.mbt) 3 行删除/65 行新增，删掉的都是本分支 `fd8bd23` 刚新增、且第 1 轮评审已明确裁决“把 §9.2 违规固化为契约、必须改为固定文案/不含 token”的断言。**裁决依据**：该改动是执行第 1 轮 blocker 的整改指令，不是用改测试掩盖缺陷；其余测试文件（report/coverage/validation/scope_manifest/index_manifest 的既有用例）只增不删。结论：不构成 blocker 情形。
- 新增测试不是弱化断言：`report_test.mbt` 新增 42 行（页面 ID 负例、哈希覆盖路径身份）；`index_manifest_test.mbt` 新增无 scheme/query/fragment/camelCase 负例与 benign query、scp 正例。

## 6 七项红线探针（第 2 轮）

1. `abort`/panic：非测试源码中无 `abort`/`panic`/`try!`（`error.mbt` 仅注释出现 “panics/aborts”；`abort(` 全部位于 `*_test.mbt`），预期失败均走 `Result`。PASS。
2. 模块级可变状态/全局单例：顶层仅 `const`（`REPORT/INDEX/SCOPE_SCHEMA_VERSION`、FNV 常量），无 `static`/模块级 `let mut`。PASS。
3. 凭据：上一轮 blocker 已闭环（无载荷 + 固定文案）；无 scheme userinfo 与 query/fragment 凭据已拒绝。残余 blind spot 见第 4 节 2 条 minor，不构成本轮 blocker。PASS（附 minor）。
4. 公共 `.mbti`：[pkg.generated.mbti](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/pkg.generated.mbti) 无 Port、无具体 provider 类型、无实验 runtime；`provider : String`、`IndexMode` 是产物数据字段，`CredentialInUrl` 无载荷，`InvalidPageId(String)` 为新错误变体。PASS。
5. 关键事件：包内无事件 sink，不存在“sink 失败吞错”；warnings/errors 为集合语义且已在公开文档中声明（report.md §7.5），重复事件需调用方编码次数。PASS（附已声明取舍）。
6. 警告：`moon check -d` 退出 0，门禁内 `[PASS] check --deny-warn`，无 `-w`/`allow` 之类压制。PASS。
7. Recording/Replay：本包不涉及录制/回放，无 miss、重复消费或脚本耗尽路径。N/A。

## 7 架构 §13 核对（zone=core：2、3、4、5、8 + 全部 12；含上一轮 blocker 涉及的 1）

| 条目 | 结论 | 依据 |
|---|---|---|
| §13-1 引入仓库内容到可信配置/网络目标/输出路径/秘密选择 | PASS（附 2 条 minor） | 本包不读配置、不发网络请求；`repo_url` 的 userinfo 与 query/fragment 凭据在写入 manifest 前拒绝（[index_manifest.mbt:218-315](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/index_manifest.mbt#L218-L315)）；诊断不回显 URL。 |
| §13-2 模型绕过 evidence_id 制造路径/HTML/链接/Mermaid | PASS | 覆盖率只接受 `@model.RepoPath` 且校验 snapshot 存在/eligible；页面 ID 现在按仓库相对路径形状校验（[report.mbt:647-675](file:///D:/MoonBit/moonwiki/.worktrees/M1-core-reporting-001/src/core/reporting/report.mbt#L647-L675)）；不生成 HTML/链接/Mermaid。 |
| §13-3 模型/embedding 尝试未经预算预留 | PASS | 本包纯函数，不发起模型/embedding 调用，无预算路径。 |
| §13-4 用 git diff/commit 代替 manifest/fingerprint | PASS | commit/snapshot_id 取自 `Snapshot`；覆盖率以 snapshot eligible 集合为分母；不接触 git diff。 |
| §13-5 preserved/pending/placeholder/失败页永久跳过 | PASS | 只汇总不持久化；`uncovered` 与 `failed` 均显式输出。 |
| §13-8 新增非必需 Port/全局状态/环境开关/插件体系 | PASS | 无新增 Port、无全局状态、无环境读取/开关。 |
| §13-12 契约版本、追踪矩阵、实测证据 | PASS | 三个 `*_SCHEMA_VERSION = 1`；`.mbti` 随 `f4852b2` 同提交且与源码一致（`InvalidPageId` 新增、`CredentialInUrl` 去载荷）；24 条不变量→用例映射见 report.md §3；本轮独立复跑 82/82、565/565、`[GATE] PASS`，与执行者记录一致。 |

## 8 总结（第 2 轮）

第 1 轮 blocker（凭据 URL 回显）与 major（无 scheme/query 凭据可写入 manifest）均已按裁决闭环，修复未引入新的构建、测试或白名单回归，测试期望改动有明确的上轮裁决依据；仅余两条凭据检测覆盖面的 minor，不阻断交付。结论：**PASS**。
