# MoonWiki 项目状态（2026-12-24）

## 1. 快照

- 版本 `0.2.0` 于 2026-12-23 发布 mooncakes（`moon install hnlyxiaobing/moonwiki/src/mw@0.2.0` 已验证）与 GitHub Release（tag `v0.2.0`，release.yml run 51482126419，三平台归档 SHA256 见该 Release `checksums.txt`）；上一版 `0.1.9`（2026-12-21，run 50858414020）。
- ADR-032～040 已随 `v0.2.0` 发布。2026-12-24 阶段 0 落地 ADR-041～046（用户裁决 D1=B、其余按推荐），随后 T1–T5（ADR-047～049）与 compact 两项治理（ADR-050）离线落地，受控基线由 `v1.16`/`v2.16` 升至 `product-spec v1.18`/`system-architecture v2.18`（详见 §2/§7）。默认 `llm`/协议 token/state v1/`api:spi@v2`/默认串行与 G-MODEL=1 不变；`user_config` 仍六 `model.*` 键。T1–T5、卫生清理、ADR-050 与 D1 离线准备已分本地提交落 main（未推送）。
- 门禁历史（外部 TEMP）：2026-12-23 发布前与 2026-12-24 ADR-041～046、T1–T5、ADR-050 各轮 `gate.mbtx` 均 PASS（覆盖率棘轮默认 SKIP），`moon test` **2143 → 2211 → 2215 passed / 0 failed**（2211 将原“Go 不支持”断言改为更强 Go 正向断言并保留 python/c 负例，未删测/放宽；2215 为 ADR-050 +4 回归）；依赖审计均 25 packages/0 violations。自仓默认 auto dry-run exit 0、eligible=697、plan_total=26、plan_included=18、scope_contracted=true、listed 8、package_visibility 100%。
- 当前 D1 批次离线验证（2026-12-24，外部 TEMP）：`moon run scripts/gate.mbtx` **PASS**（含新增 `retest 0.2.1 self-test` 步骤，覆盖率棘轮默认 SKIP），`moon test` **2222 passed / 0 failed**，依赖审计 25 packages/0 violations 及自测 PASS，`retest_021.mbtx --self-test` **77 checks PASS**，生成的 `operator_commands.sh` 过 `bash -n`；全部零模型/零外网。

## 2. 已实现

- **协议/引用**：唯一 PageJson（`page-json@1+citation-render@1+structure@2`，markdown exit 2），严格解析+字段表单一真源，渲染审计 4 code 接入生成/validate，源码占比 60%，硬门禁/完整性分级（ADR-022），compact 下限统一（ADR-027），旧协议 state 自动重生成或人工 `--force` 门。
- **页面/规划**：13 DocKind；C1+C2 系统图（Architecture 缺图硬阻断）；厚包拆页；`index/other-modules`+`listed`；`--scope changed`；非 Git 快照；结构化摘要；`--planning llm`+plan.json 复用；`--generator llm|hybrid|deterministic`（槽位/回退/自动降级，deterministic 零模型）。
- **校验/安全/状态**：证据白名单+写前校验+审计、`citation_policy`+`--source-base`、人工修改保留/`--force`、清单 caps（`.qoder` 跳过+根 exclude）、模型缓存+确定性缓存（OS 目录、owner-only、损坏 miss、`--no-cache`）、逐次 reserve/settle 与 unknown、ledger v1/v2/v3。
- **性能/检索/发布**：G-BULK（400 混合文件 index rebuild 79–81s→0.9–1.1s）、G-HANDOFF/Q1；预构建 BM25+CJK 与 `hit_details`；符号图（MoonBit/JS/TS/Go）进 report；状态行/NDJSON；`pages.manual_edit_preserved`；release build/verify/checksums/all。
- **可靠性与预算（ADR-037）**：HTTP 连接/TLS 15s 与响应 300s 分层 deadline、可信 `model.response_timeout_ms`、模型画像与超时告警、本地 deadline 超时不原样重试、连续 3 次同类失败运行级熔断、attempt 请求级 prompt 预留与 output 超发 warning（实现细节见 `wiki-generation-design.md`）。
- **模型页并发（ADR-029/038/039）**：`--concurrency` 默认 1 串行，`2..4`（夹到 4、仅 llm）走 `mw __worker` 原生多进程，父进程掌计划/DAG/预算/事件/state/发布权威并确定性归并，失败/取消/缺响应记 `unknown_*`；离线等价/失败记账测试、Windows mock 回归与单样本真实对照已过，默认不切并发。
- **0.2.1 T1–T5 离线质量收敛（已实现，ADR-047/048）**：T1 `estimate_bounded_page_tokens`（48k/40k 字符夹紧，子页 `split_child_scope_bytes`）；T2 `OpenAiConfig` 推理 builder、`--reasoning-effort`/`with_reasoning_effort`（仅 OpenAI 兼容）、`glm-5.3-flash` 默认 `low`（latency `unverified`），`ReasoningTracker`+worker `@1` additive `reasoning_tokens`/`elapsed_ms` 进 KV/ledger 与非哈希 `reasoning_diagnostics`（不进 `settle`），缓存键 `moonwiki-model-cache-key@2`；T3 渲染前白名单裸引用归一化（审计不放宽）+`ensure_source_code_diversity`；T4 `.go`→`go`、Go 符号子集、`coverage.json/md` 代码三分母（非哈希）；T5 worker `elapsed_ms` 修复与 `local_acceptance_check.mbtx`；`api:spi@v2` 冻结、`api:session@v2` 仅 additive（参数见 `wiki-generation-design.md`）。
- **compact 同预算盲重试治理与页级 `attempt` 单调（已实现，ADR-050）**：Length 按末次 `reasoning_tokens`（`rt`）三分流——`rt>0` 且 ≥预算 50% 有裕度升预算一次、无裕度至多一次推理指导（不切 compact 下限/不发 `shorten prose`），再截断扣留 `truncated-output`；`rt`<50%（含 0）或预算已 compact 允许一次定向 compact；`rt` 未上报且满完整预算无升级裕度禁同预算盲 compact、记 warning 扣留；真实调用 `attempt` 跨回合与轮内重试从 1 单调递增，cache hit=0 不耗计数。

## 3. 质量优化批次

2026-12 历史质量优化批次已收口并随 0.1.9 发布；过程见 Git 历史与 `decisions.md`。

## 4. 已验证证据

- 离线证据（2026-12-23 及更早）：gate PASS（2143 tests），含 ADR-037/038/039 超时熔断/并发等价/worker unknown 记账/CLI clamp/凭据边界/process batch 回归；citation_acceptance（app 11+cli 9）逐字节与 4 类审计负例、validate/strict exit 6、旧协议/`--force` 门、`generator_compat_test.mbt`、L4 阈值均过；`validate`/`search`/`index rebuild` 统一 `repository.exclude`（修自仓 exit 4），增 `graph_analyzed*`，3,005 文件非 Git 目录脚本通过（`performance_baseline.md`），loopback Git Basic clone+askpass、故障/缓存/崩溃恢复 12 cases、Q1/大页面审计复测（≈35.2×；284.69/464.89ms；≈10.4MiB）均过。
- Windows 实机（2026-12-22，本地 loopback mock 无外网）：真实 `mw.exe` 父进程 + 真实 `mw __worker` 子进程跑 `--concurrency 1/2/4`；mock 观察到 HTTP 在途峰值 1/2/3，继承 `MOCK_TOKEN` 的 Bearer 头到达，三组 report/state/wiki 字节一致；发现并修复 `run_process_batch` slot 使用 `no_wait=true` 导致组提前取消任务返回 `WorkerCancelled` 的缺陷，新增 `process_wbtest.mbt` 回归；脚本 `scripts/worker_windows_regression.mbtx`。
- 真实模型（授权，有限样本非统计）：DeepSeek `deepseek-chat` 3 包夹具 ADR-024 后 en/zh 各 3 accepted/0 failed，zh compact `contract_too_short` 已由 ADR-027 统一。Ark `doubao-seed-2.1-pro` 观测长页 ~300s `fatal_protocol` 断连与 `output_tokens` 超请求上限。ADR-039 授权 `glm-5.3-flash`（Ark openai-compatible，三包 en，`--no-cache`）：8192 探索 c1 2/4 accepted 84,372 tokens（1,007.5s）、c2 exit 7 耗 86,228 tokens（events 合计披露）；16384 清洁系列 c1 3/4 accepted 85,601 tokens/1,066.9s（alpha truncated）、c2 4/4 72,763/743.7s、c4 4/4 74,910/580.2s（墙钟较 c1 -30.3%/-45.6%，单样本）；当时会话 403,874/500,000 tokens，4 条入 ledger。均只追加真实 ledger（不记凭据、不改历史行）；`deepseek-v4.1-flash-1214` 未发真实请求。
- ADR-035 预注册评测：消耗 378,509/1,600,000 tokens；模型 24/48 次、deterministic 12/24、墙钟 ~107.5/360 min；strict 新增阻断、partial 33.3%、slot_fallback 82.1%、有效页 28<32 等门槛失败/未验证→不切换 `llm`；非授权 CLI 冒烟事故记 ledger 第 16 条（非评测样本）。

- Phase 2 真实模型（2026-12-23，授权，5M cap 内累计 4,136,628 tokens 含失败/judge，成本 `unverified`）：S pinia/M supabase-js/L etcd@f85a0b35 与 L3 judge（deepseek-chat，rubric 78.75/74.17/76.59、n=3 方差 0、assertion support 0.971–1.0、未人工抽样）；AC-1 click 部分通过（2 accepted，overview 被 `citation_id_leaked` 扣留，validate plain/strict exit 0）；AC-4 无变化 0 调用/人工修改保留/1% 变更 11.9s；G-MODEL click c1/c2/c4（deepseek ~1.21×，GLM 高方差+truncated）。未达：墙钟 619.5/1677.4/3977.6s、M 9/L 11 页、M strict exit 6（ratio 4975bps）、analyzed/eligible 27.84%/19.52%/9.34%（L Go 符号图 0）、L exit 4（max-pages 收缩）；已修 scope manifest `tests` 同 selected/excluded 缺陷（api/session 106/106）；ledger 至 70 条。详见 `docs/v0.1-acceptance-matrix.md` §6。
- GLM-5.3-Flash ≤200k 探针（2026-12-24，授权 Ark openai-compatible，wire 探针 + 本地三包 TS 合成夹具 `mw generate --concurrency 1 --max-tokens 135000 --max-output-tokens 16384`）：会话 **91,157/200,000 tokens**（wire 48,314 + `mw` 42,843；ledger 第 71 条含 `budget_session`），成本 `unverified`。取证：`completion_tokens_details.reasoning_tokens` 稳定返回；不设 `reasoning_effort` 时默认推理吞预算（wire `max_tokens=4096` reasoning 3,773/4,096=92%，`finish=length` 截断无效 JSON；端到端首轮 16,384/16,384 `length`），compact 同预算盲重试 `finish=stop` 16,101 却 `contract_too_short` 被 advisory 接受且两次 attempt 事件均标 `attempt=1`（当时两项缺陷后由 ADR-050 离线修复，探针数据不改写）；`minimal`/`low`/`none` 均 HTTP 200、reasoning 降至 1 token、产 ~5K 字符合法 JSON（~40–42s）；`thinking.type=disabled` HTTP 400 不支持。离线 `mw validate <source>` plain exit 0、`--strict` exit 6（`contract_too_short` 等 advisory）。

- 0.2.1 loopback 验收（2026-12-24，零外网，`local_acceptance_check.mbtx` 跑真实 `mw.exe`，`mode=loopback-mock`/`real_model_evidence=false`/未写真实 ledger；RSS 仅 `mw` 主进程）：`all_passed=true`（4 包×50 `.mbt`=200 文件）。基线 exit 0（5 页 accepted、HTTP 5、897ms、15 MiB）；无变化 update exit 0（0 调用、617ms、13 MiB）；人工修改保留 exit 0（marker+`pending_regeneration=true`+warning、0 调用、14 MiB）；源码 1%/5%/20%（2/10/40 文件）均 exit 0（HTTP 3/5/5、750/886/905ms 均 <120s、15 MiB）；单次 429 exit 0（HTTP 6、`partial=false`、1467ms）；持续 500 exit 4（9×500、`report_partial=true`/`clean_full_success=false`、5510ms）；非白名单泄漏 exit 7（`invalid-references`、5 `page.failed`、0 泄漏文件、727ms）。**边界**：mock 闭环证据，不外推真实 AC-4 墙钟/外网收敛。
- BM25 qrels 基线（2026-12-24，离线零模型，ADR-044/049）：60 查询（6 类各 10，目标来自定义行/字面量/实现锚点且被索引块覆盖，非结果反推），索引 1710 块、`content_digest=fnv1a32:5ed9cf6e` 匹配。overall R@1/5/10=**31.67%/58.33%/65.00%**、MRR@10=**43.03%**、SpanHit@5/10=**46.67%/56.67%**；en NL R@1/R@10=80%/90%、zh 全 0%、concept/symbol R@10=100%/100%、path R@1/R@10=0%/20%（全量分类表见 `benchmarks/bm25_qrels.md`，原始数据 `bm25_qrels.json`/`bm25_qrels_results.json`；复现 `moon run src/eval -- --mode bm25-qrels`）。

## 5. 已知限制（对外不得越过）

- 厚包阈值未配置化/按一级子目录非符号簇；根清单仓库无独立 Architecture 页；other-modules 超页数会省略告警；符号图为 MoonBit/JS/TS/Go 子集（Python/Java 未实现）且只进报告与覆盖统计。
- 审计校验 id/路径/内容指纹/label/anchor，不逐字复核行区间；不单独强制页首/节末来源；remote 需显式 base；旧扁平布局只告警不迁移；非 Git 无 revision；本地 Git 忽略 revision 选择器。
- 源码占比/完整性默认 advisory；真实通过率/行号准确率/成本延迟不足以宣称达标；`validate`/`search`/`index rebuild` 已应用 `repository.exclude`；≥90% 目标分母已改挂 `graph_analyzed/eligible_code` 并落地 `coverage.json/md` 三字段（`graph_analyzed_ratio_bps` 分母仍全 `eligible`，`report.json` coverage 与 `report_hash` 不含新分母，`analyzed` 原义不变），但真实仓库 ≥90% 未复测达标。
- G-MODEL 默认仍 `--concurrency 1`（多模型/多仓/外网故障等未验证项见 §6）：planner 已改 `estimate_bounded_page_tokens`（真实消除 `cost_capped` 误收缩待复测），attempt 预留仍为请求级估算；per-run ledger 不跨 update 累计；`reasoning_effort` 仅 OpenAI 兼容发送；compact 同预算盲重试治理与 `attempt` 单调编号已由 ADR-050 离线修复（真实模型收益仍 `unverified`）；`glm-5.3-flash` 默认 `low` 仅经 wire 探针验证（reasoning 降至 1 token），端到端通过率/质量/成本收益仍 `unverified`。
- `report.generated_at` 占位/phases=0 为契约保留（ledger `elapsed_ms` 缺陷已离线修：worker 实测回传、记录器非负 KV 优先/`remove_and_get` 兜底、缓存命中与 `attempt=0` 记 null，历史行不改写，真实复测待授权）；`scope.json.scores` 为代理非六因子；`vectors.bin`（原规划名 `vectors.sqlite`）/向量与 embedding 缓存/mkdocs.yml/槽位级缓存/跨 update 预算/逐页渐进发布/`--improve` 未实现；v0.2 VS Code/`--embed`、v0.3 MCP 未实现（Bedrock 暂缓）。

## 6. unverified

- 真实模型多仓/重复样本统计、成本（无价格表）、人工抽样/盲评与人工一致性；ADR-022 恢复率/compact 分布/额外成本/上游 400；repowiki 同口径对比、逐槽位真实 ROI、真实计费与 unknown；Phase 2 单样本结果见 §4，覆盖率/墙钟等严格目标未达项保持失败记录。
- remote 链接端到端+validate 复跑；旧 token 真实升级；3000+ 索引重建/预构建搜索单次已由离线脚本覆盖（3,005 文件），Q1 收益未测；审计大页面内存。
- G-MODEL 多模型/多仓/重复样本与更高并发、真实外网故障账本与发布收敛/长期吞吐、CI 三平台实机外部故障、跨 update 预算/真实 unknown 账单、模型缓存命中率/ACL/损坏恢复、kill/断电/磁盘满、企业代理+CA 真实网络、macOS arm64 人工复核、复杂符号语法与大型 JS/TS 覆盖、CJK 相关性、ADR-037 真实超时/熔断收益与 `deepseek-v4.1-flash-1214` 表现；以及 `glm-5.3-flash` `low` 端到端质量/成本收益、T1 有界估算对 S/M/L `cost_capped` 改善、T3 对真实 `citation_id_leaked` 扣留率改善、Go/`eligible_code` 在真实大 Go 仓 ≥90% 达成、修复后 `elapsed_ms`/`reasoning_tokens` 在真实 worker 并发/故障下表现；中文自然语言→代码检索相关性（zh R@10=0%，未分离纯跨语种语义缺口与中文文档词元竞争）。
- ADR-023 编辑规划质量/成本/默认价值；ADR-033 混合/确定性真实收益与自动降级阈值；ADR-035 人工盲评/语义断言/ROI/价格/墙钟。

## 7. 下一步

1. **`0.2.1` 生成质量收敛（ADR-041～050，离线实现已齐未发布）**：T1–T5、ADR-050、T4 测试接缝补齐（`FakeGitAccess.fake_language` 对齐 `.go`→`go`、Go 正向 facts 与代码分母 L1 测试）及 `src/eval --live` judge `JudgeBudget`/`--max-tokens` 硬顶均已离线落地，默认 `llm`/协议/state/`api:spi@v2`/串行不变。**剩余未做**：T1–T4/ADR-050 真实模型收益验证（依赖第 2 项授权，≤2M 未授权）。
2. **分步真实模型复测（ADR-046）**：①≤200k 探针**已完成**（91,157/200,000，剩余 108,843 非新授权，见 §4）。②首轮 ≤2M 离线准备**已交付未执行**：预注册 `benchmarks/retest_021_prereg.json`（+`.md`，`unauthorized`）固定 S/M `deepseek-chat` 基线（ledger 无旧 S/M 基线须新鲜实测）vs GLM `low`、pin commit、`deepseek-chat --runs 1` judge 与硬顶（生成 1,260,000+judge 700,000=1,960,000 ≤2,000,000，余量 40,000）；`scripts/retest_021.mbtx` 离线 `--plan`/`--preflight`/`--summarize`（三态 exit 0/3/4，observational 分离）+`--self-test`（入门禁）。真实运行**仍须显式授权**（强制 `--max-tokens`、`record_model_run.mbtx --append` 不记凭据），有效后再申请约 5M S/M/L。成本 `unverified`（`pricing.toml` 空模板）；`--runs 1` 方差与 L 边界（见 §4/预注册 `unverified`）未验证。
3. **`--embed` 基线（ADR-044/049）**：指标库/60 查询/`bm25-qrels` 已交付（数值与复现见 §4）。**裁决 No-Go**：en NL/concept/symbol R@10 90%/100%/100% 无普遍语义短板；zh R@10=0% 与 path R@1=0% 主因非语义（CJK 词元被中文文档垄断而代码用英文标识符；path 切出 `src`/`mbt` 高 df 词元且无路径加权），且样本小/关键词重叠未隔离纯语义缺口。`vectors.bin` 仅预案、`user_config` 仍六 `model.*` 键、不加 `embedding.*`、不发真实 embedding。**复评**：先确定性路径加权+代码域过滤复跑，再补零关键词重叠纯释义子集；仍证短板才按 ADR-044 另立 ADR+授权（扩可信键同步 AGENTS/用户文档）。
4. **下一 0.2.x 功能包（ADR-045，`0.2.1` 收口后）**：0.2.2 候选范围（VS Code/Python/Java 与六因子/包管理准备，Bedrock 暂缓、企业协议仅 spike）见 `decisions.md` ADR-045；G-MODEL 默认保持 `--concurrency 1`，多模型/多仓/更高并发与外部故障矩阵另需授权，默认切换需独立 ADR。
5. **分层发布验收（ADR-046）**：硬门=本机+CI 三平台离线 gate、授权预算内预注册真实回归目标、本机/loopback 闭环项；AC-2/AC-10/人工盲评/macOS arm64 人工复核/repowiki 对比保持 `unverified` 挂账不阻塞 `0.2.1` 且不写成已通过。混合生成默认切换须先修槽位回退/strict 短页阻断并重新预注册+新 ADR（ADR-035）；对外发布（tag/mooncakes/Release/外部包仓库）均需单独授权。
