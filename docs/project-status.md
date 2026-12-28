# MoonWiki 项目状态（2026-12-27）

本文只维护当前状态、已验证证据、已知限制、`unverified` 与下一步；历史决策查 [decisions.md](decisions.md)，契约/实现细节查受控基线与 [wiki-generation-design.md](wiki-generation-design.md)。

## 1. 快照

- 最新发布 **v0.3.1**（2026-12-27）：GitHub Release `v0.3.1`（run 52122297547，attempt 4；三平台归档 + `SHA256SUMS`）、mooncakes `moon install hnlyxiaobing/moonwiki/src/mw@0.3.1` 安装验证 `moonwiki 0.3.1`；承载 M1–M5（ADR-069～076）。上一版 `v0.3.0`（2026-12-26，run `51899668664`；Homebrew tap `441dd966`/Scoop bucket `37bc81f1` 已更新，Winget 不向第三方仓库提交 ADR-063）；更早 `0.2.2`（run `51765277889`）。
- 受控基线：`product-spec v1.34` / `system-architecture v2.34`（ADR-001～077，索引见 [decisions.md](decisions.md)）。
- 当前契约不变：默认 `llm`、协议 token `page-json@1+citation-render@1+structure@2`、state v1、`api:spi@v2`、串行与 G-MODEL=1、六 `model.*` 可信键；`mw search` 默认排序为查询时 `field_code`（历史 `baseline`/`path-code` 诊断 profile 保留），`--structure-coverage` 默认仍 legacy；M5-1 embedding 决策门为 No-Go（ADR-075，见 §4/§7）；Homebrew/Scoop 清单未随 0.3.1 更新（待外部仓库提交授权）。
- 最新完整门禁（外部 TEMP）**PASS**：`moon test` **2377 passed / 0 failed**（`src/cli` 296、`src/core/graph` 111、`src/core/plan` 94），`moon fmt --check`、`check --deny-warn`、依赖审计 26 packages/0 violations、L4 离线基准通过；覆盖率棘轮默认 SKIP；`node --test editors/vscode/test/*.test.js` 34/34；`examples/quickstart` 离线示例通过（generate / validate --strict / search / index rebuild）。

## 2. 已实现

- **核心契约与生成**：唯一 PageJson（`page-json@1+citation-render@1+structure@2`）、13 DocKind、证据白名单与渲染引用审计、硬门禁/完整性分级、源码引用占比 60%、确定性页面计划与 `--planning llm` 有界规划、`--generator llm|hybrid|deterministic`、厚包拆页、结构信号页、`other-modules`、`--structure-coverage legacy|complete`（opt-in，默认 legacy）、范围收缩、`--single-file`、release 事务与人工修改保护。
- **状态/预算/安全**：仓库 `.moonwiki.toml` 不可信白名单；用户级仅六 `model.*` 键；凭据只以环境变量名进入内存；模型/确定性缓存（OS 目录、owner-only、损坏 miss、`--no-cache`）；逐次 reserve/settle 与 unknown 记账；ledger v1/v2/v3；分层超时、画像告警、3 次熔断；opt-in `--concurrency 2..4` 原生 worker（默认 1）。
- **检索/覆盖率/观测**：预构建 BM25+CJK 索引与 `hit_details`（查询时 additive `symbol`）；查询时 `field_code` 确定性字段/精确匹配加权（路径/标题/精确路径/符号声明/精确短语，索引字节不变，ADR-076）；符号图（MoonBit/JS/TS/Go/Python/Java/Vue SFC 子集）；`report.json`/`coverage.json`/`scope.json` 确定性格式；`graph_analyzed/eligible_code` ≥90% 目标口径；L4 离线基准与 `scripts/gate.mbtx`。
- **0.3.0 已发布能力**：`mw mcp` 只读 stdio MCP Server（`search`/`read`/`coverage`，零模型零网络零写）；`mw init --ci github|gitlab|github-refresh|gitlab-refresh` 离线模板；多仓库工作区只读聚合（`mw workspace search|coverage`、`mw mcp --workspace`，不可信 `.moonwiki-workspace.toml`）。
- **0.3.1 新增 M1（ADR-069）**：pyproject/Gradle/MoonMod 依赖识别子集；`--source-username` 与仅 HTTPS 远程源前置协议错误（SSH/git@/git:///http 拒绝）；search/MCP/workspace `hit_details` additive `symbol`。
- **0.3.1 新增 M2（ADR-070～072）**：产物/schema 契约边界 [artifact-contracts.md](artifact-contracts.md) + `docs/schemas/artifacts.schema.json`；真实页面依赖 DAG（Overview→Architecture→module summary producer，环保护/并发等价）；opt-in `--structure-coverage legacy|complete`（默认切换待决策）。
- **0.3.1 新增 M3（ADR-073/074）**：VS Code 第 6 命令 `moonwiki.search`（零模型只读检索）；离线 VSIX 打包 `packaging/package_vsix.js`；`scripts/mcp_stdio_check.mbtx`；MCP 保持只读 `search`/`read`/`coverage` 边界。
- **0.3.1 新增 M4**：`scripts/m4_offline_matrix.mbtx` 离线验收矩阵与回归；计划期拒绝 slug 归一化冲突（`posts`/`_posts` 等冲突在 `generate`/`update` 零模型零写入 exit 2 拒绝，`src/core/document/page_path.mbt`、`plan_page_path_conflict`）；产物发布失败时 `--json` `run_finished.exit_status` 报实际退出码。
- **0.3.1 新增 M5（ADR-075/076）**：embedding 决策门维持 No-Go；`mw search` 默认查询时 `field_code` 确定性字段加权（路径/标题/精确路径/符号声明/精确短语；索引字节与 `content_digest` 不变），根 `.moonwiki.toml` 排除 `benchmarks/bm25_qrels*` 并修复 TOML 数组项空格引号解析（详见 §4）。

## 3. 质量优化批次

2026-12 历史质量优化批次已收口并随 0.1.9 发布；细节见 Git 历史与 [decisions.md](decisions.md)。

## 4. 已验证证据

- **v0.3.1 发布与验证（2026-12-27，ADR-077）**：`gate.mbtx` PASS（`moon test` 2377 passed / 0 failed、依赖审计 26 packages/0 violations、L4 离线基准）；示例 `examples/quickstart` 用发布版 `mw 0.3.1` 实测 `generate`（2 pages accepted、partial false）→ `validate --strict`（`is_ok: true`）→ `search "greeter_fn_0_1" --json --limit 3`（hits=3、`index_source=prebuilt`、`hit_details` 含 `symbol`）→ `index rebuild --json` 均 exit 0；`node --test editors/vscode/test/*.test.js` 34/34；`node packaging/package_vsix.js --self-test` OK，`packaging/dist/moonwiki-0.3.1.vsix` 20,795 bytes / SHA-256 `695abad6a78632a02065dc431ceecdc20afa33839d520675d044484375a99e4d` / 7 entries；GitHub Release `v0.3.1`（run **52122297547**，attempt 4；前 3 次 macOS arm64 hosted runner 排队 15 分钟未分配被 GitHub 取消，第 4 次成功）三平台归档 + `SHA256SUMS`（macOS arm64 `f3277ba1a842a114754469b355679429b01147c4f683e05f3e1711466ab87888`、Windows x86_64 `5d5995d1aa6dca41a10d4f9583bf849ef450e17b510cc2dd1d33bac710dd6837`、Linux x86_64 `4f9dcac9d10edf110395ebc342038dce1821072868fea7c0ba052e22043b02f7`）；CI run 52122289205 三平台 success；mooncakes `moon install hnlyxiaobing/moonwiki/src/mw@0.3.1` 安装验证 `moonwiki 0.3.1`；离线渲染 5 清单成功（`render_manifests.py --self-test` OK），未向外部 Homebrew tap/Scoop bucket 提交（待显式授权；Winget 不提交 ADR-063）；本机无 brew/scoop/winget，实际安装、macOS 签名/公证与 Marketplace 上架仍 blocked/unverified。
- **离线门禁与验收矩阵**：`gate.mbtx` PASS（见 §1）。`scripts/m4_offline_matrix.mbtx` 9 项 PASS（多语言 monorepo generate+strict validate+产物、重复运行快照字节一致、范围收缩、`--single-file`、update dry-run 与实际依赖闭包一致、人工修改保留/`--force`、`--scope changed` state 门禁、无 state dry-run 提示且零写、index rebuild 确定性 + search `hit_details.symbol` + 损坏索引回退）。既有脚本通过：`offline_fault_matrix_check` 12/12；`mcp_stdio_check` 单仓 33 + workspace 13 响应、零写、exit 0；`worker_windows_regression` c1/c2/c4 max_active 1/2/3；`local_acceptance_check` `all_passed=true`（loopback，非真实模型）；`offline_large_fixture_check` 3,005 文件 PASS（generate 3.5s、validate --strict 1.1s、index rebuild 1.0s、prebuilt search 73ms，本机单次）。`scripts/release.mbtx -- all` PASS（本地归档 `9528f5c5...dae3`、解包校验与离线 dry-run `plan_total=2`）。
- **确定性检索/覆盖率（零模型）**：60 查询 qrels baseline R@1/5/10=31.67/58.33/65.00%、MRR@10=43.03%；路径/测试先验加权后 60.00/78.33/83.33%、MRR 67.87%（索引字节/`content_digest` 不变）；纯释义诊断子集与 holdout 均 0（`--embed` 裁决 No-Go，ADR-049）。大仓 `graph_analyzed/eligible_code`：etcd 94.13%、typer 99.08%、pinia 98.85%、dubbo 99.90%、vite 99.43%、solid 96.96%、trpc 98.90%、moby 98.38%。
- **M5-1 检索决策门复现（2026-12-27，离线零网络零模型）**：现有 `.moonwiki/index/bm25` 为旧快照（1859 块，`fnv1a32:6d8e83b4`），与 qrels 声明（1710 块，`fnv1a32:5ed9cf6e`）不一致；当前 HEAD `7856e20` 重建索引为 1921 块/`fnv1a32:3bdd251e`，仍不一致，且 qrels 50 个声明行区间中 16 个在当前文件越界（5 个唯一文件）。当前索引包含 `benchmarks/bm25_qrels*.json` 评测文件导致查询文本自匹配（top-1 常为 `benchmarks/bm25_qrels.json`）：现有索引 baseline→path-code R@1/5/10=18.33/46.67/63.33%→41.67/68.33/80.00%，重建索引 18.33/46.67/61.67%→41.67/68.33/80.00%；纯释义子集（4）与 holdout（12）两 profile 均 0%。该重跑受索引漂移与自匹配污染，不作为产品级质量证据；历史 ADR-044/055 数字仍只绑定历史语料，`--embed` 维持 No-Go（ADR-075）。
- **确定性检索字段加权（ADR-076，零模型）**：根 `.moonwiki.toml` 已排除 `benchmarks/bm25_qrels*` 评测夹具，HEAD `7856e20` 语料隔离快照重建为 1899 块（`fnv1a32:d42545f9`）且不自匹配；修复仓库 TOML 数组项空格引号解析。隔离快照路径级诊断（qrels 行号仍历史绑定，16/50 越界）：baseline→path-code→field-code R@1/5/10=21.67/55.00/66.67%→65.00/78.33/81.67%→80.00/81.67/81.67%，MRR=35.74%→70.83%→80.83%；field-code 的 path 与 error-string R@1=100%，symbol R@1=100%；zh 自然语言、paraphrase 子集（4）与 holdout（12）仍全 0。索引字节/`content_digest`/`baseline`/`path-code` 历史 profile 与 MCP 零模型零网络不变；该结果为确定性诊断，非真实用户查询质量/成本证据。
- **真实模型历史（授权、非统计；ledger 只追加不记凭据）**：早期 DeepSeek 3 包 en/zh 各 3 accepted；Ark 长页 `fatal_protocol`；ADR-039 `glm-5.3-flash` c1/c2/c4=3/4、4/4、4/4；ADR-035 预注册 36 样本门槛失败→不切换默认 `llm`。2026-12-23 Phase 2（单样本，ledger 12 条，会话含 judge 耗 4,136,628/5,000,000 tokens；无价格表，成本 `unverified`）：S/M/L 墙钟 619.5/1677.4/3977.6s（均未达）；页数 6/9/11（M/L 未达）；tokens 126,544/378,351/899,124；strict validate S/L exit 0、M exit 6（源码占比 4975bps）；旧 `analyzed/eligible` 覆盖率 27.84%/19.52%/9.34%（历史口径，不与 `graph_analyzed/eligible_code` 混比）；固定 rubric 78.75/74.17/76.59 达标但仅样本页重复（方差 0 不代表稳定），support 0.971–1.0；人工抽样未执行。AC-1 `pallets/click`@`656c391b`（deepseek-chat）plan 3/accepted 2（`overview` 因 `citation_id_leaked` 扣留）、partial exit 0、57,737 tokens，仅 2 页有告警；AC-4 无变化 0 调用/人工保留，1% 变更 16,219 tokens/11.9s（5%/20% 未跑）；AC-5 真实 exit 5 未观察到、AC-2/AC-10 真实环境未验证；G-MODEL click：deepseek-chat c1≈25.7s/c4≈21.3s 均 3/3 accepted（≈1.21×，token 稳定 ±2%），glm-5.3-flash 高方差且截断主导（915–930s/630.8s/826.6s/396.1s），多仓/外网故障未覆盖。
- **≤200k 探针与 R1–R4（ADR-046/054/059/060）**：GLM 探针 91,157/200,000 tokens（默认推理 92% 截断，`low` ~1 token）；R1/R2/R3 均 exit 3（53/59、58/59、58/59，耗 900,878/920,578/1,052,091 tokens）；R2 唯一 fail 为 S support 0.9191 vs 1.0（ADR-054 修复 judge 证据窗口）；R3 唯一 fail 为 S GLM `packages/size-check`（ADR-059 改为每页 3 回合内最多两次定向修正）；**R4 1,085,525/2,000,000 tokens、exit 0、59/59 全过**（S/M rubric 78.25/78.25/74.7727/77.5、support 0.9882/0.9516/0.9870/0.9741，`unknown=0`，后续 5M 剩余 3,914,475；S GLM 墙钟 267.2/366.2s 仍超 120s 观察目标）；成本仅价格表估算，真实账单/人工/L 级仍 `unverified`。
- **发布与分发验证**：0.2.2 与 0.3.0 三平台 Release + mooncakes 安装通过；0.2.2 官方 VS Code 1.151.1 真实 Extension Host 五命令/SecretStorage/取消/NDJSON 逐行刷新验收通过；0.3.0 `--embed` No-Go、默认生成器/协议/state 不变；本机无 brew/scoop/winget 与 Apple 凭据，实际安装与 macOS 签名/公证 blocked/unverified；Marketplace/Open VSX 未上架。
- **M4-2 真实环境验收（2026-12-27，授权小样本，零凭据落盘）**：公开远程仓库 deterministic generate（零模型）：GitHub `octocat/Hello-World` `7fd1a60b...` exit 0（1 页）、GitLab `gitlab-examples/nodejs` `892a1f16...` exit 0（1 页）、Gitee `mirrors/gin` `78e23777...` exit 0（2 页）；`--source-links remote --source-base` 生成远端链接，缺 base exit 2；带 userinfo URL exit 3 且不回显口令；缺失 `--source-token-env` exit 2；`validate <远程 URL>` exit 3（adapter 不支持远程源）。真实模型 `deepseek-chat`（用户级可信配置、`--max-tokens` 硬上限、`--max-output-tokens 8192`、`--no-cache`、`--planning deterministic --generator llm`）：2 页夹具 smoke exit 0（2/2 accepted、17,372 tokens=11,584 in/5,788 out、citation valid 100%、source ratio 7037 bps、`validate --strict` exit 0）；编辑单文件后 targeted `update` exit 0（2 页、27,352 tokens、overview 1 次 `malformed-json` 重试恢复、`validate --strict` exit 0）；记录追加 `benchmarks/real_model_runs.jsonl`（87→89 行，labels `m4_smoke_deepseek_fixture`/`m4_update_deepseek_fixture`；首条 smoke 未保存 `run.stdout.ndjson`，日志派生字段 exit_status/attempts 为 null，第二条完整且 `strict_validate_exit=0`；无价格表成本 0，真实账单 `unverified`）。CI 模板四模式 release CLI 本地生成 7 文件、版本/归档/SHA256SUMS/无凭据/refresh `MOONWIKI_TOKEN`+`[skip ci]`/幂等全部通过。VSIX 重打包 20,741 bytes、SHA-256 `da723f2a...821b`；隔离 profile 下 Qoder CN 1.46.0（`44fa1493`）与 Trae CN 1.107.1（`a3c9d922`）安装并列出 `moonwiki.moonwiki@0.3.0`；官方 Microsoft VS Code 当前环境未安装，官方 Host 未本轮复跑（沿用历史 1.151.1 结果）；未找到可无头调用的第三方 MCP 客户端。

## 5. 已知限制

- 厚包阈值未配置化；根清单仓库默认（legacy）无独立 Architecture；`--structure-coverage complete` opt-in 且默认切换未决定；符号图为多语言行级子集，复杂语法/模板表达式未全解析。
- 产物契约是文档 + 最小 JSON Schema，不是运行时校验器；schema v1 additive，BM25 物理格式独立 `format_version`。
- `validate` 仅支持本地源；slug 归一化页面路径冲突在计划期直接 exit 2 拒绝且不自动改名；审计校验 id/路径/内容指纹/label/anchor，不逐字复核行区间；remote 链接需显式 base。
- 源码占比/完整性默认 advisory，`--strict-quality`/`validate --strict` 才阻断；≥90% 目标分母是 `graph_analyzed/eligible_code`（`graph_analyzed_ratio_bps` 仍用全 eligible，report hash 不含新分母）。
- MCP 仅 stdio 只读三工具，无写工具/HTTP/SSE/Streamable HTTP/resources/prompts；workspace 仅只读聚合、不做联合 Wiki/不写工作区状态/不读成员 state/不伪造全局 commit、成员搜索串行；`--embed` No-Go（ADR-049/075），向量缓存/mkdocs.yml/槽位缓存/跨 update 预算/`--improve` 未实现。
- 缓存命中率/ACL/损坏恢复仅离线覆盖；`generated_at` 占位/phases=0 为契约保留；`--concurrency` 默认 1；真实账单/人工盲评/L 级与多仓统计仍缺证据。
- 非 Git 本地目录若把 `out`/`.moonwiki` 放进源目录，后续快照会纳入生成产物；M1 仅实现 pyproject/Gradle/MoonMod 保守子集，requirements.txt/Pipfile/setup.py/poetry.lock 不解析；远程仅通用 HTTPS Git URL（SSH 需另行设计），私有/认证链路未测。
- VSIX 未签名、未上架 Marketplace/Open VSX；Qoder/Trae 仅验证隔离安装与列表，未运行其 Extension Host；CI 模板仅本地生成校验，未实际运行远程 CI/下载资产；网络代理/CA 仅离线 fail-closed 与 loopback 证据。
- M4-2 真实模型仅 2 页小夹具 smoke + 单次 update 的链路/重试/ledger 证据，不是质量、成本或统计证据。
- 检索评测夹具已从根 `.moonwiki.toml` 排除（`benchmarks/bm25_qrels*`），重建当前索引不再自匹配；但历史 qrels/holdout 声明 digest 与当前快照不一致且行号随源码变更过期（16/50 越界），重生成前只可作路径级诊断。

## 6. unverified

- 真实模型多仓/重复样本统计、真实账单与订阅摊销、人工抽样/盲评/一致性、repowiki 对比、逐槽位 ROI、L 级真实模型（后续 5M 未用于 L）、ADR-022/059 真实收益；G-MODEL 多模型/多仓/更高并发与真实外网故障；企业代理+CA/内网网关真实环境。
- 私有/认证远程 HTTPS 仓库（需 `GITHUB_TOKEN`/`GITLAB_TOKEN`/`GITEE_TOKEN` 与隔离私有测试仓）；真实 CI 远程流水线（`gh` token 无 `workflow` scope、无 GitLab token/runner）与生成模板在远端下载 Release 资产；remote 生成产物 `validate --strict` 复跑（validate 不支持远程源）。
- 真实大仓依赖解析覆盖；3000+ 索引/Q1 与大页面审计内存/更大规模基准、真实模型性能/延迟；真实故障矩阵（kill/断电/磁盘满/Windows ACL）；`--strict-quality` 默认切换后成本/质量影响。
- 0.3.1 Homebrew/Scoop 清单未更新（未获外部仓库提交授权）；包管理实际安装（无 brew/scoop/winget）；macOS 签名/公证（无 Apple 凭据）blocked；Marketplace/Open VSX 上架；官方 Microsoft VS Code Host 本轮复跑（当前环境无 VS Code，沿用历史记录）；Qoder CN/Trae CN Host 激活与 Linux/macOS 真实 Host 复验；`vsce` 上架审计与图标/CHANGELOG；第三方 MCP 客户端互操作（未找到无头客户端）。

## 7. 下一步

1. **真实模型与评测**：新的统计性/对照实验须独立预注册、授权与预算上限；优先补私有远程、真实 CI、企业网络与人工评审证据；L 级/新能力真实收益不得用有限样本宣称达标。
2. **`--embed`（ADR-049/075 No-Go）**：保持不实现：不加 `embedding.*` 可信键、不启用 `vectors.bin`/embedding 缓存/混合检索、不改 `--embed` 拒绝语义与 MCP 零模型/零网络。重新评估触发条件：获得真实用户查询样本（或经预注册、隔离 qrels 自匹配的更大独立 holdout）证明显著且用户可感知的语义检索短板，且确定性路线（路径/标题/符号/错误串字段加权、CJK 分词/查询规范化、文档-代码关联、符号图、索引范围）已验证不足以弥合；同时需要用户对独立 `embedding.*` 可信配置、费用/预算与隐私边界的明确授权，以及离线可测的 provider/缓存/迁移方案。
3. **分发与发布**：0.3.1 已完成 GitHub Release 与 mooncakes 发布；Homebrew tap/Scoop bucket 的 0.3.1 清单未更新（外部仓库提交需显式授权）；实际安装/签名/公证/Marketplace 仍 blocked/unverified；Winget 不向第三方提交；G-MODEL 默认保持 `--concurrency 1`。
4. **下一版本候选**：0.3.1 已收口 M1–M5；M2-2 `--structure-coverage` 默认仍 legacy，切换前离线评估小仓契约长度/页数/成本并另立 ADR；`--embed` 维持 No-Go（ADR-075），重新评估需满足其触发条件。
5. **v1.0 筹备**：真实基准、索引/CLI 契约冻结评审、VS Code Marketplace 上架（publisher 身份/打包审计/隐私声明）、企业网络兼容矩阵；均按 ADR-021 另立 ADR，不夹带默认协议/state 变更。
6. **文档治理**：以本索引单一真源为准；删除过时验收台账后，新证据只写本文件 §4/§6 与 `decisions.md`，不再维护多份状态清单。
7. **检索评测复现性**：根 `.moonwiki.toml` 已排除 `benchmarks/bm25_qrels*` 并修复 TOML 数组解析；后续扩充/重跑 qrels 需重新生成当前快照 digest 与有效行区间，并优先收集真实用户查询样本；未获得代表性样本前保持 `--embed` No-Go；`src/eval --mode bm25-qrels` 现默认对 digest 不匹配向 stderr 告警，传入 `--strict-qrels` 直接 exit 1。
8. **已知缺陷跟踪**：`model.temperature` 固定 `Some(0.0)` 对仅接受 `temperature=1` 的网关（如既有探测记录的 `kimi-k3.1-pro`）会 400（2026-12-28 审计 BUG-021，仍在 `generate`/`hybrid`/`planning` 三处）；需按 `ModelProfile` 温度能力或可信覆盖方案修复并同步缓存键。其余 2026-12-28 审计确认项按 [development-optimization-plan-2026-12-28.md](temp/development-optimization-plan-2026-12-28.md) 分批跟踪。
