# M1-core-graph-001 执行清单

## 契约与环境

- [x] 读取任务书，确认 `zone: core`、`package: src/core/graph`
- [x] 在 worktree `D:\MoonBit\moonwiki\.worktrees\M1-core-graph-001`、分支 `task/M1-core-graph-001` 执行
- [x] 核对 `core:model@v1` 存在：`src/core/model/pkg.generated.mbti` 与源码一致（`Snapshot`/`FileEntry`/`RepoPath`/`FileKind`/`ModelError`）
- [x] 仅写 `paths_write` 白名单：`src/core/graph/**`、本任务 `task.md` §7、`checklist.md`、`report.md`
- [x] 未修改 `moon.mod`、`INDEX.md`、其他任务文件、`.trae/**`、`scripts/**`

## 职责边界（任务书 §2）

- [x] 创建 `src/core/graph/moon.pkg`，仅 import `hnlyxiaobing/moonwiki/src/core/model` 与标准库
- [x] 纯输入 `GraphInput`：`Snapshot` + 调用方提供的清单路径→文本映射；不读盘
- [x] 清单识别：`package.json`、`Cargo.toml`、`go.mod`、`pyproject.toml`、`pom.xml`、`build.gradle(.kts)`、`*.csproj`、`moon.mod`/`moon.mod.json`、`composer.json`、`Gemfile`、`mix.exs`
- [x] 工作区标记：`pnpm-workspace.yaml`、`lerna.json`、`nx.json`、`turbo.json`、`go.work`、Cargo `[workspace]`
- [x] 识别深度 ≤4；深度 5 的嵌套清单不成为独立包
- [x] 跳过 `node_modules`、`vendor`、`dist`、`build`、`target`、`out`、`_build`
- [x] 无法识别包时降级为顶层目录、`Low` 置信度并输出 `DegradedScope` 警告，不静默返回空图
- [x] 依赖边只保留指向快照内已识别包的有向边；无法解析的相对依赖记 `UnresolvedDependency` 警告
- [x] 外部/缺失依赖处理：缺失清单文本记 `MissingManifestText`；外部依赖按包聚合为 `ExternalDependencies`
- [x] 入口识别：`main`/`index`/`server`/`app`/`cli` 命名 + npm `main`/`bin` 与 Cargo `[[bin]]` 字段
- [x] 输出 `PackageGraph`：节点（路径、类型、置信度、入口、workspace）、边、fan-in、警告
- [x] 排序稳定：节点/ fan-in 按 `PackagePath` 码元字典序（根优先），边按 `(from, to)`
- [x] 同输入同输出；未读时间、环境、随机源
- [x] 未实现六项加权评分、页面预算、scope 收缩、语义依赖推断

## 测试与产物

- [x] 全部公开类型/函数有文档注释
- [x] 黑盒 L0 测试使用 `@graph.` 限定，覆盖全部公开函数与任务书不变量
- [x] 本包用例数 ≥35（实测 78）
- [x] `moon info` 生成 `src/core/graph/pkg.generated.mbti`，与源码同一提交，未手工编辑
- [x] 无 `panic`/`abort` 处理预期失败；测试夹具不可达分支使用 `abort`
- [x] 无 TODO/占位实现
- [x] `checklist.md`、`report.md` 完成，偏差在 `report.md` 声明

## 验收命令（G1 自检）

- [x] `moon run scripts/gate.mbtx --task M1-core-graph-001 --base main` → `[GATE] PASS`
- [x] `moon test src/core/graph` → 78 passed / 0 failed
- [x] `moon test` → 187 passed / 0 failed
- [x] `moon check -d` → 退出 0
- [x] `moon fmt --check` → 退出 0
- [x] `moon run scripts/audit_deps.mbtx --root .` → 退出 0
- [x] `git diff --name-only main..HEAD` 全部落在 `paths_write`
