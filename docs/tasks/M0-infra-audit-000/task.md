---
task_id: M0-infra-audit-000
title: 建立 moon.mod、依赖审计与 CI 基线
phase: M0
zone: platform
package: scripts
subagent: moonbit-platform-dev
size: M
status: drafted
paths_write:
  - moon.mod
  - scripts/**
  - .github/workflows/**
  - target/m0-w0-spikes/**
  - docs/tasks/M0-infra-audit-000/task.md
  - docs/tasks/M0-infra-audit-000/checklist.md
  - docs/tasks/M0-infra-audit-000/report.md
paths_read:
  - .gitignore
  - .trae/agents/**
  - .trae/rules/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - src/**
depends_on: []
requires: ""
provides: infra:toolchain@v1
---

## 1 目标与背景

建立整个模块可编译、可测试、可审计的最小基线，为后续契约任务提供 `infra:toolchain@v1`。对应架构 §4.1、§4.2、§8.4、§10，以及并行方案 §3.2、§4.3、§5.7。

当前工作区没有 `moon.mod`、`src/**` 和 CI。经用户于 2026-12-09 裁决，W0 执行顺序由原来的 model → spi → infra 调整为 **infra → model → spi**；本任务是通用“禁改 `moon.mod`”规则的唯一例外，也是本波次唯一允许写 `moon.mod`、`scripts/**` 和 `.github/workflows/**` 的任务。

本机已实测：`moon 0.1.20261207 (454d7df 2026-12-07)`、`moonc v1.0.0-rc2+ca74ebe6d (2026-12-04)`、`moonrun 0.1.20261207`。CI 必须固定并核对同一 `moon` 版本，不得把“已安装”误记为“版本一致”。

## 2 职责边界

- 做：
  1. 在实现前先完成 A2、A3 最小 spike，并将命令、执行目录、stdout/stderr 摘要、退出码和结论写入 `report.md`；不得先批量实现再补证据。
  2. 创建根 `moon.mod`：本地工作名使用 `hnlyxiaobing/moonwiki`，版本 `0.1.0`，源码根为 `src`，首选后端为 `native`。该名称仅是本地构建名，不代表 Mooncakes 重名复核或发布权已完成。
  3. 保持模块依赖最小；优先使用当前工具链自带的 `moonbitlang/core/*`。不得为审计脚本引入未经证明必要的第三方依赖。
  4. 创建 `scripts/audit_deps.mbtx`，使用 MoonBit Script Mode 实现依赖审计；不得新增 PowerShell、Python、Node 或 shell 脚本承载审计逻辑。
  5. 审计至少覆盖：`core` 不得依赖 `app`/根 `api`/`cli`/`platform`/`eval`；`api/spi` 只依赖 `core/model` 与标准库；`app` 不得依赖具体 provider、`cli` 或根 `api` 组装包，只允许领域包和 `api/spi` 注入边界；`cli` 不得直接依赖 `app`/`core`/`platform`；产品包不得依赖 `eval`；`platform` 不得依赖 `app`/`cli`/根 `api`。
  6. 审计必须优先验证 `moon tree --package --target native --json` 能否提供足够证据；若其输出不足，可实现对 `moon.pkg` import 块的确定性扫描作为降级，并在报告中说明原因。不得用宽松正则匹配整份源码代替包依赖审计。
  7. 脚本提供 `--root <dir>` 与 `--self-test`。`--self-test` 至少覆盖合法核心包、core 越权 import、app 引入具体 provider、cli 绕过 api、产品包引入 eval、未知/畸形 `moon.pkg` 六类夹具；违规和不可判定输入必须非零退出，成功时零退出。
  8. 创建 `.github/workflows/ci.yml` 脚手架：Windows、macOS、Linux 矩阵；固定并核对 MoonBit 版本；执行格式、依赖审计、`moon check`、`moon test`、native 构建及审计脚本的 native 运行。CI 不调用真实模型、embedding 或外部仓库。
  9. 统计现有 `.trae/rules/**` 总字节数并记录 A4 观察值；本任务不得修改规则。
- 不做：
  - 不创建或实现任何 `src/**` 业务包，不伪造产品端到端样例。
  - 不实现 Git、HTTP/TLS、锁、原子写、TOML、Mermaid 等其他 M0 spike。
  - 不修改 `.trae/**`、`.gitignore`、架构/产品文档、`docs/tasks/INDEX.md` 或其他任务文件。
  - 不宣称未实际触发的远端 CI、三平台构建或性能门禁已经通过。

## 3 输入与依赖

- 上游任务：无；本任务必须最先合并。
- 输入文档：架构 §4.1/§4.2/§8.4/§10/§13，并行方案 §3.2/§3.3/§4.3/§5.7，产品规格 §13。
- 工具链：上述已实测版本；本地可用包清单已由主控通过 `moon ide doc ''` 确认包含 `moonbitlang/core/async/fs`、`moonbitlang/core/async/process`、`moonbitlang/core/async/shell`、`moonbitlang/core/json` 和 `moonbitlang/core/env`。具体 API 仍须由执行者用 `moon ide doc` 核对，禁止凭示例猜签名。
- A2 spike：在 `target/m0-w0-spikes/` 下建立一次性的两包模块，验证新增包目录及相互 import 是否无需登记到根 `moon.mod`；再验证审计方法能检出一条人为注入的越权依赖。spike 完成后清理临时内容，最终 Git diff 不得包含 spike。
- A3 spike：先记录 `git rev-parse --show-toplevel`、`git rev-parse --git-dir`、`git rev-parse --git-common-dir`，确认是否处于独立 worktree；在实际任务 worktree 中运行最小 `moon check`、`moon test` 和 native 脚本运行。若当前执行环境不是 worktree，必须将 A3 标为 `degraded`，说明使用同目录串行降级协议，不得写成 PASS；同目录验收失败仍为 BLOCKED。
- 所有测试和 spike 均离线；不得访问模型 API、外部仓库或包注册表。

## 4 交付物

1. `moon.mod`，可由 MoonBit 工具链直接消费，无旧版 `moon.mod.json`。
2. `scripts/audit_deps.mbtx` 及必要的 `scripts/testdata/audit_deps/**` 离线夹具。
3. `.github/workflows/ci.yml`，含三平台矩阵和版本核对；不得包含真实凭据或 provider 调用。
4. `docs/tasks/M0-infra-audit-000/checklist.md`：逐项列出 §2、§5、A2/A3/A4 的执行状态和证据位置。
5. `docs/tasks/M0-infra-audit-000/report.md`：工具链、工作树、spike、命令结果、偏差与未验证项完整记录。
6. 本任务 `task.md` 仅允许在 §7 追加执行记录；frontmatter 与 §1–§6 不得由执行者修改。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. `moon version --all` 已执行并记录；`moon` 必须为 `0.1.20261207`，不一致则 BLOCKED。
2. A2/A3 先于实现完成且报告证据完整；A2 必须 PASS，A3 可为有证据的 `degraded`，但不得无证据跳过。
3. `moon fmt` 后执行 `moon fmt --check`，零错误；检查 diff 确认没有白名单外格式化改动。
4. `moon check` 零错误；不得通过忽略 warning 或删除测试掩盖失败。
5. `moon test` 全项目通过；若当前没有任何产品包测试，报告必须明确写 `0 packages / structural baseline`，不得虚构测试数量。
6. `moon run scripts/audit_deps.mbtx --self-test` 零退出，且六类夹具结果逐项可见。
7. `moon run scripts/audit_deps.mbtx --root .` 零退出；再人为增加一条临时越权 import 时必须非零退出，随后恢复原状并复跑成功。临时验证只能写 `target/m0-w0-spikes/**`，不得修改已交付包来制造证据。
8. `moon run --target native scripts/audit_deps.mbtx --root .` 零退出，证明脚本可在 native 目标构建运行。
9. `moon build --target native` 零错误；若因当前无产品包而无实际构建产物，报告必须标注 `structural, not behavioral`。
10. `git diff --name-only` 对照 `paths_write` 无越界；`git status --short` 不含遗留 spike、缓存或凭据。
11. CI 文件可静态核对且每个远端步骤与本地命令对应。未实际触发远端 workflow 时，报告写 `CI remote: unverified`，不得写 PASS。
12. `.trae/rules/**` 总字节数已记录并与 32K 上限比较；只读观察失败不通过修改规则规避。
13. `report.md` 与 `checklist.md` 完整，所有偏差、degraded、structural 和 unverified 项均单列。

## 6 禁止事项

- 除本任务经用户明确授权的 `moon.mod` 外，不得修改任何共享资源；该豁免不得扩展到其他文件或后续任务。
- 不得访问文件系统、进程和环境变量之外的任何外部能力；脚本不得发起网络请求。CI 安装工具链的网络步骤不得进入产品或本地 L0 测试路径。
- 不得在脚本、CI、日志或夹具中写入 Token、代理凭据、用户秘密或绝对用户路径。
- 不得通过 `panic`/`abort` 表达预期审计失败；脚本应以可诊断错误和非零退出报告违规。
- 不得把 `eval` 引入产品依赖闭包，不得新增第 5 类公共 SPI 或通用插件体系。
- 不得调用真实模型/embedding API，不得运行 L2+ 测试。
- 不得自行合并、提交到集成分支、修改任务状态或更新 `INDEX.md`。

## 7 执行记录（子 Agent 填写）

- 开始时间：2026-12-09
- 实际执行目录 / worktree：`D:\MoonBit\moonwiki`，分支 `task/M0-infra-audit-000`；非独立 worktree（见 A3）。
- A2 结论与证据：**PASS**。`target/m0-w0-spikes/a2` 两包模块根 `moon.mod` 仅 name/version/preferred_target，未登记任何包，`moon tree --package --target native --json` 仍输出 `nodes:[src/app, src/core]` 与 `edges:[{from:0,to:1}]`。详见 `report.md` §3。
- A3 结论与证据：**degraded**。`git rev-parse --git-dir` 与 `--git-common-dir` 均为 `.git`，同主工作树非独立 worktree；同目录串行执行 `moon check`/`moon test`/native 脚本运行均通过。详见 `report.md` §2。
- A4 规则字节数：`.trae/rules/**` 共 6 文件 **8898 字节**，< 32K；只读未改。详见 `report.md` §4。
- 关键决策：审计主证据用 `moon tree --json`，`moon.pkg` import 块确定性扫描为降级（仅畸形包触发）；脚本只依赖 `moonbitlang/core/*`，禁用会触发网络的外部包；只审计 `src/` 下包以排除夹具与缓存；预期失败用非零退出而非 panic。详见 `report.md` §5。
- 偏差说明：A3=degraded（有证据）；CI remote=unverified（未触发远端）；`moon test` 与 `moon build --target native` 为 structural baseline（0 产品包）。详见 `report.md` §10 与 `checklist.md` §5。
- G1 自检结果：§5.1–§5.9、§5.12 全部 PASS（退出码见 `report.md` §6/§7）；§5.10 最终清理后 `git status --short` 干净；§5.11 CI 静态核对、远端标 unverified。无 BLOCKED 项。
