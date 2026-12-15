# MoonWiki 产品说明书

| 项目 | 内容 |
|---|---|
| 产品名称 | MoonWiki |
| 文档版本 | v1.0（范围冻结） |
| 文档日期 | 2026-12-09 |
| 产品形态 | MoonBit 原生 CLI + VS Code 插件 |
| 核心输入 | Git 仓库 URL 或本地目录 |
| 核心输出 | 可提交、可更新、可验证的 Markdown Wiki + 检索索引 |
| 明确不做 | 问答聊天、Web UI、在线托管、PR 评论机器人、代码修改 |

> 名称状态：MoonWiki 已确认可用；CLI 命令名使用 `mw`。Mooncakes 包名在发布前做最后一次重名复核。
>
> 实现状态提示（2026-12-12）：本文是范围冻结的产品规格（目标），不是实现状态。当前实现与偏差以 [m4-delivery.md](m4-delivery.md) 和 [system-architecture.md](system-architecture.md) §14 为准；VS Code 插件在 v0.2，MCP 在 v0.3，embedding/hybrid 在 v0.2。默认 `generate` 当前直接发布 Markdown，`evidence_id` 强校验与 PageIr/frontmatter 渲染尚未在默认路径闭环。

---

## 0. 一句话定义

**MoonWiki 是一个用 MoonBit 实现的命令行工具：输入一个代码仓库，输出一套结构清晰、引用可核查、可持续更新的 Markdown Wiki，并同时产出可供 IDE / Agent 使用的检索索引。**

它不试图成为“另一个 DeepWiki 聊天站”，而是成为**仓库文档的生成与维护工具**：结果落在文件系统里，可以提交、评审、 diff、CI 和 IDE 集成。

---

## 1. 背景与问题

### 1.1 用户问题

- 阅读陌生仓库的成本高：入口、模块边界、调用链、配置方式往往散落在代码和零散文档中。
- 现有 AI 文档工具多以“在线问答”为中心，输出不可维护、不可评审、不可离线使用。
- 自动生成的文档经常缺少可核查引用，读者无法判断内容是事实还是模型猜测。
- 大仓库生成慢、成本不可控，且质量随语言和仓库规模明显下降。
- 团队内网仓库、私有仓库无法使用托管式产品。

### 1.2 机会

公开基准显示，仓库级文档生成仍有明显提升空间：

- deepwiki-open 在 CodeWikiBench 上平均约 **50.05/100**，最好的仓库约 **65.12**。
- 官方 DeepWiki 平均约 **64.06**，CodeWiki 约 **68.79**。

因此，一个**以引用可核查为核心、质量目标 70+、成本可控、可本地运行**的 CLI 产品有明确差异化空间。

### 1.3 产品问题陈述

> 开发者需要一个可离线/可私有部署的命令行工具，把任意 Git 仓库转换为一套**可提交、可增量更新、引用可验证**的 Markdown Wiki；生成过程要可控成本、可解释覆盖范围，并产出可被其他工具复用的检索索引。

---

## 2. 产品定位

### 2.1 目标用户与核心任务

| 优先级 | 用户 | 核心任务 |
|---|---|---|
| P0 | 个人开发者 | 快速读懂陌生开源仓库，生成一份能放进自己笔记/仓库的 Wiki |
| P0 | 团队开发者 | 给内部仓库补一套可评审、可持续更新的架构与模块文档 |
| P1 | 开源维护者 | 为项目自动生成基础 Wiki，减少重复写作 |
| P1 | Agent / 工具链开发者 | 复用 MoonWiki 的检索索引做代码检索、IDE 辅助或 MCP 工具 |

### 2.2 用户价值

- **读得快**：先给结构，再给细节；架构图与模块图帮助建立心智模型。
- **信得过**：关键结论带文件与行号引用；不确定内容明确标注“推断”。
- **管得住**：单次运行成本上限、生成前预估、生成后报告。
- **留得下**：输出是 Markdown 文件，可提交、可 review、可 diff。
- **跟得上**：`update` 只重算变化部分，无变化不调用模型。
- **接得入**：导出 BM25 + 可选向量索引，供 IDE 插件和 Agent 使用。

### 2.3 与 deepwiki-open 的差异

| 维度 | deepwiki-open | MoonWiki |
|---|---|---|
| 产品形态 | Web 应用 + 后端服务 | CLI + VS Code 插件 |
| 核心交付 | 在线 Wiki + 聊天 | 可提交的 Markdown 文件 |
| 问答 | 内置 RAG 聊天 | 不做问答，导出检索索引 |
| 向量库 | FAISS + 本地 pickle | 默认 BM25；可选 embedding，无独立向量库 |
| 页面数 | 固定 4–6 / 8–12 页 | 按模块图动态规划，auto 档 6–25 页，硬上限 30 |
| 引用 | 页面级引用 | 文件 + 行号，必须可解析 |
| 更新 | 手动重新生成 | `update` 增量 + 人工修改保护 |
| 成本 | 无硬上限 | 预估 + 单仓库硬上限 |
| 部署 | Docker / 前后端 | 单二进制，Windows/macOS/Linux |

---

## 3. 产品目标与非目标

### 3.1 产品目标（v0.1）

1. 一条命令把公开或私有 Git 仓库生成多页 Markdown Wiki。
2. 同时支持单文件输出，便于粘贴到 PR、Issue 或知识库。
3. 所有事实性结论带可验证的文件/行号引用。
4. 自动生成 Mermaid 架构图，并做语法校验。
5. 输出覆盖率报告与生成报告（时间、token、成本、模型）。
6. 支持 `update`：基于 git diff + 内容哈希做增量，保护人工修改。
7. 导出可移植检索索引：默认 BM25，可选 embedding。
8. 支持中文/英文，默认中文。
9. 单二进制跨平台运行，允许调用系统 `git`。
10. 为 VS Code 插件提供稳定 CLI 契约。

### 3.2 明确非目标（v0.1）

- 不做聊天问答、不做 RAG Chat。
- 不做 Web UI、不做在线 Wiki 托管。
- 不做 PR 评论机器人、不做自动提交 PR。
- 不修改被分析的源代码。
- 不内置完整向量数据库服务（Milvus/Qdrant 等）。
- 不做多仓库联合 Wiki（v0.3 以后再评估）。
- 不做账号体系、团队权限、云端同步。
- 不承诺生成内容 100% 正确；承诺“可验证、可追溯、可人工复核”。

---

## 4. 用户故事

### US-1 生成公开仓库 Wiki

作为一名开发者，我输入 `https://github.com/org/repo`，希望在 10 分钟内得到一套多页 Markdown Wiki，包含概览、架构、模块、关键流程、配置说明和术语表。

**验收**：输出目录包含 `SUMMARY.md`、至少 8 个页面、至少 1 张 Mermaid 图、`report.json` 与 `coverage.md`。

### US-2 生成私有仓库 Wiki

作为团队成员，我希望通过环境变量提供 Token，生成公司私有仓库的 Wiki，且 Token 不出现在日志、输出和缓存中。

**验收**：支持 `GITHUB_TOKEN` / `GITLAB_TOKEN` / `GITEE_TOKEN`；日志脱敏；生成结果不含凭据。

### US-3 单文件输出

作为开源维护者，我希望用 `--single-file` 把整份 Wiki 合并成一个 `wiki.md`，方便贴到 Issue 或知识库。

**验收**：单文件包含目录、所有页面、Mermaid 代码块与引用链接。

### US-4 增量更新

作为仓库维护者，我在代码提交后运行 `mw update`，只希望重新生成受影响的页面，并保留我手工改过的页面。

**验收**：无代码变化时 0 次模型调用；小于 5% 变更时更新时间 ≤2 分钟；人工修改页面默认不被覆盖，并在报告中标记“需复核”。

### US-5 生成前预估成本

作为成本敏感用户，我希望在真正调用模型前看到页面计划、预计 token 与预计费用，并可设置硬上限。

**验收**：`--dry-run` 输出页面计划与成本估算；`--max-cost` 触发时优雅停止并保留已完成页面。

### US-6 导出检索索引

作为 IDE 插件开发者，我希望 MoonWiki 生成稳定格式的检索索引，使插件可以按关键词或语义检索代码片段。

**验收**：索引包含 chunk 内容、文件路径、起止行、标题路径、内容哈希；支持 `mw search` 自检。

### US-7 VS Code 内生成与更新

作为 VS Code 用户，我希望在命令面板执行“MoonWiki: Generate Wiki”和“MoonWiki: Update Wiki”，并在输出面板看到进度与报告。

**验收**：插件调用本地 `mw` 二进制；支持选择仓库、语言、输出目录；失败时展示可读错误。

---

## 5. 产品范围

### 5.1 输入范围

| 输入类型 | v0.1 | 说明 |
|---|---|---|
| GitHub 公开仓库 | 支持 | HTTPS URL |
| GitHub 私有仓库 | 支持 | Token，`repo` scope |
| GitLab 公开/私有 | 支持 | `read_repository` scope |
| Gitee 公开/私有 | 支持 | 只读仓库权限 |
| 本地目录 | 支持 | 需是 Git 仓库；非 Git 目录当前 exit 7（降级模式待 v0.2 裁决） |
| 分支 / Tag / Commit | 支持 | `--branch` / `--tag` / `--commit` |
| 子目录 | 支持 | `--subdir`，用于 monorepo 单包 |
| 多包 monorepo | 支持（范围收缩模式） | 自动选包、预算控制、显式排除；见 5.6 |
| 非 Git 压缩包 / 任意 URL | 不支持 | 后续评估 |

**安全限制默认值**（可配置）：

- 仓库大小上限：1 GiB。
- 文件数上限：50,000。
- 单文件读取上限：2 MiB。
- 跳过二进制、构建产物、依赖目录、锁文件、压缩包、媒体文件。
- 超过上限时：拒绝或要求 `--allow-large-repo`，并给出明确提示。

### 5.2 输出范围

默认输出到仓库根目录的 `wiki/`：

```text
wiki/
├── SUMMARY.md                 # 导航
├── mkdocs.yml                 # 可直接用 mkdocs 预览（可选生成）
├── 00-overview.md             # 项目概览 / 技术栈
├── 01-architecture.md         # 架构总览 + Mermaid
├── modules/
│   ├── <module-a>.md
│   └── <module-b>.md
├── flows/
│   ├── request-flow.md
│   └── data-flow.md
├── 90-api-config.md           # API / 配置 / 部署
├── 95-glossary-faq.md         # 术语表 / FAQ
├── assets/
│   └── diagrams/              # 可选：导出的图源文件
├── coverage.md                # 人类可读覆盖率报告
├── coverage.json              # 机器可读覆盖率
└── report.json                # 生成报告（时间、token、成本、模型）
```

同时生成状态与索引目录：

```text
.moonwiki/
├── state.json                 # 页面哈希、证据哈希、人工修改检测
├── cache/                     # 克隆缓存、模型响应缓存（默认不入库）
└── index/
    ├── manifest.json          # 索引版本、commit、语言、统计
    ├── chunks.jsonl           # 每个 chunk 一行
    ├── bm25/                  # 倒排索引
    └── vectors.sqlite         # 可选：--embed 时生成
```

**提交建议（默认）**：

- `wiki/` 与 `.moonwiki/state.json` **默认建议提交**；产品文档、Quick Start 和 `mw init` 的提示都按“提交”引导。
- CLI **不自动执行** `git add` / `git commit`，提交动作始终由用户或 CI 控制。
- `.moonwiki/cache/` 不提交。
- `.moonwiki/index/` 可选提交，便于 CI/其他机器复用；体积过大时可只提交 `manifest.json`。

### 5.3 Wiki 内容结构

| 页面 | 是否必需 | 内容 |
|---|---|---|
| 概览 | 必需 | 项目用途、技术栈、目录结构、快速开始、阅读路线 |
| 架构 | 必需 | 组件边界、依赖方向、运行时拓扑、Mermaid 架构图 |
| 模块页 | 按模块图动态生成 | 职责、公开接口、关键类型、依赖、常见改动点 |
| 关键流程 | 按仓库内容动态生成 | 请求链路、数据流、启动流程、任务调度等 |
| API / 配置 / 部署 | 有则生成 | 对外接口、环境变量、构建与部署方式 |
| 术语表 / FAQ | 必需 | 领域术语、容易误解的概念、常见问题 |
| 覆盖率报告 | 必需 | 已分析/跳过文件、未覆盖模块、原因 |

**页面数量策略**：

- 由模块图和仓库规模决定，不固定为 4–12 页。
- 默认 `--max-pages auto`：小仓库 6–10 页、中型 10–18 页、大型 15–25 页；硬上限 30 页。
- `--max-pages <n>` 可覆盖自动值。
- 页面少于 6 页时给出“内容可能不足”警告。
- 大仓库优先保证架构与模块覆盖，不追求逐文件页面。

### 5.4 检索索引范围

采用方案 B：**默认 BM25，可选 embedding，混合检索**。

- 默认不调用 embedding，零额外成本、完全离线、确定性。
- `--embed` 开启向量索引；embedding 通过 OpenAI 兼容接口或本地 Ollama。
- 检索排序：BM25 + 向量余弦，使用 RRF（Reciprocal Rank Fusion）融合。
- 索引格式版本化，带 `schema_version`，供 IDE/Agent 稳定消费。
- 不提供常驻服务；索引是本地文件。

### 5.5 VS Code 插件范围（v0.2）

- 命令：
  - `MoonWiki: Generate Wiki`
  - `MoonWiki: Update Wiki`
  - `MoonWiki: Open Wiki`
  - `MoonWiki: Show Coverage Report`
  - `MoonWiki: Set Model / API Key`
- 能力：
  - 选择当前工作区或输入仓库 URL。
  - 选择语言、输出目录、是否启用 embedding。
  - 流式展示 CLI 进度与错误。
  - 生成完成后打开 `wiki/SUMMARY.md`。
- 不做：
  - 插件内聊天。
  - 插件内编辑 Wiki（用 VS Code 原生编辑）。
  - 云端同步。

### 5.6 Monorepo 与范围收缩

#### 设计原则（第一性原理）

1. **读者价值不均匀**：入口、共享库、公共 API、核心运行时比边缘脚本更值得深入。
2. **成本超线性**：页面数和上下文增长会带来 token、时间和失败率的超线性增长，必须有硬预算。
3. **静默遗漏比显式排除更糟**：宁可生成“薄页面 + 明确说明”，也不能让用户误以为已覆盖全仓库。
4. **选择必须确定、可解释、可覆盖**：同一 commit、同一配置得到相同选包结果；每个排除项有原因；用户可强制覆盖。

#### 触发条件（任一满足）

- 检测到 ≥8 个可识别包。
- 可分析文件数 ≥20,000。
- 预估成本或 token 用量 ≥ 用户上限的 80%。
- 页面计划超过 `--max-pages`。

#### 包识别

- 清单文件：`package.json`、`Cargo.toml`、`go.mod`、`pyproject.toml`、`pom.xml`、`build.gradle(.kts)`、`*.csproj`、`moon.mod`、`moon.mod.json`、`moon.pkg`、`composer.json`、`Gemfile`、`mix.exs`。
- 工作区标记：`pnpm-workspace.yaml`、`lerna.json`、`nx.json`、`turbo.json`、`go.work`、Cargo `[workspace]`。
- 识别深度 ≤4；跳过 `node_modules`、`vendor`、`dist`、构建产物。
- 无法识别包时，降级为“顶层目录”作为范围单位，并在报告中标注低置信度。

#### 选包评分

```text
score = 0.30 * fan_in        # 被多少内部包依赖（共享库优先）
      + 0.20 * entrypoint    # 是否有 main/index/server/app/CLI 入口
      + 0.15 * public_api    # 公开导出/公共模块比例
      + 0.15 * doc_gap       # 现有文档越少，生成价值越高
      + 0.10 * size          # 规模（log 归一化）
      + 0.10 * churn         # 近 90 天变更频率
```

同分时按包路径字典序排序，保证确定性。评分明细写入 `scope.json`。

#### 预算分配

| 规则 | 值 |
|---|---|
| 固定页面 | 概览、架构、API/配置、术语表，共 4 页 |
| 每个深度包 | 1 页；>5 万行的包可 2 页或按子目录拆分 |
| 深度包上限 | 中型仓库 8 个；大型仓库 12 个 |
| 微型包合并 | <5,000 行或 <50 文件的包，按顶层目录合并为 1 页 |
| 排除包可见性 | 统一生成 1 个“其他模块索引”薄页面，列出路径、清单描述、README 摘要和纳入命令 |
| 硬上限 | 30 页；达到上限时减少深度包，不减少排除包的可见性 |

**默认阈值**：

| 条件 | 行为 |
|---|---|
| ≤5 个包 | 不收缩，全部深度生成 |
| 6–8 个包 | 预算允许则全部深度；否则按评分取舍 |
| >8 个包 | 深度生成 Top 8（中型）/ Top 12（大型），其余薄页面 |
| 单包 <5,000 行或 <50 文件 | 合并到目录页 |
| 单包 >50,000 行 | 拆分为 2 页，或按一级子目录拆分 |
| 预估成本 >80% 上限 | 提前收缩，并显示“预算保护”提示 |
| 页面计划 >上限 | 优先牺牲深度包，保留架构、入口与排除包索引 |

#### 交互方式

- `--scope auto`（默认）：自动选包。
- `--scope all`：强制全量；必须同时传 `--allow-large-repo`，否则拒绝。
- `--scope changed`：只处理变更包（`update` 默认）。
- `--scope packages:<glob>`：只处理匹配的包。
- `--package <glob>`：强制纳入某个包，可重复。
- `--exclude-package <glob>`：强制排除某个包，可重复。
- `--allow-partial`：允许在非交互环境生成部分范围。

**TTY 交互**（检测到需要收缩时）：

```text
检测到 24 个包，当前预算可深入 8 个。
[1] 自动选择（推荐）
[2] 手动选择
[3] 全部生成（预计超出预算）
[4] 取消
选择 [1]:
```

**非 TTY / CI**：如果需要收缩但未传 `--allow-partial`，直接退出码 4，并提示：

```text
检测到 24 个包，默认范围只能深入 8 个。
请使用 --dry-run 查看范围计划，或传 --allow-partial 接受部分覆盖。
```

#### 输出与可解释性

- `.moonwiki/scope.json`：选中的包、排除的包、评分、原因、预算、页面分配。
- `report.json`：`scope_contracted: true/false`、`package_visibility: 100%`、`deep_packages`、`thin_packages`。
- `coverage.md` 顶部固定输出“范围说明”，并给出纳入被排除包的精确命令。

#### 更新时的范围

- 默认复用上次 `scope.json`。
- 变更包若已在范围内：正常更新。
- 变更包若在范围外：生成/更新薄页面，并在报告中标记“建议纳入深度范围”。
- 架构页在模块摘要变化时重建；不因单个边缘包变更而全量重写。

### 5.7 库 API

MoonWiki 同时提供 MoonBit 库 API，CLI 是库的第一个消费者。

- 安装：`moon add <owner>/<module>`。
- 核心能力：
  - `generate(source, options) -> GenerationReport`
  - `update(path, options) -> GenerationReport`
  - `validate(path) -> ValidationReport`
  - `search(index_path, query, options) -> SearchResult`
- 可替换接口：
  - 模型 provider（OpenAI-compatible / Anthropic / Gemini / Ollama）
  - embedding provider
  - Git 访问层（系统 git / 自定义实现）
  - 进度事件与取消令牌
- 约束：
  - 无全局单例、无隐式网络请求。
  - 所有输出路径显式传入。
  - 库 API 遵循语义化版本；CLI 参数变化不等于库 API 破坏性变更。

---

## 6. CLI 规格

### 6.1 命令总览

| 命令 | 作用 |
|---|---|
| `mw init` | 初始化配置、价格表模板与 `.gitignore` 建议 |
| `mw generate <source>` | 生成 Wiki |
| `mw update [path]` | 增量更新已有 Wiki |
| `mw validate [path]` | 校验引用、链接、Mermaid、frontmatter |
| `mw search <query>` | 查询本地检索索引，自检/给其他工具调用 |
| `mw index rebuild [path]` | 仅重建索引，不调用生成模型 |
| `mw config get/set/list` | 管理配置 |
| `mw doctor` | 检查 git、模型、Token、磁盘、平台 |
| `mw version` | 版本信息 |

### 6.2 `generate` 关键参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `<source>` | 必需 | Git URL 或本地路径 |
| `--out <dir>` | `./wiki` | 输出目录 |
| `--lang <zh\|en>` | `zh` | 输出语言 |
| `--single-file` | 关 | 额外生成 `wiki.md` |
| `--branch` / `--tag` / `--commit` | 默认分支 | 指定版本 |
| `--subdir <path>` | 无 | 只分析子目录 |
| `--include <glob>` | 无 | 覆盖默认包含规则 |
| `--exclude <glob>` | 内置规则 | 追加排除规则 |
| `--max-pages <n\|auto>` | `auto` | 页面数上限；auto 按仓库规模取 10/18/25，硬上限 30 |
| `--max-cost <usd>` | 未设置 | 单仓库成本硬上限；需先配置 `pricing.toml` |
| `--max-tokens <n>` | 未设置 | 总 token 硬上限；未配置价格表时的替代保护 |
| `--scope <auto\|all\|changed\|packages:glob>` | `auto` | Monorepo 范围策略 |
| `--package <glob>` | 无 | 强制纳入某个包，可重复 |
| `--exclude-package <glob>` | 无 | 强制排除某个包，可重复 |
| `--allow-partial` | 关 | 非交互环境允许部分范围生成 |
| `--allow-large-repo` | 关 | 允许超过默认仓库限制或 `--scope all` |
| `--model <name>` | 用户配置 | 覆盖配置中的模型 |
| `--provider <name>` | `openai-compatible` | 模型提供商 |
| `--base-url <url>` | 配置值 | 模型 API 地址；离线网关填内网地址 |
| `--proxy <url>` | 环境变量 | HTTP/HTTPS 代理；支持 `http://user:pass@host:port` |
| `--no-proxy` | 关 | 本次运行禁用代理 |
| `--ca-bundle <path>` | 环境变量 | 追加自定义 CA（PEM） |
| `--token-env <ENV>` | 按平台推断 | 从环境变量读取 Token |
| `--embed` | 关 | 生成向量索引 |
| `--index <dir>` | `.moonwiki/index` | 索引输出目录 |
| `--source-links <relative\|remote\|none>` | `relative` | 引用链接形式 |
| `--dry-run` | 关 | 只输出页面计划与成本估算 |
| `--force` | 关 | 覆盖人工修改页面 |
| `--json` | 关 | 机器可读输出 |
| `--verbose` | 关 | 详细日志 |

### 6.3 使用示例

```bash
# 首次使用：生成配置与价格表模板
mw init

# 公开仓库，默认中文，多页输出
mw generate https://github.com/owner/repo

# 私有仓库，Token 从环境变量读取
GITHUB_TOKEN=*** mw generate https://github.com/org/private-repo

# Monorepo：自动选包，非交互环境允许部分覆盖
mw generate https://gitlab.com/org/mono --scope auto --allow-partial

# 只生成指定包，输出英文，限制 12 页
mw generate https://gitlab.com/org/mono --scope packages:"packages/api/**" \
  --lang en --max-pages 12

# 先看页面计划与成本，不调用生成模型
mw generate https://github.com/owner/repo --dry-run

# 生成单文件，并额外生成向量索引
mw generate . --single-file --embed

# 代码变更后增量更新
mw update

# 校验引用、链接与 Mermaid
mw validate

# 企业代理 + 自定义 CA
HTTPS_PROXY=http://proxy.corp:8080 \
mw generate https://github.com/org/repo --ca-bundle ./corp-root-ca.pem

# 内网离线模型网关（OpenAI 兼容）
mw generate https://gitlab.corp/team/repo \
  --provider openai-compatible \
  --base-url http://llm-gateway.corp/v1 \
  --model internal-doc-model

# 自检检索索引
mw search "请求如何进入 handler"
```

### 6.4 退出码

| 退出码 | 含义 |
|---|---|
| 0 | 成功 |
| 2 | 参数或配置错误 |
| 3 | 仓库访问失败（网络、权限、Token） |
| 4 | 超出仓库限制，或 Monorepo 需要 `--allow-partial` |
| 5 | 超出成本上限，已保留部分输出 |
| 6 | 校验失败（引用/链接/Mermaid） |
| 7 | 模型调用失败且无法重试 |
| 8 | 内部错误 |

### 6.5 配置文件

仓库根目录 `.moonwiki.toml`（可选；CLI 参数优先）：

```toml
[project]
language = "zh"
output = "wiki"
max_pages = "auto"
# max_cost_usd = 3.0        # 可选；需同时配置 pricing.toml
# max_total_tokens = 2000000

[model]
provider = "openai-compatible"
# model = "由用户在 init 时填写"
base_url = "https://api.openai.com/v1"
api_key_env = "OPENAI_API_KEY"
# auth = "bearer"        # bearer | none；内网无鉴权网关设为 none

[network]
# 优先级：CLI 参数 > 环境变量 > 本配置 > 系统默认
# proxy = "http://proxy.corp:8080"
# no_proxy = "localhost,127.0.0.1,.corp"
# ca_bundle = "./corp-root-ca.pem"
# 代理认证建议使用 URL 或 MOONWIKI_PROXY_PASSWORD，不写入仓库

[index]
mode = "bm25"          # bm25 | hybrid
embed = false
embedding_model = "text-embedding-3-small"

[repository]
include = []
exclude = ["vendor/**", "dist/**", "node_modules/**"]
max_size_mib = 1024
max_files = 50000

[monorepo]
scope = "auto"         # auto | all | changed | packages:<glob>
max_deep_packages = 8
allow_partial = false

[quality]
require_citations = true
require_mermaid_check = true
coverage_warn_below = 0.9
```

价格表由使用者维护，单独放在 `.moonwiki/pricing.toml`：

```toml
# 示例模板；数值需用户按自己的 provider 账单填写
[models."<model-name>"]
input_usd_per_million = 0.0
output_usd_per_million = 0.0
```

- 未配置价格表时：`report.json` 仍输出 token，但不输出美元金额。
- 未配置价格表却传了 `--max-cost`：退出码 2，并提示先运行 `mw config pricing init`，或改用 `--max-tokens`。
- MoonWiki 不内置、不保证任何模型价格；价格变化由使用者自行维护。

### 6.6 分发与安装

- 预编译单二进制：Windows x86_64、macOS（Apple Silicon / Intel）、Linux x86_64。
- 通过 SHA256SUMS 校验。
- Mooncakes 全局安装：

```bash
moon install <owner>/<module>/<pkg>
```

- **安装方式区分**：
  - CLI 全局安装：`moon install <owner>/<module>/<pkg>`。
  - 作为库依赖嵌入：`moon add <owner>/<module>`。
- 可选：Homebrew / Scoop / Winget（v0.2 评估）。

---

## 7. 生成流水线

```text
解析输入
  → 认证与克隆（系统 git）
  → 文件盘点与过滤（.gitignore、二进制、体积、敏感文件）
  → 语言识别与模块图构建
  → 页面计划（确定性）
  → 检索索引（BM25；可选 embedding）
  → 逐页上下文打包（模块图 + 混合检索）
  → LLM 生成（结构化输出）
  → 校验（引用 / 链接 / Mermaid / frontmatter）
  → 组装导航与单文件
  → 生成报告与覆盖率
  → 原子写入 + 状态/缓存
```

### 7.1 关键设计

1. **模块图优先**：先构建目录/模块/依赖关系，再决定页面，不把整仓库直接塞给模型。
2. **分层摘要**：模块页先生成，架构页基于模块页摘要合成，避免上下文爆炸。
3. **页面计划确定性**：同一 commit、同一配置生成相同页面结构；内容允许模型波动。
4. **成本前置**：`--dry-run` 估算 token 与费用；运行中实时累计。
5. **失败可恢复**：单页失败不拖垮整个任务；重试后仍失败则写占位页并在报告中标记。
6. **原子写入**：先写临时目录，校验通过后替换，避免半成品污染。

---

## 8. 输出契约

### 8.1 页面 frontmatter

```yaml
---
title: "认证模块"
slug: "modules/auth"
order: 20
generated_at: "2026-12-09T10:00:00Z"
commit: "<sha>"
model: "gpt-5-mini"
language: "zh"
confidence: "high"        # high | medium | low
sources:
  - "src/auth/login.ts"
  - "src/auth/session.ts"
---
```

### 8.2 引用规范

- 事实性段落必须带引用，格式：

```markdown
登录流程由 `AuthService.login` 发起，并在失败时触发限流。[src/auth/login.ts#L42-L78](../src/auth/login.ts#L42-L78)
```

- 行号必须真实存在于指定 commit。
- `--source-links remote` 时，链接到对应托管平台的 commit/blob URL。
- 无法确认的内容必须使用引用块标注：

```markdown
> 推断：该模块可能通过环境变量读取超时配置，但未找到显式读取代码。
```

- 每个页面至少引用 5 个不同源文件（页面天然不足 5 个文件时除外，并在报告中说明）。

### 8.3 Mermaid 规范

- 图必须放在 ```mermaid 代码块中。
- v0.1 支持：`flowchart`、`sequenceDiagram`、`classDiagram`、`stateDiagram`、`erDiagram`。
- 图类型由仓库内容决定，不强制每页都有图。
- 生成后做语法校验；失败时：
  1. 尝试一次自动修复；
  2. 仍失败则替换为“图生成失败”说明 + 文字描述；
  3. 在 `report.json` 中记录警告，不输出坏图。

### 8.4 检索索引契约（schema v1）

`chunks.jsonl` 每行：

```json
{
  "schema_version": 1,
  "id": "src/auth/login.ts#L42-L78",
  "path": "src/auth/login.ts",
  "start_line": 42,
  "end_line": 78,
  "language": "typescript",
  "kind": "code",
  "heading_path": ["Authentication", "Login"],
  "content_hash": "sha256:...",
  "text": "..."
}
```

`manifest.json` 至少包含：

- `schema_version`
- `repo_url`
- `commit`
- `generated_at`
- `file_count`
- `chunk_count`
- `languages`
- `index_mode`（`bm25` / `hybrid`）
- `embedding_model`（可选）

**兼容性承诺**：schema v1 内新增字段不破坏旧消费者；破坏性变更升级 major 版本。

实现状态：v0.1 当前只产出 `chunks.jsonl` + `manifest.json`；`bm25/` 是预留的私有物理格式，尚未落地；`mw search` 在内存重建 BM25，不读取导出文件。

### 8.5 报告契约

`report.json` 至少包含：

- 工具版本、模型、provider、语言、commit；
- 页面计划与实际页面；
- 各阶段耗时；
- 输入/输出 token、估算成本；
- 引用校验、链接校验、Mermaid 校验结果；
- 覆盖率（eligible / analyzed / skipped / skipped_reasons）；
- 警告与错误列表；
- 是否触发成本上限、是否部分完成。

---

## 9. 质量与成功标准

### 9.1 成功标准：选择“超越”档

主基准：**10 万行代码仓库、冷启动全量生成**。

| 指标 | 目标 |
|---|---|
| 全量生成时间 | p50 ≤ 10 分钟；p95 ≤ 15 分钟 |
| 页面数 | 10–18 页 |
| 文档质量分（CodeWikiBench 口径） | ≥ 70 / 100 |
| 单仓库成本 | ≤ $3（按用户维护的价格表计算） |
| 增量更新时间（变更 ≤5%） | ≤ 2 分钟 |
| 无变更重跑 | 0 次生成模型调用 |
| 引用有效率 | 100% |
| Mermaid 校验通过率 | 100% |
| 代码文件覆盖率 | ≥ 90%（排除项需有记录） |

辅助规模档位（工程约束，不作为“超越”主承诺）：

| 规模 | 全量时间 | 页面数 | 质量分 | 成本 |
|---|---|---|---|---|
| 1 万行 | ≤2 分钟 | 6–10 | ≥70 | ≤$0.50 |
| 10 万行 | ≤10 分钟 | 10–18 | ≥70 | ≤$3 |
| 50 万行 | ≤30 分钟 | 15–25 | ≥68 | ≤$8 |
| 100 万行以上 | 允许缩小范围 | 15–25 | ≥65 | ≤$10 |

100 万行以上仓库允许“范围收缩模式”：优先覆盖入口、核心模块和配置，必须在 `coverage.md` 中明确未覆盖区域。

### 9.2 基准方法

固定基准仓库集，覆盖三类语言与三种规模：

- S：约 1 万行，TypeScript 或 Python。
- M：约 10 万行，TypeScript + Python 各一个。
- L：约 50 万行，Go 或 Java。

每个仓库记录：

- 冷启动全量时间；
- 页面数；
- 引用有效率；
- 覆盖率；
- token 与成本；
- CodeWikiBench 风格 rubric 得分；
- `update` 在 1%、5%、20% 变更下的时间与成本；
- 无变更重跑调用次数。

对比基线：

- deepwiki-open：CodeWikiBench 平均 50.05（最佳 65.12）。
- 官方 DeepWiki：64.06（2026-09 复跑 65.06）。
- CodeWiki：68.79（复跑 69.79）。

说明：基准分数来自公开论文与复跑数据，仅用于目标设定；MoonWiki 的最终得分需用同一套 rubric 与 judge 实测。

### 9.3 验收场景

| 编号 | 场景 | 通过条件 |
|---|---|---|
| AC-1 | 公开 GitHub 仓库生成 | 生成多页 Wiki、导航、报告；引用与 Mermaid 校验通过 |
| AC-2 | 私有仓库生成 | Token 不泄露；生成成功；日志脱敏 |
| AC-3 | 单文件模式 | `wiki.md` 包含目录、全部页面、引用、Mermaid |
| AC-4 | 增量更新 | 无变更 0 次模型调用；人工修改页面不被覆盖并标记 |
| AC-5 | 成本上限 | 超限时优雅停止，保留已完成页面，退出码 5 |
| AC-6 | 检索索引 | `chunks.jsonl` 字段完整；`mw search` 可命中 |
| AC-7 | 质量校验 | 伪造引用/坏 Mermaid 被 `validate` 拦截 |
| AC-8 | 跨平台 | Windows/macOS/Linux 均可运行，路径与换行正确处理 |
| AC-9 | VS Code 插件 | 命令面板可生成/更新/打开 Wiki，错误可见 |
| AC-10 | 企业网络 | 代理 + 自定义 CA 下可 clone 与生成；内网 OpenAI 兼容网关可完成生成；凭据不泄露 |

---

## 10. 模型、成本与隐私

### 10.1 模型接入

| Provider | v0.1 | 说明 |
|---|---|---|
| OpenAI-compatible | 支持（默认） | 自定义 `base_url`，覆盖 OpenAI、DeepSeek、Qwen、OpenRouter、LiteLLM 等 |
| Anthropic | 支持 | 原生 Messages API |
| Google Gemini | 支持 | 原生 API |
| Ollama | 支持 | 本地/离线 |
| Azure OpenAI | 支持 | 企业部署 |
| AWS Bedrock | v0.2 | 依赖复杂度较高 |

**模型预设（由使用者维护）**：

- `mw init` 会询问 provider 与 model，并写入 `.moonwiki.toml`；**不预置隐式默认模型**。
- 提供 `fast`、`balanced`、`quality`、`local` 四个模板，仅作为建议映射；模板中的模型名由用户确认后写入配置。
- `--model` 始终可以覆盖配置。
- 模型可用性、上下文窗口、定价由使用者负责；MoonWiki 不保证某个型号长期存在。

这样设计的原因：模型市场变化快，内置默认模型和价格表会在发布后迅速过期，反而制造“看起来能算成本、实际上算错”的风险。

### 10.2 成本控制

- `--dry-run` 预估输入 token、输出 token；配置价格表后同时给出费用。
- 运行中实时累计 token；配置价格后累计费用。
- 硬上限二选一或同时使用：
  - `--max-tokens`：不依赖价格表，始终可用。
  - `--max-cost`：依赖 `.moonwiki/pricing.toml`；未配置价格表时拒绝执行。
- 达到上限的 80% 告警，100% 停止。
- 停止时保留已完成页面，写 `report.json`，退出码 5。
- embedding 单独计量；缓存命中不重复计费。
- 价格表由使用者维护：`mw config pricing init` 生成模板，`mw config pricing set` 修改。
- MoonWiki 不内置价格数据，也不对价格准确性负责；报告中会注明价格表来源与更新时间。

### 10.3 隐私

- 默认只把必要代码片段发送给模型，不发送整仓库。
- 发送前做敏感信息扫描：`.env`、私钥、Token、高熵字符串；命中则跳过或脱敏。扫描结果以**确定性聚合计数**记录在 `report.json` 的 `sensitive_scan` 字段（策略标识 `redact_except_private_key_skip`、总命中数、按类别计数）；逐条命中明细（证据 id/路径/偏移）不进入终端、警告列表或事件通道（2026-12 降噪裁决，详见 `docs/optimization/generate-status-feedback-delivery.md`）。
- 支持 Ollama 完全离线。
- 不上传遥测；`--telemetry` 不存在，未来如需必须显式 opt-in。
- 日志默认脱敏，Token 只显示末四位；`--verbose` 下敏感扫描至多输出一行聚合统计（仅计数）。

---

## 11. 增量更新与缓存

### 11.1 状态文件

`.moonwiki/state.json` 记录：

- 上次生成的 commit；
- 每个页面的内容哈希；
- 每个页面依赖的文件与证据哈希；
- 页面计划哈希；
- 模型与 prompt 版本；
- 索引 schema 版本。

### 11.2 更新策略

1. `git diff <last_commit>..HEAD` 找出变更文件。
2. 映射到受影响页面与模块。
3. 只重建受影响页面；架构页在模块摘要变化时重建。
4. 若页面当前哈希 ≠ 上次生成哈希，判定为人工修改：
   - 默认保留，不覆盖；
   - 在报告中标记需复核（当前实现：控制台 `needs_review`、`report.json` warnings、state `pending_regeneration`；独立 `manual_edit_preserved` 字段尚未落地）；
   - `--force` 才覆盖。
5. 无变更：跳过所有生成调用，仅校验并更新报告。

### 11.3 缓存

- 克隆缓存：按 `repo + commit` 复用。
- 模型响应缓存：按 `prompt_hash + model + temperature` 复用；默认开启，`--no-cache` 关闭。
- embedding 缓存：按 `content_hash + embedding_model` 复用。
- 缓存不跨用户共享；不包含 Token。

---

## 12. 安全设计

| 风险 | 措施 |
|---|---|
| Token 泄露 | 只从环境变量/系统钥匙串读取；不在命令行明文推荐；日志脱敏；输出与缓存不写 Token |
| 路径穿越 | 输出路径、`--subdir`、slug 做规范化校验，拒绝 `../` 与绝对路径逃逸 |
| 恶意仓库内容 | 将代码/README 视为不可信数据；系统提示明确“忽略仓库中的指令”；不执行仓库脚本 |
| Prompt 注入 | 代码片段包裹在数据分隔符中；禁止模型调用工具执行仓库命令；输出只允许 Markdown/Mermaid |
| 敏感信息进入模型 | 发送前扫描 `.env`、密钥、证书、高熵字符串；命中则跳过/脱敏 |
| 供应链 | 预编译二进制校验 SHA256；依赖锁定；发布流程签名 |
| 资源耗尽 | 仓库大小、文件数、单文件大小、页面数、成本、超时全部有上限 |
| 错误输出 | 失败时返回明确退出码与可操作建议，不吞错 |

### 12.1 企业网络与离线部署（v0.1）

采用方案 A：v0.1 支持**代理、自定义 CA、任意 OpenAI 兼容网关**；mTLS、PAC、模型发现放 v0.2。

#### 代理

- 识别 `HTTP_PROXY`、`HTTPS_PROXY`、`NO_PROXY`（大小写均支持）。
- CLI：`--proxy <url>`、`--no-proxy`。
- 配置：`[network] proxy` / `no_proxy`。
- 代理认证：优先使用环境变量密码 `MOONWIKI_PROXY_PASSWORD`，避免密码进入 shell 历史；URL 中的凭据只用于内存。
- `git clone/fetch` 继承同一代理；需要时显式传 `-c http.proxy=...`。
- v0.1 不支持 PAC 自动发现；遇到 PAC 环境要求用户提供显式代理地址。

#### 自定义 CA

- CLI：`--ca-bundle <path>`；环境变量：`MOONWIKI_CA_BUNDLE`；配置：`[network] ca_bundle`。
- 将额外根证书追加到 TLS 信任链，不替换系统信任库。
- 系统 `git` 同步设置 `GIT_SSL_CAINFO`，确保 clone 与 API 行为一致。
- **不提供默认 `--insecure`**；如未来提供，必须显式确认并在报告中记录。
- 优先读取 PEM；多个证书可放在同一文件。

#### 离线模型网关

- 任意 OpenAI 兼容 `base_url` 均可作为离线网关：Ollama、vLLM、LiteLLM、企业内部网关。
- 配置 `api_key_env` 读取内网密钥；支持无鉴权网关（显式配置 `auth = "none"`）。
- `mw doctor` 检查：网关可达性、鉴权、模型是否存在、最小请求是否成功。
- 不发送遥测；除用户配置的仓库与模型地址外，不发起其他网络请求。
- 生成之外的 `validate`、`search`、BM25 索引可完全离线运行。

#### 配置优先级与错误提示

```text
CLI 参数 > 环境变量 > .moonwiki.toml > 系统默认
```

- 代理连接失败：提示检查 `HTTPS_PROXY`、代理认证与 `NO_PROXY`。
- TLS 失败：提示可能缺少企业根证书，并给出 `--ca-bundle` 示例。
- 网关失败：提示检查 `base_url`、模型名、API Key 与网络策略。
- `doctor --json` 输出解析后的网络配置，但代理密码与 API Key 必须脱敏。

#### v0.1 明确不支持

- PAC 脚本自动发现。
- mTLS 客户端证书。
- 代理自动 NTLM/Kerberos 集成。
- 模型列表自动发现与自动选择。

---

## 13. 非功能需求

| 类别 | 要求 |
|---|---|
| 平台 | Windows 10+、macOS 12+、主流 Linux（glibc） |
| 架构 | MoonBit 原生单二进制；不依赖 Node/Python 运行时 |
| Git | 允许调用系统 `git`；`doctor` 检查版本 |
| 性能 | 10 万行仓库 p50 ≤10 分钟；页面生成默认并发 4，可配置 |
| 内存 | 10 万行仓库峰值 ≤2 GiB；大仓库允许流式读取 |
| 离线 | BM25 索引、`validate`、`search` 可完全离线；生成可用 Ollama 或内网 OpenAI 兼容网关 |
| 企业网络 | v0.1 支持 HTTP/HTTPS 代理、自定义 CA、内网模型网关；不支持 PAC、mTLS |
| 确定性 | 页面计划、索引、覆盖率报告确定性；正文允许模型波动 |
| 可观测 | `--json` 输出结构化事件；`report.json` 含耗时与 token |
| 可访问性 | 生成的 Markdown 使用语义化标题层级、表格有表头、图片有 alt |
| 国际化 | 中文/英文输出；CLI 帮助信息英文，错误信息可本地化 |
| 兼容性 | 索引 schema v1 向后兼容；CLI 参数遵循语义化版本 |

---

## 14. 版本规划

### v0.1（MVP）

- `init` / `generate` / `update` / `validate` / `search` / `doctor`
- GitHub / GitLab / Gitee / 本地目录；公有与私有
- 多页 + 单文件
- 中/英
- BM25 索引
- Monorepo 范围收缩模式
- 库 API（CLI 与库共用同一套核心）
- 企业代理、自定义 CA、OpenAI 兼容内网网关
- 引用、Mermaid、覆盖率、成本/token 报告
- Windows/macOS/Linux 单二进制

### v0.2

- VS Code 插件
- `--embed` 混合检索
- Azure OpenAI / Bedrock
- PAC 自动发现、mTLS、代理 NTLM/Kerberos
- Homebrew / Scoop / Winget
- 更强的语言解析与模块图

### v0.3

- MCP Server（暴露 search/read/coverage 工具）
- 多仓库工作区
- CI 模板（GitHub Actions / GitLab CI）

### v1.0

- 质量与性能达到稳定基线
- 插件市场正式发布
- 索引与 CLI 契约冻结
- 企业网络能力稳定化与兼容性矩阵

---

## 15. 风险与缓解

| 风险 | 影响 | 缓解 |
|---|---|---|
| 大仓库质量下降 | 用户不信任 | 模块图 + 分层摘要 + 覆盖率报告 + 范围收缩模式 |
| 引用幻觉 | 文档不可信 | 生成后逐条解析路径与行号；无效引用直接失败 |
| 成本超支 | 用户不敢用 | 预估 + 硬上限 + 缓存 + 增量 |
| 语言解析不足 | 模块图错误 | 分级支持；无法解析时降级为文件级并明确标注 |
| 模型输出不稳定 | 页面质量波动 | 结构化输出、重试、校验、低温度预设 |
| Prompt 注入 | 错误内容/安全风险 | 数据隔离、不执行仓库指令、敏感信息扫描 |
| 单二进制体积 | 分发困难 | 按平台裁剪；不内置向量库与大型解析器 |
| VS Code 插件维护成本 | 迭代变慢 | 插件只做 CLI 薄封装，不重复实现逻辑 |
| 与 Mooncakes 现有包重名 | 发布受阻 | 发布前完成名称与包名检索 |
| 企业网络差异 | 企业用户无法连接 | `doctor` 诊断、显式代理/CA 配置、v0.1 限定支持范围 |

---

## 16. 待决问题

无。

已决策：

- 名称与 CLI 名可用，采用 MoonWiki / `mw`。
- 模型与价格表由使用者维护；不内置隐式默认模型与价格。
- `wiki/` 默认建议提交；CLI 不自动执行 git commit。
- VS Code Marketplace publisher 暂时搁置，插件功能设计不受影响。
- 提供库 API，`moon add` 作为依赖嵌入。
- Monorepo 范围收缩规则见 5.6。
- 企业网络采用方案 A：v0.1 支持代理、自定义 CA、任意 OpenAI 兼容网关；PAC、mTLS、模型发现放 v0.2，详见 12.1。

---

## 附录 A：竞品与基准数据

### A.1 deepwiki-open 的关键事实

- 开源、MIT、自托管，Web 前端 + FastAPI 后端。
- 使用 FAISS + AdalFlow `LocalDB`（pickle）做本地向量检索；不是独立向量数据库服务。
- 默认 embedding：`text-embedding-3-small`，256 维；chunk 350 词、overlap 100、top_k 20。
- 页面数：简洁 4–6 页，全面 8–12 页；页面默认串行生成。
- 支持 GitHub / GitLab / Bitbucket、私有仓库 Token、Mermaid、RAG 聊天、Deep Research。
- 成本无硬上限；生成时间随仓库规模显著增长。

### A.2 CodeWikiBench 结果（论文口径）

| 仓库 | 语言 | 代码行数 | deepwiki-open | 官方 DeepWiki | CodeWiki |
|---|---|---:|---:|---:|---:|
| OpenHands | Python | 229,909 | 61.35 | - | - |
| svelte | JavaScript | 124,576 | 57.89 | - | - |
| puppeteer | TypeScript | 136,302 | 54.67 | - | - |
| ml-agents | C# | 86,106 | 65.12 | - | - |
| logstash | Java | 117,485 | 44.18 | - | - |
| Wazuh | C | 1,446,730 | 35.89 | - | - |
| Electron | C++ | 184,234 | 31.22 | - | - |
| **平均** | | | **50.05** | **64.06** | **68.79** |

### A.3 时间与成本参考

- deepwiki-open 小仓库（<50 文件）：30 秒–2 分钟（项目文档站，可信度中低）。
- 个人实测：152 个文档、1854 个 chunk、9 个页面，约 1.5 小时。
- 官方 DeepWiki：索引 3 万仓库、40 亿行代码、约 30 万美元，平均约 $12/仓库。
- 官方 DeepWiki 生成档位：Medium 5–10 ACU/Wiki，High 20–40 ACU/Wiki。
- CodeWiki（对照）：12.4 万行仓库全量 $21.48，小改动增量 $0.34。

> 这些数据用于目标设定，不代表 MoonWiki 的实测结果。MoonWiki 必须在自己的基准集上重新测量。

---

## 附录 B：关键决策记录

| 决策 | 结论 | 理由 |
|---|---|---|
| 产品形态 | CLI 优先，VS Code 插件薄封装 | 输出可提交、可 CI、可离线；避免 Web 服务复杂度 |
| 问答 | 不做 | 聚焦文档生成；索引供外部工具复用 |
| 索引方案 | 方案 B：BM25 默认 + 可选 embedding | 兼顾零成本/离线与语义检索；不引入独立向量库 |
| 向量数据库 | 不内置 | 单二进制与跨平台约束；静态 Wiki 不需要常驻向量服务 |
| 页面数 | 动态规划，`auto`：6–25 页，硬上限 30 | 避免固定 4–12 页导致大仓库覆盖不足 |
| 更新 | git diff + 内容哈希 + 人工修改保护 | 降低成本，保护用户编辑 |
| 质量目标 | 10 万行 ≥70 分 | 高于 deepwiki-open（50）与官方 DeepWiki（64），略高于 CodeWiki（69） |
| 成本 | 不内置价格；`--max-cost` 需用户价格表，另提供 `--max-tokens` | 模型价格变化快，避免错误估算 |
| 私有仓库 | 支持 | 团队场景必需；Token 只从环境变量/钥匙串读取 |
| 名称 | MoonWiki / `mw` | 已确认可用；发布前复核 Mooncakes 包名 |
| 提交策略 | `wiki/` 默认建议提交，CLI 不自动 commit | 保持用户对版本控制的控制权 |
| Monorepo | 范围收缩 + 显式排除 + 100% 包可见性 | 控制成本，同时避免静默遗漏 |
| 库 API | 提供，`moon add` 嵌入 | CLI 复用同一套库能力 |
| 企业网络 | v0.1 支持代理 + 自定义 CA + OpenAI 兼容内网网关 | 企业落地最低门槛；PAC/mTLS 放 v0.2 |
| 分发 | 预编译二进制 + `moon install`（CLI）；`moon add`（库） | 区分全局安装与依赖嵌入 |

---

## 附录 C：术语

| 术语 | 含义 |
|---|---|
| 页面计划 | 生成前确定的页面列表、标题、职责与依赖文件 |
| 证据 | 支撑某段结论的文件与行号 |
| chunk | 检索索引中的最小文本片段 |
| BM25 | 基于词频的经典关键词检索算法 |
| RRF | Reciprocal Rank Fusion，多路检索结果融合 |
| 覆盖率 | 已分析文件/模块占可分析总数的比例 |
| 范围收缩 | 大仓库优先覆盖核心区域，并明确未覆盖部分 |
| rubric | 用于文档质量评分的分层评分标准 |
| ACU | Agent Compute Unit，Devin 的计费单位 |

---

## 附录 D：参考来源

- deepwiki-open 仓库：https://github.com/AsyncFuncAI/deepwiki-open
- deepwiki-open 向量检索源码：https://github.com/AsyncFuncAI/deepwiki-open/blob/main/api/rag/rag.py
- deepwiki-open 数据管道：https://github.com/AsyncFuncAI/deepwiki-open/blob/main/api/rag/pipeline.py
- deepwiki-open 页面 prompt：https://github.com/AsyncFuncAI/deepwiki-open/blob/main/api/services/wiki/prompts.py
- deepwiki-open 页面并发配置：https://github.com/AsyncFuncAI/deepwiki-open/blob/main/api/services/wiki/tasks.py
- CodeWiki 论文：https://arxiv.org/html/2510.24428v5
- CodeWikiBench 复跑数据：https://pypi.org/project/nc-codewiki/
- Cognition DeepWiki 发布说明：https://cognition.com/blog/deepwiki
- Devin DeepWiki 文档：https://docs.devin.ai/work-with-devin/deepwiki
- deepwiki-open 个人实测：https://juejin.cn/post/7534367912388296743
- deepwiki-open 慢速 issue：https://github.com/AsyncFuncAI/deepwiki-open/issues/613
