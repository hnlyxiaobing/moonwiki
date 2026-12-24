# MoonWiki 项目状态（2026-12-23）

## 1. 快照

- 版本 `0.2.0` 于 2026-12-23 发布到 mooncakes（`moon install hnlyxiaobing/moonwiki/src/mw@0.2.0` 验证成功）；tag `v0.2.0` 与 GitHub Release 三平台归档+SHA256SUMS 已发布（release.yml run 51482126419，Release https://github.com/hnlyxiaobing/moonwiki/releases/tag/v0.2.0；归档 SHA256：linux `5c25107097409c78c6ad32582faa95af7bac57cd4d89840547c7cc93397f5b90`、macos `a54958389e8df004febaed7119eea8ed152b78d4f347f2e54bffe03523dddc28`、windows `288f55852616f68fbeb90c8ef024a7a13b8f2c7fe3f5ff39e0c8d9db3addfd3b`）；上一版 `0.1.9`（2026-12-21，checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`，release.yml run 50858414020）。
- main 另含未发布 ADR-032～039：ADR-033 混合生成 Phase 0–5 离线实现（默认仍 `llm`）、ADR-034 状态同步、ADR-035 默认切换预注册评测已执行（36 样本=24 模型+12 deterministic；关键门槛失败/未验证）并裁决不切换；ADR-037 生成可靠性：分层超时（响应/生成默认 300s、连接/TLS 15s）、可信用户配置 `model.response_timeout_ms`、模型画像启动提示、本地 deadline 超时不原样重试、连续 3 次同类基础设施失败且无成功模型页时运行级熔断、请求级 attempt 预算预留；ADR-038 落地 ADR-029 opt-in 原生多进程并发（`--concurrency` 默认 1 串行、上限 4、仅 llm 生成器、父进程预算/事件/发布权威、零信任 worker）；ADR-039 完成 Windows 本地 mock HTTP 实机 worker 回归与授权真实模型单样本 1/2/4 对照；默认 `llm`/协议 token/state schema/发布字节与默认串行调用不变。
- 门禁（外部 TEMP，2026-12-23，发布前）：`moon run scripts/gate.mbtx` PASS；`moon test` **2143 passed / 0 failed**（新增 ADR-038 串行/并发等价、worker 失败/取消 unknown、协议/凭据边界、CLI `--concurrency` 与 process batch 等待缺陷回归）；依赖审计 25 packages / 0 violations。离线 dry-run 自仓默认 auto：exit 0、eligible=697、plan_total=26、plan_included=18、scope_contracted=true、listed 8 个（src/platform/*）、package_visibility 100%。

## 2. 已实现

- **协议/引用**：唯一 PageJson（`page-json@1+citation-render@1+structure@2`），markdown 退役 exit 2；严格解析+字段表单一真源；渲染审计 4 code 接入生成/validate；源码占比 60%；硬门禁/完整性分级（ADR-022）；compact 下限与 strict 统一（ADR-027）；旧协议 state 自动重生成或人工修改 `--force` 门。
- **页面/规划**：13 DocKind；C1 模板+C2 系统图（真实证据、Architecture `contract_missing_system_diagram`）；厚包拆页（阈值 12/3/4096/2/4，thin 可配）；`index/other-modules`+`listed`；`--scope changed`；非 Git 本地快照；结构化摘要；`--planning llm`+plan.json 复用；`--generator llm|hybrid|deterministic`（槽位/回退/自动降级、deterministic 零模型）。
- **校验/安全/状态**：证据白名单+写前校验+渲染审计；`citation_policy`+remote `--source-base`；人工修改保留/`--force`；清单 caps（`max_file_bytes` 只约束 eligible；`.qoder` 等 tooling 跳过；根 `.moonwiki.toml` exclude `.qoder/**`）；模型缓存+确定性编译缓存（OS 目录、owner-only、损坏 miss、`--no-cache` 双关）；预算逐次 reserve/settle、unknown 记账；per-run ledger v1/v2/v3。
- **性能/检索/发布**：G-BULK 本地 Git 批量读取（400 混合文件 index rebuild 79–81s→0.9–1.1s）；G-HANDOFF/Q1；预构建 BM25+CJK；`search --json` `hit_details`；符号图（MoonBit/JS/TS 子集）进 report；状态行/NDJSON/完成摘要/告警单点；覆盖率比例字段、`pages.manual_edit_preserved`；release build/verify/checksums/all 三平台验证。
- **可靠性与预算（ADR-037）**：HTTP 两阶段 deadline（连接/TLS 默认 15s，响应/头/生成默认 300s）；用户级可信配置新增 additive `model.response_timeout_ms`（1..600000，CLI `--timeout-ms` 优先）；纯模型画像（`doubao-seed-2.1-pro` slow/~300s 上游断连/输出超发、`deepseek-v4.1-flash-1214` unverified 安全默认、未知模型）与启动行 effective timeout/profile/过短预检告警；本地 deadline 超时不原样重试（provider 408/429/5xx 保持退避），连续 3 次同类本地超时/上游协议/传输基础设施失败且尚无成功模型页时运行级熔断+聚合根因告警（generate/update/incremental）；attempt 预算预留改为实际 prompt chars/4+64+请求输出上限（planner 整包字节估算仅保留规划/收缩/排序代理）；provider `output_tokens` 超请求 `max_output_tokens` 追加 warning（additive）。
- **模型页并发（ADR-029/038/039）**：`--concurrency <n>` 默认 1 保持串行与字节/事件顺序；2..4 opt-in（>4 夹到 4、仅 llm 生成器、非法/≤0 exit 2），内部 `mw __worker` 原生进程执行同步 provider/HTTP 桥，父进程保持计划/DAG/预算/事件/发布/state 权威；同 rank ready 页分批 reserve，返回 usage 后 settle、崩溃/超时/取消/缺失响应 release_unknown，按 Plan 顺序确定性归并；协议/凭据边界与串行/并发等价、失败/取消记账与 process batch 等待有离线测试；已通过 Windows 本地 mock HTTP 实机回归与授权真实模型单样本 1/2/4 对照，默认不切换。

## 3. 质量优化批次

2026-12 历史质量优化批次已收口并随 0.1.9 发布；过程见 Git 历史与 `decisions.md`。

## 4. 已验证证据

- 离线：gate PASS（2026-12-23 复跑，`moon test` 2143 passed / 0 failed，含 ADR-037 超时分层/本地超时非重试/熔断/大包 request 级预算/超发 warning；ADR-038 并发默认关闭、串行/并发 report 字节与预算/事件关键项一致、worker 失败/取消 unknown 记账、CLI clamp/非法值、worker 协议/凭据边界；ADR-039 process batch 等待白盒回归与 Windows 本地 mock HTTP 实机多 worker 回归脚本）；citation_acceptance（app 11+cli 9）逐字节期望、4 类审计负例、validate/strict exit 6、旧协议/`--force` 门；`generator_compat_test.mbt` 兼容矩阵通过；L4 离线 bench 阈值通过；2026-12-23 补充：validate/search/index rebuild 统一应用 `.moonwiki.toml` repository narrowing（自仓 validate exit 4 修复），coverage/report 新增独立 `graph_analyzed*` 指标，3,005 文件非 Git 大目录离线脚本通过（记录见 `benchmarks/performance_baseline.md`）；本地 loopback Git HTTP Basic 鉴权端到端测试（真实 `git clone` + askpass）、本地 loopback OpenAI 兼容网关 worker 回归（`scripts/worker_windows_regression.mbtx` c1/c2/c4 通过）、故障/缓存/崩溃恢复聚焦矩阵脚本（12 cases PASS）、Q1/大页面审计复测（≈35.2×；284.69/464.89 ms；审计 bench 峰值工作集 ≈10.4 MiB）均通过。
- Windows 实机（2026-12-22，本地 loopback mock 无外网）：真实 `mw.exe` 父进程 + 真实 `mw __worker` 子进程跑 `--concurrency 1/2/4`；mock 观察到 HTTP 在途峰值 1/2/3，继承 `MOCK_TOKEN` 的 Bearer 头到达，三组 report/state/wiki 字节一致；发现并修复 `run_process_batch` slot 使用 `no_wait=true` 导致组提前取消任务返回 `WorkerCancelled` 的缺陷，新增 `process_wbtest.mbt` 回归；脚本 `scripts/worker_windows_regression.mbtx`。
- 真实模型（授权，有限样本不构成统计）：DeepSeek `deepseek-chat` 3 包夹具多轮，ADR-024 后 en/zh 各 3 accepted/0 failed、0 malformed-json、en strict exit 0；zh compact `contract_too_short` 已由 ADR-027 统一口径。Ark `doubao-seed-2.1-pro` 阶段 2/4 多条 ledger（长页 ~300s `fatal_protocol` 断连、output_tokens > 请求上限观察）；全部写入 `benchmarks/real_model_runs.jsonl`（不记凭据、只追加）。ADR-039 授权真实验证使用当前用户配置 `glm-5.3-flash`（Ark openai-compatible，三包夹具，en，`--no-cache`）：8192 探索运行 c1 2/4 accepted 84,372 tokens（partial，1,007.5s）、c2 exit 7 无 report 消耗 86,228 tokens（从 events 合计并在 ledger note/本节披露）；16384 清洁系列 c1 3/4 accepted 85,601 tokens/1,066.9s（alpha truncated-output）、c2 4/4 72,763 tokens/743.7s、c4 4/4 74,910 tokens/580.2s（墙钟相对 c1 -30.3%/-45.6%，单样本非统计结论）；会话合计 403,874/500,000 tokens（剩 96,126），4 条可记录运行已追加 ledger（含 session budget）；真实运行输出/哈希非确定；`deepseek-v4.1-flash-1214` 仍未发起真实请求（需另行授权+预算上限并记录 ledger）。
- ADR-035 预注册评测：消耗 378,509/1,600,000 tokens；模型 24/48 次、deterministic 12/24、墙钟 ~107.5/360 min；strict 新增阻断、partial 33.3%、slot_fallback 82.1%、有效页 28<32 等门槛失败/未验证→不切换 `llm`；非授权 CLI 冒烟事故记 ledger 第 16 条（非评测样本）。

- 真实模型/网络 Phase 2（2026-12-23，授权，5M token cap 内累计 4,136,628 tokens，含失败尝试与 judge；成本无价格表 `unverified`）：S（pinia）/M（supabase-js）/L（etcd，manifest `size-l` pin 已改 etcd @ f85a0b35）实跑与 L3 judge（deepseek-chat，rubric S/M/L 78.75/74.17/76.59，抽样 runs=3 方差 0；assertion support 0.971–1.0，未做人工抽样）；AC-1 公开 GitHub click 部分通过（2 accepted / overview 被 `citation_id_leaked` 扣留，validate plain/strict exit 0）；AC-4 无变化 0 调用、人工修改保留、1% 变更 11.9s；G-MODEL click 2 模型 c1/c2/c4 重复矩阵（deepseek-chat 约 1.21× 提速，GLM 高方差+truncated-output）。严格目标多项未达：S/M/L 墙钟 619.5/1677.4/3977.6s、M 9 页/L 11 页低于目标、M strict validate exit 6（source ratio 4975bps<6000）、analyzed/eligible 覆盖率 27.84%/19.52%/9.34%（L Go 符号图 0）、L exit 4（显式 max-pages 收缩）；修复 etcd 首次运行暴露的 scope manifest `tests` 同时 selected/excluded 缺陷并补回归（api/session 106/106）；新增真实页 L3 夹具/eval usage 统计/导出脚本，`benchmarks/real_model_runs.jsonl` 追加 12 条（共 70 条）；离线 gate PASS。详见 `docs/v0.1-acceptance-matrix.md` §6。

## 5. 已知限制（对外不得越过）

- 厚包阈值未配置化/按一级子目录非符号簇；根清单仓库无独立 Architecture 页；other-modules 超页数会省略告警；符号图仅 MoonBit/JS/TS 子集且只进报告。
- 审计校验 id/路径/内容指纹/label/anchor，不逐字复核行区间；不单独强制页首/节末来源；remote 需显式 base；旧扁平布局只告警不迁移；非 Git 无 revision；本地 Git 忽略 revision 选择器。
- 源码占比/完整性默认 advisory；真实模型通过率/行号准确率/成本延迟不足以宣称达标；`validate`/`search`/`index rebuild` 已应用 `repository.exclude`（2026-12-23 修复自仓 `.qoder` metadata >2MiB 的 exit 4 缺陷）。
- G-MODEL 并发按 ADR-029/038 已落地为 opt-in（默认 `--concurrency 1` 串行）；离线 Fake/Replay 串行并发等价、失败/取消/unknown 记账、worker 协议/凭据边界测试、Windows 本地 mock HTTP 实机 worker 回归与授权真实模型单样本 1/2/4 对照已通过；但多模型/多仓库/重复样本统计、更高并发、真实外网 timeout/cancel/限流故障下的 worker 账本/发布收敛与长期吞吐收益仍未验证；真实 provider 长页 ~300s 断连与 output_tokens 口径待样本；per-run ledger 不跨 update 累计；ADR-037 模型画像/超时/熔断阈值基于有限历史 ledger 与离线 Fake，真实网络下连接/响应超时分层、熔断墙钟收益与 `deepseek-v4.1-flash-1214` 表现未验证；planner 整包字节代理仍用于规划/收缩/排序（plan.json/既有 planned 字节兼容性保留），attempt 预算改为请求级。
- `report.generated_at` 占位/phases=0；`scope.json.scores` 为代理非六因子；embedding/向量缓存、mkdocs.yml、vectors.sqlite、槽位级缓存、跨 update 预算、逐页渐进发布/`--improve` 未实现；v0.2 VS Code/embedding、v0.3 MCP 未实现。

## 6. unverified

- 真实模型多仓/重复样本统计、成本（无价格表）、人工抽样/盲评与人工一致性；ADR-022 恢复率/compact 分布/额外成本/上游 400；repowiki 同口径对比、逐槽位真实 ROI、真实计费与 unknown；Phase 2 单样本结果见 §4，覆盖率/墙钟等严格目标未达项保持失败记录。
- remote 链接端到端+validate 复跑；旧 token 真实升级；3000+ 索引重建/预构建搜索单次已由离线脚本覆盖（3,005 文件），Q1 收益未测；审计大页面内存。
- G-MODEL 多模型/多仓/重复样本与更高并发统计、真实外网 timeout/cancel/限流故障账本与发布收敛、长期吞吐收益；Windows 本地回归未覆盖真实外部故障与 CI 三平台实机；跨 update 预算/真实失败账单 unknown；模型缓存命中率/磁盘/Windows ACL/真实损坏恢复；kill/断电/磁盘满；企业代理+CA 三平台真实网络；macOS arm64 人工复核（CI verify 已过）；符号复杂语法/大型 JS/TS 覆盖；CJK 相关性；ADR-037 真实模型下的 effective timeout/连接与响应分层/模型画像校准、本地超时分类与运行级熔断实际墙钟/退出语义、`deepseek-v4.1-flash-1214` 的延迟/失败率/输出超发/strict 通过率。
- ADR-023 编辑规划质量/成本/默认价值；ADR-033 混合/确定性真实收益与自动降级阈值；ADR-035 人工盲评/语义断言/ROI/价格/墙钟。

## 7. 下一步

1. 0.2.0 已执行 S/M/L 单样本与最小 L3/G-MODEL（见 §4 与 v0.1-acceptance-matrix §6）；后续在预算与授权内补多仓/多模型重复统计、人工抽样与价格表，记录 `model.max_output_tokens`、截断/400/恢复/扣留/ledger；不得以有限样本宣称通过率。
2. G-MODEL 扩展真实验证（需授权+预算+ledger）：多仓库/更高并发重复统计与真实外网 timeout/cancel/限流故障；当前已完成 Windows 本地 mock HTTP 实机回归、`glm-5.3-flash` 单样本 1/2/4 对照（ADR-039）及 0.2.0 click 2 模型 c1/c2/c4 重复矩阵（deepseek-chat 约 1.21×、GLM 高方差+truncated-output）；默认保持 1，任何回归回退 `--concurrency 1`；默认切换需独立 ADR。
3. 补测 remote 链接、旧 token 升级、3000+ 索引重建/预构建搜索/Q1 收益（离线 3,005 文件单次已通过）；`validate`/`search`/`index rebuild` 的 `repository.exclude` 一致性已修复。
4. 混合生成若再尝试默认切换，先修复槽位回退/strict 短页阻断并补齐逐槽位 ROI/盲评/断言/价格表，重新预注册并新 ADR；不得复用失败样本；0.2.0 已发布，下一版本发布需单独授权。
