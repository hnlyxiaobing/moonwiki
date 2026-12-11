# MoonWiki M2 第一批次交付记录（platform 真实适配器）

| 项目 | 内容 |
|---|---|
| 记录日期 | 2026-12-11 |
| 范围 | M2「可信生成」第一批次：HTTP/git/模型/embedding 平台适配器 + app 重试预算 + api/cli 端到端 + eval L3 + 跨平台/崩溃恢复原语与接线 |
| 提交基线 | 起点 `7663f15`（M1 完成，956 测试）→ 收口 `d61d69e`（16 个提交，118 个文件，全部在 `src/` 下） |
| 门禁结果 | `moon run scripts/gate.mbtx` **PASS**（fmt --check / check --deny-warn / test / 依赖审计）；`moon test` **1338 passed / 0 failed** |
| 契约 | `api:spi@v2` 零改动；`api:session@v2` 仅 additive；`docs/tasks/**`、根 `moon.mod`、`.moonwiki.toml` 零改动 |
| 性质 | 本记录是**实现状态与证据**，不改变 `system-architecture.md` / `product-spec.md` 的规范地位 |
| 后续状态 | 本记录只覆盖 M2 第一批次。其后又完成「M3 主体」批次（`aa379f4` → `0b51dd2`，23 提交、75 文件、`moon test` 1338 → 1509，含 L2 真实链路验收与 L3 真实 judge 校准）；本文件 §4/§5/§7 已在该收口时点更新为最新事实，当前实现状态以 [m3-delivery.md](m3-delivery.md) 为准 |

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

> 本节在 `0b51dd2` 收口时点更新。已由 L2/L3 实测覆盖的项已移出本节（证据见 [m2-l2-evidence.md](m2-l2-evidence.md)、[m2-l3-evidence.md](m2-l3-evidence.md)、[m3-delivery.md](m3-delivery.md)）。

- **真实进程 kill / 断电持久性 / 真实磁盘满 / 跨进程锁**：仍以确定性故障注入建模（journal 注入点、写失败、rename 失败、双写锁冲突）；无目录 fsync，断电元数据持久性未建模，未做真实 OS 级 kill/掉电/写满实测。
- **企业代理 + 自定义 CA + 内网 OpenAI 兼容网关（AC-10 网络分支）**：L2 在用户确认的「直连、无代理、无自定义 CA」下通过；代理/CA/内网网关端到端未实测，重定向/跨源凭据转发也未实测。
- **「私有远程 clone + 远程模型」单次调用**：受单一 `--token-env`（同时用于远程 git 与模型 provider）限制；L2 已分解验证（私有 clone 成功 + 本地私有仓真实模型生成成功），组合路径未实测。
- **真实仓库 + 真实模型的 `mw update` 增量链路**：L2 只执行 `mw generate`；update 的 AC-4 用 fake provider 离线端到端（无变化 0 调用、仅受影响页重算）。
- **MoonWiki 真实页面质量分 / L3 真实页面断言支持度**：L3 真实 judge harness 已跑通（`status:"measured_live"`），但输入是校准夹具中的极短合成页、期望值来自固定脚本；不能当作 MoonWiki 真实生成页质量分，也不能用于竞品对比。同口径真实页面评测需要 eval 支持外部页面输入 + 固定样本/预算协议。
- **真实 provider 成本 / 延迟数字**：L2 逐次记录了请求数、token 与耗时，但样本极小（单模型、单区域、Windows 本机）；L3 judge 的 token 用量未记录（eval 报告无 usage 字段）；未配置价格表时 `estimated_cost_micros=0`。不宣称成本或延迟达标。
- **macOS / Linux 真实网络**：L2 只在 Windows 本机执行；CI 三平台（ubuntu/macos/windows）只跑离线 gate + native build（2026-12-11 run 48781633626），不覆盖真实网络与真实故障场景。
- **非 Windows release 产物**：AC-8 的 macOS arm64/x86_64、Linux x86_64 归档由 `.github/workflows/release.yml` 定义覆盖，本会话未触发 CI release run；仅 Windows x86_64 实跑构建+校验+干净环境 verify（见 [m2-release-build.md](m2-release-build.md)）。
- **真实 provider 下的 `--max-cost`**：pricing loader 与 pricing → exit 5 由 L0 端到端覆盖（task-7/task-14），但未在真实 provider + 真实价格表下实测。
- **敏感信息扫描漏报率**：发送前扫描是确定性启发式（PEM/token 形态/高熵代理，非 Shannon），false-negative rate 未验证；L2 只证明真实仓库会触发告警且不泄露命中值。

## 5. 已知偏差 / 技术债（`0b51dd2` 收口时点）

1. ~~架构 §7.1 的 `.moonwiki/state.json` 尚未实现~~ **已实现**（task-2/`c34e222` 起）：schema v1、canonical JSON、严格解码（非法 JSON/未知 future major/缺 schema_version 明确报错并给重建路径）、发布事务 terminal marker 已切到 state；`report.json` / index manifest 仍照常产出。state 页的 `deps` 现由 state 构建从证据检索写入（L2 的 AC-1 时点产物无 deps 属时点差异，AC-2 已实测含 deps；`state.mbt` 中一条「deps 为空」注释已过时，属源码侧待清理）。
2. ~~`update` 增量未实现~~ **已实现**（task-5/`cdfbf2e`）：读 state → fingerprint 权威 → 只重算受影响页 → 同一发布事务（state 最后）；preserve / pending / orphan、人工修改保护（preserve + needs_review）与 `--force` 覆盖；无变化重跑 0 次模型调用（fake provider 计数断言）；AC-4 离线端到端。剩余：真实仓库+真实模型 update 链路 unverified。
3. ~~`--max-cost` 无价格表加载器~~ **已实现**（task-7/`f0c2d2d`）：`mw config pricing init/set` 用户价格表 → `--max-cost` 硬上限 → 超限保留已完成页并 exit 5；未配置价格表仍确定性 exit 2 并提示 init；report 记录价格表来源/更新时间（task-14/`5fcbf1b`），达到 80% 产生确定性 warning。剩余：真实 provider 下未实测。
4. **GitAccess 取消能力：ICR 裁决不升 `api:spi` v3**（[docs/icr-gitaccess-cancel.md](icr-gitaccess-cancel.md)）。`prepare` 已带 cancel，`read` 有 `byte_limit`，`compare`/`churn` 不带 cancel；正确性由 manifest/fingerprint 兜底。缓解项「app 层把 compare 失败降级为全量分析」**未实施**——当前 `update` 仍把 `compare` 的 `SpiError` 当 fatal（`src/app/usecases/update.mbt` 注释明确），列为 M3 剩余偏差。
5. **embedding / hybrid 索引推迟 v0.2**（[docs/m3-embedding-decision.md](m3-embedding-decision.md)）：默认 BM25，`--embed` 确定性拒绝（exit 2），不产生虚假 hybrid 声明；M3 的 state/index schema 保持 additive 预留。
6. **全部页面失败时的 CLI 退出码为 8**（内部错误），而非规格化的 provider 失败 7 / 预算 5；L2 在「1 页仓库 + `--max-tokens 500` 全部失败」路径实测 exit 8 且不写 report。部分成功 + 预算上限的 exit 5 已由 task-7/task-14 L0 端到端覆盖；此偏差待裁决。
7. **`--force` / `--max-pages` / scope glob**：`--force` 对 `update` 的人工修改覆盖已生效，但 `generate` 路径仍仅接受不生效（forward compatibility）；`--max-pages` 与 `project.max_pages` 仅解析未生效（代码内明确告警）；`--scope packages:<list>` 只接受显式包列表，不展开 glob。
8. **`--source-links remote`**：无可信 commit/remote-base 时确定性 exit 2，不伪造远端链接。
9. **`--out` / `--index-dir`** 须为 workspace 相对且 portable 路径；绝对路径或含 `..` 在发布前被拒（exit 2）。
10. **恢复状态观察依赖跨包线格式**：api 通过 `@local.Journal` 的线格式观察恢复状态，是跨包约定而非编译期契约（已用 18 个故障注入点交叉校验）；platform 改格式需同步。
11. **根包名恰为 `overview` 时**与根 page id 规范化结果存在冲突边界，未处理。
12. **`mw search` 不接受远程 URL**：只能检索本地 clone（L2 以本地 clone 为证据；产品规格示例即本地用法）。
13. **单一 `--token-env`** 同时用于远程 git 与模型 provider（L2 发现的真实限制）；建议后续加 `--source-token-env`。
14. **确定性占位**：`report.json` 的 `generated_at` 为 `1970-01-01T00:00:00Z`、远程 source 的 commit/snapshot provenance 可能为 null/空；`page.done` 事件 payload 的 page id 为空字符串（cosmetic）。不宣称真实时间戳/commit 溯源。
15. **`--timeout-ms` 使用注意**：默认请求超时仍为 30s，真实生成常需 20–90s/页，真实链路需显式增大（L2 用 `--timeout-ms 180000`）。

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

## 7. 建议下一步（收口时点）

1. **真实故障实测**（需用户授权）：真实进程 kill（staged/committed/done 各阶段）、断电持久性、真实磁盘写满、跨进程/跨机锁冲突；把 §4 的确定性注入证据转实测。
2. **私有远程 + 模型双凭据**：新增 `--source-token-env`（与 `--token-env` 语义拆分），实测一次调用完成「私有远程 clone + 远程模型生成」。
3. **L3 真实页面质量**：让 eval 接受外部页面输入 + 固定 judge 样本/预算协议，产出 MoonWiki 真实页面的质量分与断言支持度（当前只有校准夹具证据）。
4. **偏差收口**：全部页面失败退出码裁决；`--force`（generate）/`--max-pages`/scope glob 生效；`update` 中 compare 失败降级为全量分析（ICR 缓解项 1）。
5. **v0.2 前置**：按 [m3-embedding-decision.md](m3-embedding-decision.md) §3 的 5 条清单评估 embedding/hybrid。
