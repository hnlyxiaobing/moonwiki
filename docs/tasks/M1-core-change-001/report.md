# M1-core-change-001 交付报告

- 任务：实现清单比较、影响传播与人工修改判定
- 分支：`task/M1-core-change-001`
- 工作树：`.worktrees/M1-core-change-001`
- 契约：提供 `core:change@v1`；消费已冻结的 `core:model@v1`、`core:graph@v1`

## 1 上游契约核对

- `src/core/model/pkg.generated.mbti` 存在，提供任务书要求的 `Snapshot`、`FileEntry`、
  `RepoPath`、`FileKind`、`ModelError`，与源码一致。
- `src/core/graph/pkg.generated.mbti` 存在，提供任务书要求的 `PackageGraph`、
  `PackageNode`、`DependencyEdge`、`PackagePath`，与源码一致。
- 未修改两包任何符号，未新增对 `app`、根 `api`、`cli`、`platform`、`eval` 的依赖。

## 2 实现内容

| 文件 | 内容 |
|---|---|
| `src/core/change/moon.pkg` | 仅依赖 `core/model`、`core/graph` 与标准库；纯函数包 |
| `src/core/change/error.mbt` | `ChangeError`（空 page id、空哈希字段、重复 page id）与 `message` |
| `src/core/change/change_set.mbt` | `ChangeSet`、`compare_snapshots`、稳定排序与 `changed_paths` |
| `src/core/change/page.mbt` | `PageState`、`ManualEditStatus`、`PageDisposition`、依赖归一化与哈希判定 |
| `src/core/change/report.mbt` | `InvalidationReason`、`PageInvalidation`、`ChangeReport` 访问器 |
| `src/core/change/compute.mbt` | `compute_changes`：文件→包映射、反向依赖闭包（环安全）、页面失效合并与排序 |
| `src/core/change/*_test.mbt` | 同包黑盒 L0 测试 37 例（`@change.` 限定） |
| `src/core/change/pkg.generated.mbti` | `moon info` 生成，与源码同一提交，未手工编辑 |

## 3 公开 API 清单与不变量覆盖

### 3.1 公开 API

- `compare_snapshots(Snapshot, Snapshot) -> ChangeSet`
- `ChangeSet`：`added` / `removed` / `modified` / `is_empty` / `added_count` /
  `removed_count` / `modified_count` / `changed_paths`
- `PageState::make` 与全部只读访问器、`manual_edit_status`、`default_disposition`、
  `plan_changed`、`fingerprint_changed`
- `ManualEditStatus`（`ManualEdit` / `Unmodified` / `NeverGenerated` / `Missing`）与
  `ManualEditStatus::disposition`
- `PageDisposition`（`Preserve` / `Overwrite`）
- `InvalidationReason`（`FileChanged` / `PackageChanged` / `ManualEdit` /
  `PlanChanged` / `FingerprintChanged`）与 `code`
- `PageInvalidation`：`page_id` / `reasons` / `has_reason`
- `ChangeReport`：`change_set` / `affected_packages` / `invalidations` / `warnings` /
  `no_change` / `has_invalidations`
- `compute_changes(Snapshot, Snapshot, PackageGraph, Array[PageState]) ->
  Result[ChangeReport, ChangeError]`
- `ChangeError` 与 `message`

### 3.2 不变量与用例

| 不变量 | 用例 |
|---|---|
| 新增 / 删除 / 修改按 `path + content_hash` 分类 | `compare_test.mbt`：分类、空旧/空新快照 |
| 同哈希不同路径不算修改 | `compare_test.mbt`："same content at a different path..." |
| 输出按 `RepoPath::compare` 稳定排序 | `compare_test.mbt`：大小写混合排序、`changed_paths` 合并排序 |
| 同一输入重复调用 `Eq` 相等 | `compare_test.mbt`、`compute_test.mbt` 的确定性用例 |
| 依赖边反向传播到直接与间接页面 | `compute_test.mbt`：直接包、间接链 |
| 依赖环不无限递归、不重复失效 | `compute_test.mbt`："a dependency cycle terminates..." |
| 一个文件属于多个包时全部相关页面失效 | `compute_test.mbt`：根包 + 嵌套包 |
| 当前哈希 ≠ 上次生成哈希 → 人工修改；相等 → 未修改 | `page_test.mbt`：manual edit / unmodified |
| 无变更 → 空失效集合 + `no_change`，无伪失效 | `compute_test.mbt`："no change yields..." |
| 计划 / 指纹变化可独立触发失效 | `compute_test.mbt`：plan-only、fingerprint-only |
| 同一页面多原因合并、去重、固定顺序 | `compute_test.mbt`："one page merges..." |
| 失效页面按 `page_id` 稳定排序 | `compute_test.mbt`："invalidations are sorted..." |
| 删除文件参与传播 | `compute_test.mbt`："a removed file..." |
| 无法解析依赖被记录而非静默丢弃 | `compute_test.mbt`："unresolved graph dependencies..." |

## 4 验收命令与实测结果

均在 `D:\MoonBit\moonwiki\.worktrees\M1-core-change-001` 执行。

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-core-change-001 --base main` | 退出 0，`[GATE] PASS`（提交前基线运行；提交后复跑同样 PASS） |
| 2 | `moon test src/core/change -v` | `Total tests: 37, passed: 37, failed: 0` |
| 3 | `moon check -d` | 退出 0，无警告 |
| 4 | `moon fmt --check` | 退出 0 |
| 5 | `moon test`（全模块） | `Total tests: 520, passed: 520, failed: 0` |
| 6 | `moon run scripts/audit_deps.mbtx --root .` | 退出 0，`packages=7 violations=0` |
| 7 | `git diff --name-only $(git merge-base main HEAD)..HEAD` 与 `paths_write` 差集 | 空：14 个文件全部在 `src/core/change/**` 与三个任务文档内 |

说明（第 7 行）：本工作树从 `9c841a6` 分出后，`main` 已前进到 `e3baab0` 并新增了
`M1-core-reporting-001`、`M1-platform-git-001`、`M1-platform-local-001` 的任务书。因此
字面执行 `git diff --name-only main..HEAD` 会把“main 有、本分支未触碰”的 7 个文件列成
删除差异；它们不是本任务改动。`scripts/gate.mbtx` 按设计使用 `merge-base(main, HEAD)`
作为 diff 基线（gate 源码注释记录的 W1 修复），实测：
`[PASS] whitelist audit (14 changed files, all within paths_write)`。
本任务分支未修改这些其他任务文件。

`.mbti` 为本包新增契约，删除行 = 0；`moon info src/core/change` 生成后未手工编辑，
`moon fmt --check` 与 `moon check -d` 仍通过。

## 5 偏差与边界说明

1. **人工修改判定只覆盖“两哈希都存在且不等”**：`last_generated_hash = None` 记为
   `NeverGenerated`，`current_content_hash = None` 记为 `Missing`；两者默认处置均为
   `Overwrite`，只有真正的 `ManualEdit` 建议 `Preserve`。理由：缺失页面若判为人工修改
   会阻止恢复，不符合 §11.2 的“默认保留人工修改”意图。
2. **计划/指纹变化按 Option 不等判定**：首次出现计划或指纹（`None -> Some`）计为变化，
   两者都缺失（`None == None`）不计为变化。
3. **清单比较覆盖全部条目**，包括 `eligible = false` 的条目；本包不判断条目是否应进入
   页面，相关性由调用方注入的页面依赖映射决定。
4. **文件→包映射按包根目录前缀**：一个文件属于所有包含它的包根（含仓库根 `""`），因此
   嵌套包与根包的依赖页面都会失效；这是任务书“一个文件属于多个包”不变量要求的保守行为。
5. **无法解析的依赖不造边**：`core:graph@v1` 已将其记录为 `UnresolvedDependency` 警告，
   本包原样转发到 `ChangeReport::warnings`；因为目标包未知，不做猜测性失效，避免把图解析
   缺陷扩散为页面正确性假设。
6. **`no_change` 只由清单空 + 无页面失效决定**：仅存在图警告（如未解析依赖）不会制造伪失效。
7. **本包不计算任何哈希**：所有内容哈希、计划哈希、生成指纹均由调用方注入；包内不读取
   文件系统、git、网络、环境变量、时钟或随机源。
8. **分支基线与 main 前进**：本分支从 `9c841a6` 分出，`main` 其后在 `e3baab0` 新增了其他
   W2 任务书。字面 `main..HEAD` 会把这些“main 有、本分支未触碰”的文件列为差异；按
   `scripts/gate.mbtx` 的 `merge-base` 基线，本任务实际改动 14 个文件，全部在
   `paths_write` 内。

无占位实现、无 TODO、无待补内容。

## 6 结论

`core:change@v1` 实现与 37 个同包黑盒 L0 用例完成，任务书 §5 验收命令全部通过；分支交回
主控，未合并、未修改 `INDEX.md`、`moon.mod`、其他任务文件或 `.trae/**`。
