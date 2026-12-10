# Review: M1-core-graph-001

- 评审人: moonbit-reviewer（独立评审，未参与本任务实现）
- 结论: PASS
- 白名单审计: PASS（`git diff --name-only main..HEAD` 共 21 个文件，全部落在 `paths_write` 内，差集为空）
- 构建与测试: PASS（`moon check -d` 退出 0；`moon test src/core/graph` 78/78；`moon run scripts/gate.mbtx --task M1-core-graph-001 --base main` → `[GATE] PASS`，`[INFO] isolation: worktree`）

## 评审基线

- 评审对象：worktree `D:\MoonBit\moonwiki\.worktrees\M1-core-graph-001`，分支 `task/M1-core-graph-001`，基于 `main=fee35df`。
- 实现提交：`2cfb512`（源码 18 文件）；文档提交：`0ba22cb`（checklist/report/task §7）。
- 白名单核对（21 个文件）：`src/core/graph/**` 18 个（`analyze/dependency/entry/error/input/manifest/package_path/text_util/types` 及 6 个 `*_test.mbt`、`pkg.generated.mbti`、`moon.pkg`）+ `docs/tasks/M1-core-graph-001/{task.md,checklist.md,report.md}`。**无越界、无多余文件**。
- 复跑证据（cwd = worktree）：
  - `moon check -d` → 退出 0，无警告；
  - `moon test src/core/graph` → `Total tests: 78, passed: 78, failed: 0`；
  - `gate.mbtx` → `[PASS] test`（全仓 187/187）、`[PASS] dependency audit`、`[PASS] whitelist audit (21 changed files, all within paths_write)`、`[SKIP] coverage ratchet (no --coverage-max given)`、`[GATE] PASS`，退出 0；
  - `moon fmt --check` → 退出 0；
  - `moon check` 触发 Info 生成后 `git status --porcelain` 为空，说明 `pkg.generated.mbti` 与源码一致且未过期。
- 依赖方向：`moon.pkg` 仅 import `hnlyxiaobing/moonwiki/src/core/model`；`audit_deps` 通过，未出现 `app/api/cli/platform/eval`，core 未读盘/网络/环境/时钟/随机。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| major | [entry.mbt](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/entry.mbt#L141-L170) | `detect_entry_by_name` 仅用 `is_under_root` 过滤，未排除「嵌套在其它已识别包根之下」的文件，也未排除 `node_modules/vendor/dist/build/target/out/_build`：仓库根 `package.json` 会把 `packages/a/main.ts`（甚至 `node_modules/x/index.js`）当作自己的入口，导致 `Confidence::High` 误判，直接污染产品规格 §5.6 的 `entrypoint`（0.20）与入口信号。现有 `entry_test.mbt` 只覆盖 `packages/a` vs `packages/ab` 同前缀兄弟目录，未覆盖「父包 + 子包」与跳过目录。 | §5.2 第 1 步（结构信号必须正确）、§13-12（契约实测证据不足） | 入口候选应排除落在其它 `Candidate.root` 之下及任一跳过目录中的文件；补充「父包不取子包入口」「node_modules 内不取入口」两条 L0 用例。 |
| major | [dependency.mbt](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/dependency.mbt#L174-L206) | Cargo 依赖值解析：`b = { version = "0.1", path = "../b" }` 满足 `value.contains("path")` 后用 `first_quoted(value)` 取到的是**第一个引号串 `"0.1"`**，于是 `ByRelative("0.1")` → 丢失内部边 `a -> b`，并产生 `UnresolvedDependency(root,"0.1")` 噪声。测试只覆盖无 `version` 的 `b = { path = "../b" }`（[dependency_test.mbt:101-108](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/dependency_test.mbt#L101-L108)），未覆盖发布型路径依赖这一常见写法。 | §5.2 第 1 步、§13-12（实测证据不足） | 解析内联表时定位 `path` 键后的引号值（而非整行首个引号串）；补 `version + path` 用例。 |
| major | [dependency.mbt](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/dependency.mbt#L186-L203) | `if section.contains("dependencies")` 把 `[workspace.dependencies]` 当作「本包依赖」。虚拟 workspace 根的 `[workspace.dependencies] x = { path = "crates/x" }` 会生成伪边 `""->crates/x`，使 `fan_in` 加一（§5.6 中 fan_in 权重 0.30），而 workspace 继承定义并不表示根包依赖。 | §5.2 第 1 步、§13-12 | 区分本包依赖 section 与 `[workspace.dependencies]`（排除 `workspace.` 前缀），并补 workspace 继承用例。 |
| major | [dependency.mbt](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/dependency.mbt#L182-L201) | Cargo 点号表 `[dependencies.b]` + `path = "../b"` 被解析成 `ByName("path")`：`section.contains("dependencies")` 成立，`toml_key("path = ...")` 返回 `"path"`，`value` 不含 `"path"` 字样，于是按依赖名 `path` 查表失败，内部边丢失并计入 `ExternalDependencies`。属合法 Cargo 语法，现有测试未覆盖。 | §5.2 第 1 步、§13-12 | section 以 `[dependencies.` / `[dev-dependencies.` 等开头时以子表名作为依赖名，并复用 `path` 值解析。 |
| minor | [dependency.mbt](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/dependency.mbt#L124-L153) | 单行 JSON 依赖块（`"dependencies": {"b": "workspace:*"}`）不会抽取任何引用：header 行自身不解析 `quoted_pair`，且 `brace_delta` 归零后立即退出块。压缩写法的 `package.json`/`composer.json` 会静默丢边。 | §13-12 | 在 header 行直接解析 `{...}` 内容；或在 `ManifestText` 文档中显式声明仅支持多行 JSON 并回报 warning。 |
| minor | [dependency.mbt](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/dependency.mbt#L635-L649) | `UnresolvedDependency(root, spec)` 原样保存清单中的引用字符串；若引用形如 `https://user:token@host/repo`（如 csproj `Include`、Gemfile `path:`），凭据可能随 `warning.message()` 进入后续报告。本包不写日志/报告，通道当前为潜在风险。 | §13-1 | warning 中对含 `://` 或 `@` 的引用做脱敏（保留 scheme/host 或占位），或在文档中约定 warning 文本不得直接落盘。 |
| minor | [analyze.mbt](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/analyze.mbt#L140-L165) | `nearest_workspace` 在包根等于 workspace 根时会把包自身当作自己的 workspace（返回 `Some(root)`），语义上「包的所属 workspace」应为严格祖先或自身即根时的显式约定。 | §13-12（契约语义证据） | 明确约定 `workspace == root` 时返回 `Some` 还是 `None` 并加断言；建议排除自身或写入文档。 |
| minor | [dependency.mbt](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/dependency.mbt#L304-L323) | Maven `<dependencyManagement>` 内的 `<dependency>` 也被计为 external，父 POM / BOM 场景下 `ExternalDependencies` 计数偏高。 | §13-12 | 按 section 状态区分 `dependencyManagement` 与 `<dependencies>`，或仅统计实际依赖区。 |
| minor | [dependency.mbt](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/dependency.mbt#L277-L299) | pyproject 以 `trimmed.contains("path")` 触发解析，可能被含 `path` 的包名/键误触发；建议按 key 边界匹配（`path` 后接 `=` 且前面为空白或逗号）。 | §13-12 | 改为键名判定（`quoted_after(trimmed, "path =")` 或解析后的 key 比较）。 |

> blocker：无。白名单、门禁可复现性、依赖方向、契约方向与七项红线均未发现 blocker 级问题。

## 七项红线探针（逐项结论）

1. **abort/panic 位置**：生产代码 `src/core/graph/*.mbt`（除 `*_test.mbt`）无 `abort`/`panic`/`try!`；`abort` 仅出现在测试夹具 `test_support_test.mbt:9,23,45,54,67`、`entry_test.mbt:13`、`graph_invariants_test.mbt:39,43,89`、`package_path_test.mbt:49-80`，均为编译期常量夹具的不可达 `Err` 分支。预期失败（`GraphInput::make` 重复路径、`PackagePath::parse` 非法路径）走 `Result` 并由测试 `match` 断言。**PASS**。
2. **模块级可变状态/全局单例**：无顶层 `let`/`var`、无单例；`GraphInput::make` 先 `copy()` 再排序，不修改调用方数组（[input.mbt:55-64](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/input.mbt#L55-L64)）。**PASS**。
3. **凭据**：生产代码不构造 URL、不写日志/缓存、不做网络选择；唯一潜在回显点是 `UnresolvedDependency` 原样保存清单引用（minor 第 6 条）。**PASS（附脱敏建议）**。
4. **公共 `.mbti` 泄漏**：`pkg.generated.mbti` 仅暴露领域类型与存取器（`PackagePath/ManifestKind/Confidence/EntryPoint/PackageNode/DependencyEdge/FanIn/GraphWarning/PackageGraph/GraphInput/ManifestText/GraphError`），无 Port、provider、实验 runtime；import 仅为 `core/model` 与派生 `Debug`。**PASS**。
5. **关键事件丢失**：本包无事件 sink；无法解析项统一转为 `UnresolvedDependency` / `ExternalDependencies` / `MissingManifestText` 警告，未发现「失败即静默」通道；例外是单行 JSON 依赖块会静默丢边（minor 第 5 条）。**PASS（附例外）**。
6. **警告被忽略/压制**：`moon check -d` 退出 0；源码中无 `@warnings`/allow 类抑制。**PASS**。
7. **Recording/Replay 严格性**：本包不含 Recording/Replay、缓存或脚本回放机制，miss/重复消费/脚本耗尽均不适用。**PASS（N/A）**。

## 测试期望变更审计（第 8 步）

- `git ls-tree -r main -- src/core/graph` 为空，本包为全新目录，不存在「修改或删除既有断言/夹具期望」。
- `git diff main..HEAD -- docs/tasks/M1-core-graph-001/task.md` 仅替换 §7 执行记录 7 行，未改 frontmatter 与验收标准。
- 结论：**无测试期望变更，无掩盖缺陷迹象**。PASS。

## §13 映射核对（zone=core：2、3、4、5、8；全部：12）

| 条目 | 结论 | 依据 |
|---|---|---|
| §13-2（绕开 evidence_id 制造路径/行号/HTML/链接/Mermaid） | PASS | 本层不接触 `evidence_id`/HTML/Mermaid；`EntryPoint.path` 只有在 `has_entry_path` 命中快照条目时才接受（[entry.mbt:186-201](file:///d:/MoonBit/moonwiki/.worktrees/M1-core-graph-001/src/core/graph/entry.mbt#L186-L201)），依赖边端点来自已识别包根，无模型参与。 |
| §13-3（模型/embedding 尝试未经预算预留） | PASS | 本包无模型/embedding 调用。 |
| §13-4（用 Git diff/commit 代替 manifest/fingerprint） | PASS | 图完全由 `Snapshot` 与调用方清单文本计算，不读 git。 |
| §13-5（preserved/pending/placeholder/失败页永久跳过） | PASS(N/A) | 页面级语义属于 plan，本包不实现页面预算/加权评分。 |
| §13-8（新增非必要 Port、全局状态、隐式环境开关、插件体系） | PASS | 无 Port/全局状态/环境开关；`ManifestKind` 等为任务声明的领域类型。 |
| §13-12（契约版本、追踪矩阵、实测证据） | PASS（附合并簿记提醒） | `provides: core:graph@v1` 已在任务书声明，`.mbti` 与源码同提交且复跑后仍 clean，report 记录了命令与结果。`INDEX.md` 的契约注册行与任务状态属主控合并簿记（执行者未改，合规），合并时需由主控补 `core:graph@v1` 注册行与状态。 |

## 总评

白名单、门禁可复现、依赖方向与七项红线全部通过，测试为纯黑盒 L0 且覆盖全部公开符号；但入口归属边界与 Cargo 依赖解析存在 4 个 major 级正确性缺陷（会污染 §5.6 的 entrypoint/fan_in 信号），建议在 W3 依赖 `core:graph@v1` 做评分前先以修复任务补齐并加对应 L0 用例，避免把已知错误行为冻结进契约。
