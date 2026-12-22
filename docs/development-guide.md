# MoonWiki 开发指南

面向本仓库的日常开发与评审。开始前先读 [AGENTS.md](../AGENTS.md)（速读入口）与项目技能 `moonwiki-dev`（唯一副本 `.trae/skills/moonwiki-dev/SKILL.md`）。本文把原先开发方案中仍然有效的**协作方式、门禁与工程坑位**固化下来；方案中的迁移历史与平台机制调研已删除（可在 Git 历史中查阅）。

## 1. 环境与仓库结构

- 工具链：MoonBit `0.1.20261207` 或更新；`preferred_target = native`。
- 目录与依赖区（详细职责见 [system-architecture.md](system-architecture.md) §4）：

| 路径 | 职责 | 硬约束 |
|---|---|---|
| `src/core/**` | 纯领域：model、inventory、graph、plan、retrieval、context、document（含 generator/块契约）、facts（PageFacts/确定性编译器/槽位/缓存键）、change、reporting | 不 import `app/api/cli/platform`；不访问 fs/网络/时钟/环境变量；同输入同输出；公共 API 必须有文档注释 |
| `src/app/**` | usecases 编排 + runner（DAG/预算/取消/事件/发布事务/重试） | 只依赖 `core` 与 API 注入的 SPI；不 import 具体 `platform` 或 `cli`；provider 不自重试 |
| `src/platform/**` | local（fs/http/lock/journal/事务）、git、model_*、embedding 适配器等 | 只实现 `api:spi` 声明的 SPI；不含业务规则；不 import `app/cli`；私有 transport seam 不进公共 `.mbti` |
| `src/api/**` | `spi`（4 类可替换 SPI + Recording/Replay 假实现）、`session`（公共入口与唯一默认组装根） | `api:spi@v2` 冻结；`api:session@v2` 只允许 additive |
| `src/cli/**` | 参数、退出码、NDJSON、产物物化（库包，不产出二进制） | 只调用 `api`，不含业务规则；领域错误→退出码映射只存在于 CLI |
| `src/mw/**` | 唯一产品可执行入口，安装/构建产物名为 `mw` | 仅调用 `cli.run_main`；main package 不得被其他包 import |
| `src/eval/**` | 离线评测二进制 | 产品二进制不得依赖它 |
| `scripts/*.mbtx` | `gate.mbtx` 唯一门禁、`audit_deps.mbtx` 依赖方向审计、`release.mbtx` 发布构建 | 自动化逻辑集中在 `.mbtx` 脚本 |
| `benchmarks/` | 离线微基准（`moon bench`） | 不进入产品依赖闭包 |
| `docs/` | 长期文档（见 [docs/README.md](README.md)） | 不放交付记录/任务书/临时计划 |

- 依赖区规则由 `moon run scripts/audit_deps.mbtx` 机械校验（包数与违规数以实际输出为准）；详细允许关系见 [README.md](../README.md) 架构一览。

## 2. 开发红线（摘要）

完整表述见 `system-architecture.md` §9/§13 与项目技能；下面是最容易踩的几条：

- **信任域**：仓库内 `.moonwiki.toml` 不得提供 `base_url` / `api_key_env` / proxy / CA / pricing；模型 provider/base_url/token 变量名/输出上限只能来自用户级可信配置（五个 `model.*` 键：provider/model/base_url/token_env/max_output_tokens）或显式 CLI 参数，代理/CA 由显式 CLI 参数提供。凭据不得进入 URL、argv、日志、缓存键或报告。
- **引用白名单**：模型只能返回 `evidence_id`，由系统映射真实路径/行号并写前校验；模型不得直接制造路径、行号、HTML、`javascript:` 链接或受限 Mermaid 指令。页面 frontmatter 与来源链接由系统注入。
- **预算**：任何模型/embedding 尝试前 `BudgetLedger.reserve(worst_case)`，结束 `settle(actual)`；每次尝试独立预留/结算；取消或异常释放未用预留。
- **正确性依据**：增量更新以 manifest/fingerprint 为唯一正确性依据，不用 git diff/commit 替代；state/marker 必须在所有产物写完并校验之后最后提交。
- **确定性**：`plan_hash`、`generation_fingerprint`、canonical JSON、报告哈希不得包含时间戳、run ID、事件顺序或估算费用。
- **开发期禁网**：不调用真实模型 API 或外部网络；只用 L0/L1 离线测试与 Recording/Replay 假实现；真实 provider 验证需用户显式授权并设预算上限。

## 3. 开发组织（任务与评审）

- **一任务一包 / 写域隔离**：任务写域先声明（DSH 会话用任务板 `team_task_*` 的 `write_scopes`，其他会话在任务说明中明确列出路径/包），一个任务通常只改一个包，不得越界；`moon.mod` 与共享接口面保持单写者。
- **契约先行**：下游消费上游冻结契约（`.mbti` + L0 契约测试）；契约不符置 `blocked`，不得自行修改上游契约。
- **门禁是唯一裁判**：提交与 CI 的检查单点是 `moon run scripts/gate.mbtx`（内部已含依赖审计自测与 L4 基准）；不自建检查脚本、不重复手跑检查代替门禁；CI 仅额外做 native build 验证。
- **作者与评审分离**：评审者独立产出 `review.md`，只报告问题、不改源码；评审清单见 `moonwiki-dev` 技能「交叉评审清单」与 `system-architecture.md` §13。
- **任务记录不落 `docs/`**：进展与结果写在任务板/提交信息/评审意见中；长期有效的状态变化更新 [project-status.md](project-status.md)，设计变化更新 [wiki-generation-design.md](wiki-generation-design.md)。

## 4. 门禁与验证命令

唯一门禁（依次执行：版本同步 → `fmt --check` → `check --deny-warn` → `test` → 依赖审计 → 依赖审计自测 → L4 离线基准阈值 → 可选覆盖率棘轮）：

```bash
moon run scripts/gate.mbtx                  # 可加 --json 输出单行摘要
moon run scripts/gate.mbtx --coverage-max 1000   # 可选：uncovered 上限棘轮
```

单独运行各项：

```bash
moon fmt                                   # 先格式化；判据是下一行
moon fmt --check                           # 必须项目级、不带路径参数
moon check --deny-warn                     # 警告即错误
moon test                                  # 全仓离线测试（通过数见 project-status §1）
moon test --target native
moon run scripts/audit_deps.mbtx           # 依赖方向审计（含 --self-test 夹具自测）
moon run src/eval --mode bench             # L4 离线基准阈值（已接入 gate）
moon run src/eval -- --mode generator-ab    # 离线假 A/B/C + 缓存复用 + 槽位消融（回归守卫随 moon test 入 gate）
moon run src/eval -- --mode deterministic-shadow --fixture <repo-path>  # 确定性编译器影子摘要
moon run src/eval -- --mode perf --fixture <repo-path>                   # 零模型阶段 profiler
moon bench -p benchmarks --release         # 性能微基准
```

- 版本同步：`moon.mod` 的 `version` 与 `src/cli/commands.mbt` 的 `CLI_VERSION` 必须一致（`scripts/gate.mbtx` 首先检查）。
- 依赖审计自测：`moon run scripts/audit_deps.mbtx --self-test` 已在 gate 内执行，用于验证审计规则夹具；CI 不再重复该步骤。

- **Windows 必须设隔离 TEMP**（避免 `_build` 锁与 WER 干扰；推荐独立外部目录，例如 PowerShell）：

```powershell
$env:TEMP = Join-Path $env:LOCALAPPDATA "Temp/mw-gate"
$env:TMP = $env:TEMP
New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
```

  把 TEMP 放在仓库 `_build` 内可能受 TGitCache 干扰真实 git 测试（尤其在共享工作区/杀毒扫描开启时）；独立外部目录更稳妥。

- 不要并发运行多个 `moon` 构建/测试（`_build` 有文件锁）。
- `moon fmt --check` 不要带包路径：scoped `moon fmt <pkg>` 的行宽判定与项目级不同，会漏过收口门禁。
- 覆盖率棘轮仅在传 `--coverage-max N` 时启用（uncovered 绝对上限）；门禁未传时显示 SKIP，不据此宣称覆盖率数值。

## 5. 测试规范

- 分层：**L0** 纯函数/契约测试（core）、**L1** 离线集成（Fake/Recording/Replay，Session/CLI）、**L2** 真实 provider/网络（需授权）、**L3** 质量评测（rubric/支持度）、**L4** 故障与安全矩阵。
- 开发期只写/运行 L0/L1 测试；新行为必须有回归测试，修 bug 先补失败用例。
- **不得删测试、放宽断言或改夹具期望来“变绿”**；若规格/契约确有变更，必须显式记录理由并在评审中确认。
- PageJson 页面受真实页面契约约束：测试夹具需提供满足字数（小作用域按可用源数缩放）、必需章节顺序与逐章下限、Architecture/Flow/Module 至少 1 张带证据图、5 个不同来源（或小作用域豁免）的响应；占位超限/逐章过短会被 `contract_placeholder_ratio` / `contract_section_too_short` 阻断，旧 `contract_placeholder_sections` warning 保留；相关夹具调整必须保持原有断言强度。
- 默认发布协议为 PageJson，渲染后引用审计（`citation_missing` / `citation_line_missing` / `citation_mismatch` / `citation_id_leaked`）在生成门禁与 `mw validate`（默认与 `--strict`）均执行；ADR-010 离线验收夹具在 `scripts/testdata/citation_acceptance/`，旧 Markdown 夹具已迁移为 PageJson 或“拒绝/扣留”断言（PageJson 适配器仅存在于 `*_test.mbt`）。
- 生成器、缓存与离线评测（ADR-033 Phase 0–5、ADR-035）：`--generator llm|hybrid|deterministic`（默认 `llm`，`--generator llm` kill switch）；hybrid/deterministic 必须共用同一 PageIr/模板/渲染/引用审计/契约/发布门禁且不新增块类型/字段；测试需覆盖三模式 CLI/预检/非法值、槽位解析/回退/最多 1 次削减槽位重试/自动降级（≥4 页且 ≥5000 bps 写 warning）、模型失败/预算耗尽/unknown 记账/敏感值不泄露、确定性编译缓存（完整内容键、严格记录、损坏 warning miss、`--no-cache` 同时关闭两套缓存）、hybrid 页面级模型缓存复用、非 llm report `generation`/`pages[].slot_fallback` 与 state `generator`/`slot_schema_version`（llm 字节/hash 不变、旧 state 兼容）；ADR-035 兼容矩阵 `src/cli/generator_compat_test.mbt`（默认/显式 llm 字节一致、旧 state additive 缺省、三模式互切、旧协议 token `--force` 门、人工修改保护、dry-run/validate/--strict/--scope changed/--no-cache）须保持通过；`moon run src/eval --mode generator-ab` 离线假 A/B/C + 槽位消融（合成字符/4 token 代理，非真实模型）；A/B 必须固定同一配置（含 `repository.exclude`）并记录 `validate` 退出码口径，未实测不写倍率/数字；ADR-035 预注册协议在真实评测前不得改阈值/样本；已获用户确认并执行 36 样本预注册真实评测（35 条 `adr035_*` ledger + 1 条无 report 失败；关键门槛失败/未验证，裁决不切换默认 `llm`；不得复用本次失败样本宣称通过，后续需新 ADR/重新预注册）；槽位级缓存/增量槽位复用未启用（`--scope changed` 依赖映射限制）。**注意**：真实 CLI 在省略 `--model/--provider` 时会自动加载本机用户级可信配置 `~/.moonwiki/config.toml` 并可能发起模型调用；离线 CLI 验证只用 `--generator deterministic` 或无模型 Fake/Recording 接缝，禁止在未授权预算下运行 `hybrid`/`llm` CLI。
- 输出预算与恢复（ADR-022）：`max_output_tokens` 由页面契约/语言/结构开销派生，未知 provider 能力（0）不是 2048 硬上限，可信用户配置 `model.max_output_tokens` 声明真实上限；`FinishReason::Length` 与非法/引用/硬校验失败按每页最多 3 个自适应回合做升级/compact/定向修正，仍失败才扣留并保留 `validation_items`；测试需覆盖预算、能力、恢复上界、账本 per-attempt 与失败回退。真实 provider 复跑记录 `truncated-output`/400/恢复率（见 project-status §5/§6）。
- 真实模型运行记录（每次授权运行）：用 `moon run scripts/record_model_run.mbtx -- <run-dir> --label <label> [metadata flags] --append benchmarks/real_model_runs.jsonl` 从 run 产物（report.json/state.json/run.stdout.ndjson/IR/validation 日志）生成并追加 `benchmarks/real_model_runs.jsonl`；字段定义见 `benchmarks/real_model_runs.schema.json`（token/预算、阶段与逐页耗时、重试/扣留、校验/质量、配置/来源等），不记录凭据、既有行只追加不覆盖；schema v1 token 为 run 级（`token_scope=run_total`）；schema v2（ADR-028）由 `model.attempt.start`/`model.attempt` 事件归因到 `attempts[]` 与 `pages[].token_usage`（含缓存命中/失败 attempt 与 compact_min_chars），旧 v1 记录保持可读；供后续预算/性能优化任务参考。
- 编辑规划（ADR-023，opt-in `--planning llm`）：模型只选系统候选 `unit_id`（不可给路径/HTML/身份/优先级），严格 JSON 校验/规范化后由 `plan_with_editorial` 确定性展开，保留薄/角色/深度/信号/拆页/收缩/other-modules index 与可见性 100%；最多 1 次规划调用（无自适应修复），候选≤60、响应≤64KiB/决策≤128；规划调用先 reserve/settle 并计入 usage/预算，失败/截断/无效/预算不足回退确定性并告警，仅取消中止；dry-run/无模型不调用；`.moonwiki/plan.json` 仅按结构键+模型+prompt 版本复用，损坏告警忽略；默认 deterministic 模式报告/状态/字节必须保持不变。测试覆盖 L0 候选/结构键/响应校验/环与非法合并/展开可见性/plan 文件解析，L1 接受/失败回退/截断/dry-run/复用/结构变化重规划/令牌与报告 summary/确定性，CLI `--planning`/`--replan`/plan.json 写入与无变化更新 0 调用；真实模型规划质量/服从性/成本 `unverified`。
- 信任/完整性分级（ADR-022）：硬门禁（引用/证据审计、链接、Mermaid、frontmatter、结构/占位空壳）逐页扣留；字数/逐章/来源数/图表数与源码占比默认仅警告并发布，`--strict-quality`（generate/update）或 `validate --strict` 才阻断；迁移旧“契约全阻断/源码占比默认 exit 6”断言时须引用 ADR-022 并保留严格模式回归。
- 契约对齐、语言与受限恢复（ADR-024）：块字段表由 `core:document` 单一真源同时驱动严格解析器与提示词字段指南，whitebox 测试锁住与 `PAGE_IR_SCHEMA`/解析器一致；`parse_json_recovering` 仅把精确非空合法 `paragraph.evidence_ids` 规范化为 `claim(fact)` 并记 `schema-normalized` warning，其他未知字段仍拒绝；`--lang` 进入 style constraint/必要章节标题（非 zh 用英文 canonical 别名，其他标签安全化）；`malformed-json` 诊断只允许固定类别 + 白名单 schema 字段名，定向修复指令引用该诊断；预算系数/阈值不改（P3A）。测试覆盖字段表与 schema/parser 一致、规范化边界/幂等、语言安全化、诊断内容无关与端到端修复；不得通过放宽严格解析或删除既有断言来使夹具通过。
- 清单上限与证据过滤（ADR-025）：`core:inventory` 的 `max_files`/`max_total_bytes` 对全部上报文件在过滤前生效；`max_file_bytes`（默认 2 MiB）是读取上限，只约束分类后 `eligible` 文件，跳过/排除的超限文件不得导致整仓失败；`.github/.dsh/.trae/.qoder` 归为 tooling 并在证据路径跳过（`is_skipped_evidence_path`/`is_skipped_segment`）；本仓库根 `.moonwiki.toml` 用 `repository.exclude = [".qoder/**"]` 排除 IDE 生成的 repowiki 产物（只能收窄信任域）。测试覆盖：仓库级 caps 仍覆盖跳过大文件、eligible 超限确定性报错、`.qoder` 工具目录/证据跳过与自跑镜像策略；改写旧断言须引用 ADR-025。
- L4 离线基准 `moon run src/eval --mode bench` 的输出必须逐字节确定，阈值（契约/引用/行号/rubric/支持度/占位）已接入 gate，不得伪造不可测指标。
- 期望失败走 `Result`/`error`，不用 `abort`/`panic` 表示预期失败；公共 `.mbti` 与关键行为变更要更新契约测试。
- 无法实测的结论一律标注 `unverified`，不宣称质量/成本/延迟数字。

## 6. 提交与协作纪律

- 用具体文件提交，禁用 `git add -A` 与历史改写（rebase/amend/reset 他人提交）：

```bash
git add <明确文件...> && git commit --only -- <明确文件...>
git show --name-only --format="" HEAD     # 复核写域
```

- 提交前工作树应干净；`gate.mbtx` 对脏工作树只给 WARN，不视为通过依据。
- 交付前跑 `moon run scripts/gate.mbtx`（Windows 先设隔离 TEMP）。
- 需要联网的发布动作（`moon publish`、GitHub Release、真实 provider 调用）必须逐项获得用户授权，凭据只经进程环境变量注入。
- **基线文档（受控变更，ADR-021）**：`docs/product-spec.md` v1.11 与 `docs/system-architecture.md` v2.11 是现行受控基线；规范级变更须先形成 ADR 并记录到 [decisions.md](decisions.md)，在同一变更中递增版本、同步条款，并按需更新 `wiki-generation-design.md` / `project-status.md` 与门禁/工作流文档；`docs/moonwiki-application.md` 保持历史申报不随实现修改。状态、证据、已知限制与 `unverified` 只维护在 `project-status.md`。ADR-033 Phase 0–5 已离线实现（默认 `llm`/协议/state/发布/并发状态不变，真实模型收益/默认切换 `unverified`），ADR-034 同步落地状态并收敛文档（原 `docs/temp/` 已并入长期文档并删除）；ADR-035 已执行预注册真实评测（36 样本，关键门槛失败/未验证）并裁决不切换（默认仍 `llm`；未改变基线条款/版本；兼容矩阵测试随 `moon test` 进入 gate）。

## 7. Windows / 运行时工程坑位

- 同步 provider/HTTP/模型缓存桥**不得在 `async` 上下文调用**：单进程单 event loop，嵌套会触发 Windows fail-fast `0xc0000409`。相关测试只能在普通 `test`/`fn` 中运行；in-process loopback 不能与同步桥共存，adapter 测试用包内私有 transport seam 注入 fake。
- MoonBit 字符串：含中文/非 BMP 字符的字符串用切片拼接，**不要**用 `String::at(...).to_string()`（会输出十进制码点文本）；渲染、审计、报告与 bench 输出必须确定性（不含时间戳/run ID/顺序/估算费用）。
- Windows 上测试进程 fail-fast 可能弹 WER 框卡住门禁；可选（可逆）设置 `HKCU\Software\Microsoft\Windows\Windows Error Reporting\DontShowUI=1`，调试完删除该键恢复默认。
- CI 安装使用官方 `cli.moonbitlang.com` 脚本；Windows runner 已预装 MoonBit 时必须跳过安装，否则替换 `~/.moon/bin` 会被拒绝。
- POSIX release 归档必须对暂存文件 `chmod +x`（`copy_file` 不保留可执行位），否则发布自检报 `cannot run .../mw`。
- 产品可执行入口只有 `src/mw`（`moon run --target native src/mw -- ...`、`moon build src/mw`）；`src/cli` 是库包，避免 main package 互相 import 的包结构 warning。release 脚本构建 `src/mw` 并归档为 `mw`/`mw.exe`。`src/eval` 仍是独立 main package（其 `_test.mbt` 黑盒测试会触发另一条同类 warning，尚未处理）。

## 8. 文档维护

- 只把长期有效内容写进 `docs/`（职责见 [docs/README.md](README.md)）；过程记录留在提交信息/PR/任务板。
- 改代码影响行为时同步更新 `wiki-generation-design.md` 与 `project-status.md`；门禁/工作流变化同步 `AGENTS.md`、`development-guide.md`、`README.md` 与 `SKILL.md`；不复制第二份清单。
- 新增/删除文档后修复 `README.md`、`AGENTS.md`、`.trae/skills/moonwiki-dev/SKILL.md` 及代码注释中的引用。
- 项目技能唯一副本为 `.trae/skills/moonwiki-dev/SKILL.md`（不要在其他路径维护副本）；技能内容与 `docs/project-status.md` 的 §5/§6 边界保持一致。
