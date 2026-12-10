# M1-core-reporting-001 交付报告

- 任务：实现 `report.json` 契约、覆盖率汇总与确定性序列化
- 分支：`task/M1-core-reporting-001`
- 工作树：`.worktrees/M1-core-reporting-001`（基线 `main` = `9c841a6`）
- 交付包：`src/core/reporting`，`provides: core:reporting@v1`

## 1 上游契约核对

`requires: core:model@v1` 已冻结且与 `.mbti` 一致：

- `src/core/model/pkg.generated.mbti` 存在，`Snapshot`、`FileEntry`、`RepoPath`、`SourceKind` 与源码一致；
- 本包只使用 `Snapshot::entries` / `find_entry` / `commit` / `snapshot_id` 与 `RepoPath`，
  未修改、未复制 `core/model` 的任何公开符号；
- `moon run scripts/audit_deps.mbtx --root .` 通过，本包 import 仅 `core/model` 与
  `moonbitlang/core/encoding/utf8`（哈希对 UTF-8 字节计算）。

## 2 实现内容

| 文件 | 内容 |
|---|---|
| `moon.pkg` | 仅 import `core/model` 与标准库 `encoding/utf8` |
| `error.mbt` | `ReportingError`（14 个稳定变体）与 `message()` |
| `text.mbt` | 单行文本/控制字符/空白校验（包内） |
| `json.mbt` | 固定字段序 JSON 写入与 RFC 8259 转义（包内） |
| `hash.mbt` | FNV-1a 32-bit 确定性哈希（`fnv1a32:` + 8 位小写十六进制） |
| `validation.mbt` | 四类校验的 `ValidationCategory`/`Severity`/`Item`/`Counts`/`Summary` |
| `coverage.mbt` | `CoverageSkip`/`CoverageInput`/`CoverageSummary`/`ReasonCount` |
| `report.mbt` | `PhaseTiming`/`Usage`/`PageReport`/`ReportInput`/`Report` 与 `to_json` |
| `index_manifest.mbt` | `IndexMode`/`IndexManifest`（`.moonwiki/index/manifest.json`） |
| `scope_manifest.mbt` | `ScopeMode`/`PackageScore`/`ScopeExclusion`/`ScopeManifest`（`.moonwiki/scope.json`） |
| `*_test.mbt` | 6 个黑盒 L0 测试文件，全部 `@reporting.` 限定 |

确定性规则：

- 全部纯函数；不读盘、不访问网络/环境变量/时钟/随机，不写文件；时间、run id、页面、
  usage、成本、校验计数与覆盖率分析结果均由调用方注入。
- 字符串统一用 `String::lexical_compare`（真正的字典序）排序；路径用
  `RepoPath::compare`。注意 MoonBit `Compare for String` 是 shortlex（先比长度），
  本包显式改用 `lexical_compare` 以保证可解释的字典序。
- `report.json` 字段序固定；数组先排序去重；`warnings`/`errors` 排序后序列化，
  消除事件顺序。
- `report_hash` 只覆盖语义字段：`generated_at`、`run_id`、`phases`（耗时）与
  `estimated_cost_micros` 被排除；同一输入两次输出字节相等。
- 未调用任何真实模型/embedding API，未发起网络请求。

## 3 公开 API 与不变量 → L0 用例

常量：`REPORT_SCHEMA_VERSION`、`INDEX_SCHEMA_VERSION`、`SCOPE_SCHEMA_VERSION`（均为 1）。

类型与函数：

- `ReportingError` / `message`
- `ValidationCategory` / `ValidationSeverity` / `ValidationItem` / `ValidationCounts` /
  `ValidationSummary`
- `CoverageSkip` / `CoverageInput` / `CoverageSummary` / `ReasonCount`
- `PhaseTiming` / `Usage` / `PageReport` / `ReportInput` / `Report`
- `IndexMode` / `IndexManifest`
- `ScopeMode` / `PackageScore` / `ScopeExclusion` / `ScopeManifest`

| 不变量 | 证据（L0 用例） |
|---|---|
| `report.json` 覆盖产品规格 §8.5 全部字段（工具/模型/provider/语言/commit、计划与实际页、阶段耗时、token/成本、四类校验、覆盖率、警告/错误、`cost_capped`、`partial`） | `report_test.mbt` “contains every section required by the report contract” |
| 同一输入两次序列化字节相等 | “same input serializes to byte-equal JSON” |
| 字段顺序稳定 | “report JSON keeps a fixed field order” |
| `generated_at` 变化不改变 `report_hash` | “generated_at changes JSON but not the report hash” |
| `run_id` 变化不改变 `report_hash` | “run id changes JSON but not the report hash” |
| 阶段耗时变化不改变 `report_hash` | “phase timing changes JSON but not the report hash” |
| 估算费用变化不改变 `report_hash` | “estimated cost changes JSON but not the report hash” |
| 事件顺序（警告/错误注入顺序）不改变哈希与字节 | “warning and error order is normalized and order-independent” |
| token 是语义字段，变化会改变哈希 | “token totals are semantic and change the report hash” |
| eligible / analyzed / skipped / uncovered 计数正确 | `coverage_test.mbt` 全部用例；`report_test.mbt` “report embeds aggregated coverage counts” |
| 重复 analyzed 路径去重；同一路径 analyzed 优先于 skipped | “collapses duplicate analyzed paths”、“an analyzed path wins over a skip record for the same path” |
| 未知/不可用（inventory 已排除）路径被拒绝而非静默计入 | “rejects paths outside the snapshot”、“rejects inventory-ineligible paths” |
| `skipped_reasons` 稳定聚合、按 reason 排序；冲突 reason 被拒绝 | “skip reasons aggregate and sort deterministically”、“conflicting skip reasons for one path are rejected” |
| 四类校验计数只来自注入结构，未知计数不猜测、不伪造；零计数条目被拒绝；聚合溢出被拒绝 | `validation_test.mbt` 全部用例（含 “per-family count overflow” 与 “aggregated count overflow”） |
| `cost_capped` / `partial` 与输入一致 | “cost cap and partial flags round-trip” |
| 空页面、空警告不产生伪条目 | “empty pages warnings and errors serialize as empty arrays”、“blank and duplicate warnings produce no fake entries” |
| scope/index manifest 字段完整且确定性 | `index_manifest_test.mbt` “JSON is complete and deterministic”；`scope_manifest_test.mbt` “JSON is complete and deterministic” |
| index manifest 拒绝凭据 URL、hybrid/bm25 与 embedding_model 不一致 | `index_manifest_test.mbt` 对应 4 个用例 |
| scope manifest 拒绝未选中的 deep/thin、deep/thin 重叠、选中/排除重叠、重复评分 | `scope_manifest_test.mbt` 对应 5 个用例 |

## 4 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon check -d` | 退出 0，零错误零警告 |
| 2 | `moon test src/core/reporting -v` | `Total tests: 77, passed: 77, failed: 0` |
| 3 | `moon test`（全仓） | `Total tests: 559, passed: 559, failed: 0` |
| 4 | `moon info -p src/core/reporting` | 生成 `src/core/reporting/pkg.generated.mbti`，未手改，随源码同一提交 |
| 5 | `moon run scripts/audit_deps.mbtx --root .` | 退出 0；`audit: packages=7 violations=0`；本包 import 仅 `core/model` + `encoding/utf8` |
| 6 | `moon run scripts/gate.mbtx --task M1-core-reporting-001 --base main` | 见 §5（提交后执行） |
| 7 | `git diff --name-only main..HEAD` | 全部位于 `paths_write`：`src/core/reporting/**` 与 3 个任务文档 |

## 5 门禁（提交后追加的实测行）

| 命令 | 实测输出 | 退出码 |
|---|---|---|
| `moon run scripts/gate.mbtx --task M1-core-reporting-001 --base main` | `[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`、`[PASS] dependency audit`、`[PASS] whitelist audit (21 changed files, all within paths_write)`、`[GATE] PASS` | 0 |
| `git diff --name-only $(git merge-base main HEAD)..HEAD` | 21 个文件：`src/core/reporting/**` 18 个（源码、测试、`moon.pkg`、`.mbti`）+ 3 个任务文档；与 `paths_write` 差集为空 | 0 |
| `git diff --name-only main..HEAD` | 28 个文件；其中 7 个 `M` 来自 `main` 侧提交 `e3baab0 chore(tasks): mark W2 tasks dispatched`（其他任务文档与本任务 `task.yaml`），本任务从未写这些文件。`main` 在分支创建后前进，门禁按惯例用 `merge-base` 求差（`scripts/gate.mbtx` 注释已说明） | 0 |

## 6 关键决策

1. **commit 由 Snapshot 派生**：`ReportInput` 不接收 commit，`Report` 从
   `Snapshot::commit()` 取值，避免报告声称未分析过的 commit；本地目录快照输出 `null`。
2. **路径与字符串排序分离**：路径一律 `RepoPath::compare`；其余字符串显式使用
   `String::lexical_compare`，因为 `Compare for String` 是 shortlex，会导致
   “按长度优先”的不可解释顺序。
3. **analyzed 优先于 skipped**：同一路径既分析又跳过时只计 analyzed，保证
   “同一路径不得重复计入”；冲突的 skip reason 仍视为歧义输入并拒绝。
4. **覆盖率分母严格**：只接受 snapshot 中 `eligible = true` 的路径；未知或 inventory
   已排除的路径返回 `Err`，不静默截断，因此计数不可能超过分母。
5. **成本用整数 micro 单位**：避免浮点格式化带来的跨后端差异；成本不进入哈希。
6. **哈希算法自描述**：`report_hash = "fnv1a32:" + 8 hex`，非加密用途，已在文档注明；
   哈希输入是固定字段序的规范 JSON 子集。
7. **校验计数 64 位聚合**：单项与逐类聚合用 `Int64` 累加并显式检查 `Int32` 上界，
   避免回绕/截断；`total_*` 返回 `Int64`。

## 7 偏差声明

1. **`report.json` 未复制产品规格 §5.5 的 scope 摘要字段**
   （`scope_contracted`、`package_visibility`、`deep_packages`、`thin_packages`）。
   本任务书 §2.3/§5.5 与产品规格 §8.5 的报告字段清单未包含它们；这些信息由本包新增的
   `ScopeManifest`（`.moonwiki/scope.json`）承载。若后续需要镜像到 `report.json`，
   属于加法式 schema v1 扩展，应由规划/集成任务注入。
2. **`generated_at` 与 `run_id` 允许空字符串**：core 包不得读时钟，调用方可能暂无
   时间戳；字段始终存在并参与序列化，但不进入哈希。二者含控制字符时拒绝。
3. **`ScopeManifest` 的评分使用整数 basis points（0..=10000）**：产品规格只说明
   “评分明细”，未定义 score.json 的浮点序列化格式；用整数避免浮点格式漂移，权重公式
   仍由规划器维护，本包不复制默认值。
4. **`PackageScore`/`ScopeManifest` 是对 scope.json 的保守形状定义**：只覆盖
   “选中/排除/原因/预算/页面分配/评分”与架构 §5.2 的 `schema_version`、深度/薄页、
   contracted；未定义产品规格尚未固定的更多字段。
5. **warnings/errors 排序去重并过滤空白**：为满足“事件顺序不进入哈希”，同时避免空
   列表产生伪条目；过滤行为已写入 `ReportInput::make` 文档。
6. **`report_hash` 非密码学哈希**：任务只要求确定性身份哈希，未指定算法；FNV-1a
   32-bit 足够做字节级身份校验，已明确标注不承诺抗碰撞安全性（`unverified`）。
7. **未新增 `moon.pkg` 之外的依赖**；未修改 `moon.mod`、其他包、`INDEX.md`、
   `scripts/**`、`.trae/**`。

## 8 结论

`core:reporting@v1` 的报告契约、覆盖率汇总、四类校验注入汇总与
scope/index manifest 已实现；包内 77 个黑盒 L0 用例全部通过，全仓 559 个用例无回归，
`moon check -d` 零诊断，依赖审计 0 违规，`.mbti` 由工具生成并与源码同一提交。
