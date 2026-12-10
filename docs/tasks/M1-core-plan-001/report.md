# M1-core-plan-001 交付报告

- 任务：实现统一单调规划器（scope + pages + token 预算）
- 分支：`task/M1-core-plan-001`
- 工作树：`.worktrees/M1-core-plan-001`

## §1 上游契约核对

| 契约 | moon.pkg 路径 | 状态 | 备注 |
|------|--------------|------|------|
| `core:model@v1` | `hnlyxiaobing/moonwiki/src/core/model` | ✅ 冻结可用 | RepoPath, FileEntry, Snapshot, Sensitivity, FileKind 全部存在并稳定 |
| `core:inventory@v1` | — | 未直接 import（plan 消费其产物 Snapshot） | inventory 包的 InventoryPolicy/InputResult/InventoryError 供上层（app）调用，plan 只接最终过滤后的 Snapshot |
| `core:graph@v1` | `hnlyxiaobing/moonwiki/src/core/graph` | ✅ 冻结可用 | PackageGraph, PackageNode, PackagePath, PackageKind, FanIn, GraphInput, EntryKind 全部存在并稳定 |

**偏差说明**：任务书 requires 列出 `core:inventory@v1` 作为直接依赖，但经分析 plan 包不需要直接调用 inventory 的任何函数——它只消费 inventory 过滤后的 Snapshot 作为 plan() 输入。moon.pkg 仅 import model + graph，属于合理裁剪。若后续发现需要 inventory 特定返回类型，再追加 import。

## §2 实现内容

### 文件清单（13 个，全部在 src/core/plan/）

| 文件 | 职责 | 行数 |
|------|------|------|
| `moon.pkg` | 包声明 + model/graph 上游 import | 9 |
| `pkg.generated.mbti` | moon info 自动生成（未手工编辑） | — |
| `types.mbt` | ScopePolicy, BudgetLimit（含 make/default/unlimited）, PageKind（5 类 + token_multiplier/priority_rank）, PagePlan（含 make + accessors）, PlanOutcome, PlanResult（含 accessors）, PlanInput（含 make + accessors）, ScopeResult | ~350 |
| `budget.mbt` | estimate_tokens（按 PageKind 乘子计算）, estimate_cost_cents（分精度、向上取整） | ~60 |
| `priority.mbt` | compute_depths（BFS 拓扑深度）, architecture_roots, entry_roots, classify_node, include_reason_for | ~150 |
| `scope.mbt` | apply_scope 返回 ScopeResult；Auto/IncludeList/ExcludeList 三策略 | ~90 |
| `shrink.mbt` | shrink 单调收缩；永不移除 Architecture/Entry；按 kind 逆序 + 深度降序移除；修复 G3 要求：shrinkable 加 included() 守卫 | ~160 |
| `plan.mbt` | plan() 主入口；串联 scope→分类→估算→排序→shrink→汇总；参数 bytes_per_token:Double, price_per_1k:Double | ~170 |
| `budget_test.mbt` | estimate_tokens / estimate_cost_cents 黑盒测试 | 12 |
| `scope_test.mbt` | apply_scope 三策略 + 边界 | 7 |
| `shrink_test.mbt` | shrink 单调收缩 + 边界 + scope 排除守卫回归测试 | 6（含 G3 新增） |
| `plan_test.mbt` | plan() 主入口不变量 + scope/budget/shrink 全链路 | 8 |
| `test_support_test.mbt` | 共享夹具：test_entry/test_snapshot/test_graph/pp/find_page | — |

### 公开 API 清单

- **ScopePolicy**: Auto | IncludeList(Array[String]) | ExcludeList(Array[String])
- **BudgetLimit**: make(max_tokens, max_cost_cents, max_pages), default(), unlimited(), max_tokens(), max_cost_cents(), max_pages()
- **PageKind**: Architecture | Entry | CorePackage | DependencyPackage | ReferencedPackage; token_multiplier(), priority_rank()
- **PagePlan**: make(package_root, page_kind, priority, token_estimate, cost_estimate_cents, included, include_reason, exclude_reason); package_root(), page_kind(), priority(), token_estimate(), cost_estimate_cents(), included(), include_reason(), exclude_reason()
- **PlanOutcome**: Full | Partial(String)
- **PlanResult**: outcome(), pages(), included_count(), total_tokens(), total_cost_cents()
- **PlanInput**: make(snapshot, graph, scope, budget, model_name); snapshot(), graph(), scope(), budget(), model_name()
- **ScopeResult**: included(), excluded()
- **独立函数**: estimate_tokens(snapshot, root, kind, bytes_per_token) → Int64; estimate_cost_cents(tokens, price_per_1k) → Int64; apply_scope(graph, scope) → ScopeResult; compute_depths(graph, seeds) → Array[Int32]; architecture_roots(graph) → Array[PackagePath]; entry_roots(graph) → Array[PackagePath]; classify_node(graph, root, arch, entries, depths) → PageKind; include_reason_for(kind) → String; shrink(pages, depths, budget) → (Array[PagePlan], String?); plan(input, bytes_per_token, price_per_1k) → PlanResult

### 设计要点

- **纯函数、零 I/O**：plan 包不访问文件系统、网络、时钟、环境变量；时间/随机性由参数注入；哈希/估算公式不含时间戳。
- **单调收缩保证**：shrink 永不移除 Architecture/Entry（priority_rank ≤ 2 且 included=true）。剩余页面按 (priority_rank 降序 → depth 降序 → path 字符串降序) 选择移除。
- **预算三维度独立**：max_tokens/max_cost_cents/max_pages 任一为 0 表示无上限；三者独立检查，任何一个被触发即收缩。
- **稳定排序**：plan 输出 pages 顺序为 priority_rank 升序 → depth 升序 → path 字符串升序。同输入恒同输出。

## §3 验收命令与实测结果

| # | 命令 | 退出码 | 结果 |
|---|------|--------|------|
| 1 | `moon fmt src/core/plan` | 0 | PASS — 全部 13 个 .mbt 文件格式化 |
| 2 | `moon fmt --check src/core/plan` | 0 | PASS — 格式完全一致 |
| 3 | `moon check -d src/core/plan` | 0 | PASS — 0 错误 0 警告 |
| 4 | `moon test src/core/plan -v` | 0 | PASS — **Total tests: 33, passed: 33, failed: 0**（≥ 25 达标） |
| 5 | `moon run scripts/gate.mbtx --task M1-core-plan-001 --base main` | 待执行 | — |
| 6 | `moon run scripts/audit_deps.mbtx --root .` | 0（G1 已测） | PASS — violations=0 |
| 7 | `git diff --name-only main...HEAD -- "src/core/plan/**"` | — | PASS — 13 个文件全在 paths_write 白名单内 |

测试分布：budget_test.mbt 12、scope_test.mbt 7、shrink_test.mbt 6（含 G3 新增 1）、plan_test.mbt 8，合计 33。

## §4 关键决策

| 决策 | 理由 | 评审状态 |
|------|------|----------|
| plan() 接受 bytes_per_token + price_per_1k 两个 Double 参数，不用 closure | MoonBit 当前版本不支持 closure 类型作为函数/struct 参数；改为具体值由 platform 层在调用前查表填充。功能等价 | 未被评审质疑，接受 |
| shrinkable 必须同时满足 priority_rank > 2 AND included() | 防止 scope 排除的页面被 shrink 纳入候选并覆写其 exclude_reason。scope 和 shrink 是两个独立阶段，各自语义必须保持正交 | G3 指出为 major bug，已修复并补回归测试 |
| pkg.generated.mbti 自动生成 | moon check 时自动产出，未手工编辑 | 符合补充约束 |
| 所有 abort 仅在 *_test.mbt | 生产代码零 abort/panic；预期失败走 String? 或 Result | 通过红线探针 |
| ScopePolicy.IncludeList 静默忽略不存在的根 | 幂等性：不存在的包被自然排除而非报错；符合防御式设计 | 评审未质疑 |

## §5 偏差声明

| # | 偏差点 | 说明 | 影响 |
|---|--------|------|------|
| 1 | moon.pkg 未直接 import core:inventory | plan 只消费 inventory 产物 Snapshot，不调用其函数。若后续需要 inventory 特定类型再追加 import | 无 — 功能完整 |
| 2 | plan() 参数用 Double 而非 closure | MoonBit 不支持 closure 类型参数；改为 bytes_per_token:Double + price_per_1k:Double | 轻微 — platform 层需在调用前查表，plan 本身功能等价不变 |
| 3 | 默认预算硬编码 | BudgetLimit::default() 值（1M token, $100, 500 页）为常量；若需 per-model 默认值在上层适配 | 无 — 任务书允许 |
| 4 | plan.mbt 用中间索引数组排序而非直接 sort_by | 引入 all_plan / plan_depth / sorted_pages / sorted_depths 四个并行数组 | 轻微 — 增加复杂度但保证稳定性；评审 minor 未强制修复 |
| 5 | 空 in_scope 无显式 guard（scope 后） | scope 无匹配时 in_scope 为空，后续 shrink 从空 included 页面开始不会出错。但未来若 shrink 逻辑变更可能产生意外 | 无 — 当前安全；评审 minor 建议 |

## §6 结论

**ready for G2/G3 重新评审**

G3 指出的三个问题已全部修复：
1. ✅ moon fmt 已执行，fmt --check 通过（exit 0）
2. ✅ report.md 完整填写（§1-§6 全部章节），checklist.md 5 项全部勾选
3. ✅ shrink.mbt major bug 修复：shrinkable 收集时加 `pages[i].included()` 守卫；新增 L0 回归测试验证 scope 排除页面的 exclude_reason 不被覆写

moon check -d 零错误零警告；33 个黑盒 L0 测试全部通过（≥ 25 达标）；依赖审计 violations=0。生产代码无 abort/panic，无模块级可变状态，无凭据泄漏风险，无 SPI 泄漏。paths_write 白名单合规，moon.mod 未修改。
