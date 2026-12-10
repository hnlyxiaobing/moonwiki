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
3. **测试包辅助函数中的断言**：`assert_true` 签名 `-> Unit raise Failure`，非测试块的自由函数调用它须在签名声明 `raise Failure`，否则 `[4122]` 并级联出误报 `[4015]`。**结论**：定义于 `*_test.mbt`（外部黑盒测试包）的辅助函数 `must`/`collect_manifest` 用 `abort(String)`（非 raising 发散原语）表达不可达分支；测试块内仍自由使用 `assert_true`。生产 `.mbt` 无任何 `abort`/`panic`/`raise Failure`（见 review.md 红线 #1）。
4. 泛型自由函数语法：类型参数紧跟 `fn` 之后、名字之前：`fn[T] must(...)`，而非 `fn must[T](...)`（后者 `[3002]`）。

## §C `src/api/spi/pkg.generated.mbti` 审阅

- 工具生成（`// Generated using moon info, DON'T EDIT IT`），非空，13634 bytes（R1 后）。
- import 仅两行：`moonbitlang/core/debug`（标准库）与 `hnlyxiaobing/moonwiki/src/core/model`（冻结契约）。**无** `@app`/`@cli`/`@platform`/`@eval`/具体 provider/实验 runtime 引用。R1 新增的编译期导入 `moonbitlang/core/encoding/utf8`（`@encoding/utf8`，仅用于私有函数与测试中的字节转换，属标准库）未出现在公共 `.mbti`，公共 surface 保持纯净。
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
3. **`abort` 替代 `assert_true`**：见 §B.3。仅用于测试包（`*_test.mbt`）辅助函数的不可达分支，生产代码无 abort；所有预期失败仍以 `Result[T, SpiError]` 表达，未用 panic/abort 表示取消、越界、回放 miss 或 sink 失败。
4. **scheme-less userinfo 校验（R1 修复，原 blocker，已由 BLOCKED 修复）**：原 `url_authority_has_userinfo` 对无 scheme URL 把 authority 在首个 `:` 处截断，导致 `user:secret@host/repo`（冒号在 `@` 前）的 `@` 落在扫描区间外而被 `make_git` 接受，凭据值可流入 `Source.url` 网络目标字段，违反凭据红线。R1 将无 scheme 分支的 authority 终止符改为仅首个 `/`/`?`/`#`（不再在 `:` 截断），使路径分隔符之前出现的任何 `@` 一律被检出。补回测试：`user:secret@host/repo` 必须返回 `Err(InvalidSource)`，并保留 `user@host/repo` 与 `https://user:pass@host/x` 拒绝测试；新增 `github.com/x/y.git` 无 userinfo 正向回归守卫，防止过度拒绝。详见 §H。本条已不再是偏差。
5. **行尾噪声**：Windows git autocrlf 使 `src/core/model/pkg.generated.mbti` 在工作区出现 LF↔CRLF 标记（`git diff` 内容为空）。提交前 `git restore` 还原，不构成契约内容变更。

## §E G1 自检结果（命令 / 退出码 / 契约测试）— R1 后刷新

| 命令 | 退出码 | 结果摘要 |
|------|--------|----------|
| `moon check` | 0 | 0 errors（118 warnings，均为测试隐式导入 `Warning[0025]` 噪声；R1 前 126，已消除全部 [0020]/[0035]/[0002]） |
| `moon fmt --check src/api/spi` | 0 | 先 `moon fmt src/api/spi` 后零差异 |
| `moon test src/api/spi -v` | 0 | total=60 passed=60 failed=0 skipped=0（R1 前 58；+2 为 blocker 补测与正向回归守卫） |
| `moon test`（全项目） | 0 | total=109 passed=109 failed=0（R1 前 107） |
| `moon run scripts/audit_deps.mbtx --root .` | 0 | packages=2 violations=0 |
| `moon build` | 0 | 0 errors |
| `moon build --target native` | 0 | no work to do |

命令/退出码契约：以上所有验收命令退出码均为 0。NDJSON/退出码映射属 `cli` 职责，不在本任务范围（`cli` 未交付）。

测试覆盖分布：`spi_dto_test`（公共 DTO 与契约校验）、`fake_git_test`、`fake_run_control_test`、`fake_model_test`、`fake_embedding_test`，合计 60 项，覆盖全部公开函数与四类 SPI 的 L0 契约。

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

## §H 评审修复轮 R1（针对 G3 交叉评审 BLOCKED）

评审：`docs/tasks/M0-contract-spi-000/review.md`（评审者提交 5609023，结论 BLOCKED：1 blocker + 4 minor）。本轮在同一分支 `task/M0-contract-spi-000` 修复，未合并 main、未更新 INDEX.md、未推远端。

### H.1 blocker 修复：无 scheme URL 的 userinfo 拒绝不完整

- **问题**：`git.mbt` `url_authority_has_userinfo` 无 scheme 分支把 authority 在首个 `:` 处截断，`user:secret@host/repo`（冒号在 `@` 前）的 `@` 落在扫描区间外 → 被 `Source::make_git` 接受并写入 `Source.url`，`is_remote()==true`，凭据值成为契约语义上的远程网络目标，违反“凭据不得写入 URL/网络目标”红线与 task §2.4/§5#8。
- **修复**（`src/api/spi/git.mbt`）：无 scheme 分支的 authority 终止符由“首个 `/` 或 `:`”改为“仅首个 `/`/`?`/`#`”，不再在 `:` 处截断；路径分隔符之前出现的任何 `@` 一律检出。同步更新函数文档注释。
- **测试补回**（`src/api/spi/spi_dto_test.mbt`）：
  - 保留 `https://user:pass@host/x` 拒绝测试；
  - 保留 `user@host/repo` 拒绝测试；
  - **新增** `user:secret@host/repo` 拒绝测试（断言 `Err(InvalidSource)` 且消息含 `userinfo`）；
  - **新增** `github.com/x/y.git` 无 userinfo 正向回归守卫（断言接受为 remote 且 url 保留），防止修复过度拒绝。
- 不再通过删改测试来回避。

### H.2 minor 修复（4/4 全部完成）

1. **保留字 `include`（[0035]）**：`InventoryPolicy.include` 字段/构造参数/访问器改名为 `includes`（`src/api/spi/git.mbt`）；`pkg.generated.mbti` 随 `moon check` 自动重生成（现为 `includes : Array[String]` 与 `pub fn InventoryPolicy::includes(...)`），未手改。消除 4 处 `Warning[0035]`。
2. **弃用 API（[0020]）**：
   - `embedding.mbt:29` `content.trim_space().to_string()` → `content.trim().to_owned()`；
   - `fake_git.mbt:388` 与 `fake_git_test.mbt:5` 的 `s.to_bytes().to_array()` → `@encoding/utf8.encode(s).to_array()`，并在 `src/api/spi/moon.pkg` 增加标准库导入 `"moonbitlang/core/encoding/utf8" @encoding/utf8`（`audit_deps` 对 `moonbitlang/` 前缀视为标准库返回 None，不报违规；且该导入仅用于私有函数与测试，不进入公共 `.mbti`）。消除 4 处 `Warning[0020]`。
3. **未用句柄（[0002]）**：`fake_git_test.mbt` 的 `h_local`/`h_git` 各增加 `snapshot_id()` 非空断言，既消除 2 处 `Warning[0002]` 又增强断言力度。
4. **文档措辞**：report §B.3/§D.3 将“包内自由辅助函数”改为“测试包辅助函数”（`must`/`collect_manifest` 实际定义于 `*_test.mbt` 外部黑盒测试包；生产 `.mbt` 无 abort）。

### H.3 复跑结果（R1 后）

| 命令 | 退出码 | 结果 |
|------|--------|------|
| `moon check` | 0 | 0 errors；warnings 126 → **118**（仅剩 [0025] 测试隐式导入噪声；[0020]/[0035]/[0002] 全部消除） |
| `moon fmt --check src/api/spi` | 0 | 先 `moon fmt src/api/spi` 后零差异 |
| `moon test src/api/spi -v` | 0 | total=**60** passed=60 failed=0（R1 前 58） |
| `moon test`（全项目） | 0 | total=**109** passed=109 failed=0（R1 前 107） |
| `moon run scripts/audit_deps.mbtx --root .` | 0 | packages=2 violations=0 |
| `moon build` | 0 | 0 errors |
| `moon build --target native` | 0 | no work to do |

`.mbti` 核对：`pkg.generated.mbti` 工具生成、非空（13634 bytes），import 仍仅 `moonbitlang/core/debug` + `src/core/model`（`encoding/utf8` 为编译期私有导入，未泄漏公共 surface）；`InventoryPolicy::include` 已全部更新为 `includes`。白名单审计：变更仅落在 `src/api/spi/**` 与 `docs/tasks/M0-contract-spi-000/{task,checklist,report}.md`，`src/core/model/**` 未进入 diff（行尾噪声提交前 `git restore` 还原）。
