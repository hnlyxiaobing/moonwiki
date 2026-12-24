# MoonWiki 项目状态（2026-12-24）

## 1. 快照

- 版本 `0.2.0` 于 2026-12-23 发布 mooncakes（`moon install hnlyxiaobing/moonwiki/src/mw@0.2.0` 已验证）与 GitHub Release（tag `v0.2.0`，release.yml run 51482126419，三平台归档 SHA256 见该 Release `checksums.txt`）；上一版 `0.1.9`（2026-12-21，run 50858414020）。
- ADR-032～040 已随 `v0.2.0` 发布。2026-12-24 阶段 0 落地 ADR-041～046（用户裁决 D1=B、其余按推荐），随后 T1–T5（ADR-047～049）与 compact 两项治理（ADR-050）离线落地，受控基线由 `v1.16`/`v2.16` 升至 `product-spec v1.18`/`system-architecture v2.18`（详见 §2/§7）。默认 `llm`/协议 token/state v1/`api:spi@v2`/默认串行与 G-MODEL=1 不变；`user_config` 仍六 `model.*` 键。T1–T5、ADR-050 与 D1 批次已分本地提交落 main；首轮真实复测账本与状态更新见最新本地提交（均未推送）。
- 门禁历史（外部 TEMP）：发布前至 ADR-050 各轮 `gate.mbtx` 均 PASS（棘轮默认 SKIP），`moon test` **2143→2211→2215 passed / 0 failed**（2211 为 Go 更强正向断言未删测）；D1 批次 `gate.mbtx` PASS（**2222 passed**、self-test **77 checks**）；本轮根因修复后 `gate.mbtx` **PASS**（**2230 passed/0 failed**、依赖审计 25 packages/0 violations）；自仓 auto dry-run exit 0（eligible 697、plan 26/18、scope_contracted=true）。

## 2. 已实现

- **协议/引用**：唯一 PageJson（`page-json@1+citation-render@1+structure@2`，markdown exit 2），严格解析+字段表单一真源，渲染审计 4 code 接入生成/validate，源码占比 60%，硬门禁/完整性分级（ADR-022），compact 下限统一（ADR-027），旧协议 state 自动重生成或人工 `--force` 门。
- **页面/规划**：13 DocKind；C1+C2 系统图（Architecture 缺图硬阻断）；厚包拆页；`index/other-modules`+`listed`；`--scope changed`；非 Git 快照；结构化摘要；`--planning llm`+plan.json 复用；`--generator llm|hybrid|deterministic`（槽位/回退/自动降级，deterministic 零模型）。
- **校验/安全/状态**：证据白名单+写前校验+审计、`citation_policy`+`--source-base`、人工修改保留/`--force`、清单 caps（`.qoder` 跳过+根 exclude）、模型缓存+确定性缓存（OS 目录、owner-only、损坏 miss、`--no-cache`）、逐次 reserve/settle 与 unknown、ledger v1/v2/v3。
- **性能/检索/发布**：G-BULK（400 混合文件 index rebuild 79–81s→0.9–1.1s）、G-HANDOFF/Q1；预构建 BM25+CJK 与 `hit_details`；符号图（MoonBit/JS/TS/Go）进 report；状态行/NDJSON；`pages.manual_edit_preserved`；release build/verify/checksums/all。
- **可靠性与预算（ADR-037）**：HTTP 连接/TLS 15s 与响应 300s 分层 deadline、可信 `model.response_timeout_ms`、模型画像与超时告警、本地 deadline 超时不原样重试、连续 3 次同类失败运行级熔断、attempt 请求级 prompt 预留与 output 超发 warning（实现细节见 `wiki-generation-design.md`）。
- **模型页并发（ADR-029/038/039）**：`--concurrency` 默认 1 串行，`2..4`（夹到 4、仅 llm）走 `mw __worker` 原生多进程，父进程掌计划/DAG/预算/事件/state/发布权威并确定性归并，失败/取消/缺响应记 `unknown_*`；离线等价/失败记账测试、Windows mock 回归与单样本真实对照已过，默认不切并发。
- **0.2.1 T1–T5（已实现，ADR-047/048）**：T1 `estimate_bounded_page_tokens`；T2 `--reasoning-effort`（仅 OpenAI 兼容）与 GLM 默认 `low`、`reasoning_tokens` 非哈希诊断（不进 `settle`）与缓存键 `@2`；T3 白名单裸引用归一化（审计不放宽）+源码多样性；T4 `.go`→`go`/Go 符号子集/`coverage` 三代码分母（非哈希）；T5 worker `elapsed_ms` 与 `local_acceptance_check.mbtx`；`api:spi@v2` 冻结、`api:session@v2` 仅 additive（参数见 `wiki-generation-design.md`）。
- **compact 盲重试治理与页级 `attempt` 单调（已实现，ADR-050）**：Length 按末次 `reasoning_tokens` 占比三分流（升预算或一次推理指导/定向 compact，或禁同预算盲 compact 扣留，细则见 `wiki-generation-design.md`）；真实调用 `attempt` 从 1 单调递增，cache hit=0 不耗计数。

## 3. 质量优化批次

2026-12 历史质量优化批次已收口并随 0.1.9 发布；过程见 Git 历史与 `decisions.md`。

## 4. 已验证证据

- 离线证据（2026-12-23 及更早）：gate PASS（2143 tests，含超时熔断/并发等价/unknown 记账/凭据边界/citation_acceptance 逐字节与 L4 回归）；`repository.exclude` 统一生效，3,005 文件非 Git 脚本与 loopback 恢复 12 cases 通过，Q1 审计 ≈35.2×（284.69/464.89ms、≈10.4MiB，见 `performance_baseline.md`）。
- Windows 实机（2026-12-22，loopback mock 无外网）：真实 `mw.exe`+`__worker` 跑 `--concurrency 1/2/4`，HTTP 在途峰值 1/2/3、Bearer 头到达，三组 report/state/wiki 字节一致；修复 `run_process_batch` slot `no_wait=true` 提前取消返回 `WorkerCancelled` 缺陷（`process_wbtest.mbt` 回归，脚本 `scripts/worker_windows_regression.mbtx`）。
- 真实模型早期样本（授权、非统计，只追加 ledger 不记凭据）：DeepSeek 3 包 en/zh 各 3 accepted/0 failed；Ark `doubao-seed-2.1-pro` 长页 ~300s `fatal_protocol`；ADR-039 `glm-5.3-flash` 三包 en(16384) c1/c2/c4 = 3/4(85,601 tok/1066.9s，alpha 截断)、4/4(72,763/743.7s)、4/4(74,910/580.2s)，8192 探索 c1 2/4、c2 exit 7；会话 403,874/500,000 tokens，`deepseek-v4.1-flash-1214` 未发真实请求。
- ADR-035 预注册评测：消耗 378,509/1,600,000 tokens；模型 24/48 次、deterministic 12/24、墙钟 ~107.5/360 min；strict 新增阻断、partial 33.3%、slot_fallback 82.1%、有效页 28<32 等门槛失败/未验证→不切换 `llm`；非授权 CLI 冒烟事故记 ledger 第 16 条（非评测样本）。

- Phase 2 真实模型（2026-12-23，授权，5M cap 内累计 4,136,628 tokens 含失败/judge，成本 `unverified`）：S pinia/M supabase-js/L etcd@f85a0b35（GLM 并发 4）rubric 78.75/74.17/76.59（n=3 方差 0）、support 0.971–1.0（未人工抽样）；AC-1 click 2 accepted（overview `citation_id_leaked` 扣留）、AC-4 无变化 0 调用/1% 变更 11.9s、G-MODEL c2/c4 ~1.21×。未达：墙钟 619.5/1677.4/3977.6s、M 9/L 11 页、M strict exit 6（4975bps）、analyzed/eligible 27.84%/19.52%/9.34%（L Go 符号图 0）、L exit 4；`tests` scope 缺陷已修（api/session 106/106），详见 `docs/v0.1-acceptance-matrix.md` §6。
- GLM-5.3-Flash ≤200k 探针（2026-12-24，授权，会话 **91,157/200,000 tokens**＝wire 48,314+`mw` 42,843，ledger 第 71 条，成本 `unverified`）：取证默认推理吞预算（wire 4096 预算 reasoning 占 92% `finish=length`；端到端首轮 16,384/16,384 截断），`minimal`/`low`/`none` HTTP 200 且 reasoning 降至 ~1 token（`thinking.type=disabled` HTTP 400）；发现 compact 同预算盲重试 `contract_too_short` 被 advisory 接受与重复 `attempt=1`（后由 ADR-050 离线修复），plain validate exit 0、strict exit 6。

- 0.2.1 loopback 验收（2026-12-24，零外网未写真实 ledger，`local_acceptance_check.mbtx`）：4 包×50 `.mbt` 下 `all_passed=true`——基线/无变化 update（0 调用）/人工保留/1%–20% 变更（750–905ms）/单次 429 均 exit 0，持续 500 exit 4（`clean_full_success=false`），非白名单 exit 7（`invalid-references`、0 泄漏）；mock 闭环不外推真实 AC-4/外网收敛。
- BM25 qrels 基线（2026-12-24，离线零模型，ADR-044/049）：60 查询（6 类各 10，目标来自定义行/字面量/实现锚点且被索引块覆盖，非结果反推），索引 1710 块、`content_digest=fnv1a32:5ed9cf6e` 匹配。overall R@1/5/10=**31.67%/58.33%/65.00%**、MRR@10=**43.03%**、SpanHit@5/10=**46.67%/56.67%**；en NL R@1/R@10=80%/90%、zh 全 0%、concept/symbol R@10=100%/100%、path R@1/R@10=0%/20%（分类表与原始 json 见 `benchmarks/bm25_qrels.md`；复现 `moon run src/eval -- --mode bm25-qrels`）。

- **ADR-046 首轮 ≤2M 真实复测（2026-12-24，用户显式授权，会话硬顶 2,000,000 tokens；预注册 `authorization.status` 按契约仍 `"unauthorized"`）**：S `pinia@f2077c7` / M `supabase-js@a8c8d66` 四轮固定标签/参数（`--no-cache --concurrency 1 --planning deterministic --max-output-tokens 16384`，S/M `--max-tokens` 300k/330k）+ `deepseek-chat --runs 1` judge（`JudgeBudget` 硬顶，exit 0、`measured_live`）均执行；ledger 71→75 条纯追加。token：生成 committed **593,292**（138,051/118,889/189,057/147,295，`unknown_reserved=0`）+ rubric judge **154,149** + support judge **153,437** = **900,878 / 2,000,000**。离线 `--summarize` **exit 3**（`any_fail=true`、`any_unverified=false`）：硬门禁 **59 项 53 pass / 6 fail**，observational 不影响退出码。6 项失败：①S 基线 `cost_capped=true`（`13→9` 页收缩）；②S 基线 `accepted=9`（≥6 过）但 `failed_pages=1`（`packages/online-playground` 两次尝试后 `invalid-references` 扣留）；③S 基线源码占比门禁 `5855<6000 bps`（`citation_source_ratio_low`）；④S GLM `low` `cost_capped=true`（`13→10` 收缩）；⑤M 基线源码占比 `5548<6000`；⑥M GLM `low` `5215<6000 bps`（S GLM `low` `6275` 过；四轮有效引用率均 10000、`citation_id_leaked`=0）。分项结论：**T1** 四轮均未发生 token 预算收缩（M `cost_capped=false`；S 的 `cost_capped=true` 系 auto 页数收缩误标，见下条根因）；**T2/GLM `low`** 非劣全过（S rubric `78` vs `77.2222`、support `1.0` vs `0.9928`；M `77.2727` vs `75.2273`、`0.9561` vs `0.9143`，judge 指纹一致），GLM `reasoning_tokens` 合计 S `712`/M `779`（deepseek 为 `0`），但单样本墙钟 S `417.95s` vs `169.33s`、M `361.20s` vs `195.80s`（`low` 更慢，统计显著性 `unverified`）；墙钟 observational（S 120s/M 600s）S 未达、M 达标；**T3** 引用 ID 有效率 100%，但源码占比 3/4 轮未过 60%，ROI 未证实（strict validate 四轮 exit 6，observational）；**ADR-050** 非缓存 `attempt` 逐页单调（真实重试 1→2）硬门全过，但全部 attempt `finish=stop`、`reasoning_truncated_attempts=0`，Length 分流收益仍 `unverified`；**T4** 代码分母/`report.json` 不含 `eligible_code` 硬门全过，`graph_analyzed/eligible_code` S `74.40%`、M `91.44%`（TS 仓；大 Go 仓 ≥90% 未测仍 `unverified`）；**T5** 串行 `attempts[].elapsed_ms` 实测非空（5,453–68,813 ms）。成本 USD 仍 `unverified`（价格表空模板）；n=1 单样本、`--runs 1` 方差、L ~5M 阶段与人工验收未验证。
- **首轮 6 项硬门失败的离线根因与修复（2026-12-24，零模型；真实模型收益 `unverified`）**：①S `cost_capped=true` 非 token 收缩（gen 11.9–13.8 万 tokens 远低于 300k，警告为 `page-count budget exceeded`），而是 auto 页数收缩 `outcome=Partial` 被 `Partial(_) => true` 同时赋给 `cost_capped`。现 `core/plan` 给出 `token_or_cost_capped`，`cost_capped` 仅由 planner token/cost 收缩或运行期 `PageBudgetExhausted` 置位，`partial` 与 exit 0/4/5 规则不变。②`.mjs/.cjs/.mts/.cts` 漏入 `is_source_code_path`，且 `.mjs/.cjs/.mts/.cts/.jsx/.tsx` 被 `language_of`/`fake_language` 误标 `text`；已补分类与 js/ts 映射。③池源码路径目标固定 5（池源码条目常仅约 20%）且 prompt 只写 distinct 60%（门禁按引用次数）；现目标改 `min(可用, max(5, top_k×2/3))`，prompt 对齐 distinct 与总引用次数双 60%。离线实证：`--generator deterministic` 对钉死 S/M checkout 均 `partial=true, cost_capped=false`、auto 收缩 exit 0，显式 `--max-pages 5` 仍 exit 4；`graph_analyzed/eligible_supported_code` S 131/132（唯一差额为 0 字节 `fake-main.js`）、M 376/376；`graph_analyzed/eligible_code` S 75.28%、M **95.43% 达 ≥90%**，S 未达主因 40 个 `.vue`+2 个 `.sh` 无符号解析（不改分母）；首轮既有 IR 静态重算源码占比 S `5855→6626`、S GLM `6275→6636`、M `5548→5767`、M GLM `5215→5600` bps（补扩展名解 S 口径缺口，M 仍须池配比/prompt 真实复测）。S 页级 `invalid-references` 扣留（ADR-022 1+1 契约内）未改契约。首轮预注册/ledger/负面结果不改，复测须新预注册+新授权。
## 5. 已知限制（对外不得越过）

- 厚包阈值未配置化/按一级子目录非符号簇；根清单仓库无独立 Architecture 页；other-modules 超页数会省略告警；符号图为 MoonBit/JS/TS/Go 子集（Python/Java 未实现）且只进报告与覆盖统计。
- 审计校验 id/路径/内容指纹/label/anchor，不逐字复核行区间；不单独强制页首/节末来源；remote 需显式 base；旧扁平布局只告警不迁移；非 Git 无 revision；本地 Git 忽略 revision 选择器。
- 源码占比/完整性默认 advisory，真实通过率/行号准确率/成本延迟不足以宣称达标；≥90% 目标分母已改挂 `graph_analyzed/eligible_code` 并落地 `coverage.json/md` 三字段（`graph_analyzed_ratio_bps` 分母仍全 `eligible`，`report.json` coverage 与 `report_hash` 不含新分母，`analyzed` 原义不变）；首轮 TS 仓代码比 S 74.40%/M 91.44%（大 Go 仓未测）。
- G-MODEL 默认仍 `--concurrency 1`（多模型/多仓/外网故障等见 §6）：`cost_capped` 页数误标与扩展名漏判已离线修复（真实模型效果未复测），attempt 预留仍为请求级估算；per-run ledger 不跨 update 累计；`reasoning_effort` 仅 OpenAI 兼容发送；ADR-050 `attempt` 单调已真实验证，但本轮零 Length 截断、Length 分流收益仍 `unverified`；GLM `low` 端到端非劣达成（n=1）但单样本墙钟更慢、成本收益无价格表未证。
- `report.generated_at` 占位/phases=0 为契约保留（ledger `elapsed_ms` 已离线修：worker 实测回传、记录器优先读非负 KV、缓存命中/`attempt=0` 记 null，历史不改写，串行已验证）；`scope.json.scores` 为代理非六因子；`vectors.bin`（原规划名 `vectors.sqlite`）/向量与 embedding 缓存/mkdocs.yml/槽位级缓存/跨 update 预算/逐页渐进发布/`--improve` 未实现；v0.2 VS Code/`--embed`、v0.3 MCP 未实现（Bedrock 暂缓）。

## 6. unverified

- 真实模型多仓/重复样本统计、成本（无价格表）、人工抽样/盲评与人工一致性；ADR-022 恢复率/compact 分布/额外成本/上游 400；repowiki 同口径对比、逐槽位真实 ROI、真实计费与 unknown；Phase 2 结果见 §4，未达项保持失败记录。
- remote 链接端到端+validate 复跑；旧 token 真实升级；3000+ 索引重建/预构建单次已由离线脚本覆盖，Q1 收益与大页审计内存未测。
- G-MODEL 多模型/多仓/重复样本与更高并发、真实外网故障账本与发布收敛/长期吞吐、CI 三平台实机外部故障、跨 update 预算/真实 unknown 账单、模型缓存命中率/ACL/损坏恢复、kill/断电/磁盘满、企业代理+CA 真实网络、macOS arm64 人工复核、复杂符号语法与大型 JS/TS 覆盖、CJK 相关性、ADR-037 真实超时/熔断收益与 `deepseek-v4.1-flash-1214` 表现；GLM `low` 多轮成本/延迟收益（n=1 墙钟更慢）、`cost_capped` 误标/扩展名/池源码配比修复后的真实模型复测（60% 源码占比、S 页级扣留恢复）、大 Go 仓 `graph_analyzed/eligible_code` ≥90%、`elapsed_ms`/`reasoning_tokens` 在真实 worker 并发/故障下表现；中文自然语言→代码检索相关性（zh R@10=0%，未分离纯跨语种语义缺口与中文文档词元竞争）。
- ADR-023 编辑规划质量/成本/默认价值；ADR-033 混合/确定性真实收益与自动降级阈值；ADR-035 人工盲评/语义断言/ROI/价格/墙钟。

## 7. 下一步

1. **`0.2.1` 生成质量收敛（ADR-041～050，离线实现已齐未发布）**：T1–T5、ADR-050、T4 测试接缝补齐（`FakeGitAccess.fake_language` 对齐 `.go`→`go`、Go 正向 facts 与代码分母 L1 测试）及 judge `JudgeBudget`/`--max-tokens` 硬顶均已落地，默认 `llm`/协议/state/`api:spi@v2`/串行不变。首轮 ≤2M 真实复测已执行但未全过（见第 2 项与 §4）。
2. **分步真实模型复测（ADR-046）**：①≤200k 探针已完成（91,157/200,000，剩余非新授权）。②首轮 ≤2M **已授权执行**（2026-12-24 用户授权，硬顶 2M，实耗 **900,878 tokens**）：预注册标签/阈值未改，`--summarize` **exit 3**（53/59 硬门过；实测见 §4，verifier 静态 `unverified` 首条以 §4 实测替代）。S `cost_capped` 页数误标、`.mjs/.cjs/.mts/.cts` 漏判与池源码目标/prompt 口径三处根因已离线定位并修复（见 §4），真实模型效果 `unverified`，下一步按新预注册（不改首轮文件/阈值）与**新显式授权+预算上限**复测；L 级约 5M 阶段未授权未测。成本与 judge `--runs 1` 方差 `unverified`。
3. **`--embed` 基线（ADR-044/049）**：指标库/`bm25-qrels` 已交付（§4），**裁决 No-Go**：en NL/concept/symbol R@10 90%/100%/100% 无普遍语义短板；zh R@10=0% 与 path R@1=0% 主因非语义（CJK 词元被中文文档垄断；path 高 df 词元且无路径加权）。`vectors.bin` 仅预案、不加 `embedding.*` 可信键、不发真实 embedding。**复评**：先做确定性路径加权+代码域过滤与零关键词重叠释义子集，仍证短板才另立 ADR+授权。
4. **下一 0.2.x 功能包（ADR-045，`0.2.1` 收口后）**：0.2.2 候选范围（VS Code/Python/Java 与六因子/包管理准备，Bedrock 暂缓、企业协议仅 spike）见 `decisions.md` ADR-045；G-MODEL 默认保持 `--concurrency 1`，多模型/多仓/更高并发与外部故障矩阵另需授权，默认切换需独立 ADR。
5. **分层发布验收（ADR-046）**：硬门=本机+CI 三平台离线 gate、授权预算内预注册真实回归目标、本机/loopback 闭环项；AC-2/AC-10/人工盲评/macOS arm64 人工复核/repowiki 对比保持 `unverified` 挂账不阻塞 `0.2.1` 且不写成已通过。混合生成默认切换须先修槽位回退/strict 短页阻断并重新预注册+新 ADR（ADR-035）；对外发布（tag/mooncakes/Release/外部包仓库）均需单独授权。
