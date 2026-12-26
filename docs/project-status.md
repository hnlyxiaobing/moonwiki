# MoonWiki 项目状态（2026-12-26）

## 1. 快照

- 当前版本 `0.2.2`（2026-12-25 发布）：mooncakes `@0.2.2` 验证 `moonwiki 0.2.2`；GitHub Release `v0.2.2`（run **51765277889**）三平台归档+SHA256SUMS；Homebrew tap `d78dbe57`、Scoop bucket `64dd60c3` 已提交，Winget 外部 PR #517036 已关闭撤回（ADR-062/063）。上一版 `0.2.1`（run 51756953852）、`0.2.0`（run 51482126419）、`0.1.9`（run 50858414020）。
- 受控基线 `product-spec v1.28`/`system-architecture v2.28`（ADR-001～067；ADR-065 实现 `mw mcp`、ADR-066 实现 `mw init --ci` CI 模板、ADR-067 实现多仓库工作区只读聚合与 MCP workspace 模式）。默认 `llm`/协议 token `page-json@1+citation-render@1+structure@2`/state v1/`api:spi@v2`/串行与 G-MODEL=1/六 `model.*` 可信键不变；`moon.mod`/`CLI_VERSION`=0.2.2。
- 门禁历史（外部 TEMP）：各次 `gate.mbtx` 均 PASS（依赖审计 26 packages/0 violations，覆盖率棘轮默认 SKIP）；`moon test` **2310 passed/0 failed**（`src/cli` 275 tests，含 ADR-066 CI 模板 13 项与 ADR-067 workspace 12 项；`src/core/workspace` 8 项）。

## 2. 已实现

- **协议/引用/规划**：唯一 PageJson（`page-json@1+citation-render@1+structure@2`，markdown exit 2）、严格解析+字段表单真源、渲染审计 4 code、源码占比 60%、硬门禁/完整性分级（ADR-022）、compact 下限（ADR-027）、旧协议 state 重生成/`--force` 门；13 DocKind、C1+C2 系统图（Architecture 缺图硬阻断）、厚包拆页、`index/other-modules`+`listed`、`--scope changed`、非 Git 快照、结构化摘要、`--planning llm`+plan.json、`--generator llm|hybrid|deterministic`。
- **校验/安全/状态**：证据白名单+写前校验+审计、`citation_policy`+`--source-base`、人工修改保留/`--force`、清单 caps（`.qoder` 跳过+根 exclude）、模型/确定性缓存（OS 目录、owner-only、损坏 miss、`--no-cache`）、逐次 reserve/settle 与 unknown、ledger v1/v2/v3。
- **性能/检索/发布**：G-BULK（400 混合文件 index rebuild 79–81s→0.9–1.1s）、G-HANDOFF/Q1；预构建 BM25+CJK 与 `hit_details`，`mw search` 用 ADR-055 路径 BM25+测试/fixture 先验（索引不变）；符号图（MoonBit/JS/TS/Go/Python/Java/Vue SFC）进 report；状态行/NDJSON；`pages.manual_edit_preserved`；release build/verify/checksums/all。
- **可靠性与预算（ADR-037/047/050）**：分层超时（连接/TLS 15s、响应 300s，可信 `model.response_timeout_ms`）、模型画像/告警、本地 deadline 超时不原样重试、连续 3 次失败熔断、请求级 attempt 预留、`--reasoning-effort`（仅 OpenAI 兼容，GLM 默认 `low`）、`reasoning_tokens` 非哈希诊断与缓存键 `@2`、compact 三分流与页级 `attempt` 单调。
- **模型页并发（ADR-029/038/039）**：`--concurrency` 默认 1 串行，`2..4`（夹到 4、仅 llm）走 `mw __worker` 原生多进程，父进程掌计划/DAG/预算/事件/state/发布权威并确定性归并，失败/取消/缺响应记 `unknown_*`。
- **0.2.1/0.2.2 功能包**：T1–T5（ADR-047/048）、Python/Java/Vue SFC 符号子集（ADR-051/053）、六因子选包评分与微美元成本收缩（ADR-052）、VS Code 薄插件与 NDJSON 逐行刷新（ADR-061）、Homebrew/Scoop/Winget 模板（Apache-2.0）。
- **MCP Server（v0.3 第 1 项，已实现，ADR-065）**：`mw mcp` 只读 stdio JSON-RPC 2.0（换行分隔、stdout 仅协议响应、stderr 诊断、EOF exit 0、1 MiB 行上限、无批量）；`search`/`read`/`coverage` 工具（`search` 与 CLI `hit_details` 同源；`read` 仅索引源码或 `<out>/` 下 `.md`/`.json`、默认 120/上限 400 行、拒绝逃逸/内部 state；`coverage` 读 `<out>/coverage.json` 摘要）；仅本地源、零模型/网络/写文件/缓存、不新增可信配置键。
- **CI 模板（v0.3 第 2 项，已实现，ADR-066）**：`mw init --ci github|gitlab|github-refresh|gitlab-refresh` additive（无参数行为不变；未知值/标志 exit 2；幂等不覆盖并报告 skipped；FileSystem 注入、按需建父目录）；`github`/`gitlab` 校验模板（`.github/workflows/moonwiki-validate.yml`/`.gitlab-ci.yml`）零 secrets、按 `CLI_VERSION` 渲染归档名与 `SHA256SUMS` 校验后跑 `mw --version` 与 `mw validate --strict --out wiki`；`github-refresh`/`gitlab-refresh` 刷新模板（`.github/workflows/moonwiki-update.yml`/`.gitlab/ci/moonwiki-update.yml`）为 opt-in schedule，凭据只经 secret/protected variable→`--token-env MOONWIKI_TOKEN`（显式 `--provider/--model/--base-url` 占位值），job token 仅提交 `wiki/` 与 `.moonwiki/state.json` 并 `[skip ci]`；无 `sk-` 字面密钥、token 不进 URL/argv、不改本仓 `.github/workflows/*`。
- **多仓库工作区（v0.3 第 3 项，已实现，ADR-067）**：`mw workspace search <query> [--workspace <path>] [--limit <n>] [--json]`（limit 默认 10/1..50，`run_finished` NDJSON `run_id="moonwiki-workspace"`，hit 带 `member` 且其余字段与 `search --json` 一致，score 降序+member id/path/start_line 升序，缺成员目录列 `missing_members`、缺索引回退源并列 `degraded_members`、缺 wiki 产物告警，均标 `partial` 不整体失败）与 `mw workspace coverage [--workspace <path>] [--json]`（读各成员 `<out>/coverage.json`，计数求和并按聚合和重算比例，显式列 included/missing 与口径，目标比例分母固定 ADR-042 `graph_analyzed/eligible_code` 且绝不使用 `eligible_supported_code`，任一纳入成员缺 `eligible_code` 省略该比例并告警，无可聚合成员 exit 2）；清单 `.moonwiki-workspace.toml` 不可信（仅 `[[member]]` `id`/`path` 与可选 `out`/`index`，未知键与 provider/model/base_url/token/凭据/proxy/CA/pricing 等键忽略并按 key 名告警不回显值，重复 id/path、越界/绝对/远程路径、坏 TOML、缺键 exit 2；成员 `.moonwiki.toml` 自身收窄生效且配置收窄时绕过预构建快路径从源重建），纯聚合规则位于 `src/core/workspace` 经 `api:session@v2` additive 暴露，`src/cli` 只编排/格式化；`mw mcp --workspace <path>` 复用协议层：`search` 跨成员聚合、`coverage` 聚合（无可聚合成员 `isError`）、`read` 必带 `member` 按成员索引 chunks+`<out>/` 白名单（拒绝逃逸/未知成员/未索引路径），与位置 source/`--subdir`/`--out`/`--index` 冲突 exit 2；单仓模式不变；只读、零模型/网络/写文件、不生成联合 Wiki/不写工作区状态/不改 state v1/不读成员内部 state/不伪造全局 commit。

## 3. 质量优化批次

2026-12 历史质量优化批次已收口并随 0.1.9 发布；过程见 Git 历史与 `decisions.md`。

## 4. 已验证证据

- **离线门禁/平台**：`gate.mbtx` PASS（最新 2290 tests，含超时熔断/并发等价/unknown 记账/凭据边界/citation_acceptance/L4 回归）；Windows loopback `mw.exe`+`__worker` 跑 `--concurrency 1/2/4`：HTTP 在途峰值 1/2/3、report/state/wiki 字节一致；Q1 审计 ≈35.2×、3,005 文件非 Git 脚本与 loopback 恢复 12 cases 通过。
- **真实模型早期/Phase 2（授权、非统计，ledger 只追加不记凭据）**：DeepSeek 3 包 en/zh 各 3 accepted/0 failed；Ark 长页 ~300s `fatal_protocol`；ADR-039 `glm-5.3-flash` c1/c2/c4 = 3/4、4/4、4/4；ADR-035 评测 378,509/1,600,000 tokens 门槛失败→不切换 `llm`；Phase 2（5M cap 内 4,136,628 tokens）S/M/L rubric 78.75/74.17/76.59、support 0.971–1.0；未达：墙钟 619.5/1677.4/3977.6s、M 9/L 11 页、M strict exit 6、旧 analyzed/eligible 27.84%/19.52%/9.34%、L exit 4（详见 `v0.1-acceptance-matrix.md` §6）。
- **≤200k 探针与 R1–R4 ≤2M 复测（ADR-046/054/059/060）**：GLM 探针 91,157/200,000 tokens（默认推理 92% 截断，`low` ~1 token）；R1/R2/R3 均 exit 3（53/59、58/59、58/59），耗 900,878/920,578/1,052,091 tokens；R2 唯一 fail S support 0.9191 vs 1.0；R3 唯一 fail S GLM `packages/size-check`（ADR-059 改最多两次定向修正）；**R4 耗 1,085,525/2,000,000 tokens、exit 0、59/59 全过**（S/M rubric 78.25/78.25/74.7727/77.5、support 0.9882/0.9516/0.9870/0.9741，`unknown=0`，后续 5M 剩余 3,914,475）；真实账单/摊销 `unverified`；R1–R3 记录与阈值不改。
- **确定性检索/覆盖率（零模型，ADR-049/055～058）**：60 查询 qrels baseline R@1/5/10=31.67/58.33/65.00%、MRR@10=43.03%；ADR-055 后 60.00/78.33/83.33%、MRR 67.87%，索引字节/`content_digest` 不变；ADR-056/058 诊断子集与 holdout 均 0（`--embed` No-Go）；大仓 `graph_analyzed/eligible_code`：etcd 94.13%、typer 99.08%、pinia 98.85%、dubbo 99.90%、vite 99.43%、solid 96.96%、trpc 98.90%、moby 98.38%；0.2.1 loopback `all_passed=true`。
- **0.2.2 发布与 VS Code 真实验收（ADR-061/062）**：官方 VS Code 1.151.1 真实 Extension Host 验收通过（五命令、SecretStorage 跨重启、`mw` 缺失报错、取消无残留且已有产物保留；离线 mock 22/22）；修复管道下 NDJSON 全缓冲（`3f32b17`）；三平台 Release 与 mooncakes 验证通过；Homebrew/Scoop 已提交、Winget 撤回；安装验证与 macOS 签名 blocked/unverified；Marketplace 未上架。
- **MCP Server 离线测试与真实 stdio 冒烟（2026-12-26，零模型，ADR-065）**：`src/cli` 新增 `mcp.mbt`/`mcp_json.mbt`/`mcp_line.mbt`（native 行读取+1 MiB 上限）与白盒/黑盒回归；`src/cli` 250 tests 全过；真实 `mw.exe mcp repo` 管道冒烟 exit 0、10 条合法 JSON、stderr 空；第三方客户端互操作 `unverified`。
- **CI 模板离线测试（2026-12-26，零模型零网络，ADR-066）**：`src/cli` 新增 `ci_templates.mbt`/`ci_init_test.mbt`/`ci_templates_wbtest.mbt`，覆盖解析/未知值/缺值/无参数不变、FakeFileSystem 路径与目录、版本随 `CLI_VERSION` 渲染、SHA256SUMS 与 strict validate、校验模板无 `secrets.`/`sk-`、刷新模板凭据只经 CI secret→`--token-env MOONWIKI_TOKEN` 与 `[skip ci]`、幂等不覆盖；`src/cli` 263 tests 全过；未实际运行远程 CI/下载资产（`unverified`）。
- **多仓库工作区离线测试（2026-12-26，零模型零网络零写文件，ADR-067）**：新增 `src/core/workspace`（`manifest.mbt`/`search.mbt`/`coverage.mbt`，8 项 L0：清单/路径/信任过滤、排序占比与 tie-break、覆盖率精确计数与 ADR-042 分母/缺分母/零分母/坏产物）；`src/cli/workspace.mbt` + `workspace_wbtest.mbt` 12 项 L1（清单重复/越界/绝对/远程/坏 TOML/缺键 exit 2、未知/不可信键忽略并告警且不回显值、成员 `.moonwiki.toml` 收窄生效、聚合检索两次运行逐字节一致/limit/partial/缺失成员/空结果、覆盖率 exact 断言 7666/9000/6333/7333/13750 且不出现 supported 分母 15714、缺 `eligible_code` 省略比例并告警、无可聚合成员 exit 2、零写计数断言、MCP workspace initialize/tools/list/search/coverage/read 成员白名单与逃逸/未知成员拒绝、单仓回归）；`src/api/session` 仅 additive 暴露（`pkg.generated.mbti` 无删除/改签名）；`audit_deps` 26 packages/0 violations；全仓 `moon test` 2310 passed/0 failed、`gate.mbtx` PASS。

## 5. 已知限制（对外不得越过）

- 厚包阈值未配置化/按一级子目录非符号簇；根清单仓库无独立 Architecture 页；other-modules 超页数省略告警；符号图为 MoonBit/JS/TS/Go/Python/Java/Vue SFC 子集（行级子集，复杂语法/模板表达式/style 未全解析；`.vue` 仅 `<script>`/`<script setup>`，纯模板 0 符号）且只进 report/facts/覆盖统计，不进规划。
- 审计校验 id/路径/内容指纹/label/anchor，不逐字复核行区间；不单独强制页首/节末来源；remote 需显式 base；旧扁平布局只告警不迁移；非 Git 无 revision；本地 Git 忽略 revision 选择器。
- 源码占比/完整性默认 advisory；≥90% 目标分母为 `graph_analyzed/eligible_code`（`graph_analyzed_ratio_bps` 分母仍全 `eligible`，`report.json`/`report_hash` 不含新分母）；L 真实模型与更多语言大仓仍 `unverified`；consul 单文件超限未测。
- G-MODEL 默认仍 `--concurrency 1`；attempt 预留仍请求级；per-run ledger 不跨 update 累计；`reasoning_effort` 仅 OpenAI 兼容发送；四轮均零 Length 截断，ADR-050 Length 分流收益 `unverified`；R4 全过但 S GLM 墙钟 366.2s 仍超 120s 观察目标。
- 非 Git 本地目录若把 `out`/`.moonwiki` 放在源目录内，后续快照会纳入生成产物；`report.generated_at` 占位/phases=0 为契约保留；`scope.json.scores` churn 默认 0；`vectors.bin`/向量缓存/mkdocs.yml/槽位缓存/跨 update 预算/逐页发布/`--improve` 未实现；`--embed` ADR-049 No-Go，Bedrock 暂缓；VS Code 包管理清单/签名/上架仍待分发验收。
- `mw mcp` 仅支持 stdio 换行分隔 JSON-RPC 2.0 与本地源：不支持批量数组、HTTP/SSE/Streamable HTTP、MCP resources/prompts/sampling/roots、写工具；workspace 模式已实现（ADR-067）但不支持成员并行检索；`read` 每次读 `chunks.jsonl` 无缓存、`coverage` 摘要省略列表字段（完整内容可经 `read`）；外部 MCP 客户端互操作 `unverified`。
- 多仓库工作区（ADR-067）仅只读聚合：不做联合 Wiki、不写工作区状态、不改 state v1、不读成员内部 state、不伪造全局 commit、不验证成员 git 状态；不支持远程成员克隆/跨仓增量更新/跨 update 预算；成员配置声明 include/exclude/过滤/上限收窄时绕过预构建索引从源重建（不计 partial，性能低于预构建快路径）；成员搜索串行执行、无并发与跨成员 limit 内全局去重；workspace coverage 不提供成员级明细数组（按成员单独读 `<out>/coverage.json` 或分别生成）；真实大仓/多成员规模与第三方 MCP 客户端 workspace 互操作 `unverified`。
- CI 模板为静态内嵌文本，不实际运行远程 CI，GitHub/GitLab 真实流水线、镜像与权限配置 `unverified`；只提供 `SHA256SUMS` 校验，不提供签名/透明日志等供应链机制；刷新模板的 `--provider/--model/--base-url` 为占位值需用户替换；模板不修改本仓 `.github/workflows/*`。

## 6. unverified

- 真实模型多仓/重复样本统计、真实账单与订阅摊销、人工抽样/盲评与一致性；ADR-022/059 恢复率/compact 分布/额外成本/上游 400；repowiki 对比、逐槽位 ROI；L 级真实模型（R4 只覆盖 S/M，后续 5M 剩余 3,914,475 tokens 未用于 L）；0.2.2 新能力真实收益对照。
- Marketplace 打包上架（只评估不上架）；包管理实际安装验证（无 brew/scoop/winget）；macOS 签名/公证（无 Apple 凭据）blocked；CI 三平台：0.2.1 Release macOS 因 hosted runner 容量两次未获取后重试成功，0.2.2 Release 三平台一次成功，main CI 历史 macOS 失败为同类容量问题。
- CI 模板真实 GitHub/GitLab 远程运行、Release 资产下载与 CI 镜像/权限配置；remote 链接端到端+validate 复跑；旧 token 真实升级；3000+ 索引重建/预构建单次已由离线脚本覆盖，Q1 收益与大页审计内存未测。
- G-MODEL 多模型/多仓/更高并发与真实外网故障、CI 三平台实机故障、跨 update 预算/真实 unknown 账单、缓存命中率/ACL/损坏恢复、kill/断电/磁盘满（离线矩阵 12/12 仅模拟）、企业代理+CA、macOS arm64 人工复核、复杂符号语法与大型 SFC 覆盖、CJK 词元竞争、ADR-037 真实超时/熔断与模型表现、GLM `low` support 多轮稳定性、ADR-023/033/035 真实质量/成本/ROI/盲评、第三方 MCP 客户端互操作；多仓库工作区真实规模/性能、跨成员边界（symlink/嵌套仓库/异常产物）与第三方 MCP 客户端 workspace 模式。

## 7. 下一步

1. **真实模型复测（ADR-046）**：≤200k 探针与 R1–R4 ≤2M 已执行（R4 59/59 全过，后续 5M 剩余 3,914,475 tokens）；L 级/新能力真实收益/多仓统计需独立预注册与新授权；真实账单、人工盲评、企业网络仍 `unverified`；混合默认切换须另预注册+新 ADR。
2. **`--embed`（ADR-044/049/055/056/058）**：qrels 基线与 holdout 已交付，**裁决 No-Go**；不加 `embedding.*` 可信键、不发真实 embedding；需真实用户查询样本或更大 holdout 再评估。
3. **0.2.2 分发收尾（ADR-045/061/062/063）**：Homebrew/Scoop 已提交、Winget 外部 PR 撤回；实际安装验证与 macOS 签名/公证 blocked；Marketplace 不上架；Bedrock 暂缓、企业协议仅 spike；G-MODEL 默认保持 `--concurrency 1`。
4. **v0.3（ADR-064/065/066/067）**：MCP Server（AC-11）、CI 模板（AC-12）与多仓库工作区（AC-13，`mw workspace search|coverage`、`mw mcp --workspace`）均已实现，均为零模型离线能力；下一步按发布流程准备 0.3.0（版本/Release/mooncakes 需显式授权），CI 模板真实远程运行与资产下载、workspace 真实规模与第三方 MCP 客户端互操作待外部环境验证。
5. **分层发布验收（ADR-046）**：硬门=本机+CI 三平台离线 gate、预算内预注册真实目标、本机/loopback 闭环；AC-2/AC-10/人工/macOS arm64/repowiki 对比保持 `unverified` 挂账不阻塞后续版本。
