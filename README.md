# MoonWiki

[![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml)

MoonWiki 将 Git 仓库转换为一套结构清晰、可评审、可增量更新的 Markdown Wiki 页面，并把可核查的文件与行号引用作为核心契约，而不是让模型自由编造出处。

项目使用 [MoonBit](https://www.moonbitlang.com/) 编写，定位为可离线运行的命令行工具。生成结果直接落在文件系统中，因此可以提交、评审、在 CI 中 diff，也可以被编辑器与 Agent 复用。

> **项目状态（v0.1.1）：M2 第一批次、M3 主体批次与 M4 发布候选已收口。** M1（确定性底座）、M2 第一批次（可信生成：真实 provider 适配器、HTTP/TLS/代理/CA、远程 git、重试与预算、发布事务与崩溃恢复、CLI 端到端）、M3 主体（`.moonwiki/state.json`、`update` 增量与 AC-4、变更/恢复矩阵、config/pricing/doctor、AC-8 发布构建）与 M4（`coverage.md`/`coverage.json`/`.moonwiki/scope.json`、退出码裁决、`--max-pages`/scope glob/`--include` 等规格参数、`--source-token-env`、compare 降级、三平台 release 产物与干净安装验证）已落地，门禁 `moon run scripts/gate.mbtx` 全绿、**1538 项测试通过**。真实证据（B3）：私有远程 + 远程模型一次调用 **PASS**、真实 `mw update` 增量（无变更 0 调用 / 变更单页重生成）**PASS**、真实跨进程锁冲突与 staged 阶段 kill/恢复 **PASS**；**真实 committed 阶段 kill、断电持久性、真实磁盘满、企业代理 + 自定义 CA、L3 真实页面质量分、同口径基准**等仍为 `unverified`。细节与已知偏差见 [M2 第一批次交付记录](docs/m2-batch1-delivery.md)、[M3 主体交付记录](docs/m3-delivery.md) 与 [M4 交付记录](docs/m4-delivery.md)。

## 为什么需要另一个 Wiki 生成器？

多数 AI 文档工具以在线问答体验为中心，而 MoonWiki 解决的是另一个问题：产出团队可以**提交、评审并持续与代码保持同步**的 Wiki 页面。

- **引用校验契约** —— 核心以 `evidence_id` 白名单约束引用；JSON PageIr 输出会在写前校验路径、行号与内容哈希。默认 Markdown 生成路径尚未强制该格式，完整强制仍在收口中。
- **确定性控制面** —— 页面结构、导航、范围与预算均由确定性代码计算，只有页面正文由模型生成。
- **成本可控** —— 每次模型尝试都先按最坏情况预留预算，结束后再结算；可用 `--max-tokens` / `--max-cost` 设置单次运行的硬上限（`--max-cost` 需价格表）。
- **增量更新** —— 正确性由 manifest 与内容指纹决定，而不是仅依赖 `git diff`；人工修改过的页面会被保护，并在控制台与 `report.json` 警告中标记需复核。
- **默认安全** —— 仓库内配置被视为不可信输入；凭据不会写入 URL、日志、缓存或报告。

完整的产品与架构论证见 [docs/product-spec.md](docs/product-spec.md) 与 [docs/system-architecture.md](docs/system-architecture.md)。

## 架构一览

MoonWiki 按依赖方向划分为三个依赖区（`core` → `app` → `platform`/入口），依赖关系严格单向：

```
src/
├── core/          纯领域逻辑（不访问文件系统、网络、时钟或随机源）
│   ├── model      不可变仓库快照与证据值对象
│   ├── inventory  确定性文件发现与过滤
│   ├── graph      包图、依赖边与入口识别
│   ├── retrieval  分块、分词与 BM25
│   ├── document   页面 IR、Markdown 渲染、链接与 Mermaid 校验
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
├── platform/      平台适配器（只实现 api 声明的 SPI，不 import app/cli）
│   ├── local      FS、进程、HTTP/TLS/代理/CA、锁、journal、发布事务
│   ├── git        本地/bare 快照、plumbing、远程 clone/fetch/askpass
│   ├── model_*    openai / anthropic / gemini / ollama / azure
│   └── embedding  OpenAI-compatible embeddings（v0.2 可选）
├── cli/           参数、退出码、NDJSON、产物物化（只调用 api）
└── eval/          离线评测二进制（不被产品二进制依赖）
```

依赖方向由 `scripts/audit_deps.mbtx` 强制检查，并在 CI 中执行：

```
core  ←  app  ←  api  ←  platform
```

`core/` 下的任何包都不得访问文件、网络、环境变量或时钟；时间与随机性由调用方注入。

## 安装

### 预编译二进制（GitHub Release 附件待上传）

GitHub Release 附件当前尚未上传；上传后可从 [GitHub Releases](https://github.com/hnlyxiaobing/moonwiki/releases) 下载对应平台的归档
（Windows x86_64、macOS arm64、Linux x86_64），用 `SHA256SUMS` 校验后解压，将 `mw`（Windows 为 `mw.exe`）放入 `PATH`。当前可先使用下方 Mooncakes 安装。

```bash
# macOS / Linux 示例
sha256sum -c SHA256SUMS --ignore-missing
tar -xzf mw-0.1.1-linux-x86_64.tar.gz
./mw version
```

> macOS Intel（x86_64）暂不提供预编译产物：官方 MoonBit 工具链安装脚本目前不支持
> Darwin x86_64（`Unsupported platform`），待上游支持后恢复；详见
> [M4 交付记录](docs/m4-delivery.md) 的偏差清单。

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

```bash
# 1. 初始化项目配置与价格表模板（不会覆盖已有文件）
mw init

# 2. 配置模型（凭据只从环境变量读取，不写入仓库）
export OPENAI_API_KEY=***            # 或使用 --token-env 指定变量名
mw config set model.base_url https://api.openai.com/v1   # 仅用户级/CLI 显式配置
mw config set model.model <your-model>

# 3. 生成 Wiki（默认输出到 ./wiki）
mw generate https://github.com/owner/repo

# 4. 先看页面计划与成本，不调用模型
mw generate . --dry-run

# 5. 代码变更后增量更新；无变化时 0 次模型调用
mw update

# 6. 校验链接/Mermaid/frontmatter，并检索本地索引
mw validate
mw search "parse toml"
```

**提交建议（product-spec §5.2）**：`wiki/` 与 `.moonwiki/state.json` 默认建议提交；
`.moonwiki/cache/` 不提交；`.moonwiki/index/` 可选提交（便于 CI/其他机器复用）。
`mw init` 写出的 `.moonwiki/.gitignore` 只忽略 `pricing.toml` 与临时文件，并提示提交 state.json。

**凭据**：私有仓库用 `--source-token-env <ENV>`（只作用于远程 git），模型用
`--token-env <ENV>`（只作用于 provider）。缺省 `--source-token-env` 时回退到
`--token-env`（兼容旧用法）。凭据从不进入 URL、argv、日志、缓存键或报告。

## 命令与退出码

| 命令 | 作用 |
|---|---|
| `mw init` | 初始化 `.moonwiki.toml`、价格表模板与 `.gitignore` 建议 |
| `mw generate <source>` | 生成 Wiki（`--dry-run` 只输出计划与成本估算） |
| `mw update [path]` | 基于 `.moonwiki/state.json` 的增量更新 |
| `mw validate [path]` | 校验链接、Mermaid、frontmatter；有 PageIr/snapshot 时校验引用 |
| `mw search <query>` | 本地 BM25 检索（每次从源码重建；`--json` 仅摘要） |
| `mw index rebuild [path]` | 仅重建索引，不调用生成模型 |
| `mw config get/set/list` | 管理配置（信任域外的键会被拒绝） |
| `mw doctor` | 检查 git、模型、Token、磁盘与平台 |
| `mw version` | 版本信息 |

| 退出码 | 含义 |
|---|---|
| 0 | 成功 |
| 2 | 参数或配置错误（含 `--scope all` 缺少 `--allow-large-repo`） |
| 3 | 仓库访问失败（网络、权限、Token） |
| 4 | 超出仓库限制（文件数/总字节/单文件大小），或 Monorepo 需要 `--allow-partial` |
| 5 | 超出成本/token 上限，已保留部分输出 |
| 6 | 校验失败（引用/链接/Mermaid） |
| 7 | 模型调用失败且无法重试（含全部页面失败） |
| 8 | 内部错误 |

### 范围与页数

- `--max-pages <n|auto>`：页数硬上限；`auto` 按仓库规模取 10/18/25，所有取值最终封顶 30。
  页面少于 6 页时输出 “content may be insufficient” 警告。
- `--scope auto|all|changed|packages:<glob>`：`packages:` 支持 `*`、`**`、`?` glob；
  `changed` 无 git-diff 输入时降级为 `auto` 并显式告警；`all` 必须配合
  `--allow-large-repo`。
- `--package <glob>` / `--exclude-package <glob>`：在 `auto` 基础上强制纳入/排除包；
  排除优先。`--include` / `--exclude` 追加 inventory 过滤规则。
- `--allow-large-repo`：仅 CLI 显式参数可放宽仓库上限（配置文件只能收窄）。

### 产物

`wiki/` 下包含页面、`SUMMARY.md`、`report.json`、`coverage.md`、`coverage.json`
（`--single-file` 额外生成 `wiki.md`）；`.moonwiki/` 下包含 `state.json`、
`scope.json` 与 BM25 chunk 索引（`index/chunks.jsonl` + `manifest.json`）。

### 已知限制（v0.1）

- `report.json` 的 `generated_at` 是确定性占位 `1970-01-01T00:00:00Z`（不读取时钟，保证产物可复现）。
- `scope.json` 的 `scores` 使用规划优先级代理分值，不是 product-spec §5.6 的六因子评分；
  薄页可见性（thin pages）尚未生成，排除包只在 `coverage.md`/`scope.json` 中列出。
- `--scope changed` 目前等价于全仓 `auto`（增量更新由 `update` 的 manifest/fingerprint 负责）。
- `evidence_id` 强校验目前只覆盖 JSON PageIr 分支；默认 Markdown 生成路径尚未强制，PageIr 渲染器未接入主路径。
- `.moonwiki/index/` 导出的是 chunk 语料 + manifest，不是预构建倒排索引；`mw search` 每次从源码重建，`--json` 只返回摘要，不含 path/行号/分数/文本。
- 分词是语言无关的（标识符拆分 + ASCII 小写），没有中文分词、词干化或同义词扩展；中文自然语言查询的召回有限。
- VS Code 插件（v0.2）与 MCP（v0.3）尚未实现；非 Git 本地目录当前 exit 7。
- 真实故障（kill/断电/磁盘满/跨进程锁）、企业代理 + 自定义 CA、真实页面质量分/成本延迟
  等仍为 `unverified`；不得据此宣称达标。完整清单见 [M4 交付记录](docs/m4-delivery.md)。

## 开发

环境要求：`moon` 0.1.20261207 或更新版本。

仓库在本地开发和 CI 中使用统一的单一门禁：

```bash
moon run scripts/gate.mbtx
```

门禁按顺序执行：

1. `moon fmt --check`（**必须项目级、不带路径参数**；scoped `moon fmt <pkg>` 的行宽判定与项目级不同，会漏过收口检查）
2. `moon check --deny-warn`（警告即错误）
3. `moon test`
4. 依赖区审计（`scripts/audit_deps.mbtx`）
5. 可选的覆盖率棘轮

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

- [产品说明书](docs/product-spec.md)
- [系统架构设计](docs/system-architecture.md)
- [DSH 化开发方案](docs/dsh-development-plan.md)
- [项目申报书](docs/moonwiki-application.md)
- [M2 第一批次交付记录](docs/m2-batch1-delivery.md)
- [M3 主体交付记录](docs/m3-delivery.md)
- [M4 交付记录（v0.1 发布候选）](docs/m4-delivery.md)
- [L2 真实链路验收证据](docs/m2-l2-evidence.md)
- [L3 真实 judge 证据](docs/m2-l3-evidence.md)
- [发布构建与干净环境验证（AC-8）](docs/m2-release-build.md)
- [任务索引与交付记录](docs/tasks/INDEX.md)（历史冻结任务归档，只读）

## 路线图

| 里程碑 | 范围 | 状态 |
|--------|------|------|
| M0 | 关键假设：工具链、native、HTTP/TLS、原子写、canonical JSON、Mermaid spike | 已完成 |
| M1 | 确定性底座：Snapshot、清单、模块图、BM25、离线 validate/search、Session/CLI/eval | 已完成（956 测试全通过） |
| M2 | 可信生成：真实 provider、HTTP/TLS、重试、DAG、预算、页面正文与报告、单文件 | 第一批次已完成；真实网络 L2 已执行（直连；代理/CA 仍 `unverified`），PageIr 渲染与强引用校验仍在收口，见 [交付记录](docs/m2-batch1-delivery.md) 与 [L2 证据](docs/m2-l2-evidence.md) |
| M3 | 可持续更新：state.json、manifest 比较、人工保护、pending、0/1/5/20% 变更与恢复矩阵 | 主体已完成（真实故障实测、真实 update 链路与真实页面质量评测待后续），见 [M3 交付记录](docs/m3-delivery.md) |
| M4 | v0.1 发布候选：规格收口、覆盖率/范围产物、退出码裁决、发布构建与干净安装、真实证据 | v0.1.1 已完成：离线规格收口、三平台产物 + SHA256SUMS + 干净环境复验、B3 真实证据（私有+模型、真实 update、锁冲突/staged kill）；macOS Intel 因官方工具链不支持暂缺；独立 committed kill/磁盘满、L3 真实页面质量与同口径基准为 `unverified`；mooncakes `0.1.1` 已发布，GitHub Release 附件待上传，见 [M4 交付记录](docs/m4-delivery.md) |

## 许可证

Apache License 2.0，详见 [LICENSE](LICENSE)。

本项目为社区独立项目，非 MoonBit 官方产品。文中提及的 DeepWiki、deepwiki-open、CodeWiki 等名称及相关商标归各自权利人所有，仅用于事实性说明与比较，不表示任何隶属、合作或背书关系；本项目未复制或移植上述项目的代码与素材。

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交改动前请运行 `moon run scripts/gate.mbtx`，并确保工作区干净。开发红线见 [AGENTS.md](AGENTS.md) 与 `moonwiki-dev` 项目技能（DSH 会话中经 `skill` 加载）。
