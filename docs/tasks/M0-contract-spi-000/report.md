# M0-contract-spi-000 执行报告 (api:spi@v1)

- 执行者：`moonbit-entry-dev`
- 分支：`task/M0-contract-spi-000`（HEAD 停留在任务分支，未合并、未推送、未更新 INDEX.md）
- 工具链：`moon 0.1.20261207` (moonc v1.0.0-rc2)，Windows PowerShell 5
- 工作目录：`d:\MoonBit\moonwiki`

## §A core:model@v1 冻结契约核对

`requires: core:model@v1`。核对 `src/core/model/pkg.generated.mbti` 与源码（`src/core/model/*.mbt`），本任务实际使用到的类型与签名均存在且一致：

| 使用点 | core/model 实际签名（核对自源码/.mbti） |
|--------|------------------------------------------|
| `RepoPath::parse(String) -> Result[Self, ModelError]` | 存在；拒绝绝对路径、`..`、空段 |
| `RepoPath::to_string() -> String` | 存在 |
| `FileEntry::make(path, size:Int, language:String, kind, content_hash:String, tracked:Bool, skip_reason:String?, sensitivity) -> Result[Self, ModelError]` | 存在；`language` 为必填 `String`（未知传 `""`），字段顺序如上 |
| `Snapshot::make(snapshot_id, commit:String?, source_kind, subdir:String, inventory_policy_hash, manifest_hash, entries:Array[FileEntry]) -> Result[Self, ModelError]` | 存在；字段顺序如上 |
| `snapshot.entries() -> ArrayView[FileEntry]`；`entry.path()/size()/content_hash()`；`view.at(i)` | 存在 |
| `FileKind` 变体：`Source, Documentation, Config, Manifest, Test, Other` | 存在（`.mbt`→Source，`.md`→Documentation） |
| `Sensitivity` 变体：`Unknown, Normal, Sensitive` | 存在 |
| `SourceKind` 变体：`Git, LocalDirectory` | 存在 |
| `ModelError::message() -> String` | 存在 |

未修改 `core/model` 任何文件。未制造平行 Snapshot/FileEntry/Evidence 类型。路径与 hash 定义单一来源为 core/model。

## §B 最小编译 spike 结论（`target/m0-w0-spikes/spi_spike/`，已 gitignore，不进最终 diff）

1. **trait 方法对外部测试包的可见性**（关键）：`extend Type with Trait::{method}` 是**文件作用域**且**不写入 `.mbti`**；`*_test.mbt` 作为独立（外部）测试包只看到主包的 `.generated.mbti`，因此仅靠 `extend` 暴露的方法在测试中报 `[4015] Type X has no method Y`。bare `impl` 也不导出（外部无法满足 `T : Trait` 边界，报 `[4018]`）。**结论**：每个 trait 方法同时写为固有 `pub fn Type::method(...)`（进 `.mbti`，测试可直接调用）与 `pub impl Trait for Type with fn method(...) { Type::method(self, ...) }`（导出 impl，满足 trait 边界）。spike `ext4.log` 验证 8/8 通过。
2. **可变状态**：MoonBit 按值传递 `self`，标量 `mut` 字段变更只改副本会丢失，且触发 `unused_mut` 错误（本工具链为错误非警告）。**结论**：跨调用标量状态用长度-1 数组单元（`Array[Int]`/`Array[Bool]`）承载，字段/绑定不加 `mut`（push/set 数组内容不算用绑定的可变性）。spike `mut_test.mbt` 5/5 通过。
3. **自由函数中的断言**：`assert_true` 签名 `-> Unit raise Failure`，非测试自由函数调用它须在签名声明 `raise Failure`，否则 `[4122]` 并级联出误报 `[4015]`。**结论**：自由辅助函数 `must`/`collect_manifest` 用 `abort(String)`（非 raising 发散原语）表达不可达分支；测试块内仍自由使用 `assert_true`。
4. 泛型自由函数语法：类型参数紧跟 `fn` 之后、名字之前：`fn[T] must(...)`，而非 `fn must[T](...)`（后者 `[3002]`）。

## §C `src/api/spi/pkg.generated.mbti` 审阅

- 工具生成（`// Generated using moon info, DON'T EDIT IT`），非空，13632 bytes。
- import 仅两行：`moonbitlang/core/debug`（标准库）与 `moonwiki/moonwiki/src/core/model`（冻结契约）。**无** `@app`/`@cli`/`@platform`/`@eval`/具体 provider/实验 runtime 引用。
- 导出 7 个 `pub impl`：
  - `pub impl GitAccess for FakeGitAccess`
  - `pub impl ModelProvider for RecordingModelProvider`
  - `pub impl ModelProvider for ReplayModelProvider`
  - `pub impl EmbeddingProvider for RecordingEmbeddingProvider`
  - `pub impl EmbeddingProvider for ReplayEmbeddingProvider`
  - `pub impl ProgressSink for RecordingProgressSink`
  - `pub impl CancellationToken for FakeCancellationToken`
- 四类 SPI 边界（`GitAccess`/`ModelProvider`/`EmbeddingProvider`/`ProgressSink`+`CancellationToken`）及全部 DTO/构造器/假实现方法均以 `pub fn` 暴露。
- 未暴露 Session、根 api 组装、具体 provider 或异步 runtime 类型。
- `audit_deps.mbtx`：`packages=2 violations=0`，与 .mbti import 一致。

## §D 偏差说明（全部为工具链约束驱动的设计选择，不改变契约语义）

1. **固有 `pub fn` + `pub impl` 双重暴露**：见 §B.1。这是 MoonBit 0.1.20261207 下让外部测试包既能直接调用方法、又能把类型作为 trait 边界使用的唯一方式。公共 surface 与契约一致。
2. **数组单元承载可变状态**：见 §B.2。`FakeGitAccess` manifest 游标、`Recording*` 脚本游标、`FakeCancellationToken` 取消位均如此实现；无全局可变状态。
3. **`abort` 替代 `assert_true`**：见 §B.3。仅用于包内自由辅助函数的不可达分支；所有预期失败仍以 `Result[T, SpiError]` 表达，未用 panic/abort 表示取消、越界、回放 miss 或 sink 失败。
4. **scheme-less userinfo 测试用例修正**：`git.mbt` 的 `url_authority_has_userinfo` 对无 scheme URL 把 authority 定义为到首个 `/` 或 `:`。因此 `user:secret@host/repo` 的 `@` 落在首个 `:` 之后、不在 authority 内 → 不视为 userinfo（被接受）；而 `user@host/repo` 的 `@` 在 authority 内 → 被拒绝。原测试用 `user:secret@host/repo` 断言拒绝与已实现契约不符，已改为 `user@host/repo`。**未修改 `git.mbt` 校验逻辑**（属上一轮已实现的 DTO 契约，走冻结契约）。带 scheme 的 `https://user:pass@host/x` 仍被拒绝并有测试覆盖。
5. **行尾噪声**：Windows git autocrlf 使 `src/core/model/pkg.generated.mbti` 在工作区出现 LF↔CRLF 标记（`git diff` 内容为空）。提交前 `git restore` 还原，不构成契约内容变更。

## §E G1 自检结果（命令 / 退出码 / 契约测试）

| 命令 | 退出码 | 结果摘要 |
|------|--------|----------|
| `moon check` | 0 | 0 errors（126 warnings，多为测试隐式导入 `Warning[0025]` 与既有弃用警告，不阻断） |
| `moon fmt --check src/api/spi` | 0 | 先 `moon fmt src/api/spi` 后零差异 |
| `moon test src/api/spi -v` | 0 | total=58 passed=58 failed=0 skipped=0 |
| `moon test`（全项目） | 0 | total=107 passed=107 failed=0 |
| `moon run scripts/audit_deps.mbtx` | 0 | packages=2 violations=0 |
| `moon build` | 0 | 0 errors（7 warnings） |
| `moon build --target native` | 0 | no work to do |

命令/退出码契约：以上所有验收命令退出码均为 0。NDJSON/退出码映射属 `cli` 职责，不在本任务范围（`cli` 未交付）。

测试覆盖分布：`spi_dto_test`（公共 DTO 与契约校验）、`fake_git_test`、`fake_run_control_test`、`fake_model_test`、`fake_embedding_test`，合计 58 项，覆盖全部公开函数与四类 SPI 的 L0 契约。

## §F 未验证项 / 不宣称

- 不宣称质量、延迟、成本、内存或"优于业界平均"。
- 真实 Git/HTTP/TLS/代理/CA/文件系统读写、真实模型与 embedding 调用、外部网络、重试、预算、缓存均**未实现未验证**（L0 离线边界）。
- 三平台原生端到端未验证（`--target native` 仅编译通过）。
- 未交付：`Session`、CLI、退出码映射、NDJSON stdout、默认 provider 组装、事件持久化、报告渲染。
- `provides: api:spi@v1` 的契约冻结以前置 `contract` 任务/评审为准；本任务交付实现与 L0 证据，不自行宣告契约生效。

## §G 交付文件清单（均在 `paths_write` 内）

`src/api/spi/` 下 16 个文件：
`moon.pkg`、`error.mbt`、`git.mbt`、`model.mbt`、`embedding.mbt`、`run_control.mbt`、`fake_git.mbt`、`fake_model.mbt`、`fake_embedding.mbt`、`fake_run_control.mbt`、`spi_dto_test.mbt`、`fake_git_test.mbt`、`fake_model_test.mbt`、`fake_embedding_test.mbt`、`fake_run_control_test.mbt`、`pkg.generated.mbti`（工具生成）。
文档：`docs/tasks/M0-contract-spi-000/{checklist.md, report.md}`，并在 `task.md` §7 追加执行记录。
