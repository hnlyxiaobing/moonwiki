# Review: M0-infra-audit-000
- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（无越界文件）
- 构建与测试: PASS（6 条 G1 命令退出码与 report.md 一致，见下）

## 1. 评审范围与基线

- 评审对象：任务分支 `task/M0-infra-audit-000`，执行者提交 `389e794`。
- 交付变更范围：`git diff main..task/M0-infra-audit-000`，共 45 文件 / +1080 -8。
- zone=platform（package=scripts），按 parallel-development-plan.md §4.4 映射必查架构 §13 条目：1、7、11，以及全部任务必查的 12。
- 作者为 moonbit-platform-dev，与评审者不同体，无利益冲突。

## 2. 白名单审计

`paths_write` 白名单：`moon.mod` / `scripts/**` / `.github/workflows/**` / `target/m0-w0-spikes/**` / `docs/tasks/M0-infra-audit-000/{task,checklist,report}.md`。

`git diff --name-only main..task/M0-infra-audit-000` 输出全部落入白名单：

| 变更路径前缀 | 数量 | 白名单匹配 |
|---|---|---|
| `.github/workflows/ci.yml` | 1 | `.github/workflows/**` |
| `moon.mod` | 1 | `moon.mod` |
| `scripts/audit_deps.mbtx` | 1 | `scripts/**` |
| `scripts/testdata/audit_deps/**` | 39 | `scripts/**` |
| `docs/tasks/M0-infra-audit-000/{task,checklist,report}.md` | 3 | 任务文档白名单 |

差集为空，无越界。额外核对：

- `target/m0-w0-spikes/**` 无残留（A2/负向 spike 已清理，提交树不含）。
- `task.md` 相对 main 的 diff 仅 §7 执行记录占位被填写，frontmatter 与 §1–§6 未改动（符合任务 §4.6 约束）。
- 未触及 `.trae/**`、`.gitignore`、`docs/system-architecture.md`、`docs/product-spec.md`、`docs/parallel-development-plan.md`、`docs/tasks/INDEX.md` 或其他任务文件。

`git status --short` 当前仅含评审复跑产生的未跟踪构建产物 `_build/` 与 `scripts/_build/`（非执行者交付内容，提交 review.md 时不会 add）；执行者已提交树干净。

## 3. 构建与测试复现（G1 可复现）

在 `task/M0-infra-audit-000` 工作树复跑，退出码与 report.md 完全一致：

| # | 命令 | 复现退出码 | report 声明 | 一致 |
|---|------|-----------|------------|------|
| 1 | `moon version --all` | 0 | 0，moon `0.1.20261207` | 是（版本号一致） |
| 2 | `moon check` | 0 | 0 | 是 |
| 3 | `moon test` | 0 | 0（Total tests: 0, structural baseline） | 是 |
| 4 | `moon run scripts/audit_deps.mbtx --self-test` | 0 | 0，7/7 PASS | 是（逐夹具输出可见） |
| 5 | `moon run scripts/audit_deps.mbtx --root .` | 0 | 0，packages=0 violations=0 | 是 |
| 6 | `moon run --target native scripts/audit_deps.mbtx --root .` | 0 | 0 | 是 |

补充核对（report §5.3 / §5.9）：`moon fmt --check` 退出 0；`moon build --target native` 退出 0（`no work to do`，structural）。

当前无产品包，`moon test` 为 0/structural 属预期，与 report 标注一致，未虚构测试数量。`--self-test` 复现实测输出：legal_core(0)、core_imports_app(1)、app_imports_provider(1)、cli_bypasses_api(1)、product_imports_eval(1)、malformed_pkg(1，走降级扫描)、unknown_zone(1)，汇总 `self-test: ALL PASS`。负向检出能力已由 core_imports_app 夹具（core→app 非零退出）复现证明。

## 4. 架构 §13 逐条核对（zone=platform → 1、7、11、12）

### §13-1 不新增信任域通道 — 通过
- `scripts/audit_deps.mbtx` 仅读本地文件（`@fs.read_text`/`@fs.walk`）与 spawn 本地 `moon` 工具链（`@process.run`，`scripts/audit_deps.mbtx:402`），不发起任何网络请求；不把仓库内容注入可信配置、网络目标、输出路径或秘密选择。
- `.github/workflows/ci.yml` 仅 `actions/checkout@v4` + `moonbitlang/install@v0.1`，无 `secrets.*`、无 provider 调用、无仓库内容驱动的网络目标；唯一网络步骤（工具链安装）不进入本地 L0 审计路径（`ci.yml:9-12` 注释与步骤结构一致）。
- 全交付物 grep 未发现 `api_key`/`token`/`password`/`secret`/`base_url`/`proxy` 或绝对用户路径（命中均来自既有 docs 与 `.trae/rules/**`，非本次交付）。

### §13-7 缓存键完整与权限 — 通过（本任务未引入产品缓存）
- 本次交付未引入任何产品缓存键，`ci.yml` 无 `actions/cache` 步骤；§13-7 无适用对象，不构成违反。
- 工具链构建库 `_build/.moon_db` 属 moon 内部产物，非产品缓存键，不受本条约束。
- 观察项（见 §5 minor）：`_build/` 未被 `.gitignore` 忽略，依赖提交前手动清理；执行者已清理且提交树干净。

### §13-11 Windows/锁/429 夹具 — 适用部分通过，其余正确递延
- 本任务 package=scripts，交付的是工具链基线（审计脚本 + CI + moon.mod），**不实现平台适配器**（任务 §2.2 明确不做 Git/HTTP/锁/原子写等）。因此 §13-11 中锁/rename/非祖先历史/磁盘满/kill/429/5xx 夹具无对应实现可测，正确递延到引入适配器的任务（M0-contract-spi-000 及后续 git/model spike）。
- 对本交付物适用的部分已覆盖：
  - Windows 路径：`norm()` 将反斜杠归一化为正斜杠（`scripts/audit_deps.mbtx:54-67`），已在 Windows 主机复跑全部 6 条命令通过。
  - 恶意/不可判定输入夹具：`malformed_pkg`（import 块括号不闭合，触发降级扫描判畸形 → 非零退出）与 `unknown_zone`（`src/foo/bar` 不在已知 zone 布局 → 判不可判定 → 非零退出），见 `scripts/testdata/audit_deps/**`，复跑实测通过。
- 不构成 blocker：缺失的失败模式夹具随对应适配器实现任务补齐即可，非本任务范围。

### §13-12 追踪矩阵与实测证据同步更新 — 通过
- 实测证据：`report.md` 与 `checklist.md` 完整记录每条验收命令的退出码、关键输出与结论；degraded（A3）、structural（moon test / native build）、unverified（CI remote）均在 report §10 与 checklist §5 单列，未混淆为 PASS。
- 契约版本：`provides: infra:toolchain@v1` 已在 `task.md` frontmatter（第 28 行）声明，report §11 列出交付物清单。
- 追踪矩阵：`docs/tasks/INDEX.md` 由主控归档（parallel-development-plan.md §4.4 末行），任务 §2.2 明确禁止执行者修改，执行者未触碰，符合纪律；本 review.md 将由主控归档到 INDEX.md。

## 5. 依赖方向与测试审查

- 依赖方向红线：本次未创建任何 `src/**` 产品包（任务 §2.2 禁止），无 core/app/cli/platform 实际依赖图可违规；夹具位于 `scripts/testdata/**`，根审计只收集 `rel` 以 `src/` 开头的包（`scripts/audit_deps.mbtx:331`、`:454`），夹具被自动排除，`--root .` 实测 `packages=0`。
- 审计规则与红线一致：`reason_for`（`scripts/audit_deps.mbtx:466-534`）实现 core 仅依赖 core、app 禁 provider/cli/root-api/eval、cli 仅经 api、产品包禁 eval、platform 禁 app/cli/root-api、api(spi) 仅 core/model，7 个夹具逐项复现验证。
- 期望失败用 `Result` 而非 panic：`parse_imports` 返回 `Result[Array[String], String]`（`:145`），违规/不可判定以诊断消息 + `@env.exit(1)` 报告（`:575`、`:595`、`:680`），无 panic/abort，符合红线“期望失败用 Result”。
- 无占位实现：`scripts/audit_deps.mbtx` 无 TODO/未填分支；`moon test` 0 用例为结构基线且如实标注，未用忽略 warning 或删测试掩盖失败。

## 6. 发现

| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | `scripts/audit_deps.mbtx:54-67`；`scripts/testdata/audit_deps/{malformed_pkg,unknown_zone}` | §13-11 的锁/rename/非祖先历史/磁盘满/kill/429/5xx 夹具本任务未覆盖。原因是本任务交付工具链基线、不实现平台适配器（任务 §2.2 明确排除），属正确递延；适用部分（Windows 路径归一化、畸形/未知布局夹具）已覆盖并在 Windows 复跑通过。 | §13-11 | 后续引入平台适配器的任务（M0-contract-spi-000 及 git/model spike）必须随实现补齐对应失败模式夹具，不得跳过。 |
| minor | `report.md:161`（§10.6）；`.gitignore`（本任务禁止修改） | `_build/` 与 `scripts/_build/` 未被 `.gitignore` 忽略，依赖提交前手动清理。执行者已清理（提交树不含 `_build/`，`git diff` 干净）并在 report §10.6 单列说明，当前可接受。 | §13-7 / §13-12 | 后续若有任务获准修改 `.gitignore`，建议忽略 `_build/`；在那之前维持“提交前清理 + 仅 `git add` 白名单文件”的协议。 |

无 blocker，无 major。

## 7. 总结

交付变更全部落在白名单内，6 条 G1 命令退出码与 report.md 完全可复现，架构 §13 条目 1/7/11/12 逐条核对通过，依赖方向与期望失败纪律合规；仅 2 条 minor 观察（失败模式夹具正确递延、`_build/` 未忽略依赖手动清理），不阻塞合并。结论 PASS。
