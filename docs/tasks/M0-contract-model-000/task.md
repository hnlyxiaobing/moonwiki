---
task_id: M0-contract-model-000
title: 冻结 core:model@v1 快照与证据值对象
phase: M0
zone: core
package: src/core/model
subagent: moonbit-core-dev
size: M
status: drafted
paths_write:
  - src/core/model/**
  - target/m0-w0-spikes/**
  - docs/tasks/M0-contract-model-000/task.md
  - docs/tasks/M0-contract-model-000/checklist.md
  - docs/tasks/M0-contract-model-000/report.md
paths_read:
  - moon.mod
  - scripts/**
  - docs/system-architecture.md
  - docs/parallel-development-plan.md
  - docs/product-spec.md
  - docs/tasks/M0-infra-audit-000/report.md
depends_on:
  - M0-infra-audit-000
requires: infra:toolchain@v1
provides: core:model@v1
---

## 1 目标与背景

在 `src/core/model` 冻结 `core:model@v1` 的最小跨包值对象契约，为 inventory、graph、retrieval、document 等后续包提供统一的快照、文件和证据表达。对应架构 §4.1、§4.2、§5.1、§8.4、§13。

冻结依据不是任务书中的示意文字，而是实际编译生成的 `src/core/model/*.generated.mbti`、同包 L0 契约测试和可离线构造的最小假实现。契约合并后，下游任务只能消费；任何删除、改义或安全默认值放宽必须走 ICR 和新的串行契约版本。

## 2 职责边界

- 做：
  1. 核对 `M0-infra-audit-000` 已合并，`moon.mod` 与 `scripts/audit_deps.mbtx` 可用，且报告中的 A2 为 PASS；不满足则立即 BLOCKED。
  2. 创建 `src/core/model/moon.pkg`，仅声明必要的标准库依赖，不 import `app`、`api`、`cli`、`platform` 或 `eval`。
  3. 冻结 `RepoPath`：表达 Git 风格仓库相对路径，内部比较区分大小写并保留原始大小写。构造/解析时拒绝空路径、绝对路径、盘符/UNC、`..` 与 `.` 段、反斜杠、NUL 和空段；Windows 保留名、目标文件系统冲突和 Unicode 规范化冲突留给 inventory/写出层做第二道检查。
  4. 冻结 `SourceKind`，v1 仅含 `Git` 与 `LocalDirectory`；非 Git 本地目录不得伪造 commit。
  5. 冻结 `FileKind`（`Source`、`Documentation`、`Config`、`Manifest`、`Test`、`Other`）与 `Sensitivity`（`Unknown`、`Normal`、`Sensitive`）。这些枚举只表达架构已有分类，不包含路径信任升级或脱敏行为。
  6. 按架构 §5.1 冻结 `Snapshot`、`FileEntry`、`Evidence` 的字段语义：
     - `Snapshot`：`snapshot_id`、`commit?`、`source_kind`、`subdir`、`inventory_policy_hash`、`manifest_hash`、`entries`。
     - `FileEntry`：`path`、`size`、`language`、`kind`、`content_hash`、`eligible`、`skip_reason?`、`sensitivity`。
     - `Evidence`：`evidence_id`、`path`、`start_line`、`end_line`、`content_hash`、`excerpt_hash`。
  7. 提供受校验的公开构造器和只读访问方式。公开表示不得允许调用方绕过不变量直接构造非法值，也不得暴露可原地篡改已校验快照的公共可变数组。
  8. `Snapshot` 构造必须保证条目按路径字典序稳定排列、路径按区分大小写语义唯一；`LocalDirectory` 的 `commit` 必须为 `None`。根目录的 `subdir` 规范化为空串，非空 `subdir` 必须是合法 `RepoPath`。`snapshot_id`、策略 hash 和 manifest hash 不得为空。不得从当前时间、随机数或环境生成 ID/hash。
  9. `FileEntry` 的大小不得为负，`content_hash` 不得为空；`eligible=false` 必须有非空 `skip_reason`，避免静默排除。`eligible=true` 不得同时携带跳过原因。
  10. `Evidence` 行号为 1-based 闭区间，拒绝 0、负数及 `end_line < start_line`；`evidence_id`、路径和哈希字段不得为空。
  11. 提供 `Snapshot`/证据关联校验：证据路径必须存在于该快照，对应 `FileEntry` 必须 `eligible=true`，且证据 `content_hash` 必须匹配该条目。页面内 `evidence_id` 去重由 context/document 负责，本包不伪造全局唯一性。
  12. 以公开确定性构造器和固定内存样例作为最小假实现；样例不得读文件、网络、环境变量或时钟，下游 L0 测试无需真实仓库即可构造合法值。
  13. 为所有公开类型和函数编写文档注释；为所有公开函数提供黑盒 L0 测试。预期失败使用 `Result[T, ModelError]` 表达，错误可比较、可诊断。
- 不做：
  - 不计算 SHA-256、manifest hash 或 snapshot ID，不实现 canonical JSON；本任务只保存并校验上游提供的身份字段。
  - 不实现 Git/FS 读取、符号链接处理、敏感信息扫描、include/exclude 或平台写出冲突检查。
  - 不实现 PagePlan/PageSpec、PageIR、Mermaid、Report、BudgetLedger、Session 或 SPI。后续确需把这些类型加入 core/model 时，必须另走 additive 串行契约任务。
  - 不修改根 `moon.mod`、审计脚本、CI、其他包、`.trae/**` 或 `INDEX.md`。

## 3 输入与依赖

- 上游：`M0-infra-audit-000` 提供的 `infra:toolchain@v1`，包括固定工具链、根 `moon.mod` 和可执行的依赖审计。
- 权威字段来源：架构 §5.1；安全路径边界参考 §5.1、§9.2、§9.3；排除原因要求参考产品规格 §5.6 和架构 §8.2。
- 本任务没有外部模块或真实仓库依赖；只允许使用标准库和本包源码。
- 精确 MoonBit 类型名、构造器参数和可见性以最终 `.mbti` 为准，但不得削弱 §2 的字段语义和不变量。
- 如发现 `infra:toolchain@v1` 不存在、审计不可复现或字段语义无法在不越界的情况下表达，停止扩展实现并走 ICR，不得猜测或自行修改上游契约。

## 4 交付物

1. `src/core/model/moon.pkg`。
2. 按职责拆分的 `.mbt` 源码：路径与支持枚举、快照/文件、证据与错误/样例；不得堆积成无边界的大文件。
3. 同包黑盒 `*_test.mbt`，覆盖所有公开函数和下述不变量。
4. 由 `moon check` 生成并纳入版本控制的 `src/core/model/*.generated.mbti`；禁止手工编辑或留白冒充冻结接口。
5. `checklist.md`、`report.md`，逐项对应 §2、§5 并记录实际命令、退出码、测试数量和偏差。
6. 本任务 `task.md` 仅允许在 §7 追加执行记录；不得由执行者修改 frontmatter 或 §1–§6。

## 5 验收标准（必须全部是可执行命令或可核对产物）

1. 上游核对：`moon.mod`、`scripts/audit_deps.mbtx` 和 infra 报告存在，A2=PASS；证据写入 `report.md`。
2. `moon fmt` 后执行 `moon fmt --check`，零错误，且无白名单外格式化改动。
3. `moon check` 零错误，生成的 `.mbti` 非空、已审阅并包含全部冻结类型和公开构造函数。
4. `moon test src/core/model -v` 全部通过；报告记录实际测试数，0 个测试视为失败。
5. `moon test` 全项目通过；任何既有失败不得归因给“无关”而不记录。
6. `moon run scripts/audit_deps.mbtx --root .` 零退出；本包 import 不含 `app`/根 `api`/`cli`/`platform`/`eval`。
7. `moon build --target native` 零错误，证明本包可由发行目标编译；不据此宣称三平台已验证。
8. L0 路径夹具至少覆盖：普通相对路径、大小写不同路径、空路径、`../x`、`./x`、绝对 POSIX 路径、Windows 盘符、UNC、反斜杠、重复分隔符和 NUL；非法输入返回 `Err` 而非 panic。
9. L0 快照夹具至少覆盖：乱序输入得到稳定顺序、重复路径拒绝、大小写不同路径不被误判重复、负文件大小或空 content hash 拒绝、非 eligible 无原因拒绝、本地目录伪 commit 拒绝、非法 subdir 和空身份/hash 字段拒绝。
10. L0 证据夹具至少覆盖：最小合法行号、起始行 0、反向区间、空 evidence ID、不存在路径、ineligible 文件、content hash 不匹配和合法跨行证据。
11. 最小假实现测试证明：不访问 IO 即可重复构造等价值；固定样例不含时间戳、随机 ID、环境读取或网络。
12. `.mbti` 快照检查：由工具生成后 `git diff -- src/core/model/` 仅包含预期新增公共接口；不得出现手工修改生成文件的痕迹。
13. `git diff --name-only` 对照 `paths_write` 无越界；`report.md` 与 `checklist.md` 完整，无未披露 TODO、占位、skip 或 unverified 结论。

## 6 禁止事项

- 禁止 import 上层区或直接访问文件系统、网络、环境变量、时钟和随机源；测试同样不得访问真实外部资源。
- 禁止让模型文本、README 或仓库内容参与构造可信路径、hash 或 ID；本包不接受任何隐式信任升级。
- 禁止用 git diff/commit 取代 manifest/fingerprint 的语义；本任务不实现也不声称实现增量判定。
- 禁止新增公共 FS/Process/HTTP/Clock/Rng Port、全局可变单例或通用插件接口。
- 禁止以 `panic`、`abort`、空实现、`...` 或跳过测试处理预期失败。
- 禁止把定位有效性描述为断言语义支持度；本任务只证明结构不变量。
- 禁止调用真实模型/embedding API，禁止修改 `moon.mod`、其他任务文件和 `INDEX.md`，禁止自行合并。

## 7 执行记录（子 Agent 填写）

- 开始时间：2026-12-09
- 实际执行目录 / worktree：`D:\MoonBit\moonwiki`，主工作树（非独立 worktree），分支 `task/M0-contract-model-000`（从 main `5737d3b` 切出）
- 上游契约核对：`M0-infra-audit-000` 已合并，其 report.md §3 明确 `A2 = PASS`；`moon.mod`、`scripts/audit_deps.mbtx` 存在；工具链 `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d`。未发现契约缺陷，未触发 ICR。
- 关键决策：枚举 `SourceKind`/`FileKind`/`Sensitivity` 用 `pub(all)`（供下游/测试构造）；值对象保持 `pub` 只读、仅经 `make`/`parse` 构造以强制不变量；`RepoPath::compare` 自实现逐 code unit 字典序（本工具链 `String::compare` 为长度优先）；struct 字面量用 `Type::{ }`；无 `?`/`!` 传播操作符，用显式 match；断言用 prelude `assert_true`。详见 report.md §4。
- `.mbti` 核对：`src/core/model/pkg.generated.mbti` 由 `moon check` 生成，非空，含全部冻结类型与公开构造器；私有辅助函数未导出；未手工编辑。详见 report.md §3。
- 偏差说明：无功能性偏差。`_build/` 未被 `.gitignore` 覆盖，通过仅暂存白名单文件解决；`moon.mod` 行尾符差异已还原，提交不含其改动；不据此宣称三平台已验证。详见 report.md §6。
- G1 自检结果：`moon fmt`/`moon fmt --check` 退出 0；`moon check` 退出 0；`moon test src/core/model -v` 与 `moon test` 全项目退出 0（49 passed / 0 failed）；`moon run scripts/audit_deps.mbtx --root .` 退出 0（`packages=1 violations=0`）；`moon build --target native` 退出 0。详见 checklist.md / report.md §5。
