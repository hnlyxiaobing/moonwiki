# 0.2.1 S/M 第四轮真实模型复测预注册（ADR-046/054/059 独立 ≤2M，后续 5M 授权支出）

> 机器可读唯一事实源：`benchmarks/retest_021_r4_prereg.json`（`schema = "moonwiki-retest-prereg@1"`）。本文件仅为人工审阅说明；数值以 JSON 为准并由 `scripts/retest_021.mbtx`（`--prereg` 指定本文件）机械校验。
>
> **状态：待执行预注册。** 文件内 `authorization.status` 按契约保持 `unauthorized`（预注册文件自身永不授权）。本轮由用户后续 5M 授权额度支出（硬顶 2,000,000 ≤ 5,000,000，含 judge 与 unknown 预留）；R3（`retest021r3_*`）预注册、阈值、`benchmarks/real_model_runs.jsonl` 第 80–83 行与 `D:/MoonBit/mw-retest-r3/` 证据一律不改写；执行时 ledger 仅通过 `record_model_run.mbtx --append` 追加 4 行新 `label`。

## 1. 相对 R3 的变化边界（不改阈值）

1. 4 个新 `run_id` = `label`：`retest021r4_s_deepseek_baseline`、`retest021r4_s_glm_low`、`retest021r4_m_deepseek_baseline`、`retest021r4_m_glm_low`；`judge.non_inferiority_pairs` 同步指向新 label。
2. **R3 结果与离线根因（ADR-059）**：R3 `--summarize` exit 3、**58/59 硬门过**，唯一失败 `retest021r3_s_glm_low/accepted_pages_and_failed_pages`（accepted=9≥6 但 `packages/size-check` failed_pages=1）。离线定位：该页 attempt1 为 `invalid-references`（触发定向修复），attempt2 为 `malformed-json`，因 `repair_retried` 单次上限在仍有第 3 回合可用时扣留（两次均 finish=stop，输出 2398/2820 tokens ≪ 16384，非截断/预算/配置问题）。其余硬门全过（S rubric 77.2222 vs 79.0、S support 0.9481 vs 0.9810、M rubric 75.6818 vs 73.6364、M support 1.0 vs 0.98798，support-judge-v2 修复生效；S/M coverage 9885/9543 bps、`cost_capped=false`）。
3. **代码修复（不改预注册阈值）**：每页 3 回合内最多两次定向修正（原为一次）；`invalid-references` 修正指令补严格单 JSON 要求；最终 `malformed-json` 扣留也记录内容无关诊断。`src/app/usecases/repair_budget_test.mbt` 先失败后通过；`publish_gate_test.mbt` 中三个始终失败页的调用次数期望按 ADR-059 同步（2→3 次，等价更强）；受控基线升至 product-spec v1.22 / system-architecture v2.22。
4. **其余不变**：S `pinia@f2077c78fa8825cb8a6e2e433c25783aedb91395` / M `supabase-js@a8c8d664b73f70a3373d9245ad5fe953a3d31e04`；judge `deepseek-chat` @ `https://api.deepseek.com`（`DEEPSEEK_API_KEY`）、rubric `--runs 1`、分数线 70.0、`margin_rubric_points=5.0`、`margin_support_rate=0.05`、`excerpt_max_chars=8000`、`support-judge-v2`；生成 `llm`/`deterministic`/`zh`/`--no-cache`/`concurrency 1`/`max_output_tokens 16384`/`source_links none`/`timeout_ms 300000`/`strict_quality false`/源码占比 6000 bps；GLM 臂 `--reasoning-effort low`。59 条硬门与三态退出码不变。
5. **预算 cap**：生成 300,000/300,000/330,000/330,000 = 1,260,000；rubric 4×70,000 = 280,000；support 4×105,000 = 420,000；计划总和 1,960,000 ≤ 硬顶 2,000,000 ≤ 后续 5M 授权。

## 2. 执行隔离与离线预检

- 运行根目录 `D:/MoonBit/mw-retest-r4/runs`（全新目录，与 `mw-retest-021/`、`mw-retest-r2/`、`mw-retest-r3/` 隔离）；使用本轮按 ADR-059 修复后代码构建的 `mw.exe`/`eval.exe` 副本到仓库外固定路径（`D:/MoonBit/mw-retest-r4/bin/`）。
- 预检：`moon run scripts/retest_021.mbtx -- --preflight --prereg benchmarks/retest_021_r4_prereg.json --runs-root D:/MoonBit/mw-retest-r4/runs --s-dir D:/MoonBit/mw-retest-021/repos/pinia --m-dir D:/MoonBit/mw-retest-021/repos/supabase-js --mw D:/MoonBit/mw-retest-r4/bin/mw.exe --ledger benchmarks/real_model_runs.jsonl`。
- 汇总：`moon run scripts/retest_021.mbtx -- --summarize --prereg benchmarks/retest_021_r4_prereg.json --runs-root D:/MoonBit/mw-retest-r4/runs --ledger benchmarks/real_model_runs.jsonl --out D:/MoonBit/mw-retest-r4/final_summary`（exit 0 才全过）。
