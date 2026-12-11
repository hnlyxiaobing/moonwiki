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

## 当前状态（2026-12-11 收口）

- **M2 第一批次已完成**：自基线 `7663f15` 起 16 个提交、118 个文件，`moon test` 956 → 1338；逐任务记录见 [`docs/m2-batch1-delivery.md`](docs/m2-batch1-delivery.md)。
- **M3 主体批次已完成**（`aa379f4` → `0b51dd2`，23 个提交、75 个文件）：`.moonwiki/state.json` schema v1 与发布事务 terminal marker 切换；`update` 增量与 AC-4（state+fingerprint 权威、preserve/pending/orphan、`--force` 覆盖人工修改、无变化 0 次模型调用）；变更/恢复/故障矩阵（0/1/5/20%、rename/delete、非祖先、人工编辑、确定性 kill/磁盘满/锁冲突注入）；同批次前置项（L4 安全门禁、config/pricing/doctor 信任域、AC-8 发布构建）；report pricing 溯源 + 确定性 80% 预算告警。门禁 `moon run scripts/gate.mbtx` PASS，`moon test` **1509 passed**。逐项证据见 [`docs/m3-delivery.md`](docs/m3-delivery.md)。
- **真实验收**：L2 真实链路（Ark `deepseek-v4.1-flash` + 公开/私有 GitHub，用户授权真实网络、直连）已执行，AC-1/2/6/7 与凭据不泄露实测通过，暴露并修复 3 个真实路径缺陷（`e349b79` 空 chunk、`617b271` `--timeout-ms`、`81e6248` 围栏代码块校验）；证据 [`docs/m2-l2-evidence.md`](docs/m2-l2-evidence.md)。L3 真实 judge（Ark `deepseek-v4-pro`）已跑通 rubric/断言支持度校准并修复 eval 异步 main 崩溃（`7473b54`）；证据 [`docs/m2-l3-evidence.md`](docs/m2-l3-evidence.md)。**不得**据此宣称 MoonWiki 真实页面质量分、真实成本/延迟或竞品对比。
- 冻结契约：`api:spi@v2` 未改；`api:session@v2` 仅 additive；`docs/tasks/**` 只读。ICR 裁决：GitAccess read/compare/churn 取消能力**不升 v3**（[`docs/icr-gitaccess-cancel.md`](docs/icr-gitaccess-cancel.md)）；embedding/hybrid **推迟 v0.2**（[`docs/m3-embedding-decision.md`](docs/m3-embedding-decision.md)）。
- **未验证（unverified）**：真实进程 kill/断电持久性/磁盘满/跨进程锁（仅确定性注入）；企业代理 + 自定义 CA（AC-10 网络分支）；「私有远程 clone + 远程模型」单次调用（受单一 `--token-env` 限制，已分解验证）；真实仓库 + 真实模型的 `mw update` 增量链路（update 仅离线 fake provider）；MoonWiki 真实页面质量分 / L3 真实页面断言支持度（L3 输入是校准夹具合成页）；真实 provider 成本/延迟数字（pricing 未配置时 `estimated_cost_micros=0`，L3 judge usage 未记录）；macOS/Linux 真实网络与真实故障场景；非 Windows 平台 release 产物（release workflow 未触发实测）。完整清单与已知偏差见两份交付记录 §4/§5。
- **下一步**：M3 剩余 —— 真实 kill/故障实测（需授权）、私有远程 + 模型双凭据（建议 `--source-token-env`）、L3 真实页面质量（eval 接受外部页面 + 样本/预算协议）、`--force`（generate）/`--max-pages`/scope glob 等偏差、全部页面失败退出码裁决、`update` 中 compare 失败的 hint 降级。
- 工程坑位（新会话必读）：
  - `moon fmt --check` 必须**项目级、不带路径参数**；共享 git index 下提交用 `git add <具体文件> && git commit --only -- <具体文件>`，禁 `git add -A` 与历史改写。
  - 全仓 `moon test` / `moon run scripts/gate.mbtx` 前先设隔离 TEMP：`$env:TEMP="$PWD/_build/tmp-xxx"`；`_build` 有文件锁，多个 agent 不要并发构建/测试。
  - 同步 provider/HTTP 桥**不得**在 `async` 上下文调用（单进程单 event loop，嵌套会 Windows fail-fast `0xc0000409`）。
  - Windows 上测试进程 fail-fast 可能弹 WER 框卡住门禁；可选（可逆）设 `HKCU\Software\Microsoft\Windows\Windows Error Reporting\DontShowUI=1`，调试完删除该键即可恢复默认。
  - CI 安装用官方 `cli.moonbitlang.com` 脚本（原 `moonbitlang/install` action 不存在）。

