# Review: M0-contract-spi-000
- 评审人: moonbit-reviewer
- 结论: BLOCKED
- 白名单审计: PASS（diff `main..task/M0-contract-spi-000` 共 19 个文件，全部落在 `paths_write` 内；`src/core/model/**`、`_build/`、`moon.mod`、`scripts/**`、`.trae/**`、`target/m0-w0-spikes/**` 均未出现在 committed diff 中；`task.md` 仅 §7 被填写，frontmatter 与 §1–§6 未改）
- 构建与测试: PASS（全部可复现，退出码与 report.md §E 一致）
  - `moon check` → 0 errors，126 warnings（与报告一致）
  - `moon test src/api/spi -v` → total=58 passed=58 failed=0
  - `moon test`（全项目）→ total=107 passed=107 failed=0 skipped=0
  - `moon run scripts/audit_deps.mbtx --root .` → packages=2 violations=0，exit 0
  - `moon build --target native` → 0 errors，exit 0
  - `src/api/spi/pkg.generated.mbti` 头行含工具生成标识（`// Generated using moon info, DON'T EDIT IT`），复跑 `moon check` 后该文件无内容漂移

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| blocker | d:\MoonBit\moonwiki\src\api\spi\git.mbt:131-175（尤其 155-165）；d:\MoonBit\moonwiki\src\api\spi\spi_dto_test.mbt:99-108 | userinfo 拒绝不完整：`url_authority_has_userinfo` 对无 scheme URL 把 authority 定义为到首个 `/` 或 `:`（155-165 行在首个 `:` 处截断）。因此 `user:secret@host/repo` 的 `@` 落在首个 `:` 之后、不在扫描区间内 → 被 `Source::make_git` 接受并写入 `Source.url`，且 `is_remote()` 为 true，即该值在契约语义上是一个**远程网络目标**。带 scheme 的 `https://user:pass@host/x` 与 `user@host/repo` 被拒绝并有测试，但 `user:secret@host/repo`（冒号在 @ 之前）既未被拒绝也无测试覆盖。执行者在 report §D.4 披露了该行为，却选择**削弱测试用例**（从 `user:secret@host/repo` 改为 `user@host/repo`）以匹配既有实现，而非修正校验逻辑。被接受的凭据值可经 `Source.url()` 流入下游真实 GitAccess 的网络目标、日志或报告，构成凭据泄漏。 | 架构红线（凭据不得写入 URL/日志/缓存键/报告；不得把内容引入网络目标）+ §13-1（不新增信任域/网络目标通道）+ task §2.4/§5#8（带 userinfo 的 Source URL 必须被拒绝） | 修正 `url_authority_has_userinfo`：对无 scheme 分支，将 authority 终止符改为仅首个 `/`（及 `?`/`#`），不再在首个 `:` 处截断，使 `@` 在路径分隔符之前一律被检出；或对 `make_git` 要求 URL 必须带 scheme。补回测试：断言 `Source::make_git("user:secret@host/repo", ...)` 返回 `Err(InvalidSource(...))`。随后复跑 `moon check` 与 `moon test src/api/spi -v`。不得通过继续删改测试用例来回避。 |
| minor | d:\MoonBit\moonwiki\src\api\spi\git.mbt:200,209,220,224 | `InventoryPolicy.include` 字段名触发 `Warning[0035] reserved_keyword`：`include` 是 MoonBit 保留字，当前为 v1 冻结公共契约的公共字段名，未来工具链若启用该关键字将破坏 `InventoryPolicy::{ include, ... }` 记录构造与 `.include()` 访问。 | （代码质量/契约稳健性，非 §13 红线） | 在 v1 冻结最终定稿前考虑改名（如 `includes`/`include_patterns`），消除保留字警告，避免未来破坏性变更。 |
| minor | d:\MoonBit\moonwiki\src\api\spi\embedding.mbt:29；d:\MoonBit\moonwiki\src\api\spi\fake_git.mbt:388；d:\MoonBit\moonwiki\src\api\spi\fake_git_test.mbt:5 | 使用已弃用 API：`trim_space()`、`String::to_string()`（应为 `to_owned`）、`to_bytes().to_array()`（`Warning[0020]`）。弃用 API 移除时将编译失败。 | （工具链承诺纪律，非 §13 红线） | 替换为推荐 API（`trim`/`to_owned`/`@encoding/utf8.encode`），消除 [0020] 警告。 |
| minor | d:\MoonBit\moonwiki\src\api\spi\fake_git_test.mbt:75,89 | `Warning[0002] unused_value`：`h_local`、`h_git` 调用 `prepare` 取得句柄后未使用，测试未对返回句柄做断言，断言力度偏弱（但未掩盖失败）。 | （测试质量） | 对句柄做至少一项断言（如 `snapshot_id` 非空或 `entry_count` 递增），或移除未用绑定以消除警告。 |
| minor | d:\MoonBit\moonwiki\docs\tasks\M0-contract-spi-000\report.md:30,53 | report §B.3/§D.3 把 `must`/`collect_manifest` 称为“包内自由辅助函数”，但二者实际定义于 `*_test.mbt`（外部黑盒测试包），并非主包自由函数。行为正确（生产 `.mbt` 无 abort），仅文档措辞不准确。 | （文档准确性） | 将措辞改为“测试包辅助函数”，避免误导后续维护者以为主包存在 abort 调用点。 |

## 7 项红线深挖结论

1. **abort 不得用于预期失败** — PASS。`src/api/spi/**` 内 `abort(` 仅出现在测试辅助 `must`（spi_dto_test.mbt:10）与 `collect_manifest`（fake_git_test.mbt:29），属测试断言失败路径；全部 10 个生产 `.mbt` 无 `abort`/`panic`/`raise Failure` 调用。取消（`Err(Cancelled)`）、越界读取（`Err(InvalidArgument)`/`PathNotFound`）、回放 miss（`Err(ReplayMiss)`）、重复消费（`Err(ReplayConsumed)`）、脚本耗尽（`Err(ScriptExhausted)`）、sink 失败（`Err(Sink)`）、空 batch（`Err(EmptyBatch)`）均以 `Result[T, SpiError]` 表达。
2. **无全局可变状态** — PASS。`Select-String` 匹配第 0 列 `^let|^pub let|^var|^mut` 在全部 spi `.mbt` 中无命中；所有可变状态均为 struct 实例数组字段（`FakeGitAccess.entries/counter`、`Recording*.cursor/recorded`、`Replay*.consumed`、`FakeCancellationToken.cancelled/callbacks/active`、`RecordingProgressSink.events/fail_at`）或闭包局部（manifest `pos`、每次注册的 `disposed`）。两实例互不影响。
3. **凭据/userinfo 拒绝完整性** — FAIL（见上表 blocker）。带 scheme 的 `https://user:pass@host/x` 确被拒绝并有测试（spi_dto_test.mbt:91-97）；但无 scheme 且冒号在 @ 前的 `user:secret@host/repo` 被 `make_git` 接受为远程源（网络目标），report §D.4 已披露却未修正。DTO 其余字段（model/embedding/git）无 api_key/token/base_url/proxy 等可夹带凭据字段（该项 PASS）。
4. **公共 surface 纯净度（§13-8）** — PASS。`pkg.generated.mbti` import 仅 `moonbitlang/core/debug` + `src/core/model`；导出 5 个 `pub trait`（CancellationToken/EmbeddingProvider/GitAccess/ModelProvider/ProgressSink，对应四类 SPI 边界）+ 声明的 DTO + 测试替身；7 个 `pub impl` 均为四类 SPI 的假实现。无 Session、根 api 组装、具体 provider、实验异步 runtime/task/event-loop 类型，无第 5 类公共 Port 或通用插件接口。
5. **关键事件不丢失（§13-9）** — PASS。`ProgressSink::emit` 返回 `Result[Unit, SpiError]`；`RecordingProgressSink::with_failure` 注入失败返回 `Err(Sink(...))` 且事件仍先入列（不必然丢事件），有测试；`RunEvent` 含 kind/run_id/sequence/payload/timestamp_ns，未知 kind 以自由字符串保留；`FakeCancellationToken` 取消幂等、回调注册可注销且 `dispose` 幂等、重复取消只触发一次，均有测试覆盖。
6. **warning 不掩盖错误** — PASS。126 个 warning 分类：[0025] 测试隐式导入（噪声，约 110+）、[0020] 弃用 API（4 处）、[0002] 未使用测试变量（2 处）、[0035] 保留字 `include`（4 处）。无指向未处理分支/缺失逻辑/未用结果的实质性警告；`moon check` 0 errors。
7. **Recording/Replay 严格性** — PASS。Replay miss→`ReplayMiss`、重复消费→`ReplayConsumed`、空 batch→`EmptyBatch`、脚本耗尽→`ScriptExhausted`，均返回 `Err` 从不返回空成功响应（fake_model.mbt:164-184、fake_embedding.mbt:170-193）；Recording 完整保留 request 字段（测试覆盖 request_id/模型/revision/schema/语言/温度/max_output 与 embedding 的模型/revision/request_id/内容/维度）。

## 架构 §13（zone=entry 映射）核对

- §13-1（不新增仓库内容→可信配置/网络目标/输出路径/秘密选择通道）：本任务未引入仓库内容驱动的网络通道，**但** userinfo 校验缺口使凭据值可进入 `Source.url` 网络目标字段，见 blocker。
- §13-8（不新增非所需公共 Port/全局状态/隐式环境开关/通用插件体系）：PASS（见上 #2、#4）。
- §13-9（不丢失关键事件）：PASS（见上 #5）。
- §13-10（不以定位率冒充语义正确率/单次竞品数据当业界平均）：PASS；report §F 明确不宣称质量/延迟/成本/内存，未交付端到端。
- §13-12（契约版本/追踪矩阵/实测证据同步更新）：PASS；`provides: api:spi@v1` 已在 task frontmatter 登记，report/checklist 完整，偏差与 unverified 单列，G1 实测证据可复现；`INDEX.md` 按纪律留由主控更新，执行者未越界修改。

## 总结

G1 构建/测试/依赖审计全部可复现且通过，白名单无越界，公共 surface 与依赖方向纯净，abort/全局状态/关键事件/Replay 严格性/警告等红线均满足；唯一阻断项是 `Source` 对无 scheme 且冒号在 @ 前的 userinfo URL（`user:secret@host/repo`）拒绝不完整，凭据可流入网络目标字段，违反凭据红线与任务验收 §8。修复该校验并补回测试后即可重新提请评审。
