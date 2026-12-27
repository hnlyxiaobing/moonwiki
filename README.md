# MoonWiki

![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)

MoonBit 本地 CLI：Git 仓库/本地目录 → 可提交、可增量更新、引用可核查的 Markdown Wiki + BM25 索引。模型只引用系统提供的 `evidence_id`，系统渲染并审计 `path:Lstart-Lend`；页面结构/导航/预算由确定性代码决定；模型尝试先预留后结算；增量以 manifest/指纹为准，无变化 0 次模型调用，人工修改默认保留。

> **状态（2026-12-26）**：最新发布 **v0.3.0**（mooncakes `@0.3.0` 安装验证 `moonwiki 0.3.0` + GitHub Releases 三平台 run `51899668664`；MCP Server `mw mcp`、CI 模板 `mw init --ci`、多仓库工作区只读聚合 `mw workspace search|coverage` 与 `mw mcp --workspace`）；`--embed` 暂不启动（ADR-049），默认 `llm`/协议 token/state v1/串行不变；不做联合 Wiki/不改 state v1/无全局 commit。此前 0.2.2 交付 VS Code 薄插件（Marketplace 未上架）、语言子集、六因子/成本收缩、NDJSON 逐行刷新；真实账单/人工/企业网络等 `unverified`，详见 [docs/project-status.md](docs/project-status.md)。当前工作树含未发布 M1/M2/M3（ADR-069～074；M2-2 默认 legacy，`--structure-coverage complete` 为 opt-in；M3 增加 VS Code 零模型只读检索命令 `moonwiki.search`、离线 VSIX 打包（`node packaging/package_vsix.js`，已验证安装于 VS Code 1.151.1/Qoder CN/Trae CN 并官方 VS Code 已安装 VSIX 真实 Host 激活通过；Marketplace 未上架）与独立 MCP stdio 符合性脚本，MCP 复核后保持只读 search/read/coverage 边界不加写工具），默认行为不变。

## 安装

- **预编译二进制**（GitHub Releases `v0.3.0`）：Windows x86_64 / Linux x86_64 / macOS arm64，校验 `SHA256SUMS` 后放入 PATH（macOS Intel 暂不提供）。
- **Mooncakes**：`moon install hnlyxiaobing/moonwiki/src/mw@0.3.0`（或省略 `@0.3.0` 取最新）；库依赖 `moon add hnlyxiaobing/moonwiki`。安装后即可使用 `mw mcp`、`mw init --ci ...`、`mw workspace search|coverage`（零模型零网络）。

## 快速开始

```powershell
mw config set --user model.provider openai-compatible   # 只存凭据的变量名，不存值
mw config set --user model.model deepseek-chat
mw config set --user model.base_url https://api.deepseek.com
mw config set --user model.token_env DEEPSEEK_API_KEY
$env:DEEPSEEK_API_KEY = "sk-..."
mw generate https://github.com/owner/repo     # 输出当前目录 wiki/ 与 .moonwiki/
mw update https://github.com/owner/repo       # 增量；无变化 0 次模型调用
mw validate --strict                          # 默认与 strict 均含渲染引用审计
mw search "parse toml" --json                 # 优先预构建 BM25 索引
mw generate . --scope changed                 # 真实增量（需可信旧 state；输出固定 wiki/）
mw generate . --dry-run                       # 只预览计划与估算，不调用模型
mw generate . --structure-coverage complete  # opt-in 结构覆盖补偿（缺失 Overview/独立 Architecture/Entry Flow；默认 legacy）
mw mcp                                        # 只读 MCP stdio Server（search/read/coverage；零模型零网络零写文件）
mw init --ci github                           # 生成 CI 校验模板（gitlab/github-refresh/gitlab-refresh；零凭据离线）
mw workspace search "parse toml" --json        # 多仓只读聚合检索（.moonwiki-workspace.toml；hit 带 member）
mw workspace coverage --json                   # 多仓只读覆盖率聚合（ADR-042 eligible_code 分母）
mw mcp --workspace .                          # MCP workspace 模式（跨成员 search/coverage，read 需 member）
```

- `--out` 默认 `wiki`（支持嵌套相对路径）；绝对/仓库外路径需 `--source-links none`；`remote` 需显式 `--source-base`+commit；本地 Git 取当前 HEAD，非 Git 本地目录为无 commit 确定性快照（`local-directory-no-commit`），本地路径忽略 revision 选择器。
- 旧协议 state 无人工修改自动重生成+告警，有人工修改需 `--force` 否则 exit 2；`--output-format markdown` 已退役 exit 2。`--generator llm|hybrid|deterministic` 默认 `llm`；`--planning llm` opt-in。
- 缓存默认开启（OS 缓存目录 `moonwiki/model-cache`；hybrid/deterministic 另有 `moonwiki/deterministic-cache`），`--no-cache` 同时关闭，dry-run 不挂载。

## 范围、输出与限制

- 输入：Git URL（`--branch/--tag/--commit` 仅 remote）/本地 Git 仓库/非 Git 本地目录；`--subdir`；monorepo 范围收缩（auto/package/exclude-package/changed/packages）。
- 上限：50,000 文件 / 1 GiB；单文件读取 2 MiB 仅约束 eligible；跳过二进制/构建/依赖/锁/归档/媒体与 `.github/.dsh/.trae/.qoder`；不跟随 symlink；`--allow-large-repo` 只放宽仓库级上限。
- 输出：`wiki/`（SUMMARY、overview/architecture/layers/flows/api/modules（厚包拆 `modules/<pkg>/<seg>/`）、`index/other-modules/`、信号页、coverage.md/json、report.json、`--single-file` 的 wiki.md）+ `.moonwiki/`（state.json、scope.json、ir/、index/chunks.jsonl+manifest.json+bm25/、可选 plan.json、txn/）。建议提交 `wiki/`、`state.json`、`ir/`（可选 `plan.json`/`index/`）。
- 页面/报告：13 DocKind、C2 系统图绑定真实证据、唯一 PageJson（严格 JSON、evidence_id 白名单、渲染审计 4 code）、源码占比 60%（默认 advisory、strict 阻断）、硬门禁扣留坏页；`report.json` 确定性（`generated_at` 占位、`phases` 0），完整参数/退出码见 [docs/operations-and-release.md](docs/operations-and-release.md)。
- MCP（v0.3 已实现，ADR-065）：`mw mcp [source] [--subdir <path>] [--out <dir>] [--index <dir>]` 暴露只读 `search`/`read`/`coverage`（stdio JSON-RPC 2.0、零模型零网络零写文件；`read` 仅索引源码路径或 `<out>/` 下 `.md`/`.json`，拒绝 `..`/绝对路径/`.moonwiki/**`/`.git/**`）；CI 模板已实现（`mw init --ci github|gitlab|github-refresh|gitlab-refresh`，校验零凭据、刷新凭据只经 CI secret）；多仓库工作区已实现（ADR-067）：`.moonwiki-workspace.toml` 不可信成员清单 + 只读 `mw workspace search|coverage` / `mw mcp --workspace`（跨成员聚合、覆盖率沿用 ADR-042 `eligible_code` 分母、缺成员告警 partial；不做联合 Wiki/不改 state v1/无全局 commit/不写成员产物）。

## 配置与安全

- 用户级可信配置 `~/.moonwiki/config.toml` 仅六个 `model.*` 键 `model.{provider,model,base_url,token_env,max_output_tokens,response_timeout_ms}`（只存变量名；`--timeout-ms` 优先）；CLI > 用户级 > 默认，无隐式默认模型。
- 仓库 `.moonwiki.toml` 不可信：仅 `project/repository/monorepo/quality/filters/planner` 白名单，只能收窄/提高门槛；provider/网络/凭据/价格键被忽略并告警。工作区 `.moonwiki-workspace.toml` 同信任级别：仅 `[[member]]` 的 `id`/`path`/`out`/`index` 生效，信任域与未知键忽略并按 key 名告警，不新增可信配置键。
- 凭据：`--source-token-env` 只给远程 git，`--token-env` 只给模型；仅显式 `--token-env` 可在省略 source 变量时回退 git；凭据不进 URL/argv/日志/缓存/报告。
- 预算：`--max-tokens`/`--max-cost`（需 `.moonwiki/pricing.toml`）硬上限，80% 告警、100% 停止保留部分（exit 5）；无 usage 失败/取消记 unknown；per-run ledger。

## 开发

```bash
moon run scripts/gate.mbtx   # version sync → fmt --check → check --deny-warn → test → 依赖审计及自测 → L4 基准 → 可选覆盖率
```

- 日常先读 [AGENTS.md](AGENTS.md)（唯一必读入口）；最小范围改动+回归测试；命令/坑位见 [docs/development-guide.md](docs/development-guide.md)。
- Windows 全仓测试/门禁前设独立外部 TEMP（勿放 `_build`），不并发运行 `moon`；`moon fmt --check` 必须项目级不带路径。
- 开发期禁真实模型/外部网络（只用 L0/L1 离线测试与 Fake/Recording/Replay）；真实运行需授权+预算并用 `scripts/record_model_run.mbtx ... --append benchmarks/real_model_runs.jsonl` 记账。
- 文档索引见 [docs/README.md](docs/README.md)（受控基线与生成设计/状态/运维/开发/决策索引）。

## 许可证

Apache License 2.0（[LICENSE](LICENSE)）。独立社区项目，非 MoonBit 官方产品；第三方名称归各自权利人所有。
