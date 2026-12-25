# MoonWiki

![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)

MoonBit 本地 CLI：Git 仓库/本地目录 → 可提交、可增量更新、引用可核查的 Markdown Wiki + BM25 索引。模型只引用系统提供的 `evidence_id`，系统渲染并审计 `path:Lstart-Lend`；页面结构/导航/预算由确定性代码决定；模型尝试先预留后结算；增量以 manifest/指纹为准，无变化 0 次模型调用，人工修改默认保留。

> **状态（2026-12-25）**：最新发布 **v0.2.0**（mooncakes + GitHub Releases 三平台归档，含 ADR-032～040 分层超时熔断与 opt-in `--concurrency`）；main 开发版 `0.2.1`（未发布）已离线落地 ADR-041～059（T1–T5、compact 治理、确定性检索加权/纯释义 holdout、空源文件计入 `graph_analyzed`、大仓离线覆盖率复验：dubbo 99.90%/vite 99.43%/etcd 94.13% 等），裁决 `--embed` 暂不启动（ADR-049）；三轮 ≤2M 真实复测均已执行（R3 58/59 硬门过、`--summarize` exit 3，唯一失败为 S GLM 1 页扣留，离线定位为单次修复上限，ADR-059 改为每页 3 回合内最多两次定向修正，R4 新预注册待执行，基线 v1.22/v2.22）；0.2.2 候选的 VS Code 真实 Extension Host 验收（1.151.1）与 NDJSON 逐行刷新修复已在分支 `fix/ndjson-flush` 完成待合入。默认 `--generator llm`、协议 token `page-json@1+citation-render@1+structure@2`、state v1 与默认串行不变；`hybrid`/`deterministic` 默认切换未批准（ADR-035）。Phase 2 严格目标多项未达，成本/人工抽样/企业网络/外网故障等仍 `unverified`，详见 [docs/project-status.md](docs/project-status.md)。

## 安装

- **预编译二进制**（GitHub Releases）：Windows x86_64 / Linux x86_64 / macOS arm64，校验 `SHA256SUMS` 后放入 PATH（macOS Intel 暂不提供）。
- **Mooncakes**：`moon install hnlyxiaobing/moonwiki/src/mw`；库依赖 `moon add hnlyxiaobing/moonwiki`。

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
```

- `--out` 默认 `wiki`（支持仓库内嵌套相对路径）；绝对/仓库外路径需 `--source-links none`；`remote` 需显式可信 `--source-base`+已解析 commit。
- 本地 Git 取当前 HEAD；非 Git 本地目录为无 commit 的确定性快照（`local-directory-no-commit`）；本地路径忽略 revision 选择器。
- 旧协议 state 无人工修改自动重生成+告警，有人工修改需 `--force` 否则 exit 2；`--output-format markdown` 已退役 exit 2。`--generator llm|hybrid|deterministic` 默认 `llm`；`--planning llm` 为 opt-in 受限编辑规划。
- 缓存默认开启（OS 缓存目录 `moonwiki/model-cache`；hybrid/deterministic 另有 `moonwiki/deterministic-cache`），`--no-cache` 同时关闭，dry-run 不挂载。

## 范围、输出与限制

- 输入：Git URL（`--branch/--tag/--commit` 仅 remote）/本地 Git 仓库/非 Git 本地目录；`--subdir`；monorepo 范围收缩（auto/package/exclude-package/changed/packages）。
- 上限：50,000 文件 / 1 GiB；单文件读取 2 MiB 仅约束 eligible；跳过二进制/构建/依赖/锁/归档/媒体与 `.github/.dsh/.trae/.qoder`；不跟随 symlink；`--allow-large-repo` 只放宽仓库级上限。
- 输出：`wiki/`（SUMMARY、overview/architecture/layers/flows/api/modules（厚包拆 `modules/<pkg>/<seg>/`）、`index/other-modules/`、信号页、coverage.md/json、report.json、`--single-file` 的 wiki.md）+ `.moonwiki/`（state.json、scope.json、ir/、index/chunks.jsonl+manifest.json+bm25/、可选 plan.json、txn/）。建议提交 `wiki/`、`state.json`、`ir/`（可选 `plan.json`/`index/`）。
- 页面：13 DocKind；C2 系统图绑定真实证据；唯一 PageJson（严格 JSON、evidence_id 白名单、渲染审计 `citation_missing/line_missing/mismatch/id_leaked`）；源码占比默认 60%（聚合包身份页，默认 advisory，strict 阻断）；硬门禁扣留坏页，完整性默认警告发布。
- 报告/诊断：`report.json` 确定性（`generated_at` 占位、`phases` 0），真实计时在终端/NDJSON；完整参数/退出码见 [docs/operations-and-release.md](docs/operations-and-release.md)。

## 配置与安全

- 用户级可信配置 `~/.moonwiki/config.toml` 为六个 `model.*` 键 `model.{provider,model,base_url,token_env,max_output_tokens,response_timeout_ms}`（只存变量名；`response_timeout_ms` 1..600000，默认 300000；`--timeout-ms` 优先）；CLI > 用户级 > 默认，无隐式默认模型。
- 仓库 `.moonwiki.toml` 不可信：仅 `project/repository/monorepo/quality/filters/planner` 安全白名单，只能收窄或提高门槛；provider/网络/凭据/价格键被忽略并告警。
- 凭据：`--source-token-env` 只给远程 git，`--token-env` 只给模型；仅命令行显式 `--token-env` 可在省略 source 变量时回退 git 凭据；凭据不进 URL/argv/日志/缓存/报告。
- 预算：`--max-tokens` / `--max-cost`（需 `.moonwiki/pricing.toml`）硬上限，80% 告警、100% 停止保留部分（exit 5）；无 usage 的失败/取消记 unknown；per-run ledger。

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
