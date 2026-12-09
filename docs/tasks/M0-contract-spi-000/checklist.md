# M0-contract-spi-000 验收清单 (api:spi@v1)

- 执行者：`moonbit-entry-dev`
- 分支：`task/M0-contract-spi-000`
- 工具链：`moon 0.1.20261207` (moonc v1.0.0-rc2)，Windows PowerShell 5
- 核对日期：2026-12-09

## §5 验收标准逐条核对

| # | 标准 | 结果 | 证据 |
|---|------|------|------|
| 1 | `core:model@v1` `.mbti` 存在且含所需类型，用法一致 | pass | `src/core/model/pkg.generated.mbti` 存在；`Snapshot`/`FileEntry`/`RepoPath`/`FileKind`/`Sensitivity`/`SourceKind`/`ModelError` 构造与访问器可用，见 report.md §A |
| 2 | 最小编译 spike 先于批量实现，临时内容不入最终 diff | pass | `target/m0-w0-spikes/spi_spike/` 已验证 trait/Result/取消签名与可变状态模式；结论见 report.md §B（已 gitignore，不进 diff） |
| 3 | `moon fmt` 后 `moon fmt --check` 零错误，无白名单外格式化改动 | pass | `moon fmt src/api/spi` 后 `moon fmt --check src/api/spi` exit 0；仅 `src/api/spi/**` 被格式化 |
| 4 | `moon check` 零错误；`.mbti` 非空、工具生成、已审阅 | pass | `moon check` exit 0（R1 后 118 warnings, 0 errors；R1 前 126）；`pkg.generated.mbti` 13634 bytes，含 7 个 `pub impl` 与全部 `pub fn`，见 report.md §C |
| 5 | `moon test src/api/spi -v` 全通过且 >0；全项目 `moon test` 通过 | pass | spi：total=60 passed=60 failed=0（R1 前 58）；全项目：total=109 passed=109 failed=0（R1 前 107） |
| 6 | `audit_deps` 零退出，无越界依赖 | pass | `packages=2 violations=0`；`pkg.generated.mbti` 仅 import `moonbitlang/core/debug` + `src/core/model`，无 `app`/`cli`/`platform`/`eval`/具体 provider |
| 7 | `moon build --target native` 零错误 | pass | `moon build` exit 0；`moon build --target native` exit 0（no work to do）。不据此宣称真实 provider/三平台/端到端已验证 |
| 8 | Git L0：有界 manifest、userinfo 拒绝、未知路径/read 超限/compare-churn 不可用 | pass | `spi_dto_test.mbt` 覆盖 userinfo 拒绝：`https://user:pass@host/x`、`user@host/repo`、`user:secret@host/repo`（R1 补回）均拒绝，`github.com/x/y.git` 无 userinfo 正向守卫；`fake_git_test.mbt` 覆盖固定 3 条 manifest 流、未知路径、read 字节上限、compare/churn `None` 与注入值 |
| 9 | Model L0：Recording 字段保留、Replay 命中/miss/重复消费、usage_estimated | pass | `fake_model_test.mbt` 覆盖 request_id/模型/revision/schema/语言/温度/max_output 记录，Replay 按 request_id 与 fingerprint 命中、`ReplayMiss`/`ReplayConsumed`/`ScriptExhausted`，usage 与 usage_estimated 保留 |
| 10 | Embedding L0：字段保留、空 batch/维度不一致/miss/脚本耗尽 | pass | `fake_embedding_test.mbt` 覆盖模型/revision/request_id/内容/维度，`EmptyBatch`、维度不一致、miss、脚本耗尽 |
| 11 | Progress/Cancel L0：事件顺序、未知 kind 保留、sink 失败传播、注册/注销/重复取消 | pass | `fake_run_control_test.mbt` 覆盖事件顺序、越界返回 None、`Err(Sink)` 传播、回调注册/注销幂等、重复取消只触发一次 |
| 12 | 并发/全局状态：两实例互不影响；无全局可变队列/环境后门/真实网络 | pass | Recording/Replay 状态均为实例字段（数组单元），无模块级可变状态；无网络/环境读取；测试中两实例互不干扰 |
| 13 | `.mbti` diff 仅含预期新增；`git diff --name-only` 无越界 | pass | 见 report.md §C；提交前已 restore `src/core/model/pkg.generated.mbti` 行尾噪声、清理 `_build/`、`scripts/_build/` 与根目录日志 |
| 14 | `report.md`/`checklist.md` 完整，无 Session/CLI 交付声明 | pass | 本文件 + report.md；未声明 Session/CLI/默认组装/NDJSON 已交付 |

## 偏差 / 降级 / unverified（单列，见 report.md §D/E）

- **deviation**：trait 方法采用「固有 `pub fn` + `pub impl` 委派」双重暴露（MoonBit 0.1.20261207 工具链约束）。
- **deviation**：假实现跨调用标量可变状态用长度-1 数组单元承载（self 按值传递 + `unused_mut` 为错误）。
- **structural**：测试包辅助函数 `must`/`collect_manifest`（定义于 `*_test.mbt`）用 `abort(String)` 而非 `assert_true`（避免 `raise Failure` 污染签名并级联误报）；生产代码无 abort。
- ~~**deviation**~~ **resolved in R1**：原 scheme-less userinfo 校验在首个 `:` 截断致 `user:secret@host/repo` 漏检（blocker）；R1 已修复校验逻辑并补回测试，不再是偏差。见 report.md §H.1。
- **unverified**：不宣称质量/延迟/成本/内存；真实 Git/模型/embedding/网络/三平台端到端未验证。
- **environment**：Windows git autocrlf 导致 `src/core/model/pkg.generated.mbti` 出现行尾噪声（diff 内容为空），提交前 `git restore` 还原，不构成契约变更。

## 评审修复轮 R1（2026-12-09，针对 G3 review.md BLOCKED）

| 评审项 | 级别 | 修复 | 状态 |
|--------|------|------|------|
| 无 scheme URL 冒号在 `@` 前时 userinfo 漏检，`user:secret@host/repo` 被接受为远程网络目标 | blocker | `git.mbt` 无 scheme 分支 authority 终止符由“首个 `/` 或 `:`”改为“仅 `/`/`?`/`#`”；补回 `user:secret@host/repo` 拒绝测试 + `github.com/x/y.git` 正向回归守卫 | 已修复 |
| `InventoryPolicy.include` 保留字触发 [0035] | minor | 字段/参数/访问器改名 `includes`，`.mbti` 自动重生成 | 已修复 |
| 弃用 API：`trim_space`/`to_string`/`to_bytes` 触发 [0020] | minor | `trim().to_owned()`、`@encoding/utf8.encode(s).to_array()`；moon.pkg 增标准库导入 | 已修复 |
| `fake_git_test` 未用句柄 `h_local`/`h_git` 触发 [0002] | minor | 各加 `snapshot_id()` 非空断言 | 已修复 |
| report 把 `must`/`collect_manifest` 称为“包内自由辅助函数”措辞不准 | minor | 改为“测试包辅助函数”（定义于 `*_test.mbt`） | 已修复 |

复跑（全绿，退出码均 0）：`moon check` 0 errors；warnings 126 → 118（[0020]/[0035]/[0002] 全部消除，仅剩 [0025] 噪声）；`moon test src/api/spi -v` 60/60；`moon test` 109/109；`moon run scripts/audit_deps.mbtx --root .` packages=2 violations=0；`moon build` 与 `--target native` 均 0。白名单：变更仅 `src/api/spi/**` + `docs/tasks/M0-contract-spi-000/{task,checklist,report}.md`，`core/model` 未入 diff。
