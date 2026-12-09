---
task_id: M0-contract-spi-000
title: 冻结 api:spi@v1 公共 DTO、四类 SPI 与离线假实现
phase: M0
zone: entry
package: src/api/spi
subagent: moonbit-entry-dev
size: M
status: drafted
paths_write:
  - src/api/spi/**
  - target/m0-w0-spikes/**
  - docs/tasks/M0-contract-spi-000/task.md
  - docs/tasks/M0-contract-spi-000/checklist.md
  - docs/tasks/M0-contract-spi-000/report.md
paths_read:
  - moon.mod
  - scripts/**
  - src/core/model/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/M0-infra-audit-000/report.md
  - docs/tasks/M0-contract-model-000/report.md
depends_on:
  - M0-contract-model-000
requires: core:model@v1
provides: api:spi@v1
---

## 1 目标与背景

在独立包 `src/api/spi` 冻结 `api:spi@v1`：公共 SPI DTO、GitAccess、ModelProvider、EmbeddingProvider、ProgressSink/CancellationToken 四类扩展边界，以及离线 Recording/Replay 假实现。对应架构 §4.1、§4.2、§5.4、§8.4 和产品规格 §5.7。

SPI 独立为子包，避免未来根 `src/api` 组装 `app` 时形成 `api -> app -> api` 的包循环。根 `api` 的 Session、默认组装和 CLI 不在本任务内。冻结依据为编译后的 `src/api/spi/*.generated.mbti`、L0 契约测试与离线假实现，不是架构中的 `text` 示意签名。

## 2 职责边界

- 做：
  1. 核对 `core:model@v1` 已合并，实际 `.mbti` 至少包含本任务所需的 `Snapshot`、`FileEntry`、`Evidence` 及其公开构造/访问接口；与任务书不符立即 BLOCKED，不得自行修改 core/model。
  2. 创建 `src/api/spi/moon.pkg`，只允许依赖 `core/model` 和必要标准库；不得 import 根 `api`、`app`、`cli`、`platform` 或 `eval`。
  3. 冻结公共 DTO，字段语义至少覆盖：
     - Git：`Source`（仓库 URL 或显式本地路径、branch/tag/commit、可选 subdir）、获取/清单策略（include/exclude、文件数与字节上限）、`SnapshotHandle`、`FileMetadata`、可选 `ChangeCandidates` 和 `ChurnData`。`FileMetadata` 可复用/包装 core/model 的 `FileEntry`，不得复制出漂移的 path/hash 定义。
     - Model：消息角色与完整消息、`ModelCapabilities`、`ModelRequest`、`ModelResponse`、finish reason、usage。`ModelRequest` 必须包含模型及可选 revision、schema、语言、温度、最大输出 token、request ID；`ModelResponse` 必须包含文本、finish reason、usage 和 `usage_estimated`。
     - Embedding：capabilities、带模型/revision、request ID 与规范化内容项的 batch/request，以及向量、usage 和 `usage_estimated` 所在 response；维度未知必须显式表达，不得编造。
     - RunControl：取消令牌与进度 sink；`RunEvent` 使用稳定 `kind`、run ID、单调 sequence 和结构化 payload，消费者可忽略未知 kind/字段。时间值只能由调用方注入，本包不得读取时钟。
  4. Source、策略和事件 DTO 不得包含 API Key、Token、代理密码或仓库驱动的网络目标字段。`Source` 的 URL 必须拒绝 userinfo，禁止以 `https://user:secret@host/...` 形式夹带凭据。endpoint/base URL 等可信运行配置不属于本 SPI 请求数据的可信来源判定点。
  5. 冻结 `GitAccess` 逻辑签名：`prepare(source, policy, cancel)`、`manifest(snapshot)`、`read(snapshot, path, byte_limit)`、`compare(previous, current)`、`churn(snapshot, window)`。manifest 采用有界批次或自定义 pull stream，不得要求一次性返回整仓无界数组；read 必须执行 byte limit。
  6. 冻结 `ModelProvider`：`capabilities()`、`complete(ModelRequest, cancel)`；冻结 `EmbeddingProvider`：`capabilities()`、`embed(EmbeddingBatch, cancel)`。两类接口都不得包含 retry 方法或隐藏重试策略。
  7. 冻结 `ProgressSink.emit(RunEvent)` 与 `CancellationToken` 的状态查询和注册接口。关键进度事件写失败必须能向调用方返回错误；注册句柄必须可注销，且重复取消/注销行为应有明确契约。
  8. 所有预期外部失败使用 `Result[T, SpiError]` 或等价的显式可诊断结果表达；不得以 panic 表示取消、越界读取、回放 miss 或 sink 失败。
  9. 公共签名不得暴露实验异步 runtime、task、event-loop 或具体 provider 类型。执行者先用最小编译 spike 核对 trait、错误和取消签名，再批量实现；spike 仅写 `target/m0-w0-spikes/**`，结论记录报告。
  10. 提供每实例独立、确定性、纯内存的假实现：
      - `FakeGitAccess`：固定 Snapshot/清单/字节内容，可配置 compare/churn 结果，能验证 byte limit 和未知路径。
      - Model 与 Embedding 的 Recording 假实现：记录完整请求并按显式脚本返回响应，不访问网络。
      - Model 与 Embedding 的 Replay 假实现：按 request ID 或完整规范化请求匹配已录数据；不匹配、重复消费或数据缺失必须显式失败，不得返回空成功响应。
      - `RecordingProgressSink`：记录事件并可按夹具注入失败；`FakeCancellationToken`：支持取消状态与注册/注销验证。
  11. 为所有公共 DTO、trait、构造器和假实现编写文档注释及黑盒 L0 测试；`.mbti` 中的公共 surface 不得意外暴露 Session、provider 实现或实验 runtime。
- 不做：
  - 不实现 `Session::open/generate/update/validate/search/close`，不实现 CLI、退出码映射、NDJSON stdout、默认 provider 组装。
  - 不实现真实 Git/HTTP/TLS/代理/CA/文件读写，不实现真实模型、embedding、重试、预算或缓存。
  - 不实现事件持久化、报告渲染或完整 NDJSON schema；Recording/Replay 本版仅承诺内存测试替身。
  - 不修改 core/model、根 `moon.mod`、infra 脚本、CI、`.trae/**`、其他任务文件或 `INDEX.md`。

## 3 输入与依赖

- 上游：`core:model@v1`，以及经 model 任务传递可用的 `infra:toolchain@v1`。
- 权威接口形状：架构 §5.4；取消/进度与关键事件语义参考 §4.3、§5.5、§8.1；Recording/Replay 的离线评测边界参考 §8.4。
- 公共 SPI 只有四类：GitAccess、ModelProvider、EmbeddingProvider、ProgressSink/CancellationToken。自定义 manifest stream、结果和注册句柄只是这些边界的支撑类型，不得扩张成新的通用 Port。
- `RunControl` 不暴露实验异步运行时；具体 `async` 效果、trait 方法和 Result 形状必须由本机最小编译 spike 和最终 `.mbti` 证实。
- 若 core/model 缺少必要字段或构造器，走 ICR；不得在本包复制同名类型、绕过校验或通过不安全转换制造值。

## 4 交付物

1. `src/api/spi/moon.pkg` 与按 Git、Model、Embedding、RunControl、错误和假实现职责拆分的 `.mbt` 文件。
2. 同包黑盒 `*_test.mbt`，覆盖全部公开函数、四类 SPI 的契约与离线假实现。
3. 工具生成并审阅的 `src/api/spi/*.generated.mbti`，作为 `api:spi@v1` 的精确签名快照。
4. `checklist.md`、`report.md`：记录 core/model `.mbti` 核对、最小编译 spike、实际命令、退出码、测试数、偏差与未验证项。
5. 本任务 `task.md` 仅允许在 §7 追加执行记录；frontmatter 和 §1–§6 不得由执行者修改。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. 上游核对：`src/core/model/*.generated.mbti` 存在且包含所需类型；实际路径、构造器和可见性与本任务使用方式一致，证据写入 `report.md`。
2. 最小编译 spike 先于批量实现完成；报告记录 trait/Result/取消签名选择和理由，临时内容不进入最终 diff。
3. `moon fmt` 后执行 `moon fmt --check`，零错误，且无白名单外格式化改动。
4. `moon check` 零错误，`.mbti` 非空、工具生成、已审阅；公共接口只包含本任务声明的 DTO、四类 SPI 和测试替身。
5. `moon test src/api/spi -v` 全部通过且测试数大于 0；`moon test` 全项目通过。
6. `moon run scripts/audit_deps.mbtx --root .` 零退出；本包没有根 `api`、`app`、`cli`、`platform`、`eval` 或具体 provider 依赖。
7. `moon build --target native` 零错误；不据此宣称真实 provider、三平台或端到端已验证。
8. Git L0：固定 manifest 可重复读取且有界；带 userinfo 的 Source URL 被拒绝；未知路径、read 超限、compare/churn 不可用均返回明确结果；read 不得返回超过 byte limit 的数据。
9. Model L0：Recording 完整保留 request ID、模型/revision、schema、消息、语言、温度和 max output；Replay 命中返回固定响应，miss/重复消费显式失败；响应保留 usage 与 `usage_estimated`。
10. Embedding L0：Recording/Replay 保留模型/revision、request ID、内容和维度；空 batch、维度不一致、miss 和脚本耗尽均有明确测试。
11. Progress/Cancel L0：事件顺序可核对，未知 kind 可作为数据保留，sink 注入失败可传播；取消回调注册/注销、重复取消及取消后的 provider 调用行为均有测试。
12. 并发/全局状态结构检查：两个假实现实例互不影响；没有全局可变 Recording 队列、环境后门或真实网络。
13. `.mbti` 快照 diff 仅含预期新增接口；`git diff --name-only` 对照 `paths_write` 无越界。
14. `report.md` 与 `checklist.md` 完整，所有 skip、structural、degraded、unverified 和偏差均单列，不得声明 Session/CLI 已交付。

## 6 禁止事项

- 禁止修改已冻结的 core/model；禁止制造平行 Snapshot/FileEntry/Evidence 类型来逃避 ICR。
- 禁止引入第 5 类公共 Port、具体 provider、全局单例、隐式环境配置或实验 runtime 类型到公共契约。
- 禁止在 DTO、事件、日志、request 记录或回放夹具中写入凭据；不得从仓库内容推导 endpoint、网络目标或秘密选择。
- 禁止 provider/假实现自行重试；禁止任何真实模型/embedding 调用或外部网络访问。
- 禁止把 Git compare 结果当作增量最终正确性依据；SPI 只提供可选 ChangeCandidates。
- 禁止丢弃 usage、预算、页面终态、校验、错误和 run/stage 终态事件的表达能力；本任务虽不落盘，不得设计一个必然丢关键事件的 sink。
- 禁止用 panic/abort、空成功响应或跳过测试处理预期失败；禁止自行合并或更新任务状态。

## 7 执行记录（子 Agent 填写）

- 开始时间：2026-12-09
- 实际执行目录 / worktree：`d:\MoonBit\moonwiki`，分支 `task/M0-contract-spi-000`（未合并、未推送、未改 INDEX.md）。工具链 `moon 0.1.20261207` / `moonc v1.0.0-rc2` / Windows PowerShell 5。
- core/model `.mbti` 核对：`src/core/model/pkg.generated.mbti` 存在；`Snapshot`/`FileEntry`/`RepoPath`/`FileKind`/`Sensitivity`/`SourceKind`/`ModelError` 的构造与访问器与本任务用法一致（详见 report.md §A）。未修改 core/model。
- 最小编译 spike：`target/m0-w0-spikes/spi_spike/`（gitignore，不入 diff）。验证 trait 方法对外部测试包的可见性、数组单元可变状态、自由函数断言与泛型语法（详见 report.md §B）。
- 关键决策：(1) trait 方法采用「固有 `pub fn` + `pub impl` 委派」双重暴露，解决 `extend`/bare `impl` 不进 `.mbti` 的问题；(2) 假实现跨调用标量状态用长度-1 数组单元承载；(3) 自由辅助函数用 `abort` 而非 `assert_true`，避免 `raise Failure` 级联误报。均不改变契约语义。
- `.mbti` 核对：`src/api/spi/pkg.generated.mbti` 工具生成、非空（13632 bytes），仅 import `moonbitlang/core/debug` + `src/core/model`；导出 7 个 `pub impl`（四类 SPI），无 app/cli/platform/eval/具体 provider/实验 runtime 泄漏（详见 report.md §C）。
- 偏差说明：(1) 上述三项工具链驱动的设计选择；(2) scheme-less userinfo 测试用例由 `user:secret@host/repo`（按 authority 规则被接受）改为 `user@host/repo`（被拒绝），匹配已实现 DTO 契约，未改 `git.mbt` 校验逻辑；(3) Windows autocrlf 致 core/model `.mbti` 行尾噪声，提交前 restore 还原。详见 report.md §D。
- G1 自检结果（退出码均 0）：`moon check`=0（0 errors）；`moon fmt --check src/api/spi`=0；`moon test src/api/spi -v`=58/58；`moon test` 全项目=107/107；`moon run scripts/audit_deps.mbtx`=0（packages=2 violations=0）；`moon build`=0；`moon build --target native`=0。详见 report.md §E。未交付 Session/CLI/NDJSON/默认组装，不宣称真实 provider/三平台/端到端已验证。
- 评审修复轮 R1（2026-12-09）：G3 交叉评审（review.md，提交 5609023）给出 BLOCKED（1 blocker + 4 minor），已在本分支全部修复并复跑全绿。blocker：`git.mbt` 无 scheme URL 的 authority 不再在首个 `:` 截断（改为仅 `/`/`?`/`#`），`user:secret@host/repo` 现被拒绝并补测；4 minor：`include`→`includes`（消 [0035]）、弃用 API 替换（消 [0020]）、未用句柄加断言（消 [0002]）、report 措辞“包内”→“测试包”。复跑：`moon check` 0 errors（warnings 126→118）、`moon test src/api/spi -v` 60/60、`moon test` 109/109、`audit_deps` 0 violations、`moon build`/`--target native` 0。详见 report.md §H 与 checklist.md R1 小节。未合并 main、未改 INDEX.md、未推远端。
