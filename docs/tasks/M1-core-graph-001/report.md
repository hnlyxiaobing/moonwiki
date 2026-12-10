# M1-core-graph-001 交付报告

## 概要

- 任务：实现 `core:graph@v1`（包识别、依赖边、入口、置信度）
- 执行 worktree：`D:\MoonBit\moonwiki\.worktrees\M1-core-graph-001`
- 分支：`task/M1-core-graph-001`
- 实现提交：`2cfb5128b8d754eee8eae0df091ce1829153bf2d`
- 状态：实现与 L0 测试完成，G1 自检通过；未合并、未改 `INDEX.md` 或任务状态

## 契约核对

`core:model@v1` 已冻结且真实存在：`src/core/model/pkg.generated.mbti` 提供本任务声明的
`Snapshot`、`FileEntry`、`RepoPath`、`FileKind`、`ModelError`，与源码一致。未修改契约，
未新增对 `app`/`api`/`cli`/`platform`/`eval` 的依赖。

## 交付物

| 文件 | 内容 |
|---|---|
| `src/core/graph/moon.pkg` | 仅依赖 `core/model` 与标准库 |
| `src/core/graph/types.mbt` | 公开类型：`PackagePath` 之外的 `PackageKind`、`Confidence`、`EntryKind`、`EntryPoint`、`PackageNode`、`DependencyEdge`、`FanIn`、`GraphWarning`、`PackageGraph` |
| `src/core/graph/package_path.mbt` | `PackagePath`（`""` 表示仓库根）、路径拆分/解析/相对引用消解、跳过目录、稳定排序 |
| `src/core/graph/manifest.mbt` | 11 种清单方言与工作区标记识别 |
| `src/core/graph/input.mbt` | `ManifestText`、`GraphInput`（排序、重复路径拒绝） |
| `src/core/graph/entry.mbt` | 确定性入口识别（命名 + npm `main`/`bin`、Cargo `[[bin]]`） |
| `src/core/graph/dependency.mbt` | 各清单依赖抽取、名称表、相对路径解析、警告与 fan-in 输入 |
| `src/core/graph/analyze.mbt` | 包发现、workspace 归属、节点/边/警告装配、降级 |
| `src/core/graph/*_test.mbt` | 黑盒 L0 测试 78 例（`@graph.` 限定） |
| `src/core/graph/pkg.generated.mbti` | `moon info` 生成，与源码同一提交，未手工编辑 |

## 验收命令与结果

均在 worktree 根目录执行（cwd = `D:\MoonBit\moonwiki\.worktrees\M1-core-graph-001`）。

| 命令 | 结果 |
|---|---|
| `moon fmt --check` | 退出 0 |
| `moon check -d` | 退出 0（无警告） |
| `moon test src/core/graph` | `Total tests: 78, passed: 78, failed: 0` |
| `moon test` | `Total tests: 187, passed: 187, failed: 0` |
| `moon run scripts/audit_deps.mbtx --root .` | 退出 0，`packages=3 violations=0` |
| `moon run scripts/gate.mbtx --task M1-core-graph-001 --base main` | `[GATE] PASS`，`[INFO] isolation: worktree`，whitelist 18 个文件全在 `paths_write` |
| `git diff --name-only main..HEAD` 与 `paths_write` 差集 | 空 |

`.mbti` 相对基线：本包为新增契约，无删除行；`moon info` 后 `moon fmt --check` 与
`moon check -d` 仍通过。

## 不变量覆盖（对应任务书 §5.4）

- 各清单类型识别：`manifest_test.mbt`（11 类 + 未知清单不误报）
- 深度 >4 不成为独立包：`recognition_test.mbt`
- `node_modules`/`vendor`/`dist`/构建目录跳过：`recognition_test.mbt`
- 工作区归属且不重复计数：`recognition_test.mbt`（pnpm、Cargo `[workspace]`）
- 无清单降级为顶层目录 + `Low`：`recognition_test.mbt`
- 依赖边仅指向已识别包；外部/缺失记警告：`dependency_test.mbt`
- 入口命中与不误判（main/index/server/app/CLI、未命中、`index.md`）：`entry_test.mbt`
- fan-in 与排序稳定：`dependency_test.mbt`、`graph_invariants_test.mbt`
- 同输入重复调用 `Eq`：`graph_invariants_test.mbt`

## 关键决策

1. **包根表示**：`PackagePath` 以 `""` 表示仓库根，其余值必须通过 `RepoPath` 校验；
   排序为码元字典序，根优先，与 `RepoPath::compare` 一致。
2. **识别深度**：以清单所在目录的段数计深度，≤4 识别，>4 忽略；跳过目录中的清单与
   工作区标记同样不计。
3. **工作区**：标记目录只作为 workspace 根归属信息，不额外生成节点；同一目录多个标记
   去重，因此不会重复计数。
4. **置信度**：`High` = 清单 + 入口；`Medium` = 清单无入口；`Low` = 降级目录。任务书
   未冻结更多等级，未引入额外默认值。
5. **入口优先级**：清单声明（且文件确实在快照内）优先，其后按 `main > cli > server >
   app > index`，同等级按路径码元序。
6. **外部依赖**：注册表/版本依赖不建边，按包聚合为单条 `ExternalDependencies` 警告，
   避免逐条噪声；本地意图（`file:`/`link:`/相对路径/`path =`）无法解析时记
   `UnresolvedDependency`。
7. **`analyze` 为全函数**：唯一可预期失败在 `GraphInput::make`（重复清单路径）与
   `PackagePath::parse`（非法根），以 `Result` 表达；分析期异常全部进入警告。

## 偏差与范围说明

无占位、无 TODO、无待补实现。以下为任务书允许范围内的显式范围说明：

1. **Gradle 依赖边为空**：Gradle 的模块列表位于 `settings.gradle(.kts)`，不在产品规格
   §5.6 的清单集合内；本包只识别 `build.gradle(.kts)` 为包，不臆造依赖边。
2. **入口字段范围**：解析 npm `main`/`bin` 与 Cargo `[[bin]] path`；其余方言依赖确定性
   文件命名识别（`main`/`index`/`server`/`app`/`cli` + 源码扩展名），未扩展推测性字段。
3. **名称匹配为最佳努力**：npm/Cargo/go/pyproject/composer/moon.mod 使用清单声明的包名
   匹配内部依赖；Maven artifact 与 Gradle 名称不参与匹配，避免误连。
4. **`moon.mod` 依赖**：当前 `moon.mod` 格式不含依赖表，故只参与包识别与名称表，不产生边。
5. **文本解析为行级确定性扫描**，不引入 JSON/TOML 第三方解析器；无法识别的行按警告或
   忽略处理，绝不 panic。

## 后续交接

- 分支 `task/M1-core-graph-001` 已提交实现与文档，交回主控合并。
- 未修改 `INDEX.md`、任务状态、`moon.mod`、其他任务与 `.trae/**`。
