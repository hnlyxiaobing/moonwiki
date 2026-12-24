# MoonWiki 决策索引（ADR-001～039）

一行一条；细节查 Git 历史（`git log -- docs/decisions.md`）。新决策只追加一行。

- 001 embedding/hybrid 检索推迟 v0.2；v0.1 仅 BM25。
- 002 `api:spi@v2` 冻结；GitAccess 取消能力不升 v3。
- 003 默认 PageJson+页面契约进真实门禁（Markdown 逃生舱由 010 取代）。
- 004 相对引用前缀按实际 `--out` 深度计算。
- 005 文档树与 DocKind 页面布局。
- 006 仓库配置不可信；用户级可信配置仅 model 五键。
- 007 发布平台三平台矩阵（win x64/linux x64/mac arm64）。
- 008 页内结构决定权：系统定 H1/TOC/必需章节/附录；C2 系统图注入锚定章节。
- 009 占位段检测与 PageJson 单图降级。
- 010 引用可核对硬约束：唯一 PageJson、渲染审计、Markdown 退役、旧 state 门。
- 011 提示词声明页内契约；扣留 warning 追加分类诊断后缀。
- 012 P0 收敛：截断诊断/输出预算、空壳页拦截、DocKind 补齐、L4 离线基准。
- 013 页面身份、厚包拆页与 thin 配置化、`structure@2`。
- 014 文档按 ATX 标题切块、符号/引用图、C2 主图与过滤规则。
- 015 other-modules 索引、真实 `--scope changed`、非 Git 本地快照。
- 016 引用策略持久化、remote 链接、人工修改闭环、旧扁平布局告警。
- 017 源码引用占比 60% 门禁、审计边界与基准。
- 018 跨页摘要只用系统可验证结构化单行+固定围栏。
- 019 性能/预算/安全：G-BULK/G-HANDOFF/Q1/unknown 记账；G-MODEL BLOCKED。
- 020 预构建 BM25 倒排、搜索降级与 CJK 单字+bigram。
- 021 规范文档受控重基线：`product-spec.md` 与 `system-architecture.md` 为受控基线（现行 v1.11/v2.11），规范级变更先 ADR、同变更升版本并同步条款。
- 022 契约驱动输出预算、有界恢复、硬门禁 vs 完整性 advisory/`--strict-quality`。
- 023 opt-in `--planning llm`：候选闭集动作、系统展开、plan.json 复用。
- 024 块字段表单一真源、受限 `paragraph.evidence_ids` 规范化、语言一致、内容无关诊断。
- 025 单文件上限只约束 eligible；tooling（含 `.qoder`）跳过。
- 026 输出预算校准、citation_id_leaked 定向修复、失败隔离、告警降噪。
- 027 compact 有效完整性契约与 `validate --strict` 统一口径。
- 028 逐次调用归因事件、ledger v2、报告计时语义、覆盖率显式比例。
- 029 G-MODEL 并发设计：多进程隔离 worker+确定性归并（实现落地见 038，默认仍串行）。
- 030 页面身份系统强制注入 IR；覆盖率 JSON 修复。
- 031 本地 Git commit 传播与修订选择口径（本地忽略 revision 选择器）。
- 032 P1 收敛：`pages.manual_edit_preserved`、校准与边界裁决。
- 033 混合生成：PageFacts+确定性块底座+受限叙事槽位；Phase 0–5 离线实现，默认 llm/协议不变。
- 034 ADR-033 落地后的状态同步与文档收敛。
- 035 默认切换预注册评测：36 样本关键门槛失败/未验证，不切换默认 `llm`。
- 036 工作文档与流程精简（2026-12-22）：除保留原文的 `product-spec.md`/`system-architecture.md`（受控基线，变更仍按 021）与 `moonwiki-application.md`（历史申报不改）外，其余项目文档压缩到约 1/10（合计 <80KB）并保持单一入口/真源；其余文档不维护版本号/多文档同步仪式，过程记录交给 Git；流程改为最小范围+风险评审+唯一门禁，其余重大不可逆决策一行追加本文件；红线/安全/契约冻结不变。
- 037 生成可靠性（2026-12-22）：响应/生成超时默认 300000 ms、连接/TLS 超时 15000 ms；用户级可信配置新增 additive 键 `model.response_timeout_ms`（1..=600000，优先级 CLI `--timeout-ms` > 用户配置 > 默认）；纯模型画像覆盖 `doubao-seed-2.1-pro`（slow，~300s 上游断连/输出可能超发）、`deepseek-v4.1-flash-1214`（unverified 安全默认）与未知模型并在启动行输出 effective timeout/profile、过短时预检告警；本地 deadline 超时不再原样重试（provider 408/429/5xx 保持退避重试），连续 3 次同类本地超时/协议/传输基础设施失败且尚无成功模型页时运行级熔断并输出聚合根因告警；模型 attempt 预算预留改为实际 prompt 字符数/4+请求输出上限+64 安全余量（planner 整包字节估算仅保留为规划代理，不直接作为 attempt reserve）；不启用并发 `--concurrency`、不切换默认生成器（仍 `llm`）。真实模型表现仍未验证，需另行授权与预算复测。
- 038 原生多进程并发落地（2026-12-22，ADR-029 实现）：`generate`/`update` 新增 opt-in `--concurrency <n>`（默认 1 串行且字节/事件顺序不变；2..4 启用、>4 夹到 4、非法/≤0 exit 2；仅 llm 生成器，合成/确定性/编辑规划仍父进程串行）；父进程保持计划/DAG/预算账本/事件 seq/发布事务与 state 权威，每批在途任务前 reserve、返回 usage 后 settle、崩溃/超时/取消/缺失响应 release_unknown；worker 为内部 `mw __worker` 独立原生进程，只运行同步 provider/HTTP 桥，凭据仅经继承环境变量/管道传递且不进 argv/JSON/文件/日志/缓存/报告；同 rank ready 页确定性归并，页面/报告/state/预算与串行等价并覆盖离线 Fake/Replay 失败/取消回归；默认仍 `llm` + 串行，真实模型并发对照/吞吐收益与 Windows 实机多 worker 回归未验证（不宣称收益），任何回归可回退 `--concurrency 1`。
- 039 并发授权验证（2026-12-22）：Windows 本地 loopback mock HTTP 实机回归通过（真实 `mw.exe` 父进程 + 真实 `mw __worker` 子进程，`--concurrency 1/2/4` 最大在途 HTTP=1/2/3，report/state/wiki 字节一致，继承凭据到达；修复 `run_process_batch` slot 使用 `no_wait=true` 提前取消的真实缺陷并加白盒回归）；授权真实模型（当前配置 `glm-5.3-flash`，三包夹具，en，`--no-cache`，`max_output_tokens=16384`，单样本）：c1 3/4 accepted/85,601 tokens/1066.9s、c2 4/4/72,763/743.7s、c4 4/4/74,910/580.2s（相对 c1 墙钟 -30.3%/-45.6%，单样本非统计结论，默认仍 `--concurrency 1`）；含 8192 探索运行共消耗 403,874/500,000 tokens 并追加 ledger；真实运行输出/哈希非确定，多模型/多仓/更高并发统计与真实外网 timeout/cancel 故障仍未验证。

- 040 v0.2.0 发布与 Phase 2 实测基线同步（2026-12-23）：以 0.2.0 作为最新发布版本（mooncakes + GitHub Releases 三平台归档；moon.mod/CLI_VERSION 单一版本源）；同步 Phase 0/1 修复（validate/search/index rebuild repository narrowing、coverage graph_analyzed 指标、L4 基准清单/模板与非 Git 大目录/故障矩阵/loopback Git HTTP worker 回归）、etcd 暴露的 scope manifest tests 同时 selected/excluded 修复（已选文档信号根不重复 excluded）与真实页 L3 judge 工具（--fixture-file、judge_usage、512→2048 输出上限、导出脚本）；受控基线升 product-spec v1.15 / system-architecture v2.15，如实记录 2026-12-23 授权 Phase 2 S/M/L 与最小 G-MODEL 实测：严格目标多项未达（S/M/L 墙钟 619.5/1677.4/3977.6s、M 9 页/L 11 页、M strict validate exit 6、analyzed/eligible 覆盖率 27.84%/19.52%/9.34%、L exit 4），成本/人工抽样/repowiki/AC-2/5/10 真实环境/扩展 G-MODEL 仍 unverified；默认生成器 llm、默认串行并发、协议与 state schema 不变，失败门槛不因发布改写。