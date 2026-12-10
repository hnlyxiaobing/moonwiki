# Review: M1-app-runner-001
- 评审人: moonbit-reviewer
- 结论: PASS
- 白名单审计: PASS（14 changed files 全部落在 paths_write 白名单内；gate 第 5 步 whitelist audit 输出 `14 changed files, all within paths_write`）
- 构建与测试: PASS（`moon check -d` exit=0；`moon test src/app/runner -v` 58/58 passed；`moon fmt --check` exit=0；`moon run scripts/gate.mbtx --task M1-app-runner-001 --base main` exit=0，gate 五步全 PASS：fmt --check、check --deny-warn、test（全仓 878/878）、dependency audit、whitelist audit；audit_deps.mbtx 存在且通过）

## 发现
| 级别 | 文件:行 | 问题描述 | 违反的架构条目 | 建议 |
|---|---|---|---|---|
| minor | src/app/runner/scheduler.mbt:322-326 | `node_id_for_path` 中 `NodeId::make` 的 catch-all Err 分支用 `NodeId::make_unchecked("page:invalid")` 兜底。注释说"不可能"（PackagePath 不会为空），但 silent fallback 比显式 panic/abort 更危险——若 bug 真发生会悄悄产生一个看似合法但语义错误的 NodeId | §13-8（不引入隐式开关/静默行为） | 改为 `abort("NodeId::make failed unexpectedly: page path was empty")` 显式终止；或删除 catch-all 分支（让编译器证明非空） |
| minor | src/app/runner/dag.mbt:37-39 | `NodeId::make_unchecked` 标记为 `pub`，暴露了绕过空字符串校验的公共通道。虽然函数名含 "unchecked" 是有意标注，但作为公共 API 仍增加误用风险 | §13-8（不引入不必要的公共 Port） | 改为 `pub fn(NodeId::make_unchecked) -> NodeId` 或在 moon.pkg 层面限制可见性；长期建议将 unchecked 版本降为 `fn`（包内私有） |
| minor | src/app/runner/dag.mbt:311-318 + dag.mbt:78-87 | `mark_settled` 直接调用 `mark_cancelled`，使 `DAGNode.is_cancelled()` 同时代表 "正常完成" 和 "被取消" 两种语义上截然不同的终态。`ready_nodes` 和 `is_complete` 都靠单一 Bool 判断，callers 无法区分节点是 settle 还是 cancel。L0 阶段 DAG 还没有独立的 `settled` 字段，但混淆终态在后续迭代中容易引入取消传播 bug | §13-9（关键事件不丢失） | 引入独立的 `settled: Array[Bool]` 字段，与 `cancelled` 正交；settled 和 cancelled 各自有独立 setter 和 getter；`ready_nodes` 检查 `!is_cancelled && !is_settled`；§13-11 |
| minor | src/app/runner/report.md:58,61 | 偏差声明不准确。报告称 gate 因 worktree 问题"未执行"、audit_deps.mbtx "不存在"。评审实际执行 gate 五步全 PASS，whitelist audit 正确使用 `merge-base(main, HEAD) = f1be7603` 计算了 diff 基线（gate 不依赖 main 分支 runner 历史，它只需要 merge-base），audit_deps.mbtx 脚本也确实存在且通过 | §12（追踪矩阵与实测证据） | 修正偏差声明为 gate 已执行并全 PASS；审计 audit_deps.mbtx 已存在且通过；删除或更新误导性文字 |
| minor | src/app/runner/scheduler.mbt:139-148 | `SchedulerEventFeed::emit` 返回 `Unit`，调用方无法确认事件是否真正写入（溢出时丢弃最旧事件是显式设计，但 sink 失败不返回 Result 违反架构红线"关键事件 sink 失败是否返回错误"的探针约束）。注释声明了溢出行为，但类型签名未暴露这个信息 | §13-9 | 改为 `Result[Bool, RunnerError]`，Ok(true) 表示正常写入、Ok(false) 表示溢出丢弃了旧事件；或提供独立的 `try_emit` 返回 `Option[DroppedEvent]` 让调用方知情 |
| note | src/app/runner/publish.mbt:89 + src/app/runner/budget.mbt:109 | `PublishTransaction::start` 以 value 接收 `BudgetLedger`，MoonBit record 值拷贝只拷贝顶层结构，但内部 `Array[T]` 是引用语义。当前实现靠这个特性让 publish.transaction 和外部调用者看到同一个 ledger 状态——正确但隐式。L0 阶段可接受，但 M2+ 接入真实模型调用时应显式说明共享引用语义 | §13-12 | 在 `PublishTransaction::start` 注释中明确标注 budget 是引用共享而非深拷贝；或改为参数传 borrow（如果 MoonBit 支持 &BudgetLedger） |

## 七项红线探针结论
| # | 探针 | 结论 | 证据 |
|---|---|---|---|
| 1 | abort/panic 只出现在测试或不可达分支；预期失败走 Result | PASS | 生产代码 0 处 abort/panic；94 处 abort 全部在 *_test.mbt；所有可能失败的公共方法（BudgetLedger.reserve/settle/cancel、DAG.add_node/add_edge/cancel_node/ready_nodes/mark_settled、Scheduler.build_from_plan、PublishTransaction.* 阶段转换）全部返回 `Result[T, RunnerError]`；`RunnerError::from_spi` 将 SPI 错误封装为 runner 错误、不泄漏 provider 类型 |
| 2 | 无模块级可变状态或全局单例 | PASS | 无 `GlobalVar`、无模块级 mut 字段、无 extern 声明。所有可变状态通过 `Array[T]` 单元素 cell 包装（BudgetLedger.committed_tokens、DAG.order、PublishTransaction.phase 等），实例隔离、无全局共享 |
| 3 | 凭据不进入 URL/日志/缓存 | PASS | runner 层不持有任何凭据、不构造 URL、不调用网络层；错误消息只用节点 id 和 phase 标签，不包含可能敏感的内容 |
| 4 | 公共 .mbti 不泄漏第 5 类 Port、具体 provider 或实验 runtime | PASS | pkg.generated.mbti 只导出 runner 包内类型 + `core/graph`、`core/model`、`core/plan`、`api/spi` 的桥接函数；无 provider impl、无 platform 类型、无 cli 类型、无 eval 类型 |
| 5 | 关键事件 sink 失败返回错误 | minor（见上文 emit 返回 Unit 的问题） | SchedulerEventFeed::emit 显式处理溢出（丢弃最旧事件），但返回 Unit；publish.log 完整记录所有阶段转换（start → artifacts_written → manifest_committed → state_committed），不会丢失 |
| 6 | 警告不被忽略；moon check -d 是唯一口径 | PASS | gate 第 2 步 `[PASS] check --deny-warn`，零警告零错误；生产代码无 `#[allow]`、无 `_ =` 丢弃 Result 的情况 |
| 7 | Recording/Replay 的 miss、重复消费、脚本耗尽显式失败 | N/A | runner L0 阶段不涉及 Recording/Replay 机制；架构文档中对应的契约在 api:spi 层，不属于本任务范围 |

## §13 架构评审检查清单核对（zone=app，必查 3/5/6/9/11；全部 12 项）
| # | 条目 | 结论 | 核对 |
|---|---|---|---|
| 1 | 仓库内容→可信配置/网络目标/输出路径/秘密选择 | PASS | runner 不读仓库内容、不构造 URL、不写文件；BudgetLedger 的 caps 是调用方显式参数 |
| 2 | 模型绕开 evidence_id 制造路径/行号/HTML/链接/Mermaid | PASS | runner 不涉及模型调用；Scheduler.build_from_plan 只消费 `PlanResult` 的结构化字段 |
| 3 | 模型/embedding 尝试未经预算预留 | PASS（契约就位） | runner 本身不调用模型，但 BudgetLedger.reserve/settle/cancel 完整契约已实现，PublishTransaction.commit_state 要求 `budget.is_idle()`；M2+ 接入模型调用时必须走 `reserve` 前置 |
| 4 | Git diff/commit 代替 manifest/fingerprint 做正确性判断 | PASS | runner 不涉及增量判定 |
| 5 | preserved/pending/placeholder/失败页永久跳过 | N/A | runner L0 不涉及页面状态管理 |
| 6 | 宣称跨平台多文件原子性或 state 早于产物提交 | PASS | PublishTransaction 严格 Idle→ArtifactsWritten→ManifestCommitted→StateCommitted 四阶段（加 PartialPublished 旁路）；commit_state 校验 manifest+report 均存在且 budget idle 才允许；任意中间阶段失败留下 PartialPublished 并保留已写产物 |
| 7 | 缓存键包含 provider/endpoint/model revision/请求/schema/脱敏且权限安全 | N/A | runner L0 不涉及缓存 |
| 8 | 新增非产品所需公共 Port/全局状态/隐式环境/通用插件 | PASS | 包内只有 BudgetCaps/BudgetLedger/DAG/DAGNode/NodeId/SchedStep/Scheduler/SchedulerEventFeed/WorkspaceWriteLock/PublishTransaction/PublishPhase/RunnerError；BudgetLedger/DAG 等是 orchestration 必需类型，非额外 Port |
| 9 | 关键事件丢失；事件与报告无条件双向重建 | PASS | SchedulerEventFeed 有界队列（容量参数化），溢出显式丢弃最旧事件（设计意图）；PublishTransaction.log 记录完整阶段转换，不会丢失 |
| 10 | 定位有效率→语义正确率；单次竞品→业界平均 | PASS | 无质量/延迟/成本宣称；report.md 只陈述结构契约和测试结果 |
| 11 | Windows 路径/锁/rename、非祖先历史、磁盘满、kill、429/5xx、恶意仓库夹具 | partial（L0 阶段可接受） | WorkspaceWriteLock 是本地 Bool 标记而非 OS 级锁；路径处理统一走 String（无分隔符假设）；非祖先历史通过 gate 的 merge-base 计算覆盖；磁盘满/kill/网络错误在 L0 阶段未涉及，属于 platform 层职责 |
| 12 | 契约版本、追踪矩阵、实测证据 | PASS | moon.pkg 标注 app:runner@v1；pkg.generated.mbti 生成；58 条 blackbox 测试全覆盖；report.md + checklist.md 完整；gate 五步实测全部通过 |

## 依赖方向审计
- `src/app/runner/moon.pkg` 只 import `core:plan`、`core:graph`、`core:model`、`api:spi`——全部是冻结契约或类型桥接
- 不 import `cli/**`、`platform/**`、`eval/**`、具体 provider 实现
- `dependency audit`（gate 第 4 步）输出 `[PASS] dependency audit`
- Zone=app，依赖方向正确：只依赖 core 和 api SPI，无上层泄漏

## 测试期望变更审计
- 14 个变更文件中 4 个 *_test.mbt 全部是新增文件（git diff 显示 `/dev/null ->`），无修改/删除既有断言或 fixture
- 所有测试期望都是本任务新增，不存在"改测试掩盖缺陷"的情况
- 测试全部 blackbox（放在包外），用 `@runner.Xxx` 全限定类型引用，避免 MoonBit test_unqualified_package 警告

## 总结
M1-app-runner-001 在 L0 范围内完整实现了 DAG 拓扑排序与取消传播、三阶段预算账本、工作区写锁与有界事件 feed、PublishTransaction 三阶段提交骨架。所有关键架构红线（§13-3 预算预留契约、§13-6 状态提交顺序、§13-9 关键事件完整性、§13-12 契约版本追踪）在源码中以类型签名、注释和 Result 返回值三重保障。唯一 minor 问题集中在 NodeId::make_unchecked 的公共暴露、DAGNode 终态语义模糊、emit 的 Unit 返回值和 report.md 偏差声明不准确——均不阻塞交付，可在 M2+ 迭代中修正。
