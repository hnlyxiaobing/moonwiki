---
task_id: M1-core-graph-001
title: 实现包识别、依赖边、入口与置信度
phase: M1
zone: core
package: src/core/graph
subagent: moonbit-core-dev
size: M
status: drafted
paths_write:
  - src/core/graph/**
  - docs/tasks/M1-core-graph-001/task.md
  - docs/tasks/M1-core-graph-001/checklist.md
  - docs/tasks/M1-core-graph-001/report.md
paths_read:
  - src/core/model/**
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/INDEX.md
  - docs/tasks/M0-infra-audit-000/report.md
depends_on: []
requires: core:model@v1
provides: core:graph@v1
---

## 1 目标与背景

在 `src/core/graph` 实现 `core:graph@v1`：从 `Snapshot` 清单（含调用方提供的清单文件文本）识别包/模块、构建内部依赖边、识别入口并给出置信度。对应架构 §4.2（graph：包识别、依赖边、入口、置信度）、§5.2 第 1 步（识别模块、计算不依赖模型的评分信号）、产品规格 §5.6（包识别、识别深度、跳过目录、无法识别时降级）。

本包只产出**结构信号**（包边界、依赖边、入口、fan-in 计数、置信度）。§5.6 的六项加权评分与页面预算属于 plan（W3），本包不实现加权求和，避免出现第二套漂移默认值。

## 2 职责边界

- 做：
  1. 核对 `core:model@v1` 已冻结且实现与 `.mbti` 一致；不一致置 `blocked` 并走 ICR。
  2. 创建 `src/core/graph/moon.pkg`，仅 import `hnlyxiaobing/moonwiki/src/core/model` 与必要标准库；不 import 上层区。
  3. 定义纯输入类型（如 `GraphInput`）：`Snapshot` 条目 + 调用方提供的“清单文件路径 → 文本”映射（文件读取由 platform 完成，本包不读盘）。
  4. 包识别：支持产品规格 §5.6 列出的清单文件（`package.json`、`Cargo.toml`、`go.mod`、`pyproject.toml`、`pom.xml`、`build.gradle(.kts)`、`*.csproj`、`moon.mod`/`moon.mod.json`、`composer.json`、`Gemfile`、`mix.exs`）与工作区标记（`pnpm-workspace.yaml`、`lerna.json`、`nx.json`、`turbo.json`、`go.work`、Cargo `[workspace]`）；识别深度 ≤ 4。
  5. 跳过目录：`node_modules`、`vendor`、`dist` 及构建产物目录；不得把被跳过目录内的清单当作包。
  6. 降级：无法识别任何包时，以顶层目录为范围单位并标记 `low` 置信度，不得静默返回空图。
  7. 依赖边：由调用方提供的清单文本解析内部包依赖（相对路径/workspace/模块名匹配），只保留指向本快照内已识别包的有向边；无法解析的项记录为警告而非 panic。
  8. 入口识别：按 `main`/`index`/`server`/`app`/CLI 入口命名与清单字段做确定性识别。
  9. 输出 `PackageGraph`：包节点（路径、类型、置信度、入口）、依赖边、每包 fan-in 计数、警告列表；排序与平局按 `RepoPath::compare` / 包路径字典序稳定。
  10. 同输入同输出；不读时间、环境、随机。为所有公开类型/函数写文档注释与黑盒 L0 测试（`@graph.` 限定）。
- 不做：
  - 不实现六项加权评分、页面预算、scope 收缩决策（属于 plan）。
  - 不调用模型/embedding，不做语义依赖推断；只做确定性的清单结构与文本解析。
  - 不读文件系统、网络、环境变量、时钟、随机源。
  - 不修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## 3 输入与依赖

- 上游契约：`core:model@v1`（`Snapshot`、`FileEntry`、`RepoPath`、`FileKind`、`ModelError`），以 `.mbti` 为准。
- 权威规则来源：产品规格 §5.6（包识别清单、识别深度 ≤4、跳过目录、工作区标记、无法识别降级与低置信度）；架构 §4.2、§5.2 第 1 步。
- 依赖清单文本由调用方以映射传入；本包不假设文件存在性，缺失按警告处理。
- 精确类型名与签名以最终 `.mbti` 为准，但不得削弱不变量。

## 4 交付物

1. `src/core/graph/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码：包识别、依赖解析、入口识别、图组装与错误/警告。
3. 同包黑盒 `*_test.mbt`，覆盖全部公开函数与下述不变量。
4. 由 `moon info` 生成并随源码同一提交的 `src/core/graph/pkg.generated.mbti`；禁止手工编辑。
5. `checklist.md`、`report.md`，记录实际命令、退出码、用例数与偏差。
6. `task.md` 仅允许在 §7 追加执行记录。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon run scripts/gate.mbtx --task M1-core-graph-001 --base main` → `[GATE] PASS`。
2. `moon test src/core/graph -v` 全部通过；本包用例数 ≥ 35，0 个测试视为失败。
3. `moon info` 生成 `src/core/graph/pkg.generated.mbti` 并与源码同一提交；相对基线 `.mbti` 删除行 = 0。
4. 契约提供物：下列公开 API 均有文档注释，且每条不变量有对应 L0 用例——
   - 各清单类型均能被识别为包；未知清单不误报；
   - 识别深度 > 4 的嵌套清单不被当作独立包；
   - `node_modules`/`vendor`/`dist` 内清单被跳过；
   - 工作区标记使子包归属同一 workspace 且不重复计数；
   - 无任何清单时降级为顶层目录且置信度为 `low`；
   - 依赖边只指向快照内已识别包，外部/缺失依赖记为警告；
   - 入口识别命中断言（main/index/server/app/CLI）与未命中不误判；
   - fan-in 计数确定性正确；输出排序与平局稳定；
   - 同一输入重复调用结果 `Eq` 相等。
5. `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval`。
6. `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
7. `checklist.md` 全部勾选；`report.md` 无“占位/待补/TODO”，偏差已声明。

## 6 禁止事项

- 禁止修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。
- 禁止 import 上层区或访问文件系统/网络/环境/时钟/随机源；测试不得访问真实外部资源。
- 禁止调用真实模型/embedding API。
- 禁止手工编辑 `.mbti`；禁止删除或改义 `core:model@v1` 既有公开符号。
- 禁止用 `panic`/`abort`/`try!` 处理预期失败；返回 `Result` 的函数用 `match`。
- 禁止削弱或删除任何既有测试断言。
- 禁止在本包实现六项加权评分、页面预算或语义依赖推断。

## 7 执行记录（子 Agent 填写）

- 开始时间：2026-12-10（Asia/Shanghai）
- 实际执行目录 / worktree：`D:\MoonBit\moonwiki\.worktrees\M1-core-graph-001`，分支 `task/M1-core-graph-001`
- `core:model@v1` 核对结果：已冻结且存在；`src/core/model/pkg.generated.mbti` 与源码一致，提供 `Snapshot`、`FileEntry`、`RepoPath`、`FileKind`、`ModelError`，未修改契约
- 关键决策：`PackagePath` 以 `""` 表示仓库根；深度按清单目录段数 ≤4；workspace 标记只提供归属、不额外生成节点；置信度 `High`/`Medium`/`Low`；入口声明优先于命名；外部依赖按包聚合为单条警告；`analyze` 为全函数，失败仅出现在输入构造
- `.mbti` 核对：`moon info` 生成 `src/core/graph/pkg.generated.mbti`，与源码同一提交（`2cfb5128b8d754eee8eae0df091ce1829153bf2d`），未手工编辑，删除行 = 0
- 偏差说明：见 `docs/tasks/M1-core-graph-001/report.md`（无占位/TODO；Gradle 依赖边为空等范围说明已声明）
- G1 自检结果：`moon run scripts/gate.mbtx --task M1-core-graph-001 --base main` → `[GATE] PASS`；`moon test src/core/graph` 78 passed / 0 failed；`moon test` 187 passed / 0 failed；`moon check -d`、`moon fmt --check`、`audit_deps` 均退出 0
