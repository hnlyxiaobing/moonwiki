# MoonWiki — Agent 速读入口

本文件是任何 subagent 进入本仓库的第一站。更多细节见 [docs/system-architecture.md](docs/system-architecture.md) v2.0（技术真源）、[docs/product-spec.md](docs/product-spec.md) v1.0、[docs/dsh-development-plan.md](docs/dsh-development-plan.md)（DSH 化开发方案）。

## 这是什么

MoonBit 实现的命令行工具：输入 Git 仓库 → 输出可提交、可更新、带引用校验契约的多页 Markdown Wiki + BM25 chunk 索引。CLI 为主；VS Code 插件为 v0.2 规划，MCP 为 v0.3 规划。

## 开发红线（必读，浓缩版）

> 完整红线见项目技能 `moonwiki-dev`（DSH 会话中通过 `skill({ name: 'moonwiki-dev' })` 加载）。

- **依赖方向**：`core/**` 纯函数，不得 import app/api/cli/platform；`app/**` 只依赖 core + api 注入的 SPI；`platform/**` 只实现 api 声明的 SPI，不得 import app/cli；`cli/**` 只调用 api；`api` 是唯一默认组装根；`eval` 不被产品二进制依赖。
- **信任域**：仓库内 `.moonwiki.toml` 不得提供 base_url/api_key_env/proxy/pricing；凭据不得写入 URL/argv/日志/缓存；引用走 `evidence_id` 白名单映射，模型不得直接制造路径/行号/HTML/链接。
- **预算**：任何模型/embedding 尝试前 `BudgetLedger.reserve`，结束 `settle`；provider 不自重试，重试归 app/runner。
- **门禁**：依次过 `moon fmt --check` → `moon check --deny-warn` → `moon test` → 依赖方向 `scripts/audit_deps.mbtx` → 可选覆盖率棘轮（`--coverage-max N` 绝对 uncovered 上限）；一键运行 `moon run scripts/gate.mbtx`。
- **开发期禁真实模型 API 与外部网络**，只用 L0/L1 离线测试 + Recording/Replay 假实现。

## 开发组织（DSH 模式）

- **一任务一包**：任务写域在 DSH 任务板 `team_task_*` 的 `write_scopes` 中声明，不得越界。
- **契约先行**：依赖上游冻结契约（`.mbti` + L0 契约测试）；契约不符置 `blocked`，不得自行改契约。
- **门禁是唯一裁判**：提交/CI 单点 = `moon run scripts/gate.mbtx`（内部依次跑 fmt/check/test/依赖审计/覆盖率棘轮），不自建检查。
- **评审与作者分离**：评审者只产 `review.md`，不改源码。

## 目录速览

| 路径 | 内容 |
|---|---|
| `src/core/**` | 纯领域：model、inventory、graph、plan、retrieval、context、document、change、reporting |
| `src/app/**` | usecases（编排）+ runner（DAG/预算/取消/事件/发布事务） |
| `src/platform/**` | local（fs/http/lock/journal）、git、model_*、embedding 适配器 |
| `src/api/**` | session（公共入口）、spi（4 类可替换 SPI + 假实现） |
| `src/cli/**` | 参数/退出码/NDJSON；`src/eval/**` 离线评测二进制 |
| `scripts/*.mbtx` | gate / audit_deps 门禁 |
| `docs/` | 设计文档 + `tasks/`（历史冻结任务归档，只读） |
| `.dsh/skills/` | DSH 项目技能（`moonwiki-dev`） |

## 当前状态（2026-12-12，M4 发布候选收口）

- **M2 第一批次已完成**：自基线 `7663f15` 起 16 个提交、118 个文件，`moon test` 956 → 1338；逐任务记录见 [`docs/m2-batch1-delivery.md`](docs/m2-batch1-delivery.md)。
- **M3 主体批次已完成**（`aa379f4` → `0b51dd2`，23 个提交、75 个文件）：`.moonwiki/state.json` schema v1 与发布事务 terminal marker 切换；`update` 增量与 AC-4；变更/恢复/故障矩阵；L4 安全门禁、config/pricing/doctor、AC-8 发布构建。证据见 [`docs/m3-delivery.md`](docs/m3-delivery.md)。
- **M4 发布候选已完成离线收口**（`d898fe8` 之后）：`coverage.md`/`coverage.json`/`.moonwiki/scope.json` 产出；退出码裁决（全失败 7、仓库限制 4）；`--force`(generate)、`--max-pages`、scope glob、`--include/--exclude/--package/--exclude-package/--allow-large-repo`、`--source-token-env` 全部落地；`update` compare 降级；`mw init` 改为建议提交 state；inventory 策略接线缺陷修复。门禁 `moon run scripts/gate.mbtx` PASS，`moon test` **1538 passed**（2026-12-14 状态反馈批次后为 **1580 passed**，见 `docs/optimization/generate-status-feedback-delivery.md`）；逐项证据与偏差见 [`docs/m4-delivery.md`](docs/m4-delivery.md)。
- **B2/B3 真实证据**：`moon publish --dry-run` 202 Accepted；三平台（linux-x86_64 / windows-x86_64 / macos-arm64）release workflow 全绿并生成合并 SHA256SUMS，Windows + WSL Linux 本地实跑、macOS arm64 CI 实跑；私有远程 + 远程模型一次调用 PASS（`--source-token-env`）；真实 `mw update` 增量 PASS（无变更 0 调用、变更单页重生成）；真实跨进程锁冲突与 staged 阶段 kill/恢复 PASS。macOS Intel 因官方工具链不支持 `Darwin x86_64` 暂不提供产物（已裁决）。
- 冻结契约：`api:spi@v2` 未改；`api:session@v2` 仅 additive；`docs/tasks/**` 只读。embedding/hybrid 推迟 v0.2（[`docs/m3-embedding-decision.md`](docs/m3-embedding-decision.md)）。
- **已知实现边界（2026-12-12 文档审计，不得对外宣称已闭环）**：
  - `evidence_id` 强校验只在模型输出为 JSON PageIr 时生效；默认 `generate` 仍接受 Markdown，PageIr 渲染器尚未接入主路径。
  - `.moonwiki/index/` 只导出 `chunks.jsonl` + `manifest.json`；BM25 在 `search` 时于内存重建，没有预构建倒排索引；`mw search --json` 只返回摘要，不含命中详情。
  - VS Code 插件（v0.2）与 MCP（v0.3）未实现；非 Git 本地目录当前 exit 7。
- **未验证（unverified）**：真实 committed 阶段 kill/断电持久性/真实磁盘满；企业代理 + 自定义 CA（AC-10 网络分支）；L3 真实页面质量分与断言支持度（eval 尚未接受外部页面）；同口径基准（质量/成本/延迟/失败率）；真实 provider 账单金额（未配置价格表）；macOS arm64 仅 CI 实跑、未本地复核；非 Git 本地目录直跑（当前 exit 7，偏差待 v0.2 裁决）；3000+ 非索引语言文件下 `index rebuild` 的耗时/partial 语义。完整清单见 [`docs/m4-delivery.md`](docs/m4-delivery.md) §4/§5。
- **下一步**：mooncakes `hnlyxiaobing/moonwiki@0.1.1` 已发布；GitHub Release 附件仍待逐项授权（workflow artifacts 保留 7 天）；本文件与架构 §14 已随 B4 收口刷新。
- 工程坑位（新会话必读）：
  - `moon fmt --check` 必须**项目级、不带路径参数**；共享 git index 下提交用 `git add <具体文件> && git commit --only -- <具体文件>`，禁 `git add -A` 与历史改写。
  - 全仓 `moon test` / `moon run scripts/gate.mbtx` 前先设隔离 TEMP：`$env:TEMP="$PWD/_build/tmp-xxx"`；`_build` 有文件锁，多个 agent 不要并发构建/测试。
  - 同步 provider/HTTP 桥**不得**在 `async` 上下文调用（单进程单 event loop，嵌套会 Windows fail-fast `0xc0000409`）。
  - Windows 上测试进程 fail-fast 可能弹 WER 框卡住门禁；可选（可逆）设 `HKCU\Software\Microsoft\Windows\Windows Error Reporting\DontShowUI=1`，调试完删除该键即可恢复默认。
  - CI 安装用官方 `cli.moonbitlang.com` 脚本；Windows runner 已预装 MoonBit 时必须跳过安装（否则替换 `~/.moon/bin` 会被拒绝）。
  - release 归档在 POSIX 上必须 `chmod +x` 暂存文件（`copy_file` 不保留可执行位），否则自检 `cannot run .../mw`。


