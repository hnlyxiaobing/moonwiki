# 0.2.1 S/M 真实模型复测预注册（ADR-046 首轮 ≤2M）

> 机器可读唯一事实源：`benchmarks/retest_021_prereg.json`（`schema = "moonwiki-retest-prereg@1"`）。本文件只是其人工审阅说明；数值以 JSON 为准并由 `scripts/retest_021.mbtx` 机械校验。
>
> **授权状态：`unauthorized`。** 本预注册本身不授予模型、judge 或网络权限；≤200k 探针已用 91,157 / 200,000，剩余 108,843 tokens **不是新授权**。D2=A：当前不执行任何真实模型/judge 调用。受控基线保持 `product-spec v1.18` / `system-architecture v2.18` 不变（本规格实现 ADR-046 既有硬门槛规则，不改规范条款）。

## 1. 固定矩阵与检出约束

- 检出：`allow_implicit_clone = false`；只用本地已 pin 且工作树干净的 checkout（`git rev-parse HEAD` 精确等于 pin，`git status --porcelain` 为空）；commit 与 `scripts/testdata/l4_benchmark/manifest.json` 的 `size-s`/`size-m` 机械一致。
  - S `vuejs/pinia` @ `f2077c78fa8825cb8a6e2e433c25783aedb91395`；M `supabase/supabase-js` @ `a8c8d664b73f70a3373d9245ad5fe953a3d31e04`。
- 生成公共参数（写入预注册并硬校验）：`--generator llm --planning deterministic --lang zh --no-cache --concurrency 1 --max-output-tokens 16384 --source-links none --timeout-ms 300000 --output-format json`（`strict_quality = false`，最低源码引用阈值默认 6000 bps 不可下调）。
  - 输出目录固定 `<runs-root>/<run_id>/wiki`（绝对路径），使 `<runs-root>/<run_id>/.moonwiki/state.json` 落在运行目录内，与 `record_model_run.mbtx` 期望布局一致。
- 两臂对比（同一 tier 内 `--max-tokens` 上限相同）：

| `run_id` / ledger `label` | tier | arm | model | base_url | token_env（仅名称） | `--max-tokens` | 附加 flag | `min_accepted_pages`（=L4 `pages_min`） |
|---|---|---|---|---|---|---|---|---|
| `retest021_s_deepseek_baseline` | S | `deepseek_baseline` | `deepseek-chat` | `https://api.deepseek.com` | `DEEPSEEK_API_KEY` | 300,000 | 无 | 6 |
| `retest021_s_glm_low` | S | `glm_low` | `glm-5.3-flash` | `https://ark.cn-beijing.volces.com/api/coding/v3` | `ARK_API_KEY` | 300,000 | `--reasoning-effort low` | 6 |
| `retest021_m_deepseek_baseline` | M | `deepseek_baseline` | `deepseek-chat` | `https://api.deepseek.com` | `DEEPSEEK_API_KEY` | 330,000 | 无 | 10 |
| `retest021_m_glm_low` | M | `glm_low` | `glm-5.3-flash` | `https://ark.cn-beijing.volces.com/api/coding/v3` | `ARK_API_KEY` | 330,000 | `--reasoning-effort low` | 10 |

- **基线说明**：ledger 中 Phase 2 S/M 行均为 `glm-5.3-flash`、concurrency 4，**不存在 `deepseek-chat` 的 S/M 基线行**。因此 `deepseek-chat` S/M 基线在本轮内新鲜实测，禁止拿 Phase 2 数字冒充。

## 2. Judge 与预算拆分（总和 1,960,000 ≤ 2,000,000）

- Judge 统一：`deepseek-chat` / `openai-compatible` / `https://api.deepseek.com` / `token_env=DEEPSEEK_API_KEY` / `timeout_ms=300000`；rubric `--runs 1`，support 每页 1 次调用。
- 夹具导出：`export_l3_fixture.mbtx` 传入预注册固定的 `rubric_pages`（S 14 个候选、M 11 个候选 page_id）与 `support_pages`（每 repo 固定 4 个、均含于 rubric 候选），`--excerpt-max-chars 600` 限制单条证据摘录长度以约束 prompt 与最坏 reserve。固定候选页集合对两臂一致；导出脚本自动取与各臂 accepted 页面的交集。
- Judge 预算从 2026-12-24 起由 `src/eval --live` 新增的 `JudgeBudget` 硬约束：CLI 强制 `--max-tokens > 0`；每次调用先 `BudgetLedger.reserve` 最坏预算（`prompt_chars/4 + 64 + 2048`），成功 `settle` 真实 usage、失败 `release_unknown`，且 pre-check 将 `unknown_reserved_tokens` 计入硬顶，超限返回 `budget_exceeded`（进程非零退出）。

| 预算项 | 单项硬顶（`--max-tokens`） | 数量 | 小计 |
|---|---|---|---|
| S 生成（两臂） | 300,000 | 2 | 600,000 |
| M 生成（两臂） | 330,000 | 2 | 660,000 |
| S rubric judge（两臂） | 130,000 | 2 | 260,000 |
| M rubric judge（两臂） | 110,000 | 2 | 220,000 |
| support judge（四臂） | 55,000 | 4 | 220,000 |
| **各进程硬顶之和** | | | **1,960,000**（会话硬顶 2,000,000，留 40,000 余量） |

## 3. 发布硬门禁（`pass` / `fail` / `unverified` 三态）

硬门禁缺失证据一律判 `unverified`（绝不当 `pass`）：有任一 `fail` 退出码 3；无 `fail` 但有 `unverified` 退出码 4；全部 `pass` 才退出 0。参数/预注册校验失败退出码 2。

1. **Ledger 与运行**：每个预注册 `label` 在 ledger 中**恰好 1 行**（0 行 `unverified`，>1 行 `fail`）；`run.exit_status == 0`；`run.cost_capped == false`（T1 规划收缩目标）；`run.accepted_pages >= min_accepted_pages` 且 `run.failed_pages == 0`。
2. **配置与预算一致**：`configuration.max_tokens_cap == run.max_tokens`；`committed_tokens + unknown_reserved_tokens <= max_tokens`；`cache == "disabled"`、`concurrency == 1`、`planning == "deterministic"`、`model/provider/base_url` 匹配 arm、`max_output_tokens_requested == 16384`、`source_links == "none"`、`min_source_citation_ratio_bps >= 6000`、`generation.generator == "llm"`。
3. **校验与引用**：`plain_validate_exit == 0`；`valid_citation_rate_bps == 10000` 且 `citation_quality.gate.passed == true`（T3）。
4. **ADR-050 页级 `attempt` 单调**：`attempts` 非空；`cache == "hit"` 项必须 `attempt == 0`；每个 `page` 的非缓存 `attempt` 排序后严格等于 `1,2,…,k`（拒绝 Phase 2 中 compact 重试重复 `attempt=1` 的旧缺陷）。
5. **T4 覆盖分母**：`wiki/coverage.json` 存在且满足 `0 <= eligible_supported_code <= eligible_code <= eligible`；`graph_analyzed_code_ratio_bps == floor(graph_analyzed * 10000 / eligible_code)`（`eligible_code == 0` 时为 0）；`wiki/report.json` 文本不含 `"eligible_code"`，且其 `coverage.graph_analyzed`、`coverage.graph_analyzed_ratio_bps` 与 `coverage.json` 一致。
6. **真实 Judge 测量有效性**（不采用校准 `passed` / `matches_expected` 标志）：
   - `judge/rubric.json` 与 `judge/rubric.exit_code`（内容 0）存在；JSON `kind == "rubric_judge"`、`status == "measured_live"`、`judge_model` 匹配、`runs == 1`、`aggregate_score` 非空、`unscored_pages == 0`、`page_count >= min_judged_rubric_pages`、`judge_usage` 输入+输出 ≤ `rubric_max_tokens`，且 `aggregate_score >= judge.rubric_score_min`（70.0，来自 L4 `rubric_score_bps_min`）。
   - `judge/support.json`（NDJSON，每行一页报告）与 `support.exit_code`（0）存在；有效行数 `>= min_judged_support_pages`；每行 `kind == "assertion_support"`、`status == "measured_live"`、`judge_model` 匹配、`unscored == 0`、`support_rate` 非空；汇总 `judge_usage` ≤ `support_max_tokens`；run 级支持率按 `sum(supported + 0.5*partial) / sum(judged)` 聚合。
   - 同一 judge 类型全部 4 个运行的 `judge_fingerprint` 完全相同（防两臂间 judge 配置漂移）。
7. **会话总 token 硬顶**：4 个生成运行的 `committed_tokens + unknown_reserved_tokens` 之和 + 全部 rubric/support 实测 judge tokens 之和 ≤ `2,000,000`（任一运行缺账则 `unverified`）。
8. **非劣对照**（GLM `low` vs 同 repo `deepseek-chat` 基线）：
   - rubric：`aggregate_score(glm_low) >= aggregate_score(deepseek_baseline) - 5.0`（S、M 各一）。
   - support：run 级支持率 `glm_low >= deepseek_baseline - 0.05`（S、M 各一）。

## 4. 仅观察 / 拉伸指标（不影响 `all_hard_gates_passed` 与退出码）

- 墙钟目标：S ≤ 120,000 ms、M ≤ 600,000 ms（`performance.total_elapsed_ms` 对比 L4 目标）。
- `strict_validate_exit == 0`。
- `graph_analyzed_code_ratio_bps >= 9000`（TS S/M 符号子集下的 ≥90% 拉伸目标）。
- 旧口径 `report.coverage.analyzed_ratio_bps`（仅报告原值）、`attempts[].reasoning_tokens` 汇总（非哈希诊断，不进 `settle`）。
- 成本 USD：恒为 `null` / `unverified`（`pricing.toml` 为空模板，绝不估算或编造价格）。

## 5. 明确 `unverified` 项

完整字符串清单见 JSON `unverified` 字段，涵盖：本轮 T1–T4/ADR-050 真实收益在授权复测通过前全部 `unverified`；L etcd @ `f85a0b35`（22.35 万 Go / 26.32 万行 ≠ 规格约 50 万行）与 ~5M 完整 S/M/L 阶段（Phase 2 L `--max-pages 25` 无 `--allow-partial` exit 4）；rubric `--runs 1` 单样本方差与 G-MODEL 统计；人工盲评 / repowiki 人工对照 / AC-2 / AC-10 / macOS arm64 人工复核；USD 成本、GLM low 真实延迟收益与外网故障/取消边界。

## 6. 离线工具用法（永不自动执行真实模型命令）

```text
moon run scripts/retest_021.mbtx -- --self-test
moon run scripts/retest_021.mbtx -- --plan [--prereg benchmarks/retest_021_prereg.json] [--out <dir>]
moon run scripts/retest_021.mbtx -- --preflight --s-dir <pinia-checkout> --m-dir <supabase-checkout> --runs-root <abs-dir> [--mw <mw-binary>] [--ledger <ledger.jsonl>]
moon run scripts/retest_021.mbtx -- --summarize --runs-root <dir> [--prereg ...] [--ledger benchmarks/real_model_runs.jsonl] [--out <dir>]
```

- `--plan`：离线校验预注册与 L4 manifest 一致性，输出确定性 `plan_manifest.json`（无时间戳）和仅供人工在未来授权后审阅执行的 `operator_commands.sh` 模板（含环境变量存在性预检、仅环境变量名、退出码 sidecar、`record_model_run.mbtx --append` 追加记录）。`retest_021.mbtx` 自身任何模式都不 spawn `mw`、`src/eval` 或 git 网络操作。
- `--preflight`：纯离线检查预注册、pin commit 与工作树干净、二进制存在、所需环境变量**已设置**（只查布尔存在性，绝不读取/打印值）、ledger 可逐行解析、`runs-root` 为绝对路径且不在 checkout 内。
- `--summarize`：纯离线汇总，写确定性 `summary.json` / `summary.md`，绝不修改 ledger。
