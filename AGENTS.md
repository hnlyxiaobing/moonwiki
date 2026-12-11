# MoonWiki — Agent 速读入口

本文件是任何 subagent 进入本仓库的第一站。更多细节见 [docs/system-architecture.md](docs/system-architecture.md) v2.0（技术真源）、[docs/product-spec.md](docs/product-spec.md) v1.0、[docs/dsh-development-plan.md](docs/dsh-development-plan.md)（DSH 化开发方案）。

## 这是什么

MoonBit 实现的命令行工具：输入 Git 仓库 → 输出可提交、可更新、引用可核查的多页 Markdown Wiki + BM25 检索索引。CLI + VS Code 插件形态。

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

## 当前状态（2026-12-11）

- **M2 第一批次已完成**：15 个共享任务（原 12 任务 + 凭据/Port 硬化、恢复接线、根 manifest page id 修复）全部 `completed`，自基线 `7663f15` 起 16 个提交、118 个文件；`moon run scripts/gate.mbtx` PASS，`moon test` **1338 passed**。
- 已落地：同步 HTTP/TLS/代理/CA 客户端（工具链内置 `moonbitlang/core/async/http`）+ 跨包错误分类编码；5 个 model provider + embedding 适配器（私有 transport seam、凭据面归零、飞行中取消）；远程 git（askpass/代理/CA/进程监督）；`RetryPolicy` + 每尝试预算 + `is_idle` ICR 裁决；CLI 真实 provider 组装与 AC-1/2/3/5/6/7/10 离线端到端；L3 rubric/断言支持度评测；持久化发布事务与崩溃恢复接线；根 manifest 仓库可生成。
- 冻结契约：`api:spi@v2` 未改；`api:session@v2` 仅 additive；`docs/tasks/**` 只读。
- **未验证（unverified）**：真实 provider/私有仓/企业代理/CA 网络端到端、真实 kill/断电/磁盘满/跨进程锁、`--max-cost` 价格表（M2 无 loader）、embedding/hybrid（SPEC-6 归 v0.2）。macOS/Linux 已由 CI 三平台 gate + native build 实测通过（2026-12-11），但上面的真实网络/故障场景仍只在本机或确定性注入下覆盖。完整清单与已知偏差见 [`docs/m2-batch1-delivery.md`](docs/m2-batch1-delivery.md)。
- **下一步**：L2 真实网络验收（需用户授权 + 预算上限）→ M3（`.moonwiki/state.json`、`update` 增量与 AC-4、变更/恢复矩阵）。
- 工程坑位（新会话必读）：`moon fmt --check` 必须**项目级、不带路径参数**；共享 git index 下提交用 `git add <scope> && git commit --only -- <scope>`，禁 `git add -A` 与历史改写；CI 安装用官方 `cli.moonbitlang.com` 脚本（原 `moonbitlang/install` action 不存在）。

