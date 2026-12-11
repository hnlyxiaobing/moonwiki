# MoonWiki M2 第一批次交付记录（platform 真实适配器）

| 项目 | 内容 |
|---|---|
| 记录日期 | 2026-12-11 |
| 范围 | M2「可信生成」第一批次：HTTP/git/模型/embedding 平台适配器 + app 重试预算 + api/cli 端到端 + eval L3 + 跨平台/崩溃恢复原语与接线 |
| 提交基线 | 起点 `7663f15`（M1 完成，956 测试）→ 收口 `d61d69e`（16 个提交，118 个文件，全部在 `src/` 下） |
| 门禁结果 | `moon run scripts/gate.mbtx` **PASS**（fmt --check / check --deny-warn / test / 依赖审计）；`moon test` **1338 passed / 0 failed** |
| 契约 | `api:spi@v2` 零改动；`api:session@v2` 仅 additive；`docs/tasks/**`、根 `moon.mod`、`.moonwiki.toml` 零改动 |
| 性质 | 本记录是**实现状态与证据**，不改变 `system-architecture.md` / `product-spec.md` 的规范地位 |

## 1. 逐任务交付

| # | 任务 | commit | 主要写域 | 测试（包内） |
|---|---|---|---|---|
| 1 | HTTP/TLS/代理/CA 同步客户端 + 重试分类钩子 | `5c3a4fe` | `src/platform/local` | local 83→109 |
| 2 | OpenAI-compatible chat 适配器 | `76b8186` | `src/platform/model_openai` | 25 |
| 3 | Anthropic Messages 适配器 | `e7f0a33` | `src/platform/model_anthropic` | 21→23 |
| 4 | Gemini generateContent 适配器 | `13a9226` | `src/platform/model_gemini` | 23 |
| 5 | Ollama chat 适配器 | `86861b5` | `src/platform/model_ollama` | 32 |
| 6 | Azure OpenAI 适配器 | `ab07302` | `src/platform/model_azure` | 41 |
| 7 | embedding 适配器（失败可分类、上层可降级 BM25） | `e4ddda7` | `src/platform/embedding` | 38→39 |
| 8 | 远程 git clone/fetch/askpass/进程监督 | `2c17e54` | `src/platform/git` | git 64→100 |
| 9 | runner 重试/每尝试预算/取消 + `is_idle` ICR 修复 | `a27e294` | `src/app/runner`、`src/app/usecases` | runner 58→70；usecases 17→27 |
| 10 | `mw generate` 端到端 AC-1/2/3/5/6/7/10（离线） | `c2120af` | `src/cli`、`src/api/session` | api/session 14→26；cli 40→53 |
| 11 | L3 rubric judge + 断言支持度评测 | `fdf1c79` | `src/eval` | eval 7→24 |
| 12 | 三平台构建 + 崩溃恢复原语 | `1fdd5f9` | `src/platform/local`、`src/app/runner` | local 109→154；runner 70→81 |
| 13 | provider 凭据面与 cancel-aware transport seam 硬化 | `1394314` | 4 个已提交 provider 包 | 合计 119 |
| 14 | 持久化发布事务/崩溃恢复接线进运行时 | `d61d69e` | `src/api/session`、`src/cli` | api/session 26→36；cli 53→58 |
| 15 | 根包 page id 规范化（仓库根 manifest 可生成） | `15f9068` | `src/app/usecases` | 27→29 |
| — | 门禁修复（项目级 formatter 归一化，纯格式化） | `bac6ad7` | `src/platform/local` | 不变 |

任务 13–15 是实现/复核中发现的必要补充任务（凭据与 Port 红线、恢复能力未接线、真实仓库根 manifest 缺陷），不属于原 12 任务骨架。

## 2. 批次小结

- **批次 A（串行）**：选定工具链内置 `moonbitlang/core/async/http` + `core/async/tls`（无需外部包、libcurl 或 native-stub C），同步 SPI 经 `@async.run_async_main` 桥接；冻结跨包错误分类编码
  `SpiError::Provider("<class>|<http_status>|<retry_after_ms>|<redacted_detail>")`，其中 class ∈
  `retryable_rate_limit / retryable_server / retryable_timeout / fatal_auth / fatal_request / fatal_config / fatal_protocol / fatal_transport / fatal_unknown`。
- **批次 B（并行）**：5 个 model provider + embedding；统一私有 transport seam（`(config, request, is_cancelled?) -> Result<HttpResponse, HttpError>`）、飞行中取消、凭据面归零；provider 不自重试、不降级。
- **批次 C**：远程 git（bare 缓存、askpass、代理/CA、Job Object/进程组超时、环境净化、8 类失败分类），离线 `file://` 证据 + 凭据不泄露测试。
- **批次 D**：`RetryPolicy`（确定性抖动、尊重 Retry-After）、每尝试 reserve→attempt→settle、取消/预算/fatal 不重试；CLI 真实 provider 组装与 7 项 AC 离线端到端；L3 评测；跨平台与恢复原语；恢复接线；根 manifest 修复。

## 3. 治理记录

1. **ICR 裁决**：`[ICR] app:runner@v1 BudgetLedger::is_idle 契约过严` → 裁决为「is_idle 仅表示无 pending 预留」。因此更新了 `budget_test.mbt` 两处旧断言（带 ICR 引用注释）并删除 usecases 双账本绕行。`docs/tasks/INDEX.md` 按冻结规则未改，裁决与证据见本记录与 `publish_test.mbt` 回归用例。
2. **测试期望审计**：除上述 ICR 例外，本批次未修改或删除任何既有测试断言；新增测试均置于任务写域内。
3. **过程事故与修复**：
   - 子 agent 在 async 上下文中嵌套调用同步桥接导致 Windows fail-fast 崩溃（`0xc0000409`）→ 已修正测试方式（白盒私有 seam / 普通 `test`），并在后续任务书固化。
   - 并发提交共享 git index 出现串包 → 统一改为 `git add <scope>` + `git commit --only -- <scope>`；一次误提交在推送前由当事 agent 修正，历史审计无丢失。
   - scoped `moon fmt` 与项目级行宽判定不同导致收口 gate FAIL → 已用纯格式化提交 `bac6ad7` 修复；此后任务书要求提交前跑**项目级** `moon fmt --check`（不带路径参数）。
4. **CI**：原 workflow 引用不存在的 `moonbitlang/install@v0.1`，所有 run 在 "Set up job" 即失败（早于本批次）。已改为官方安装脚本（Linux/macOS `unix.sh`、Windows `powershell.ps1`）并保留版本验证；初次真正运行后又修复了 4 个 POSIX/CI 环境缺陷，详见 §6。

## 4. unverified（未实测，不得据此宣称质量/延迟/成本）

- 全部真实 provider 网络调用（OpenAI-compatible / Anthropic / Gemini / Ollama / Azure / embedding）；真实私有仓 token 鉴权、真实企业代理与自定义 CA、AC-10 端到端。需用户显式授权与预算上限后执行 L2。
- macOS / Linux：CI（GitHub Actions）已在 ubuntu-latest / macos-latest / windows-latest 三平台执行 gate（fmt/check/test/依赖审计）与 native build 并全部通过（2026-12-11，run 48781633626）。仍为 `unverified` 的是本机未覆盖的真实网络、真实进程 kill / 断电持久性、真实磁盘满、跨进程锁等运行时故障场景（仅确定性注入证据）。
- 真实进程 kill、断电持久性、真实磁盘满、跨进程锁：用确定性故障注入建模；无目录 fsync，断电元数据持久性未建模。
- `--max-cost`：M2 无价格表加载器，按产品规格 §6.5 确定性退出 2（AC-5 用 `--max-tokens` 验证）。
- embedding / hybrid 索引：按 SPEC-6 归 v0.2；`--embed` 显式确定性拒绝（退出 2），不产生虚假 hybrid 声明。
- L3 rubric / 断言支持度：仅离线 Replay 校准（`status: unverified_offline_fixture`），无真实 judge 实测；CLI 层 `evidence_id` 级引用校验未实现（无 IR/evidence 输入）。
- 真实仓库 + 真实模型串起完整 `mw generate` / `mw update` 未执行；根 manifest CLI e2e 使用 fake git 夹具。

## 5. 已知偏差 / 技术债

1. 架构 §7.1 的 `.moonwiki/state.json` 尚未实现：发布事务 terminal marker 暂用 `report.json`（wiki 发布）/ `index/manifest.json`（index 发布）；`commit_generation_artifacts` 已预留 `state_relative` 参数。
2. `update` 增量（产物物化、state 读取、pending/preserve/orphan、人工修改保护、AC-4）未实现；真实路径的恢复调用已接线。
3. 全部页面模型失败时 CLI 退出码为 8 而非 7（冻结 app 语义，`docs/tasks/INDEX.md` 已记 major，待裁决）。
4. `--force` / `--max-pages` 仅解析未生效；`--scope packages:<glob>` 不做 glob 展开；`--source-links remote` 无可信 commit/remote-base 时确定性退出 2。
5. `--out` / `--index-dir` 自 task-14 起须为 workspace 相对且 portable 的路径，绝对路径或含 `..` 在发布前被拒（退出 2）。
6. api 通过 `@local.Journal` 的线格式观察恢复状态，是跨包约定而非编译期契约（已用 18 个故障注入点交叉校验）；platform 改格式需同步。
7. 根包名恰为 `overview` 时与根 page id 规范化结果存在冲突边界，未处理。

## 6. CI 修复记录（2026-12-11）

原 `.github/workflows/ci.yml` 引用了**不存在的 action `moonbitlang/install@v0.1`**，因此自建仓起所有 CI run 都在 "Set up job" 阶段失败，从未真正运行过门禁。修复后 CI 首次真正跑起来，又暴露出 4 个此前只在 Windows 本地开发、未在 Linux/macOS 上验证过的跨平台缺陷（与 M2 逻辑无关）：

| 问题 | 根因 | 修复 |
|---|---|---|
| 所有 job 在 Set up job 失败 | `moonbitlang/install@v0.1` 不存在 | 改用官方安装脚本（Linux/macOS `cli.moonbitlang.com/install/unix.sh`，Windows `install/powershell.ps1`），逐 OS 加 `$HOME/.moon/bin` 到 `GITHUB_PATH`，并保留工具链版本验证 |
| ubuntu/macOS：`src/cli/stub.c` 编译失败 | POSIX 分支缺少 `<stdio.h>`（`FILE`/`fopen`/`fread` 等） | 加 `#include <stdio.h>` |
| ubuntu：`src/platform/git/stub.c` 编译失败 | POSIX 分支调用 `rename` 却缺少 `<stdio.h>` | 加 `#include <stdio.h>` |
| ubuntu：`audit_deps --self-test` 文件遍历失败 | `norm()` 会去掉 POSIX 绝对路径的前导 `/`，`testdata_base`/扫描路径变成相对的 `Users/runner/...` | 新增 `abs_norm()` 保留 POSIX 前导 `/`，用于 self-test base 与 `moon.pkg` 绝对路径；并改进 `moon tree` 失败诊断信息 |
| windows/ubuntu：git 真实远端测试 panic | CI runner 没有全局 git identity，`git tag -a` 报 "Committer identity unknown"；测试 helper 只给 commit 传了 `-c user.*` | 测试 fixture 的 annotated tag 命令显式传 `-c user.name/user.email` |
| ubuntu：git/cli 临时目录 fixture abort | `TEMP/TMPDIR/TMP` 均未设置时回退到相对 `"."`，而 remote cache root 要求绝对路径 | 新增绝对路径校验 + 平台确定性回退（Windows `C:/Windows/Temp`、POSIX `/tmp`），git wbtest 与 cli publish 测试统一使用 |

**最终状态**：CI run [48781633626](https://github.com/hnlyxiaobing/moonwiki/actions/runs/48781633626) **三平台全部通过**（ubuntu-latest / macos-latest / windows-latest 的 Gate / Audit self-test / Native build 均 ✓）。已知非阻断提示：CDN 不提供历史版本 `0.1.20261207`，workflow 会告警并回退安装 `latest`（版本验证步骤打印实际版本）；`actions/checkout@v4` 有 Node.js 20 弃用提示。

---

## 7. 建议下一步


1. **L2 真实网络验收**（需用户授权 + 预算上限）：5 provider 各一次最小调用、私有仓 clone、代理 + 自定义 CA；把本批次 unverified 转实测。
2. **M3 启动**：`.moonwiki/state.json`、`update` 增量与 AC-4、0/1/5/20% 变更矩阵、真实 kill/磁盘满/并发锁矩阵。
3. 补齐：`--max-cost` pricing 加载器、`--force`/`--max-pages`/scope glob、真实仓库根 manifest CLI e2e、macOS/Linux CI 实跑、全失败退出码裁决。
