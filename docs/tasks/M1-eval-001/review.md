# Review: M1-eval-001
- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（越界文件清单：无）
- 构建与测试: PASS（见下）

## 构建与测试（独立复跑，worktree 绝对路径内）

| 命令 | 退出码 | 结果摘要 |
|---|---|---|
| `moon run scripts/gate.mbtx --task M1-eval-001 --base main` | 0 | `[GATE] PASS`；fmt/check --deny-warn/test/dependency audit/whitelist audit 五段全 PASS，whitelist=11 changed files 全在 paths_write |
| `moon test src/eval -v` | 0 | `test run completed total=7 passed=7 failed=0 skipped=0 unsupported=0` |
| `moon check -d` | 0 | 仅输出 main-package 黑盒测试弃用提示（非错误，不影响退出码），末尾 `Finished. moon: no work to do` |
| `moon build` + 二进制端到端 | 0 | 见下“端到端行为核验” |

入口核对：`git rev-parse --show-toplevel` = `D:/MoonBit/moonwiki/.worktrees/M1-eval-001`，分支 `task/M1-eval-001`，tip `0478177`；`git merge-base main HEAD` = `c55b484`；`git log --oneline c55b484..HEAD` 非空（3 commits）；撰写前 `git status --porcelain` 为空。

## 白名单审计（独立复算差集）

`git diff --name-only c55b484..HEAD` 共 11 个文件，逐一对照 task.md frontmatter `paths_write`（`src/eval/**` + `docs/tasks/M1-eval-001/{task,checklist,report}.md`）：

```
docs/tasks/M1-eval-001/checklist.md   ∈ paths_write
docs/tasks/M1-eval-001/report.md      ∈ paths_write
src/eval/eval_test.mbt                ∈ src/eval/**
src/eval/fixture.mbt                  ∈ src/eval/**
src/eval/hash.mbt                     ∈ src/eval/**
src/eval/main.mbt                     ∈ src/eval/**
src/eval/moon.pkg                     ∈ src/eval/**
src/eval/pkg.generated.mbti           ∈ src/eval/**
src/eval/recording.mbt                ∈ src/eval/**
src/eval/replay.mbt                   ∈ src/eval/**
src/eval/report.mbt                   ∈ src/eval/**
```

差集为空，无越界文件。未改 moon.mod / 其他包 / INDEX.md / .trae/** / scripts/**。

## 测试期望变更审计

`git diff --numstat c55b484..HEAD`：`src/eval/*_test.mbt` 仅 `eval_test.mbt` 新增 131 行、删除 0 行；全仓无任何既有测试断言/夹具期望被修改或删除。`checklist.md` 的 5 行删除为跟踪文档模板勾选（`- [ ]`→`- [x]`），非测试断言，且在 paths_write 内。无掩盖缺陷的测试篡改。

## 端到端行为核验（直接运行 `_build/native/debug/build/src/eval/eval.exe`，临时文件放 `$env:TEMP` 不污染 worktree）

1. 无参 default run：exit 0，stdout 单行报告 JSON，stderr 空；`output_hash=d4bbc0e1`，`tokens_input/output/total=0`，`committed_tokens=360`。
2. `--mode record`：exit 0，stdout 为 2 条 exchange 的 JSON 数组，stderr 空。
3. record 写入无 BOM UTF-8 文件 → `--mode replay --replay-file <file>`：exit 0，`output_hash=d4bbc0e1` 与 default run 完全一致（`match=True`），证明跨文件往返的编排确定性。
4. `--mode replay --replay-file <不存在>`：exit 1，stdout 空，stderr 输出 `{"kind":"recording_file","message":"cannot read recording file: ..."}`。
5. replay 空录制 `[]`：exit 1，stdout 空，stderr `{"kind":"replay_failed",...}`，证明重放绝不伪造输出。
6. `--mode bogus`：exit 2，stderr `error: unknown mode: bogus` + usage。
7. `--help`：exit 0，stdout 空，usage 走 stderr。

stdout 仅机器可解析 JSON、诊断/usage/错误走 stderr、退出码映射只在 `main.mbt`，全部核实。

## zone 映射架构 §13 核对（zone=entry → 必查 1、8、9、10、12；全局 12）

- §13-1（仓库内容→可信配置/网络目标/输出路径/秘密通道）：PASS。eval 不读 `.moonwiki.toml` 或任何配置；唯一文件读取是用户显式 `--replay-file`；不写任何文件（record 输出到 stdout 由用户重定向）；无网络目标、无秘密。
- §13-8（非产品所需公共 Port/全局状态/隐式环境开关/插件体系）：PASS（eval 为 `provides: none` 的 dev 工具，不被产品闭包依赖）。无模块级可变状态、无 env 变量读取（仅 `@env.args`/`@env.exit`）、无插件面。见“发现”major 项关于依赖分层的债务记录。
- §13-9（关键事件丢失/报告双向重建）：PASS。事件经 `RecordingProgressSink` 捕获，`event_count` 来自 `sink.event_count()`；sink 失败经 `session.generate` 的 Result 上抛，eval 不吞错；不声称事件与报告可双向重建。
- §13-10（定位有效率当语义正确率/单次数据当业界平均）：PASS。report 无质量/延迟/成本宣称。
- §13-12（契约版本/追踪矩阵/实测证据）：PASS（契约未变，provides none，无需版本升级；实测证据已写入 report）。但 report §5 #2 的一处实测描述与实际不符，见“发现”minor 项。

## 七项红线探针

1. abort/panic：仅 `fixture.mbt:52`（`Usage::make(120,60,180)` 的不可达 Err 分支，注释标注 fixture-unreachable）与 `eval_test.mbt:15`（测试辅助 `must_ok`）。生产路径所有预期失败均走 `Result[_, EvalError]`（`parse_recording` 用 `catch`→`Result`，`run_recording`/`run_replay`/`assess_*` 均返 Result）。无 `try!`、无 `panic`。PASS。
2. 模块级可变状态/全局单例：无。所有 `let mut` 均为函数内局部绑定。PASS。
3. 凭据进入 URL/日志/缓存：eval 无凭据、无 URL、无网络、无缓存键。录制文件内容为离线夹具文本，不含 userinfo/token/api_key。PASS。
4. 公共 `.mbti` 泄漏第 5 类 Port/具体 provider/实验 runtime：`pkg.generated.mbti` 仅 import `api:spi`、`app:usecases`、`json`；暴露的是 SPI 门面类型与 eval 自有类型，`provides: none` 不被产品消费。PASS。
5. 关键事件丢失（sink 失败返错）：PASS（见 §13-9）。
6. 警告被忽略/压制：`moon check -d` 为唯一口径，exit 0；无 `#[ignore]`/警告压制注解；唯一提示为工具链弃用通知（非 -d 错误）。PASS。
7. Recording/Replay 严格性：ReplayMiss 空录制→`replay_failed`（exit 1，e2e + L0 双证）；脚本耗尽空 script→`record_failed`（L0）；不伪造。指纹碰撞不影响（两请求指纹实际不同，见下）。PASS。

## 依赖方向审查

- `core/**` 未改，无 import 上层。
- `app/**` 未改。
- eval（entry）import `api:session`、`api:spi`、`app:usecases`。`app:usecases` 的直 import 构成架构债务（见发现 major 项）；`audit_deps.mbtx` Eval 分支（第 525-528 行）返回 `None`，产品闭包不含 eval，故门禁层面合规、非阻塞。
- 退出码映射只在 `main.mbt`（`@env.exit`），驱动逻辑在 `replay.mbt` 返 Result，符合“entry 独占错误→退出码翻译”。

## 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| major | src/eval/moon.pkg:13；src/eval/replay.mbt:19,88；src/eval/fixture.mbt:91；src/eval/pkg.generated.mbti:35,41,43,86 | eval（entry 区）直接 import `app:usecases` 以构造 `GenerateOptions`、读取 `GenerateReport` 字段。门禁合规（`audit_deps` Eval 分支返回 None，产品不依赖 eval），但违反理想分层：entry 应只经 session 公共表面拿 DTO。根因在 `src/api/session/pkg.generated.mbti:34`——`Session::generate` 的公共签名直接引用 `@usecases.GenerateOptions`/`@usecases.GenerateReport`，session 未把这些 DTO 重导出为自有类型，导致每个调用方（eval 现已如此，cli 随后亦如此）被迫直 import app。**本波次不阻塞**（M1 离线、L0 已覆盖、且为 session 契约既有特征非 eval 引入）。 | 架构红线·依赖区方向（§1.3/§4.1）+ §4.2/§8.4 理想分层（债务，非违规） | 不阻塞本任务交付。纳入在途 cli ICR：由 session 契约任务重导出 DTO（或提供 session 自有 option/report 类型别名），使 cli/eval 不再直 import `app:usecases`；届时同步清理 eval 与 cli 的 import。 |
| minor | docs/tasks/M1-eval-001/report.md:80；src/eval/eval_test.mbt:92-94 | report §5 #2 与测试注释声称“两次模型请求共享同一指纹、`ModelRequest::fingerprint` 不含消息体”。实测（同 commit 二进制 `--mode record`）：`key0_eq_key1=False`，且 `key0` 同时 `contains_system=True`、`contains_user=True`——指纹包含 system+user 消息体，两请求指纹不同。代码与测试断言本身正确（不同指纹更利于重放区分，确定性与不伪造均已验证），但实测证据描述不实。 | §13-12（实测证据准确性） | 更正 report §5 #2 与 eval_test.mbt 注释，使其匹配实测：指纹含 system/user 文本、两请求指纹相异；保留“空录制仍触发 ReplayMiss、完整录制稳定复现”的结论。 |
| minor | src/eval/report.mbt:68-81,94-145 | `EvalReport::to_json` 与 `EvalError::to_json` 手写 JSON 转义，`json_escape` 仅覆盖 `"`/`\`/`\n`/`\r`/`\t`，未覆盖其余控制字符（<0x20）。M1 夹具内容受控故当前安全，但“报告可机器解析”是验收目标，未来若失败消息或页面内容带入控制字符会产生非法 JSON。 | 任务书 §2（报告机器可解析）/ §5.5 输出纪律 | 对 `EvalReport`/`EvalError` derive `@json.ToJson`（录制侧 `RecordingEntry` 已如此），或在 `json_escape` 中逃逸全部 <0x20 控制字符。 |
| minor | src/eval/recording.mbt:57-90 | 公共函数 `parse_recording`（磁盘格式解析器）无专属 L0 单元用例覆盖其失败分支（非法 JSON、形状不符、token 计数非法）。当前仅二进制端到端覆盖了 happy path 与“not valid JSON”分支，`invalid token counts` 分支（recording.mbt:72-80）无任何用例触发。checklist 声明“公开 API 均有 L0 用例”略超事实。 | checklist 声明 / 任务书 §5.2 L0 覆盖 | 为 `parse_recording` 补 L0：合法往返、非法 JSON、形状不符、token 计数非法四例，均断言返回 `Err(RecordingFile(...))` 而非 panic。 |
| minor | （工具链提示，已由 report §5.1 声明） | `moon check -d` / `moon test` 对可执行主包中的 `_test.mbt` 输出弃用提示 “Main package uses blackbox-only test inputs … Main packages will stop generating blackbox tests in a future release.”。不改变退出码（exit 0），门禁通过，非阻塞。 | §13-8（测试组织）/ 工具链未来变更 | 跟踪该工具链变更；在强制生效前把可测公共行为拆入非 main 子包，main 包仅保留入口。当前保持单包结构可接受。 |

## report §5 四项偏差裁决

1. main-package 黑盒弃用提示：属实，exit 0 非阻塞（minor，已记录）。
2. `ModelRequest::fingerprint` 不含消息体：**与实测不符**（见 minor 项）；但不影响正确性，非 blocker，仅需更正描述。
3. tokens 为 0：属实且解释正确（runner 不发射 `Usage` 事件；全仓 grep `RunEventPayload::Usage` 仅 eval/replay.mbt:56 消费侧匹配，无发射点；`committed_tokens=360` 取自 `GenerateReport`，已单独输出）。非偏差。
4. 无 rubric judge：按任务书 §2 归 L3/M4，非偏差。

## 总结

交付物全部落在 paths_write 白名单内，门禁 `[GATE] PASS` 可独立复现，`moon test src/eval -v` 实测 total=7 passed=7，`moon check -d` exit 0，端到端 record→replay 同 `output_hash`（d4bbc0e1）、空录制触发 replay_failed 不伪造、stdout/stderr/退出码分离均核实。无 blocker。发现 1 项 major（eval 直 import app:usecases 的分层债务，本波次豁免并关联在途 cli ICR）与 4 项 minor（含一处 report 实测证据描述需更正），均不阻塞交付。结论 PASS。
