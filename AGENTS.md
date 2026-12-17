# MoonWiki — Agent 速读入口

本文件是任何 subagent 进入本仓库的第一站。更多细节见 [docs/README.md](docs/README.md)（文档索引）、[docs/system-architecture.md](docs/system-architecture.md) v2.0（技术真源）、[docs/product-spec.md](docs/product-spec.md) v1.0、[docs/wiki-generation-design.md](docs/wiki-generation-design.md)（现行生成设计）、[docs/development-guide.md](docs/development-guide.md)（开发与门禁）与 [docs/project-status.md](docs/project-status.md)（当前状态、边界与未验证清单）。

## 这是什么

MoonBit 实现的命令行工具：输入 Git 仓库 → 输出可提交、可更新、带引用校验契约的多页 Markdown Wiki + BM25 chunk 索引。CLI 为主；VS Code 插件为 v0.2 规划，MCP 为 v0.3 规划。

## 开发红线（必读，浓缩版）

> 完整红线见项目技能 `moonwiki-dev`（DSH 会话中通过 `skill({ name: 'moonwiki-dev' })` 加载）与架构 §9/§13。

- **依赖方向**：`core/**` 纯函数，不得 import app/api/cli/platform；`app/**` 只依赖 core + API 注入的 SPI；`platform/**` 只实现 api 声明的 SPI，不得 import app/cli；`cli/**` 只调用 api；`api` 是唯一默认组装根；`eval` 不被产品二进制依赖。
- **信任域**：仓库内 `.moonwiki.toml` 不得提供 base_url/api_key_env/proxy/CA/pricing；凭据不得写入 URL/argv/日志/缓存；引用走 `evidence_id` 白名单映射，模型不得直接制造路径/行号/HTML/链接；frontmatter 与来源链接由系统注入。
- **预算**：任何模型/embedding 尝试前 `BudgetLedger.reserve`，结束 `settle`；provider 不自重试，重试归 app/runner。
- **契约冻结**：`api:spi@v2` 冻结；`api:session@v2` 只允许 additive。冻结文档 `docs/product-spec.md`、`docs/system-architecture.md`、`docs/moonwiki-application.md` 不随手修改；需要改规范先评审并记录到 `docs/decisions.md`。
- **门禁**：依次过 `moon fmt --check` → `moon check --deny-warn` → `moon test` → 依赖方向 `scripts/audit_deps.mbtx` → 可选覆盖率棘轮（`--coverage-max N` 绝对 uncovered 上限）；一键运行 `moon run scripts/gate.mbtx`。
- **开发期禁真实模型 API 与外部网络**，只用 L0/L1 离线测试 + Recording/Replay 假实现；真实 provider 验证需用户授权与预算上限。
- **文档纪律**：`docs/` 只放长期有效文档；交付记录/任务书/临时计划不进 `docs/`（写提交信息/任务板即可）。行为变化同步更新 `docs/wiki-generation-design.md` 与 `docs/project-status.md`。

## 开发组织（DSH 模式）

- **一任务一包**：任务写域在 DSH 任务板 `team_task_*` 的 `write_scopes` 中声明，不得越界。
- **契约先行**：依赖上游冻结契约（`.mbti` + L0 契约测试）；契约不符置 `blocked`，不得自行改契约。
- **门禁是唯一裁判**：提交/CI 单点 = `moon run scripts/gate.mbtx`（内部依次跑 fmt/check/test/依赖审计/覆盖率棘轮），不自建检查。
- **评审与作者分离**：评审者只产 `review.md`，不改源码。
- 详细流程与提交纪律见 [docs/development-guide.md](docs/development-guide.md)。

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
| `.dsh/skills/` | DSH 项目技能（`moonwiki-dev`） |

## 当前状态（2026-12-17，v0.1.6 已发布到 mooncakes）

- 门禁（隔离 TEMP）：`moon fmt --check` / `moon check --deny-warn` PASS，`moon test` **1813 passed, 0 failed**，`moon run scripts/gate.mbtx` **PASS**（含新增 L4 离线基准阈值步骤），`moon run scripts/audit_deps.mbtx` 24 packages / 0 violations。
- 版本与发布：`moon.mod` / `CLI_VERSION` = `0.1.6`，已于 2026-12-16 发布到 mooncakes（registry 200 OK，checksum `1bc215d0a20fe50d0ab8bd9e33c51c0b3392851d6e346dd4177d4b90c45bff92`；`moon install hnlyxiaobing/moonwiki/src/mw@0.1.6` 验证 `mw version` = `moonwiki 0.1.6`）；`0.1.5` 为上一版本（ADR-010 引用契约）；三平台 release 构建与校验已通过 `workflow_dispatch` dry run（run 49795075522，`publish` 跳过）；GitHub Release 附件/标签尚未上传（推送 `v*` tag 会自动发布）。
- M0–M4 已收口；2026-12 生成质量优化批次与 **ADR-010 引用可核对硬约束**已落地：唯一发布协议 PageJson（`page-json@1+citation-render@1`）+ 模板 + 系统渲染（`claim`/`callout` 行内引用；`mermaid`/`table`/`code`/`list` 的 `**图表来源**`/`**表格来源**`/`**代码来源**`/`**列表来源**`；`citation` 的 `**来源**`；无裸 evidence id）+ 产物级审计 `validate_rendered_citations`（4 个 `citation_*` Blocking code）；`--output-format markdown` 退役（CLI 真实入口预检 exit 2）；`mw validate` 默认与 `--strict` 均复跑审计（exit 6）；旧协议 state 自动重生成/人工修改 `--force` 门；离线验收夹具 `scripts/testdata/citation_acceptance/`（app 11 + CLI 8 测试）。
- P0 收敛（2026-12-17，ADR-012）：截断诊断 `truncated-output` 与按 DocKind/证据量派生的 `max_output_tokens`（`--max-output-tokens`）；提示词禁用裸 id/`#L`/`path:L` 形状；小证据作用域字数下限按可用源数缩放；空壳页 blocking `contract_section_too_short` / `contract_placeholder_ratio`；规划器补齐 13 种 DocKind（含文档信号页）；L4 离线基准 `moon run src/eval --mode bench` 与阈值接入 gate。真实模型运行建议显式传 `--max-output-tokens`：默认派生值会与 `ModelCapabilities.max_output_tokens` 取 min，未声明能力时该上限是保守占位 2048。真实模型复跑与外部 3 仓库基准仍 `unverified`，见 [docs/project-status.md](docs/project-status.md) §5。
- v0.1.6（2026-12-16）：生成用户提示词显式声明当前 `DocKind` 的页内契约（必需 H2 章节与顺序、`补充说明` 附录、必需章节字数下限、来源数与图证据）；`validation-failed` 扣留 warning 追加 `[category:code xN]`，generate/update 共用。真实 provider（deepseek-chat）首次可诊断运行：25 页计划、11 个 package 页落盘通过审计、6 页扣留（`malformed-json`×3、`citation_id_leaked`×2、`contract_too_short`×1）、8 页因预算上限未尝试；真实模型全量通过率仍未验证，详见 [docs/project-status.md](docs/project-status.md)。
- 部分完成/未做：L1-8 厚包拆分、L2-5 结构图强编排、L2-8 长文档分块；L4 已完成离线基准与阈值门禁，真实 3 仓库基准/repowiki 对比/人工抽样待授权；规划器已产出全部 13 种 DocKind（ADR-012），但普通仓库默认只在命中确定性信号时生成，且文档信号页优先级最低。
- 详细能力清单、已验证证据、已知限制与 `unverified` 清单见 [docs/project-status.md](docs/project-status.md)；下一步路线图见该文档 §7；初审三点对账与对外说明要点见 [docs/project-status.md](docs/project-status.md) §4。
- 工程坑位（新会话必读）：
  - `moon fmt --check` 必须**项目级、不带路径参数**；共享 git index 下提交用 `git add <具体文件> && git commit --only -- <具体文件>`，禁 `git add -A` 与历史改写。
  - 全仓 `moon test` / `moon run scripts/gate.mbtx` 前先设隔离 TEMP（推荐独立外部目录，如 `$env:TEMP = Join-Path $env:LOCALAPPDATA "Temp/mw-gate"`）；把 TEMP 放在仓库 `_build` 内可能受 TGitCache 干扰真实 git 测试；`_build` 有文件锁，多个 agent 不要并发构建/测试。
  - 同步 provider/HTTP 桥**不得**在 `async` 上下文调用（单进程单 event loop，嵌套会 Windows fail-fast `0xc0000409`）。
  - Windows 上测试进程 fail-fast 可能弹 WER 框卡住门禁；可选（可逆）设 `HKCU\Software\Microsoft\Windows\Windows Error Reporting\DontShowUI=1`，调试完删除该键即可恢复默认。
  - CI 安装用官方 `cli.moonbitlang.com` 脚本；Windows runner 已预装 MoonBit 时必须跳过安装（否则替换 `~/.moon/bin` 会被拒绝）。
  - release 归档在 POSIX 上必须 `chmod +x` 暂存文件（`copy_file` 不保留可执行位），否则自检 `cannot run .../mw`。
  - 编辑 `docs/` 请先读 `docs/README.md` 的职责约定；冻结文档链接到历史记录时保持原文，不修改冻结文档。
