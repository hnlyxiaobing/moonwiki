# MoonWiki

![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)

MoonWiki 将 Git 仓库转换为一套结构清晰、可评审、可增量更新的 Markdown Wiki 页面，并把可核查的文件与行号引用作为核心契约，而不是让模型自由编造出处。

项目使用 [MoonBit](https://www.moonbitlang.com/) 编写，定位为可离线运行的命令行工具。生成结果直接落在文件系统中，因此可以提交、评审、在 CI 中 diff，也可以被编辑器与 Agent 复用。

> **项目状态（v0.1.4，2026-12-15）：** M0–M4 已收口，并完成 2026-12 生成质量优化批次（默认 PageJson 协议、PageIr 10 种 block、DocKind/页面模板/树形布局、页面契约接入生成门禁与 `mw validate --strict`、`--out` 深度修复等）。门禁 `moon run scripts/gate.mbtx` 通过、**1694 项测试通过**；mooncakes `0.1.4` 已发布。已验证/未验证清单与已知限制见 [项目状态](docs/project-status.md)，现行设计见 [生成设计](docs/wiki-generation-design.md)。

## 为什么需要另一个 Wiki 生成器？

多数 AI 文档工具以在线问答体验为中心，而 MoonWiki 解决的是另一个问题：产出团队可以**提交、评审并持续与代码保持同步**的 Wiki 页面。

- **引用校验契约** —— 核心以 `evidence_id` 白名单约束引用；默认输出为严格 PageJson，写前校验路径、行号与内容哈希；只有显式 `--output-format markdown` 才降级为不做引用校验的纯 Markdown。
- **确定性控制面** —— 页面结构、导航、范围与预算均由确定性代码计算，只有页面正文由模型生成。
- **成本可控** —— 每次模型尝试都先按最坏情况预留预算，结束后再结算；可用 `--max-tokens` / `--max-cost` 设置单次运行的硬上限（`--max-cost` 需价格表）。
- **增量更新** —— 正确性由 manifest 与内容指纹决定，而不是仅依赖 `git diff`；`update` 会保留人工修改并标记待复核（`needs_review` / `pending_regeneration` / 报告 warnings），`generate` 在已有 state 时也会保留人工修改并告警，`--force` 可覆盖。
- **默认安全** —— 仓库内配置被视为不可信输入；凭据不会写入 URL、日志、缓存或报告。

完整的产品与架构论证见 [docs/product-spec.md](docs/product-spec.md) 与 [docs/system-architecture.md](docs/system-architecture.md)。

## 架构一览

MoonWiki 按依赖区隔离职责，依赖方向由 `scripts/audit_deps.mbtx` 在门禁与 CI 中机械校验：

```
src/
├── core/          纯领域逻辑（不访问文件系统、网络、时钟或随机源）
│   ├── model      不可变仓库快照与证据值对象
│   ├── inventory  确定性文件发现与过滤
│   ├── graph      包图、依赖边、入口与角色分类
│   ├── retrieval  分块、分词与 BM25
│   ├── document   页面 IR、渲染、页面契约、链接与 Mermaid 校验
│   ├── change     快照比较与影响传播
│   ├── context    证据表与上下文打包
│   ├── plan       确定性页面规划与范围收缩
│   └── reporting  运行报告、覆盖率汇总与确定性 JSON
├── app/           仅做编排；使用 core 契约与注入的 API
│   ├── runner     DAG 调度、预算账本、取消传播、重试策略与恢复决策
│   └── usecases   generate / update / validate / search / index / config / doctor
├── api/           唯一默认组装根 + 公共 SPI 边界（GitAccess、ModelProvider、EmbeddingProvider、RunControl）
│   ├── spi        冻结的 SPI 契约与离线假实现（Recording/Replay）
│   └── session    公共 Session 门面、可信组装、事务化发布与恢复入口
├── platform/      平台适配器（只实现 api 声明的 SPI，不 import app/cli/root-api）
│   ├── local      FS、进程、HTTP/TLS/代理/CA、锁、journal、发布事务
│   ├── git        本地/bare 快照、plumbing、远程 clone/fetch/askpass
│   ├── model_*    openai / anthropic / gemini / ollama / azure
│   └── embedding  OpenAI-compatible embeddings（v0.2 可选）
├── cli/           参数、退出码、NDJSON、产物物化（只调用 api）
├── mw/            薄入口包：仅调用 cli.run_main，使安装产物名为 mw
└── eval/          离线评测二进制（不被产品二进制依赖）
```

依赖区规则（`scripts/audit_deps.mbtx`，当前 24 个包 / 0 violations）：

- `core/**` 只能依赖 `core/**`；纯函数，时间与随机性由调用方注入。
- `api/spi` 只能依赖 `core/model` 与标准库。
- `app/**` 只能依赖 `core/**`、其它 `app` 包与 `api/spi`（不能依赖 platform 具体实现、`cli`、`api/session` 或 `eval`）。
- `platform/**` 只能依赖 `core/**`、`api/spi` 与其它 `platform` 包（不能依赖 app、cli、api/session）。
- `api/session`（api 根）是唯一默认组装根，可依赖 `core`、`app`、`api/spi` 与 `platform`，不能依赖 `cli`/`eval`。
- `cli/**` 与 `src/mw` 只能依赖 `api/session`、`api/spi`（及同区包），不直接依赖 `app/core/platform`。
- `eval/**` 是独立离线评测工具，产品二进制不依赖它。

`core/` 下的任何包都不得访问文件、网络、环境变量或时钟；时间与随机性由调用方注入。

## 安装

### 预编译二进制（GitHub Releases）

从 [GitHub Releases](https://github.com/hnlyxiaobing/moonwiki/releases) 下载对应平台的归档
（Windows x86_64、macOS arm64、Linux x86_64），用 `SHA256SUMS` 校验后解压，将 `mw`（Windows 为 `mw.exe`）放入 `PATH`。
若 Releases 页面暂无附件，可直接使用下方 Mooncakes 安装；发布与附件状态见 [项目状态](docs/project-status.md)。

```bash
# macOS / Linux 示例（归档版本以 Releases 实际发布为准）
sha256sum -c SHA256SUMS --ignore-missing
tar -xzf mw-0.1.4-linux-x86_64.tar.gz
./mw version
```

> macOS Intel（x86_64）暂不提供预编译产物：官方 MoonBit 工具链安装脚本目前不支持  
> Darwin x86_64（`Unsupported platform`），待上游支持后恢复；详见  
> [项目状态](docs/project-status.md) 的已知限制。

### Mooncakes 全局安装

```bash
moon install hnlyxiaobing/moonwiki/src/mw
mw version
```

`src/mw` 是薄入口包，安装产物名为 `mw`；实现位于 `src/cli`（本地开发可用  
`moon install ./src/mw --bin <dir>`，不产生该包之外的副作用）。

### 作为库依赖

```bash
moon add hnlyxiaobing/moonwiki
```

## 快速开始

**一次性配置**（Windows PowerShell 单行命令；只保存凭据的**变量名**，值不写入任何文件）：

```powershell
mw config set --user model.provider openai-compatible
mw config set --user model.model deepseek-chat
mw config set --user model.base_url https://api.deepseek.com
mw config set --user model.token_env DEEPSEEK_API_KEY
```

每次新开终端设置一次凭据（`export` 在 PowerShell 无效，多行反引号续行也不可靠，
请用单行）：

```powershell
$env:DEEPSEEK_API_KEY = "sk-..."
```

进入希望输出 Wiki 的目录，然后**不带任何 flags** 直接生成：

```powershell
Set-Location 'C:\Users\hnlyh\Downloads'
mw generate https://github.com/owner/repo
```

产物落在当前目录的 `wiki/`（`.moonwiki/state.json` 等同目录）。也可用仓库内嵌套相对路径（如 `--out wiki/v2`），相对引用前缀会按实际输出深度自动计算。绝对/仓库外 `--out`（含盘符）在默认 `relative` 源码链接下会被拒绝（exit 2），需改用 `--source-links none`（或仓库内相对 `--out`）；此时 `.moonwiki/state.json` 等状态产物落在该绝对父目录下。

其他常用命令：

```powershell
# 可在任意目录（包括生成目录）执行
mw generate https://github.com/owner/repo --dry-run   # 只看页面计划，不调用模型
mw update https://github.com/owner/repo               # 增量更新；无变化时 0 次模型调用
mw config --user list

# 需要本地 Git 仓库作为 source（默认当前目录；不是 Git 仓库会 exit 7）
mw validate                                           # 校验 wiki/（可加 --strict）
mw search "parse toml"
```

> 如果 Wiki 由远程 URL 生成到非 Git 目录，请改用本地 clone 作为 source（必要时用 `--out` 指向含 `wiki/` 的目录）；
> 引用校验以该本地 Git 快照为准。

**用户级可信配置**：`~/.moonwiki/config.toml`（Windows 为 `%USERPROFILE%\.moonwiki\config.toml`），
只接受 `model.provider` / `model.model` / `model.base_url` / `model.token_env` 四个键，
由 `mw config [list|get|set] --user` 读写；优先级为 CLI flags > 用户级配置 > 内置默认。
未配置 `model.token_env` 时依次按环境中的 `DEEPSEEK_API_KEY`、`OPENAI_API_KEY`、`MOONWIKI_API_KEY`、
`ANTHROPIC_API_KEY`、`GEMINI_API_KEY`、`AZURE_OPENAI_API_KEY` 推断变量名（只读取变量名，不读取值）。

仓库内 `.moonwiki.toml` 仍被视为不可信输入：只能用安全白名单键（`project.*`、`repository.*`、`monorepo.*`、`quality.*`，见 [运行与发布维护](docs/operations-and-release.md) §2；CLI 未显式指定时生效，CLI > 仓库配置 > 内置默认），禁止提供 provider / model / base_url / proxy / CA / 凭据 / pricing；`mw config set` 写入这些键会被拒绝（exit 2）并提示 `--user` 或 CLI 写法，手工写入的禁止键在加载时被忽略并告警。

**提交建议（product-spec §5.2）**：`wiki/` 与 `.moonwiki/state.json` 默认建议提交；  
`.moonwiki/cache/` 不提交；`.moonwiki/index/` 可选提交（便于 CI/其他机器复用）。  
`mw init` 写出的 `.moonwiki/.gitignore` 只忽略 `pricing.toml` 与临时文件，并提示提交 state.json。

**凭据**：私有仓库用 `--source-token-env <ENV>`（只作用于远程 git），模型用  
`--token-env <ENV>` 或用户级 `model.token_env`（只作用于 provider）。只有命令行**显式**  
给出的 `--token-env` 才会在省略 `--source-token-env` 时回退为 git 凭据（兼容旧用法）；  
用户级配置或平台推断出的变量名不会，避免把模型 API key 发给 GitHub。  
凭据从不进入 URL、argv、日志、缓存键或报告。

## 命令与退出码

| 命令 | 作用 |
| --- | --- |
| `mw init` | 写 `.moonwiki.toml`、`.moonwiki/pricing.toml` 与 `.moonwiki/.gitignore`（已存在则跳过并提示） |
| `mw generate <source>` | 生成 Wiki；`--dry-run` 只输出页面计划与成本估算，不调用模型 |
| `mw update <source>` | 基于 `.moonwiki/state.json` 的增量更新（输出固定为当前目录 `wiki/`；无变化 0 次模型调用） |
| `mw validate [source]` | 校验链接、Mermaid、frontmatter（存在时）；有 snapshot/evidence/IR 侧车时校验引用；`--strict` 额外要求无告警/无 unverified/严格 frontmatter/页面契约（失败 exit 6） |
| `mw search <query> [source]` | 本地 BM25 检索（从源码重建；`--limit` 默认 10；`--json` 只输出摘要） |
| `mw index rebuild [source]` | 重建 `.moonwiki/index/`（`--index <dir>` 可改目录）；`--embed` 在 v0.1 被拒绝（exit 2） |
| `mw config list/get/set` | 管理仓库配置；`--user` 读写用户级可信配置；`pricing init/set/list` 管理价格表 |
| `mw doctor` | 离线环境检查：git 仓库、配置与信任域、价格表、凭据环境变量是否存在、工作区可写性与平台 |
| `mw version` | 版本信息 |

> `validate` / `search` / `index rebuild` 的位置参数 `[source]` 缺省为当前目录（必须是本地 Git 仓库）；
> `config` 的完整语法为 `mw config <list|get|set> [key] [value] [--user]` 与 `mw config pricing <init|set|list>`。

| 退出码 | 含义 |
| --- | --- |
| 0 | 成功 |
| 2 | 参数或配置错误（含 `--scope all` 缺少 `--allow-large-repo`、绝对/外部 `--out` 与 `relative` 链接冲突、`--embed`、无效 `--source-links remote` 等） |
| 3 | 仓库访问失败（网络、权限、Token；含大部分 inventory 错误） |
| 4 | 超出仓库限制（文件数/总字节/单文件大小），或 Monorepo 规划收缩且未传 `--allow-partial` |
| 5 | 超出成本/token 上限，已保留部分输出 |
| 6 | 校验失败（引用/链接/Mermaid/frontmatter/页面契约，或 `validate --strict` 失败） |
| 7 | 模型调用失败且无法重试（含全部页面失败/被扣留） |
| 8 | 内部错误（含发布事务锁被占用、取消、状态损坏等） |

### 范围与页数

- `--max-pages <n|auto>`：页数硬上限；`auto` 按 eligible 文件数分档取 10（≤500）/ 18（≤5,000）/ 25（>5,000），所有取值最终封顶 30；页面少于 6 页时输出 “content may be insufficient” 警告。
- `--scope auto|all|changed|packages:<glob>`：`packages:` 支持 `*`、`**`、`?` glob；`changed` 目前降级为 `auto` 并显式告警；`all` 必须配合 `--allow-large-repo`。
- `--package <glob>` / `--exclude-package <glob>`：在 `auto` 基础上强制纳入/排除包；排除优先；`update` 同样支持。`--include` / `--exclude` 追加 inventory 过滤规则（仅 `generate` CLI）。
- `--allow-large-repo`：仅 CLI 显式参数可放宽仓库上限（仓库配置只能收窄）；默认上限 50,000 文件 / 1 GiB，放宽到 1,000,000 文件 / 2,147,483,647 字节（Int32 上限）。规划收缩未传 `--allow-partial` 时返回 exit 4。
- `update` 不支持 `--out`、`--max-pages`、`--single-file`、`--include`、`--exclude`、`--source-links`；输出固定为当前目录的 `wiki/`，`project.max_pages` 等仓库配置仍会生效。

### 输出目录

`--out` 默认 `wiki`，相对当前工作目录；支持嵌套相对路径（如 `--out wiki/v2`），相对引用前缀按实际输出深度计算，并与 `mw validate` 共用同一规则。绝对路径 / 盘符（如 `--out 'C:\Users\me\Downloads\wiki'`）在默认 `relative` 源码链接下会被拒绝（exit 2）；CLI 可用 `--source-links none` 放宽（`remote` 需要显式 commit 与远程 base，当前 CLI 不自动推导，会在调用模型前被拒绝），此时绝对路径被拆成「绝对父目录作为发布事务根 + 最后一段作为相对产物前缀」，`.moonwiki/state.json` 等状态产物落在该绝对父目录下。`UNC`、`C:relative`、`..` 与保留设备名会被拒绝。

### 进度与告警反馈

`generate` / `update` 在人类模式输出 stderr 状态行（启动行、阶段里程碑、页面进度、重试/失败、索引导出计数，带 `elapsed` 与诚实的 `remaining` 估计）、`--json` stdout NDJSON（事件带 `ts` 与单调 `seq`）与 stdout 完成摘要（`generate` 含 `pages`/`tokens`/`output`/`next`，`update` 含 `no_change`/`regenerated`/`preserved`/`needs_review`/`orphans`）。`--no-progress` 关闭状态行，`--json` 隐含关闭；每条可操作告警在 stderr 恰好打印一次。

敏感信息扫描只覆盖页面选中的证据，并在调用模型前完成脱敏/跳过；结果以聚合计数与分级记录在 `report.json` 的 `sensitive_scan` 字段，逐条命中明细不出现在终端或告警中（`--verbose` 至多输出一行计数）。完整契约见 [运行、部署与发布维护](docs/operations-and-release.md) §5。

### 产物

`wiki/` 下包含树形页面（如 `overview/overview.md`、`modules/<pkg>/...`）、`SUMMARY.md`、目录索引页、`report.json`、`coverage.md`、`coverage.json`（`--single-file` 额外生成 `wiki.md`）；`.moonwiki/` 下包含 `state.json`、`scope.json`、`ir/`（模板化 PageIr 侧车）与 BM25 chunk 索引（`index/chunks.jsonl` + `manifest.json`）。`generate`/`update` 通过 `.moonwiki/txn/` 发布事务写入产物（运行期目录），`state.json` 作为 terminal marker 最后提交。

### 已知限制（v0.1）

- `report.json` 的 `generated_at` 是确定性占位 `1970-01-01T00:00:00Z`，`phases` 耗时计数为 0；`scope.json` 的 `scores` 使用规划优先级代理分值，不是 product-spec §5.6 的六因子评分。
- 规划器目前只产出 Overview/Architecture/Module（根清单仓库不产出独立 Architecture 页）；thin 包合并与包可见性已实现，但厚包拆分、“其他模块索引页”、其余 DocKind 规划器、占位章节检测与长文档分块未完成。
- 默认生成走严格 JSON PageIr 并执行五类校验；显式 `--output-format markdown` 降级路径不做引用/契约校验（报告中标记 `not_run`）。PageJson 中非法 Mermaid 会整页扣留；`--source-links remote` 因 CLI 未注入 commit/remote base 会被拒绝（API 层可用）；`--scope changed` 目前等价于全仓 `auto`（显式告警）。
- `.moonwiki/index/` 只导出 chunk 语料 + manifest，不是预构建倒排索引；`mw search` 每次从源码重建，`--json` 只返回摘要；分词为语言无关（无中文分词/词干化）。
- VS Code 插件（v0.2）与 MCP（v0.3）尚未实现；非 Git 本地目录当前 exit 7；embedding/hybrid 推迟到 v0.2（`--embed` 拒绝）；真实故障矩阵、企业代理/CA、真实页面质量与契约通过率等仍为 `unverified`。完整清单见 [项目状态](docs/project-status.md)。

## 开发

环境要求：`moon` 0.1.20261207 或更新版本。

仓库在本地开发和 CI 中使用统一的单一门禁：

```bash
moon run scripts/gate.mbtx
```

门禁按顺序执行：

1. 版本同步（`moon.mod` 的 `version` 必须等于 `src/cli/commands.mbt` 的 `CLI_VERSION`）
2. `moon fmt --check`（**必须项目级、不带路径参数**；scoped `moon fmt <pkg>` 的行宽判定与项目级不同，会漏过收口检查）
3. `moon check --deny-warn`（警告即错误）
4. `moon test`
5. 依赖区审计（`scripts/audit_deps.mbtx --root .`）
6. 可选的覆盖率棘轮（`--coverage-max N`，未传时 SKIP）

`gate.mbtx` 还支持 `--json` 输出单行机器摘要；工作树不干净时只打印 `[WARN]`，不会因此失败。

也可以单独运行各项检查：

```bash
moon fmt
moon check --deny-warn
moon test
moon test --target native
moon bench
```

基准测试位于 [`benchmarks/`](benchmarks)，通过 `moon bench` 运行。

### 文档

- [文档索引](docs/README.md)（全部长期文档与阅读顺序）
- [产品说明书](docs/product-spec.md)
- [系统架构设计](docs/system-architecture.md)
- [现行生成设计](docs/wiki-generation-design.md)
- [开发指南](docs/development-guide.md)
- [运行、部署与发布维护](docs/operations-and-release.md)
- [项目状态与路线图](docs/project-status.md)
- [决策记录（ADR）](docs/decisions.md)
- [项目申报书](docs/moonwiki-application.md)

## 路线图

| 里程碑 | 范围 | 状态 |
| --- | --- | --- |
| M0 | 关键假设：工具链、native、HTTP/TLS、原子写、canonical JSON、Mermaid spike | 已完成 |
| M1 | 确定性底座：Snapshot、清单、模块图、BM25、离线 validate/search、Session/CLI/eval | 已完成 |
| M2 | 可信生成：真实 provider、HTTP/TLS、重试、DAG、预算、页面正文与报告、单文件 | 第一批次已完成；代理/CA 的真实网络分支仍未验证 |
| M3 | 可持续更新：state.json、manifest 比较、人工保护、pending、恢复矩阵 | 主体已完成 |
| M4 | v0.1 发布候选：覆盖率/范围产物、退出码、发布构建与干净安装、真实证据 | v0.1.1 起发布，后续版本至 v0.1.4 已发布到 mooncakes；详见项目状态 |
| 质量优化（2026-12） | 默认 PageJson、PageIr 扩展、DocKind/模板/树布局、校验与契约门禁、`--out` 深度 | L0～L3 绝大部分已完成；厚包拆分/长文档分块/结构图强编排部分完成；L4 评测未开始，详见 [项目状态](docs/project-status.md) |
| 下一步 | L4 真实基准、占位检测与规划器扩展、性能第二批、v0.2（embedding/插件） | 见 [项目状态](docs/project-status.md) §7 |

## 许可证

Apache License 2.0，详见 [LICENSE](LICENSE)。

本项目为社区独立项目，非 MoonBit 官方产品。文中提及的 DeepWiki、deepwiki-open、CodeWiki 等名称及相关商标归各自权利人所有，仅用于事实性说明与比较，不表示任何隶属、合作或背书关系；本项目未复制或移植上述项目的代码与素材。

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交改动前请运行 `moon run scripts/gate.mbtx`，并确保工作区干净。开发红线见 [AGENTS.md](AGENTS.md) 与 `moonwiki-dev` 项目技能（DSH 会话中经 `skill` 加载）。
