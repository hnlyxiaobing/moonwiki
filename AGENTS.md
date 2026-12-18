# MoonWiki — Agent 速读入口

本文件是任何 subagent 进入本仓库的第一站。更多细节见 [docs/README.md](docs/README.md)（文档索引）、[docs/system-architecture.md](docs/system-architecture.md) v2.0（技术真源）、[docs/product-spec.md](docs/product-spec.md) v1.0、[docs/wiki-generation-design.md](docs/wiki-generation-design.md)（现行生成设计）、[docs/development-guide.md](docs/development-guide.md)（开发与门禁）与 [docs/project-status.md](docs/project-status.md)（当前状态、边界与未验证清单）。

## 这是什么

MoonBit 实现的命令行工具：输入 Git 仓库 → 输出可提交、可更新、带引用校验契约的多页 Markdown Wiki + BM25 chunk 索引。CLI 为主；VS Code 插件为 v0.2 规划，MCP 为 v0.3 规划。

## 开发红线（必读，浓缩版）

> 完整红线见项目技能 `moonwiki-dev`（[`.trae/skills/moonwiki-dev/SKILL.md`](.trae/skills/moonwiki-dev/SKILL.md) 与 [`.dsh/skills/moonwiki-dev/SKILL.md`](.dsh/skills/moonwiki-dev/SKILL.md)，两份内容一致并由门禁 `skill sync` 校验）与架构 §9/§13。

- **依赖方向**：`core/**` 纯函数，不得 import app/api/cli/platform；`app/**` 只依赖 core + API 注入的 SPI；`platform/**` 只实现 api 声明的 SPI，不得 import app/cli；`cli/**` 只调用 api；`api` 是唯一默认组装根；`eval` 不被产品二进制依赖。
- **信任域**：仓库内 `.moonwiki.toml` 不得提供 base_url/api_key_env/proxy/CA/pricing；凭据不得写入 URL/argv/日志/缓存；引用走 `evidence_id` 白名单映射，模型不得直接制造路径/行号/HTML/链接；frontmatter 与来源链接由系统注入。
- **预算**：任何模型/embedding 尝试前 `BudgetLedger.reserve`，结束 `settle`；provider 不自重试，重试归 app/runner。
- **契约冻结**：`api:spi@v2` 冻结；`api:session@v2` 只允许 additive。冻结文档 `docs/product-spec.md`、`docs/system-architecture.md`、`docs/moonwiki-application.md` 不随手修改；需要改规范先评审并记录到 `docs/decisions.md`。
- **门禁**：一键运行 `moon run scripts/gate.mbtx`（依次：版本同步 → 技能副本同步 → `moon fmt --check` → `moon check --deny-warn` → `moon test` → 依赖审计及其自测 → L4 离线基准阈值 `moon run src/eval --mode bench` → 可选覆盖率棘轮 `--coverage-max N`）。CI 不另设重复检查。
- **开发期禁真实模型 API 与外部网络**，只用 L0/L1 离线测试 + Recording/Replay 假实现；真实 provider 验证需用户授权与预算上限。
- **文档纪律**：`docs/` 只放长期有效文档；交付记录/任务书/临时计划不进 `docs/`（写提交信息/任务板即可）。行为变化同步更新 `docs/wiki-generation-design.md` 与 `docs/project-status.md`；门禁/工作流变化同步 `AGENTS.md`、`docs/development-guide.md`、README 与两份 `SKILL.md`。

## 开发组织（任务与评审）

- **一任务一包 / 写域隔离**：任务写域先声明（DSH 会话用任务板 `team_task_*` 的 `write_scopes`，其他会话在任务说明中明确列出路径/包），不得越界；`moon.mod` 与共享接口面保持单写者。
- **契约先行**：依赖上游冻结契约（`.mbti` + L0 契约测试）；契约不符置 `blocked`，不得自行改契约。
- **门禁是唯一裁判**：提交/CI 检查单点 = `moon run scripts/gate.mbtx`（内部含同步检查、fmt/check/test、依赖审计及自测、L4 基准、可选覆盖率棘轮），不自建检查脚本；CI 仅额外做 native build 验证。
- **评审与作者分离**：评审者只产 `review.md`，不改源码。
- 详细流程、测试夹具与提交纪律见 [docs/development-guide.md](docs/development-guide.md)。

## 目录速览

| 路径 | 内容 |
|---|---|
| `src/core/**` | 纯领域：model、inventory、graph、plan、retrieval、context、document、change、reporting |
| `src/app/**` | usecases（编排）+ runner（DAG/预算/取消/事件/发布事务） |
| `src/platform/**` | local（fs/http/lock/journal）、git、model_*、embedding 适配器 |
| `src/api/**` | session（公共入口）、spi（4 类可替换 SPI + 假实现） |
| `src/cli/**` | 参数/退出码/NDJSON/产物物化；`src/eval/**` 离线评测二进制；`src/mw/**` 薄入口包 |
| `benchmarks/` | 离线微基准（`moon bench`），不进入产品依赖闭包 |
| `scripts/*.mbtx` | gate / audit_deps 门禁、release 发布构建 |
| `docs/` | 长期文档（索引见 `docs/README.md`） |
| `.trae/skills/`、`.dsh/skills/` | 项目技能 `moonwiki-dev`（两份副本必须一致，gate `skill sync` 校验） |

## 当前状态（2026-12-17，v0.1.6 已发布到 mooncakes）

- 版本 `0.1.6`（`moon.mod` / `CLI_VERSION` 同步）。关键裁决已落地：ADR-008 C1 页内结构、ADR-010（唯一 PageJson + 渲染引用审计 + Markdown 退役）、ADR-011（提示词声明页内契约 + 扣留诊断后缀）、ADR-012（截断诊断 `truncated-output` 与单页输出预算 `--max-output-tokens`、空壳页阻断、13 种 DocKind 规划器补齐、L4 离线基准阈值入 gate）。
- 当前门禁结果、测试数、发布与附件状态、已验证证据、已知限制、`unverified` 清单与下一步只维护在 [docs/project-status.md](docs/project-status.md)（§1 快照、§4 证据、§5 限制、§6 unverified、§7 路线图）；对外表述不得越过 §5/§6。
- 真实模型复跑建议显式传 `--max-output-tokens`（未声明能力时自动派生预算会被保守占位 2048 夹取）；真实 provider 全量通过率与外部 3 仓库基准仍待授权复跑。
- 部分完成/未做：厚包拆分（L1-8）、C2 系统图升主图（L2-5）、长文档分块（L2-8）、性能第二批、v0.2 插件/embedding；详见 project-status §5–§7。
- 工程坑位（新会话必读）：
  - `moon fmt --check` 必须**项目级、不带路径参数**；共享 git index 下提交用 `git add <具体文件> && git commit --only -- <具体文件>`，禁 `git add -A` 与历史改写。
  - 全仓 `moon test` / `moon run scripts/gate.mbtx` 前先设隔离 TEMP（推荐独立外部目录，如 `$env:TEMP = Join-Path $env:LOCALAPPDATA "Temp/mw-gate"`）；把 TEMP 放在仓库 `_build` 内可能受 TGitCache 干扰真实 git 测试；`_build` 有文件锁，多个 agent 不要并发构建/测试。
  - 同步 provider/HTTP 桥**不得**在 `async` 上下文调用（单进程单 event loop，嵌套会 Windows fail-fast `0xc0000409`）。
  - Windows 上测试进程 fail-fast 可能弹 WER 框卡住门禁；可选（可逆）设 `HKCU\Software\Microsoft\Windows\Windows Error Reporting\DontShowUI=1`，调试完删除该键即可恢复默认。
  - CI 安装用官方 `cli.moonbitlang.com` 脚本；Windows runner 已预装 MoonBit 时必须跳过安装（否则替换 `~/.moon/bin` 会被拒绝）。
  - release 归档在 POSIX 上必须 `chmod +x` 暂存文件（`copy_file` 不保留可执行位），否则自检 `cannot run .../mw`。
  - 编辑 `docs/` 请先读 `docs/README.md` 的职责约定；冻结文档链接到历史记录时保持原文，不修改冻结文档。
  - 项目技能有两份副本（`.trae/skills/moonwiki-dev/SKILL.md`、`.dsh/skills/moonwiki-dev/SKILL.md`），必须保持逐字节一致（gate `skill sync` 校验）；改一处必须同步另一处。
