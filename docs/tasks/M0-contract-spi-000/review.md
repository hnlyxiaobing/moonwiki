# Review: M0-contract-spi-000（复评 R1）
- 评审人: moonbit-reviewer
- 评审轮次: R1 复评（针对上轮 review.md 提交 5609023 的 BLOCKED：1 blocker + 4 minor）
- 结论: PASS
- 白名单审计: PASS（`git diff --name-only main..task/M0-contract-spi-000` 共 20 个文件，全部落在 `paths_write` 白名单 `src/api/spi/**` 与 `docs/tasks/M0-contract-spi-000/{task,checklist,report,review}.md` 内；`src/core/model/**`、`_build/`、`moon.mod`、`scripts/**`、`.trae/**`、`target/m0-w0-spikes/**` 均未出现在已提交 diff 中。工作区复跑 `moon check` 后仅产生 `src/core/model/pkg.generated.mbti` 的 autocrlf 行尾噪声（`--ignore-all-space` 内容 diff 为空）与未跟踪的 `_build/`、`scripts/_build/` 构建产物，均未提交、不影响契约内容）
- 构建与测试: PASS（全部可复现，退出码/计数与 report.md §H.3 一致）
  - `moon check` → exit 0，0 errors，118 warnings（全部为 `Warning[0025] test_unqualified_package` 测试隐式导入噪声；[0020]/[0035]/[0002] 计数均为 0，与报告“126→118”一致）
  - `moon test src/api/spi -v` → exit 0，total=60 passed=60 failed=0 skipped=0
  - `moon test`（全项目）→ exit 0，total=109 passed=109 failed=0 skipped=0
  - `moon run scripts/audit_deps.mbtx --root .` → exit 0，packages=2 violations=0
  - `src/api/spi/pkg.generated.mbti` 头行含工具生成标识（`// Generated using moon info, DON'T EDIT IT`）；复跑 `moon check` 后该文件未出现在 `git status` 中，无内容漂移

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| — | — | 无新发现。上轮 1 个 blocker 与 4 个 minor 已全部闭环（见下表），未引入回归。 | — | — |

### 上轮发现闭环核对（读源码确认，非仅采信报告）

| 上轮项 | 级别 | 闭环状态 | 证据（文件:行） |
|---|---|---|---|
| 无 scheme URL 在首个 `:` 截断 authority 致 `user:secret@host/repo` 漏检，凭据可流入 `Source.url` 网络目标 | blocker | 已修复 | `src/api/spi/git.mbt:157-167`：scheme-less 分支 authority 终止符改为仅 `c == 47 \|\| c == 63 \|\| c == 35`（`/`/`?`/`#`），不再在 `:`（58）处截断；`src/api/spi/spi_dto_test.mbt:112-120` 补回 `user:secret@host/repo` 拒绝测试（断言 `Err(InvalidSource)` 且消息含 `userinfo`）；同文件 `:100-108` 保留 `user@host/repo` 拒绝、`:91-97` 保留 `https://user:secret@host/x` 拒绝、`:123-132` 新增 `github.com/x/y.git` 无 userinfo 正向守卫。4 项测试在 `moon test src/api/spi -v` 输出中均 `ok`（spi_dto_test.mbt:91/100/112/123） |
| `InventoryPolicy.include` 保留字触发 [0035] | minor1 | 已修复 | `src/api/spi/git.mbt:202`（字段）、`:211`（构造参数）、`:222`（记录构造）、`:226`（访问器 `InventoryPolicy::includes`）、`:250`（policy_hash 引用）全部改名为 `includes`；`src/api/spi/pkg.generated.mbti:145,151` 同步为 `includes` 字段与 `InventoryPolicy::includes` 访问器。`moon check` 中 [0035] 计数为 0 |
| 弃用 API `trim_space`/`to_string`/`to_bytes().to_array()` 触发 [0020]，且 `@encoding/utf8` 不得泄漏公共 `.mbti` | minor2 | 已修复 | `src/api/spi/embedding.mbt:29` → `content.trim().to_owned()`；`src/api/spi/fake_git.mbt:388` 与 `src/api/spi/fake_git_test.mbt:5` → `@encoding/utf8.encode(s).to_array()`；`src/api/spi/moon.pkg` 增标准库导入 `moonbitlang/core/encoding/utf8 @encoding/utf8`。`pkg.generated.mbti:4-7` import 仍仅 `moonbitlang/core/debug` + `src/core/model`，`@encoding/utf8` 未泄漏进公共 surface。`moon check` 中 [0020] 计数为 0 |
| `fake_git_test` 未用 `prepare` 句柄 `h_local`/`h_git` 触发 [0002] | minor3 | 已修复 | `src/api/spi/fake_git_test.mbt:76-80` 对 `h_local`、`:95` 对 `h_git` 各加 `snapshot_id().length() > 0` 非空断言，消除未用绑定且增强断言力度。`moon check` 中 [0002] 计数为 0 |
| report 把 `must`/`collect_manifest` 称为“包内自由辅助函数”措辞不准 | minor4 | 已修复 | `docs/tasks/M0-contract-spi-000/report.md:30`（§B.3）、`:53`（§D.3）改为“测试包辅助函数”，明确二者定义于 `*_test.mbt` 外部黑盒测试包、生产 `.mbt` 无 abort |

## 回归检查（R1 是否削弱其它红线）

1. **预期失败不得用 abort/panic** — PASS。`src/api/spi/**` 内 `abort(` 仅出现在测试辅助 `must`（`spi_dto_test.mbt:10`）与 `collect_manifest`（`fake_git_test.mbt:29`），属测试断言失败路径；全部生产 `.mbt` 无 `abort`/`panic`/`raise Failure`。`SpiError` 变体（`pkg.generated.mbti:355-369`）仍以 `Result[T, SpiError]` 覆盖取消（`Cancelled`）、越界（`InvalidArgument`/`PathNotFound`/`SnapshotNotFound`）、回放 miss（`ReplayMiss`）、重复消费（`ReplayConsumed`）、脚本耗尽（`ScriptExhausted`）、空 batch（`EmptyBatch`）、维度不一致（`DimensionMismatch`）、sink 失败（`Sink`）。
2. **无全局可变状态** — PASS。`^(let|pub let|var|mut|pub var)` 在 `src/api/spi/*.mbt` 第 0 列无命中；所有可变状态均为 struct 实例数组字段（`FakeGitAccess.entries/counter`、`Recording*.cursor/recorded`、`Replay*.consumed`、`FakeCancellationToken.cancelled/callbacks/active`、`RecordingProgressSink.events/fail_at`）或闭包局部。两实例互不影响。
3. **关键事件不丢失** — PASS。`ProgressSink::emit` 返回 `Result[Unit, SpiError]`（`pkg.generated.mbti:410-412`）；`RunEvent` 含 kind/run_id/sequence/payload/timestamp_ns（`:304-316`，时间由调用方注入，本包不读时钟）；R1 未改动 `run_control.mbt`/`fake_run_control.mbt`，事件顺序/未知 kind 保留/sink 失败传播/注册注销幂等行为不变。
4. **公共 surface 纯净度（无第 5 类 Port / 实验 runtime）** — PASS。`pkg.generated.mbti` 导出 5 个 `pub trait`（`CancellationToken`/`EmbeddingProvider`/`GitAccess`/`ModelProvider`/`ProgressSink`，对应四类 SPI 边界）+ 7 个 `pub impl`（均为四类 SPI 的假实现）+ 声明的 DTO；无 Session、根 api 组装、具体 provider、实验异步 runtime/task/event-loop 类型，无第 5 类公共 Port 或通用插件接口。`audit_deps` violations=0 与 `.mbti` import 一致。
5. **Recording/Replay 严格性** — PASS。R1 未改动 `fake_model.mbt`/`fake_embedding.mbt`，Replay miss→`ReplayMiss`、重复消费→`ReplayConsumed`、脚本耗尽→`ScriptExhausted`、空 batch→`EmptyBatch` 仍返回 `Err`，从不返回空成功响应（60/60 测试全绿覆盖）。
6. **warning 不掩盖错误** — PASS。118 warnings 全部为 [0025] 测试隐式导入噪声；[0020]/[0035]/[0002] 全部消除；`moon check` 0 errors。
7. **白名单与冻结契约** — PASS。`src/core/model/**` 已冻结契约在已提交 diff 中为空（diff 清单无 core/model 文件）；R1 仅触及 `src/api/spi/**` 与本任务文档，未越界。

## 架构 §13（zone=entry 映射）核对

- §13-1（不新增仓库内容→可信配置/网络目标/输出路径/秘密选择通道）：PASS。R1 修复后 `Source::make_git` 对带 userinfo 的 URL（含 scheme-less 且冒号在 `@` 前的 `user:secret@host/repo`）一律拒绝，凭据无法进入 `Source.url` 网络目标字段；DTO 无 api_key/token/base_url/proxy 字段。
- §13-8（不新增非所需公共 Port/全局状态/隐式环境开关/通用插件体系）：PASS（见上 #2、#4）。
- §13-9（不丢失关键事件）：PASS（见上 #3）。
- §13-10（不以定位率冒充语义正确率/单次竞品数据当业界平均）：PASS；report §F 明确不宣称质量/延迟/成本/内存，未交付端到端。
- §13-12（契约版本/追踪矩阵/实测证据同步更新）：PASS；`provides: api:spi@v1` 已在 task frontmatter 登记，`task.md` §7 追加 R1 记录，report/checklist 完整且偏差与 unverified 单列，G1 实测证据可复现；`INDEX.md` 按纪律留由主控更新，执行者未越界修改。

## 总结

R1 修复闭环完整且可复现：blocker（无 scheme userinfo 漏检）已通过将 authority 终止符限定为 `/`/`?`/`#` 修正并补回拒绝测试 + 正向守卫，4 个 minor（保留字改名、弃用 API 替换且未泄漏公共 `.mbti`、未用句柄加断言、文档措辞）全部消除对应警告；`moon check` 0 errors / 118 warnings、spi 60/60、全项目 109/109、audit_deps 0 violations 均与报告一致；白名单无越界，core/model 冻结契约未入 diff，公共 surface 与依赖方向纯净，abort/全局状态/关键事件/Replay 严格性等红线无回归。结论 PASS，可提请主控合并。
