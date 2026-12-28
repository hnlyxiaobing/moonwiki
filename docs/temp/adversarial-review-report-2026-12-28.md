# MoonWiki Bug 扫描审计报告 — 对抗性复核结论

- 复核日期：2026-12-28
- 复核对象：《对下面这份项目bug扫描审计的报告做对抗性审查…》所附 27 项已确认 BUG（BUG-001～027）+ 4 项待裁决风险（RISK-01～04）
- 复核基线：HEAD `2605354`（`v0.3.1-1-g2605354`），工具链 `moon 0.1.20261218` / `moonc v1.0.0-rc3`，Windows x86_64
- 复核方式：逐条回到当前源码取证（调用链可达性、测试锁定情况、受控规格原文、MoonBit stdlib 切片语义），对可安全修复项直接实施第一性原理修复并补回归测试；两条只读复核支线分别覆盖 P2 与 P3/P4，结论已交叉合并
- 工作区前提：审查开始前工作区存在 **14 个与本复核无关的预存脏文件**（`scripts/testdata/citation_acceptance` 下 6 个 `.mbt` 被删注释导致行号漂移、`scripts/testdata/audit_deps` 下 6 个 `moon.pkg` 单行变化、`src/core/plan/dependency.mbt` 与 `structure_coverage.mbt` 仅删文档注释）。这些文件**不是本次复核修改**，且会使工作区直接 `moon test src/cli` 在 `generator_compat`/`citation_acceptance` 处 panic（报告 §1 已记录）。全量门禁验证时使用 `git stash push -- <上述14路径>` 临时还原到 HEAD，验证后 `git stash pop` 原样归还。

---

## 1. 总体裁决

| 裁决 | 数量 | 条目 |
|---|---:|---|
| **CONFIRMED（证据成立）** | 24 | BUG-001/002/003/004/005/006/008/009/010/011/012/013/014/015/016/017/018/019/020/021/022/024/025/026/027 中除特别修正外的主体主张 |
| **CONFIRMED 但定级/影响需修正** | 3 | BUG-007（PARTIAL：机制成立但 `update --single-file` 在解析期已被拒，真实残留面仅“先 generate --single-file 再普通 update”）；BUG-013（机制成立，但 `${CI_JOB_TOKEN}` 进 URL 是 GitLab 官方一次性 token 模式，实际严重度低于长期凭据，仍违反项目“token 不进 argv/落盘”红线）；BUG-026（成立但报告“512 截断拆代理对”的说法不精确：rc3 `clamped_view` 会把代理半片夹成空区间，不会产生孤立代理对，只是丢字） |
| **PARTIAL / 需契约裁决** | 4 | RISK-01（代码级跨进程竞态成立，可利用性未压测）；RISK-02（仅 `done` journal 写失败语义成立；“committed 顺序违反 WAL”不成立——`committed` 本就是 apply 前标记，现有前滚恢复自洽）；RISK-03（代码行为与 AC-10 一致、与 `system-architecture.md:605` 冲突，**需 ADR 裁决**，不能直接改拒绝）；RISK-04（CWD 读取机制成立，是否为缺陷取决于“仓库配置归属 CWD 还是 source”的契约定义） |
| **REFUTED（完全推翻）** | 0 | 无 |

**关键前提核验（MoonBit 字符串切片）**：审计报告关于“非 BMP 字符被 `raw[i:i+1]` 删除”的前提经 stdlib 源码证实：MoonBit `String` 为 UTF-16 码元串，`"🎉".length()==2`；括号切片绑定 `String::clamped_view`，其文档明确 “never cuts a surrogate pair”，代理半片切片结果为 `""`（见 `~/.moon/lib/core/builtin/stringview.mbt` 与 `intrinsics.mbt`）。因此按码元 `i=i+1` 步进并拼接 `s[i:i+1]` 会**静默删除整个非 BMP 字符**；安全写法是 `for c in s` 迭代标量 `Char`。

**结论**：审计报告整体质量高，27 项 BUG 无一项属虚构；少数条目存在行号漂移、影响面放大或规格冲突未裁决的问题（已在下文修正）。“存在严重问题、不建议发布”的总体判断在 P1 四项修复前成立；其中 BUG-001/004 已在本次复核中修复并回归，BUG-002/003 仍需按开发方案完成。

---

## 2. 本次已实施的修复（7 项，均带回归测试）

> 所有修改遵循最小范围、不删/不放宽既有断言；唯一调整的旧测试是 `validate_config_test.mbt` 中一个**本来就在断言 BUG-001 假通过**的夹具（给它补一个合法 wiki 页以保留其“exclude 策略不影响 validate”的原始测试意图），并新增更强的空目标回归。

### 2.1 BUG-001（P1）validate 缺失/空 wiki 假通过 — 已修复

- 根因复核：[commands.mbt](file:///d:/MoonBit/moonwiki/src/cli/commands.mbt) 原 `fs.list_dir(f.out)` 遇 `NotFound` 直接 `return Ok`；`page_pairs` 为空时 `session.validate` 与占比门禁对空集空泛通过，`effective_ok=true`。
- 修复：
  - 新增 `emit_validate_no_targets(...)`：缺失目录或扫描后 0 个非 auxiliary 页面时，统一输出 `error:` 诊断、人类摘要 `pages: 0 / error_pages: 1 / is_ok: false`，`--json` 输出 `exit_status:6, is_ok:false, pages:0`，返回 `ValidationIssues`（exit 6）。
  - `NotFound` 分支与 `page_pairs.length()==0` 分支均 fail-closed。
- 回归（[cli_test.mbt](file:///d:/MoonBit/moonwiki/src/cli/cli_test.mbt)）：
  - `validate with an empty/missing wiki page set fails closed with exit 6`
  - `validate empty wiki --json emits a failed run_finished summary`
  - `validate wiki containing only auxiliary pages fails closed`（非 strict 与 `--strict` 双参数）
- 旧夹具调整：[validate_config_test.mbt](file:///d:/MoonBit/moonwiki/src/cli/validate_config_test.mbt) 原用例在 FakeFS 无 wiki 时断言 exit 0（正是假通过），补 `wiki/good.md` 合法页以保留其 exclude 策略测试意图。
- 备注：FakeFileSystem 的 `list_dir` 对缺失目录返回 `Ok([])` 而非 `NotFound`，故黑盒测试中“缺失”与“空”同走空页集守卫；真实 FS 的 `NotFound` 分支由代码同构覆盖，建议后续在真实 CLI 冒烟中再验证一次。

### 2.2 BUG-004（P1）不可信 `.moonwiki.toml` 可将产物写入 `.git`/`.moonwiki` — 已修复（双层防护）

- 根因复核：`project.output` 值域只查相对路径/盘符/`..`；`resolve_output_target` 段校验不识别 `.git`/`.moonwiki`；发布事务只防 reparse 不防真实 `.git` 目录。
- 修复：
  - 配置层 [config.mbt](file:///d:/MoonBit/moonwiki/src/app/usecases/config.mbt)：新增 `config_output_forbidden_segment`，`project.output` 任一段（大小写不敏感）为 `.git` 或 `.moonwiki` 即 `validate_config_value` 报错；仓库配置加载时该值不应用（`valid=false` + warning）。
  - CLI 路径层 [output_path.mbt](file:///d:/MoonBit/moonwiki/src/cli/output_path.mbt)：`resolve_output_target` 在区分相对/绝对路径前扫描全部段（跳过盘符段），拒绝 `.git`/`.moonwiki`，覆盖显式 `--out` 与仓库配置应用后的同一出口。
- 回归：
  - [facades_test.mbt](file:///d:/MoonBit/moonwiki/src/app/usecases/facades_test.mbt) 值域表新增 `.git`、`.git/refs/heads`、`.GIT/hooks`、`foo/.git/objects`、`.moonwiki`、`.moonwiki/state.json` 拒绝，并锁定 `.github/wiki` 合法（防误伤）。
  - [output_path_test.mbt](file:///d:/MoonBit/moonwiki/src/cli/output_path_test.mbt) 新增 `.git`/`.GIT`/`.moonwiki`/Windows 绝对路径等 8 个拒绝用例与 `.github`/`repo.git` 放行用例。
  - 新增白盒 [project_config_security_wbtest.mbt](file:///d:/MoonBit/moonwiki/src/cli/project_config_security_wbtest.mbt)：恶意配置在 `load_project_config` 层 `valid=false`、`output=None` 且 warning 点名 `project.output`；普通 `docs/wiki` 正常应用。

### 2.3 BUG-018（P3）引用规范化删除 emoji/生僻字 — 已修复

- 根因复核：[citation_normalize.mbt](file:///d:/MoonBit/moonwiki/src/core/document/citation_normalize.mbt) `cn_cleanup_erased_text` 两段 `while i<m` 按 UTF-16 码元 `raw[i:i+1]` 拼接，非 BMP 代理半片切片为空串。
- 修复：改为 `for c in raw` 标量迭代 + 延迟空格状态机（多空格折叠、标点前空格丢弃的既有语义不变），删除全部码元切片。
- 回归：[citation_normalize_test.mbt](file:///d:/MoonBit/moonwiki/src/core/document/citation_normalize_test.mbt) 新增 `citation normalize preserves non-BMP characters (emoji, CJK Ext-B) while erasing ids`，断言 `🎉` 与 `𠮷` 逐字保留、裸 id 被擦除、evidence 合并正确。

### 2.4 BUG-025（P4）pyproject 依赖数组解析删除非 BMP 字符 — 已修复

- 根因复核：BUG 所指为 [core/graph/dependency.mbt](file:///d:/MoonBit/moonwiki/src/core/graph/dependency.mbt) 的 `parse_toml_array_items`（注意：与工作区预存脏文件 `src/core/plan/dependency.mbt` 是**不同文件**，该文件相对 HEAD 无逻辑 diff）。
- 修复：状态机整体改为标量 `Char` 迭代（StringBuilder 累积），等价保留双引号 `\` 转义跳字符、单引号字面量、`#` 注释跳到换行、嵌套 `[`/`{}` 深度与逗号分隔语义；末尾对“引号未闭/转义悬挂”都报 unterminated。
- 回归：新增 [dependency_unicode_wbtest.mbt](file:///d:/MoonBit/moonwiki/src/core/graph/dependency_unicode_wbtest.mbt)：emoji 路径项与 `𠮷` 项完整保留；引号内逗号不拆项。

### 2.5 BUG-026（P4）git 诊断脱敏删除非 BMP 字符 — 已修复

- 根因复核：[security.mbt](file:///d:/MoonBit/moonwiki/src/platform/git/security.mbt) `sanitize_diagnostic` 同款码元切片。修正报告措辞：rc3 语义下不会产生孤立代理对，仅丢字与长度口径为码元。
- 修复：按标量 `Char` 迭代、以 512 个**字符**为界（对 BMP 文本与旧行为一致），控制字符替换空格。
- 回归：新增 [security_wbtest.mbt](file:///d:/MoonBit/moonwiki/src/platform/git/security_wbtest.mbt)：emoji/Ext-B 保留、换行/Tab 被替换；600 个 emoji 截断后恰为 512 个完整 Char。

### 2.6 BUG-027（P4）VS Code 插件误放行 `ssh://` — 已修复

- 根因复核：CLI 在 [commands.mbt](file:///d:/MoonBit/moonwiki/src/cli/commands.mbt) `build_source` 明确拒绝 `ssh://`/`git@`/`git://`/明文 `http://` 远程（exit 2），[m1_wbtest.mbt](file:///d:/MoonBit/moonwiki/src/cli/m1_wbtest.mbt) 锁定；插件 [core.js](file:///d:/MoonBit/moonwiki/editors/vscode/lib/core.js) 却放行 `ssh://`，且无 Node 测试锁定该放行。
- 修复：`validateSource` 对所有含 `://` 的输入仅放行 `https://`，错误文案说明 CLI 拒绝的协议；同步修正 [editors/vscode/README.md](file:///d:/MoonBit/moonwiki/editors/vscode/README.md) 过时的“允许 https/ssh”表述。
- 回归：[core.test.js](file:///d:/MoonBit/moonwiki/editors/vscode/test/core.test.js) 新增 `ssh://`、`git://` 拒绝与 `https://`、本地路径放行断言。Node 全套 **35/35 通过**（原 34 + 新增 1 个测试用例；断言加在既有用例内）。
- 遗留：scp 式 `git@host:org/repo.git` 不含 `://`，前端仍会放行后由 CLI exit 2 兜底；本次按 BUG 编号范围未扩面，建议与 RISK-04 一起做协议/来源统一治理。

### 2.7 BUG-023（P3）VS Code 打开 Wiki 候选顺序优先陈旧配置目录 — 已修复

- 根因复核：[extension.js](file:///d:/MoonBit/moonwiki/editors/vscode/extension.js) `openWiki`/`showCoverageReport` 把配置 `relOut` 放最前、`lastWikiDir` 最后；而 `mw update` 固定写 `./wiki`（[core.test.js](file:///d:/MoonBit/moonwiki/editors/vscode/test/core.test.js) 锁定 `buildUpdateArgs` 不传 `--out`），自定义 outDir 用户会打开陈旧产物。
- 修复：两个命令均把 `globalState.lastWikiDir`（最近一次实际 Generate/Update 成功目录）提到候选首位，随后才是配置目录与默认 `wiki/`；`Set` 去重保留。
- 回归：[extension.test.js](file:///d:/MoonBit/moonwiki/editors/vscode/test/extension.test.js) 新增 `openWiki prefers the last actually generated/updated directory ...`。Node 全套 **35/35 通过**。

### 2.8 本轮验证记录

- `moon check --deny-warn`：PASS（仅 eval 包既有的 blackbox-only 提示，非警告错误）。
- 受影响 MoonBit 目标测试（精确文件过滤）：
  - `output_path_test.mbt` + `project_config_security_wbtest.mbt`：9/9 PASS
  - `cli_test.mbt` + `validate_config_test.mbt`：60/60 PASS
  - `facades_test.mbt -f validate_config_value*`：1/1 PASS
  - `citation_normalize_test.mbt` + `dependency_unicode_wbtest.mbt` + `security_wbtest.mbt`：15/15 PASS
- Node 扩展：`node --test test/core.test.js test/extension.test.js` → **35 tests / 35 pass / 0 fail**。
- 完整门禁 `moon run scripts/gate.mbtx`（外部 TEMP，stash 预存脏文件后）结果：见文末「门禁最终记录」（执行后回填）。

---

## 3. 未在本轮修改的确认项（按建议修复批次）

> 这些项已经源码取证确认，但因涉及核心状态机/跨层 SPI/受控基线 ADR/跨平台 C 改动，需要成批设计、回归与门禁，不宜在同一轮“安全小修”中仓促改动。第一性原理方案见同目录 [development-optimization-plan-2026-12-28.md](computer:///d:/MoonBit/moonwiki/docs/temp/development-optimization-plan-2026-12-28.md)。

### 第一批剩余 P1

- **BUG-002（P1）update 部分模型失败被谎报成功、report/state 三源分裂 — CONFIRMED**
  - 关键证据（本轮亲自复核调用链）：CLI `mw update` 走 [persist.mbt](file:///d:/MoonBit/moonwiki/src/cli/persist.mbt) `run_update_persist_at_clocked` → `session.update_incremental` → [update.mbt](file:///d:/MoonBit/moonwiki/src/app/usecases/update.mbt) `update_incremental`（约 1800 行起）。其 `PageBudgetExhausted`（约 2557）与 `PageModelFailed`（约 2571）分支只 `failed.push(page_id)` + `outcomes.push(... "failed")` 后 `continue`，**不向 `regenerated` 推 `failed_page`**（对照同文件旧 `update` 用例函数约 562/575 行与 `PageWithheld` 分支约 2594/2603 行都有推送）。而 `partial` 在约 2730-2731 仅由 `count_failures(regenerated)>0` 等派生；`build_incremental_report`（约 2955）又只从 `regenerated` 重算 `written/failed/page_outcomes`，局部 `outcomes` 的 `"failed"` 在缺省合并中可能落为 `"pending"`；`state.json` 却从 `page_outcomes`（局部 outcomes）取状态。
  - 修复必须统一“页面终态唯一权威数组”，并同步 BUG-005/006，补三类故障注入回归（部分 400、预算耗尽、全部 400）。

- **BUG-003（P1）MCP `read` 经 junction/symlink 逃逸越权读 — CONFIRMED**
  - 证据：[mcp.mbt](file:///d:/MoonBit/moonwiki/src/cli/mcp.mbt) `mcp_path_rejection`（约 1014-1049）为纯词法；`mcp_tool_read`（约 1305-1389）wiki 分支仅校验前缀与 `.md/.json` 后缀，源码分支仅校验在 chunks 索引中；最终 `fs.read_file(fs_path)` 跟随 reparse point（[stub.c](file:///d:/MoonBit/moonwiki/src/cli/stub.c) `CreateFileW(..., FILE_ATTRIBUTE_NORMAL, ...)`）。
  - 修复需在 CLI 本地 `FileSystem` trait（[fs.mbt](file:///d:/MoonBit/moonwiki/src/cli/fs.mbt)，非冻结 api:spi）增加 realpath/包含性原语，C stub 双端实现（Windows `GetFinalPathNameByHandleW` + `FILE_FLAG_BACKUP_SEMANTICS`，POSIX `realpath`/`O_NOFOLLOW`），FakeFS 给词法实现；读取前校验候选 realpath 严格位于允许根（wiki 根或 source 根）内且为常规文件。注意与 BUG-022 的有界读取合并设计。

### 第二批：增量/预算/CI 闭环（均 CONFIRMED）

- **BUG-005（P2）** update 预算耗尽被覆盖为 exit 7 而非 5：[exit_codes.mbt](file:///d:/MoonBit/moonwiki/src/cli/exit_codes.mbt) `classify_generate_outcome_with_policy` 在 `!partial` 时直接 `Ok`，跳过 budget warning；[persist.mbt](file:///d:/MoonBit/moonwiki/src/cli/persist.mbt) 约 1471-1484 的全失败覆盖条件未计 `report.preserved` 且未排除 cost cap；`IncrementalUpdateReport` 无顶层 `cost_capped`（仅嵌套 report 方法）。修 BUG-002 时一并统一。
- **BUG-006（P2）** 失败/预算未执行页被静默移出 SUMMARY：[artifacts.mbt](file:///d:/MoonBit/moonwiki/src/cli/artifacts.mbt) `update_artifacts` 约 501-555 对缺 body 页 `None => ()` 不推 `NavEntry`；preserved 集合仅 `report.preserved + manual_preserved`（persist.mbt 约 1365-1382），失败页不在其中；旧 `.md`/IR 残留且不进 orphans。与 `system-architecture.md:429` 第 8 条“保留旧页并标 stale”不符。
- **BUG-007（P2→影响面修正为 PARTIAL）** `update_artifacts` 不重生成 `wiki.md`；但 `mw update --single-file` 在 [args.mbt](file:///d:/MoonBit/moonwiki/src/cli/args.mbt) 解析期已被拒（约 1072），真实残留仅“`generate --single-file` 后普通 `update`”导致 `wiki/wiki.md` 停在首版。需产品决策：state additive 记录 single_file 并在 update 复用 `render_single_file`，或明确文档声明 wiki.md 为 generate-only 并在 update 时告警。
- **BUG-008（P2）** `validate` 不读 state 页状态/哈希：人工保留页（state `pending`）仍 exit 0，违反 [operations-and-release.md:53](file:///d:/MoonBit/moonwiki/docs/operations-and-release.md) 与 [system-architecture.md:426](file:///d:/MoonBit/moonwiki/docs/system-architecture.md) 的 exit 6 + `mw update --force` 承诺。注意 [ac_test.mbt](file:///d:/MoonBit/moonwiki/src/cli/ac_test.mbt) 约 977-990 锁定“无 IR 非 strict validate exit 0”，增强时不得误伤。
- **BUG-009（P2）** 非强制 `generate` 保留人工正文时 state/IR/wiki.md 仍用新正文：[persist.mbt](file:///d:/MoonBit/moonwiki/src/cli/persist.mbt) 先由 report 生成 state（约 459-530），后做 CLI 层正文替换（约 532-559），`observed_hash/last_generated_hash/status` 失真。建议复用 update 的 manual-preserved 通道使 state/report/IR/产物同源，或在替换后回写 state。
- **BUG-012（P2，受控基线）** 两个 refresh CI 模板只 `git add -- wiki .moonwiki/state.json`，漏 `.moonwiki/ir`，干净 clone 的 `validate --strict` 会因缺/旧 IR 失败；[product-spec.md:281](file:///d:/MoonBit/moonwiki/docs/product-spec.md) 写死同样两路径。修复须同步模板测试（[ci_init_test.mbt](file:///d:/MoonBit/moonwiki/src/cli/ci_init_test.mbt) 约 296/358 逐字锁定）并按 ADR-021 升受控基线版本。
- **BUG-013（P2，凭据卫生）** [ci_templates.mbt](file:///d:/MoonBit/moonwiki/src/cli/ci_templates.mbt) 约 298 将 `${CI_JOB_TOKEN}` 展开进 `git remote set-url` 的 argv 并落盘 `.git/config`。建议改临时 `GIT_ASKPASS`（脚本只 `printf` token、700 权限、`GIT_TERMINAL_PROMPT=0`、`-c credential.helper=`、用完即删）或等价一次性 header；同步模板黄金测试。

### 第三批：检索/错误码/恢复/网络兼容（均 CONFIRMED）

- **BUG-010（P2）** 单仓 CLI/MCP 预构建搜索绕过 inventory 收窄：[search.mbt](file:///d:/MoonBit/moonwiki/src/app/usecases/search.mbt) 约 34-65 不应用 `options.inventory_policy`；workspace 侧已有 `workspace_config_narrows` 范式（[workspace.mbt](file:///d:/MoonBit/moonwiki/src/cli/workspace.mbt) 约 237-241、280-284）可对齐，或用当前策略白名单过滤 hits。
- **BUG-011（P2）** 预构建搜索硬编码 `partial:false/warnings:[]`，不读外层 `index/manifest.json` 的 `complete:false`；内层 bm25 manifest 固定 `complete:true` 且解析器拒绝 false（冻结格式不可改）。建议 CLI 层读外层 manifest 后经 additive `SearchOptions`/结果后映射注入 partial 与告警。
- **BUG-014（P2）** 本地 git 失败被包成 `SpiError::Provider`→exit 7：[git_access.mbt](file:///d:/MoonBit/moonwiki/src/platform/git/git_access.mbt) 约 126-155、542-553；unborn HEAD（`git init` 无提交）不降级，`mw generate/search/index/validate` 全部 exit 7 并误导排查模型 Key。应将源访问失败改 `InvalidSource/PathNotFound`（exit 3）或对 unborn HEAD 明确提示/降级非 Git 快照。
- **BUG-015（P2）** `FullRebuildRequired` 未阻断：CLI `recover_workspace_seam`（[persist.mbt](file:///d:/MoonBit/moonwiki/src/cli/persist.mbt) 约 48-65）仅打印 warning 继续；`commit_generation_artifacts_async` 在 begin 得到该 outcome 后仍 stage/commit（[workspace_txn.mbt](file:///d:/MoonBit/moonwiki/src/api/session/workspace_txn.mbt) 约 560-589）。应在恢复 outcome 为 FullRebuildRequired 时 fail-closed（非零、不写新 state、保留现场）。
- **BUG-016（P2，规格承诺 vs 实现）** 不读 `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY/NO_PROXY` 环境变量；`NetworkSettings.no_proxy`/`with_no_proxy` 在 `build_network_config`（[assembly_trusted.mbt](file:///d:/MoonBit/moonwiki/src/api/session/assembly_trusted.mbt) 约 616-666）被忽略；git 子进程环境策略还会剥离代理变量（[command.mbt](file:///d:/MoonBit/moonwiki/src/platform/git/command.mbt) 约 447-457，剥离行为被 remote_config_wbtest 锁定）。[product-spec.md](file:///d:/MoonBit/moonwiki/docs/product-spec.md) §12.1 明确承诺识别。需在可信配置/组装根（非仓库配置）补齐环境解析与 no_proxy 匹配，并改 git 环境策略与对应锁定测试。
- **BUG-017（P2，跨平台 TLS）** `--ca-bundle` 在 OpenSSL 平台经 `TrustedRoot::CustomPemFile` 成为“替换”系统根（stdlib `client_with_custom_root(load_default_verify_path=false)`），与 product-spec 约 725 行“追加不替换”承诺不符；git `GIT_SSL_CAINFO` 同为替换。建议构造“系统根导出 + 自定义 CA”合并临时包供模型/git 共用，并核清 Windows Schannel 分支语义。
- **BUG-019（P3）** 手写仓库 TOML 解析四缺陷（单引号字面量不识别、数组 join/split 打碎含逗号 glob、`pc_unquote` 乱删反斜杠、错误标量类型照单全收）。建议统一严格 TOML 子集解析（数组保持 `Array[String]` 不扁平化），类型不符标记 `valid=false` + warning；注意 `project.output=123` 危害已被本轮 BUG-004 的 output 校验进一步收口。
- **BUG-020（P3）** [manifest.mbt](file:///d:/MoonBit/moonwiki/src/core/workspace/manifest.mbt) 转义不全：未知转义丢反斜杠、缺 `\uXXXX/\UXXXXXXXX/\b/\f`、单引号预检层误处理 `\`。值解析分支本身对单引号是逐字保留，修预检/解析两层；坏 TOML 经 [workspace.mbt](file:///d:/MoonBit/moonwiki/src/cli/workspace.mbt) 约 414-419 `ArgError` 映射 exit 2。
- **BUG-021（P3）** 三条模型路径温度写死 `Some(0.0)`（generate.mbt 约 2832、hybrid.mbt 约 242、planning.mbt 约 126），仅允许 temperature=1 的网关（如既有探针记录的 kimi-k3.1-pro）会 400。需在 `ModelProfile` 增加温度能力元数据（固定温度模型传 `None` 省略字段）或增加仅可信来源的 additive `--temperature`，缓存键含最终温度。
- **BUG-022（P3）** MCP 2 MiB 限制在全量读 + 二次 UTF-8 编码之后才判断（[mcp.mbt](file:///d:/MoonBit/moonwiki/src/cli/mcp.mbt) 约 1223-1232），C stub 按文件大小 malloc 全量读。建议给 CLI `FileSystem` 加带默认实现的 `read_file_limited(path, max+1)` 与 truncated 标志，Real 覆写 + 双端 C 有界读；错误文案 “2 MiB” 被 [mcp_wbtest.mbt](file:///d:/MoonBit/moonwiki/src/cli/mcp_wbtest.mbt) 约 768-770 锁定，须保留。
- **BUG-024（P3）** `mw doctor` 凭据检查写死 6 变量（[project_config.mbt](file:///d:/MoonBit/moonwiki/src/cli/project_config.mbt) 约 1117-1120），漏 `DEEPSEEK_API_KEY`（`infer_token_env` 首位）与用户级 `model.token_env`；可写性检查 `mkdir_p(".moonwiki")` 后不清理（副作用低，FakeFS 测试为主）。修检查集合时注意 doctor 确定性输出快照需同步。

### 待裁决风险（不直接改代码，先出 ADR/决策）

- **RISK-01（P2 疑似）** 跨进程远程 git 缓存/临时目录竞争：`allocate_remote_slot` 用实例内计数选 `run-<slot>/clone-<slot>`（TOCTOU），共享 bare `repo_dir` 无跨进程锁且失败/超限可 `fs_remove_tree` 删他进程在用缓存。建议 OS 原子唯一临时目录（PID+随机+O_EXCL）+ bare 仓库跨进程文件锁，并用本地 `file://` 源做多进程并发压测。
- **RISK-02（P3 部分成立）** `TxnFault` 缺 `FailJournalDone` 注入；`done` journal 写失败时已生效的 state/文件返回 Err 不回滚（下次恢复可前滚）。注意“committed 早于 rename 违反文档顺序”的指控**不成立**：WAL 中 `committed` 是 apply 前意图标记，现有 `roll_forward` 收敛自洽（`system-architecture.md:494` 的叙述可另行澄清）。建议补故障注入并明确“已提交待清理”语义。
- **RISK-03（P2 规范冲突）** 非 loopback 明文 HTTP 携带 Bearer 默认放行：代码与 AC-10（[ac_test.mbt](file:///d:/MoonBit/moonwiki/src/cli/ac_test.mbt) 约 994-1046）一致，但与 `system-architecture.md:605`“默认拒绝明文 bearer”冲突。建议按 ADR-021 裁决：保留 loopback 放行；非 loopback `http://`+凭据增加显式 opt-in（对齐 `RemoteGitConfig.allow_insecure_http`）并始终 stderr 告警；同步两份受控基线之一。
- **RISK-04（P3 契约边界）** 仓库配置固定从进程 CWD 的 `.moonwiki.toml` 读取而非 `<source>` 根（[project_config.mbt:569](file:///d:/MoonBit/moonwiki/src/cli/project_config.mbt)；generate/update/search/index/validate/MCP 均然，workspace 模式反而按成员根）。需先裁决契约：若归属 source 仓库则本地路径改读 `<source>/.moonwiki.toml`、远程从快照 manifest 读（仍走不可信白名单）；若归属 CWD 工作区则在文档明确并在两份配置并存时提示生效来源。

---

## 4. 复核中确认“不是问题/已良好防护”的点

- 干净 HEAD 基线全量 **2377 passed / 0 failed**、`moon fmt --check`、`moon check --deny-warn`、依赖审计（含 `--self-test`）、L4 离线基准、Node 34/34 在审查时均通过（本轮新增测试后 Node 为 35/35）。
- 发布事务具备 OS 独占锁、staging/backup、目标 realpath/reparse 检查与常规崩溃矩阵恢复；`WorkspaceLock` 释放幂等。
- BM25 私有存储对 FNV 摘要、format_version、chunk/term 排序、df/postings 数量、token_count 一致性有严格校验，损坏可回退内存索引。
- 模型/确定性缓存有 owner-only 权限与逐级 realpath 防链接逃逸；MCP JSON 解析有最大嵌套深度 64；超长行读取会排空至换行；Windows git 子进程配置了 `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`。
- 预算预留“单页可超支、后续页拦截”与中文 token 低估属 ADR-037 已锁定的设计权衡，不是实现偏离；建议在用户文档说明弹性而非改代码。

---

## 5. 门禁最终记录

- 执行命令（外部独立 TEMP：`%LOCALAPPDATA%\Temp\mw-gate`）：`moon run scripts/gate.mbtx`
- 工作区处理：门禁前 `git stash push -m trae-temp-preexisting-audit-dirt -- scripts/testdata/audit_deps scripts/testdata/citation_acceptance src/core/plan/dependency.mbt src/core/plan/structure_coverage.mbt`，把审查前已存在的 14 个脏文件临时还原到 HEAD（本轮修复文件不在其中）；门禁后 `git stash pop` 已干净归还（`Dropped refs/stash@{0}`，`git stash list` 为空），**未丢弃用户任何改动**。
- 结果：**`[GATE] PASS`，进程 exit 0**。各步骤实测耗时：
  - `[PASS] version sync: 0.3.1`
  - `[PASS] gate self-test (0.0s)`
  - `[PASS] fmt --check (19.4s)`
  - `[PASS] check --deny-warn (3.6s)`
  - `[PASS] test (121.1s)`（gate 执行全量 MoonBit 测试；脚本只输出步骤结论，未在日志打印用例计数；审查时干净 HEAD 基线为 2377 passed/0 failed，本轮另新增 9 个 MoonBit 测试用例（cli 3、配置白盒 1、依赖解析 2、git 脱敏 2、引用规范化 1）与 1 个 Node 用例）
  - `[PASS] dependency audit (0.5s)` + `dependency audit self-test (1.4s)` + `retest 0.2.1 self-test` + `watch_run self-test`
  - `[PASS] L4 benchmark thresholds (9.1s)`
  - `[SKIP] coverage ratchet (no --coverage-max given)`（可选覆盖率棘轮，非发布门禁必需）
- Node 扩展测试（门禁不含）：`editors/vscode` 下 `node --test test/core.test.js test/extension.test.js` → **tests 35 / pass 35 / fail 0**。
- 注意：若不 stash 那 14 个预存脏文件直接在当前工作区跑全量 `moon test src/cli`，会在 `citation_acceptance`/`generator_compat` 因夹具注释删除导致的行号漂移 panic（exit 7 `invalid-references`）；该失败在审查开始前即存在，与本轮修复无关，且仅影响脏工作区，干净 HEAD + 本轮修复的完整门禁为 PASS。
