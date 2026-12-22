# MoonWiki 离线性能基线（ADR-033 Phase 0）

本文件记录 **同机离线** 的 `context` / `index export` 基线、复现方法与度量模板。
所有数字都是本机实测（Windows x86_64，host `2026-12-22`，工作区快照基线
`5bad05d` 之前未提交文档变更不影响二进制），不是真实模型延迟，也不得与真实
provider 墙钟混用。未在本机复现的仓库/指标明确标为 `unverified`。

## 1. 可复现夹具与命令

固定离线夹具由脚本生成（不联网、不调模型）：

```sh
moon run scripts/perf_fixtures.mbtx -- <out-root>
# 每个夹具目录需为独立目录/Git 仓库（在仓库内生成时执行一次 git init + commit，
# 这样 GitAccess 不会向上解析到父仓库根）：
#   git -C <out-root>/three_pkg init && git -C <out-root>/three_pkg add . && git -C <out-root>/three_pkg commit -m fixture
```

- `three_pkg`：3 个 MoonBit 包 + 根 `moon.mod` / README（小仓）；
- `synth_1k` / `synth_2k` / `synth_4k`：确定性合成包树（250/500/1000 个包，
  每包 4 个 `.mbt` + `moon.pkg` + README，实际 eligible 文件数见下表），
  不调大 `max_files=50000` / `max_total_bytes=1GiB` 默认上限；
- 自仓：`D:/MoonBit/moonwiki`，固定 commit `5bad05d`（HEAD），`repository.exclude=[".qoder/**"]`；
- `gin` / `redis` 固定 commit（`fb80bbdc...` / `41eb2cb3...`）本机无受控本地副本，
  本次未测，标 `unverified`；不伪造数字。

阶段计时/索引导出计时通过新增的离线 profiler 获取：

```sh
moon run src/eval --mode perf --fixture <repo-path>
```

`--mode perf` 使用真实 `git`/local 快照与默认离线 model（空录制脚本，页面模型调用
立即失败、零网络），因此 `source/snapshot/graph/plan/context` 阶段真实执行；输出
一行 JSON：`phases_ms`（来自事件时间戳）、`index_export_ms`（新增 facade 调用前后
单调时钟）、`eligible_files`、`chunks_total`、`pages_started`、`model_attempts`。
`eval` 仅由开发/门禁工具使用，不进入产品依赖闭包；不读取真实模型或网络。

## 2. 基线记录（2026-12-22，单次代表性测量）

| 目标 | eligible | chunks | 计划页 | source | snapshot | graph | plan | context | generate | index export | generate 调用合计 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `three_pkg` | 11 | 11 | 4 | 375 ms | 0 ms | 203 ms | 0 ms | 16 ms | 0 ms | 187 ms | 594 ms |
| 自仓 `HEAD 5bad05d` | 542 | 1,647 | 18 | 375 ms | 16 ms | 531 ms | 31 ms | **4,000 ms** | 16 ms | **3,906 ms** | 5,016 ms |
| `synth_4k` | 6,002 | 6,002 | 25 | 515 ms | 250 ms | 11,969 ms | 3,313 ms | **82,359 ms** | 3,234 ms | 1,937 ms | 114,422 ms |

说明：`generate` 阶段在本 profiler 中是空模型脚本的快速失败（不是真实模型耗时）；
`index export` 为 `Session::export_index` 的完整 prepare → manifest → snapshot →
读取/chunk → BM25 序列化耗时；同机重复测量存在系统抖动，A/B 必须同配置同机对比
并取多次中位数（见 §4 模板）。synth_1k/2k 与外部 gin/redis 本次未完成完整测量
（`unverified`）。

## 3. Phase 0 profile 结论与 Phase 1 优化清单/优先级

实测事实：

1. **`context` 是零模型路径最大热点**：自仓 4.0s / 18 页；`synth_4k`（6,002
   eligible，25 页）高达 **82.4s**，远超线性增长，存在明显 O(页面 × chunk ×
   计划页) 断崖。代码定位：`build_page_context` 对每页遍历全部 chunks 调
   `path_in_page_scope`；其对非 split 父页调用 `PagePlan::has_split_children`，
   每次扫描完整 `PlanResult.pages()`（`src/core/plan/split.mbt:240-249`），在
   大量包/页时退化；同时对每页每个候选重复 tokenize path/heading、重复
   `has_public_symbol` 文本扫描、重复线性 `snapshot_has_eligible_path`（
   `src/app/usecases/generate.mbt:1361-1371`）与安全扫描/系统图锚点扫描。
   `graph` 11.9s / `plan` 3.3s 也随包数增长但对总耗时占比低于 context。
2. **`index export` 是第二热点**：自仓 3.9s（近 10 倍于 `three_pkg` 0.19s），
   主因是 `mw generate` 发布阶段再次 `git.prepare → manifest → snapshot →
   逐文件 read/chunk → BM25`，而 generate 已构建同一份 chunks/BM25。A/B 目标：
   复用共享物化后自仓 `index export` 显著下降且四个索引文件字节与分步路径完全一致。
3. **`synth_4k` index export 仅 1.9s**：说明读取/chunk/BM25 本身在批量路径已有
   较好常数（native bulk/cache），优化重点应放在 `context` 的重复扫描与
   `index export` 的重复构建，而不是无证据改写 Git 批量读取（保持现状）。
4. **线性查找/字符串构建**：`find_blob`、`find_entry_by_id`、`WorkspaceState::to_json`
   等未在本基线中形成独立可测热点，Phase 1 只在 profile/规模回归证明命中时改，
   不做无 profile 的全面改写（记录为未变更项）。

Phase 1 实施优先级（按收益）：

- **P0-1** `build_page_context` 索引化：预构建 `ContextCache`（跳过路径/空文本
  过滤后的 chunk 元数据、path/heading token 缓存、`has_public_symbol` 每 chunk
  一次、eligible snapshot path HashMap、split-children 索引）、一次扫描
  `snapshot_has_eligible_path`、系统图锚点只构建一次；保持输出选择/排序/去重/
  证据 id/安全统计/阶段事件完全一致。
- **P0-2** `index export` 共享物化：additive session 入口复用 chunks/BM25；
  设置内存上界，超限/身份不匹配/非 Git 本地目录回退现有分步路径；输出
  `chunks.jsonl` / `bm25/manifest.json` / `bm25/docs.jsonl` /
  `bm25/postings.jsonl` / `manifest.json` 与现状字节一致。
- **P0-3** 发布写入：仅当新内容与磁盘字节完全一致时跳过写入；仍计算
  `published_page_hash` 并保留人工修改检测/`--force`/journal/state-last 语义。
- **P0-4** 验证：SHA-256/字节/错误码/事件顺序等价性测试；1k/2k/4k/8k 规模回归
  近线性；同配置 A/B 记录到本文件。

## 3.1 Phase 1 P0 优化实测 A/B（同机，2026-12-22）

已实施（均有等价性/回退测试）：

- **context 索引化**：`ContextCache`（逐 chunk 预计算 path/heading token、`has_public_symbol`、路径元数据与 RepoPath；eligible snapshot 路径 HashMap；split-children 根索引；按页缓存 scope 路径集合）替代每页重复扫描/tokenize/`has_split_children` 全计划扫描；
  `other_modules` 的 `om_owner_root` 线性扫描改为 root 索引 + 前缀查找，摘要收集改为一次遍历；
  `symbol_graph` 预构建已知路径 HashMap/目录列表（修复每文件重算目录 + 线性去重/查找的 O(N²)）；安全扫描按 token 起始字符分派（保持精确匹配语义）；系统图锚点集合改为 HashMap。
- **index export 共享物化**：`GenerateReport`/`UpdateReport`/`IncrementalUpdateReport` 携带受上限约束的 `IndexMaterialization`（chunks+BM25+manifest 输入，上限 16,777,216 字符 / 100,000 chunks）；新增 additive `Session::export_index_reusing(options, materialization, rc)`，命中时直接序列化四份索引文件，缺失/身份不匹配/超限回退原分步路径并发出 `index.export.mode`（`mode=shared|fallback`）事件；失效回退不改变 generate 结果。新增 session 测试锁定四文件字节/计数/`bm25_files` 与分步路径一致、None/超限回退一致。
- **发布写入去重**：`publish_artifacts_seam` 仅跳过内容字节与磁盘完全一致的 artifact；state terminal marker 始终写入，hash/人工修改/`--force`/journal/state-last 语义不变；新增 whitebox 测试覆盖相同字节跳过与变更写入。
- **未改动项（无 profile 证据）**：`GitCliAccess::find_blob`/Git blob cache、`Bm25Index::find_entry_by_id`（已是二分）、`WorkspaceState::to_json` 等字符串构建；记录为后续 profile 驱动项，不做无证据改写。

| 目标 | 指标 | Phase 0 基线 | Phase 1 后 | 备注 |
|---|---|---:|---:|---|
| 自仓（HEAD `5bad05d`，545 eligible / 1,659 chunks） | context | 4,000 ms | **3,735 ms** | 分项：chunks_read 313 / symbol 640 / evidence 94 / **bm25 2,266** / cache 62 / page_contexts 360 ms；bm25 为剩余热点 |
| 自仓 | index export（分步） | 3,906 ms | 4,547 ms | 同机抖动；共享物化路径 **687 ms**（~6.6× 下降） |
| 自仓 | 零模型尾部（context+export） | ~7,906 ms | ~4,422 ms | context + 共享 export；约 44% 下降 |
| `synth_4k`（6,002 eligible / 6,002 chunks） | context | **82,359 ms** | **2,094 ms** | 修复 O(页面×chunk×计划页)+symbol O(N²) 断崖（~39×） |
| `synth_4k` | index export 共享路径 | 分步 1,937–12,828 ms | **187 ms** | 共享物化直接序列化；分步路径保留 fallback |
| `synth_1k`（1,502 eligible） | context / 共享 export | — | 328 ms / 47 ms | 规模回归 |
| `synth_2k`（3,002 eligible） | context / 共享 export | — | 781 ms / 109 ms | 增长近线性 |
| `synth_4k` | context / 共享 export | — | 2,094 ms / 187 ms | 增长近线性（context 受 chunks_read/bm25 线性项支配） |

说明：`moon run src/eval --mode perf` 的 `context.begin` mark 位于 context 阶段起点，profile 输出中
其 delta 含前序阶段（已从分项推导中排除）；上述数字为单次代表性同机测量，系统抖动存在，
后续阶段 A/B 继续使用同配置多轮记录。自仓 eligible 数从 542 变为 545 是本次新增测试/脚本文件所致。

## 4. 质量/成本/性能度量模板（后续 Phase 2–4 复用）

每次受控运行或离线 A/B 记录以下字段（ledger/报告现有字段优先，不重复造度量）：

```text
label / phase / commit / date / host
fixture / commit / config_hash / repository.exclude / generator_mode
scale: eligible_files, chunks, planned_pages, written_pages, failed_pages, partial
quality: contract_pass / citation_audit_pass / line_accuracy / assertion_support /
         rubric / placeholder_ratio / source_citation_ratio_bps / strict_validate_exit
cost: input_tokens, output_tokens, total_tokens, committed_cost_cents,
      unknown_attempts, unknown_reserved_tokens, usage_accounting.complete, cost_status,
      cache: attempts/cached/provider calls
performance: phases_ms (source/snapshot/graph/plan/context/generate), index_export_ms,
             pages_wall_ms p50/p95/max, total_elapsed_ms, peak memory (if measured),
             write bytes, git subprocess/read calls (if measured)
failure/recovery: retry_by_class, slot_fallbacks, failure_classes, aborted/cancelled
unverified: 未实测项必须显式列出，不得填假数字
```

**预注册规则**：任何非劣性结论（质量/成本/性能）必须在执行前写下阈值与最小样本量；
事后调阈值无效。本机台账追加使用 `scripts/record_model_run.mbtx`（schema v3
additive 字段：`generation`、`pages[].generation_outcome`、`attempts[].slot_id`、
`reliability.slot_fallbacks`、`performance.phase_share_bps`；旧 v1/v2 记录保持可读）。
