# MoonWiki

![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)

把任意代码仓库变成可提交、可核对、可增量更新的 Markdown Wiki 与本地检索索引。

## 它是干什么的
面对陌生仓库，摸清代码结构、补齐文档、防止内容过期，往往都很费时。MoonWiki 一条命令把 Git 仓库或本地目录变成多页 Markdown Wiki，并把事实标回源码文件与行号；结果可 `diff`、提交、评审，也可离线检索。

## 能做什么
- **可提交的 Markdown Wiki**：多页导航、Overview/Architecture/模块页、coverage/report，直接进仓库评审。
- **引用可核查**：模型只能引用系统提供的源码片段，引用由系统渲染并审计 `path:Lstart-Lend`，坏引用在门禁扣留。
- **增量更新**：无变化 0 次模型调用，只重算受影响页面；人工修改默认保留并提示复核。
- **BM25 + CJK 检索**：预构建倒排索引，`mw search` 离线可查，查询时确定性字段加权。
- **零模型离线模式**：`--generator deterministic` 免 API key、零网络（默认生成器仍是 `llm`）。
- **集成**：只读 MCP（`search`/`read`/`coverage`）、VS Code 扩展与离线 VSIX、GitHub/GitLab CI 模板、多仓只读聚合。

**不做的事 / 边界**
- 远程源仅支持 HTTPS Git URL；不支持 SSH、`git@`、`git://`、`http://`。
- 仓库上限 50,000 文件 / 1 GiB，单文件 2 MiB；不跟随符号链接。
- 不做向量/embedding 检索（`--embed` 拒绝，明确决策）；不做聊天问答、Web UI 或云端托管。
- 质量/完整性门槛默认 advisory，`--strict-quality` 或 `validate --strict` 才阻断；MCP 只读，无写工具或 HTTP 传输。

## 安装
- **预编译二进制**：GitHub Releases 提供 Windows x86_64 / Linux x86_64 / macOS arm64（macOS Intel 暂不提供），按 `SHA256SUMS` 校验后放入 PATH。
- **Mooncakes**：`moon install hnlyxiaobing/moonwiki/src/mw@0.3.2`。

## 快速开始 A：零 key、零网络
复制到**不在 Git 仓库内**的临时目录（PowerShell 版见 [quickstart](examples/quickstart/README.md)）：
```bash
demo="$(mktemp -d)"
cp -r examples/quickstart/sample-repo "$demo/sample-repo"
cd "$demo"
mw generate sample-repo --generator deterministic --lang en --out wiki \
  --source-links none --structure-coverage complete --no-cache
mw validate sample-repo --strict --out wiki
mw search "greeter_fn_0_1" --json --limit 3
mw index rebuild sample-repo --json
```
成功锚点：generate `exit 0`、`pages: 2 accepted, 0 failed`（页数不足告警属预期）；validate `exit 0`、`is_ok: true`；search `exit 0`、`hits: 3`、`index_source: "prebuilt"`；index rebuild `exit 0`、`chunk_count: 8`。

## 快速开始 B：接真实模型
需自备 API key、联网并产生费用；默认生成器是 `llm`。凭据只存环境变量名，不存值；运行证据见 [docs/project-status.md](docs/project-status.md) §4（小夹具 smoke/update，非质量/成本结论）。
```bash
mw config set --user model.provider openai-compatible
mw config set --user model.model deepseek-chat
mw config set --user model.base_url https://api.deepseek.com
mw config set --user model.token_env DEEPSEEK_API_KEY
export DEEPSEEK_API_KEY="<你的 API Key>"   # bash；PowerShell: $env:DEEPSEEK_API_KEY = "<你的 API Key>"
mw generate .      # 输出当前目录 wiki/ 与 .moonwiki/
mw update .        # 增量；无变化 0 次模型调用
```

## 产物长什么样
```text
wiki/
  SUMMARY.md
  overview/overview.md · architecture/...
  coverage.md · coverage.json · report.json
.moonwiki/
  state.json · scope.json · ir/ · index/{chunks.jsonl,manifest.json,bm25/}
```
建议提交 `wiki/`、`.moonwiki/state.json` 与 `.moonwiki/ir/`；详见 [docs/operations-and-release.md](docs/operations-and-release.md) §4。实测引用片段：
```text
**代码来源**：greeter/pyproject.toml:L1-L5
```

## 集成与进阶
MCP 只读三工具（`search`/`read`/`coverage`）；VS Code 扩展与离线 VSIX；`init --ci` 生成 GitHub/GitLab 校验/刷新模板；`workspace search|coverage` 与 `mcp --workspace` 多仓只读聚合。参数/退出码见 [docs/operations-and-release.md](docs/operations-and-release.md) §3。

| 命令 | 作用 | 前置条件 |
|---|---|---|
| `mw generate . --dry-run` | 预览页面计划与估算，不写文件、不调用模型 | 本地源 |
| `mw update . --scope changed` | 只重算受影响页面，无变化 0 调用 | 可信旧 `.moonwiki/state.json`；模型见 B（零模型加 `--generator deterministic`） |
| `mw mcp` | 只读 stdio MCP Server | 已有 `wiki/` 与 `.moonwiki/index` |
| `mw init --ci github` | 写入离线 CI 校验模板（幂等） | 仓库根目录 |
| `mw workspace search "greeter_fn_0_1" --workspace . --limit 3 --json` | 跨成员聚合检索 | `.moonwiki-workspace.toml` + 成员 `wiki/` 与 `.moonwiki/index` |
| `mw workspace coverage --workspace . --json` | 跨成员聚合覆盖率 | 同上 |

## 安全与预算
- 凭据只经环境变量名进入内存，不进 URL、argv、日志、缓存或报告。
- 仓库 `.moonwiki.toml` 不可信，只允许白名单且只能收窄；provider/网络/凭据/价格键忽略并告警（[docs/operations-and-release.md](docs/operations-and-release.md) §2）。
- `--max-tokens` / `--max-cost` 硬上限：80% 告警、100% 停止并保留部分产物（exit 5；`--max-cost` 需价格表）；无变化重跑 0 次模型调用。

## 质量与文档
唯一完整门禁：`moon run scripts/gate.mbtx`（Windows 先设独立外部 TEMP，见 [docs/development-guide.md](docs/development-guide.md)）；另有离线验收矩阵与 VSIX 自测（`node packaging/package_vsix.js --self-test`）。状态/限制/未验证项只维护在 [docs/project-status.md](docs/project-status.md)；贡献者读 [AGENTS.md](AGENTS.md) 与开发指南。
## 许可证
Apache License 2.0，见 [LICENSE](LICENSE)。
独立社区项目，非 MoonBit 官方产品。
