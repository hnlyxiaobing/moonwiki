# MoonWiki 审计问题开发优化方案（第一性原理修复计划）

- 编制日期：2026-12-28
- 配套文件：[adversarial-review-report-2026-12-28.md](computer:///d:/MoonBit/moonwiki/docs/temp/adversarial-review-report-2026-12-28.md)（逐项裁决与证据）
- 适用基线：HEAD `2605354`；约束：遵守根 [AGENTS.md](file:///d:/MoonBit/moonwiki/AGENTS.md) 硬红线（依赖方向、信任域、预算、冻结契约 additive、测试不得弱化、开发期禁网）
- 状态标记：**[本轮已完成]** 7 项；其余为建议批次。每批都应独立可交付、独立过门禁。

---

## 0. 第一性原理：三个结构性根因

审计中大量 BUG 并非孤立笔误，而是三个结构性缺口的重复表现。修复应优先收敛根因，避免逐个打补丁：

1. **同一页面状态存在多套并行数据源，缺少唯一权威终态。**
   `update_incremental` 同时维护局部 `outcomes`、`regenerated`、`failed`、`preserved`、`manual_preserved`，而 report、state、SUMMARY、wiki.md、退出码分别从不同集合派生（BUG-002/005/006/008/009）。
   **目标**：确立 `PageTerminalState`（page_id、终态枚举 `generated | failed | budget_capped | preserved_unchanged | manual_preserved | pending | orphaned`、磁盘哈希、last_generated/observed 哈希、warning/原因）作为 state/report/导航/退出码的**唯一派生来源**；所有分支（成功、模型失败、预算、扣留、取消）必须落入同一数组，禁止“`continue` 后只写辅助集合”。

2. **SPI 错误类型一词多用，退出码链路失真。**
   `SpiError::Provider` 同时承载模型 provider 失败与本地 git 子进程失败，退出码只能二选一（BUG-014）。
   **目标**：源/仓库访问错误统一走 `InvalidSource/PathNotFound`（exit 3）或新增 `RepositoryAccess` 变体（additive，需评估 `api:spi@v2` 冻结规则——优先复用既有变体）；模型/重试耗尽才用 `Provider`（exit 7）。UI 文案与 VS Code 退出码表同步区分。

3. **手写 TOML/字符串解析器散落且语义不一致；Unicode 迭代口径不统一。**
   `project_config.mbt`、`workspace/manifest.mbt`、`graph/dependency.mbt`、`citation_normalize.mbt`、`git/security.mbt` 各写一套，码元切片反复制造非 BMP 删字（BUG-018/019/020/025/026）。
   **目标**：
   - 文本遍历统一规则：**处理用户/模型正文与路径字符时一律 `for c in s`（标量 `Char`）或 `s.to_array()` 后按 Char 索引**；只有匹配 ASCII 协议标记（`://`、`\n`、引号）时才允许 UTF-16 码元索引，且切片端点必须落在 ASCII 边界。
   - 配置解析收敛为一个严格 TOML 子集入口（类型化数组/字符串/布尔/整数，保留 Array 不 join/split），仓库配置与工作区清单共用或共享同一转义/引号词法核心；错误类型 `valid=false` 并产生可观测 warning。

---

## 1. 批次总览与优先级

| 批次 | 主题 | 条目 | 风险/工作量 | 门禁要点 |
|---|---|---|---|---|
| B0 | 安全与门禁止血（小改） | **001 ✅、004 ✅、027 ✅、023 ✅、018 ✅、025 ✅、026 ✅** | 已完成 | 目标测试 + 全量门禁 |
| B1 | update 终态统一（P1/P2 核心） | 002、005、006（连带 008/009 的 state 同源） | 高：触及增量核心与大量既有测试 | 三类故障注入 + state/report/SUMMARY/退出码一致性矩阵 |
| B2 | MCP 读取安全与有界 IO（P1/P3） | 003、022 | 中高：CLI FS trait + C 双端 stub | junction/symlink 矩阵（Win 实机 + POSIX CI）、2MiB 边界 RSS |
| B3 | validate/人工编辑/单文件一致性 | 008、009、007 | 中：state 语义与受控文档对齐 | 人工保留→validate exit 6→force 恢复；single-file 决策 |
| B4 | 检索如实性 | 010、011 | 中：预构建策略/partial | CLI/MCP/workspace 三入口矩阵；不改冻结 BM25 字节 |
| B5 | CI/CD 闭环与凭据 | 012、013 | 中：模板黄金测试 + ADR-021 受控基线 | 真实 Git 序列 + 干净 clone strict；token 不落 argv/config |
| B6 | 错误码/崩溃恢复/远程并发 | 014、015、RISK-01、RISK-02 | 中高：SPI 语义、事务 fail-closed、跨进程锁 | unborn HEAD 矩阵；FullRebuild 集成；file:// 并发压测；故障注入扩展 |
| B7 | 网络与 TLS（需决策/外网授权） | 016、017、021、RISK-03 | 中：规格冲突需 ADR；真实链路需授权 | loopback 代理/TLS 夹具；ADR 后改受控基线 |
| B8 | 解析器与 doctor 等尾部项 | 019、020、024、RISK-04 | 中低 | TOML 语料表；exit 2 映射；doctor 快照同步 |

建议实际执行顺序：**B1 → B2 → B4 → B5 → B3 → B6 → B8 → B7**（先修数据正确性与安全边界，再处理需决策/外网项）。

---

## 2. B0 已完成内容（本轮）

见复核报告 §2。交付物：7 项代码修复 + 6 个测试文件（含 3 个新增白盒测试文件），Node 35/35，`moon check --deny-warn` 通过。提交时请只 `git add` 本轮具体文件（AGENTS.md 禁 `git add -A`），**不要带入 14 个预存脏文件与 `.qoder/`**。

---

## 3. B1：update 页面终态统一（BUG-002/005/006）— 第一性原理设计

### 3.1 现状链路（已取证）

- CLI：`run_update_persist_at_clocked`（[persist.mbt](file:///d:/MoonBit/moonwiki/src/cli/persist.mbt) 约 1112/1278）→ `session.update_incremental` → [update.mbt](file:///d:/MoonBit/moonwiki/src/app/usecases/update.mbt) `update_incremental`（约 1806）。
- 失败分支（约 2557/2571）只写 `failed` 与局部 `outcomes`，不写 `regenerated`；`partial`（约 2730）只看 `count_failures(regenerated)` 与 `plan_shrunk`；`cost_capped` 单独计算但不进 `partial`。
- `build_incremental_report`（约 2955）从 `regenerated` 重算 report 集合；state 从 `page_outcomes`（局部 outcomes）生成 → 三源分裂。
- 退出码：[exit_codes.mbt](file:///d:/MoonBit/moonwiki/src/cli/exit_codes.mbt) `classify_generate_outcome_with_policy` 在 `!partial` 时直接 Ok；[persist.mbt](file:///d:/MoonBit/moonwiki/src/cli/persist.mbt) 约 1471-1484 又用 `failed>0 && regenerated_count==0 && manual_preserved==0` 无条件覆盖为 `SessionFailed(Provider)`（7），未计 `preserved` 与预算。
- 导航：[artifacts.mbt](file:///d:/MoonBit/moonwiki/src/cli/artifacts.mbt) `update_artifacts` 约 501-555 缺 body 即跳过 NavEntry；preserved_bodies 只含 `report.preserved + manual_preserved`。

### 3.2 目标设计

1. 在 `update_incremental` 内定义唯一终态数组 `terminal_pages : Array[PageTerminal]`，每个进入调度的 page_id 必须在所有分支（成功/`PageModelFailed`/`PageBudgetExhausted`/`PageWithheld`/`PageCancelled`/未执行 pending）恰好写入一条；循环结束后对 `infos` 中遗漏项补 `pending`（沿用现有 2719-2729 兜底，但写入同一数组）。
2. `regenerated : Array[GeneratedPage]` 仅保留“有正文产物（含失败占位 `failed_page`/`failed_validation_page`）”的页面以复用现有 report/发布结构；**失败/预算分支对齐旧 `update` 函数（约 562/575）向其 push `failed_page`**，使 `count_failures`、`regenerated_count`、report.failed 自然正确。终态枚举与该数组一一对应，禁止再从局部 `outcomes` 单独派生 state 状态。
3. `partial = cancelled_run || failed_terminal>0 || budget_capped || plan_shrunk`；`cost_capped = cost_capped_plan || runtime_budget_capped` 同时进入 report 与退出码分类。
4. 退出码分类改为显式优先级（update 与 generate 共用同一策略函数，消除不对称）：
   - `cancelled`/内部错误 → 8；
   - `cost_capped`（即使有成功页）→ `BudgetPartial`（5）；
   - 全部页面终态为模型失败且无任何 `preserved/manual_preserved/成功` → 7；
   - 部分失败但存在保留/成功页 → 6 或按既有 `partial` 语义的非零/告警（需对照 product-spec 退出码表第 385-390 行与 `update_ac4_test.mbt` 锁定的 AC-4 行为，先列矩阵再改）；
   - 范围收缩未允许 → 4。
   删除 persist.mbt 中“无条件覆盖 Provider”的补丁式判断，改为消费统一分类结果。
5. 导航一致性（BUG-006）：`update_artifacts` 渲染 SUMMARY 时，对 state 中存在旧 `.md` 的失败/预算页：
   - 方案 A（推荐，符合架构 §6.2 规则 8）：以旧 Markdown 作为 `stale_preserved` body 进入 `preserved_bodies` 与 NavEntry，并在 page_outcomes/warnings 标 `stale`/`needs_review`；
   - 方案 B：明确下线导航时把旧页写入显式 `orphans` 并在报告提示残留文件。
   两案择一并锁定“磁盘 `.md` 集合 vs SUMMARY 链接集合 vs state 页面集合”三者一致（或差异全部来自显式 orphan/stale 列表），杜绝空壳 SUMMARY。

### 3.3 必补测试（先红后绿）

- 部分页 HTTP 400 + 部分成功：`partial=true`、report `pages.failed=[greeter]`、`page_outcomes[greeter].status="failed"`、state 同状态、退出码符合矩阵。
- 预算耗尽（`--max-tokens` 极小，预留失败）：`cost_capped=true`、exit 5（对照 `report_budget_test.mbt` 既有 generate 侧）。
- 全部页 400：exit 7 且 report/state 一致。
- 有未变化保留页 + 0 新成功的模型失败：不得误判“全部失败 7”（按矩阵断言）。
- 失败/预算后 SUMMARY 仍含旧页链接且带 stale 标记（或进入 orphan 列表），磁盘文件与导航口径一致。
- 回归：`m4_offline_matrix_test.mbt`、`update_ac4_test.mbt`、`scope_changed_cli_test.mbt`、`citation_acceptance_test.mbt`、`generator_compat_test.mbt` 全绿；注意先还原工作区 14 个预存脏夹具再跑全量。

---

## 4. B2：MCP 安全读取与有界 IO（BUG-003/022）

### 4.1 安全包含性（BUG-003）

1. 在 CLI 本地 [fs.mbt](file:///d:/MoonBit/moonwiki/src/cli/fs.mbt) `FileSystem` trait 增加（trait 支持默认实现时给 Fake 词法默认，Real 覆写）：
   - `fn real_path(Self, String) -> Result<String, FsError>`：返回解析 reparse point 后的绝对规范路径；
   - 或更高层 `fn ensure_within_roots(Self, allowed_roots : Array[String], candidate : String) -> Result<String, FsError>`。
2. Real 实现（[stub.c](file:///d:/MoonBit/moonwiki/src/cli/stub.c) 新增 `mw_cli_fs_real_path`）：
   - Windows：`CreateFileW` 以 `FILE_READ_ATTRIBUTES` + `FILE_SHARE_READ|WRITE|DELETE` + `OPEN_EXISTING` + `FILE_FLAG_BACKUP_SEMANTICS` 打开候选（文件/目录均可），`GetFinalPathNameByHandleW(..., VOLUME_NAME_DOS|FILE_NAME_NORMALIZED)`，剥离 `\\?\` 前缀；失败映射 `NotFound/InvalidPath/IoError`。
   - POSIX：`realpath(path, NULL)`；如需“禁止路径各级符号链接”，用 `open(O_NOFOLLOW)` 逐级 `openat`（报告建议的最强语义）。
3. [mcp.mbt](file:///d:/MoonBit/moonwiki/src/cli/mcp.mbt) `mcp_tool_read` 在 `mcp_read_file_slice` 前：
   - 计算允许根：单仓 wiki 分支根 = `realpath(config.out)`（相对 CWD），源码分支根 = `realpath(config.source)`；workspace 模式分别为 `realpath(workspace_join(ws.root,m.out))` 与 `realpath(member_root)`。
   - `candidate_real = fs.real_path(fs_path)`；要求 `candidate_real == root_real || has_prefix(candidate_real, root_real + sep)`，Windows 比较前统一 `/` 与大小写（`to_upper`）。
   - 越界/reparse 解析失败统一 `ToolErr("access denied: ...")`，与现有词法拒绝同形，不回显根外绝对路径。
4. 测试：
   - FakeFS：词法包含性单测（`..`、绝对路径、根前缀边界 `wiki2` 不得被当作 `wiki`）。
   - Real FS 白盒/集成：Windows junction（`mklink /J`，无需管理员）目录与“目录替换为 junction”、POSIX symlink 名 `.md` 目标无扩展名密钥；单仓 + workspace 双模式；正常索引源码与 wiki 页仍可读。
   - 若 CI 无 Windows junction 权限，至少在本机跑通并把 POSIX 用例加入 Linux/macOS CI。

### 4.2 有界读取（BUG-022，与 4.1 同文件合并）

1. trait 增加 `read_file_limited(path, max_bytes : Int32) -> Result<LimitedText, FsError>`，`LimitedText { text : String, truncated : Bool, size : Int64 }`；默认实现可先 `stat` 或全量读（Fake/测试用），Real 在 C 层最多读 `max_bytes+1` 字节。
2. C stub 新增 `mw_cli_fs_read_bounded(path, path_len, max_bytes)`：Windows 用 `GetFileSizeEx` 先判大小（>max 直接返回 `LIMIT_EXCEEDED` + 实际大小，不 malloc 全文），或分块读至 cap+1；POSIX `fopen`+`fread` 循环 cap。错误区分 `NotFound/TooLarge/InvalidUtf8/Io`。
3. `mcp_read_file_slice` 改为先限读 `MCP_READ_MAX_FILE_BYTES + 1`：超限在 UTF-8 解码前返回保留原文案的 `file exceeds the 2 MiB read limit: <path>`（[mcp_wbtest.mbt](file:///d:/MoonBit/moonwiki/src/cli/mcp_wbtest.mbt) 约 768-770 锁定文案）；边界测试 2 MiB 可读、2 MiB+1 拒绝、50 MiB 稀疏文件 RSS 增量有界。

---

## 5. B3/B4/B5/B6/B8 要点

### B3 validate 与人工编辑同源（BUG-008/009/007）

- BUG-008：在 `run_validate` 中加载 `state_pages` 后建立 `page_id/path → (status, pending, last_generated_hash)` 映射；对每个 `page_pairs` 项用 `@session.page_content_digest(content)` 计算磁盘哈希，若 `status != "generated"` 或 `pending_regeneration` 或哈希不等于 `last_generated_hash`，加入 `manual_edit_pages` 问题集（精确 page_id），令 `effective_ok=false`、`error_pages` 计入，且 stderr 仅输出一次 `hint: run mw update --force ...`。JSON 摘要同步体现。先跑 `validate_l3_test.mbt`/`ac_test.mbt`/`m4_offline_matrix_test.mbt` 确认哪些夹具需要补 state 或调整（不得删除断言；若旧夹具本意是“无 state 的纯链接校验”，应让新检查只在 `state_exists` 且能映射页面时生效）。
- BUG-009：优先把 generate 的人工保留前移到用例层（复用 update 的 `manual_preserved_outcome` 通道），使 state/report/IR/wiki.md 均从“最终落盘正文”生成；短期兜底：CLI 替换正文后回写该页 state 的 `observed_hash=disk_hash`、`pending_regeneration=true`、`status="pending"`，并不覆盖原 IR 侧车。补“第二次模型正文不同”的 IR 不错位回归。
- BUG-007：产品决策二选一（建议 A）：A. state additive 增加 `single_file : Bool?`（遵守 state v1 additive），update 发布组装时对 `wiki.md` 复用 `render_single_file(final_entries)`；B. 明确 `wiki.md` 仅 generate 产物，update 检测到遗留 `wiki.md` 时 stderr 一次性告知“单文件快照未增量更新”，并在 operations 文档说明。

### B4 搜索如实性（BUG-010/011）

- BUG-010：抽取与 `workspace_config_narrows` 等价的 `inventory_policy_narrows(policy) -> Bool`（exclude/include 非空、`exclude_tests/fixtures/archives`、max_files/max_size 收窄）；`run_search` 与 `mcp_tool_search` 在 narrows 时传 `prebuilt_index_files=None` 走内存重建（最小改动，语义最稳）；或在 usecase 预构建分支用当前策略白名单过滤 `hit_details`（更省但需保证 BM25 评分/计数一致）。补 CLI 与 MCP 双入口的“先索引后加 exclude”回归；默认无收窄时 `index_source="prebuilt"` 与 `content_digest` 不变。
- BUG-011：`read_prebuilt_index_files` 增读外层 `.moonwiki/index/manifest.json` 的 `complete`/`schema_version`（缺失/损坏按“未知=完整？”需谨慎：建议损坏时回退内存并 warning，缺失旧版 manifest 时保持旧行为）；经 additive `SearchOptions.index_complete : Bool?` 传入或在结果层 `partial = report.partial || !index_complete` 并追加固定告警 `search index is partial ...`。补 partial 索引（空 `.txt` 产生 empty-text 跳过）CLI/MCP/workspace 三处断言；完整索引字节与 `partial:false` 快照不变。

### B5 CI 闭环（BUG-012/013）

- BUG-012：`github-refresh`/`gitlab-refresh` 模板的 `git add` 改为包含 `.moonwiki/ir`（建议 `git add -- wiki .moonwiki/state.json .moonwiki/ir`，并核查 `.moonwiki/.gitignore` 未忽略 ir——[commands.mbt](file:///d:/MoonBit/moonwiki/src/cli/commands.mbt) 约 2793-2796 已确认不忽略）；同步更新 [ci_init_test.mbt](file:///d:/MoonBit/moonwiki/src/cli/ci_init_test.mbt) 逐字黄金断言；按 ADR-021 流程修改受控基线 [product-spec.md:281](file:///d:/MoonBit/moonwiki/docs/product-spec.md) 并升版本（文首版本号 + decisions 索引追加一行）。新增离线 Git 集成测试：生成基线（含 IR，strict 0）→ 改码 → 模板同款 update/add/commit → 全新 clone → `validate --strict` exit 0；“无变化不提交”路径也验证。
- BUG-013：删除带凭据的 `git remote set-url`；模板写入临时 askpass（`#!/bin/sh\nprintf '%s\n' "$CI_JOB_TOKEN"`，Windows runner 用 `.cmd`/PowerShell 等价方案需在模板注明），`chmod 700`，以 `git -c credential.helper= -c core.askPass=<script> push` 配合 `GIT_TERMINAL_PROMPT=0` 单次推送，`trap` 删除脚本；断言模板渲染产物不含 `${CI_JOB_TOKEN}@` URL 形态，并在测试中用假 token 跑参数展开检查（argv/`.git/config` 无 token）。

### B6 错误码/恢复/并发

- BUG-014：在 `platform/git` 把 `rev-parse/ls-tree/cat-file/diff/log` 的本地失败从 `SpiError::Provider` 改为 `SpiError::InvalidSource`（或 `PathNotFound` 当对象缺失）；unborn HEAD（`rev-parse --verify HEAD^{commit}` 返回 128 “Needed a single revision”）返回可操作 `InvalidSource("git repository has no commits yet; commit once or point mw at a non-git directory")`；若产品选择支持，则在发现 `.git` 但 HEAD unborn 时降级非 Git 快照并 warning。补 unborn HEAD 下 generate(dry-run)/search/index/validate 不再 exit 7、模型真失败仍 exit 7 的对照测试。
- BUG-015：`recover_workspace_seam` 与 `commit_generation_artifacts_async` 检查 recovery `outcome`：`FullRebuildRequired` 立即返回非零 CliOutcome（建议新增映射到 exit 8 `Internal` 或与产品确认 6/8），不得进入 `read_previous_state`/增量/发布；state 文件不被改写。补“合法 prepared+committed journal + 缺 staging/backup + 撕裂目标页”集成测试；`RolledBack/Completed/Restored` 继续路径保持绿。
- RISK-01：临时目录改 OS 原子唯一创建（PID+单调计数+随机后缀，`mkdir` 独占语义或 `create_dir` 捕获 AlreadyExists 重试）；`repos/<key>` bare 缓存引入跨进程锁（复用/泛化 `WorkspaceLock` 到缓存根，锁覆盖 fetch/probe/remove 全区间）；补 `file://` 本地源 4-8 进程 ×50 轮并发 prepare 压测（外部 TEMP，不触网）。
- RISK-02：`TxnFault` 增 `FailJournalDone` 注入；明确 done 写失败语义（推荐：state 已原子生效后 done 失败 → 返回 `CleanupDeferred` 类告警且 CLI 不谎报发布失败，下次恢复幂等前滚；或可靠回滚全部 rename）。补“返回 Err 则旧版完整、返回 Ok 则新版完整”的故障点不变量测试。

### B8 解析器/doctor/契约归属

- BUG-019：实现严格 TOML 子集词法/解析核心（单/双引号字符串、基本串转义、字面量串、数组保持类型化 `Array[String]`、布尔/整数校验）；`pc_value` 保留标量类型信息，`project.output=123` 这类类型错误 `valid=false`+warning（下游 BUG-004 已兜底为路径拒绝）；含逗号 glob 作为单个数组元素原样保留。语料表覆盖单双引号等价、`"src/a,b/**"`、反斜杠/转义往返、非法类型。
- BUG-020：`ws_parse_value` 实现 `\b\t\n\f\r\"\\` 与 `\uXXXX`（校验标量范围、拒绝代理区）、`\UXXXXXXXX`；未知转义与残缺 `\u12` 返回 Err（清单加载映射 exit 2）；`ws_strip_comment` 仅在双引号状态处理 `\`，单引号字面量中反斜杠为字面字符。
- BUG-024：doctor 凭据集合改为：用户级 `model.token_env`（经 `load_user_config`）+ `infer_token_env` 推导的 `DEEPSEEK_API_KEY` 等 + 原 6 变量，只检查环境变量是否存在（不读值、不打印值）；可写性检查改用进程临时目录或记录 `.moonwiki` 先前不存在并在同流程清理本次新建目录；同步 doctor JSON/文本快照测试。
- RISK-04：先 ADR 裁决配置基准目录；若改为 source 根，注意远程源需从快照 manifest 读取且仍走不可信键白名单，workspace 模式已有成员根实现可复用；若保留 CWD 语义，更新 README/operations/product-spec 明确，并在 `<source>/.moonwiki.toml` 与 CWD 配置并存时 warning 打印实际生效文件路径。

---

## 6. B7 网络/TLS/模型兼容性（需 ADR 与授权）

- BUG-016：在 CLI/组装根（可信层，禁止读仓库配置中的代理键）解析 `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY`（小写优先级规范化）与 `NO_PROXY`（逗号分隔、后缀/点前缀匹配、loopback 默认直连）；填充 `NetworkSettings.proxy/no_proxy` 并在 `build_network_config` 真正消费（`NetworkConfig`  additive 增加 `no_proxy`）；git `build_remote_env` 保留大小写兼容的代理变量。loopback 假代理测试：命中/绕过两组。
- BUG-017：模型与 git 共用“合并 CA 包”：导出系统根（OpenSSL `SSL_CTX` 默认证书路径或 `certifi` 等价离线来源——注意项目零依赖约束，优先用 stdlib/系统命令导出）拼接自定义 PEM 到用户临时私有文件（owner-only），传给 `CustomPemFile`/`GIT_SSL_CAINFO`；验证企业 CA 与公开 CA 双签发链路；空/非法 CA 仍 fail-closed。Windows Schannel 分支单独核清。真实外网验证需用户显式授权 + 预算上限 + `scripts/record_model_run.mbtx --append benchmarks/real_model_runs.jsonl` 记账。
- BUG-021：在 `ModelProfile`（[model_profile.mbt](file:///d:/MoonBit/moonwiki/src/core/model/model_profile.mbt)）增加温度能力（如 `temperature_mode : Fixed(value)|Configurable|Omit` 或 `supports_temperature: Bool` + 默认值）；固定温度模型序列化时省略 `temperature`（[wire.mbt:42-45](file:///d:/MoonBit/moonwiki/src/platform/model_openai/wire.mbt)）；若做 `--temperature` 可信覆盖，仅 CLI/用户配置来源，加入缓存键与报告字段。wire 单测锁定“固定模型无该字段、普通模型 0.0、覆盖生效”。
- RISK-03：ADR 裁决后实施：loopback `http://` 放行；非 loopback 明文 `http://`+Bearer 默认拒绝或需显式 `--allow-insecure-http`（与 `RemoteGitConfig` 对齐），任何非 TLS 凭据请求 stderr 显著告警；更新 AC-10 夹具（当前 [ac_test.mbt](file:///d:/MoonBit/moonwiki/src/cli/ac_test.mbt) 约 994-1046 锁定 `http://llm-gateway.corp` 组装成功，属受控测试变更，需在 ADR 说明并保留等价更强断言）。

---

## 7. 通用验证与发布纪律

1. 每个 B 批：先补失败测试（红）→ 修复（绿）→ `moon check --deny-warn` → 受影响包 `moon test -p <pkg>`（注意不要并发 moon 构建）。
2. 交付前唯一完整门禁：
   ```powershell
   $env:TEMP = Join-Path $env:LOCALAPPDATA "Temp/mw-gate"; $env:TMP = $env:TEMP
   New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
   moon run scripts/gate.mbtx
   ```
   并跑 Node：`cd editors/vscode; node --test test/core.test.js test/extension.test.js`。
3. 工作区那 14 个审查前脏文件（citation_acceptance 注释删除等）会导致工作区直接全量测试失败于 `generator_compat`；全量验证前与用户确认处置方式（提交/还原/stash），不要把它们混入修复提交，也不要在未告知时永久丢弃。
4. 受控基线（product-spec / system-architecture）与 ADR：仅 BUG-012、BUG-016/017、RISK-03/04 等真正改变契约时按 ADR-021 走“先 ADR、同变更升版本并同步条款”；纯实现缺陷修复（如 BUG-001/004/018）不需要 ADR，但在 `docs/project-status.md` 记录行为变化（一次只改相关处）。
5. 提交按具体文件 `git add <files>`，禁 `git add -A`/历史改写；不带入 `.qoder/` 与外部 TEMP 产物。
6. 所有新增安全检查（路径包含、CA、代理、token）都必须有离线夹具/loopback 测试；真实模型/外网/真实 GitLab Runner/跨平台实机项保持 `unverified` 标注直到获授权与实机证据。
