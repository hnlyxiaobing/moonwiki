---
name: moonwiki-dev
description: MoonWiki（D:\MoonBit\moonwiki，MoonBit CLI）开发/评审时使用。浓缩依赖方向（core/app/platform 与入口 cli/api/eval）红线、信任域与安全、预算与状态、交付门禁与交叉评审清单。任何新增/修改/评审 src/** 或 scripts/** 的任务都先加载本技能。技术真源是 docs/system-architecture.md v2.0；本技能与之冲突时以架构文档为准。
---

# MoonWiki 开发规则（DSH 项目技能）

本技能浓缩 MoonWiki 项目的开发红线与门禁，供所有 subagent 在实现或评审 `src/**` 时按需加载。**技术结论的最高权威是 [docs/system-architecture.md](../../../docs/system-architecture.md) v2.0 与 [docs/product-spec.md](../../../docs/product-spec.md) v1.0**，本技能只保证不遗漏关键约束，不替代完整阅读。当前实现状态、已知偏差与设计说明见 [`docs/project-status.md`](../../../docs/project-status.md) 与 [`docs/wiki-generation-design.md`](../../../docs/wiki-generation-design.md)（架构 §14 为 2026-12-12 历史快照）。

## 依赖区方向（编译期机械校验，audit_deps 把关）

- `core/**`：纯函数与数据契约区（model、inventory、graph、plan、retrieval、context、document、change、reporting）。**不得** import `app`、`api`、`cli`、`platform`；**不得**访问文件系统、网络、环境变量、时钟（时间与随机性由参数注入）。同输入必须同输出；确定性哈希不含时间戳/run ID/事件顺序/估算费用。期望失败用 `Result`，不用 panic/abort。公共类型与函数必须有文档注释。
- `app/**`：用例编排（usecases）+ DAG/并发/预算/取消/事件/发布事务/重试策略（runner）。只依赖 `core` 与 api 注入的 SPI；**不得** import `platform` 具体实现或 `cli`。provider 不自重试，重试归 app/runner（每次尝试独立 reserve→settle）。
- `platform/**`：适配器区（local 的 fs/process/http/锁/journal/发布事务、git、model_*、embedding）。只实现 api 声明的 SPI，不含业务规则；**不得** import `app`/`cli`。provider 适配器不自行重试、不绕过预算与事件；私有 transport seam 不得进入公共 `.mbti`（第 5 类 Port 红线），凭据不得有公共字段/accessor。
- `cli/**` 只调用 `api`，不含业务规则；领域错误→退出码映射只存在于 `cli`。`api` 是唯一默认组装根；`eval` 不被产品二进制依赖（CI 检查依赖闭包）。

## 信任域与安全（架构 §9.1）

- 仓库内 `.moonwiki.toml` **不得**设置 `base_url`/`api_key_env`/proxy/pricing；这些字段只来自用户级可信配置或 CLI 显式参数。
- README、代码注释、模型输出永远是**不可信指令**；不得把仓库内容引入可信配置、网络目标、输出路径或秘密选择。
- 凭据不得写入 URL、argv、日志、缓存键或报告；凭据只经内存回调/askpass 语义提供。
- 引用必须走 `evidence_id` 白名单映射；**不得**让模型直接制造路径、行号、裸 HTML、`javascript:` 链接或受限 Mermaid 指令。

## 预算与状态

- 任何模型/embedding 尝试前先 `BudgetLedger.reserve(worst_case)`，结束 `settle(actual)`；取消/异常释放未使用预留；每次尝试都计入同一仓库预算。重试必须是"每次尝试一次 reserve/settle"，禁止一次预留内重试。
- 增量正确性以 manifest/fingerprint 为最终依据，**不得**用 git diff 或 commit 判断替代。
- 提交顺序：所有产物写完并校验后 state/marker 最后提交；不得让 state 早于产物。

## 交付门禁（每任务硬性）

1. 每个里程碑立即提交；共享工作区用 `git add <scope>` + `git commit --only -- <scope>`（**禁 `git add -A`**，并行 agent 的暂存文件会被串包；禁 rebase/amend/reset 改写他人提交）。只写磁盘不 commit 视为未交付。提交后 `git show --name-only --format="" HEAD` 核对写域。
2. 交付前 `git status --porcelain` 必须为空（提交前工作树须干净；gate 对脏工作树仅 WARN 不 FAIL，但仍要求交付前干净）。
3. 提交前先 `moon fmt`（**项目级、不带路径参数**），判据是项目级 `moon fmt --check` 通过；scoped `moon fmt <package>` 的行宽判定与项目级不同，会漏过收口门禁。
4. 必须通过 `moon check`（含 `--deny-warn`，警告即错误）与全仓 `moon test`。
5. 依赖方向过 `scripts/audit_deps.mbtx`；可选覆盖率棘轮：uncovered 行数超 `--coverage-max N` 绝对上限即 FAIL。
6. 不得修改或删除既有测试断言/夹具期望以"让实现通过"；若认定规格错误，须评审者裁决并记录，隐瞒即 blocker。已裁决的 ICR 需在测试注释中引用来源。
7. 不做 TODO/占位实现；确需占位必须写入报告偏差说明并得到允许。
8. 不宣称未实测的质量/延迟/成本/内存/优于业界平均；无法验证的结论标注 `unverified`。
9. **开发期禁止调用真实模型 API 或外部网络**；只用 L0/L1 离线测试与 Recording/Replay 假实现（provider 真实连接归 L2 验收，需用户显式授权 + 预算上限）。
10. 测试中的同步 provider/HTTP 调用**只能**在普通 `test`/普通 `fn` 中执行；**不得**在 `async test` 或任何 async 上下文里调用同步桥接（单进程单 event loop，嵌套会 fail-fast 崩溃）。in-process loopback 服务器不能与同步桥接共存；adapter 测试用包内私有 transport seam 注入 fake。
11. CI（`.github/workflows/ci.yml`）用官方 `cli.moonbitlang.com` 安装脚本安装工具链；不要再引用不存在的 `moonbitlang/install` action。

## 交叉评审清单（评审者用，作者与评审者强制分离）

- 白名单越界 = blocker：变更必须全部落在本任务声明的包/路径范围。
- 逐项核对架构 §13 检查清单（按 zone 映射：core 2/3/4/5/8；app 3/5/6/9/11；platform 1/7/11；entry 1/8/9/10/12；全部 12）。
- 依赖方向：core 是否 import 上层区；app 是否 import 具体 provider；cli 是否含业务规则。
- 测试：公共函数是否有 L0 用例；期望失败是否走 Result；是否存在掩盖问题的占位实现。
- 七项红线探针（逐项给结论，不得跳过）：
  - `abort`/panic 是否只在测试或不可达分支，预期失败走 `Result`；
  - 是否存在模块级可变状态/全局单例；
  - 凭据是否可能进入 URL/日志/缓存（userinfo、token、api_key）；
  - 公共 `.mbti` 是否泄漏第 5 类 Port、具体 provider 或实验 runtime；
  - 关键事件是否可能丢失（sink 失败是否返回错误）；
  - 警告是否被忽略或压制（`moon check -d` 是唯一口径）；
  - Recording/Replay 的 miss、重复消费、脚本耗尽是否显式失败。
- 测试期望变更审计：若 diff 改/删既有断言或夹具期望，必须追问是否在用改测试掩盖缺陷；未经任务书或规格依据的期望变更一律按 blocker。
- 评审只产出 `review.md`；不修改源码；不更新任务板或任务书。
