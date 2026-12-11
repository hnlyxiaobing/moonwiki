# MoonWiki — Agent 速读入口

本文件是任何 subagent 进入本仓库的第一站。更多细节见 [docs/system-architecture.md](docs/system-architecture.md) v2.0（技术真源）、[docs/product-spec.md](docs/product-spec.md) v1.0、[docs/dsh-development-plan.md](docs/dsh-development-plan.md)（DSH 化开发方案）。

## 这是什么

MoonBit 实现的命令行工具：输入 Git 仓库 → 输出可提交、可更新、引用可核查的多页 Markdown Wiki + BM25 检索索引。CLI + VS Code 插件形态。

## 开发红线（必读，浓缩版）

> 完整红线见项目技能 `moonwiki-dev`（DSH 会话中通过 `skill({ name: 'moonwiki-dev' })` 加载）。

- **依赖方向**：`core/**` 纯函数，不得 import app/api/cli/platform；`app/**` 只依赖 core + api 注入的 SPI；`cli/**` 只调用 api；`api` 是唯一默认组装根；`eval` 不被产品二进制依赖。
- **信任域**：仓库内 `.moonwiki.toml` 不得提供 base_url/api_key_env/proxy/pricing；凭据不得写入 URL/argv/日志/缓存；引用走 `evidence_id` 白名单映射，模型不得直接制造路径/行号/HTML/链接。
- **预算**：任何模型/embedding 尝试前 `BudgetLedger.reserve`，结束 `settle`；provider 不自重试，重试归 app/runner。
- **门禁**：`moon check --deny-warn` 必须过；`moon fmt --check` 必须过；依赖方向过 `scripts/audit_deps.mbtx`；覆盖率不退化。
- **开发期禁真实模型 API 与外部网络**，只用 L0/L1 离线测试 + Recording/Replay 假实现。

## 开发组织（DSH 模式）

- **一任务一包**：任务写域在 DSH 任务板 `team_task_*` 的 `write_scopes` 中声明，不得越界。
- **契约先行**：依赖上游冻结契约（`.mbti` + L0 契约测试）；契约不符置 `blocked`，不得自行改契约。
- **门禁是唯一裁判**：`scripts/gate.mbtx`（CI/提交单点）+ `scripts/audit_deps.mbtx`（依赖闭包），不自建检查。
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
| `docs/` | 设计文档 + `tasks/`（trae 历史任务归档） |
| `.dsh/skills/` | DSH 项目技能（`moonwiki-dev`） |

## M2 任务板状态

当前 DSH 任务板已建 M2 骨架（见 `team_task_list`）：8 个 provider/platform 并行任务（task-1..8，已就绪）→ app-wiring（task-9）→ cli-e2e / eval-rubric / cross-platform（task-10..12）。新任务按依赖就绪度派发。
