# Runner 与 Plan 协作

<cite>
**本文引用的文件**   
- [dag.mbt](file://src/app/runner/dag.mbt)
- [scheduler.mbt](file://src/app/runner/scheduler.mbt)
- [budget.mbt](file://src/app/runner/budget.mbt)
- [lib.mbt](file://src/app/runner/lib.mbt)
- [plan.mbt](file://src/core/plan/plan.mbt)
- [types.mbt](file://src/core/plan/types.mbt)
- [pages.mbt](file://src/core/plan/pages.mbt)
- [priority.mbt](file://src/core/plan/priority.mbt)
- [budget_plan.mbt](file://src/core/plan/budget.mbt)
- [generate.mbt](file://src/app/usecases/generate.mbt)
- [update.mbt](file://src/app/usecases/update.mbt)
- [run_control.mbt](file://src/api/session/run_control.mbt)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考量](#性能考量)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录](#附录)

## 简介
本文聚焦 Runner 与 Plan 的协作机制，系统性说明 DAG 调度器如何解析 PagePlan 中的页面依赖关系、构建执行图并管理任务调度；解释 Runner 如何依据 PageSpec 的优先级、预算约束和依赖关系决定执行顺序；描述计划变更时的重新调度机制（部分失败恢复与增量更新）；并给出任务状态跟踪、进度上报、取消传播和资源管理的实现细节。文末提供从计划生成到任务执行的完整时序图，以及异常情况下的回退策略，同时说明 Runner 与 BudgetLedger、RunControl 等组件的协作模式。

## 项目结构
Runner 与 Plan 的协作横跨 core:plan、app:runner、app:usecases 与 api:session 四个层次：
- core:plan 负责将包图与快照转化为 PlanResult（包含 PagePlan 列表），确定优先级、估算 token 与成本，并按预算单调收缩。
- app:runner 提供 Scheduler/DAG/BudgetLedger 等原语，将 PlanResult 转换为可执行的 DAG，并在驱动循环中按就绪节点推进任务。
- app:usecases 的 generate/update 门面编排端到端流程，持有 RunControl（进度与取消），在写锁保护下构建 Scheduler，驱动 DAG，调用模型，结算预算，最后提交发布事务。
- api:session 的 RunControl 为每次运行注入进度接收器与取消令牌，贯穿整个生命周期。

```mermaid
graph TB
subgraph "计划层 core:plan"
PLAN["plan.plan<br/>输入: PlanInput<br/>输出: PlanResult"]
TYPES["PagePlan / PlanResult / BudgetLimit"]
PAGES["effective_page_cap<br/>PAGE_COUNT_HARD_CAP"]
PRI["compute_depths / classify_node"]
BUDGET_PLAN["estimate_tokens / estimate_cost_cents"]
end
subgraph "调度层 app:runner"
SCHED["Scheduler<br/>build_from_plan / refresh"]
DAG["DAG<br/>add_node / add_edge / ready_nodes / cancel_all"]
LEDGER["BudgetLedger<br/>reserve / settle / cancel"]
end
subgraph "用例层 app:usecases"
GEN["generate<br/>冷启动流水线"]
UPD["update<br/>增量更新"]
end
subgraph "会话层 api:session"
RC["RunControl<br/>progress + cancel"]
end
PLAN --> TYPES
PLAN --> PAGES
PLAN --> PRI
PLAN --> BUDGET_PLAN
GEN --> PLAN
GEN --> SCHED
GEN --> LEDGER
GEN --> RC
UPD --> PLAN
UPD --> SCHED
UPD --> LEDGER
UPD --> RC
SCHED --> DAG
SCHED --> TYPES
```

**图表来源** 
- [plan.mbt:1-214](file://src/core/plan/plan.mbt#L1-L214)
- [types.mbt:1-363](file://src/core/plan/types.mbt#L1-L363)
- [pages.mbt:1-111](file://src/core/plan/pages.mbt#L1-L111)
- [priority.mbt:1-198](file://src/core/plan/priority.mbt#L1-L198)
- [budget_plan.mbt:1-78](file://src/core/plan/budget.mbt#L1-L78)
- [scheduler.mbt:1-339](file://src/app/runner/scheduler.mbt#L1-L339)
- [dag.mbt:1-403](file://src/app/runner/dag.mbt#L1-L403)
- [budget.mbt:1-321](file://src/app/runner/budget.mbt#L1-L321)
- [generate.mbt:1-800](file://src/app/usecases/generate.mbt#L1-L800)
- [update.mbt:1-800](file://src/app/usecases/update.mbt#L1-L800)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

**章节来源**
- [plan.mbt:1-214](file://src/core/plan/plan.mbt#L1-L214)
- [scheduler.mbt:1-339](file://src/app/runner/scheduler.mbt#L1-L339)
- [dag.mbt:1-403](file://src/app/runner/dag.mbt#L1-L403)
- [budget.mbt:1-321](file://src/app/runner/budget.mbt#L1-L321)
- [generate.mbt:1-800](file://src/app/usecases/generate.mbt#L1-L800)
- [update.mbt:1-800](file://src/app/usecases/update.mbt#L1-L800)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

## 核心组件
- 计划与类型
  - PlanInput/PlanResult/PagePlan/BudgetLimit：定义计划输入、结果、候选页与硬预算上限。
  - effective_page_cap/PAGE_COUNT_HARD_CAP：自动或显式页面上限，强制不超过 30 页。
  - compute_depths/classify_node：基于种子（Architecture/Entry）BFS 深度与入度，分类 PageKind 并赋予静态优先级。
  - estimate_tokens/estimate_cost_cents：根据包根字节数与 PageKind 乘数估算 token 与成本。
- 调度与图
  - Scheduler：封装 WorkspaceWriteLock、DAG、步骤列表与事件通道；build_from_plan 将 PlanResult 转为 DAG 节点与边；refresh 返回就绪节点集合。
  - DAG：确定性有向无环图，支持 add_node/add_edge、ready_nodes、cancel_node/cancel_all、mark_settled；拓扑排序使用 Kahn 算法，按 node id 稳定排序。
- 预算账本
  - BudgetLedger：按 reserve/settle/cancel 三态管理已结算与待结算的 token 与成本；is_idle 仅检查 pending_count==0（ICR 裁决）。
- 用例编排
  - generate/update：在写锁保护下构建 Scheduler，驱动 DAG，逐页 reserve -> 模型调用 -> settle/cancel，处理取消、预算耗尽、输出门控与失败回退，最终进入发布事务并提交状态。
- 运行控制
  - RunControl：携带 per-run 的 progress sink 与 cancel token，贯穿整个运行生命周期。

**章节来源**
- [types.mbt:1-363](file://src/core/plan/types.mbt#L1-L363)
- [pages.mbt:1-111](file://src/core/plan/pages.mbt#L1-L111)
- [priority.mbt:1-198](file://src/core/plan/priority.mbt#L1-L198)
- [budget_plan.mbt:1-78](file://src/core/plan/budget.mbt#L1-L78)
- [scheduler.mbt:1-339](file://src/app/runner/scheduler.mbt#L1-L339)
- [dag.mbt:1-403](file://src/app/runner/dag.mbt#L1-L403)
- [budget.mbt:1-321](file://src/app/runner/budget.mbt#L1-L321)
- [generate.mbt:1-800](file://src/app/usecases/generate.mbt#L1-L800)
- [update.mbt:1-800](file://src/app/usecases/update.mbt#L1-L800)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

## 架构总览
下图展示从计划生成到任务执行的端到端协作：用例层构造 PlanInput 并调用 plan.plan 得到 PlanResult；随后在写锁保护下由 Scheduler.build_from_plan 构建 DAG；驱动循环中按 ready_nodes 选择节点，结合 BudgetLedger.reserve 进行预算预留，调用模型后 settle/cancel，并通过 mark_settled 推进图完成。

```mermaid
sequenceDiagram
participant UC as "用例(generate/update)"
participant PLAN as "core : plan.plan"
participant SCHED as "app : runner.Scheduler"
participant D as "app : runner.DAG"
participant LED as "app : runner.BudgetLedger"
participant PROV as "SPI.ModelProvider"
UC->>PLAN : "PlanInput(snapshot, graph, scope, budget, model_name)"
PLAN-->>UC : "PlanResult(pages, included_count, totals)"
UC->>SCHED : "make(run_id, feed_capacity)"
UC->>SCHED : "lock().acquire()"
UC->>SCHED : "build_from_plan(PlanResult)"
SCHED->>D : "add_node / add_edge(root-last fan-in)"
loop "直到DAG完成或取消"
UC->>D : "ready_nodes()"
alt "存在就绪节点"
UC->>LED : "reserve(worst_case tokens, cost)"
UC->>PROV : "complete(ModelRequest)"
alt "成功"
UC->>LED : "settle(actual tokens, cost)"
UC->>D : "mark_settled(node_id)"
UC->>UC : "emit_progress(page.done)"
else "错误/取消/预算耗尽"
UC->>LED : "cancel(reserve_id)"
UC->>D : "cancel_node(node_id) 或 cancel_all()"
UC->>UC : "记录警告/占位失败页"
end
else "无就绪节点"
Note over UC,D : "剩余节点被失败/取消的前驱阻塞，进入部分完成分支"
end
end
UC->>SCHED : "lock().release()"
```

**图表来源** 
- [plan.mbt:1-214](file://src/core/plan/plan.mbt#L1-L214)
- [scheduler.mbt:240-305](file://src/app/runner/scheduler.mbt#L240-L305)
- [dag.mbt:163-319](file://src/app/runner/dag.mbt#L163-L319)
- [budget.mbt:200-321](file://src/app/runner/budget.mbt#L200-L321)
- [generate.mbt:167-356](file://src/app/usecases/generate.mbt#L167-L356)
- [update.mbt:181-369](file://src/app/usecases/update.mbt#L181-L369)

## 详细组件分析

### 计划生成与 PagePlan 语义
- 计划管线：空图/空快照快速返回 Full；应用 ScopePolicy；识别 Architecture/Entry 种子并计算 BFS 深度；对 in-scope/out-of-scope 分别构建 PagePlan；按 kind.priority_rank → depth → path 稳定排序；按 BudgetLimit 单调收缩；汇总 totals 并产出 PlanOutcome。
- 优先级与深度：PageKind 映射到静态优先级；compute_depths 以种子为起点 BFS，不可达节点赋最大深度以保证最后考虑；classify_node 依次判定 Architecture/Entry/CorePackage/DependencyPackage/ReferencedPackage。
- 预算与上限：effective_page_cap 将 auto/explicit 值钳制到 PAGE_COUNT_HARD_CAP=30；estimate_tokens 按 bytes_in_root / bytes_per_token × kind.multiplier 向上取整；estimate_cost_cents 按每千 token 价格向上取整到分。

```mermaid
flowchart TD
Start(["开始: PlanInput"]) --> Guard{"图为空或快照为空?"}
Guard --> |是| EmptyPlan["返回 Full 空计划"]
Guard --> |否| Scope["应用 ScopePolicy"]
Scope --> Seeds["识别 Architecture/Entry 种子"]
Seeds --> Depth["BFS 计算深度"]
Depth --> BuildPages["构建 in/out-scope PagePlan"]
BuildPages --> Sort["按 priority → depth → path 稳定排序"]
Sort --> Shrink["按 BudgetLimit 单调收缩"]
Shrink --> Sum["汇总 total_tokens / total_cost_cents / included_count"]
Sum --> Outcome{"是否触发收缩?"}
Outcome --> |否| Full["PlanOutcome.Full"]
Outcome --> |是| Partial["PlanOutcome.Partial(reason)"]
```

**图表来源** 
- [plan.mbt:1-214](file://src/core/plan/plan.mbt#L1-L214)
- [priority.mbt:1-198](file://src/core/plan/priority.mbt#L1-L198)
- [pages.mbt:1-111](file://src/core/plan/pages.mbt#L1-L111)
- [budget_plan.mbt:1-78](file://src/core/plan/budget.mbt#L1-L78)

**章节来源**
- [plan.mbt:1-214](file://src/core/plan/plan.mbt#L1-L214)
- [types.mbt:1-363](file://src/core/plan/types.mbt#L1-L363)
- [pages.mbt:1-111](file://src/core/plan/pages.mbt#L1-L111)
- [priority.mbt:1-198](file://src/core/plan/priority.mbt#L1-L198)
- [budget_plan.mbt:1-78](file://src/core/plan/budget.mbt#L1-L78)

### DAG 调度器与执行图构建
- 节点与边：build_from_plan 遍历 PlanResult.pages()，仅对 included=true 的页创建 DAGNode，并以 package_root 作为 payload；若存在 workspace root，则添加 root→所有非 root 的边，确保 root 页最后执行（总结其他页）。
- 就绪判断：ready_nodes 遍历拓扑序，仅当节点未取消且所有前驱已“settled”或“cancelled”时加入就绪集；拓扑序在每次结构变更后通过 Kahn 算法重算，按 node id 升序打破平局。
- 取消传播：cancel_node 沿 successors 栈式传播标记后代；cancel_all 用于 run-level 取消；mark_settled 将已完成节点视为“不再阻塞”。

```mermaid
classDiagram
class NodeId {
+id() : String
}
class DAGNode {
+id() : NodeId
+payload() : String
+is_cancelled() : Bool
+mark_cancelled() : Unit
}
class DAG {
+add_node(node) : Result[Unit, RunnerError]
+add_edge(from, to) : Result[Unit, RunnerError]
+ready_nodes() : Array[NodeId]
+cancel_node(id) : Result[Unit, RunnerError]
+cancel_all() : Unit
+mark_settled(id) : Result[Unit, RunnerError]
+is_complete() : Bool
}
NodeId <.. DAGNode : "标识"
DAGNode <.. DAG : "集合"
```

**图表来源** 
- [dag.mbt:1-403](file://src/app/runner/dag.mbt#L1-L403)

**章节来源**
- [scheduler.mbt:240-305](file://src/app/runner/scheduler.mbt#L240-L305)
- [dag.mbt:163-319](file://src/app/runner/dag.mbt#L163-L319)

### Runner 驱动循环：优先级、预算与依赖的执行顺序
- 执行顺序：由 DAG.ready_nodes 保证依赖优先；同层内按拓扑序（node id 升序）；root 页因 fan-in 边而最后执行。
- 预算约束：每页在模型调用前 reserve(worst_case)，成功后 settle(actual)，错误或取消时 cancel(reserve_id)。BudgetLedger.is_idle 仅检查 pending_count==0（ICR 裁决），因此已结算花费不阻止状态提交。
- 取消传播：外部取消信号触发 scheduler.dag().cancel_all()，后续 ready 为空即退出循环，形成部分完成。
- 失败回退：预算耗尽、提供者错误、输出门控失败均 cancel_node 当前页及其子树，记录警告与占位失败页，继续推进其他就绪节点。

```mermaid
flowchart TD
A["获取就绪节点"] --> B{"是否存在就绪节点?"}
B --> |否| C["退出循环(部分完成)"]
B --> |是| D["reserve(worst_case)"]
D --> E["调用模型 complete"]
E --> F{"成功?"}
F --> |是| G["settle(actual)"]
G --> H["mark_settled(node_id)"]
H --> I["emit_progress(page.done)"]
F --> |否| J{"原因"}
J --> |取消| K["cancel_all() 并退出"]
J --> |预算耗尽| L["cancel_node(node_id)<br/>记录警告/失败页"]
J --> |提供者错误| M["cancel_node(node_id)<br/>记录警告/失败页"]
J --> |输出门控| N["cancel_node(node_id)<br/>记录警告/失败页"]
```

**图表来源** 
- [generate.mbt:200-356](file://src/app/usecases/generate.mbt#L200-L356)
- [update.mbt:207-369](file://src/app/usecases/update.mbt#L207-L369)
- [budget.mbt:200-321](file://src/app/runner/budget.mbt#L200-L321)
- [dag.mbt:220-319](file://src/app/runner/dag.mbt#L220-L319)

**章节来源**
- [generate.mbt:200-356](file://src/app/usecases/generate.mbt#L200-L356)
- [update.mbt:207-369](file://src/app/usecases/update.mbt#L207-L369)
- [budget.mbt:200-321](file://src/app/runner/budget.mbt#L200-L321)
- [dag.mbt:220-319](file://src/app/runner/dag.mbt#L220-L319)

### 计划变更的重新调度：部分失败恢复与增量更新
- 部分失败恢复：当某页失败或被取消，其子树被 cancel_node；其余就绪节点继续执行；若无就绪节点但 DAG 未完成，视为部分完成，进入报告与发布阶段（可能 partial）。
- 增量更新：update 先 compute_changes 得到 invalidated page-id 集合；构建 DAG 后，不在 invalidated 集合中的页直接 mark_settled 并计入 carried_forward；仅在 invalidated 集合内的页执行 reserve -> complete -> settle/cancel 流程。

```mermaid
sequenceDiagram
participant U as "update"
participant CH as "core : change.compute_changes"
participant S as "Scheduler"
participant D as "DAG"
participant L as "BudgetLedger"
U->>CH : "previous_snapshot, snapshot, graph, previous_pages"
CH-->>U : "ChangeReport(invalidations)"
U->>S : "build_from_plan(plan_result)"
loop "驱动循环"
U->>D : "ready_nodes()"
alt "节点不在 invalidated"
U->>D : "mark_settled(node_id)"
U->>U : "carried_forward++"
else "节点在 invalidated"
U->>L : "reserve(worst_case)"
U->>U : "complete(ModelRequest)"
alt "成功"
U->>L : "settle(actual)"
U->>D : "mark_settled(node_id)"
else "失败/取消"
U->>L : "cancel(reserve_id)"
U->>D : "cancel_node(node_id)"
end
end
end
```

**图表来源** 
- [update.mbt:95-369](file://src/app/usecases/update.mbt#L95-L369)
- [scheduler.mbt:240-305](file://src/app/runner/scheduler.mbt#L240-L305)
- [dag.mbt:220-319](file://src/app/runner/dag.mbt#L220-L319)
- [budget.mbt:200-321](file://src/app/runner/budget.mbt#L200-L321)

**章节来源**
- [update.mbt:95-369](file://src/app/usecases/update.mbt#L95-L369)
- [scheduler.mbt:240-305](file://src/app/runner/scheduler.mbt#L240-L305)
- [dag.mbt:220-319](file://src/app/runner/dag.mbt#L220-L319)
- [budget.mbt:200-321](file://src/app/runner/budget.mbt#L200-L321)

### 任务状态跟踪、进度上报、取消传播与资源管理
- 状态跟踪：DAG 节点通过 cancelled/marked settled 表示“不再阻塞”；Scheduler.refresh 暴露 ready_nodes；is_complete 用于终止条件。
- 进度上报：用例在 page.done 处 emit_progress，携带 run_id、seq、canonical_page_id；SchedulerEventFeed 为有界事件缓冲，溢出丢弃最旧事件。
- 取消传播：外部取消触发 cancel_all；DAG.cancel_node 幂等传播至所有后代；预算取消释放 pending 预留。
- 资源管理：WorkspaceWriteLock 保证单工作区一次活跃发布；BudgetLedger.reserve/settle/cancel 严格配对，commit_state 前检查 pending_count==0。

**章节来源**
- [scheduler.mbt:96-156](file://src/app/runner/scheduler.mbt#L96-L156)
- [scheduler.mbt:240-305](file://src/app/runner/scheduler.mbt#L240-L305)
- [dag.mbt:220-319](file://src/app/runner/dag.mbt#L220-L319)
- [budget.mbt:102-183](file://src/app/runner/budget.mbt#L102-L183)
- [generate.mbt:337-356](file://src/app/usecases/generate.mbt#L337-L356)
- [update.mbt:353-369](file://src/app/usecases/update.mbt#L353-L369)

### Runner 与 BudgetLedger、RunControl 的协作模式
- BudgetLedger：每页 reserve(worst_case) -> 模型调用 -> settle(actual) 或 cancel(reserve_id)；is_idle 仅检查 pending_count==0（ICR 裁决），允许已结算花费的运行继续提交状态。
- RunControl：per-run 的 progress sink 与 cancel token；用例在关键阶段 emit_progress，并在循环入口检查 cancel.is_cancelled() 以触发 cancel_all 并退出。

**章节来源**
- [budget.mbt:102-183](file://src/app/runner/budget.mbt#L102-L183)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)
- [generate.mbt:200-356](file://src/app/usecases/generate.mbt#L200-L356)
- [update.mbt:207-369](file://src/app/usecases/update.mbt#L207-L369)

## 依赖关系分析
- core:plan 依赖 core:model、core:graph 提供的 Snapshot 与 PackageGraph；app:runner 消费 @plan.PlanResult/@plan.PagePlan/@plan.BudgetLimit；app:usecases 组合 plan、runner、spi、context、reporting；api:session 提供 RunControl 给 usecases。
- 耦合点：Scheduler.build_from_plan 依赖 PlanResult 的 pages 与 included 字段；DAG.add_edge 方向约定 from depends on to；BudgetLedger.reserve 校验 caps 与重复 id；用例在写锁保护下构建 Scheduler。

```mermaid
graph LR
MODEL["@model.Snapshot"] --> PLAN["plan.plan"]
GRAPH["@graph.PackageGraph"] --> PLAN
PLAN --> SCHED["Scheduler.build_from_plan"]
SCHED --> DAG["DAG"]
SCHED --> TYPES["@plan.*"]
USECASES["generate/update"] --> PLAN
USECASES --> SCHED
USECASES --> LEDGER["BudgetLedger"]
USECASES --> RC["RunControl"]
RC --> USECASES
```

**图表来源** 
- [plan.mbt:1-214](file://src/core/plan/plan.mbt#L1-L214)
- [scheduler.mbt:240-305](file://src/app/runner/scheduler.mbt#L240-L305)
- [generate.mbt:167-356](file://src/app/usecases/generate.mbt#L167-L356)
- [update.mbt:181-369](file://src/app/usecases/update.mbt#L181-L369)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

**章节来源**
- [plan.mbt:1-214](file://src/core/plan/plan.mbt#L1-L214)
- [scheduler.mbt:240-305](file://src/app/runner/scheduler.mbt#L240-L305)
- [generate.mbt:167-356](file://src/app/usecases/generate.mbt#L167-L356)
- [update.mbt:181-369](file://src/app/usecases/update.mbt#L181-L369)
- [run_control.mbt:1-31](file://src/api/session/run_control.mbt#L1-L31)

## 性能考量
- 拓扑排序与就绪查询：Kahn 算法在每次结构变更后重算拓扑序；ready_nodes 为 O(n) 遍历，适合 runner 规模（<500）。
- 事件缓冲：SchedulerEventFeed 容量固定，溢出时 shift_drop_oldest 丢弃最旧事件，避免内存增长。
- 预算计算：estimate_tokens/estimate_cost_cents 为线性扫描 entries，O(N)；is_idle 仅检查 reserves.length()==0，O(1)。
- 增量更新：仅对 invalidated 集合内的页执行模型调用，未变更页直接 mark_settled，减少不必要开销。

[本节为通用指导，无需具体文件引用]

## 故障排查指南
- 预算耗尽：reserve 超过 caps 会返回 BudgetExceeded；用例记录警告并将该页标记失败，继续推进其他就绪节点。
- 提供者错误/重试耗尽：cancel_node 当前页及其子树，记录警告与占位失败页；若全部失败且非取消，返回 Provider 错误。
- 输出门控：prepare_model_output 失败则 withhold 原始内容并替换为失败占位，防止不安全内容进入产物。
- 发布阶段：commit_state 前检查 pending_count==0；若有 pending 预留则 partial_publish 并记录警告。

**章节来源**
- [budget.mbt:200-321](file://src/app/runner/budget.mbt#L200-L321)
- [generate.mbt:248-356](file://src/app/usecases/generate.mbt#L248-L356)
- [update.mbt:263-369](file://src/app/usecases/update.mbt#L263-L369)

## 结论
Runner 与 Plan 的协作通过“计划确定优先级与预算、调度构建执行图、用例驱动执行与资源管理”的分层设计，实现了确定性、可观测、可恢复的页面生成流水线。DAG 的拓扑序与 fan-in 规则确保依赖正确性与 root 页总结语义；BudgetLedger 的 reserve/settle/cancel 契约保障预算安全；RunControl 贯穿取消与进度上报；generate/update 在部分失败与增量场景下均能稳健推进，并在发布阶段以 no-in-flight-budget 守卫保证一致性。

[本节为总结性内容，无需具体文件引用]

## 附录
- 术语
  - PagePlan：候选页面元数据（kind、priority、token/cost 估计、included/exclude_reason）。
  - PlanResult：计划结果（outcome、pages、totals）。
  - BudgetLimit：硬预算上限（tokens、cost_cents、max_pages）。
  - SchedStep：调度步骤（node_id、package_root、step_index）。
  - WorkspaceWriteLock：单工作区写锁，保证并发安全。
  - SchedulerEventFeed：有界事件缓冲，溢出丢弃最旧事件。

[本节为补充信息，无需具体文件引用]