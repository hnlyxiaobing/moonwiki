# 0.2.1 S/M 第三轮真实模型复测预注册草稿（ADR-046/054 独立 ≤2M）

> 机器可读唯一事实源：`benchmarks/retest_021_r3_prereg.json`（`schema = "moonwiki-retest-prereg@1"`）。本文件仅为人工审阅说明；数值以 JSON 为准并由 `scripts/retest_021.mbtx`（`--prereg` 指定本文件）机械校验。
>
> **状态：待授权草稿。** 文件内 `authorization.status` 按契约保持 `unauthorized`（预注册文件自身永不授权）。**本轮尚未执行任何真实模型/联网调用，也未修改 ledger 或前两轮证据**；只有用户给出新的显式授权与预算确认后才可执行。前两轮（`retest021_*`、`retest021r2_*`）预注册、阈值、`benchmarks/real_model_runs.jsonl` 既有行与 `D:/MoonBit/mw-retest-r2/` 证据一律不改写；执行时 ledger 仅通过 `record_model_run.mbtx --append` 追加 4 行新 `label`。

## 1. 相对 R2 的变化边界（不改阈值）

只改以下项，其余矩阵、pin、页面清单、阈值、margin、生成参数逐字节继承 R2：

1. 4 个新 `run_id` = `label`：`retest021r3_s_deepseek_baseline`、`retest021r3_s_glm_low`、`retest021r3_m_deepseek_baseline`、`retest021r3_m_glm_low`；`judge.non_inferiority_pairs` 同步指向新 label。
2. **R2 结果与离线根因（ADR-054）**：R2 `--summarize` exit 3、58/59 硬门过，唯一失败 `session/S_support_non_inferiority`（S GLM `low` support 0.9191 vs 基线 1.0，margin 0.05；overview 0.75、packages/playground 0.9545）。离线复核 11 个 `partial` 断言：2 个为 IR `kind=inference`（a6/a18，support judge 不区分 kind）；≥6 个 `fact`（a3/a4/a5/a15/a16/a17）的引用行范围被 `excerpt_max_chars=600` 截断——例如 `module.ts#L1-L95` 全文 2837 字符仅前 ~21 行可见、`vitest.config.ts#L1-L91` 仅前 ~23 行、`release.ts#L401-L600` 仅前 ~22 行、`nuxt.spec.ts#L1-L61` 仅前 ~20 行，而生成证据块上限为 8000 字节；a2/a20 为引用文件未覆盖跨文件/`size-check` 断言。结论：judge 看到的证据与生成模型看到的证据窗口不一致，测量输入截断而非阈值问题。
3. **judge 输入修复（不改评分规则与阈值）**：`excerpt_max_chars` 600→8000（与 chunk 默认 8000 字节窗口对齐；离线核对 R2 全部 evidence span 最长 7741 字符、S 最长 6299 字符），`support-judge-v2` 将每个被引证据只列一次（断言按 `evidence_ids` 引用），输出 schema 与 `supported=1/partial=0.5/unsupported=0` 聚合规则不变；fingerprint 因 prompt version 变为 `support-judge-v2`，基线/挑战两臂同轮一致。`scripts/retest_021.mbtx` 仅把 `excerpt_max_chars` 校验从固定 600 放宽为已声明的 `[600,8000]`（新增 self-test 拒绝 <600 / >8000 并接受 8000；历史 R1/R2 值 600 仍通过）。
4. **预算 cap 重分配（硬顶仍 2,000,000，计划总和仍 1,960,000）**：用 R2 ledger judge 实际用量离线估算 full-excerpt + 去重后的 support 输入（按页 prompt 字符比例外推：S deepseek ~75.6k、S GLM ~66.6k、M deepseek ~74.3k、M GLM ~71.4k tokens）与 rubric 实际（36,500–46,066 tokens/run）：
   - `support_max_tokens` 55,000→**105,000**（每臂；4×105,000=420,000）；
   - `rubric_max_tokens` 130,000/110,000→**70,000**（每臂；4×70,000=280,000；R2 实测最大 46,066，留 ~52% 余量）；
   - 生成 `--max-tokens`（300,000/300,000/330,000/330,000 = 1,260,000）不变；合计仍 `1,960,000 ≤ 2,000,000`。同 tier 两臂三项 cap 完全相等（fairness 校验）。

| 新 `run_id` / `label` | 生成 `--max-tokens` | `rubric_max_tokens` | `support_max_tokens` | `min_accepted_pages` |
|---|---:|---:|---:|---:|
| `retest021r3_s_deepseek_baseline` | 300,000 | 70,000 | 105,000 | 6 |
| `retest021r3_s_glm_low` | 300,000 | 70,000 | 105,000 | 6 |
| `retest021r3_m_deepseek_baseline` | 330,000 | 70,000 | 105,000 | 10 |
| `retest021r3_m_glm_low` | 330,000 | 70,000 | 105,000 | 10 |
| **合计** | **1,260,000** | **280,000** | **420,000** | 进程 cap 总和 **1,960,000 ≤ 2,000,000** |

5. 其余不变：S `pinia@f2077c78fa8825cb8a6e2e433c25783aedb91395` / M `supabase-js@a8c8d664b73f70a3373d9245ad5fe953a3d31e04`；judge `deepseek-chat` @ `https://api.deepseek.com`（`DEEPSEEK_API_KEY`）、rubric `--runs 1`、分数线 70.0、`margin_rubric_points=5.0`、`margin_support_rate=0.05`；生成 `llm`/`deterministic`/`zh`/`--no-cache`/`concurrency 1`/`max_output_tokens 16384`/`source_links none`/`timeout_ms 300000`/`strict_quality false`/源码占比 6000 bps；GLM 臂 `--reasoning-effort low`。59 条硬门与三态退出码不变，不改任何阈值洗绿。
6. 相关离线变更（同批，非本轮真实运行）：ADR-053 增加 `.vue` SFC `<script>` 符号/import 子集（manifest/fake_git `.vue`→`vue`、`sg_language_family` 增 `vue`、掩码 template/style 保留原行号复用 JS/TS 提取；仅进 report/facts/覆盖统计，`eligible_code` 分母不变）；S `pinia` 离线 deterministic 实测 `graph_analyzed/eligible_code = 171/174 = 9827 bps`（`eligible_supported_code=172`，40 个 `.vue` 全部解析），M 仍 `376/394 = 9543 bps`。

## 2. 执行隔离与离线预检（尚未执行）

- 运行根目录建议 `D:/MoonBit/mw-retest-r3/runs`（全新目录，与 `mw-retest-021/`、`mw-retest-r2/` 隔离；不在 checkout 内）；使用本轮按上述改动编译的 `mw.exe`/`eval.exe` 副本到仓库外固定路径，避免后续开发污染被测二进制。
- 预注册草稿已通过离线预检（`--preflight`，exit 0、`executes_model_or_network=false`）：`prereg_and_manifest_valid=true`、S/M checkout 精确 commit 且工作树干净、`mw` 存在、环境变量存在性布尔检查、ledger JSONL 可解析。**预检不代表执行授权。**
- 执行前仍需新预注册指纹与用户显式授权确认；执行严格串行并在每步前按 `本轮已记账/已消耗 gen+rubric+support debit + 本步进程 cap ≤ 2,000,000` 预检（超额 exit 9 立即停止；进程内 `BudgetLedger`/`JudgeBudget` 另有 `--max-tokens` 硬顶与 `reserve/settle/release_unknown`）。
- 复测完成后离线汇总（永不 spawn 模型/网络）：
  `moon run scripts/retest_021.mbtx -- --summarize --prereg benchmarks/retest_021_r3_prereg.json --runs-root D:/MoonBit/mw-retest-r3/runs --ledger benchmarks/real_model_runs.jsonl --out D:/MoonBit/mw-retest-r3/final_summary`
- 推送、打 tag、Release 与外部发布不在本轮授权范围。
