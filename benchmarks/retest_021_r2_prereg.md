# 0.2.1 S/M 第二轮真实模型复测预注册（ADR-046 独立 ≤2M）

> 机器可读唯一事实源：`benchmarks/retest_021_r2_prereg.json`（`schema = "moonwiki-retest-prereg@1"`）。本文件仅为人工审阅说明；数值以 JSON 为准并由未改动的 `scripts/retest_021.mbtx`（`--prereg` 指定本文件）机械校验。
>
> **文件内授权字段保持 `unauthorized`。** 这是 `validate_prereg` 的固定契约（预注册文件自身永不授权）；本轮真实执行授权来自用户在 2026-12-24 对推荐项 D1-A 的显式批准（与首轮 ≤2M 一次性授权完全独立）。首轮预注册、首轮阈值、`benchmarks/real_model_runs.jsonl` 既有行与 `D:/MoonBit/mw-retest-021/` 历史证据一律不改写；ledger 仅通过 `record_model_run.mbtx --append` 追加 4 行新 `label`。

## 1. 相对首轮的变化边界

只改以下项，其余矩阵、pin、页面清单、阈值、margin、judge 配置与 cap 逐字节继承首轮：

1. 4 个新 `run_id` = `label`：`retest021r2_s_deepseek_baseline`、`retest021r2_s_glm_low`、`retest021r2_m_deepseek_baseline`、`retest021r2_m_glm_low`；`judge.non_inferiority_pairs` 的 `baseline_label`/`challenger_label` 同步指向新 label。
2. 背景：首轮（ledger label `retest021_*`，实耗 900,878 tokens，exit 3）后有 4 项纯离线修复已提交并通过完整门禁：
   - `cost_capped` 与页数收缩解耦（页数收缩只置 `partial`；`cost_capped` 仅 token/cost 收缩或运行期预算耗尽置位），`run_exit_status_zero` 不再因 auto 页数收缩误失败（auto 页数收缩 exit 0；复测 `min_accepted_pages` 仍硬门）。
   - 证据池源码目标数与 prompt 源码引用占比口径（distinct 与引用次数双 60%）修复（针对首轮 3/4 轮源码引用占比 <60% 未过）。
   - 代码扩展名分类补 `.mjs/.cjs/.mts/.cts`，`.jsx/.tsx` 语言映射修复（离线 M `graph_analyzed/eligible_code` 达 95.43%；S 剩余缺口主要是 40 个 `.vue` 不在分母剔除项内，`.vue` 仍计 `eligible_code`）。`graph_analyzed_code_ratio_90pct` 在预注册中仍是 observational/stretch 而非硬门。
3. `session_budget`：`prior_probe_cap_tokens = 0`、`prior_probe_spent_tokens = 0`（首轮 91,157 探针属于首轮账目，不混入本轮 2M）；`prior_probe_balance_is_new_authorization = false`。
   - `cost_status` 按 `validate_prereg` 硬编码要求保持 `"unverified"`，verifier 固定输出的 `cost_usd` 观察项也仍输出 `null`（脚本不改，保证 `--self-test` 与首轮口径一致）。
   - 用户价格表已按官方来源配置（不入 git）：`glm-5.3-flash` 取火山方舟官方常规在线推理刊例 0.80 / 2.80 CNY 每百万 tokens 按央行 2026-12-24 中间价 6.7040 换算为 0.119332 / 0.417661 USD/M；`deepseek-flash` 与映射别名 `deepseek-chat` 取 DeepSeek 官方 Flash 高峰缓存未命中输入 0.30 / 高峰输出 1.20 USD/M。ledger `usage.estimated_cost_micros` 与 `pricing` 段因此有估算值，但属刊例上界估算而非账单：GLM 端点为 Coding Plan 订阅（包月额度，非按 token 后付费），`deepseek-chat` 现行官网未单列价格行，DeepSeek 缓存命中/空闲时段实际占比未知，故实际扣费仍标 `unverified`。

## 2. 固定矩阵与预算拆分（与首轮完全相同）

- 检出：复用首轮只读钉死 checkout（S `D:/MoonBit/mw-retest-021/repos/pinia` @ `f2077c78fa8825cb8a6e2e433c25783aedb91395`；M `D:/MoonBit/mw-retest-021/repos/supabase-js` @ `a8c8d664b73f70a3373d9245ad5fe953a3d31e04`），运行前后均核对 `git rev-parse HEAD` 与空 `git status --porcelain`。
- 生成公共参数不变：`llm` / `deterministic` / `zh` / `--no-cache` / `concurrency 1` / `max_output_tokens 16384` / `source_links none` / `timeout_ms 300000` / `strict_quality false` / 源码占比阈值 6000 bps；GLM 臂 `--reasoning-effort low`。
- Judge 不变：`deepseek-chat` @ `https://api.deepseek.com`（`DEEPSEEK_API_KEY`），rubric `--runs 1`、`excerpt_max_chars 600`、分数线 70.0；support 4 固定页；`margin_rubric_points = 5.0`、`margin_support_rate = 0.05`；`min_judged_rubric_pages` S=6/M=8、`min_judged_support_pages` S/M=3。

| 新 `run_id` / `label` | 生成 `--max-tokens` | `rubric_max_tokens` | `support_max_tokens` | `min_accepted_pages` |
|---|---:|---:|---:|---:|
| `retest021r2_s_deepseek_baseline` | 300,000 | 130,000 | 55,000 | 6 |
| `retest021r2_s_glm_low` | 300,000 | 130,000 | 55,000 | 6 |
| `retest021r2_m_deepseek_baseline` | 330,000 | 110,000 | 55,000 | 10 |
| `retest021r2_m_glm_low` | 330,000 | 110,000 | 55,000 | 10 |
| **合计** | **1,260,000** | **480,000** | **220,000** | 进程 cap 总和 **1,960,000 ≤ 2,000,000** |

同 tier 两臂三项 cap 完全相等（fairness 校验）；59 条硬门与三态退出码（0 全过 / 3 有 fail / 4 仅 unverified / 2 配置错）与首轮完全一致，不改任何阈值洗绿。

## 3. 执行隔离与离线预检命令

- 运行根目录 `D:/MoonBit/mw-retest-r2/runs`（全新目录，与首轮 `mw-retest-021/runs` 物理隔离；不在 checkout 内）；预编译 `mw.exe`/`eval.exe` 复制到 `D:/MoonBit/mw-retest-r2/bin/` 使用，避免后续 `0.2.2` 开发改源码/重编译污染本轮被测二进制。
- 执行严格串行：每步前按保守规则预检 `本轮已记账或已消耗的 gen+rubric+support debit + 本步进程 cap ≤ 2,000,000`，超额 exit 9 立即停止（进程内 `BudgetLedger`/`JudgeBudget` 另有自身 `--max-tokens` 硬顶与 `reserve/settle/release_unknown`）。不并发运行任何 `moon` 命令。
- 复测完成后离线汇总（永不 spawn 模型/网络）：
  `moon run scripts/retest_021.mbtx -- --summarize --prereg benchmarks/retest_021_r2_prereg.json --runs-root D:/MoonBit/mw-retest-r2/runs --ledger benchmarks/real_model_runs.jsonl --out D:/MoonBit/mw-retest-r2/final_summary`
- 推送与外部发布不在授权范围内：所有代码与文档只本地提交、不推送；CI 三平台离线 gate 硬门仍须推送后 CI 证据才能闭环。
