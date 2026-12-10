# M0-infra-audit-000 执行清单

执行者：moonbit-platform-dev（zone: platform，package: scripts）
分支：`task/M0-infra-audit-000`
日期：2026-12-09

状态图例：PASS / FAIL / degraded / unverified / BLOCKED / n/a

## 1. 任务边界核对（frontmatter）

| 项 | 期望值 | 实际 | 状态 |
|----|--------|------|------|
| zone | platform | platform | PASS |
| package | scripts | scripts | PASS |
| requires | （空，无冻结契约） | 空，无 SPI 契约需核对 | PASS |
| provides | infra:toolchain@v1 | 已交付 moon.mod / audit_deps / CI 基线 | PASS |
| 仅写 paths_write | 见下 §5.10 | 全部产物落在白名单内 | PASS |

## 2. §2 职责边界

### 2.1 做（逐项）

| # | 要求 | 证据位置 | 状态 |
|---|------|----------|------|
| 1 | A2/A3 spike 先于实现，证据写入 report | report.md §A2 / §A3 | PASS |
| 2 | 根 moon.mod：name=hnlyxiaobing/moonwiki, version=0.1.0, src 根, native | moon.mod | PASS |
| 3 | 依赖最小，仅用 moonbitlang/core/* | scripts/audit_deps.mbtx frontmatter（env/json/async/fs/async/process） | PASS |
| 4 | scripts/audit_deps.mbtx 用 MoonBit Script Mode；无 PS/Python/Node/shell 审计逻辑 | scripts/audit_deps.mbtx | PASS |
| 5 | 审计覆盖 6 条依赖方向规则 | scripts/audit_deps.mbtx `reason_for`；夹具验证见 §5.6 | PASS |
| 6 | 优先 moon tree --json，不足降级 moon.pkg 确定性扫描 | report.md §审计证据策略；malformed_pkg 夹具触发降级 | PASS |
| 7 | --root 与 --self-test；≥6 类夹具；违规/不可判定非零退出 | scripts/audit_deps.mbtx main/self_test；scripts/testdata/audit_deps/**（7 类） | PASS |
| 8 | .github/workflows/ci.yml 三平台矩阵 + 版本核对 + 对应步骤；无真实凭据/provider | .github/workflows/ci.yml | PASS |
| 9 | 统计 .trae/rules/** 字节数，不修改规则 | report.md §A4（8898 字节） | PASS |

### 2.2 不做（逐项确认未违反）

| 要求 | 确认 | 状态 |
|------|------|------|
| 不创建 src/** 业务包 | 未创建任何 src 包 | PASS |
| 不实现其他 M0 spike | 仅 A2/A3/A4 | PASS |
| 不改 .trae/** / .gitignore / 架构产品文档 / INDEX.md / 其他任务 | git diff --name-only 仅白名单 | PASS |
| 不宣称未实测的远端 CI/三平台/性能 | report.md 标 CI remote: unverified | PASS |

## 3. A2 / A3 / A4

| 项 | 状态 | 证据 |
|----|------|------|
| A2 最小 spike（新增包及相互 import 无需登记根 moon.mod；审计能检出越权） | PASS | report.md §A2；target/m0-w0-spikes/a2（交付前清理） |
| A3 独立 worktree 核对 + 最小 check/test/native | degraded | report.md §A3；git rev-parse 显示同主工作树，同目录串行降级 |
| A4 .trae/rules/** 字节数 ≤ 32K，只读 | PASS | 8898 字节（6 文件），未修改 |

## 4. §5 验收标准（G1 自检）

| # | 命令/产物 | 退出码/结果 | 状态 | 备注 |
|---|-----------|-------------|------|------|
| 1 | `moon version --all` | moon 0.1.20261207 | PASS | 与要求一致 |
| 2 | A2/A3 先于实现，证据完整 | A2 PASS；A3 degraded（有证据） | PASS | A3 允许有证据 degraded |
| 3 | `moon fmt` 后 `moon fmt --check` 零错误；diff 无白名单外改动 | 0；无越界改动 | PASS | |
| 4 | `moon check` 零错误 | 0 | PASS | |
| 5 | `moon test` 全通过 | 0（Total tests: 0） | PASS | 标注 `0 packages / structural baseline` |
| 6 | `moon run scripts/audit_deps.mbtx --self-test` 零退出，夹具逐项可见 | 0；7/7 PASS | PASS | ≥6 类要求 |
| 7 | `--root .` 零退出；临时越权非零；恢复后复跑成功 | 0 → 1 → 0 | PASS | 临时验证仅写 target/m0-w0-spikes |
| 8 | `moon run --target native ... --root .` 零退出 | 0 | PASS | |
| 9 | `moon build --target native` 零错误 | 0（no work to do） | PASS | 标注 `structural, not behavioral` |
| 10 | `git diff --name-only` 对照 paths_write 无越界；`git status --short` 无遗留 spike/缓存/凭据 | 见报告 | PASS | 最终清理后核对 |
| 11 | CI 静态核对，远端步骤与本地对应；未触发远端写 unverified | 见报告 | unverified | `CI remote: unverified` |
| 12 | .trae/rules/** 字节数记录并与 32K 比较 | 8898 < 32768 | PASS | 只读 |
| 13 | report/checklist 完整；degraded/structural/unverified 单列 | 见报告 | PASS | |

## 5. 偏差与未验证项（单列）

| 项 | 类型 | 说明 |
|----|------|------|
| A3 | degraded | 非独立 worktree（git-dir == .git == common-dir），采用同目录串行降级协议；有 git rev-parse 证据 |
| CI 远端 | unverified | 未实际触发 GitHub Actions；仅静态核对 ci.yml 步骤与本地命令一一对应 |
| moon test | structural | 0 packages / structural baseline，非行为测试 |
| moon build --target native | structural | no work to do，structural, not behavioral |
| 夹具数量 | 超额（非偏差） | 要求 ≥6 类，实际提供 7 类（额外 unknown_zone） |
