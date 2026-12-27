# MoonWiki — Agent 入口（唯一必读）

MoonWiki 是用 MoonBit 实现的 CLI：把 Git 仓库/本地目录转换为可提交、可增量更新、引用可核查的 Markdown Wiki 与 BM25 索引。日常任务只读本文件和相关源码/测试；其他文档按需查阅（见文末）。

## 硬红线

- **依赖方向**：`src/core/**` 纯函数（不得访问文件系统/网络/环境变量/时钟，同输入同输出）；`src/app/**` 只用 core 与 `api/spi` 注入；`src/platform/**` 只实现 SPI；`src/cli/**` 与 `src/mw` 只调用 `api`；`api/session` 是唯一默认组装根；`eval` 不被产品依赖。`scripts/audit_deps.mbtx` 机械校验。
- **信任域**：仓库 `.moonwiki.toml` 是不可信输入，禁止 provider/model/base_url/api_key_env/proxy/CA/pricing。可信配置只来自用户级 `~/.moonwiki/config.toml` 的六个 `model.*` 键（provider/model/base_url/token_env/max_output_tokens/response_timeout_ms）或显式 CLI。凭据只以环境变量名进入内存，不得进入 URL、argv、日志、缓存或报告。模型只能引用系统给出的 `evidence_id` 白名单；frontmatter 与来源链接由系统注入。
- **预算**：任何模型/embedding 尝试前 `BudgetLedger.reserve`，结束 `settle`；每次重试独立 reserve/settle；失败/取消无 usage 用 `release_unknown` 记 unknown，不静默当 0；per-run ledger 无全局单例。
- **冻结契约**：`api:spi@v2` 冻结；`api:session@v2` 只允许 additive。确定性哈希与报告不得包含时间戳、run ID、事件顺序或估算费用。发布事务先写 staging/journal，校验后写产物，`state.json` 作为 terminal marker 最后提交。
- **事实纪律**：不得把未实现/未验证写成现状；真实模型质量/成本/L4 全套、G-MODEL 多模型/多仓/更高并发统计与真实外网故障边界等仍 `unverified`（Windows 本地 worker 回归与授权单样本并发对照已完成，见 ADR-039），边界只以 `docs/project-status.md` 为准。
- **开发期禁网**：禁止真实模型 API 与外部网络；只用 L0/L1 离线测试与 Recording/Replay/Fake。真实运行需用户显式授权与预算上限，并用 `scripts/record_model_run.mbtx -- <run-dir> --label <label> ... --append benchmarks/real_model_runs.jsonl` 追加记录（不记凭据、只追加）。
- **测试不可弱化**：不得删测试、放宽断言或改夹具期望来变绿；确需改契约时说明理由并保留等价/更强回归。

## 开发流程（精简）

1. 读本文件 + 相关源码、测试与 `.mbti` 契约；不需要通读其他文档。
2. 最小范围改动，保持公共接口兼容；新行为加回归测试，修 bug 先补失败用例。
3. 快速迭代用 `moon check --deny-warn`、按包 `moon test -p <pkg>`，或 `moon run scripts/gate.mbtx --quick`（受影响包及其反向依赖闭包测试 + 全部门禁步骤除可选覆盖率；非发布门禁）；交付前跑唯一完整门禁 `moon run scripts/gate.mbtx`。
4. 文档默认只改**一个**相关文件，不做多文档同步/冗长仪式；但 `docs/product-spec.md`/`docs/system-architecture.md` 为受控基线（文首版本为准），规范级变更按 ADR-021（先 ADR、同变更升版本并同步条款）；其余重大且不可逆决策在 `docs/decisions.md` 追加一行即可。
5. 评审按风险：局部改动自审；契约、安全、发布或跨包大改才需独立评审。提交只用具体文件（禁 `git add -A` 与历史改写），不要带入无关脏文件（如 `.qoder/`）。
6. 行为变化按需更新：用户可见 → `README.md`/`operations-and-release.md`；实现契约 → `wiki-generation-design.md`；状态/限制 → `project-status.md`（一次只改相关处；规范级条款变化另按受控基线规则）。

## 门禁与工程坑位

- 唯一门禁：`moon run scripts/gate.mbtx`（version sync → fmt --check → check --deny-warn → test → 依赖审计及自测 → L4 离线基准 → 可选覆盖率棘轮）。`moon fmt --check` 必须项目级、不带路径参数。不要并发运行 `moon` 构建/测试（`_build` 文件锁）。
- Windows 运行全仓测试/门禁前设置独立外部 TEMP（不要放在仓库 `_build`）：
  ```powershell
  $env:TEMP = Join-Path $env:LOCALAPPDATA "Temp/mw-gate"; $env:TMP = $env:TEMP
  New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
  ```
- 同步 provider/HTTP/模型缓存桥**不得**在 async 上下文调用（单进程单 event loop，Windows 会 fail-fast `0xc0000409`）。
- 真实 CLI 省略 `--model/--provider` 会读取用户级配置并可能联网；离线 CLI 冒烟只用 `--generator deterministic` 或 Fake/Recording 接缝。
- `.qoder/**` 是其他工具生成的 Wiki 产物，已由根 `.moonwiki.toml` exclude；不要阅读、修改或提交它。
- 更多工程坑位（中文字符串处理、POSIX 归档 chmod、CI 安装）见 `docs/development-guide.md`。

## 当前快照（2026-12-27）

最新已发布 `0.3.0`（2026-12-26，ADR-041～068；Release run 51899668664 三平台归档+SHA256SUMS、mooncakes `@0.3.0` 安装验证 `moonwiki 0.3.0`、Homebrew tap `441dd966`/Scoop bucket `37bc81f1`）；上一版 `0.2.2`（51765277889）、`0.2.1`（51756953852）、`0.2.0`（51482126419）。受控基线 `product-spec v1.30`/`system-architecture v2.30`（ADR-001～069；ADR-069 落地 M1 依赖识别补齐（pyproject/Gradle/MoonMod 保守子集）、CLI `--source-username`/仅 HTTPS 远程协议前置错误、search/MCP/workspace `hit_details` additive `symbol` 且磁盘索引不变；v0.3.0 发布：ADR-065 `mw mcp`、ADR-066 `mw init --ci` CI 模板、ADR-067 多仓库工作区只读聚合与 `mw mcp --workspace`、ADR-068 发布与验证，`src/cli` 285 tests、`src/core/graph` 110、`src/core/retrieval` 183、`src/api/session` 113、`src/platform/git` 124、`src/app/usecases` 257、全仓 2339 tests）；≥90% 覆盖率挂 `graph_analyzed/eligible_code`。0.2.2 交付 VS Code 薄插件（真实 Extension Host/NDJSON 逐行刷新，Marketplace 未上架；0.3.0 `package.json` 同步 0.3.0、代码未变）、语言子集/六因子成本收缩/包管理模板（Winget 撤回、安装与 macOS 签名 blocked）。大仓覆盖率、R1–R4（R4 59/59、后续 5M 剩余 3,914,475）、`--embed` No-Go 及 unverified 见 `docs/project-status.md`；默认 `llm`/协议 token/state v1/串行/G-MODEL=1/六 `model.*` 键不变。

## 按需文档

| 文档 | 单一职责 |
|---|---|
| [docs/product-spec.md](docs/product-spec.md) | 受控基线 v1.30：产品目标、范围、用户可见契约与验收口径（受控变更同步） |
| [docs/system-architecture.md](docs/system-architecture.md) | 受控基线 v2.30：架构不变量、接口/数据契约、安全与事务（受控变更同步） |
| [docs/wiki-generation-design.md](docs/wiki-generation-design.md) | 现行实现、校验/预算/缓存细节 |
| [docs/project-status.md](docs/project-status.md) | 当前状态、已验证证据、限制、unverified、下一步 |
| [docs/operations-and-release.md](docs/operations-and-release.md) | 安装、配置、CLI、产物、发布与排障 |
| [docs/development-guide.md](docs/development-guide.md) | 开发命令、测试规范、工程坑位 |
| [docs/decisions.md](docs/decisions.md) | 决策索引（ADR-001～069，一行一条） |
| [docs/moonwiki-application.md](docs/moonwiki-application.md) | 历史申报材料（原文保留、不改） |
