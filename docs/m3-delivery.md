# MoonWiki M3 主体交付记录（可持续更新）

| 项目 | 内容 |
|---|---|
| 记录日期 | 2026-12-11 |
| 范围 | M3 主体：`.moonwiki/state.json` schema v1 与发布事务 terminal marker 切换、`update` 增量与 AC-4、变更/恢复/故障矩阵；同批次的前置项（L4 安全门禁、config/pricing/doctor、AC-8 发布构建）、report 预算溯源、L2 真实链路验收、L3 真实 judge 校准 |
| 提交基线 | 起点 `aa379f4`（M2 第一批次收口，1338 测试）→ 本记录收口 `67c1456`（23 个提交、75 个文件、+20,401/−404）；收口后追加 `653749d`（计划/申请文档状态刷新）与 `1dc3a1d`（CI Windows 安装修复），最终 HEAD 由 CI 三平台门禁验证 |
| 门禁结果 | `moon run scripts/gate.mbtx` **PASS**（fmt --check / check --deny-warn / test / 依赖审计）；`moon test` **1509 passed / 0 failed**（默认 native target，隔离 TEMP 实测） |
| 契约 | `api:spi@v2` 零改动（`src/api/spi` 零文件变更）；`api:session@v2` 仅 additive（`.mbti` 无删除行）；`docs/tasks/**` 与根 `moon.mod` 零改动；既有测试断言无削弱（两处结构体/签名适配见 §3） |
| 性质 | 本记录是实现状态与证据，不改变 `system-architecture.md` / `product-spec.md` 的规范地位；不可验证的结论一律标注 `unverified` |
| 后续状态 | M4 发布候选（v0.1.1）已收口，`moon test` 1538 passed；当前实现状态与偏差以 [m4-delivery.md](m4-delivery.md) 与 [system-architecture.md](system-architecture.md) §14 为准 |

## 1. 逐任务交付

| # | 任务 | commit | 主要写域 | 说明 |
|---|---|---|---|---|
| 1 | ICR 裁决（GitAccess 取消 / embedding） | `ca96a68`、`a73a63a` | `docs/icr-gitaccess-cancel.md`、`docs/m3-embedding-decision.md` | 取消能力不升 `api:spi` v3；embedding/hybrid 推迟 v0.2（含 v0.2 前置清单） |
| 2 | workspace state schema v1 + 纯状态策略（task-2） | `c34e222` | `src/api/session`、`src/app/runner`、`src/platform/local` | canonical JSON、严格解码（非法 JSON/未知 future major/缺 schema_version 明确报错）、恢复原语接线 |
| 3 | config/pricing/doctor + 信任域（task-7） | `f0c2d2d` | `src/cli`、`src/app/usecases`、`src/api/session` | `.moonwiki.toml` 白名单加载（受限字段忽略+告警）、`mw init/config/pricing/doctor`、`--max-cost` 价格表加载器 |
| 4 | 发布事务接线到真实 generate/index（task-2） | `fe2097e` | `src/cli`（artifacts/persist/fs） | 产物 temp+fsync+rename → state 最后提交；state 作为 terminal marker |
| 5 | L4 安全/恶意夹具门禁（task-1） | `7565360` | `src/core/context`、`src/core/inventory`、`src/core/document`、`src/api/session`、`src/cli` | 发送前敏感扫描、prompt-injection 围栏、恶意 provider 响应拒绝/占位、输出路径 plan 双重拒绝 |
| 6 | task-7 L0 覆盖 + 项目级格式归一 | `f36a704` | `src/api/session`、`src/app/usecases`、`src/cli` | 恶意 repo config、pricing→`--max-cost`→exit 5、doctor；纯格式化归一 |
| 7 | 完整 plan 才允许 `complete=true` | `ffbf57a` | `src/app/runner`、`src/api/session` | 预算收缩的 plan 不得被记录为完整 workspace |
| 8 | AC-8 发布构建（task-8） | `29f071d` | `scripts/release.mbtx`、`.github/workflows/release.yml`、`docs/m2-release-build.md` | release native 单二进制、release workflow 四平台定义（v0.1.1 最终三平台产物）、SHA256SUMS、干净环境 verify；本机 Windows 实跑 |
| 9 | L2 真实链路验收 + 3 个真实路径热修 | `bdf34d8`、`e349b79`、`617b271`、`81e6248` | `docs/m2-l2-evidence.md`、`src/app/usecases`、`src/cli`、`src/core/document` | Ark 模型 + 公开/私有 GitHub；空 chunk、`--timeout-ms`、围栏代码块校验 3 个缺陷修复 |
| 10 | `update` 增量与 AC-4（task-5） | `cdfbf2e`、`4172622` | `src/api/session`、`src/app/usecases/update.mbt`、`src/cli` | state 驱动、fingerprint 权威、preserve/pending/orphan、人工修改保护与 `--force`、无变化 0 次模型调用；state 内容 digest 归一 |
| 11 | 变更/恢复/故障/并发矩阵（task-6） | `b96a11d` | `src/app/runner`、`src/app/usecases`、`src/api/session`、`src/platform/local`（测试） | 0/1/5/20%、rename/delete、非祖先历史、人工编辑、kill/磁盘满/锁冲突确定性注入、双写并发 |
| 12 | report pricing 溯源 + 80% 预算告警（task-14） | `5fcbf1b` | `src/core/reporting`、`src/app/usecases`、`src/cli` | `report.json` additive `pricing`（来源/更新时间）；达到硬上限 80% 产生确定性 warning；不改既有字段语义 |
| 13 | L3 真实 judge 校准 | `a1b1d9e`、`1ad9ada`、`7473b54`、`0b51dd2` | `src/eval`、`docs/m2-l3-evidence.md` | 手动 `--live` rubric/support（离线默认行为不变）；1h 超时值解析；eval 改同步 main + 最小 FFI 读文件（修复 async 上下文调同步桥的 fail-fast） |
| 14 | 技能/仓库整洁 | `e71e7d7`、`8e05e36` | `.gitignore`、`.trae/skills/moonwiki-dev/SKILL.md` | 忽略本地 Trae 副本、跟踪 Trae 格式技能（两次提交净 .gitignore 零变化） |

## 2. 批次小结

- **阶段 A（批次 1，前置项）**：L4 安全门禁 → `state.json` schema v1 与状态策略 → config/pricing/doctor 信任域 → 发布事务接线（state 最后）→ AC-8 发布构建。这一阶段把 M3 需要的持久化、预算/报告与发布基础打齐。
- **阶段 B（增量更新）**：`update` 读 state → fingerprint 权威 → 只重算受影响页 → 同一发布事务；人工编辑 preserve+pending、`--force` 覆盖；AC-4 用 fake provider 离线端到端验证（无变化重跑 0 次模型调用）。
- **阶段 C（矩阵与报告）**：0/1/5/20% 变更、rename/delete、非祖先历史、人工编辑、kill/磁盘满/锁冲突的确定性注入矩阵；report 增加 pricing 溯源与 80% 预算告警。
- **阶段 D（真实验收，用户授权）**：L2 在 Windows 本机、直连、无代理/CA 环境下串起 Ark 模型 + 公开/私有 GitHub，暴露并修复 3 个真实路径缺陷；L3 用真实 judge 跑通 rubric/断言支持度校准，并修复 eval 异步 main 崩溃。两项均不得外推为质量/成本/延迟结论。
- **数字**：23 个提交、75 个文件、+20,401/−404；测试从 1338 → **1509**（+171，只增不减）；2 份 ICR/裁决记录；3 个真实路径热修 + 1 个 eval 同步化修复。

## 3. 治理记录

1. **ICR / 裁决**：GitAccess `read/compare/churn` 取消能力不升 `api:spi` v3，`api:spi@v2` 继续冻结（[icr-gitaccess-cancel.md](icr-gitaccess-cancel.md)）；embedding/hybrid 推迟 v0.2（[m3-embedding-decision.md](m3-embedding-decision.md)）。
2. **测试期望审计**：本批次未删除或减弱任何既有断言。`ffbf57a` 为 `generation_is_complete` 增加 `full_plan` 参数（调用方同步适配），并**新增**一条「收缩 plan 永不 complete」断言；`5fcbf1b` 只在测试 helper 中补上 additive 字段 `pricing_source`/`pricing_updated_at`。两者都未改变既有断言语义，不构成「改测试掩盖缺陷」。
3. **过程事故**：
   - L2 暴露 3 个离线夹具未覆盖的真实路径缺陷：空文本 chunk 使证据构建整轮失败（`e349b79`）、默认 30 s 超时对真实生成过短（`617b271` 新增 `--timeout-ms`）、链接/HTML 校验误伤 fenced code（`81e6248`）。三者均已修复并加回归用例。
   - L3 暴露 eval `async fn main` 在 async 上下文调用同步 provider 桥 → Windows fail-fast（`0xc0000409`）；`7473b54` 改为同步 main + 最小 FFI 读文件，离线 replay 行为不变。
4. **共享工作区纪律**：提交统一 `git add <具体文件>` + `git commit --only -- <具体文件>`；提交前跑项目级 `moon fmt --check`（不带路径）；测试/门禁用隔离 TEMP；`_build` 有文件锁，多 agent 不并发构建/测试。
5. **CI 修复（收口后）**：Windows job 的 MoonBit 安装「先试针脚版本、失败再装 latest」在针脚版本 CDN 403 时会执行第二次 in-place 安装，而 `~/.moon/bin` 正被第一次安装启动的 `moon` 进程占用 → `Could not replace ... Access denied`，gate 未开始即失败（run 48801463712）。`1dc3a1d` 改为 Windows **直接安装 latest**（Verify 步骤仍打印实际版本并在漂移时告警），`.github/workflows/{ci,release}.yml` 同步修复；复跑 run [48806053441](https://github.com/hnlyxiaobing/moonwiki/actions/runs/48806053441) 三平台（ubuntu/macos/windows）gate + audit self-test + native build **全绿**。
5. **未裁决项**：全部页面失败时 CLI 退出码为 8（而非规格的 provider 失败 7 / 预算 5），见 §5。

## 4. 未验证 / 已知限制（unverified）

> 以下项目**没有**被本批次实测覆盖；不得据此宣称质量、延迟、成本或安全达标。

- **真实进程 kill / 断电持久性 / 真实磁盘满 / 跨进程锁**：task-6 用确定性故障注入建模（journal 注入点、写失败、rename 失败、双写锁冲突），未做真实 OS 级故障实测；无目录 fsync，断电元数据持久性未建模。
- **企业代理 + 自定义 CA + 内网 OpenAI 兼容网关（AC-10 网络分支）**：L2 在「直连、无代理、无自定义 CA」下通过；代理/CA/内网网关与重定向/跨源凭据转发未实测。
- **「私有远程 clone + 远程模型」单次调用**：受单一 `--token-env`（同时服务远程 git 与模型 provider）限制；L2 已分解验证（私有 clone 成功 + 本地私有仓真实模型生成成功），组合路径未实测。
- **真实仓库 + 真实模型的 `mw update` 增量链路**：L2 只执行 `mw generate`；update AC-4 仅为 fake provider 离线端到端。
- **MoonWiki 真实页面质量分 / L3 真实页面断言支持度**：L3 harness 已真实跑通（`status:"measured_live"`），但输入是校准夹具中的极短合成页、期望值来自固定脚本；不能当作 MoonWiki 真实生成页质量分，也不能用于竞品对比。真实页面评测需要 eval 支持外部页面输入 + 固定样本/预算协议。
- **真实 provider 成本 / 延迟数字**：L2 有逐次 token 与耗时记录，但样本极小（单模型、单区域、Windows 本机）；L3 judge token 用量未记录（eval 报告无 usage 字段）；未配置价格表时 `estimated_cost_micros=0`。
- **macOS / Linux 真实网络**：L2 仅在 Windows 本机；CI 三平台只跑离线 gate + native build。
- **非 Windows release 产物**：macOS arm64/x86_64、Linux x86_64 归档由 `.github/workflows/release.yml` 定义覆盖，本会话未触发 CI release run；仅 Windows x86_64 实跑构建 + SHA256SUMS 校验 + 干净环境 verify（[m2-release-build.md](m2-release-build.md)）。
- **真实 provider 下的 `--max-cost`**：pricing loader → exit 5 由 L0 端到端覆盖；未在真实 provider + 真实价格表下实测。
- **敏感扫描漏报率**：发送前扫描是确定性启发式（PEM/token 形态/高熵代理，非 Shannon），false-negative rate 未验证；L2 只证明真实仓库会触发告警且不泄露命中值。

## 5. 已知偏差 / 技术债

1. **全部页面失败时 CLI 退出码为 8**（内部错误），而非规格化的 provider 失败 7 / 预算 5；L2 在「1 页仓库 + `--max-tokens 500` 全部失败」路径实测 exit 8 且不写 report。部分成功 + 预算上限的 exit 5 已由 task-7/task-14 L0 端到端覆盖；本偏差待裁决。
2. **`update` 仍把 `compare` 的 `SpiError` 当 fatal**：ICR 裁决不升 `api:spi` v3，缓解项「compare 失败降级为全量分析」未实施；当前行为仍在 `src/app/usecases/update.mbt` 注释中明确，列为 M3 剩余偏差。
3. **`--force` / `--max-pages` / scope glob**：`--force` 对 update 的人工修改覆盖已生效，但 generate 路径仍仅接受不生效（forward compatibility）；`--max-pages` 与 `project.max_pages` 仅解析未生效（代码内明确告警）；`--scope packages:<list>` 只接受显式包列表，不展开 glob。
4. **`--source-links remote`**：无可信 commit/remote-base 时确定性 exit 2，不伪造远端链接。
5. **`--out` / `--index-dir`** 须为 workspace 相对且 portable 路径；绝对路径或含 `..` 在发布前被拒（exit 2）。
6. **恢复状态观察依赖跨包线格式**：api 通过 `@local.Journal` 的线格式观察恢复状态（跨包约定而非编译期契约，已有 18 个故障注入点交叉校验）；platform 改格式需同步。
7. **根包名恰为 `overview` 时**与根 page id 规范化结果存在冲突边界，未处理。
8. **`mw search` 不接受远程 URL**：只能检索本地 clone（L2 以本地 clone 为证据，产品规格示例即本地用法）。
9. **单一 `--token-env`** 同时用于远程 git 与模型 provider（L2 发现的真实限制）；建议后续加 `--source-token-env`。
10. **确定性占位**：`report.json` 的 `generated_at` 为 `1970-01-01T00:00:00Z`、远程 source 的 commit/snapshot provenance 可能为 null/空；`page.done` 事件 payload 的 page id 为空字符串（cosmetic）。不宣称真实时间戳/commit 溯源。
11. **`state.mbt` 一条过时注释**：`generate_workspace_state` 的文档注释仍写「deps 为空」，但 task-5 起实现已为成功页写入真实 deps（L2 的 AC-2 已实测含 deps；AC-1 时点产物无 deps）。属源码侧注释待清理，不影响 state 语义。
12. **`--timeout-ms` 使用注意**：默认请求超时仍为 30 s，真实生成常需 20–90 s/页，真实链路需显式增大（L2 用 `--timeout-ms 180000`）。

## 6. 证据与复现

| 证据 | 位置 |
|---|---|
| M2 第一批次（前置批次）逐任务记录 | [m2-batch1-delivery.md](m2-batch1-delivery.md) |
| L2 真实链路验收（Ark + 公开/私有 GitHub，含 3 个热修） | [m2-l2-evidence.md](m2-l2-evidence.md) |
| L3 真实 judge / 断言支持度校准 | [m2-l3-evidence.md](m2-l3-evidence.md) |
| AC-8 发布构建与干净环境安装验证 | [m2-release-build.md](m2-release-build.md) |
| ICR 裁决：GitAccess 取消 | [icr-gitaccess-cancel.md](icr-gitaccess-cancel.md) |
| 裁决：embedding/hybrid 推迟 v0.2 | [m3-embedding-decision.md](m3-embedding-decision.md) |

复现门禁（隔离 TEMP，避免共享临时目录与 `_build` 锁冲突）：

```powershell
$env:TEMP = (Resolve-Path _build/tmp-docs).Path
$env:TMP  = $env:TEMP
moon fmt --check
moon check --deny-warn
moon test           # 期望：Total tests: 1509, passed: 1509, failed: 0
moon run scripts/gate.mbtx
git status --porcelain   # 期望为空
```

L2/L3 需真实密钥与用户显式授权，只在本地手动执行，绝不进入 CI；报告/日志只保留脱敏信息。

## 7. 建议下一步

1. **真实故障实测**（需用户授权）：真实进程 kill（staged/committed/done 各阶段）、断电持久性、真实磁盘写满、跨进程/跨机锁冲突；把 §4 的确定性注入证据转实测。
2. **私有远程 + 模型双凭据**：新增 `--source-token-env`（与 `--token-env` 语义拆分），实测一次调用完成「私有远程 clone + 远程模型生成」。
3. **L3 真实页面质量**：让 eval 接受外部页面输入 + 固定 judge 样本/预算协议，产出 MoonWiki 真实页面的质量分与断言支持度（当前只有校准夹具证据）。
4. **偏差收口**：全部页面失败退出码裁决；`--force`（generate）/`--max-pages`/scope glob 生效；`update` 中 compare 失败降级为全量分析（ICR 缓解项 1）。
5. **v0.2 前置**：按 [m3-embedding-decision.md](m3-embedding-decision.md) §3 的 5 条清单评估 embedding/hybrid。
