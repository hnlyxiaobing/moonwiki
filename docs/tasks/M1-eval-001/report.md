# M1-eval-001 交付报告

- 任务：实现离线评测二进制（eval：Recording/Replay 驱动 Session）
- 分支：`task/M1-eval-001`
- 工作树：`.worktrees/M1-eval-001`
- zone：entry；package：`src/eval`；subagent：moonbit-entry-dev

## 1 上游契约核对

- `requires: api:session@v1`：已在 main 冻结（commit `c55b484`）。逐项核对 `src/api/spi` 与 `src/api/session` 的 `.mbti`：`Session::open/generate/close`、`RunControl::make`、`RecordingModelProvider::{make, recorded_requests}`、`ReplayModelProvider::{make, add}`、`RecordingProgressSink::{make, event_count, events}`、`FakeGitAccess::default`、`GenerateReport`/`GeneratedPage` 字段、`ModelRequest::fingerprint`、`ModelResponse::{make, text, finish_reason, usage}`、`Usage::{make, input_tokens, output_tokens, total_tokens}` 均与实现一致。
- `provides: none`：eval 不向产品二进制暴露能力；`audit_deps` 确认产品闭包不含 eval（`violations=0`）。
- 冻结契约未发现缺陷，未走 ICR。

## 2 实现内容

新增/修改文件（全部位于 `paths_write` 白名单 `src/eval/**`）：

- `moon.pkg`：`pkgtype(kind: "executable")`；导入 `api:session`、`api:spi`、`app:usecases` 以及 stdlib `json`、`async/fs`、`env`。
- `main.mbt`：真实 CLI 入口（`async fn main`）。解析 `--mode run|record|replay`（默认 `run`）、`--fixture <name>`、`--replay-file <path>`、`--json`、`--help`。stdout 只输出机器可解析内容（run/replay 输出报告 JSON 对象一行；record 输出录制 JSON 数组），诊断/usage/错误对象一律走 stderr。领域错误到退出码的映射只存在于此：成功 0、领域 `EvalError` 1、用法错误 2。
- `replay.mbt`：核心驱动。`RunOutcome`、`RecordedExchange`；`run_recording`/`run_replay`/`build_replay_model`/`build_replay_from_exchanges`/`make_exchanges`；`assess`/`assess_fixture`/`assess_record`/`assess_replay`；`output_hash`（对生成页面 + chunks_built 做哈希，用于确定性比对）。
- `recording.mbt`：录制文件格式。扁平 JSON 数组，元素为 `{key, markdown, finish_reason, input_tokens, output_tokens}`（解耦自 SPI 内部表示，可检视可 diff）。`exchanges_to_json` 序列化（`@json.ToJson` derive）；`parse_recording` 解析（`@json.FromJson` derive + `try/catch` 转 `Result`，失败映射为 `EvalError::RecordingFile`，不 panic）。
- `report.mbt`：`EvalError`（`kind`/`message`/`to_json`）与 `EvalReport`（扁平单行 `to_json`，无嵌套超过 `failures` 字符串数组）。
- `fixture.mbt`：离线夹具。`model_caps`/`emb_caps`、12 条脚本化 `ModelResponse`（足够覆盖流水线请求，多余无害）、`make_git`（`FakeGitAccess::default` 固定模板）、`make_options`/`make_config`。
- `hash.mbt`：`hash_string`（FNV-1a 32-bit，全程 Int64 运算并掩码防溢出，输出 8 位小写 hex；纯函数，无时钟/随机/共享状态）。
- `eval_test.mbt`：7 个 L0 黑盒用例，包内符号一律以 `@eval.` 引用（避免 `[0025]`）。
- `pkg.generated.mbti`：工具链重新生成，随源码同提交。

删除：`eval.mbt`（里程碑 1 的占位 `EvalReport::make`，已由 `report.mbt` 的结构体字面量取代）。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon run scripts/gate.mbtx --task M1-eval-001 --base main` | 见 §3.1 最终门禁原文 |
| 2 | `moon test src/eval -v` | exit 0；`test run completed total=7 passed=7 failed=0 skipped=0 unsupported=0` |
| 3 | `moon check -d` | exit 0；仅见已接受的 main-package 黑盒弃用提示（不影响退出码，详见 §5） |
| 4 | `moon run scripts/audit_deps.mbtx --root .` | exit 0；`audit: packages=16 violations=0` |

补充实测：

- `moon fmt src/eval` 后 `moon fmt --check`（全模块）exit 0。
- 二进制端到端（直接运行 `_build/native/debug/build/src/eval/eval.exe`）：
  - 无参（default run）/ `--json`：stdout 输出报告 JSON，stderr 空，exit 0。
  - `--mode record`：stdout 输出 2 条 exchange 的 JSON 数组。
  - record 写入文件 → `--mode replay --replay-file <file>`：复现报告且 `output_hash` 与 default run 相同（均为 `d4bbc0e1`），证明跨文件往返的编排确定性。
  - `--mode replay --replay-file <不存在>`：stderr 输出 `{"kind":"recording_file","message":"cannot read recording file: ..."}`，exit 1，stdout 空。
  - 非法参数 / 非法 mode / replay 缺 `--replay-file`：stderr 输出用法错误，exit 2。

### 3.1 最终门禁原文

于任务 worktree 绝对路径内运行 `moon run scripts/gate.mbtx --task M1-eval-001 --base main`（commit `c759152`，工作树干净），门禁各阶段与末行原文如下（复制未改写）：

```
[PASS] fmt --check
[PASS] check --deny-warn
[PASS] test
[PASS] dependency audit
[PASS] whitelist audit (11 changed files, all within paths_write)
[GATE] PASS
```

门禁 `test` 阶段运行的 `moon test` 统计原文（同一提交下 `moon test src/eval -v`，与门禁二进制一致）：

```
test run completed total=7 passed=7 failed=0 skipped=0 unsupported=0
```

## 4 关键决策

1. **报告扁平 JSON**：`EvalReport::to_json` 输出单行扁平对象，便于 harness 无需 JSON 解析器即可 grep 字段；stdout 仅 NDJSON，诊断走 stderr（架构红线）。
2. **确定性比对基于内容哈希而非事件**：`output_hash` 只覆盖生成页面（page_id/fingerprint/markdown）与 `chunks_built`，不含 `RunEvent` 时间戳——后者由运行时注入、跨次必然不同，若纳入哈希会产生假阴性。
3. **Replay 严格性证明**：录制用 `RecordingModelProvider`（请求缺失脚本报 `ScriptExhausted`），重放用 `ReplayModelProvider`（请求指纹缺失报 `ReplayMiss`）。L0 用例用空录制断言 `replay_failed`，证明重放绝不伪造输出。
4. **错误到退出码只在 cli**：`replay.mbt`/`recording.mbt` 只返回 `Result[_, EvalError]`；`main.mbt` 独占 exit-code 翻译（`@env.exit`）。
5. **录制文件格式解耦 SPI**：持久化扁平投影而非 `ModelResponse` 全量，避免 SPI 内部表示泄漏到文件格式；`finish_reason` 用 `to_string`/自写 `from_string` 往返。
6. **纯函数哈希用 Int64**：FNV-1a 偏移基数 `2166136261` 超出 Int32 字面量范围，改用 Int64 + `& 0xFFFFFFFFL` 掩码，跨原生目标无溢出风险。

## 5 偏差声明

1. **main-package 黑盒测试弃用提示（观察到、非阻塞）**：`moon check -d` 对可执行主包中的 `_test.mbt` 输出提示 "Main package uses blackbox-only test inputs ... Main packages will stop generating blackbox tests in a future release."。该提示不改变退出码（exit 0），门禁通过。仓库无嵌套子包先例（`src/api/` 为纯容器无 moon.pkg），故保持单包 `src/eval` 结构。已记录为已知限制，非任务偏差。
2. **`ModelRequest::fingerprint` 嵌入消息体（冻结契约既有行为，已二进制实测核实）**：`eval.exe --mode record` 实测流水线产生 2 次模型请求（每个 wiki 页面 1 次），各自指纹不同——指纹形如 `m=eval-model|r=|s=|l=en|t=0|mt=|system:<系统提示>:n=|user:<含包名与证据的用户消息>:n=`，同时嵌入 system 与 user 消息体（含证据文本），故两次请求 key 不同（`key0_eq_key1=False`，指纹 `contains_system/contains_user=True`）。重放按指纹逐条命中录制：完整录制 2 条交换全部命中并稳定复现 `output_hash`（`d4bbc0e1`）；空录制 `[]` 连第一次请求都命中不到，触发 `ReplayMiss` → `replay_failed`，证明绝不伪造输出。这是 `api:spi@v2` 冻结契约的既有行为，与本任务无关，无需 ICR。
3. **`tokens_input`/`tokens_output`/`tokens_total` 在 M1 为 0**：这三项源自 `RunEventPayload::Usage` 事件求和；当前 M1 runner 不发射 `Usage` 事件（全仓 grep 仅 eval 自身匹配 `Usage(`），故为 0。权威 token 总量取自 `GenerateReport.committed_tokens`（实测 360 = 2 次请求 × 180），报告已单独输出该字段。待 runner 后续发射 Usage 事件时，三项会自动填充，无需改 eval。
4. **无 rubric judge / 断言支持度**：按任务书 §2 划归 L3/M4，本任务不实现，非偏差。

## 6 结论

离线评测二进制骨架已交付：可执行入口支持 run/record/replay 三种模式，通过公共 `api:session@v1` 注入 Recording/Replay provider 驱动固定离线夹具，产出机器可解析报告，并验证编排确定性（同输入同 `output_hash`，跨录制文件往返稳定）。L0 覆盖离线跑通、Recording/Replay 严格性（不发真实请求、不伪造输出）、确定性与报告字段。`moon check -d`/`moon test`/`moon fmt --check`/`audit_deps` 全绿，最终门禁见 §3.1。不联网、不调真实模型、不被产品二进制依赖。
