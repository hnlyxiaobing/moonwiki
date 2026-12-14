# DAG 调度引擎

<cite>
**本文档引用的文件**
- [src/app/runner/dag.mbt](file://src/app/runner/dag.mbt)
- [src/app/runner/scheduler.mbt](file://src/app/runner/scheduler.mbt)
- [src/app/runner/dag_test.mbt](file://src/app/runner/dag_test.mbt)
- [src/app/runner/scheduler_test.mbt](file://src/app/runner/scheduler_test.mbt)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与内存优化](#性能与内存优化)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：接口速查](#附录接口速查)

## 简介

本文件面向 MoonBit 仓库中的“DAG 调度引擎”，聚焦以下目标：

- 解释有向无环图的数据结构设计，包括节点管理、边关系维护、拓扑排序算法和依赖解析机制。
- 说明节点状态模型：就绪、运行中、已完成、已取消，以及它们如何在代码中表示。
- 阐述并发执行控制、任务优先级处理策略。
- 描述 DAG 的构建过程：节点添加、边连接、循环检测、无效图验证。
- 提供 add_node、add_edge、ready_nodes、cancel_node 等接口的使用路径和调用示例。
- 给出大规模任务图的内存优化与性能调优建议。

该实现位于 `app/runner` 包中，由确定性 DAG 内核与上层调度器组成：DAG 负责图结构与依赖计算；Scheduler 负责从计划结果构建 DAG、暴露事件通道、并通过工作区写锁串行化一次运行的所有变更。

## 项目结构

DAG 调度引擎的核心代码集中在 `src/app/runner` 下：

- `dag.mbt`：DAG 内核，包含 NodeId、DAGNode、DAG、拓扑排序、取消传播、就绪节点查询等。
- `scheduler.mbt`：调度器外壳，包含工作区写锁、步骤抽象、事件通道、从计划构建 DAG、刷新就绪节点等。
- `dag_test.mbt`：DAG 的黑盒测试，覆盖节点、边、拓扑序、取消传播、完成判定等。
- `scheduler_test.mbt`：调度器的黑盒测试，覆盖锁、事件通道、从计划构建 DAG、根页最后执行等。

```mermaid
graph TB
subgraph "应用运行器"
S["调度器<br/>Scheduler"]
D["DAG 内核<br/>DAG + DAGNode + NodeId"]
L["工作区写锁<br/>WorkspaceWriteLock"]
E["事件通道<br/>SchedulerEventFeed"]
end
P["计划结果<br/>PlanResult"] --> S
S --> D
S --> L
S --> E
```

**图表来源**
- [src/app/runner/scheduler.mbt:162-295](file://src/app/runner/scheduler.mbt#L162-L295)
- [src/app/runner/dag.mbt:93-114](file://src/app/runner/dag.mbt#L93-L114)

**章节来源**
- [src/app/runner/dag.mbt:1-403](file://src/app/runner/dag.mbt#L1-L403)
- [src/app/runner/scheduler.mbt:1-339](file://src/app/runner/scheduler.mbt#L1-L339)

## 核心组件

### 节点标识与节点对象

- `NodeId`：稳定且不可变的节点标识，内部为字符串包装类型，用于区分普通包路径或计划步骤 ID。
- `DAGNode`：DAG 中的一个节点，包含唯一 `id`、运行时负载 `payload`，以及一个布尔标记表示是否被取消。

节点状态在代码中以“取消”标记统一表达：

- “就绪”：未被取消，且所有前驱都已“结算”。
- “运行中”：由外部执行器选择并执行；当前实现未显式记录运行中状态，而是通过“结算”表示前置不再阻塞后继。
- “已完成”：等价于“结算”，即 `mark_settled` 后，该节点不再阻止其后继。
- “已取消”：`is_cancelled` 为真；取消会沿后继链传播。

**章节来源**
- [src/app/runner/dag.mbt:19-87](file://src/app/runner/dag.mbt#L19-L87)

### DAG 数据结构

`DAG` 持有：

- `nodes`：节点数组，每个节点拥有唯一 id。
- `predecessors`：按索引映射的前驱节点 id 列表。
- `successors`：按索引映射的后继节点 id 列表。
- `order`：缓存的拓扑顺序（索引数组），每次结构变更后重新计算。

边方向约定：

- `add_edge(from, to)` 表示 `from` 依赖 `to`，即 `to` 必须先完成才能开始 `from`。
- 因此 `predecessors[from]` 包含 `to`，`successors[to]` 包含 `from`。

**章节来源**
- [src/app/runner/dag.mbt:93-114](file://src/app/runner/dag.mbt#L93-L114)
- [src/app/runner/dag.mbt:177-217](file://src/app/runner/dag.mbt#L177-L217)

### 调度器与辅助组件

- `WorkspaceWriteLock`：单槽位写锁，保证同一工作区一次只有一个活跃发布。
- `SchedStep`：将包根与 DAG 节点 id、步骤序号绑定。
- `SchedulerEventFeed`：固定容量的事件缓冲，溢出时丢弃最旧事件。
- `Scheduler`：顶层调度器，持有锁、DAG、步骤列表、事件通道、构建标志。

**章节来源**
- [src/app/runner/scheduler.mbt:17-54](file://src/app/runner/scheduler.mbt#L17-L54)
- [src/app/runner/scheduler.mbt:60-93](file://src/app/runner/scheduler.mbt#L60-L93)
- [src/app/runner/scheduler.mbt:99-156](file://src/app/runner/scheduler.mbt#L99-L156)
- [src/app/runner/scheduler.mbt:162-237](file://src/app/runner/scheduler.mbt#L162-L237)

## 架构总览

下图展示调度器如何从计划结果构建 DAG，并在每次 tick 时刷新就绪节点集合。

```mermaid
sequenceDiagram
participant Caller as "调用方"
participant Lock as "工作区写锁"
participant Sched as "调度器"
participant Plan as "计划结果"
participant Dag as "DAG 内核"
Caller->>Lock : acquire()
Caller->>Sched : build_from_plan(Plan)
Sched->>Dag : add_node(...)
Sched->>Dag : add_edge(...)
Sched-->>Caller : Ok / Err
Caller->>Sched : refresh()
Sched->>Dag : ready_nodes()
Dag-->>Sched : 就绪节点列表
Sched-->>Caller : 就绪节点列表
Caller->>Lock : release()
```

**图表来源**
- [src/app/runner/scheduler.mbt:248-305](file://src/app/runner/scheduler.mbt#L248-L305)
- [src/app/runner/dag.mbt:163-294](file://src/app/runner/dag.mbt#L163-L294)

## 详细组件分析

### DAG 内核：节点、边、拓扑排序与取消传播

#### 类与关系

```mermaid
classDiagram
class NodeId {
+string id
+make(id) Result[NodeId, RunnerError]
+make_unchecked(id) NodeId
+id(self) string
}
class DAGNode {
+id : NodeId
+payload : string
+cancelled : Array[Bool]
+make(id, payload) DAGNode
+id(self) NodeId
+payload(self) string
+is_cancelled(self) Bool
+mark_cancelled(self) Unit
}
class DAG {
+nodes : Array[DAGNode]
+predecessors : Array[Array[NodeId]]
+successors : Array[Array[NodeId]]
+order : Array[Array[Int32]]
+make() DAG
+node_count(self) Int32
+nodes(self) ArrayView[DAGNode]
+topological_order(self) ArrayView[Int32]
+add_node(self, node) Result[Unit, RunnerError]
+add_edge(self, from, to) Result[Unit, RunnerError]
+cancel_node(self, id) Result[Unit, RunnerError]
+cancel_all(self) Unit
+ready_nodes(self) Array[NodeId]
+is_complete(self) Bool
+mark_settled(self, id) Result[Unit, RunnerError]
}
DAG --> DAGNode : "持有"
DAGNode --> NodeId : "引用"
```

**图表来源**
- [src/app/runner/dag.mbt:19-87](file://src/app/runner/dag.mbt#L19-L87)
- [src/app/runner/dag.mbt:93-114](file://src/app/runner/dag.mbt#L93-L114)
- [src/app/runner/dag.mbt:163-319](file://src/app/runner/dag.mbt#L163-L319)

#### 拓扑排序算法

DAG 使用 Kahn 算法进行拓扑排序，并按节点 id 升序打破平局，从而保证确定性输出。

```mermaid
flowchart TD
Start(["开始"]) --> InitIndeg["计算入度数组"]
InitIndeg --> ReadyInit["收集入度为 0 的节点"]
ReadyInit --> SortReady["按节点 id 排序就绪池"]
SortReady --> Loop{"就绪池非空?"}
Loop --> |是| Pop["弹出队首节点"]
Pop --> AddOut["加入输出序列"]
AddOut --> DecIndeg["对后继递减入度"]
DecIndeg --> PushReady["入度归零则加入就绪池"]
PushReady --> SortReady
Loop --> |否| CheckCycle{"输出长度等于节点数?"}
CheckCycle --> |否| CycleErr["返回错误：检测到环"]
CheckCycle --> |是| UpdateOrder["更新缓存拓扑序"]
UpdateOrder --> End(["结束"])
```

**图表来源**
- [src/app/runner/dag.mbt:321-402](file://src/app/runner/dag.mbt#L321-L402)

#### 取消传播流程

取消操作以栈遍历后继链，确保祖先取消后所有后代自动取消。

```mermaid
flowchart TD
Start(["取消节点"]) --> FindIdx["查找节点索引"]
FindIdx --> Found{"找到节点?"}
Found --> |否| ReturnErr["返回未知节点错误"]
Found --> |是| PushStack["将索引压入栈"]
PushStack --> Loop{"栈非空?"}
Loop --> |是| Top["取出栈顶"]
Top --> Cancelled{"已取消?"}
Cancelled --> |是| Loop
Cancelled --> |否| Mark["标记为取消"]
Mark --> ForSucc["遍历后继"]
ForSucc --> PushIfNot["未取消则压入栈"]
PushIfNot --> Loop
Loop --> |否| Done(["完成"])
```

**图表来源**
- [src/app/runner/dag.mbt:219-243](file://src/app/runner/dag.mbt#L219-L243)

#### 关键方法说明

- `add_node`：添加节点，若 id 重复则报错；添加后重新计算拓扑序。
- `add_edge`：添加依赖边，检查自环、重复边、环检测；若产生环则回滚边。
- `cancel_node`：取消指定节点及其所有后继。
- `cancel_all`：取消整个 DAG。
- `ready_nodes`：返回所有就绪节点 id，顺序遵循最近一次拓扑排序。
- `mark_settled`：将节点标记为“结算”，表示其不再阻塞后继。
- `is_complete`：当所有节点均已取消或结算时为真。

**章节来源**
- [src/app/runner/dag.mbt:163-319](file://src/app/runner/dag.mbt#L163-L319)

### 调度器：从计划构建 DAG 与就绪节点刷新

#### 构建流程

调度器从 `PlanResult` 中提取包含的页面，创建对应节点，并为根页与非根页之间建立 fan-in 边，使根页最后执行。

```mermaid
sequenceDiagram
participant Sched as "调度器"
participant Plan as "计划结果"
participant Dag as "DAG"
Sched->>Plan : 遍历 pages()
Plan-->>Sched : PagePlan{included, package_root}
Sched->>Dag : add_node(DAGNode)
Sched->>Dag : add_edge(root, non-root)
Sched-->>Sched : 设置 built=true
Sched->>Sched : emit("plan_built")
```

**图表来源**
- [src/app/runner/scheduler.mbt:248-295](file://src/app/runner/scheduler.mbt#L248-L295)

#### 刷新就绪节点

每次 tick 或用户信号触发时，调度器调用 `refresh()`，内部委托给 `DAG::ready_nodes()`，返回当前可执行的节点集合。

**章节来源**
- [src/app/runner/scheduler.mbt:297-305](file://src/app/runner/scheduler.mbt#L297-L305)

### 接口使用示例

以下为常见操作的调用路径与要点（不直接粘贴源码内容）：

- 创建节点标识：
  - 参考：`NodeId::make` 与 `NodeId::make_unchecked`。
  - 用途：从包路径或字符串构造稳定 id。
- 添加节点：
  - 参考：`DAG::add_node`。
  - 注意：id 必须唯一；添加后拓扑序会被重新计算。
- 添加边：
  - 参考：`DAG::add_edge`。
  - 注意：`add_edge(from, to)` 表示 `from` 依赖 `to`；自环与环检测会返回错误。
- 查询就绪节点：
  - 参考：`DAG::ready_nodes`。
  - 注意：仅返回未取消且所有前驱已结算的节点。
- 取消节点：
  - 参考：`DAG::cancel_node`。
  - 注意：取消会沿后继链传播。
- 标记结算：
  - 参考：`DAG::mark_settled`。
  - 注意：结算等价于“前置不再阻塞后继”。
- 构建调度器：
  - 参考：`Scheduler::make`。
  - 注意：run_id 不能为空；事件通道容量需大于 0。
- 从计划构建 DAG：
  - 参考：`Scheduler::build_from_plan`。
  - 注意：必须先获取写锁；否则返回错误。
- 刷新就绪节点：
  - 参考：`Scheduler::refresh`。
  - 注意：内部调用 `DAG::ready_nodes`。

**章节来源**
- [src/app/runner/dag.mbt:29-87](file://src/app/runner/dag.mbt#L29-L87)
- [src/app/runner/dag.mbt:163-319](file://src/app/runner/dag.mbt#L163-L319)
- [src/app/runner/scheduler.mbt:180-237](file://src/app/runner/scheduler.mbt#L180-L237)
- [src/app/runner/scheduler.mbt:248-305](file://src/app/runner/scheduler.mbt#L248-L305)

## 依赖关系分析

DAG 内核与调度器之间的依赖如下：

- `Scheduler` 依赖 `DAG` 进行节点与边的增删、拓扑序查询、取消传播与就绪节点计算。
- `Scheduler` 依赖 `WorkspaceWriteLock` 保证一次运行内对调度器的修改串行化。
- `Scheduler` 依赖 `SchedulerEventFeed` 输出结构化事件。

```mermaid
graph LR
Scheduler["调度器"] --> DAG["DAG 内核"]
Scheduler --> Lock["工作区写锁"]
Scheduler --> Feed["事件通道"]
DAG --> NodeId["节点标识"]
DAG --> Node["节点对象"]
```

**图表来源**
- [src/app/runner/scheduler.mbt:162-237](file://src/app/runner/scheduler.mbt#L162-L237)
- [src/app/runner/dag.mbt:19-114](file://src/app/runner/dag.mbt#L19-L114)

**章节来源**
- [src/app/runner/scheduler.mbt:162-237](file://src/app/runner/scheduler.mbt#L162-L237)
- [src/app/runner/dag.mbt:19-114](file://src/app/runner/dag.mbt#L19-L114)

## 性能与内存优化

### 时间复杂度

- 拓扑排序：Kahn 算法整体 O(V + E)，其中 V 为节点数，E 为边数。
- 就绪节点查询：O(V + E)，需要遍历拓扑序并检查前驱状态。
- 取消传播：O(V + E)，栈遍历后继链。
- 插入节点与边：每次结构变更后重新计算拓扑序，额外开销为 O(V + E)。

### 空间复杂度

- 节点数组、前驱/后继邻接表、拓扑序缓存均为线性或近线性存储。
- 事件通道为固定容量缓冲，溢出时丢弃最旧事件，避免无限增长。

### 大规模任务图优化建议

- 批量构建：尽量一次性构建完整 DAG，减少频繁 `add_node`/`add_edge` 触发的拓扑重算。
- 预分配：对于已知规模的任务图，可在上层规划阶段预估节点与边数量，减少动态扩容带来的拷贝成本。
- 避免冗余边：确保边集最小化，降低邻接表大小与拓扑计算开销。
- 合理设置事件通道容量：根据监控频率与历史窗口调整容量，平衡内存占用与回溯能力。
- 优先使用确定性 id：稳定的节点 id 有助于调试与缓存命中。

[本节为通用指导，不直接分析具体文件]

## 故障排查指南

### 常见问题与定位

- 节点 id 为空：
  - 现象：`NodeId::make` 返回错误。
  - 解决：确保传入非空字符串。
- 重复节点 id：
  - 现象：`DAG::add_node` 返回错误。
  - 解决：检查 id 生成逻辑，确保唯一性。
- 未知节点 id：
  - 现象：`DAG::add_edge`、`DAG::cancel_node`、`DAG::mark_settled` 返回错误。
  - 解决：确认节点已添加且 id 正确。
- 自环与环检测：
  - 现象：`DAG::add_edge` 返回错误。
  - 解决：检查依赖方向，避免形成环。
- 未获取写锁：
  - 现象：`Scheduler::build_from_plan` 返回错误。
  - 解决：先调用 `lock().acquire()`，完成后 `release()`。
- 事件通道容量非法：
  - 现象：`SchedulerEventFeed::make` 返回错误。
  - 解决：确保容量大于 0。

**章节来源**
- [src/app/runner/dag.mbt:29-34](file://src/app/runner/dag.mbt#L29-L34)
- [src/app/runner/dag.mbt:163-217](file://src/app/runner/dag.mbt#L163-L217)
- [src/app/runner/dag.mbt:219-319](file://src/app/runner/dag.mbt#L219-L319)
- [src/app/runner/scheduler.mbt:109-116](file://src/app/runner/scheduler.mbt#L109-L116)
- [src/app/runner/scheduler.mbt:180-200](file://src/app/runner/scheduler.mbt#L180-L200)
- [src/app/runner/scheduler.mbt:248-254](file://src/app/runner/scheduler.mbt#L248-L254)

## 结论

DAG 调度引擎以确定性为核心约束，通过稳定的节点标识、明确的边方向约定、Kahn 拓扑排序与取消传播机制，实现了可靠的依赖解析与执行顺序控制。调度器在上层封装了工作区写锁、事件通道与从计划构建 DAG 的流程，并提供就绪节点刷新接口。对于大规模任务图，建议在构建阶段进行批量操作、预分配资源、最小化边集，并根据监控需求合理配置事件通道容量。

[本节为总结，不直接分析具体文件]

## 附录：接口速查

- 节点标识
  - `NodeId::make`
  - `NodeId::make_unchecked`
  - `NodeId::id`
- 节点对象
  - `DAGNode::make`
  - `DAGNode::id`
  - `DAGNode::payload`
  - `DAGNode::is_cancelled`
  - `DAGNode::mark_cancelled`
- DAG 操作
  - `DAG::make`
  - `DAG::node_count`
  - `DAG::nodes`
  - `DAG::topological_order`
  - `DAG::add_node`
  - `DAG::add_edge`
  - `DAG::cancel_node`
  - `DAG::cancel_all`
  - `DAG::ready_nodes`
  - `DAG::is_complete`
  - `DAG::mark_settled`
- 调度器
  - `Scheduler::make`
  - `Scheduler::dag`
  - `Scheduler::run_id`
  - `Scheduler::lock`
  - `Scheduler::feed`
  - `Scheduler::steps`
  - `Scheduler::is_built`
  - `Scheduler::build_from_plan`
  - `Scheduler::refresh`
- 辅助
  - `WorkspaceWriteLock::make`
  - `WorkspaceWriteLock::acquire`
  - `WorkspaceWriteLock::release`
  - `WorkspaceWriteLock::is_held`
  - `SchedStep::make_step`
  - `SchedStep::node_id`
  - `SchedStep::package_root`
  - `SchedStep::step_index`
  - `SchedulerEventFeed::make`
  - `SchedulerEventFeed::size`
  - `SchedulerEventFeed::emit`
  - `SchedulerEventFeed::events`

**章节来源**
- [src/app/runner/dag.mbt:29-319](file://src/app/runner/dag.mbt#L29-L319)
- [src/app/runner/scheduler.mbt:17-305](file://src/app/runner/scheduler.mbt#L17-L305)