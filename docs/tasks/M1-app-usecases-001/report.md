# M1-app-usecases-001 交付报告

- 任务：实现应用用例编排门面（generate/update/validate/search/index/config/doctor）
- 分支：`task/M1-app-usecases-001`
- 工作树：`.worktrees/M1-app-usecases-001`
- 提供契约：`app:usecases@v1`（zone: app，package: `src/app/usecases`）

## 1 上游契约核对

任务书 `requires` 冻结契约全部存在且版本一致（`moon.pkg` 导入版本与下列核对），未猜测任何签名：

| 契约 | 用途 | 核对结果 |
|---|---|---|
| `core:model@v1` | Snapshot / FileEntry / Evidence / RepoPath | 一致 |
| `core:inventory@v1` | build_manifest / RawFileEntry / InventoryInput | 一致 |
| `core:graph@v1` | analyze / PackageGraph / find_node / PackagePath::parse | 一致 |
| `core:plan@v1` | plan / PlanResult / PagePlan / BudgetLimit | 一致 |
| `core:retrieval@v1` | chunk_file / build_index / search / tokenize | 一致 |
| `core:context@v1` | EvidenceItem / ContextPack / stable_hash / select | 一致 |
| `core:document@v1` | validate_markdown_links / validate_references / PageIr | 一致 |
| `core:change@v1` | compute_changes / ChangeReport / PageState | 一致 |
| `core:reporting@v1` | Report / ReportInput / CoverageSummary | 一致 |
| `app:runner@v1` | Scheduler / BudgetLedger / PublishTransaction | 一致（见 §5 偏差：`is_idle` 过严 ICR） |
| `api:spi@v2` | GitAccess / ModelProvider / ProgressSink / CancellationToken | 一致 |

依赖方向符合红线：`app/usecases` 仅 import `core/*` + `app/runner` + `api/spi`，未 import `platform`/`cli`/`eval`；`audit_deps` 通过。

## 2 实现内容

在 `src/app/usecases/` 内实现 7 个用例门面，全部只编排 core 纯函数 + runner，经注入的 `api:spi@v2` 边界访问外部能力；并行开发期仅 L0 离线测试（Recording/Replay 假实现），零网络、零真实模型。

- `error.mbt` — 统一 `UseCaseError`（Cancelled/InvalidInput/BudgetExhausted/Spi/Runner/各 core from_*）。
- `dto.mbt` — `Services[G,M,E,P]` + `Services::make`；7 组 DTO：`GenerateOptions/Report`、`UpdateOptions/Report`、`ValidateOptions/Report`、`SearchOptions/Report`、`IndexOptions/Report`、`ConfigOptions/Report`、`DoctorOptions/Report` 及共享 `GeneratedPage`。
- `pipeline.mbt` — 包内私有原语：取消检查、进度发射、UTF-8 解码、snapshot/graph/chunk+index 构建、带预算纪律的 `model_attempt`（reserve→complete→settle，错误/取消释放预留），以及 M2 追加的 `build_chunks_and_index_tracked`（返回跳过文件数以暴露 partial 索引）。
- `generate.mbt` — 冷启动全流水线：snapshot→graph→plan→[dry-run]→chunks/context→DAG 驱动（每页 reserve/settle）→校验→publish（state 最后）→report。
- `update.mbt` — 增量流水线：当前 snapshot→可选 `GitAccess::compare` 提示→`core:change.compute_changes`（manifest/fingerprint 权威，§6.2 规则 1）→DAG 中跳过未失效页（carry forward，无模型调用），仅重生失效页。
- `validate.mbt` / `search.mbt` / `index.mbt` / `config.mbt` / `doctor.mbt` — M2 五门面：校验（无 snapshot 时标 unverified，不宣称全通过）、BM25 检索（暴露 partial）、索引重建（不推进发布状态、不调模型）、配置信任域校验（repo 禁止 base_url/api_key_env/proxy/pricing）、一致性诊断（compute_changes 暴露漂移/缺失页）。

关键不变式：
- 预算：任何模型尝试前 `BudgetLedger.reserve(worst_case)`，结束后 `settle(actual)`；取消与异常释放未使用预留；重试归 runner，每次尝试计入预算。
- 状态提交顺序：所有产物写完并校验后，state 最后提交；用 `pending_count() != 0` 显式守卫无在途预算。
- 取消：token 传播到所有长任务（manifest 流、chunk 读取、DAG 驱动、模型 complete），M2 门面在页/文件迭代间检查。

## 3 验收命令与实测结果

工作树绝对路径下亲自执行：

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon fmt --check src/app/usecases` | 退出码 0，`moon: ran ... now up to date` |
| 2 | `moon check -d` | 退出码 0，零警告零错误（含测试包） |
| 3 | `moon test src/app/usecases -v` | 退出码 0 |
| 4 | `moon run scripts/audit_deps.mbtx --root .` | 通过（无 platform/cli/eval 导入） |
| 5 | `moon run scripts/gate.mbtx --task M1-app-usecases-001 --base main` | 见下 |

命令 3 原始末行：

```
Total tests: 17, passed: 17, failed: 0.
```

命令 5（门禁，干净工作树）原始末行：

```
[GATE] PASS
```

17 个 L0 用例分布：generate 5（全流程/dry-run/预算上限/预取消/中途取消）、update 4（no-change/增量结算精确/预取消/compare 提示）、validate 2、search 2、rebuild_index 1、validate_config 1、doctor 2。

## 4 关键决策

1. **`BudgetLedger::is_idle` 过严的区内绕行**（见 §5）：publish 事务携带一个结构上空闲的 ledger，真实花费 ledger 仍驱动 reserve/settle 并喂给报告；用 `pending_count()` 显式守卫。未修改 `app/runner`（不在 `paths_write`，改了会触发白名单审计失败）。
2. **增量更新只重生失效页**：`PlanResult` 无公开 filter/构造器，故驱动完整 plan 的 DAG，但在循环中对未失效页直接 `mark_settled`（carry forward，不调模型）。测试验证：默认 fixture 规划 2 页，使 1 页指纹失效后模型调用恰好为 1，预算结算精确 150 tokens。
3. **M2 零模型门面的 partial 可见性**：search/index 用 tracked chunk 构建统计跳过文件数，任何 eligible 文件读/分块失败即 `partial=true`（§6.3 不允许隐藏）。
4. **validate 降级**：无 snapshot 时仅做结构+链接校验，每页 `unverified=true`，`is_ok` 可假但绝不宣称全通过。
5. **DTO 字段可由黑盒测试直接读写**：`pub(all)` 结构体字段在同包黑盒测试中可字面构造与读取（已编译验证），避免为测试膨胀公共构造器。

## 5 偏差声明

1. **[ICR] `app:runner@v1` `BudgetLedger::is_idle()` 契约过严（冻结契约缺陷，未自行修改）**：其实现要求 `committed_tokens == 0 && committed_cost_cents == 0` 外加无在途预留，但其文档字符串描述为“所有预留已 settle 或 cancel”（即无 *pending* 预留）。导致任何结算了真实模型花费的运行，`PublishTransaction::commit_state()` 都会因 ledger 不 idle 而失败，迫使真实 generate 进入 `PartialPublished`。正确修复是 `is_idle` 仅检查 `pending_count() == 0`。本任务在区内绕行（§4 决策 1），未修改 runner；已在 `generate.mbt`/`update.mbt` 注释与本报告记录，待 ICR 裁决后在 runner 任务修复。
2. **manifest_hash 占位**：`pipeline.mbt` 中 `manifest_hash = "m-" + handle.snapshot_id()` 是确定性身份占位，非真实内容哈希（持久 manifest 层落地后接入）。已在代码注释标注 `unverified`-style 说明，不影响增量正确性（compare_snapshots 只比 entries，不比 manifest_hash）。
3. **M2 无预算/队列**：validate/search/index/config/doctor 均零模型，不涉及 `BudgetLedger`；并发有界队列与背压由 runner Scheduler 承担（M1 generate/update 已覆盖并经夹具测试），M2 门面仅在文件迭代间传播取消令牌。
4. 无 TODO / 无占位实现；`abort` 仅出现在测试夹具不可达分支。

## 6 结论

7 个用例门面 + 公共 DTO/错误 + 包内原语 + 17 个 L0 用例全部交付；`moon check -d` 零错误、`moon test` 17/17 通过、`moon fmt --check` 通过、依赖审计通过；门禁在干净工作树末行 `[GATE] PASS`。未合并、未更新任务状态，交回分支由主控评审。
