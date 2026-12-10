# Review: M1-entry-cli-001
- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（12 个变更文件全部落在 `paths_write` 内；`moon.mod` 未出现在 diff 中）
- 构建与测试: PASS（详见下文复跑证据）
- 发现计数: blocker 0 | major 0 | minor 3

## 独立复跑证据（评审员在 worktree 绝对路径 `D:/MoonBit/moonwiki/.worktrees/M1-entry-cli-001` 内亲自执行）

入口核对：
- `git log --oneline e647c38..HEAD` 非空（4 commits：`9ee4b1d`/`03f968e`/`d0ec703`/`66d1f22`）。
- `git status --porcelain` 为空（工作树干净）。
- `git rev-parse --show-toplevel` = `D:/MoonBit/moonwiki/.worktrees/M1-entry-cli-001`（确在任务 worktree，非主检出代跑）。

门禁：
| 命令 | 退出码 | 末行 / 关键行 |
|---|---|---|
| `moon check -d` | 0 | `Finished. moon: no work to do`（仅 `src/eval` 与 `src/cli` 两条既有 blackbox-test-input 基线提示，非错误，M1 基线即存在，本任务未引入新警告） |
| `moon test src/cli -v` | 0 | `Total tests: 40, passed: 40, failed: 0.` |
| `moon run scripts/gate.mbtx --task M1-entry-cli-001 --base main` | 0 | `[PASS] fmt --check` / `[PASS] check --deny-warn` / `[PASS] test` / `[PASS] dependency audit` / `[PASS] whitelist audit (12 changed files, all within paths_write)` / `[GATE] PASS`；隔离行 `[INFO] isolation: worktree (git-dir ...M1-entry-cli-001)` |
| `moon build` | 0 | 产出 `_build/native/debug/build/src/cli/cli.exe` |

G1 自检可复现，与 report.md §3 原文一致。

## 白名单审计（diff 对照 paths_write）

`git diff --name-only e647c38..HEAD` 共 12 个文件：
- `src/cli/{args,cli_test,commands,exit_codes,fs,json,main}.mbt`、`src/cli/moon.pkg`、`src/cli/pkg.generated.mbti`、`src/cli/stub.c` —— 全部匹配 `src/cli/**`。
- `docs/tasks/M1-entry-cli-001/{checklist,report}.md` —— 匹配 `docs/tasks/M1-entry-cli-001/*`。
- `task.md` 在 `paths_write` 内但本次未修改（允许，非越界）。

差集为空，无越界文件。`moon.mod` 不在 diff 中（符合任务书 §6 禁止事项）。

## 二进制实测证据（真跑，非仅编译）

在干净临时目录与 worktree 内执行 `_build/native/debug/build/src/cli/cli.exe`，stdout/stderr 分离捕获：

| 调用 | 退出码 | stdout | stderr |
|---|---|---|---|
| `--help` | 0 | 空（len 0） | 完整 usage 文本（1640 B） |
| 无参 | 0 | 空 | usage（无参走 Help 分支，退出 0） |
| `bogus`（未知命令） | 2 | 空 | `error: unknown command: bogus` + usage |
| `version` | 0 | `moonwiki 0.1.0` | 空 |
| `doctor --json` | 0 | `{"kind":"doctor","git_repo":false,"github_token":false,"openai_api_key":false,"offline":true}` | 空 |
| `config list --json` | 0 | `{"kind":"config","action":"list","project.language":"zh","project.output":"wiki","quality.allow_partial":"false"}` | 空 |
| `config set model.base_url http://evil` | 2 | 空 | `error: refusing to write model.base_url into repo config; ...` |
| `index rebuild --json --subdir docs/tasks/M1-entry-cli-001`（真实仓库） | 0 | 3 行 NDJSON：`index.start` / `index.done` / `run_finished` | 空（len 0） |

关键验证：
- **UInt16→Char 修复二进制级通过**：`doctor --json` 与 `index rebuild --json` 的 JSON 键均为字形（`"kind"`/`"run_id"`/`"seq"`/`"payload"`/`"type"`/`"command"` 等），未出现十进制码点串（如 `"107105110100"`）。确认 `json_escape`/`sub`/`drop_prefix`/`first_segment` 改用 `for c in s`（`Char`）+ `c.to_string()` 的修复在产物中生效。
- **stdout/stderr 分离**：成功命令 stdout 仅机器可解析输出（版本串 / NDJSON / JSON），诊断与错误全部在 stderr；无混入。
- **退出码映射只在 cli**：未知命令→2、禁键写入→2、成功→0，与 `exit_codes.mbt` 映射表一致；session/usecases 无退出码逻辑（grep 全仓 `@env.exit` 仅 `src/cli/main.mbt` 调用）。
- **可执行包机制**：`src/cli/moon.pkg` 声明 `pkgtype(kind: "executable")`，子目录 `fn main` 成功编译为 `cli.exe` 并可运行。
- **凭据红线二进制级生效**：`config set model.base_url` 被拒绝；`init` 生成的 `.moonwiki.toml` 仅含 `project/repository/monorepo/quality` 段，无 `base_url`/`api_key_env`/`proxy`/`pricing`；`doctor` 只输出 env 存在性布尔值，不泄漏凭据值。

## 七项红线探针结论

1. **abort/panic**：仅出现在 `src/cli/cli_test.mbt` 测试夹具（`abort(...)` 用于不可达分支断言），生产代码无 panic；所有失败走 `Result`/`CliOutcome`。PASS。
2. **模块级可变状态/全局单例**：无（grep 模块级 `let mut` 为空；`FakeFileSystem` 的 backing 数组随实例返回调用方，非全局）。PASS。
3. **凭据进入 URL/日志/缓存**：doctor 仅 `@env.get_env_var(...) != None` 布尔判断，不写值；无 userinfo/token/api_key 进入 URL 或日志。PASS。
4. **公共 .mbti 泄漏**：`pkg.generated.mbti` 仅引用 `@session.*`/`@spi.*` 与基本类型、entry 区自有类型（`JsonProgressSink`/`FakeFileSystem`/`RealFileSystem`/`Stdio`/`FileSystem`），无具体 provider（如 `GitCliAccess`）、无第 5 类 Port、无实验 runtime。PASS。
5. **关键事件丢失**：`JsonProgressSink` 同步写，事件在返回前已交付，不会静默丢弃（见 minor-2 关于错误传播路径的说明）。PASS。
6. **警告被忽略/压制**：`moon check -d` 为唯一口径且 exit 0；两条 blackbox-test-input 提示为 `src/eval`/`src/cli` 基线既有（`src/eval` 本任务未触碰），非本任务引入或压制。PASS。
7. **Recording/Replay**：`exit_codes.mbt:77-79` 显式将 `SpiError::{ReplayMiss, ReplayConsumed, ScriptExhausted}` 映射到退出码 7，不被吞掉。PASS。

## 架构 §13 核对（zone=entry：条目 1/8/9/10/12，全部另查 12）

- **§13-1**（仓库内容→可信配置/网络目标/输出路径/秘密通道）：无。`config set` 强制拒绝信任域禁键；`doctor` 不写配置；无通道。PASS。
- **§13-8**（非产品所需公共 Port/全局状态/隐式环境开关/通用插件）：新增的 `FileSystem` trait 与 `JsonProgressSink` 均为 entry 区产品所需，无全局单例、无插件体系。PASS。
- **§13-9**（丢失关键事件）：同步交付，不丢失（minor-2 记录错误传播路径缺失）。PASS。
- **§13-10**（定位有效率当语义正确率/单次竞品当业界平均）：cli 无此类宣称。PASS。
- **§13-12**（契约版本/追踪矩阵/实测证据）：`.mbti` 与源码同提交、删除行 0、禁手改；report 含 gate/test/二进制实测证据；本任务不修改 api/session 契约，无需契约版本号变更。PASS。

依赖方向红线（核心）：`scripts/audit_deps.mbtx:500-507` 强制 Cli 区只能依赖 `ApiRoot`/`ApiSpi`/`Cli`，gate `[PASS] dependency audit` 已执行；评审员独立 grep `src/cli` 全目录，`@(app|core|usecases|platform)` 零匹配。`src/cli/moon.pkg` import 仅 `@session`/`@spi` + stdlib（`env`/`encoding/utf8`）。DTO 构造/读取均走 `@session.*`。PASS。

测试期望变更审计：`git diff --stat` 显示 `src/cli/**` 全部为新增（仅 `checklist.md` 有 5 行 `[ ]`→`[x]` 勾选，非断言），无任何既有测试断言被修改或删除。PASS。

## 声明偏差诚实性（report §5）

逐条核对均如实声明且与源码一致，无隐瞒 blocker：
- `budget`/`scope`/`source_link_mode`/`snapshot` 未接线 → `args.mbt` 解析但 `build_generate_options` 取默认值，属实。
- `update` 无 previous-state 加载器 → `commands.mbt:378` 经 `rebuild_index` 取基线快照，属实。
- `validate` `evidence = []` → `commands.mbt:993` 字面量 `evidence: []`，属实。
- `doctor` 离线 → `run_doctor` 仅 `fs.exists` + `@env.get_env_var`，属实。
- `--json` 同步直写无有界队列 → `JsonProgressSink` 同步写，属实（已声明为已知简化）。
- 上游不发 usage 事件 → `ndjson_of_event` 已实现 Usage 序列化且 L0 用合成事件验证，属实。
- task.md v1/v2 不一致 → 见 minor-3，属实声明。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | `src/cli/args.mbt:406-427` + `src/cli/commands.mbt:1096-1117` | `init --json` 被 `parse_init` 接受但 `run_init` 忽略该标志，`--json` 模式下 stdout 仍输出人类可读文本（二进制实测确认），与同区 `doctor`/`config`  honoring `--json` 不一致，也偏离任务书 §2「`--json` 时 stdout 只输出 NDJSON」的契约。此偏差未在 report §5 声明。 | §13-12 / 任务 §2 | 为 `init --json` 输出一个 JSON 结果对象，或显式拒绝 `init` 的 `--json`（报错 exit 2）；并补一条 L0 断言。 |
| minor | `src/cli/json.mbt:257-262` | `JsonProgressSink::emit` 的 `out : (String) -> Unit` 无法传递写失败，故 `emit` 恒返回 `Ok(())`；report §2/§4 声称「写失败返回 `Err(Sink)`」并不严格成立。事件因同步写入不会静默丢失，但写错误不会以 `Result` 形式回到调用方（会表现为运行时中止）。 | §13-9 | 要么让 `out` 返回 `Result[Unit, SpiError]` 并在 emit 中透传，要么在 report 中将声明订正为「写失败以运行时错误暴露、不静默丢弃」；当前不构成事件丢失。 |
| minor | `docs/tasks/M1-entry-cli-001/task.md:53` | 任务书 §3 正文仍写 `requires：api:session@v1`，而 frontmatter（第 29 行）与 `task.yaml` 均为 `v2`。report §5 已如实声明此不一致，实现全程按 v2 核对（无误用 v1 签名）。该文件不在本次 diff 中（预先存在）。 | §13-12 | 主控合并时将 task.md §3 正文订正为 `api:session@v2`，消除正文与 frontmatter 的歧义。 |

## 总结

M1-entry-cli-001 交付质量达标：全命令面、退出码映射（仅在 cli）、`--json` NDJSON、L0 契约测试均交付；依赖方向红线（cli→仅 api/session+spi）经 gate 与独立 grep 双重验证；`moon check -d` 零错误、`moon test src/cli` 40/40 通过、gate `[GATE] PASS` 且隔离为 worktree，G1 可复现；二进制真跑验证了 UInt16→Char 修复、stdout/stderr 分离与信任域禁键拒绝。无 blocker / major，3 条 minor 均为非阻塞的契约一致性与声明精确性问题，不影响合并。
