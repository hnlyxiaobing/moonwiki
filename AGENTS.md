# MoonWiki — Agent 速读入口

本文件是任何 subagent 进入本仓库的第一站。更多细节见 [docs/README.md](docs/README.md)（文档索引）、[docs/system-architecture.md](docs/system-architecture.md) v2.11（技术真源）、[docs/product-spec.md](docs/product-spec.md) v1.11、[docs/wiki-generation-design.md](docs/wiki-generation-design.md)（现行生成设计）、[docs/development-guide.md](docs/development-guide.md)（开发与门禁）与 [docs/project-status.md](docs/project-status.md)（当前状态、边界与未验证清单）。

## 这是什么

MoonBit 实现的命令行工具：输入 Git 仓库或非 Git 本地目录 → 输出可提交、可更新、带引用校验契约的多页 Markdown Wiki + BM25 chunk/预构建倒排索引。CLI 为主；VS Code 插件为 v0.2 规划，MCP 为 v0.3 规划。

## 开发红线（必读，浓缩版）

> 完整红线见项目技能 `moonwiki-dev`（[`.trae/skills/moonwiki-dev/SKILL.md`](.trae/skills/moonwiki-dev/SKILL.md)）与架构 §9/§13。

- **依赖方向**：`core/**` 纯函数，不得 import app/api/cli/platform；`app/**` 只依赖 core + API 注入的 SPI；`platform/**` 只实现 api 声明的 SPI，不得 import app/cli；`cli/**` 只调用 api；`api` 是唯一默认组装根；`eval` 不被产品二进制依赖。
- **信任域**：仓库内 `.moonwiki.toml` 不得提供 base_url/api_key_env/proxy/CA/pricing；凭据不得写入 URL/argv/日志/缓存；引用走 `evidence_id` 白名单映射，模型不得直接制造路径/行号/HTML/链接；frontmatter 与来源链接由系统注入。
- **预算**：任何模型/embedding 尝试前 `BudgetLedger.reserve`，结束 `settle`（失败/取消无 usage 走 `release_unknown` 记账为 unknown，不静默当 0）；provider 不自重试，重试归 app/runner；per-run ledger 无全局单例。
- **契约冻结与基线变更**：`api:spi@v2` 冻结；`api:session@v2` 只允许 additive。`docs/product-spec.md` v1.11 与 `docs/system-architecture.md` v2.11 是受控基线（ADR-021～035；ADR-033 混合生成 Phase 0–5 已离线实现，ADR-034 同步落地状态与文档收敛，ADR-035 已执行预注册真实评测（36 样本，关键门槛失败/未验证）并裁决不切换，默认保持 `llm`（未改条款/版本），默认行为/协议不变）：规范级变更须先形成 ADR 并记录到 `docs/decisions.md`，同一变更中递增版本并同步条款；`docs/moonwiki-application.md` 保持历史申报不改。冻结≠不可修改，禁止把未实现/未验证写成现状。
- **门禁**：一键运行 `moon run scripts/gate.mbtx`（依次：版本同步 → `moon fmt --check` → `moon check --deny-warn` → `moon test` → 依赖审计及其自测 → L4 离线基准阈值 `moon run src/eval --mode bench` → 可选覆盖率棘轮 `--coverage-max N`）。CI 不另设重复检查。
- **开发期禁真实模型 API 与外部网络**，只用 L0/L1 离线测试 + Recording/Replay 假实现；真实 provider 验证需用户授权与预算上限。
- **文档纪律**：`docs/` 只放长期有效文档；交付记录/任务书/临时计划不进 `docs/`（写提交信息/任务板即可）。行为变化同步更新 `docs/wiki-generation-design.md` 与 `docs/project-status.md`；规范条款变化走 ADR + 版本同步；门禁/工作流变化同步 `AGENTS.md`、`docs/development-guide.md`、README 与 `SKILL.md`。

## 开发组织（任务与评审）

- **一任务一包 / 写域隔离**：任务写域先声明（DSH 会话用任务板 `team_task_*` 的 `write_scopes`，其他会话在任务说明中明确列出路径/包），不得越界；`moon.mod` 与共享接口面保持单写者。
- **契约先行**：依赖上游冻结契约（`.mbti` + L0 契约测试）；契约不符置 `blocked`，不得自行改契约。
- **门禁是唯一裁判**：提交/CI 检查单点 = `moon run scripts/gate.mbtx`（内部含同步检查、fmt/check/test、依赖审计及自测、L4 基准、可选覆盖率棘轮），不自建检查脚本；CI 仅额外做 native build 验证。
- **评审与作者分离**：评审者只产 `review.md`，不改源码。
- 详细流程、测试夹具与提交纪律见 [docs/development-guide.md](docs/development-guide.md)。

## 目录速览

| 路径 | 内容 |
|---|---|
| `src/core/**` | 纯领域：model、inventory、graph、plan、retrieval、context、document、change、reporting |
| `src/app/**` | usecases（编排）+ runner（DAG/预算/取消/事件/发布事务） |
| `src/platform/**` | local（fs/http/lock/journal）、git、model_*、embedding 适配器 |
| `src/api/**` | session（公共入口）、spi（4 类可替换 SPI + 假实现） |
| `src/cli/**` | 参数/退出码/NDJSON/产物物化；`src/eval/**` 离线评测二进制；`src/mw/**` 薄入口包 |
| `benchmarks/` | 离线微基准（`moon bench`），不进入产品依赖闭包 |
| `scripts/*.mbtx` | gate / audit_deps 门禁、release 发布构建 |
| `docs/` | 长期文档（索引见 `docs/README.md`） |
| `.trae/skills/` | 项目技能 `moonwiki-dev`（唯一副本） |

## 当前状态（代码/证据快照 2026-12-22；文档基线 2026-12-22；最新发布 0.1.9 / 2026-12-21；当前 main 含未发布 ADR-032、ADR-033 Phase 0–5 离线实现、ADR-034 文档同步与 ADR-035 默认切换预注册/真实评测执行（36 样本，关键门槛失败/未验证）/不切换裁决及离线兼容矩阵；默认仍 `llm`/协议/state/并发不变，完整真实模型/L4 矩阵仍待验证）

- 版本 `0.1.9`（`moon.mod` / `CLI_VERSION` 同步；含 ADR-025 清单上限语义/`.qoder` 过滤、ADR-026 输出预算校准/失败隔离、ADR-027 compact 有效完整性契约与 strict 统一、ADR-028 逐次调用归因/ledger v2/覆盖率比例、ADR-029 G-MODEL 多进程隔离 worker 设计裁决（未启用并发）、ADR-030 页面身份强制注入与报告 JSON 修复、ADR-031 本地 Git commit 传播与本地修订选择口径；product-spec v1.8 / system-architecture v2.8；已随 0.1.9 发布到 mooncakes，2026-12-21，registry checksum `2b17c115343b9067cd8ceb100197fd7d7efd1f6ffcaf84951c6a0348a2ca2d36`；`moon install hnlyxiaobing/moonwiki/src/mw@0.1.9` 安装成功、`mw version` = `moonwiki 0.1.9`；v0.1.9 annotated tag 已推送，GitHub Release v0.1.9 已发布三平台归档 + SHA256SUMS（2026-12-21，release.yml run 50858414020）；本地 `release.mbtx -- all` 归档验证通过；门禁 `version sync 0.1.9` / test 2050 passed）。
- 历史版本 `0.1.8`（`moon.mod` / `CLI_VERSION` 同步；ADR-022/023/024 已随 0.1.8 发布到 mooncakes，2026-12-21，registry checksum `32a0782777706d3f609956cc274c1cd2e09590744928e688037aefa8517f025e`；`moon install ...@0.1.8` 安装成功，`moon run src/mw -- version` 输出 `moonwiki 0.1.8`；v0.1.8 annotated tag 已推送，GitHub Release v0.1.8 已发布三平台归档 + SHA256SUMS（2026-12-21，release.yml run 50751211330 全部成功）。关键裁决已落地：ADR-008 C1+C2 系统图主图、ADR-010（唯一 PageJson + 渲染引用审计 + Markdown 退役）、ADR-011（提示词声明页内契约 + 扣留诊断后缀）、ADR-012（截断诊断/输出预算/空壳页/13 DocKind/L4 基准）、ADR-013（页面身份/厚包拆页/thin 阈值配置化/`structure@2`）、ADR-014（标题边界切块/符号引用图/C2/过滤规则）、ADR-015（其他模块索引/可见性/真实 `--scope changed`/非 Git 本地快照）、ADR-016（state 引用策略/remote/人工修改闭环/旧扁平布局告警）、ADR-017（源码引用占比 60% 门禁/审计边界/审计基准）、ADR-018（结构化摘要信任边界）、ADR-019（G-BULK/G-HANDOFF/C0/Q1/预算账目；G-MODEL BLOCKED）、ADR-020（预构建 BM25 搜索/CJK 分词）、ADR-022（契约驱动输出预算/能力声明/逐页有界自适应恢复/信任硬门禁与完整性软质量分级/auto 与 dry-run 不伪装失败）、ADR-023（opt-in `--planning llm` 受限编辑规划：候选知识单元选择→系统校验/规范化/确定性展开/冻结与复用/失败回退；默认 deterministic 不变）、ADR-024（块字段契约单一真源与提示词修正/精确 `paragraph.evidence_ids`→`claim(fact)` 受限规范化+warning/`--lang` 进入提示词与章节标题/内容无关 `malformed-json` 诊断与定向修复；预算系数与阈值保持 ADR-022 不变）、ADR-025（单文件读取上限只约束 eligible 文件/仓库级 caps 仍覆盖全部上报文件/`.qoder` 归入 tooling 证据跳过且本仓库 `.moonwiki.toml` 以 `repository.exclude=[".qoder/**"]` 收窄清单/self-run 在含 2.47MB metadata 的 HEAD 下通过）。
- 当前协议 token `page-json@1+citation-render@1+structure@2`；旧 token（含 `page-json@1+citation-render@1`）走旧协议自动全量重生成/人工修改 `--force` 门。
- 文档基线（2026-12-22，ADR-021～035）：[docs/product-spec.md](docs/product-spec.md) v1.11 与 [docs/system-architecture.md](docs/system-architecture.md) v2.11 已受控更新（ADR-034 同步 ADR-033 Phase 0–5 落地状态与文档收敛；原 `docs/temp/` 已并入长期文档并删除）；ADR-035 已预注册默认切换评测协议、实现离线兼容矩阵 `src/cli/generator_compat_test.mbt` 并执行预注册真实评测（36 样本 = 24 模型 + 12 deterministic；关键门槛失败/未验证，裁决不切换，默认仍 `llm`；预算 378,509/1,600,000；ledger 51 条含 `adr035_*` 35 条与第 16 条非授权事故记录，另有 1 条无 report 失败在 ADR/project-status 披露），未改变基线条款/版本；实现细节真源为 [docs/wiki-generation-design.md](docs/wiki-generation-design.md)，状态/已知限制/`unverified` 只维护在 [docs/project-status.md](docs/project-status.md)。
- 当前门禁结果、测试数、发布与附件状态、已验证证据、已知限制、`unverified` 清单与下一步只维护在 [docs/project-status.md](docs/project-status.md)（§1 快照、§4 证据、§5 限制、§6 unverified、§7 路线图）；对外表述不得越过 §5/§6。
- 真实模型复跑建议在可信用户配置声明 `model.max_output_tokens`（或显式 `--max-output-tokens`），并记录 `truncated-output`/400/自适应恢复/compact/扣留计数；2026-12-21 已按用户授权用 `deepseek-chat` 做有限真实模型验证（编辑规划 3/3 accepted、真实 plan 复用+8192 单页非 strict validate/引用审计通过、strict 因偏短 exit 6、默认/3072 预算发现截断与 paragraph 携带 `evidence_ids` 的 strict PageIr 违规；ADR-024 修复后同夹具 fresh 复跑 en/zh 各 3 accepted/0 failed、0 malformed-json、英文正文生效、en strict validate exit 0、zh strict 仍因 compact 估算 `contract_too_short` exit 6，两轮合计 43,636 tokens ≤ 60k 授权上限），结果与边界见 project-status §4/§5/§6；完整 provider 恢复率与通过率、外部 3 仓库 L4 基准、G-MODEL 并发（BLOCKED）仍 `unverified`/待另立 ADR；详见 project-status §5–§7；2026-12-21 阶段 2 Ark `doubao-seed-2.1-pro` 受控运行（3 包含夹具 zh×2/en、缓存写+命中、planning llm、合成 S zh 共 7 条新 ledger v2 记录；jq 公开仓库尝试被背景墙钟上限终止并保守计 unknown）与预算/边界见项目状态 §4/§6 与 `benchmarks/real_model_runs.jsonl`。
- 缓存与生成器（ADR-033 Phase 0–5，离线实现）：模型响应缓存 + `--no-cache` 已实现（用户 OS 缓存目录 `moonwiki/model-cache`；owner-only；完整身份键、put-if-absent、损坏 warning miss、命中不重复计费）；`hybrid`/`deterministic` 另用确定性编译缓存（`moonwiki/deterministic-cache`，独立内容键/严格记录/16 MiB/损坏重编译，`--no-cache` 同时关闭两套）；`--generator llm|hybrid|deterministic` 默认 `llm`（`--generator llm` 回滚开关）；embedding 缓存仍未实现。设计见 `docs/wiki-generation-design.md` §5.7/§5.10–§5.13，证据与未验证项见 project-status §4/§6。
- 未做/后续：ADR-033 Phase 0–5 已离线实现（默认 `llm`/协议/state/发布/并发不变；ADR-035 预注册真实评测已执行但关键门槛失败/未验证，默认切换未批准；人工 rubric/语义断言/每槽位 ROI/费用/墙钟部分 `unverified`；后续切换需用户批准的独立 ADR + 修复问题后重新预注册；槽位级/增量槽位缓存未启用）；G-MODEL 有界并发（ADR-029 设计裁决，未启用/无 `--concurrency`）、完整真实 provider/3 仓库 L4 基准（阶段 2 子集已写入 ledger，完整矩阵 `unverified`）、真实模型下的编辑规划质量/服从性/成本验证（ADR-023 已落地离线 opt-in；默认 deterministic auto 10/18/25 保留为兼容档位）、逐页渐进发布/跨 update 外层预算/低质量页 `--improve`、厚包阈值配置化/符号簇拆分、v0.2 插件/embedding；详见 project-status §5–§7。
- 工程坑位（新会话必读）：
  - `moon fmt --check` 必须**项目级、不带路径参数**；共享 git index 下提交用 `git add <具体文件> && git commit --only -- <具体文件>`，禁 `git add -A` 与历史改写。
  - 清单上限语义（ADR-025）：`max_file_bytes`（2 MiB）只约束 eligible 文件；仓库级 `max_files`/`max_total_bytes` 仍覆盖全部上报文件。IDE 生成的 `.qoder/repowiki`（metadata >2MB）不是项目源：已归 tooling 证据跳过并由根 `.moonwiki.toml` `repository.exclude=[".qoder/**"]` 收窄；不要为让它“变绿”删除并提交产物或调大默认上限，self-run 测试读当前 HEAD（提交后才检验新 HEAD）。
  - 全仓 `moon test` / `moon run scripts/gate.mbtx` 前先设隔离 TEMP（推荐独立外部目录，如 `$env:TEMP = Join-Path $env:LOCALAPPDATA "Temp/mw-gate"`）；把 TEMP 放在仓库 `_build` 内可能受 TGitCache 干扰真实 git 测试；`_build` 有文件锁，多个 agent 不要并发构建/测试。
  - 同步 provider/HTTP/模型缓存桥**不得**在 `async` 上下文调用（单进程单 event loop，嵌套会 Windows fail-fast `0xc0000409`）；这也是 G-MODEL 并发被 BLOCKED 的原因。
  - **实际 CLI 模型预检陷阱**：`mw generate/update` 省略 `--model/--provider` 时会读取本机用户级可信配置 `~/.moonwiki/config.toml` 并可能发起真实模型调用（即使仅做离线冒烟）；离线 CLI 验证只用 `--generator deterministic`（零模型）或 Fake/Recording 测试接缝，真实 `hybrid`/`llm` 调用须有明确授权与预算上限并写 ledger；ADR-035 的事故记录见 project-status §4。
  - `platform/git` 含 native C stub（目录扫描/读取、git stdin 批读取、发布锁）；真实本地/非 Git 目录与批量测试需 native 目标（项目 `preferred_target = native`），不要用 `--target wasm-gc` 检查该包。
  - Windows 上测试进程 fail-fast 可能弹 WER 框卡住门禁；可选（可逆）设 `HKCU\Software\Microsoft\Windows\Windows Error Reporting\DontShowUI=1`，调试完删除该键即可恢复默认。
  - CI 安装用官方 `cli.moonbitlang.com` 脚本；Windows runner 已预装 MoonBit 时必须跳过安装（否则替换 `~/.moon/bin` 会被拒绝）。
  - release 归档在 POSIX 上必须 `chmod +x` 暂存文件（`copy_file` 不保留可执行位），否则自检 `cannot run .../mw`。
  - 编辑 `docs/` 请先读 `docs/README.md` 的职责约定；规范级变更走 ADR（`docs/decisions.md`）+ 基线版本同步，状态/证据只维护 `docs/project-status.md`，不得把未实现写成现状。
  - 项目技能唯一副本位于 `.trae/skills/moonwiki-dev/SKILL.md`。
  - 真实模型运行记录：每次获授权真实模型运行后，必须用 `moon run scripts/record_model_run.mbtx -- <run-dir> --label <label> [metadata flags] --append benchmarks/real_model_runs.jsonl` 追加结构化记录（schema/字段口径见 `benchmarks/real_model_runs.schema.json`）；记录配置、预算与 token/费用口径、阶段/逐页耗时、重试/扣留、校验/引用/覆盖等，不记录凭据、只追加不覆盖；该 ledger 是后续预算与性能优化任务的数据源。
