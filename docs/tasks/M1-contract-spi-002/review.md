# Review: M1-contract-spi-002

- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（10 个变更文件全部落在 `paths_write`；越界清单：无）
- 构建与测试: PASS（gate `[GATE] PASS` exit 0；`moon check -d` exit 0；`moon test src/api/spi -v` 65/65；`audit_deps` packages=6 violations=0；`moon info` 后工作树无差异）

## 白名单与复现证据

变更清单（`git diff --name-only main...HEAD`，merge-base = `5ce1933`）：

- `src/api/spi/embedding.mbt`、`git.mbt`、`model.mbt`、`run_control.mbt`
- `src/api/spi/moon.pkg`、`src/api/spi/pkg.generated.mbti`、`src/api/spi/trait_open_test.mbt`
- `docs/tasks/M1-contract-spi-002/task.md`（仅 §7 追加）、`checklist.md`、`report.md`

对照 `task.md` 的 `paths_write`（`src/api/spi/**` + 本任务三份文档）求差集为空；`scripts/gate.mbtx` 的 whitelist audit 同样报告 `10 changed files, all within paths_write`。

| 复跑命令 | 实测结果 |
|---|---|
| `moon run scripts/gate.mbtx --task M1-contract-spi-002 --base main` | `[PASS] fmt --check` / `check --deny-warn` / `test` / `dependency audit` / `whitelist audit (10 changed files)`；`[GATE] PASS`，exit 0 |
| `moon check -d` | exit 0，0 warning（警告即错误口径） |
| `moon test src/api/spi -v` | `Total tests: 65, passed: 65, failed: 0` |
| `moon run scripts/audit_deps.mbtx --root .` | `packages=6 violations=0`，exit 0 |
| `moon info` 后 `git status --porcelain` | 空输出（`.mbti` 与源码同步，非手工编辑） |
| `git grep '^test ' main/HEAD -- src/api/spi` | main = 60、HEAD = 65（新增 5，无删除） |

`api/spi` 的 `moon.pkg` 仅 import `moonbitlang/core/encoding/utf8` 与 `hnlyxiaobing/moonwiki/src/core/model`，依赖方向符合 entry 区约束；core 未 import 上层区，app/cli 未被改动。

## 按 zone 核对（entry：架构 §13-1、8、9、10、12）

- §13-1：通过。仅改 trait 可见性，未新增仓库内容到可信配置、网络目标、输出路径或秘密选择的通道；`Source::make_git` 的 userinfo 拒绝逻辑未变。
- §13-8：通过。未新增公共 Port、方法或 trait；5 个 trait 在 v1 已公开，本次仅由只读改为可跨包实现，属于架构 §5.4 已承诺的 4 类 SPI 扩展点；无全局状态与隐式开关。
- §13-9：通过。`ProgressSink::emit` 仍为 `Result[Unit, SpiError]`，关键事件写失败可观察，未引入静默丢弃。
- §13-10：通过。report 仅声称编译与测试实测结果，未把定位有效率当语义正确率，也未引用竞品均值。
- §13-12：契约版本（`moon.pkg` 注释、`.mbti` 的 `pub(open) trait`）与实测证据已更新；追踪矩阵 `docs/tasks/INDEX.md` 仍记 `api:spi@v1`，但该文件按任务书 §2/§6 与 INDEX 头部“唯一写者 主控 Agent”不允许执行者修改，故按主控合并前置动作处理（见发现表 major），不判本分支 blocker。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| major | `docs/tasks/INDEX.md:27`、`docs/tasks/M1-platform-git-001/task.md:27`、`docs/tasks/M1-platform-git-001/task.yaml:26` | 契约登记仍为 `api:spi@v1`，受影响任务 `requires` 仍指向 `api:spi@v1`，与本次 `provides: api:spi@v2` 不一致。裁决依据：任务书 §6 与 INDEX 头部均明确 INDEX/其他任务文件不在本任务 `paths_write`，执行者修改反而越界；报告 §4 已声明交由主控。因此这是**合并前置的主控动作**，不是执行者可修复项 | §13-12 | 主控在合并提交中把契约登记更新为 `api:spi@v2`（含冻结依据与本任务证据），并把 `M1-platform-git-001` 的 `requires` 升至 `api:spi@v2` 后再派发 |
| minor | `src/api/spi/spi_dto_test.mbt:2`、`fake_run_control_test.mbt:2`、`fake_model_test.mbt:2`、`fake_git_test.mbt:1`、`fake_embedding_test.mbt:2` | 5 个既有测试文件头仍标注 `contract: api:spi@v1`，与 v2 契约版本标记不一致（方法语义未变，不影响测试有效性） | §13-12 | 下次触碰这些文件时把版本标记改为 `api:spi@v2`，或在契约说明中注明“v2 仅可见性变更、L0 沿用” |
| minor | `docs/tasks/M1-contract-spi-002/report.md:47`、`checklist.md:9-10` | 报告称 `git diff --numstat` 为 `5 5` 同时称“删除行 0”，表述自相矛盾；实际是 5 行 trait 声明被替换（删除 5/新增 5），已核对方法签名行零删除。属于证据描述不精确 | §13-12（实测证据准确性） | 改为“仅替换 5 行 trait 声明，未删除任何方法/其他符号” |
| minor | `docs/tasks/M1-contract-spi-002/report.md:71`、`checklist.md:5-6` | 报告/清单写“7 个文件全部落在 paths_write”，实际 `git diff --name-only` 为 10 个文件（7 个源码/配置 + 3 个文档）；gate 已确认 10 个全部在白名单内 | §13-12（实测证据准确性） | 更正为 10 个文件（并区分源码与文档） |
| minor | `src/api/spi/trait_open_test.mbt:27-34` | 跨包 `LocalToken::on_cancel` 忽略 callback 并返回空注册句柄，该用例只证明 `on_cancel` 可跨包实现，不证明其回调语义；真实语义由 `fake_run_control_test.mbt:13-20` 覆盖。存在被误读为“on_cancel 语义已由该文件覆盖”的风险 | §13-12（实测证据覆盖范围） | 在该测试文件头或该 impl 上注明“仅实现性守卫，语义见 fake_run_control_test”，避免虚假覆盖信心；无需本任务补语义用例 |

## 七项红线探针

| 探针 | 结论 | 证据 |
|---|---|---|
| `abort`/panic 位置；预期失败是否走 `Result` | PASS | 生产代码 0 处 `abort`/`panic`/`try!`；`abort` 仅在 `*_test.mbt`（`trait_open_test.mbt:334-437`、`spi_dto_test.mbt:10`、`fake_git_test.mbt:29`）用于夹具失败；SPI 预期失败统一为 `Result[_, SpiError]`（`error.mbt:1-37`） |
| 模块级可变状态/全局单例 | PASS | `src/api/spi` 无顶层 `let`/`Ref`/global；可变状态封装在实例 struct 的 `Array` 字段（`fake_run_control.mbt:17-21`、`fake_model.mbt:22-27`），按实例隔离 |
| 凭据进入 URL/日志/缓存 | PASS | 本变更不涉及凭据；`git.mbt:43-44,128-133` 拒绝 URL userinfo，`error.mbt:40` 声明 diagnostic 不含 secrets，新增测试无凭据字面量 |
| 公共 `.mbti` 泄漏第 5 类 Port/具体 provider/实验 runtime | PASS | `.mbti` 仅 5 行 trait 可见性变化，新增公共符号为 0；既有 `Fake*`/`Recording*`/`Replay*` 是 v1 冻结的离线测试替身，非本任务引入，本次未扩张 |
| 关键事件丢失（sink 失败返回错误） | PASS | `run_control.mbt:98-100` `emit -> Result`；`fake_run_control.mbt:160-170` 注入 `Err(Sink(...))`；`fake_run_control_test.mbt:80-97` 断言失败可见且事件仍记录 |
| 警告忽略/压制（`moon check -d` 唯一口径） | PASS | `moon check -d` exit 0；gate `check --deny-warn` PASS；全包无 `#warnings`/`@alert`/suppress 指令 |
| Recording/Replay 的 miss、重复消费、脚本耗尽显式失败 | PASS | `SpiError::ReplayMiss/ReplayConsumed/ScriptExhausted`（`error.mbt:26-30,50-52`）；`fake_model.mbt:91-96,176-183` 与 `fake_embedding.mbt:96,186,189` 均显式返回错误；本任务未改动这些实现 |

## 测试期望变更审计

`git diff --name-only main...HEAD` 中新增的测试文件只有 `src/api/spi/trait_open_test.mbt`（新文件），既有测试文件零改动；`git grep '^test '` 统计 main 60 项、HEAD 65 项，证明 60 项既有断言未被修改或删除。不存在用改测试掩盖实现缺陷的情况。新增 5 项为编译级回归守卫（跨包 `impl` + trait bound 调用），是加法而非削弱。

说明：report §2 的 `[4145]` 复现依赖“临时改回 `pub trait` 再 `moon check`”，评审按纪律不修改源码，未独立复现该失败；但当前 HEAD 下黑盒测试包的 `impl @spi.*` 编译通过、`.mbti` 为 `pub(open) trait`，且该文件在 v1（只读 trait）下必然编译失败，守卫结构成立。真实平台适配器的跨包实现仍按任务书 §5.5 由 `M1-platform-git-001` 验收。

## 总结

变更严格限定为 5 个 SPI trait 的 `pub(open)` 可见性修改与同步 `.mbti`/回归测试，白名单、门禁、测试与七项红线全部通过；仅存追踪矩阵/报告计数等文档级问题，均不构成本分支 blocker，其中 `INDEX.md` 与 `M1-platform-git-001` 的 `api:spi@v2` 更新须由主控在合并前完成。
