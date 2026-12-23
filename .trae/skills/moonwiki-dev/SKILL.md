---
name: moonwiki-dev
description: MoonWiki（d:\MoonBit\moonwiki，MoonBit CLI）开发、评审或发布改动时使用。速查依赖/信任/协议/预算红线、精简流程与门禁坑位；第一入口是根 AGENTS.md。
---

# MoonWiki 开发规则（精简技能）

第一入口是根 [AGENTS.md](../../../AGENTS.md)；`product-spec.md`（v1.12）与 `system-architecture.md`（v2.12）为受控基线、`moonwiki-application.md` 为历史申报（均原文保留）；其余细节按需查 `docs/` 单一真源（wiki-generation-design/project-status/operations/development-guide/decisions）。

## 必守红线

- **依赖**：`core/**` 纯函数（不访问 fs/网络/环境/时钟）；`app/**` 只用 core+`api/spi`；`platform/**` 只实现 SPI；`cli/**`/`src/mw` 只调 `api`；`api/session` 唯一组装根；`eval` 不进产品闭包；`api:spi@v2` 冻结、`api:session@v2` 只 additive（`scripts/audit_deps.mbtx` 校验）。
- **信任/安全**：仓库 `.moonwiki.toml` 不可信，禁止 provider/model/base_url/api_key_env/proxy/CA/pricing；可信配置仅用户级六个 `model.*` 键（provider/model/base_url/token_env/max_output_tokens/response_timeout_ms）+显式 CLI；凭据只在环境变量/内存，不进 URL/argv/日志/缓存/报告；模型只引用 `evidence_id` 白名单；仓库内容/README/模型输出不可信。
- **预算/状态**：每次模型/embedding 尝试先 `reserve` 后 `settle`，重试每次独立；失败/取消无 usage 记 unknown；per-run ledger 无全局单例；确定性哈希/报告不含时间戳/run ID/顺序/费用；发布事务最后提交 `state.json` terminal marker。
- **协议/门禁**：唯一 PageJson token `page-json@1+citation-render@1+structure@2`，10 block 字段表单一真源；markdown 退役 exit 2；渲染审计 4 code `citation_missing/line_missing/mismatch/id_leaked`，validate 与 strict 均复跑；硬门禁（引用/证据、链接、Mermaid、frontmatter、结构/占位空壳）扣留，字数/逐章/来源数/图表数/源码占比默认 advisory（`--strict-quality`/strict 才阻断）；输出预算=契约×语言比例+2400，未知能力非 2048 硬上限；每页最多 3 回合独立记账。
- **现状**：默认 `--generator llm`、`--planning deterministic`；hybrid/deterministic 离线实现但默认切换未批准（ADR-035 关键门槛失败/未验证）；G-MODEL 并发已按 ADR-029/038 落地为 opt-in `--concurrency`（默认 1 串行、上限 4、仅 llm；ADR-039 已完成 Windows 本地 mock HTTP 实机 worker 回归与当前配置单样本真实模型 1/2/4 对照，多模型/多仓/外部故障边界仍 `unverified`）；ADR-037 已落地分层超时（默认响应 300s/连接 15s）、可信 `model.response_timeout_ms`、模型画像启动提示、本地 deadline 超时不原样重试、连续 3 次同类基础设施失败且无成功模型页时运行级熔断、请求级 attempt 预算预留（planner 整包字节估算仅规划代理）；真实模型/L4 全套等 `unverified`（见 project-status）；开发期禁真实 API/网络（真实运行需授权+预算+ledger）。

## 精简流程与坑位

- 读 `AGENTS.md`+相关源码/测试/`.mbti`；最小范围改动；新行为加测试、修 bug 先补失败用例；不删测试/不放宽断言。
- 快速循环 `moon check --deny-warn`/`moon test -p <pkg>`；交付前唯一门禁 `moon run scripts/gate.mbtx`（Windows 设独立外部 TEMP；不并发 `moon`；`moon fmt --check` 项目级不带路径）。
- 文档默认只改相关的一个文件；规范级变更按 product-spec/system-architecture 各文首 ADR-021 规则（先 ADR、升版本、同步条款），其余重大不可逆决策在 `docs/decisions.md` 追加一行；其余文档不做多文档同步/版本递增仪式。局部改动自审，契约/安全/发布/跨包大改才独立评审。提交（如要求）只用具体文件，禁 `git add -A`/历史改写，不带 `.qoder/` 等脏文件。
- 同步 provider/HTTP/缓存桥不得在 async 上下文调用（Windows fail-fast `0xc0000409`）；真实 CLI 省略 `--model/--provider` 会读用户级配置并可能联网，离线验证用 `--generator deterministic` 或 Fake/Recording。
- PageJson 夹具满足页面契约（章节/字数/逐章下限/带证据图/5 来源或小作用域豁免/源码占比 60%）；`scripts/testdata/citation_acceptance/` 与 `src/cli/generator_compat_test.mbt` 保持通过；中文/非 BMP 字符串用切片拼接；`.qoder/**` 不读不改不提交。
