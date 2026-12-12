# MoonWiki M4 交付记录（v0.1 发布候选，持续更新）

> 本记录随批次推进更新。规范结论仍以 [product-spec.md](product-spec.md) 与
> [system-architecture.md](system-architecture.md) 为准；本文件只记录实现状态与证据。

## 1. B0 基线核查（2026-12-12）

- HEAD `d898fe8` = `origin/main`，工作树干净，209 提交，无 git tag。
- `moon run scripts/gate.mbtx` PASS；`moon test` 1509 passed。
- `moon package` PASS（`_build/publish/hnlyxiaobing-moonwiki-0.1.0.zip`）；
  `release.mbtx -- self-test` PASS（33 断言）。
- `moon publish --dry-run` 未执行：需要访问 mooncakes registry（外部网络），按开发期
  禁网红线留到 B2 逐项授权后执行。
- 核查发现并已进入本批次修复的偏差：全部页面失败实际 exit 8（文档过时/未裁决）、
  仓库限制 exit 3、`coverage.md`/`coverage.json`/`scope.json` 未产出、`--max-pages`
  未接线、五个规格参数缺失、`--source-token-env` 缺失、`update` compare 仍 fatal、
  `mw init` 建议忽略 `state.json`、inventory 用户策略在快照构建中被默认策略替换
  （导致仓库上限与 include/exclude 配置不生效）。

## 2. B1 离线规格收口（逐任务）

### M4-12 规划与范围

- `--max-pages <n>` 与 `project.max_pages` 接入计划硬上限：显式值/auto（10/18/25）
  经 `BudgetLimit::max_pages` 进入既有单调收缩，统一封顶 30；请求超过 30 时打印
  clamp 警告。
- 页面少于 6 页时输出 “content may be insufficient” 警告（进入 `report.json`
  的 warnings 集合并打印到 stderr）。
- `--scope packages:` / `exclude:` 支持 `*`、`**`、`?` glob；匹配器使用 memoized
  O(pattern×path) 算法（无指数回溯），选择顺序沿用确定性图序（字典序平局）。
- 新增 `Filtered(base, includes, excludes)` 范围策略：`--package` 强制纳入、
  `--exclude-package` 强制排除，排除优先。
- `--scope changed` 仍降级为 `auto`，但 CLI 打印显式 warning（不再静默）；
  `--scope all` 必须配合 `--allow-large-repo`，否则 exit 2。
- 新增 `coverage.json`/`coverage.md` 渲染器（core:reporting）与 `CoverageArtifacts`
  访问器（api:session，generate 与 update 共用）。
- **缺陷修复**：`build_canonical_snapshot` 此前用 `InventoryPolicy::default_safe()`
  替换调用方策略，导致 `.moonwiki.toml` 的 `repository.max_files`/`max_size_mib`
  与 include/exclude、以及新的 `--include/--exclude` 均不生效。现按 SPI 策略构造
  核心策略（per-file 上限、skip 类别与敏感路径仍用安全默认）。

### M4-13 增量与凭据

- `update` 中 `GitAccess::compare` 的 `SpiError` 降级为 warning，正确性仍由
  manifest/fingerprint 决定（架构 §6.2 规则 1）；新增故障注入测试
  （`CompareFailingGit`）。
- `--source-token-env` 与 `--token-env` 语义拆分：远程 git 使用
  `--source-token-env`（缺省回退 `--token-env`），模型 provider 只使用
  `--token-env`；凭据只以环境变量名传递，不进入 URL/argv/日志/缓存键/报告。

### M4-11 CLI 规格收口

- 退出码裁决落实：全部页面失败 → **7**（app 层返回 provider 错误，空产物组不再
  被误报为 internal 8）；仓库限制（文件数/总字节/单文件）→ **4**（其它 inventory
  错误仍 3）。预算耗尽保持 5。
- `generate --force`：存在旧 state 时，磁盘摘要 ≠ `last_generated_hash` 的页面默认
  保留人工修改并告警；`--force` 覆盖。无旧 state 时仍按全量写出（与 update 语义
  对齐并在 README 说明）。
- `coverage.md` + `coverage.json` + `.moonwiki/scope.json` 并入发布事务（generate 与
  update 均产出，state 仍最后提交）；三者由同一 Coverage/ScopeManifest 对象渲染，
  无时间戳不确定性。
- `mw init` 按 product-spec §5.2 改为建议提交 `.moonwiki/state.json`；`.gitignore`
  建议只含 `pricing.toml` 与 `*.tmp`，并打印 cache/index 的提交建议。
- 参数面补齐：`--include`、`--exclude`、`--package`、`--exclude-package`、
  `--allow-large-repo`、`--source-token-env`（generate 与 update）；`--allow-large-repo`
  仅 CLI 可放宽默认仓库上限（文件数 1,000,000 / 字节 Int32 上限），配置文件仍只能收窄。
- 确定性占位明确标注：`generated_at` 固定 `1970-01-01T00:00:00Z`
  （`DETERMINISTIC_GENERATED_AT`，不读时钟，保证产物可复现）；`page.done` /
  `update.page.done` 事件载荷改用规范 page id（根包不再为空串）；修正
  `generate_workspace_state` 的过时 deps 注释。

### M4-14 文档与元数据

- README：新增安装（预编译二进制 + `moon install` + 库依赖）、Quick Start、命令与
  退出码表、范围/页数参数、产物与提交建议、已知限制。
- 本文件记录 M4 实现事实；[moonwiki-application.md](moonwiki-application.md) 为申报材料，涉及实现边界的表述以本文件 §9 审计补充为准。
  product-spec / system-architecture 的规范结论未改。

## 3. 门禁与证据

- 提交前：项目级 `moon fmt --check`、`moon check --deny-warn`、全仓
  `moon test`（1509 → **1538 passed**）、`moon run scripts/gate.mbtx` PASS。
- 新增测试：core:plan glob/pages、api:session accessors/coverage artifacts、
  app:usecases compare 降级、cli M4 契约（含 exit 2/4/7、coverage 产物、init 建议）。

## 4. 已裁决偏差 / 已知限制

| # | 项 | 裁决 / 状态 |
|---|---|---|
| 1 | 全部页面失败退出码 | **裁决：7**（用户确认 2026-12-12；预算耗尽仍 5） |
| 2 | 仓库限制超限退出码 | **裁决：4**（TooManyFiles/RepositoryTooLarge/FileTooLarge；其它 inventory 错误 3） |
| 3 | `.moonwiki/state.json` 提交建议 | **裁决：按规格建议提交**（init 已改） |
| 4 | `--include/--exclude/--package/--exclude-package/--allow-large-repo` | **裁决：v0.1 补齐**（已实现） |
| 5 | B2/B3 授权方式 | **裁决：逐项授权**；B3 预算单任务 $1 / 合计 $5；凭据 `MOONWIKI_ARK_KEY`（模型）/ `MOONWIKI_GH_TOKEN`（源） |
| 6 | 薄页可见性（thin pages）与“其他模块索引”页 | 未实现；排除包只在 `coverage.md`/`scope.json` 列出（v0.1 偏差，建议 v0.2 或 B4 裁决） |
| 7 | `scope.json` 的 `scores` | 使用规划优先级代理分值（Architecture 10000 … Referenced 2000），非 product-spec §5.6 六因子评分 |
| 8 | `coverage.md/json` 的“范围内口径” | 只输出全仓计数；范围内口径与文档证据覆盖率未实现（unverified） |
| 9 | `report.json` 的 `scope_contracted`/`package_visibility`/`deep_packages`/`thin_packages` | 未加入 report.json（scope.json 已有对应事实）；待 B4 裁决是否补 |
| 10 | `generated_at` | 确定性占位 `1970-01-01T00:00:00Z`（已标注，不宣称真实时间） |
| 11 | `--scope changed` | 等价于全仓 auto + 显式 warning；真正的变更包范围留待 v0.2 |
| 12 | 根包名恰为 `overview` 的 page id 冲突边界 | 未处理（沿用 M3 记录） |
| 13 | macOS x86_64 预编译产物 | **裁决：暂不提供**。官方 MoonBit 工具链不支持 `Darwin x86_64`（安装脚本 `Unsupported platform`），release 矩阵为三平台；待上游支持后恢复（product-spec §6.6 的 Intel macOS 条目暂未满足） |
| 14 | 非 Git 本地目录直跑 | 实际执行 `git rev-parse` 并 exit 7；与架构 §5.1 “非 Git 本地目录不伪造 commit”不一致。v0.1 主路径为 git 仓库，登记待 B4 裁决 |
| 15 | 大量非索引语言文件下的 `index rebuild` | 3001 个 `.txt` 仓库耗时 ~453s 且 `partial=true`（files_indexed=1）；需 B4 评估语言过滤/性能与 partial 语义 |

## 5. 未验证（unverified）

- 真实进程 kill / 断电持久性 / 真实磁盘满 / 跨进程锁（M4-31 待授权）。
- 私有远程 clone + 远程模型一次调用（`--source-token-env` 的真实链路，M4-32 待授权）。
- 真实仓库 + 真实模型 `mw update` 增量链路（M4-33 待授权）。
- L3 真实页面质量分与断言支持度（M4-34 待授权；当前只有夹具证据）。
- 同口径基准（S/M 档质量、成本、延迟、失败率，M4-35 待授权）。
- 企业代理 + 自定义 CA（AC-10 网络分支）、macOS/Linux 真实网络、非 Windows release 产物。
- 三平台产物（macOS Intel 未提供）+ SHA256SUMS + 干净安装验证（B2 已完成，见 §8）。

## 6. 下一步

1. B2/B3/B4 已完成：三平台产物 + 合并 SHA256SUMS + 干净环境复验、真实私有+模型、
   真实 update、锁冲突与 staged kill/恢复均有证据；剩余项见 §9 unverified。
2. 发布动作（GitHub Release 附件 / mooncakes `moon publish`）按用户裁决暂不执行，
   需逐项授权；workflow artifacts 保留 7 天。
3. v0.2：处理 §9 已裁决偏差（thin pages、scope 六因子、coverage 范围口径、非 Git
   本地目录、index 性能、cli 库包化等）。

## 7. B2 发布/参赛合规

> 本节的网络/发布动作均经用户逐项授权后执行（2026-12-12）。

### M4-21 包预检（离线 + dry-run）

- `moon package` PASS：`hnlyxiaobing-moonwiki-0.1.0.zip`，507 条目；顶层仅
  `src/ docs/ scripts/ benchmarks/ AGENTS.md README.md LICENSE moon.mod`，
  无 `.git`/`_build`/`.moonwiki`/`.trae`/凭据或密钥类文件。
- 元数据复核：`moon.mod` name/version/description/readme/repository/license/keywords
  齐全；LICENSE 为 Apache-2.0；版本 0.1.0 与 CLI/release 归档一致。
- `moon publish --dry-run`（用户授权，访问 mooncakes registry）：`Check passed`，
  `Server status: 202 Accepted`，未创建发布。
- 本地 `moon install`（离线）：`moon install ./src/cli` 安装为 `cli`（实现包名），
  `moon install ./src/mw` 安装为 `mw`；两者 `version` 均为 `moonwiki 0.1.0`。
  为此新增 `src/mw` 薄入口包（仅调用 `cli.run_main`，无业务逻辑），
  `audit_deps` 将 `mw` 归入 entry/cli 区（`mw` 与 `cli` 同区允许依赖）。
  已知未来兼容提示：MoonBit 会对 “main package 被 import” 发警告（不阻断本版本），
  v0.2 计划把 cli 改为库包、mw 作为唯一可执行入口以消除该提示。

### M4-22 版本与产物

- `moon.mod` 版本 0.1.0；用户授权后创建并推送 annotated tag `v0.1.0`，触发
  `.github/workflows/release.yml`。首次运行（run `48930264153`）暴露并修复了两个
  真实发布缺陷（M2 时 workflow 从未实际触发）：
  1. **POSIX 可执行位**：linux / macOS arm64 上 `copy_file` 保留不了 `+x`，
     版本自检报 `[FAIL] cannot run .../mw`；现在暂存与解压后均 `chmod +x`
     （Windows 跳过）。
  2. **Windows runner 预装工具链**：官方安装脚本替换 `~/.moon/bin` 时 `Access denied`；
     现在检测到 `moon` 已存在即跳过安装（CI 与 release 同步修复）。
- **macOS x86_64 偏差（用户裁决 2026-12-12）**：官方 MoonBit 安装脚本对
  `Darwin x86_64` 返回 `Unsupported platform`（pinned 与 latest 均失败），无法构建；
  release 矩阵降为 **linux-x86_64 / windows-x86_64 / macos-arm64 三平台**，
  合并校验 `--expect 3`。README 与本节登记该偏差，待上游提供 Intel macOS 工具链后恢复。
- 本地 Windows release 构建（`release.mbtx -- all`）PASS：
  `mw-0.1.0-windows-x86_64.zip`，SHA256
  `2e6a73db78cab5f176b282518bdfa9b475e7ea7e6f5183e70636e67ff3cf4c33`（修复前归档；
  修复后本地重建仍 PASS）。
- 修复后重指 tag 触发 run **`48930738261`**：`build-linux-x86_64`、
  `build-windows-x86_64`、`build-macos-arm64`、`checksums` 全部绿色（约 2 分钟）。
  合并 `SHA256SUMS`（workflow artifact `mw-release`，保留 7 天）：

  ```text
  d0fb25aff7950b5cdaafa5ba4466901ebb7be2f0a69d317ae8b8161048405c42  mw-0.1.0-macos-arm64.tar.gz
  d0d59e5a7dc62c5b15f083834949c11577ca85bc0775df7c8ea3071d76b27660  mw-0.1.0-windows-x86_64.zip
  0ecac17e14d2c41891d3576bc423cb4d6198230edadfaf8d2d0a41ce3e27284e  mw-0.1.0-linux-x86_64.tar.gz
  ```

### M4-23 干净安装验证

- **独立校验和复核**：下载三平台归档与合并 `SHA256SUMS` 到仓库外临时目录，
  `Get-FileHash` 逐项比对：3/3 MATCH。
- **Windows（本地实跑）**：解压 CI 归档 → `mw version` = `moonwiki 0.1.0`；
  本地干净环境另对真实小型 git fixture 执行离线 `generate --dry-run --json`：
  exit 0，`plan_total=1`，仅输出规范要求的 <6 页警告。
- **Linux x86_64（WSL 本地实跑）**：解压 tar.gz 后 `mw` 权限为 `-rwxr-xr-x`，
  `mw version` = `moonwiki 0.1.0`；在 WSL Ubuntu（git 2.43）中对真实 git fixture
  离线 `generate --dry-run --json`：exit 0、`plan_total=1`。
- **macOS arm64（CI 实跑，未在本地复核）**：CI job 日志显示
  `extracted version: moonwiki 0.1.0`、`dry-run: exit_status=0 plan_total=2`、
  `checksum: 1 entry verified`。
- **Linux CI 证据**：同一 run 的 Linux job 亦显示 checksum/版本/dry-run 全 PASS。

### B2 发现的新偏差 / 观察

1. **非 Git 本地目录**直跑会执行 `git rev-parse` 并失败（exit 7），与架构 §5.1
   “非 Git 本地目录不伪造 commit”的表述不一致；v0.1 主路径（git 仓库）不受影响，
   登记待 B4 裁决（实现或修订规格）。
2. `src/mw` 依赖 main package `src/cli` 触发的 MoonBit 未来兼容警告（见上）。
3. `moon install <registry path>` 与 `--path` 互斥；本地安装必须用路径形式
   （`./src/mw`），README 已按此说明。

## 8. B3 真实证据（逐项授权）

> 用户授权：单任务估算费用 ≤$1、B3 合计 ≤$5；凭据只经进程环境变量注入，
> 不进入 argv/日志/报告。价格表未配置时 `estimated_cost_micros=0`，成本以
> token 用量记录，不换算美元。

### M4-32 私有远程 clone + 远程模型一次调用（PASS）

- **凭据拆分验证**（私有仓库 `hnlyxiaobing/disktree`，subdir `crates/disktree-scan`）：
  - 负向对照：不带源 token → **exit 3**，`remote-authentication-failed`（无交互挂起）；
  - 正向：`--source-token-env MOONWIKI_GH_TOKEN`（值由 `gh auth token` 注入进程环境）
    → clone 成功，`--dry-run` 时 `plan_total=1`，日志不含 token 值。
- **完整调用**（同一命令 + `--token-env MOONWIKI_ARK_KEY`，
  `deepseek-v4.1-flash`，`--timeout-ms 180000`，`--max-tokens 200000`）：
  exit 0，1/1 页接受，16 chunks；usage input=2082 / output=9547 tokens，
  `estimated_cost_micros=0`（未配置价格表）；敏感扫描告警 3 条（仅类别+路径+offset）。
- **产物复核**：`mw validate` exit 0（3 页、0 error、`unverified=false`）；
  `mw search "disktree scan"` hits=10（index_chunk_count=16）；
  `.moonwiki/state.json` schema=1、complete=true、pages=1；
  `coverage.md`/`coverage.json`/`scope.json` 均已产出。
- **凭据不泄露**：对 13 个产物/日志文件检索 GitHub token 与 Ark key 原值，
  **0 命中**（`gho_` 前缀亦无命中）。
- **B3 发现并修复的诊断缺陷**：首轮（使用 v0.1.0 CI 归档）全部页面失败时，
  exit 7 的错误详情错误地取了 `warnings[0]`（“<6 页”计划警告），真实模型错误被遮蔽；
  已改为取最后一条（页面失败原因）并新增回归断言。首轮失败的根因未能确证
  （端点探针 HTTP 200，修复后同一调用成功，疑为瞬时 provider 错误），如实记录。
- **版本一致性提示**：该诊断修复发生在 v0.1.0 tag 之后，正式发布前需裁决
  升版到 0.1.1 重打 tag（推荐，避免“发布产物 ≠ 最终代码”）或登记偏差。

### M4-33 真实仓库 + 真实模型 `mw update` 增量链路（PASS）

- **对象**：私有仓库 `hnlyxiaobing/disktree` 本地 clone（subdir `crates/disktree-scan`，
  单页），临时工作区 `_build/tmp-m4b3/ac4-update`。
- **首次生成**：exit 0，1/1 页，16 chunks，11,727 tokens；state schema=1、complete=true。
  首次尝试曾被输出安全门禁拦截（`model output withheld (unsafe-markup)`，exit 7、未写产
  物）；重试成功。门禁行为正确，模型输出偶发受限标记属实。
- **无变更 update**：exit 0，`no_change: true`、`regenerated: 0`、`preserved: 1`、
  `committed_tokens=0` → **0 次模型调用**（AC-4 核心断言）。
- **真实变更 update**：在 clone 中提交 `02e121e`（修改
  `crates/disktree-scan/src/report.rs`）后运行 update：exit 0，1 页重生成，
  16 chunks，input 2088 / output 10451 tokens；页面正文 3,744 → 4,813 B。
- **state/provenance**：`pages["crates/disktree-scan"]` status=generated、
  pending_regeneration=false、deps=6（含 `report.rs`）、`last_generated_hash` 已更新。
- **凭据不泄露**：临时工作区 15 个文件（不含 clone 自身）检索 Ark key 原值：0 命中。

### B3 token 账本（截至 M4-33）

| 任务 | 调用 | 结果 | token（input+output） |
|---|---|---|---|
| M4-32 私有+模型（含 dry-run 对照 0 调用） | 1 | exit 0 | 2082 + 9547 = 11,629 |
| M4-33 首次生成 | 1 次被安全门禁拦截 + 1 次成功 | exit 0 | 拦截那次 usage 未取得；成功 11,727 |
| M4-33 无变更 update | 0 | no_change=true | 0 |
| M4-33 变更 update | 1 | exit 0 | 2088 + 10451 = 12,539 |

未配置价格表，`estimated_cost_micros=0`；真实 provider 账单金额未知（unverified）。

### M4-31 真实故障（部分 PASS）

- **真实跨进程锁冲突（PASS，0 模型调用）**：外部 PowerShell 进程以
  `FileShare.None` 持有 `.moonwiki/txn/workspace.lock` 时，`mw index rebuild`
  **exit 8** 并明确报
  `publish transaction lock error: ... being used by another process`；
  释放锁后重建 exit 0（16 chunks、6 files），state/index 无损坏。
- **K1 真实进程 kill（generate，5s，PASS）**：强杀后 `.moonwiki/txn/` 仅有
  `workspace.lock`，无 journal/staging、无新产物；原 `state.json`/`report.json`
  仍可解析（schema=1、complete=true、written=1）、wiki 页仍在、随后
  `index rebuild` exit 0。kill 后真实模型重试连续 5 次被输出安全门禁拦截
  （`unsafe-markup`），因此“kill → 同工作区模型恢复成功”未能演示。
- **K2 真实进程 kill（index rebuild staging 阶段，PASS）**：轮询到
  `.moonwiki/txn/staging` 后强杀；txn 中保留 staging/backup/journal。重跑
  exit 0：121 chunks、61 files、`partial=false`、manifest JSON 合法，
  txn 清理至仅 `workspace.lock` → 回滚 + 重建干净。
- **committed 阶段 kill（unverified）**：K3/K4 在 journal 中检测到 `committed`
  后尝试 kill/挂起，但进程均在 kill 落地前完成清理（journal 已删除）；
  真实 committed 崩溃未能命中。前滚语义目前仅有 L0 确定性 `CrashAfterCommitted`
  证据，不得宣称真实 committed 崩溃实测通过。
- **真实磁盘满（unverified）**：本机没有可控小容量卷，未制造。
- **性能观察（登记偏差）**：3001 个 `.txt` 合成仓库 `index rebuild` 耗时约
  453s 且 `partial=true`（files_indexed=1）；61 个 `.rs`（0.49 MB）仓库约 60s、
  121 chunks、全量索引。前者需在 B4 评估（可索引语言过滤 vs 性能）。

## 9. B4 收口

### 版本与门禁

- **版本裁决（用户，2026-12-12）**：v0.1.0 tag 之后存在 B3 诊断修复，为避免
  “发布产物 ≠ 最终代码”，版本升到 **0.1.1**（`moon.mod` / `CLI_VERSION` / README
  同步），v0.1.0 保留为历史中间记录。
- 全量门禁 `moon run scripts/gate.mbtx` PASS（`moon test` 1538 passed）。
- **CI 三平台**（run `48935874937`，main push）：ubuntu/windows/macos 全部绿色。
- **收口文档提交后的 CI**（run `48936292090`，main push `179f22a`）：三平台同样全部绿色。
- **Release 三平台**（run `48935879596`，tag `v0.1.1`）：build-linux-x86_64、
  build-windows-x86_64、build-macos-arm64、checksums 全部绿色。
- 合并 `SHA256SUMS`（workflow artifact `mw-release`，保留 7 天）：

  ```text
  3251028e3d29124682dfdace172578f26dff571deeadffb949a3212d0e3260c4  mw-0.1.1-macos-arm64.tar.gz
  855055735bbd7a68b96c180a546475931ac61bf8fb2d7b513b8d07e0d1648ba9  mw-0.1.1-windows-x86_64.zip
  e14a0dfa372552764b31c575345818b6854d4259fc3c1d65dc99d8dd85c99150  mw-0.1.1-linux-x86_64.tar.gz
  ```

### 干净安装复验（v0.1.1）

- 三平台归档 `Get-FileHash` 逐项比对：3/3 MATCH。
- Windows（本地）：解压 CI 归档 → `moonwiki 0.1.1`。
- Linux x86_64（WSL 本地）：`moonwiki 0.1.1`；真实 git fixture 离线 dry-run exit 0。
- macOS arm64（CI 实跑，未本地复核）：`extracted version: moonwiki 0.1.1`、
  `dry-run: exit_status=0 plan_total=2`、`checksum: 1 entry verified`。

### 偏差裁决（用户，2026-12-12）

以下 9 项登记为 **v0.1 已裁决偏差**，处理归入 v0.2 或待上游支持：

1. thin pages / “其他模块索引”页未实现（排除包仅在 coverage/scope 列出）。
2. `scope.json` 的 `scores` 使用规划优先级代理分，非 product-spec §5.6 六因子评分。
3. `coverage.md/json` 仅全仓口径，未实现范围内口径与文档证据覆盖率。
4. `report.json` 未含 `scope_contracted`/`package_visibility`/`deep_packages`/`thin_packages`。
5. `generated_at` 为确定性占位 `1970-01-01T00:00:00Z`。
6. `--scope changed` 等价全仓 `auto`（显式 warning）。
7. 非 Git 本地目录直跑 exit 7，与架构 §5.1 表述不一致。
8. 3000+ 非索引语言文件的 `index rebuild` 耗时长且 `partial=true`。
9. `src/mw` 依赖 main package `src/cli` 的未来兼容警告（v0.2 将 cli 改为库包）。

### 最终未验证清单（unverified）

- 真实 committed 阶段 kill/断电持久性、真实磁盘满。
- 企业代理 + 自定义 CA（AC-10 网络分支）。
- L3 真实页面质量分与断言支持度（M4-34：eval 尚未接受外部页面；用户裁决本期不做）。
- 同口径基准（M4-35：质量/成本/延迟/失败率；用户裁决本期不做）。
- 真实 provider 账单金额（未配置价格表；token 用量已记录）。
- macOS arm64 仅 CI 实跑，未在本地复核。

### 发布动作状态

- mooncakes `moon publish` 已于 2026-12-12 完成：`hnlyxiaobing/moonwiki@0.1.1` 可由 `moon add` 解析（Server status 200 OK）。
- GitHub Release（附件上传）**尚未执行**。workflow artifacts 保留 7 天；超期后可重跑 release workflow 重新生成。
- 发布前如需补做：GitHub Release 使用 `mw-release` artifact（三归档 + SHA256SUMS）。

## 9. 2026-12-12 文档审计补充

以下为实现边界，不改变前述批次“已完成”的事实，但对外表述不得越过这些边界：

- **引用**：`evidence_id` 白名单、PageIr 严格解析和 `validate_references` 已实现；默认 `generate` 仍直接发布 Markdown，只有 JSON PageIr 分支执行强校验；PageIr 渲染/frontmatter/LinkResolver 未接入主路径。
- **索引**：`.moonwiki/index/` 只导出 `chunks.jsonl` + `manifest.json`；没有预构建倒排索引 `bm25/`；`mw search` 每次从源码重建 BM25，`--json` 只返回摘要，不含 path/行号/分数/文本。
- **人工修改**：默认保留 + `pending_regeneration` + 控制台 `needs_review` + `report.json` warnings；`report.json` 尚无独立 `manual_edit_preserved` 字段，也没有“接受人工修改”的独立命令。
- **集成**：VS Code 插件为 v0.2，MCP 为 v0.3；非 Git 本地目录当前 exit 7。
- **预算**：账本按单次运行创建，不跨 `update` 累计；`reserve` 为最坏情况准入，`settle` 不二次校验上限；失败尝试若无 usage 会释放预留，可能低估 provider 实际计费。
- **并发**：DAG 已实现，但当前执行器按 ready 集合顺序执行，未启用多页模型并发。



