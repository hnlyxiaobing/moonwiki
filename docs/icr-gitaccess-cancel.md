# ICR 裁决记录：GitAccess read/compare/churn 的取消能力是否升 api:spi v3

| 项目 | 内容 |
|---|---|
| 记录日期 | 2026-12-11 |
| 状态 | **裁决：不升 v3（api:spi@v2 保持冻结）**；以 app/platform 层非契约手段缓解（2026-12-11 收口：已同步至 AGENTS.md 与交付记录，见 §6） |
| 提案来源 | M2 第一批次交付记录 §5、AGENTS.md 已知偏差（GitAccess read/compare/churn 不响应取消） |
| 契约真源 | [system-architecture.md](system-architecture.md) §5.4（SPI）、§6.2（增量）、§8.1（取消）、§9.3（对抗性矩阵） |
| 裁定人 | Lead（用户授权裁决） |

## 1. 问题陈述

`api:spi@v2` 的 `GitAccess` 中：

- `prepare(source, policy, cancel)` —— **已带** `CancellationToken`，取消在准备/网络阶段生效；
- `manifest(snapshot)` —— 返回有界 pull stream，消费者在批次之间可自行检查取消；
- `read(snapshot, path, byte_limit)` —— 单次读取有 `byte_limit` 上界，消费者在文件间循环时可检查取消；
- `compare(previous, current)` / `churn(snapshot, window)` —— **不带** cancel 参数。

问题：update 期间用户按 Ctrl-C 时，若正处在 `compare` 的一次 git plumbing 调用中，该调用不能被打断，可能等待一个子进程结束。

## 2. 第一性原理分析

1. **取消的价值 = 可避免的用户可见等待 × 发生概率**。只有“可能任意长且阻塞在不可中断调用中”的操作才值得进契约。`prepare` 走网络/git fetch，是唯一可任意长的阶段，已可取消。
2. **compare 不是正确性依据**。架构 §6.2 明确规定 manifest/fingerprint 是唯一正确性依据，git diff/compare 只是**候选提示**；§9.3 对“非祖先 commit”要求“无法可信比较时全量分析”，即 compare 缺失/不可用只会导致多做工作，不会产生错误产物。
3. **churn 当前没有生产调用点**（仅测试与 fake），把取消写进一个未被生产使用的可选能力，收益为零、契约成本却要立即付。
4. **read 已被 byte_limit 上界约束**，延迟由本地磁盘决定，且消费者天然可在文件循环间响应取消；给 read 加 cancel 参数只增加调用面噪声。
5. **升 v3 的成本**：`pub(open) trait GitAccess` 语义变更会波及全部实现与假实现（platform/git 适配器、`FakeGitAccess`、L0 契约测试、app 调用点、api 再导出与 `.mbti`）。为兼容只能新增带 cancel 的方法形成 v2/v3 并存，复杂度上升而收益仅限“极少数超大仓库 compare 的 Ctrl-C 延迟”。
6. **可逆性**：以后确有实测需求时，仍可以 **additive** 方式升 v3（新增 `compare_with_cancel` / `churn_with_cancel` 默认实现），不影响今天的 v2 冻结。

结论：**现在不升 v3**。当前缺口属于“延迟优化”，不是正确性/安全性缺口；正确性由 manifest/fingerprint 兜底，安全取消由 `prepare` 覆盖。

## 3. 缓解与后续（非契约变更）

1. **app 层**（推荐，可另立小任务）：`update` 在调用 `compare` 前后检查取消；把 compare 视为纯 hint——不可用时按“全量分析”降级并在报告中标注，而不是当作致命错误（当前 `src/app/usecases/update.mbt` 把 compare 的 `SpiError` 当 fatal，与 §9.3“无法可信比较时全量分析”存在偏差，建议后续评审）。
2. **platform 层**：本机 plumbing 命令可用既有 `GitCommandLimits` 的墙钟上限约束（`timeout_ms > 0`），无需改 SPI；是否默认启用由后续性能数据决定。
3. **门禁**：在 `docs/m2-batch1-delivery.md` / AGENTS.md 的已知偏差中保留“compare/churn 不可取消”条目，状态从“待裁决”改为“已裁决：不升 v3”。
4. **重新评估触发条件**：真实 M/L 仓库 L2/L3 实测显示 compare 单次 > 2s，或用户报告取消延迟明显 → 再评估 additive v3。

## 4. 证据

- `src/api/spi/git.mbt`：`GitAccess` 方法签名（`prepare` 带 cancel；`read` 有 `byte_limit`；`compare`/`churn` 返回可选结果）。
- 生产调用点：`compare` 仅 `src/app/usecases/update.mbt`（hint）；`churn` 无生产调用；`read` 在 `pipeline.mbt`/\`index_export.mbt\` 的循环中有 `byte_limit` 上界。
- 架构依据：§6.2（manifest 权威）、§8.1（取消分级）、§9.3（无法比较则全量分析）。

## 5. 裁定

**不升 `api:spi` v3。** `api:spi@v2` 继续冻结；本 ICR 以记录 + 非契约缓解收口。若用户后续要求升 v3，按上文 §2 第 6 点（可逆性）走 additive 方案并另立实现任务。

## 6. 收口同步（2026-12-11，`0b51dd2`）

- 本裁决已同步到 [AGENTS.md](../AGENTS.md)、[m2-batch1-delivery.md](m2-batch1-delivery.md) §5、[m3-delivery.md](m3-delivery.md) §5 与 [system-architecture.md](system-architecture.md) §14 附录。
- **缓解第 1 条未实施**：`src/app/usecases/update.mbt` 仍把 `compare` 的 `SpiError` 当 fatal（源文件注释写明「a broken provider must not silently degrade」）；「compare 不可用时按全量分析降级」仍是后续候选任务，已列入 M3 交付记录的已知偏差。
  > 后续更新（2026-12-12）：M4-13 已将 `compare` 的 `SpiError` 降级为 warning，正确性仍由 manifest/fingerprint 决定；上述“未实施”仅指 2026-12-11 收口时点。见 [m4-delivery.md](m4-delivery.md) M4-13。
- 缓解第 2 条（`GitCommandLimits` 墙钟上限）未改默认值，按需启用。
- 重新评估触发条件不变：真实 M/L 仓库 `compare` 单次 > 2s，或用户报告取消延迟明显。
