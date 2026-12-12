# MoonWiki L3 真实 judge / 断言支持度证据（2026-12-11）

> 历史证据：记录 2026-12-11 的实测结果；当前实现状态与偏差见 [m4-delivery.md](m4-delivery.md)。

| 项目 | 内容 |
|---|---|
| 执行日期 | 2026-12-11 22:30–22:45 (Asia/Shanghai) |
| 被测版本 | HEAD `1ad9ada`（含 L2 三个热修 + eval 手动 live 模式） |
| 被测组件 | `moonwiki-eval`（`src/eval`），本表新增**手动 `--live` 模式**（离线 fixtures/tests/CI 行为不变） |
| Judge 模型 | `deepseek-v4-pro`（Ark，OpenAI-compatible，temperature 0） |
| 凭据 | 仅进程环境变量（`--token-env MOONWIKI_ARK_KEY` 传变量名），未写入任何文件/日志；报告不含 key |
| 预算 | 用户裁决不设上限；实际 judge 请求 **10 次**（rubric 9 + support 1），token 用量 eval 报告未记录（unverified） |

## 1. 结论摘要

| 评测项 | 结果 | 说明 |
|---|---|---|
| L3 harness × 真实 judge | **PASS（首次真实实测）** | `--mode rubric --live` 与 `--mode support --live` 均 exit 0，报告 `status:"measured_live"`，judge 指纹/模型/修订写入报告 |
| Rubric 中位数/方差/样本 | 已产出 | 3 页 × 3 次 = 9 个 judge 样本；聚合中位数 **6.67**、总体方差 **6.64**、样本 3（每次聚合）、unscored 页 1 |
| Judge 输出格式失败率 | **1/9 = 11.1%** | `page-full run 0: judge output is not valid JSON`（真实 judge 未按严格 JSON 输出）；其余 8/9 可解析 |
| 断言支持度 | 已产出 | support-full 夹具 1 请求：support_rate **0.50**（1 supported / 1 unsupported）；人工抽样 1 条与 judge 判定**不一致**（human=supported, judge=unsupported） |
| MoonWiki 自身页面质量分 | **仍 unverified** | 本轮 judge 的输入是**离线校准夹具中的极短合成页**（如 “# Page full …” 一两句），不是 MoonWiki 真实生成页；其 `expected_*` 是离线脚本值，**不能**当作真实质量分。真实页面 judge 需要扩展 eval 接受外部页面（follow-up） |

## 2. Rubric（固定 rubric，`moonwiki-codewikibench rubric-v1`）

命令（凭据同进程注入，未进 argv）：

```
eval.exe --mode rubric --live --provider openai-compatible \
  --model deepseek-v4-pro --base-url <ark.base> \
  --token-env MOONWIKI_ARK_KEY --timeout-ms 120000 --runs 3
```

结果（`D:\MoonBit\l2\l3-rubric.json`）：

| page | run_scores | 中位数 | 方差 | 说明 |
|---|---|---|---|---|
| page-full | [null, 5, 15] | null（1 个样本不可解析） | null | run0 judge 输出非 JSON |
| page-partial | [15, 0, 5] | 5 | 38.89 | 真实 judge 给低分（夹具页面只有一两句） |
| page-none | [0,0,0] | 0 | 0 | 与夹具预期一致 |

- 聚合：run 聚合 [7.5, 1.67, 6.67] → **中位数 6.67，总体方差 6.64**；`unscored_pages=1`。
- 与夹具 `expected_*`（100/75/0，聚合 58.33）不一致是**预期行为**：夹具期望值来自固定脚本（离线可复现性），真实 judge 对“内容极少的合成页”给低分是合理的。
- 失败原因（报告中逐条列出）：judge 输出非 JSON（1 次）；page-full 期望分不匹配；page-partial 期望分不匹配；aggregate 期望不匹配。
- 语义：报告 `passed=false` 只表示“与离线脚本期望不同”，**不表示 MoonWiki 质量不达标**（页面不是 MoonWiki 产物）。

## 3. 断言支持度（`support-judge-v1`）

命令：

```
eval.exe --mode support --live --provider openai-compatible \
  --model deepseek-v4-pro --base-url <ark.base> \
  --token-env MOONWIKI_ARK_KEY --timeout-ms 120000
```

结果（`D:\MoonBit\l2\l3-support.json`）：2 条断言 → 1 supported、1 unsupported，`support_rate=0.50`；1 条人工抽样与 judge **不一致**（`manual_disagreements=1`）。报告 `status:"measured_live"`，并明确断言支持度与引用定位率**分开报告、不合并**。

## 4. 状态口径（如实保留 unverified 的部分）

- `src/eval` 离线默认模式（`--mode rubric/support`，无 `--live`）**仍输出** `status:"unverified_offline_fixture"`；CI/测试只能走该路径，永不联网。
- 本文件证明的是：**L3 harness 能对真实 judge 端到端跑通并产出中位数/方差/样本数/失败原因**；`status:"measured_live"` 只在手动 `--live` 报告里出现。
- **仍未验证（不可宣称）**：MoonWiki 真实生成页面的 CodeWikiBench 风格质量分、真实页面上的断言支持度、同口径竞品对比。要得到这些需要：eval 支持外部页面输入 + 固定 judge 预算/样本协议（建议 follow-up 任务）。
- 真实 judge 的 token 用量本轮未记录（eval 报告结构不含 usage）→ 成本/延迟数据 **unverified**。

## 5. L3 过程中发现并修复的真实缺陷

1. **eval 异步 main 调用同步 provider → Windows fail-fast（0xc0000409）**：`eval` 原本 `async fn main`（为 `@fs` 异步读文件），而手动 live judge 的 provider 是同步 HTTP 桥；在 async 上下文调用同步桥 = 单进程嵌套 event loop，实测每次崩溃（WER 事件 0xc0000409）。**修复**：eval 改为同步 `main` + `src/eval/stub.c` 最小同步文件读取（`read_text_sync`），离线 replay 仍可读文件；离线测试/CI 行为不变。这也让 `--help/dispatch` 的既有离线模式回归通过。
2. 附带：`--timeout-ms` 的整数解析上界从 1000 提升到 3,600,000（原实现复用 `--runs` 的解析器，1 小时超时值被拒）。

## 6. 复现步骤（无密钥）

1. `moon build --target native src/eval`；
2. 设置 `MOONWIKI_ARK_KEY`（仓库外文件读入进程环境）并执行 §2/§3 命令；
3. 报告 JSON 到 stdout，诊断到 stderr；离线回归：`eval.exe --mode rubric`（应输出 `unverified_offline_fixture`）。

> 注意：不要在多 agent 并发构建时运行（`_build` 文件锁），真实网络只在本地手动 L3 执行，绝不进入 CI。
