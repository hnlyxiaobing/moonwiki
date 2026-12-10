# Review: M1-core-document-001

- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS。`git diff --name-only main..HEAD` 共 15 个文件：`src/core/document/**` 12 个 + `docs/tasks/M1-core-document-001/{task,checklist,report}.md` 3 个，全部落在 `paths_write` 内，差集为空；`task.md` 相对 `main` 仅 §7 执行记录被填写，frontmatter 与正文未改。
- 构建与测试: PASS（在 `D:\MoonBit\moonwiki\.worktrees\M1-core-document-001`，branch `task/M1-core-document-001`，base `fee35df` 复跑）
  - `moon run scripts/gate.mbtx --task M1-core-document-001 --base main` → `[GATE] PASS`
    （`[PASS] fmt --check` / `[PASS] check --deny-warn` / `[PASS] test`（`total=165 passed=165 failed=0`）/ `[PASS] dependency audit` / `[PASS] whitelist audit (15 changed files, all within paths_write)`；`[INFO] isolation: worktree`）
  - `moon check -d` → 退出码 0，零错误零警告
  - `moon test src/core/document -v` → `Total tests: 56, passed: 56, failed: 0`
  - `pkg.generated.mbti` 位于源码提交 `5d64335`；门禁复跑后 `git status --short` 为空
  - 评审过程未修改 worktree 任何文件

## 上一轮 blocker 复核（逐项读源码 + 用例复跑）

| 上轮 blocker | 修复位置 | 复核结论 |
|---|---|---|
| 1. JSON 递归无深度上限，8000 层嵌套栈溢出 | `json.mbt:107` 定义 `max_json_nesting_depth = 64`；`json.mbt:115-123` 在 `parse_value` 入口判 `depth > 64` 即返回 `JsonSyntax("nesting depth exceeds 64 …")`；`parse_array`/`parse_object` 以 `depth + 1` 递归（`json.mbt:409`、`482`）；入口 `parse.mbt:342` | **已修复**。深嵌套在第 65 层被截断，不再无限递归；`parse_test.mbt:280/300/321` 三条用例实测通过（1000 层数组、1000 层对象均返回 `DocumentError.contains("nesting depth")`，32 层正常返回 schema 类型错误）。`PageIr::parse_json` 任意输入失败均以 `Result` 返回，符合 `parse.mbt:341` 的“never panics”文档。 |
| 2. `slug`/`sources` 未做控制字符防护，YAML 解析后值被静默改写 | `render.mbt:110-121` 扩展 `has_control_char`（C0、DEL、C1 `0x80..0x9F` 含 NEL、U+2028/U+2029）；`render.mbt:185-186` 在 `RepoPath::parse` 之前校验 `slug`；`render.mbt:216-222` 逐个校验每个 source；`render.mbt:292-296` 更新 `yaml_quote` 文档 | **已修复**。`RenderContext::make(slug="a\nb")` 返回 `InvalidText("slug")`，source 含控制字符返回 `InvalidText("sources[i]")`，不再输出可被 YAML 折叠的标量。`frontmatter_test.mbt:271/316/356` 实测通过，其中 slug 用例先断言上游 `RepoPath::parse("a\nb")` 返回 `Ok`，锁定“本层必须兜底”的契约；frontmatter 输出仅含 LF。 |

结论：上轮 2 个 blocker 均已在 `834053f` 真实修复，非仅报告声明。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | `src/core/document/parse.mbt:149`、`218-220`、`252-255`、`296-297` | 上轮 minor 仍存在：`parse_claim_kind` 用 `let _ = path` 显式丢弃定位信息，`HeadingLevelOutOfRange`/`InvalidClaimKind`/`UnknownBlockType` 不携带 block 路径，多块同类错误无法定位具体块。 | 架构 §5.3（严格解析的可诊断失败）；任务书 §2.4 | 让错误变体携带 `path`（如 `HeadingLevelOutOfRange(path, level)`）或在映射层统一包装 block 索引；删除 `let _ = path`。不阻断合并，建议 002 冻结 `.mbti` 前处理。 |
| minor | `src/core/document/parse.mbt:172-177`；`src/core/document/error.mbt:39-41`、`78` | 上轮 minor 仍存在：空串与控制字符共用 `InvalidEvidenceId`，`message()` 只输出 "evidence id must be non-empty"，控制字符失败时诊断不准确。 | 架构 §5.3（可诊断失败） | 拆分错误变体，或在 `message()` 中区分“空/含控制字符”。 |
| minor | `src/core/document/json.mbt:107`、`119-123`；`parse_test.mbt:321-338` | 文档称嵌套上限 64，但判定为 `depth > 64`，实际允许 65 层容器（第 65 层为空对象/空数组时可达）；现有用例只覆盖 32 层与 1000 层，缺 64/65 边界用例，文档与实现可能再次漂移。安全属性不受影响（65 帧不构成栈风险）。 | 架构 §13-11（恶意输入夹具边界） | 二选一：改为 `depth >= max`（严格 64）并同步文档，或保留实现并把文档改为“65”；补一条 64/65 边界 L0 用例。 |
| minor | `src/core/document/parse.mbt:371-384` | `page_id` 仅校验非空与控制字符，未拒绝 `../` 或绝对路径形态。本段 `page_id` 不写入任何产物，当前不构成通道；但若 002 或 app 层把它当输出路径/文件名使用，将触碰 §13-2。 | 架构 §13-2（模型不得制造路径） | 在 002 或调用侧明确 `page_id` 仅作标识，或复用 `RepoPath` 校验后再用于任何路径/产物拼接。 |

无 blocker、无 major。

## 分区核对（zone=core，§13 条目 2、3、4、5、8、12）

- **§13-2 模型绕开 `evidence_id` 制造路径/行号/HTML/链接/Mermaid**：PASS。`PageIr`/`Block` 不含 path/line/HTML/link 字段；`escape_text`（`render.mbt:17-33`）把 `&<>` 转实体并对其余 ASCII 标点加 CommonMark 反斜杠转义，`![...](...)`、`javascript:`、`data:`、`https://` 均无法形成链接/图片；本段不渲染 `evidence_ids`（`render.mbt:62-63` 明确留给 002）。`page_id` 当前无输出通道，见 minor 第 4 条。
- **§13-3 模型/embedding 尝试未经预算预留**：PASS / N/A。本包不调用模型/embedding、不引入 provider；`moon.pkg` 仅 import `hnlyxiaobing/moonwiki/src/core/model`。
- **§13-4 用 Git diff/commit 代替 manifest/fingerprint**：PASS / N/A。本包无增量判定、无 manifest/fingerprint、无 Git 访问；`sources` 由调用方注入的 `RepoPath` 排序去重（`render.mbt:128-156`）。
- **§13-5 preserved/pending/placeholder/失败页永久跳过**：PASS / N/A。本包无页面状态机或缓存；空 `blocks` 渲染为 `""`，已在 `report.md §5.3` 声明，不属于“占位页被跳过”，是否要求非空块属 002 裁决范围。
- **§13-8 新增非产品所需公共 Port、全局状态、隐式环境开关、插件体系**：PASS。公开面只有值类型与访问器；`grep` 无模块级 `let mut`、无 `@fs/@env/@net/@time/@random`、无 provider/Port；唯一的模块级 `let` 是只读常量 `max_json_nesting_depth`（`json.mbt:107`）。
- **§13-12 契约版本、追踪矩阵、实测证据**：PASS。`provides: none`，`core:document@v1` 按任务书留待 002 登记；`pkg.generated.mbti` 与源码同一提交、未手改；`task.md §7`、`report.md`、`checklist.md` 记录了实测命令、退出码、用例数与偏差；上轮报告措辞不准的问题已随修复更正（`report.md §4.4`、`§5.7`）。
- **§13-11（附加，恶意仓库夹具）**：PASS。上轮暴露的深层嵌套与 `slug`/`sources` 控制字符两类 hostile 输入已补 L0 用例并通过；仅余边界用例缺口，见 minor 第 3 条。

## 依赖方向审查

- `src/core/document/moon.pkg` 仅 import `hnlyxiaobing/moonwiki/src/core/model`，不含 `app`/根 `api`/`cli`/`platform`/`eval`；`scripts/audit_deps.mbtx` 在门禁中 `[PASS] dependency audit`（`violations=0`）。
- 无文件系统、网络、环境变量、时钟、随机源访问；`generated_at`/`commit` 由 `RenderContext` 显式传入（`render.mbt:168-178`），本包不读时钟。
- `core/document` 不 import 上层区，符合 core 区方向。

## 测试审查

- 56 个 L0 用例覆盖全部公开函数：`Confidence`/`ClaimKind`/三类 Block 访问器、`PageIr::parse_json`/`render_body`、`RenderContext::make`/全部访问器/`render_frontmatter`/`render_page`，`DocumentError::message` 通过稳定消息断言覆盖全部错误变体；对照组覆盖未知字段、重复键、越界 heading、空 text、非法 confidence/kind、缺失字段、控制字符、非法 JSON、Unicode 转义/代理对、深嵌套、slug/sources 控制字符。
- 期望失败全部用 `Result` + `match`；源码无 `panic`/`abort`/`try!`。`abort` 仅出现在测试夹具的不可达分支（`helpers_test.mbt:12,30,49,57`、`render_test.mbt:16`、`frontmatter_test.mbt:258,327`），符合红线。
- 无正则“抢救”正文、无占位实现、无 TODO/FIXME；确定性与字节稳定性用例存在（`render_test.mbt:96-106`、`frontmatter_test.mbt:14-38`）。
- 上轮指出的对抗性输入缺口已补齐（`parse_test.mbt:280-338`、`frontmatter_test.mbt:271-379`）。

## 测试期望变更审计（第 8 步）

`git diff --name-status main..HEAD`：`src/core/document/**` 12 个文件与 `checklist.md`/`report.md` 均为新增 `A`（新包）；`task.md` 为 `M` 且仅 §7 执行记录变化。修复提交 `834053f` 对测试文件的 diff 为纯追加：新增 3 条深嵌套用例与 3 条 slug/sources/frontmatter 控制字符用例，**未修改或删除任何既有断言与夹具期望**。不存在“改测试掩盖缺陷”。本项 PASS。

## 七项红线探针

1. **abort/panic 位置**：源码无 `abort`/`panic`/`try!`；`abort` 仅在测试夹具不可达分支。常规预期失败与本次修复后的超深嵌套均走 `Result`。PASS。
2. **模块级可变状态/全局单例**：无。无 `let mut`、`Ref`、全局单例；唯一全局 `let` 为只读常量 `max_json_nesting_depth`；`RenderContext`/`PageIr` 字段私有，只能经 `make`/`parse_json` 校验构造。PASS。
3. **凭据进入 URL/日志/缓存**：无 URL/缓存/日志构造，无 `api_key`/`token`/`secret`；`escape_text` 中和 URI 方案，`yaml_quote` 仅转义引号/反斜杠。PASS。
4. **公共 `.mbti` 泄漏 Port/provider/实验 runtime**：PASS。`.mbti`（`pkg.generated.mbti`）仅暴露 document 值类型、`@model.RepoPath` 与标准库 `Debug` derive；无 Port、无 provider、无 async/实验 runtime。
5. **关键事件丢失（sink 失败返回错误）**：N/A。本包无事件/sink/进度代码，不涉及事件契约。
6. **警告被忽略或压制**：PASS。唯一口径 `moon check -d` 通过，门禁为 `check --deny-warn`；本包无 `#[allow]`/warn 压制；`moon fmt --check` 通过。
7. **Recording/Replay miss/重复消费/脚本耗尽**：N/A。本包无 Recording/Replay 代码；相关契约属既有 SPI/fake 实现。

## 总结

上轮两个 blocker（JSON 递归无深度上限、slug/sources 控制字符导致 frontmatter 被 YAML 改写）已在源码与 6 条新增 L0 用例中真实修复，白名单 15 个文件全部合规，门禁、`moon check -d`、包内 56 个与全仓 165 个用例均可复现通过；仅余 4 条不阻断的 minor（错误定位信息、evidence id 诊断措辞、深度上限文档/边界用例、`page_id` 路径语义），建议在 002 冻结 `core:document@v1` 前清理，本轮结论 PASS。
