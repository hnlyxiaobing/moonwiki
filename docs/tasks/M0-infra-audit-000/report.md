# M0-infra-audit-000 执行报告

执行者：moonbit-platform-dev
分支：`task/M0-infra-audit-000`（从 main HEAD `60051c21f51e7d061e01c800c41b9190248d2dd1` 切出）
日期：2026-12-09
工作目录：`D:\MoonBit\moonwiki`

## 1. 工具链（§5.1）

执行命令：`moon version --all`（在仓库根）。退出码 0。输出：

```
moon 0.1.20261207 (454d7df 2026-12-07) ~\.moon\bin\moon.exe
moonc v1.0.0-rc2+ca74ebe6d (2026-12-04) ~\.moon\bin\moonc.exe
moonrun 0.1.20261207 (454d7df 2026-12-07) ~\.moon\bin\moonrun.exe
```

`moon` 版本 `0.1.20261207` 与任务要求完全一致。CI 固定同一版本（见 `.github/workflows/ci.yml` 的 `MOON_VERSION` 与版本核对步骤）。

## 2. 工作树与 A3（§3 A3 / §5.2）

执行命令（仓库根）：

```
git rev-parse --show-toplevel   -> D:/MoonBit/moonwiki
git rev-parse --git-dir         -> .git
git rev-parse --git-common-dir  -> .git
git rev-parse --abbrev-ref HEAD -> task/M0-infra-audit-000
```

`--git-dir` 与 `--git-common-dir` 均为 `.git`，说明当前在**主工作树内，不是独立 worktree**。按任务要求，A3 不得写 PASS，标记为 **degraded**，采用同目录串行降级协议：所有验收命令在主工作树串行执行，不与其他任务并行写同一工作树；构建产物 `_build/` 与 spike 内容在提交前清理。

在同目录执行的最小工具链验证：
- `moon check` → 退出码 0
- `moon test` → 退出码 0（Total tests: 0）
- `moon run --target native scripts/audit_deps.mbtx --root .` → 退出码 0

同目录验收未失败，故不构成 BLOCKED。

## 3. A2 spike（§3 A2 / §5.2）

**目的**：验证新增包目录及相互 import 无需登记到根 `moon.mod`；验证 `moon tree --package --target native --json` 能否提供足够的包间依赖证据。

**执行目录**：`target/m0-w0-spikes/a2`（一次性 spike，交付前清理；该路径在 `paths_write` 白名单内）。

**模块结构**：
- `a2/moon.mod` 仅含：
  ```
  name = "moonwiki/a2spike"
  version = "0.1.0"
  preferred_target = "native"
  ```
  （无任何包登记项）
- `a2/src/core/moon.pkg` + `lib.mbt`
- `a2/src/app/moon.pkg`（import `moonwiki/a2spike/src/core` @core）+ `main.mbt`

**命令**：`moon tree --package --target native --json`（cwd = `target/m0-w0-spikes/a2`）。退出码 0。stdout 摘要：

```json
{"version":3,"status":"success","target":"native","root":[0,1],
 "nodes":[
   {"module":"moonwiki/a2spike","rel":"src/app"},
   {"module":"moonwiki/a2spike","rel":"src/core"}
 ],
 "edges":[{"from":0,"to":1,"alias":"core","kinds":["source"]}]}
```

**结论（A2 = PASS）**：
1. 根 `moon.mod` 未登记任何包，工具链仍自动发现 `src/app` 与 `src/core` 并给出 `edges`（`src/app → src/core`）。新增包目录及相互 import **无需登记到根 moon.mod**。
2. `moon tree --json` 输出含 `nodes[].rel` 与 `edges[].from/.to`，足以构建包间依赖图作为审计证据。
3. 审计方法检出越权依赖的能力由 §5.6 自检夹具与 §5.7 负向验证（`target/m0-w0-spikes/negtest`，`core → app` 被检出，退出码 1）共同证明。

## 4. A4 规则字节数（§2.1.9 / §5.12）

执行命令（仓库根，只读）：`Get-ChildItem -Recurse -File .trae\rules | Measure-Object -Property Length -Sum`。

结果：**8898 字节**，共 6 个文件。远低于 32K（32768 字节）上限。未修改任何 `.trae/rules/**` 文件。

## 5. 审计脚本与证据策略（§2.1.5 / §2.1.6 / §2.1.7）

`scripts/audit_deps.mbtx` 使用 MoonBit Script Mode（`.mbtx`，frontmatter 声明 import）。仅依赖工具链自带的 `moonbitlang/core/*`：`env`、`json`、`async/fs`、`async/process`。未引入任何第三方/外部包（`moonbitlang/async/*` 等外部包会触发网络 fetch，已禁用）。

**证据源优先级**：
1. **主路径**：`moon tree --package --target native --json`。解析 `nodes`（取 `rel`）与 `edges`（`from`→`to` 节点下标）构建依赖图。`TreeNode`/`TreeEdge`/`TreeOutput` 用 `#derive(@json.FromJson)`，自动忽略未知字段。
2. **降级路径**：当 `moon tree` 无法运行（工具链缺失或 `moon.pkg` 畸形导致解析失败）时，对每个 `moon.pkg` 的 `import { ... }` 块做**确定性扫描**（状态机：识别 `import` 关键字后的 `{}` 块，跳过 `//` 与 `/* */` 注释与字符串，收集块内引号包路径；括号不平衡或字符串未闭合判为畸形）。这是 manifest 扫描，**不是**对整份源码的宽松正则。
3. `moon tree` 输出已证明足够（A2），故正常模块走主路径；`malformed_pkg` 夹具专门触发降级路径并验证畸形检测。

**审计范围过滤**：只收集 `rel` 以 `src/` 开头的包。这自动排除 `scripts/testdata/**`（夹具，虽含故意违规但不属于被审计的产品源码树）、`target/`、`_build/` 等目录。

**规则引擎**（`reason_for`）实现 §2.1.5 全部 6 条：
- core → 仅 core
- api/spi → 仅 core/model（及标准库，标准库 `moonbitlang/*` 不参与内部规则）
- app → 仅 core / app / api/spi
- cli → 仅 api(root) / api/spi / cli
- 产品包（core/app/cli/api/platform）→ 不得 eval
- platform → 仅 core / api/spi / platform
- 未知 zone 的包或导入目标 → 判为不可判定（违规）

预期失败以诊断消息 + 非零退出报告，**不使用 panic/abort**（`@env.exit(code)`）。

**CLI**：`--root <dir>`（默认 `.`）与 `--self-test`。参数来自 `@env.args()`，过滤掉 moon/moonrun 前缀后解析。

## 6. 自检夹具（§5.6）

`scripts/testdata/audit_deps/**` 下 7 个独立 mini-module（每个含自己的 `moon.mod` + `src/**`），满足“至少六类”：

| 夹具 | 场景 | 期望退出 | 实际退出 | 结果 |
|------|------|----------|----------|------|
| legal_core | 合法架构全图（core/model、core/domain→model、app/runner→core、api/spi→core/model、platform/git→spi+core） | 0 | 0 | PASS |
| core_imports_app | core/model → app/runner | 1 | 1 | PASS |
| app_imports_provider | app/runner → platform/model_openai | 1 | 1 | PASS |
| cli_bypasses_api | cli/main → core/model | 1 | 1 | PASS |
| product_imports_eval | app/runner → eval | 1 | 1 | PASS |
| malformed_pkg | moon.pkg import 块括号不闭合 | 1（不可判定） | 1 | PASS |
| unknown_zone | src/foo/bar 不在已知 zone 布局 | 1（不可判定） | 1 | PASS |

`moon run --frozen scripts/audit_deps.mbtx --self-test` 退出码 0，输出 `self-test: ALL PASS`。`malformed_pkg` 走降级扫描路径，输出 `scan failed: malformed moon.pkg (src/core/model): unbalanced import block braces`。

## 7. G1 验收命令结果（§5.3 – §5.9）

| # | 命令 | cwd | 退出码 | 关键输出 | 结论 |
|---|------|-----|--------|----------|------|
| 5.3 | `moon fmt` 后 `moon fmt --check` | 根 | 0 / 0 | `no work to do`；`git diff --name-only` 为空 | PASS，无白名单外格式化改动 |
| 5.4 | `moon check` | 根 | 0 | 无 Error | PASS |
| 5.5 | `moon test` | 根 | 0 | `Total tests: 0, passed: 0, failed: 0.` | PASS（`0 packages / structural baseline`） |
| 5.6 | `moon run scripts/audit_deps.mbtx --self-test` | 根 | 0 | 7/7 PASS（见 §6） | PASS |
| 5.7a | `moon run scripts/audit_deps.mbtx --root .` | 根 | 0 | `packages=0 violations=0` | PASS |
| 5.7b | 临时越权：`--root target/m0-w0-spikes/negtest`（core→app） | 根 | 1 | `VIOLATION: src/core/model -> src/app/runner : core may not depend on app` | PASS（非零） |
| 5.7c | 删除 negtest 后复跑 `--root .` | 根 | 0 | `packages=0 violations=0` | PASS（恢复成功） |
| 5.8 | `moon run --target native scripts/audit_deps.mbtx --root .` | 根 | 0 | `packages=0 violations=0` | PASS |
| 5.9 | `moon build --target native` | 根 | 0 | `no work to do` | PASS（`structural, not behavioral`） |

说明：5.7a/5.7c/5.8 根目录当前无 `src/**` 产品包，故审计报告 `packages=0`，属结构基线，非行为结论。

## 8. CI（§2.1.8 / §5.11）

`.github/workflows/ci.yml`：
- 矩阵：`ubuntu-latest`、`macos-latest`、`windows-latest`。
- 固定版本：`env.MOON_VERSION = "0.1.20261207"`，`moonbitlang/install@v0.1` 带 `version` 输入；独立“Verify pinned moon version”步骤 `moon version --all | grep -F` 核对，不匹配则失败。
- 步骤与本地命令一一对应：`moon fmt --check`、`moon check`、`moon test`、`moon build --target native`、`moon run --target native scripts/audit_deps.mbtx --root .`、`moon run scripts/audit_deps.mbtx --self-test`。
- 无真实凭据、无 provider 调用、无产品路径网络访问。唯一网络步骤是工具链安装，不进入本地 L0 审计路径。

**CI remote: unverified** — 未实际触发 GitHub Actions 远端运行，仅静态核对。版本固定机制依赖 `moonbitlang/install` action 的 `version` 输入，由核对步骤兜底。

## 9. 安全与红线合规

- 仓库内无 `.moonwiki.toml`；未设置 `base_url`/`api_key_env`/proxy/pricing。
- 脚本不发起网络请求；仅 spawn 本地 `moon` 工具链与读本地文件。
- 无凭据写入 URL、argv、日志、缓存键或报告。
- 审计脚本不 import `app`/`cli`（脚本本身在 `scripts/`，不属于产品依赖闭包）。
- 未调用真实模型/embedding API；全部 L0/L1 离线。
- 未修改 `.trae/**`、`.gitignore`、架构/产品文档、`docs/tasks/INDEX.md` 或其他任务文件。

## 10. 偏差、degraded、structural、unverified 项（单列）

1. **A3 = degraded**：非独立 worktree（`git-dir` == `git-common-dir` == `.git`），采用同目录串行降级协议；附 §2 git rev-parse 证据。不得写 PASS。
2. **CI remote = unverified**：未触发远端 workflow，仅静态核对。
3. **moon test = structural**：`0 packages / structural baseline`，非行为测试。
4. **moon build --target native = structural**：`no work to do`，`structural, not behavioral`。
5. 夹具 7 类（要求 ≥6）——超额，非偏差。
6. `_build/` 未被 `.gitignore` 忽略（不在白名单，禁止改 `.gitignore`）：通过提交前删除 `_build/` 与仅 `git add` 白名单文件解决，最终 `git status --short` 干净。

## 11. 最终交付物清单

- `moon.mod`（根，name=hnlyxiaobing/moonwiki, version=0.1.0, preferred_target=native）
- `scripts/audit_deps.mbtx`
- `scripts/testdata/audit_deps/**`（7 类夹具）
- `.github/workflows/ci.yml`
- `docs/tasks/M0-infra-audit-000/checklist.md`
- `docs/tasks/M0-infra-audit-000/report.md`
- `docs/tasks/M0-infra-audit-000/task.md`（仅 §7 追加，frontmatter 与 §1–§6 未改）

## 12. 追加（2026-12-10，主控 / W0 收尾质量基线）

本节由主控在 W0 反思后补充，属于 `infra:toolchain@v1` 的后续强化，不改变 §1–§11 的原始交付结论。

### 12.1 门禁单点化

- 新增 `scripts/gate.mbtx`，顺序执行：`moon fmt --check` → `moon check -d`（警告即错误）→ `moon test` → `moon run scripts/audit_deps.mbtx --root .` → 白名单差集审计（`git diff --name-only <base>..HEAD` 对照 `paths_write`，支持精确路径与 `dir/**`）。
- 覆盖率棘轮：`--coverage-max <N>`，默认关闭，供批次出口使用。
- CI 改为调用同一脚本，删除重复的独立 check/test 步骤。

### 12.2 噪声根因修复（实测）

| 噪声 | 根因 | 修复 | 验证 |
|---|---|---|---|
| `_build/` 反复出现在 `git status` | `.gitignore` 缺条目 | 新增 `_build/` | 构建后 `git status` 干净 |
| `.mbti` 每次 `moon check` 后显示 `M` | `core.autocrlf=true` 且无属性规则 | 新增 `.gitattributes`（`*.mbt/.mbti/.mbtx/.mod/.pkg` = `text eol=lf`） | `git add --renormalize` 零内容变更 |
| 118 条 `[0025] test_unqualified_package` | 测试隐式导入包 API | 按编译器诊断位置机械限定 `@spi.`，5 个测试文件 | `moon check -d` 退出 0；109 测试全过 |

### 12.3 覆盖率基线（`moon coverage analyze`）

- 结果：`Total: 105 uncovered line(s) in 12 file(s)`（2026-12-10，Windows，moon 0.1.20261207）。
- 未覆盖集中在 `src/api/spi` 的 trait 委派转发与少量访问器；core/model 未出现在未覆盖清单。
- 棘轮初值：`--coverage-max 105`；W1 每批次只允许持平或下降，新增代码须自带测试。

### 12.4 基准基线（`moon bench -p benchmarks --release`）

机器相关，仅用于同机交错对比；不得据此宣称"优于业界平均"。

| 基准 | 均值 ± σ | 规模 |
|---|---|---|
| `RepoPath::compare` | 75.72 ns ± 2.13 ns | 100,000 次/轮 |
| `Snapshot::find_entry`（10k 条目，线性扫描） | 79.78 µs ± 1.58 µs | 1,220 次/轮 |
| `Snapshot::make`（10k 条目，排序+去重） | 3.37 ms ± 145.84 µs | 30 次/轮 |

`find_entry` 的 79.78 µs 证实其为 O(n) 线性扫描；W1 若引入有序二分或哈希索引，必须用本表同机复测证明改进。

### 12.5 并行隔离状态（2026-12-10 已提供机制）

A3 原始结论（共用 `.git`、无独立 worktree）不变，但已提供并实测隔离机制：

- `scripts/worktree.mbtx`：`add/list/remove`，布局 `.worktrees/<task-id>` + 分支 `task/<task-id>`。
- 实测 1：`.worktrees/probe` 存在时，主模块 `moon tree --package` 仍为 3 个包，未发现嵌套包（dot-dir 被跳过）。
- 实测 2：worktree 内 `moon check -d`、`moon test`、`moon run scripts/gate.mbtx --task ... --base main` 全部通过，白名单审计正常。
- 实测 3：gate 在主检出打印 `[INFO] isolation: degraded`，在 worktree 内打印 `[INFO] isolation: worktree`。
- 结论：W1 并行任务以 worktree 为默认执行环境；未使用 worktree 时必须标 `degraded` 并串行。
