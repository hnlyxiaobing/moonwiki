# M0-contract-model-000 自检清单

执行者：moonbit-core-dev  分支：`task/M0-contract-model-000`（从 main `5737d3b` 切出）

## §2 职责边界核对

| # | 要求 | 结果 | 证据 |
|---|------|------|------|
| 1 | 核对 M0-infra-audit-000 已合并，A2=PASS | PASS | `docs/tasks/M0-infra-audit-000/report.md` §3 末行 `结论（A2 = PASS）`；`moon.mod` 与 `scripts/audit_deps.mbtx` 存在 |
| 2 | `src/core/model/moon.pkg` 仅标准库依赖，不 import app/api/cli/platform/eval | PASS | `moon.pkg` 仅一行注释；`audit_deps` 输出 `packages=1 violations=0` |
| 3 | 冻结 `RepoPath`，校验拒绝空/绝对/盘符/UNC/`..`/`.`/反斜杠/NUL/空段，保留大小写，区分大小写比较 | PASS | `path.mbt`；L0 `path_test.mbt` 15 项全覆盖 |
| 4 | 冻结 `SourceKind`（Git/LocalDirectory），非 Git 不得伪造 commit | PASS | `enums.mbt` `pub(all) enum`；`snapshot.mbt` `LocalDirectory` + `Some(_)` → `LocalDirectoryCommit`；L0 覆盖 |
| 5 | 冻结 `FileKind`（6 变体）与 `Sensitivity`（3 变体），不含信任升级/脱敏 | PASS | `enums.mbt`；纯枚举无行为 |
| 6 | 按架构 §5.1 冻结 Snapshot/FileEntry/Evidence 字段语义 | PASS | `snapshot.mbt`/`evidence.mbt` 字段与架构一致；`.mbti` 已审阅 |
| 7 | 受校验公开构造器 + 只读访问；不可绕过不变量构造；不暴露可变数组 | PASS | 值对象为 `pub`（只读），仅经 `make`/`parse`；`entries()` 返回 `ArrayView`（`clamped_view`） |
| 8 | Snapshot 条目按路径稳定排序、大小写唯一；LocalDirectory commit=None；subdir 规则；身份/hash 非空；不读时间/随机/环境 | PASS | `snapshot.mbt` 排序+去重+校验；L0 覆盖乱序/重复/空字段/伪 commit/非法 subdir |
| 9 | FileEntry size≥0、content_hash 非空；ineligible 必须非空 skip_reason；eligible 不得带 reason | PASS | `snapshot.mbt` `FileEntry::make`；L0 覆盖负 size/空 hash/无 reason/带 reason |
| 10 | Evidence 1-based 闭区间，拒 0/负/反向；各字段非空 | PASS | `evidence.mbt`；L0 覆盖 |
| 11 | Snapshot/证据关联校验：路径存在 + eligible + content_hash 匹配 | PASS | `snapshot.mbt` `check_evidence`；L0 覆盖合法/缺路径/ineligible/不匹配 |
| 12 | 公开确定性构造器 + 固定内存样例；不读 IO/时钟/环境 | PASS | `sample.mbt` 纯字面量；L0 `sample_test.mbt` 证明可重复构造等价值 |
| 13 | 公共类型/函数有文档注释；公共函数全有黑盒 L0；预期失败用 Result | PASS | 所有 `pub` 声明带 `///|` 文档；4 个 `*_test.mbt` 共 49 项；无 panic/abort |

## §5 验收标准核对

| # | 命令 / 产物 | 退出码 | 关键输出 | 结果 |
|---|-------------|--------|----------|------|
| 1 | 上游核对 A2=PASS | — | infra report §3 PASS | PASS |
| 2 | `moon fmt` 后 `moon fmt --check` | 0 / 0 | 无 unformatted | PASS |
| 3 | `moon check` 零错误；`.mbti` 非空已审阅 | 0 | `pkg.generated.mbti` 含全部冻结类型与构造器 | PASS |
| 4 | `moon test src/core/model -v` | 0 | `Total tests: 49, passed: 49, failed: 0.` | PASS |
| 5 | `moon test` 全项目 | 0 | 49 passed / 0 failed（本仓库仅此包有测试） | PASS |
| 6 | `moon run scripts/audit_deps.mbtx --root .` | 0 | `packages=1 violations=0` | PASS |
| 7 | `moon build --target native` | 0 | 构建成功，无 Error | PASS |
| 8 | L0 路径夹具覆盖 | — | 普通/大小写/空/`..`/`.`/绝对/盘符/UNC/反斜杠/重复分隔/NUL | PASS（15 项） |
| 9 | L0 快照夹具覆盖 | — | 乱序稳定/重复拒绝/大小写不重复/负 size 或空 hash/ineligible 无 reason/伪 commit/非法 subdir/空身份 | PASS |
| 10 | L0 证据夹具覆盖 | — | 最小行号/起始 0/反向/空 id/缺路径/ineligible/不匹配/合法跨行 | PASS |
| 11 | 假实现无 IO 可重复构造等价值 | — | `sample_*` 纯字面量；determinism 测试 | PASS |
| 12 | `.mbti` 由工具生成，`git diff -- src/core/model/` 仅预期新增 | — | 头行 `Generated using moon info, DON'T EDIT IT`；无手工痕迹 | PASS |
| 13 | `git diff --name-only` 对照 `paths_write` 无越界；无 TODO/占位/skip/unverified | — | 仅白名单内文件变更（见 report.md §7） | PASS |

## 红线合规

- 无 `panic`/`abort`；预期失败全部 `Result[T, ModelError]`。
- 不访问文件系统、网络、环境变量、时钟、随机源（含测试）。
- 不 import app/api/cli/platform/eval（audit violations=0）。
- 未新增公共 FS/Process/HTTP/Clock/Rng Port、全局单例或插件接口。
- 未修改 `moon.mod`、`INDEX.md`、其他任务文件、`.trae/**`、`.gitignore`。
