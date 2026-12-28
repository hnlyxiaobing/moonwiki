# MoonWiki

![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)

MoonBit 本地 CLI：Git 仓库/本地目录 → 可提交、可增量更新、引用可核查的 Markdown Wiki + BM25 索引。模型只引用系统提供的 `evidence_id`，系统渲染并审计 `path:Lstart-Lend`；页面结构/导航/预算由确定性代码决定；模型尝试先预留后结算；增量以 manifest/指纹为准，无变化 0 次模型调用，人工修改默认保留。

> **状态（2026-12-28）**：最新发布 **v0.3.1**（GitHub Releases 三平台 run `52122297547` + mooncakes `@0.3.1` 安装验证 `moonwiki 0.3.1`；在 0.3.0 基线的 MCP Server `mw mcp`、CI 模板 `mw init --ci`、多仓库工作区只读聚合 `mw workspace search|coverage` 与 `mw mcp --workspace` 之上，新增 M1–M5：pyproject/Gradle/MoonMod 依赖识别与仅 HTTPS 远程协议前置校验、查询时 `symbol` 与 `field_code` 确定性字段加权检索、产物契约 schema v1 与真实页面依赖 DAG、opt-in `--structure-coverage complete`、VS Code 第 6 命令只读检索与离线 VSIX 打包、MCP stdio 符合性脚本、离线验收矩阵、页面 slug 冲突计划期拒绝；`--embed` 保持 No-Go，默认 `llm`/协议 token/state v1/串行/六 `model.*` 可信键不变）。2026-12-28 离线审计修复批次（ADR-078，未发布）已收口 TOML 解析收敛、MCP realpath/有界读、search 收窄/partial 如实性、CI askpass+IR、恢复 fail-closed、环境代理/CA 合并/明文 HTTP opt-in/固定温度模型省略 temperature 等 27 BUG + 4 RISK；发布证据见 [docs/project-status.md](docs/project-status.md)；真实模型统计/账单/人工/企业网络/Windows 原生 CA 导出/L 级等 `unverified`。

## 安装

- **预编译二进制**（GitHub Releases `v0.3.1`）：Windows x86_64 / Linux x86_64 / macOS arm64，校验 `SHA256SUMS` 后放入 PATH（macOS Intel 暂不提供）。
- **Mooncakes**：`moon install hnlyxiaobing/moonwiki/src/mw@0.3.1`（或省略版本号取最新）；库依赖 `moon add hnlyxiaobing/moonwiki`。安装后即可使用 `mw mcp`、`mw init --ci ...`、`mw workspace search|coverage`（零模型零网络）；VS Code 扩展可离线打包 `node packaging/package_vsix.js`。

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
mw generate . --structure-coverage complete   # opt-in 结构覆盖补偿（缺失 Overview/独立 Architecture/Entry Flow；默认 legacy）
mw mcp                                        # 只读 MCP stdio Server（search/read/coverage；零模型零网络零写文件）
mw init --ci github                           # 生成 CI 校验模板（gitlab/github-refresh/gitlab-refresh；零凭据离线）
mw workspace search "parse toml" --json        # 多仓只读聚合检索（.moonwiki-workspace.toml；hit 带 member）
mw workspace coverage --json                   # 多仓只读覆盖率聚合（ADR-042 eligible_code 分母）
mw mcp --workspace .                          # MCP workspace 模式（跨成员 search/coverage，read 需 member）
```

- `--out` 默认 `wiki`（支持嵌套相对路径）；绝对/仓库外路径需 `--source-links none`；`remote` 需显式 `--source-base`+commit；本地 Git 取当前 HEAD，非 Git 本地目录为无 commit 确定性快照（`local-directory-no-commit`），本地路径忽略 revision 选择器。
- 旧协议 state 无人工修改自动重生成+告警，有人工修改需 `--force` 否则 exit 2；`--output-format markdown` 已退役 exit 2。`--generator llm|hybrid|deterministic` 默认 `llm`；`--planning llm` opt-in。
- 缓存默认开启（OS 缓存目录 `moonwiki/model-cache`；hybrid/deterministic 另有 `moonwiki/deterministic-cache`），`--no-cache` 同时关闭，dry-run 不挂载。

## 示例（最小可运行）

仓库附带可直接运行的离线示例：[examples/quickstart](examples/quickstart/README.md)（最小 Python 样例仓库 + 零模型命令序列）。

```powershell
$demo = Join-Path $env:TEMP "moonwiki-quickstart"
Remove-Item -Recurse -Force $demo -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $demo | Out-Null
Copy-Item -Recurse examples/quickstart/sample-repo "$demo/sample-repo"
Set-Location $demo
mw generate sample-repo --generator deterministic --planning deterministic --lang en `
  --out wiki --source-links none --structure-coverage complete --no-cache
mw validate sample-repo --strict --out wiki   # exit 0，is_ok: true
mw search "greeter_fn_0_1" --json --limit 3   # 预构建索引命中 3 条
mw index rebuild sample-repo --json           # 确定性重建索引
```

全程零模型、零网络；预期输出、bash 命令与说明见 [examples/quickstart/README.md](examples/quickstart/README.md)。

## 范围、输出与限制

- 输入：Git URL（`--branch/--tag/--commit` 仅 remote，仅 HTTPS）/本地 Git 仓库/非 Git 本地目录；`--subdir`；monorepo 范围收缩（`--scope auto|all|changed|packages:<glob>|exclude:<glob>`）。
- 上限：50,000 文件 / 1 GiB；单文件读取 2 MiB 仅约束 eligible；跳过二进制/构建/依赖/锁/归档/媒体与 `.github/.dsh/.trae/.qoder`；不跟随 symlink；`--allow-large-repo` 只放宽仓库级上限。
- 输出：`wiki/`（SUMMARY、overview/architecture/layers/flows/api/modules（厚包拆 `modules/<pkg>/<seg>/`）、`index/other-modules/`、信号页、coverage.md/json、report.json、`--single-file` 的 wiki.md）+ `.moonwiki/`（state.json、scope.json、ir/、index/chunks.jsonl+manifest.json+bm25/、可选 plan.json、txn/）。建议提交 `wiki/`、`state.json`、`ir/`（可选 `plan.json`/`index/`）。
- 页面/报告：13 DocKind、C2 系统图绑定真实证据、唯一 PageJson（严格 JSON、evidence_id 白名单、渲染审计 4 code）、源码占比 60%（默认 advisory、strict 阻断）、硬门禁扣留坏页；`report.json` 确定性（`generated_at` 占位、`phases` 0），完整参数/退出码见 [docs/operations-and-release.md](docs/operations-and-release.md)。
- MCP（v0.3 已实现，ADR-065）：`mw mcp [source] [--subdir <path>] [--out <dir>] [--index <dir>]` 暴露只读 `search`/`read`/`coverage`（stdio JSON-RPC 2.0、零模型零网络零写文件；`read` 仅索引源码路径或 `<out>/` 下 `.md`/`.json`，拒绝 `..`/绝对路径/`.moonwiki/**`/`.git/**`）；CI 模板已实现（`mw init --ci github|gitlab|github-refresh|gitlab-refresh`，校验零凭据、刷新凭据只经 CI secret）；多仓库工作区已实现（ADR-067）：`.moonwiki-workspace.toml` 不可信成员清单 + 只读 `mw workspace search|coverage` / `mw mcp --workspace`（跨成员聚合、覆盖率沿用 ADR-042 `eligible_code` 分母、缺成员告警 partial；不做联合 Wiki/不改 state v1/无全局 commit/不写成员产物）。

## 项目结构

- `src/mw`：原生 CLI 入口；`src/cli`：命令解析、校验/检索/MCP 渲染；`src/api/{spi,session}`：冻结的 `api:spi@v2` 与唯一默认组装根 `api:session@v2`。
- `src/core/**`：纯函数核心（plan/facts/graph/change/context/document/retrieval/reporting/inventory/workspace 等，不访问文件系统/网络/时钟）；`src/app/**`：用例与 runner（仅依赖 core 与 `api/spi`）；`src/platform/**`：Git/本地目录/模型 HTTP/缓存适配器；`src/eval`：离线评测（产品不依赖）。
- `scripts/`：唯一门禁 `gate.mbtx`、依赖审计、发布与离线验收脚本；`editors/vscode/`：VS Code 薄插件与 `node --test` 测试；`packaging/`：离线 VSIX 与包管理清单打包；`examples/quickstart/`：最小可运行示例；`docs/`：受控基线、设计与状态文档。

## 配置与安全

- 用户级可信配置 `~/.moonwiki/config.toml` 仅六个 `model.*` 键 `model.{provider,model,base_url,token_env,max_output_tokens,response_timeout_ms}`（只存变量名；`--timeout-ms` 优先）；CLI > 用户级 > 默认，无隐式默认模型。
- 仓库 `.moonwiki.toml` 不可信：仅 `project/repository/monorepo/quality/filters/planner` 白名单，只能收窄/提高门槛；provider/网络/凭据/价格键被忽略并告警。工作区 `.moonwiki-workspace.toml` 同信任级别：仅 `[[member]]` 的 `id`/`path`/`out`/`index` 生效，信任域与未知键忽略并按 key 名告警，不新增可信配置键。
- 凭据：`--source-token-env` 只给远程 git，`--token-env` 只给模型；仅显式 `--token-env` 可在省略 source 变量时回退 git；凭据不进 URL/argv/日志/缓存/报告。
- 预算：`--max-tokens`/`--max-cost`（需 `.moonwiki/pricing.toml`）硬上限，80% 告警、100% 停止保留部分（exit 5）；无 usage 失败/取消记 unknown；per-run ledger。

## 开发

```bash
moon run scripts/gate.mbtx   # version sync → fmt --check → check --deny-warn → test → 依赖审计及自测 → L4 基准 → 可选覆盖率
node --test editors/vscode/test/*.test.js     # VS Code 扩展离线测试（35 项）
node packaging/package_vsix.js --self-test     # 离线 VSIX 打包自测
node packaging/package_vsix.js                 # 生成 packaging/dist/moonwiki-<ver>.vsix
```

- 完整门禁含 `moon test` 全仓测试、依赖方向审计、L4 离线基准；当前通过状态与测试计数只维护在 [docs/project-status.md](docs/project-status.md)，示例见 [examples/quickstart](examples/quickstart/README.md)。

- 日常先读 [AGENTS.md](AGENTS.md)（唯一必读入口）；最小范围改动+回归测试；命令/坑位见 [docs/development-guide.md](docs/development-guide.md)。
- Windows 全仓测试/门禁前设独立外部 TEMP（勿放 `_build`），不并发运行 `moon`；`moon fmt --check` 必须项目级不带路径。
- 开发期禁真实模型/外部网络（只用 L0/L1 离线测试与 Fake/Recording/Replay）；真实运行需授权+预算并用 `scripts/record_model_run.mbtx ... --append benchmarks/real_model_runs.jsonl` 记账。
- 文档索引见 [docs/README.md](docs/README.md)（受控基线与生成设计/状态/运维/开发/决策索引）。

## 许可证

Apache License 2.0（[LICENSE](LICENSE)）。独立社区项目，非 MoonBit 官方产品；第三方名称归各自权利人所有。
