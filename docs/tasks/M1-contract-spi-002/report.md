# M1-contract-spi-002 交付报告（api:spi@v2）

- 任务：开放 api:spi 五类 trait 以支持跨包适配器（ICR，`provides: api:spi@v2`）
- 分支：`task/M1-contract-spi-002`（HEAD 停留任务分支，未合并、未推送、未更新 INDEX.md）
- 工作树：`D:/MoonBit/moonwiki/.worktrees/M1-contract-spi-002`
- 工具链：`moon 0.1.20261207 (454d7df 2026-12-07)`，Windows PowerShell 5
- 提交：`feat(api/spi): open five SPI traits for cross-package adapters (api:spi@v2)`

## 1 上游契约核对

`requires: core:model@v1`。`src/core/model/pkg.generated.mbti` 存在且 `api/spi` 实际使用的符号一致：
`RepoPath::parse`、`FileEntry`（`path/size/content_hash`）、`Snapshot::make`/`entries`、
`FileKind`、`Sensitivity`、`ModelError::message`。本任务未修改 `core/model` 任何文件；
`moon check -d` 0 error 即编译级核对。未制造平行 DTO。

## 2 ICR 依据与缺陷证据

- 依据：并行计划 §3.4（ICR 契约修订）、架构 §5.4（SPI 边界）、§13-12（契约版本与追踪记录）。
- 缺陷：MoonBit 的 `pub trait` 对**跨包** `impl` 只读，报 `[4145]`。在仓库内可复现（本分支实测）：

  ```text
  # 1) 临时把 src/api/spi/run_control.mbt 的 `pub(open) trait ProgressSink` 改回 `pub trait`
  # 2) moon check
  Error: [4145]
      ╭─[ src/api/spi/trait_open_test.mbt:52:6 ]
   52 │ impl @spi.ProgressSink for LocalSink with fn emit(
      │              ╰────────── Cannot implement trait
      │                          '@hnlyxiaobing/moonwiki/src/api/spi.ProgressSink' because it is readonly.
  Error: [4018]   # 级联：sink_emit 的 S : ProgressSink 边界无法满足
  Failed with 0 warnings, 2 errors.   # exit 1
  ```

  `trait_open_test.mbt` 是 `_test.mbt` 黑盒测试包（独立包，仅见主包 `.mbti`），因此其中的
  `impl` 是真实跨包实现——这正是 v1 无法编译的场景。
- 修复验证：恢复为 `pub(open) trait` 后 `moon check -d` exit 0、0 error；5 个 trait 的跨包
  `impl` 全部编译通过并运行通过（见 §3、§5）。

## 3 实现内容

1. 五处 trait 可见性（4 个文件，方法集合与语义零变更）：
   - `src/api/spi/git.mbt`：`GitAccess`
   - `src/api/spi/model.mbt`：`ModelProvider`
   - `src/api/spi/embedding.mbt`：`EmbeddingProvider`
   - `src/api/spi/run_control.mbt`：`ProgressSink`、`CancellationToken`
2. 每处文档注释补充 `pub(open)`（api:spi@v2）说明与 `[4145]` 原因，未改方法语义。
3. `moon info` 重生成 `src/api/spi/pkg.generated.mbti`，5 个 trait 显示为 `pub(open) trait`；
   `git diff --numstat` 为 `5 5`（仅可见性行替换，删除行 0，未手工编辑）。
4. `src/api/spi/moon.pkg` 首行注释版本 `api:spi@v1` → `api:spi@v2`；导入集合未变。
5. 新增黑盒 L0 回归 `src/api/spi/trait_open_test.mbt`（5 项），对 5 个 trait 分别做跨包
   `impl` 并通过 trait bound 调用；`[4145]` 一旦回归即编译失败。

## 4 受影响任务集与回滚方式

- **受影响任务**：`M1-platform-git-001` 的 `requires: api:spi@v1` 需由主控升至 `api:spi@v2`
  （该文件不在本任务 `paths_write`，本任务未修改）。其 `GitAccess` impl 现可跨包编译；
  按任务书 §5.5，**跨包实现的真实验收由 `M1-platform-git-001` 补 impl 完成**。
- 后续受影响：`platform/model_*`、`platform/embedding` 适配器；`cli` 的 `ProgressSink` 适配器。
- 当前仓库内没有任何产品包 import `src/api/spi`（仅 `scripts/testdata` 夹具），无连带改动。
- **回滚**：`git revert` 本任务提交（或把 5 处 `pub(open)` 改回 `pub` 并执行 `moon info`）。
  DTO/错误类型/假实现均未变，无数据或调用方迁移。

## 5 验收命令与实测结果

| # | 命令 | 退出码 | 结果 |
|---|------|--------|------|
| 1 | `moon run scripts/gate.mbtx --task M1-contract-spi-002 --base main` | 0 | `[PASS] fmt --check` / `check --deny-warn` / `test` / `dependency audit` / `whitelist audit (10 changed files, all within paths_write)`；`[GATE] PASS`（最终 HEAD 复跑一致） |
| 2 | `moon test src/api/spi -v` | 0 | `Total tests: 65, passed: 65, failed: 0`（既有 60 + 新增 5；既有用例零删改） |
| 3 | `moon check -d` | 0 | 0 error、0 warning（警告即错误口径） |
| 4 | `moon info` | 0 | `.mbti` 与源码同提交；5 个 `pub(open) trait`；`5 5` 行 |
| 5 | `moon run scripts/audit_deps.mbtx --root .` | 0 | `packages=6 violations=0`；`api/spi` 仍只依赖 `core/model` 与标准库 |
| 6 | `git diff --name-only 5ce1933..HEAD`（merge-base 口径） | 0 | 7 个文件全部落在 `paths_write`（gate whitelist 已核对） |
| 7 | `moon test`（全项目） | 0 | `Total tests: 488, passed: 488, failed: 0` |

`[4145]` 复现命令与结果见 §2（临时改回 `pub trait` → exit 1 / `[4145]`；恢复 `pub(open)` → exit 0）。

## 6 偏差声明

1. **新增 1 个测试文件（加法，非削弱）**：`trait_open_test.mbt` 5 项 L0。任务书 §2 要求
   “保持既有 60 项不变”，已满足（60 项零改动）；新增用例用于把 `[4145]` 修复锁成可执行证据。
   既有断言、假实现、DTO、错误类型均未改动。
2. **`moon.pkg` 注释版本更新**：`api:spi@v1` → `api:spi@v2`，仅注释，导入集合不变。
3. 未修改 `moon.mod`、`INDEX.md`、`.trae/**`、`scripts/**`、其他任务文件。

## 7 结论

五类 SPI trait 已按 ICR 以 `pub(open)` 开放，签名与语义不变，`.mbti` 同步生成，跨包 `impl`
由黑盒 L0 回归守卫；§5 全部验收命令通过。真实平台适配器的跨包实现验收留给
`M1-platform-git-001`（其 `requires` 需主控升至 `api:spi@v2`）。
