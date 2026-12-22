# MoonWiki 决策索引（ADR-001～036）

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
- 029 G-MODEL 并发设计：多进程隔离 worker+确定性归并（未启用）。
- 030 页面身份系统强制注入 IR；覆盖率 JSON 修复。
- 031 本地 Git commit 传播与修订选择口径（本地忽略 revision 选择器）。
- 032 P1 收敛：`pages.manual_edit_preserved`、校准与边界裁决。
- 033 混合生成：PageFacts+确定性块底座+受限叙事槽位；Phase 0–5 离线实现，默认 llm/协议不变。
- 034 ADR-033 落地后的状态同步与文档收敛。
- 035 默认切换预注册评测：36 样本关键门槛失败/未验证，不切换默认 `llm`。
- 036 工作文档与流程精简（2026-12-22）：除保留原文的 `product-spec.md`/`system-architecture.md`（受控基线，变更仍按 021）与 `moonwiki-application.md`（历史申报不改）外，其余项目文档压缩到约 1/10（合计 <80KB）并保持单一入口/真源；其余文档不维护版本号/多文档同步仪式，过程记录交给 Git；流程改为最小范围+风险评审+唯一门禁，其余重大不可逆决策一行追加本文件；红线/安全/契约冻结不变。
