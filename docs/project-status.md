# MoonWiki 项目状态（2026-12-24）

## 1. 快照

- 版本 `0.2.0` 于 2026-12-23 发布 mooncakes（`moon install hnlyxiaobing/moonwiki/src/mw@0.2.0` 已验证）与 GitHub Release（tag `v0.2.0`，release.yml run 51482126419，三平台归档 SHA256 见该 Release `checksums.txt`）；上一版 `0.1.9`（2026-12-21，run 50858414020）。
- 阶段 0（ADR-041～046）后 T1–T5（ADR-047～049）与 ADR-050 已离线落地，受控基线升至 `product-spec v1.20`/`system-architecture v2.20`（含 ADR-051 Python/Java 符号子集、ADR-052 六因子评分与微美元成本收缩）；默认 `llm`/协议 token/state v1/`api:spi@v2`/串行与 G-MODEL=1 及六 `model.*` 可信键不变。相关提交均在本地未推送。
- 门禁历史（外部 TEMP）：至本轮各次 `gate.mbtx` 均 PASS（覆盖率棘轮默认 SKIP、依赖审计 25 packages/0 violations），`moon test` 由 2143 升至 **2241 passed/0 failed**。

## 2. 已实现

- **协议/引用**：唯一 PageJson（`page-json@1+citation-render@1+structure@2`，markdown exit 2），严格解析+字段表单一真源，渲染审计 4 code 接入生成/validate，源码占比 60%，硬门禁/完整性分级（ADR-022），compact 下限统一（ADR-027），旧协议 state 自动重生成或人工 `--force` 门。
- **页面/规划**：13 DocKind；C1+C2 系统图（Architecture 缺图硬阻断）；厚包拆页；`index/other-modules`+`listed`；`--scope changed`；非 Git 快照；结构化摘要；`--planning llm`+plan.json 复用；`--generator llm|hybrid|deterministic`（槽位/回退/自动降级，deterministic 零模型）。
- **校验/安全/状态**：证据白名单+写前校验+审计、`citation_policy`+`--source-base`、人工修改保留/`--force`、清单 caps（`.qoder` 跳过+根 exclude）、模型缓存+确定性缓存（OS 目录、owner-only、损坏 miss、`--no-cache`）、逐次 reserve/settle 与 unknown、ledger v1/v2/v3。
- **性能/检索/发布**：G-BULK（400 混合文件 index rebuild 79–81s→0.9–1.1s）、G-HANDOFF/Q1；预构建 BM25+CJK 与 `hit_details`；符号图（MoonBit/JS/TS/Go/Python/Java）进 report；状态行/NDJSON；`pages.manual_edit_preserved`；release build/verify/checksums/all。
- **可靠性与预算（ADR-037）**：HTTP 连接/TLS 15s 与响应 300s 分层 deadline、可信 `model.response_timeout_ms`、模型画像与超时告警、本地 deadline 超时不原样重试、连续 3 次同类失败运行级熔断、attempt 请求级 prompt 预留与 output 超发 warning（实现细节见 `wiki-generation-design.md`）。
- **模型页并发（ADR-029/038/039）**：`--concurrency` 默认 1 串行，`2..4`（夹到 4、仅 llm）走 `mw __worker` 原生多进程，父进程掌计划/DAG/预算/事件/state/发布权威并确定性归并，失败/取消/缺响应记 `unknown_*`；离线等价/失败记账测试、Windows mock 回归与单样本真实对照已过，默认不切并发。
- **0.2.1 T1–T5（ADR-047/048）**：T1 `estimate_bounded_page_tokens`；T2 `--reasoning-effort`（仅 OpenAI 兼容）/GLM 默认 `low`、`reasoning_tokens` 非哈希诊断与缓存键 `@2`；T3 裸引用归一化+源码多样性；T4 `.go`→`go`/Go 符号子集/三代码分母；T5 worker `elapsed_ms` 与 `local_acceptance_check.mbtx`；参数见 `wiki-generation-design.md`。
- **compact 盲重试治理与页级 `attempt` 单调（已实现，ADR-050）**：Length 按末次 `reasoning_tokens` 占比三分流（升预算或一次推理指导/定向 compact，或禁同预算盲 compact 扣留，细则见 `wiki-generation-design.md`）；真实调用 `attempt` 从 1 单调递增，cache hit=0 不耗计数。

## 3. 质量优化批次

2026-12 历史质量优化批次已收口并随 0.1.9 发布；过程见 Git 历史与 `decisions.md`。

## 4. 已验证证据

- 离线证据（2026-12-23 及更早）：gate PASS（2143 tests，含超时熔断/并发等价/unknown 记账/凭据边界/citation_acceptance 逐字节与 L4 回归）；`repository.exclude` 统一生效，3,005 文件非 Git 脚本与 loopback 恢复 12 cases 通过，Q1 审计 ≈35.2×（284.69/464.89ms、≈10.4MiB，见 `performance_baseline.md`）。
- Windows 实机（2026-12-22，loopback mock 无外网）：真实 `mw.exe`+`__worker` 跑 `--concurrency 1/2/4`，HTTP 在途峰值 1/2/3、Bearer 头到达，三组 report/state/wiki 字节一致；修复 `run_process_batch` slot `no_wait=true` 提前取消返回 `WorkerCancelled` 缺陷（`process_wbtest.mbt` 回归，脚本 `scripts/worker_windows_regression.mbtx`）。
- 真实模型早期样本（授权、非统计，只追加 ledger 不记凭据）：DeepSeek 3 包 en/zh 各 3 accepted/0 failed；Ark `doubao-seed-2.1-pro` 长页 ~300s `fatal_protocol`；ADR-039 `glm-5.3-flash` 三包 en(16384) c1/c2/c4 = 3/4(85,601 tok/1066.9s，alpha 截断)、4/4(72,763/743.7s)、4/4(74,910/580.2s)，8192 探索 c1 2/4、c2 exit 7；会话 403,874/500,000 tokens，`deepseek-v4.1-flash-1214` 未发真实请求。
- ADR-035 预注册评测：消耗 378,509/1,600,000 tokens；模型 24/48 次、deterministic 12/24、墙钟 ~107.5/360 min；strict 新增阻断、partial 33.3%、slot_fallback 82.1%、有效页 28<32 等门槛失败/未验证→不切换 `llm`；非授权 CLI 冒烟事故记 ledger 第 16 条（非评测样本）。

- Phase 2 真实模型（2026-12-23，授权，5M cap 内累计 4,136,628 tokens 含失败/judge，成本 `unverified`）：S pinia/M supabase-js/L etcd@f85a0b35（GLM 并发 4）rubric 78.75/74.17/76.59（n=3 方差 0）、support 0.971–1.0（未人工抽样）；AC-1 click 2 accepted（overview `citation_id_leaked` 扣留）、AC-4 无变化 0 调用/1% 变更 11.9s、G-MODEL c2/c4 ~1.21×。未达：墙钟 619.5/1677.4/3977.6s、M 9/L 11 页、M strict exit 6（4975bps）、旧 analyzed/eligible 27.84%/19.52%/9.34%（L Go 符号图 0）、L exit 4（详见 `docs/v0.1-acceptance-matrix.md` §6）。
- GLM-5.3-Flash ≤200k 探针（2026-12-24，授权，会话 **91,157/200,000 tokens**＝wire 48,314+`mw` 42,843，ledger 第 71 条，成本 `unverified`）：默认推理 wire 4096 预算 reasoning 占 92% `finish=length`、端到端 16,384 截断；`minimal`/`low`/`none` 推理降至 ~1 token（`thinking.type=disabled` 400）；发现 compact 同预算盲重试被 advisory 接受与重复 `attempt=1`（ADR-050 后离线修复），plain exit 0、strict exit 6。

- 0.2.1 loopback 验收（2026-12-24，零外网未写真实 ledger，`local_acceptance_check.mbtx`）：4 包×50 `.mbt` 下 `all_passed=true`——基线/无变化 update（0 调用）/人工保留/1%–20% 变更（750–905ms）/单次 429 均 exit 0，持续 500 exit 4（`clean_full_success=false`），非白名单 exit 7（`invalid-references`、0 泄漏）；mock 闭环不外推真实 AC-4/外网收敛。
- BM25 qrels 基线（2026-12-24，离线零模型，ADR-044/049）：60 查询（6 类各 10，目标来自定义行/字面量/实现锚点且被索引块覆盖，非结果反推），索引 1710 块、`content_digest=fnv1a32:5ed9cf6e` 匹配。overall R@1/5/10=**31.67%/58.33%/65.00%**、MRR@10=**43.03%**、SpanHit@5/10=**46.67%/56.67%**；en NL R@1/R@10=80%/90%、zh 全 0%、concept/symbol R@10=100%/100%、path R@1/R@10=0%/20%（分类表与原始 json 见 `benchmarks/bm25_qrels.md`；复现 `moon run src/eval -- --mode bm25-qrels`）。

- **ADR-046 首轮 ≤2M 真实复测（2026-12-24，授权硬顶 2M；预注册 `authorization.status` 契约仍 `"unauthorized"`）**：S `pinia@f2077c7` / M `supabase-js@a8c8d66` 四标签固定参数（`--no-cache --concurrency 1 --planning deterministic --max-output-tokens 16384`，S/M `--max-tokens` 300k/330k）+ `deepseek-chat --runs 1` judge（`JudgeBudget` 硬顶 exit 0），ledger 71→75 纯追加；token 生成 committed **593,292** + judge **307,586**（rubric 154,149 + support 153,437）= **900,878**。`--summarize` **exit 3**（53/59 硬门过、6 fail）：①S 基线 `cost_capped=true`；②S 基线 1 页 `invalid-references` 扣留（`failed_pages=1`）；③S 基线源码占比 5855 bps；④S GLM `low` `cost_capped=true`；⑤M 基线源码占比 5548 bps；⑥M GLM `low` 5215 bps（S GLM 6275 过，有效引用率均 10000bps）。分项：T1 无 token 收缩（S 误标）；T2 rubric/support 非劣全过、GLM `reasoning_tokens` S 712/M 779（deepseek 0），`low` 单样本墙钟更慢；T3 有效引用 100% 但源码占比 3/4 未过 60%（strict 均 exit 6 observational）；ADR-050 `attempt` 单调全过但零 Length 截断（收益 `unverified`）；T4 分母硬门全过，`graph_analyzed/eligible_code` S 74.40%/M 91.44%（大 Go 仓未测）；T5 `elapsed_ms` 非空（5,453–68,813ms）。当时价格表空模板成本 `unverified`，n=1 非统计。
- **首轮 6 项失败的离线根因与修复（2026-12-24，零模型；R2 已实测验证 `cost_capped` 与源码占比修复）**：①S `cost_capped` 实为 auto 页数收缩（gen 11.9–13.8 万远低于 300k），`Partial(_)` 被误赋 `cost_capped`；已改由 `core/plan.token_or_cost_capped` 与运行期 `PageBudgetExhausted` 置位，`partial`/exit 码不变。②`.mjs/.cjs/.mts/.cts` 漏入 `is_source_code_path` 且六种扩展名误标 `text`；已补源码分类与 js/ts 映射。③源码池目标固定 5 且 prompt 只写 distinct 60%（门禁按引用次数）；已改目标 `min(可用, max(5, top_k×2/3))`，prompt 对齐双 60%。离线 deterministic 复跑 S/M 均 `partial=true, cost_capped=false`、auto 收缩 exit 0、显式 `--max-pages 5` 仍 exit 4；`graph_analyzed/eligible_supported_code` S 131/132、M 376/376，`graph_analyzed/eligible_code` S 75.28%/M 95.43%（S 差额主因 40 个 `.vue`+2 个 `.sh` 无解析器，不改分母）。首轮预注册/ledger/负面结果不改。
- **第二轮 S/M ≤2M 真实复测（2026-12-24，D1-A 新预注册 `benchmarks/retest_021_r2_prereg.json` + 新授权，会话硬顶 2M）**：新 `retest021r2_*` 四标签，同 S `pinia@f2077c7` / M `supabase-js@a8c8d66` pin 与参数（复测后 HEAD=pin、工作树干净；预注册 `authorization.status` 契约仍 `"unauthorized"`），judge `deepseek-chat --runs 1` 指纹一致（rubric `010ad9c4`、support `57e33168`）。ledger 75→79 纯追加（前 946,685 字节 SHA256 不变、各标签恰 1 行）。token：生成 committed **587,169**（134,042/112,097/179,857/161,173，unknown=0）+ judge **333,409**（in 325,900/out 7,509）= **920,578/2,000,000**。离线 `--summarize` **exit 3**（`any_fail=true`、`any_unverified=false`），硬门 **58/59 pass**，唯一失败 `S_support_non_inferiority`：S GLM `low` support **0.9191** vs 基线 **1.0**（margin 0.05；`overview` 0.75、`playground` 0.9545；M support 0.9912 过）。达成项：四轮 `cost_capped=false`、`source_citation_ratio_bps` **83.62%/78.93%/74.95%/71.58%**（4/4 ≥60%）、`accepted` 10/10/11/11、`failed_pages=0`、plain validate 全 0、有效引用率 10000bps、S/M rubric 非劣过（78.75 vs 79.5；78.6364 vs 75.4545）、`attempt` 单调与 T4 分母硬门全过；`graph_analyzed/eligible_code` S 75.28%、M 95.43%；`strict` 四轮仍 observational exit 6，墙钟 S 130.2s/365.6s（120s 未达）、M 118.9s/338.2s（600s 达）；43 次生成 attempt 全部 `finish=stop`（S deepseek 1 页重试 1→2 恢复），Length 分流收益仍 `unverified`。
- **价格表与成本口径（2026-12-24，D5 用户授权联网查官方价）**：用户级与仓库本地 `.moonwiki/pricing.toml`（均不入 git）已配 `deepseek-flash` 与 `deepseek-chat`（官方名已退役，按映射 Flash 高峰价 input 0.3/output 1.2 USD/M）、`glm-5.3-flash`（0.80/2.80 CNY 按央行 2026-12-24 中间价 6.7040 折 0.119332/0.417661 USD/M；GLM 实际走 Coding Plan 订阅非按量计费）。真实账单与订阅摊销成本仍 `unverified`；R2 生成 ledger `estimated_cost_micros` 合计 690,000（0.21/0.10/0.27/0.11 USD，`cost_status=estimated`，逐 attempt 美分向上取整累计），judge 按刊例线性估算约 0.107 USD；verifier 脚本未改故 observational `cost_usd` 仍 null。

## 5. 已知限制（对外不得越过）

- 厚包阈值未配置化/按一级子目录非符号簇；根清单仓库无独立 Architecture 页；other-modules 超页数会省略告警；符号图为 MoonBit/JS/TS/Go/Python/Java 子集（Python/Java 为行级子集，复杂语法未全解析）且只进 report/facts/覆盖统计，不进规划。
- 审计校验 id/路径/内容指纹/label/anchor，不逐字复核行区间；不单独强制页首/节末来源；remote 需显式 base；旧扁平布局只告警不迁移；非 Git 无 revision；本地 Git 忽略 revision 选择器。
- 源码占比/完整性默认 advisory；≥90% 目标分母为 `graph_analyzed/eligible_code`（`graph_analyzed_ratio_bps` 分母仍全 `eligible`，`report.json` 与 `report_hash` 不含新分母）；首轮 S 74.40%/M 91.44%、R2 S 75.28%/M 95.43%（大 Go 仓未测）。
- G-MODEL 默认仍 `--concurrency 1`（多模型/多仓/外网故障等见 §6）：R2 实测 `cost_capped` 误标消除、源码占比 4/4 过 60%（仅 n=1 非统计），attempt 预留仍请求级；per-run ledger 不跨 update 累计；`reasoning_effort` 仅 OpenAI 兼容发送；两轮均零 Length 截断，ADR-050 Length 分流收益 `unverified`；GLM `low` 单样本墙钟更慢且 R2 的 S support 非劣未过。
- `report.generated_at` 占位/phases=0 为契约保留（ledger `elapsed_ms` 已修并串行验证）；`scope.json.scores` 已写六因子分（ADR-052，默认管线 churn=0 未接 git 历史，真实 token/成本收益 `unverified`）；`vectors.bin`/向量缓存/mkdocs.yml/槽位缓存/跨 update 预算/逐页发布/`--improve`/v0.3 MCP 未实现；`--embed` ADR-049 No-Go，Bedrock 暂缓；VS Code 扩展与包管理清单仅仓库内离线交付（未上架/未真实 Extension Host 验收）。

## 6. unverified

- 真实模型多仓/重复样本统计、真实账单与订阅摊销成本、人工抽样/盲评与人工一致性；ADR-022 恢复率/compact 分布/额外成本/上游 400；repowiki 同口径对比、逐槽位真实 ROI、真实计费与 unknown；Phase 2 结果见 §4，未达项保持失败记录。
- remote 链接端到端+validate 复跑；旧 token 真实升级；3000+ 索引重建/预构建单次已由离线脚本覆盖，Q1 收益与大页审计内存未测。
- G-MODEL 多模型/多仓/更高并发与真实外网故障/发布收敛/吞吐、CI 三平台实机外部故障、跨 update 预算/真实 unknown 账单、缓存命中率/ACL/损坏恢复、kill/断电/磁盘满、企业代理+CA、macOS arm64 人工复核、复杂符号语法与大型 JS/TS 覆盖、CJK 相关性（zh R@10=0%，未分离跨语种语义与中文文档词元竞争）、ADR-037 真实超时/熔断与 `deepseek-v4.1-flash-1214` 表现；GLM `low` 的 S support 非劣多轮稳定性、大 Go 仓 `graph_analyzed/eligible_code` ≥90%、真实并发/故障下 `elapsed_ms`/`reasoning_tokens` 表现。
- ADR-023 编辑规划质量/成本/默认价值；ADR-033 混合/确定性真实收益与自动降级阈值；ADR-035 人工盲评/语义断言/ROI/价格/墙钟。

## 7. 下一步

1. **`0.2.1` 生成质量收敛（ADR-041～050，离线已齐未发布）**：T1–T5、ADR-050 与测试接缝/`JudgeBudget` 硬顶已落地，默认 `llm`/协议/state/SPI/串行不变；首轮与第二轮真实复测均未全过（§4）。
2. **分步真实模型复测（ADR-046）**：①≤200k 探针完成（91,157/200,000）。②首轮与第二轮 ≤2M **均已授权执行**（实耗 **900,878** 与 **920,578 tokens**，均在各自 2M 硬顶内），`--summarize` 均 **exit 3**（53/59 与 58/59；见 §4）。R2 确认 `cost_capped` 误标消除、4/4 源码占比过 60%，但新出现 S GLM `low` support 非劣未过（0.9191 vs 1.0，n=1）；L 级约 5M 阶段未授权未测，后续真实复测仍需**新预注册+新显式授权**。真实账单与 judge `--runs 1` 方差 `unverified`。
3. **`--embed` 基线（ADR-044/049）**：60 查询 qrels 基线已交付（§4），**裁决 No-Go**：zh R@10=0% 与 path R@1=0% 主因 CJK 词元竞争/无路径加权而非普遍语义短板；不加 `embedding.*` 可信键、不发真实 embedding，先做确定性路径/代码域加权与纯释义子集复评，再证短板才另立 ADR+授权。
4. **下一 0.2.x 功能包（ADR-045/051/052）**：0.2.2 仓库内 VS Code 薄插件、包管理清单与签名/市场评估、Python/Java 符号子集、六因子与微美元成本收缩已离线交付（未上架/未真实 Extension Host 验收）；`.vue` spike 待执行；Bedrock 暂缓、企业协议仅 spike；G-MODEL 默认保持 `--concurrency 1`，多模型/多仓/更高并发与外部故障矩阵另需授权，默认切换需独立 ADR。
5. **分层发布验收（ADR-046）**：硬门=本机+CI 三平台离线 gate、预算内预注册真实目标、本机/loopback 闭环项；AC-2/AC-10/人工盲评/macOS arm64/repowiki 对比保持 `unverified` 挂账不阻塞 `0.2.1`。混合默认切换须另预注册+新 ADR；tag/mooncakes/Release/外部上架均需单独授权。
