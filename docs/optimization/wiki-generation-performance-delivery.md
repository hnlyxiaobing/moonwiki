# Wiki 生成性能优化：实施记录（第一批）

- 日期：2026-12-14
- 代码基线：`6ad32c5df07ba55b95f55c32166316d1ec60962b`（工作区改动未提交）
- 依据：[对抗性审查报告](wiki-generation-performance-review.md)、[开发方案](wiki-generation-performance-development-plan.md)
- 本文性质：第一批（字节不变组）的实施与验收记录；不代表端到端 100x 已完成
- 结论：已完成 PERF-00 / PERF-01 / PERF-04 / PERF-05 / PERF-06；P0-3、P0-2、P1-2、C0、Q1 按方案门禁未落地，原因与实测依据见 §5.3 / §6

## 1. 一句话结果

发布前 newline 归一化从「4.7 MB 输入约 4730 s 的外推值」变为 **4.65 ms 实测**；`mw index rebuild`
在 1.96 MB 产物夹具上从 **1053.26 s 降到 1.80 s（585x）**，产物字节完全一致；真实仓库（530 文件 /
891 chunks / 5.09 MB `chunks.jsonl`）单次 **50.1 s**，剩余时间由逐文件 Git 子进程主导。

## 2. 已落地改动

| 任务 | 文件 | 改动 | 行为 |
|---|---|---|---|
| PERF-01 | `src/platform/local/text.mbt` | `normalize_newlines` 增加 LF-only 快路径（返回原对象、零拷贝）；CR 存在时用 `StringBuilder` + 切片批量写入做一次线性重建 | 输出字节不变 |
| PERF-04 | `src/api/session/index_export.mbt` | `export_json_escape` / `write_export_json_string` / `write_chunk_json_line` 改为 builder 写入；`chunks.jsonl` 聚合由 `out = out + line` 改为单 builder | 字段顺序、转义规则、LF 结尾、language 首次出现顺序不变 |
| PERF-05 | `src/app/usecases/pipeline.mbt` | 删除 `build_chunks_and_index{,_tracked}`，拆成 `read_chunks_tracked`（chunks + skipped）与 `build_bm25_index` | generate/update/rebuild_index 不再构建后丢弃 BM25；search 显式构建 |
| PERF-05 | `generate.mbt` / `update.mbt` / `index.mbt` / `search.mbt` | 调用点改为 `read_chunks_tracked`；search 追加 `build_bm25_index` | 报告字段、partial 语义、命中与评分不变 |
| PERF-06 | `src/core/retrieval/chunk_split.mbt` | `utf8_len` 由「编码成 `Bytes` 再取长度」改为按 code point 累计 1/2/3/4 字节 | chunk 边界、id、heading_path、text 不变 |
| PERF-00 | `benchmarks/perf_bench.mbt`（新增）、`benchmarks/moon.pkg` | 新增可重复基准：LF-only 1 MB / 4.7 MB、CRLF 64 KB / 4.7 MB、Markdown chunk、CJK chunk | 仅基准，不进产品依赖图 |

测试新增：

- `src/platform/local/text_test.mbt`：CR 边界形状（尾部/连续/混合）、Unicode（CJK、emoji、组合符、C0 控制字符）、
  对旧实现（保留为 oracle）的全组合差分、2000 行 CRLF 大文档、LF-only 不复制（`physical_equal`）。
- `src/api/session/assembly_test.mbt`：引号/反斜杠/制表符/`\u0001`/NUL/CJK/emoji 的 JSONL 转义逐字节断言。
- `src/core/retrieval/chunk_split_wbtest.mbt`（新增）：`utf8_len` 覆盖 1/2/3/4 字节类与混合内容。
- `src/core/retrieval/chunk_test.mbt`：CJK 与代理对（emoji）的字节预算分块断言。

## 3. 验收：门禁

```
moon run scripts/gate.mbtx      # 隔离 TEMP
[WARN] working tree is not clean; commit before shipping   # 本轮改动未提交，仅提示
[PASS] version sync: 0.1.3
[PASS] fmt --check
[PASS] check --deny-warn
[PASS] test                      # Total tests: 1566, passed: 1566, failed: 0
[PASS] dependency audit
[SKIP] coverage ratchet (no --coverage-max given)
[GATE] PASS
```

基线（改动前，同一环境）为 1557 passed；新增 9 个测试。依赖方向未变：`core/retrieval/moon.pkg`
删除了已无消费者的 `encoding/utf8` 导入（`unused_package` 会被 `--deny-warn` 拦截）。

## 4. 验收：字节一致与确定性

固定夹具（`git init` + 确定性文件，见 §7），比较完整索引产物：

| 夹具 | `chunks.jsonl` | 基线 md5 | 新构建 md5 | 结论 |
|---|---:|---|---|---|
| 100 文件（约 250 KB 内容） | 250,613 B | 与新版 `cmp` 无差异 | 与基线相同 | 字节一致 |
| 8 文件（1.96 MB 内容） | 1,964,904 B | `db3f23bcedf2dee0f630628036aaaa45` | `db3f23bcedf2dee0f630628036aaaa45` | 字节一致 |

- `manifest.json` 两次均为 `c0c6b2423c4bb7692f32d1e8ca55b135`。
- 连续两次运行（不同输出目录）字节一致，且与更早一次运行一致 → 确定性保持。
- `mw search "component behaviour"` 的 `--json` 摘要与人类可读输出（命中、顺序、`score=1.0646534843429398`）与基线二进制逐字节相同 → PERF-05 未改变检索结果。
- `mw index rebuild` 在本仓库仍报 `files_indexed: 450 / 530`、`chunk_count: 891`、`partial` 警告：这是 C0（EmptyLanguage）未修复的既有行为，本轮未改动。

## 5. 验收：性能

环境：Windows / native release（`moon build --release`），同一机器、冷启动进程、单次墙钟。
基线二进制为改动前构建的 `mw.exe`（保留副本），夹具与命令相同。

### 5.1 INDEX-LOCAL 端到端

| 夹具 | `chunks.jsonl` | 基线 | 新构建 | 倍数 |
|---|---:|---:|---:|---:|
| 8 文件 / 1.96 MB | 1.96 MB | **1053.26 s**（17m33s） | **1.80 s**（1.78 / 1.80） | **≈585x** |
| 100 文件 / 250 KB | 250 KB | 11.86 s | 9.10 / 9.88 / 12.70 s | 落在噪声内（该夹具被 Git 子进程主导） |
| 本仓库 530 文件 / 891 chunks | 5.09 MB | 未跑完（审查记录为 >796 s 超时） | **50.1 s / 56.3 s** | 只能写下界（>15.9x，对超时口径） |

1.96 MB 夹具是「少量大文件」，Git 读只有 8 次，因此差值几乎全部来自发布前归一化；
100 文件夹具是「多量小文件」，530 次进程创建的固定成本掩盖了归一化收益 —— 这正是 §5.3 的剩余瓶颈。

### 5.2 微基准（`moon bench -p benchmarks --release`）

| 用例 | 结果 |
|---|---|
| `normalize_newlines` LF-only 1 MB | 1.03 ms ± 50.57 µs |
| `normalize_newlines` LF-only 4.7 MB | **4.65 ms ± 80.15 µs** |
| `normalize_newlines` CRLF 64 KB | 183.29 µs ± 40.66 µs |
| `normalize_newlines` CRLF 4.7 MB | **13.57 ms ± 761.20 µs** |
| `chunk_file` Markdown 400 段 | 4.40 ms ± 109.55 µs |
| `chunk_file` CJK 1200 行 | 440.22 µs ± 8.97 µs |

对照：审查报告的外部探针在 1.6 M 字符上测得 539.016 s；按二次模型 4.7 MB ≈ 4730 s（E）。
本轮在 4.7 MB 上直接实测 4.65 ms（LF）/ 13.57 ms（CRLF），满足方案「毫秒级、超过 100 ms 继续 profile」的验收线。

### 5.3 剩余瓶颈（实测归因）

- 本机 `git cat-file blob` 子进程：bash 循环 50 次 11.53 s（≈230 ms/次，其中 no-op 循环 0.44 s）；
  原生 spawn 更快，但按 530 次读取 × 约 85–90 ms 估算，仍占 50 s 总时长中的 45–48 s（E：进程数 × 单次成本推算，
  未对单次原生调用单独计时）。
- 因而 `mw index rebuild` 的剩余墙钟 ≈ 逐文件 Git 读取，而非 chunk / JSONL / 归一化。
  1.96 MB 夹具上 chunk + 序列化 + 归一化 + 发布合计为秒级以下量级（同夹具 1.80 s 总时长，8 次 Git 读）。

## 6. 未落地项与原因（按方案门禁）

| 项 | 状态 | 原因 |
|---|---|---|
| P0-3 Git 批量读取 + `find_blob` HashMap | **未实施** | 需新增 `BulkGitAccess` 契约、`GitCommand` stdin 与原生并发读写（避免管道死锁），属 G-BULK 设计评审范围；方案规定「G-BULK 未过即停止，不得硬改 v2」。本轮未获该裁决，保留逐文件读取。实测依据见 §5.3，收益最大。 |
| P0-2 同次运行 chunks 复用（IndexMaterial） | **未实施** | G-HANDOFF 未裁决；且 `export_index` 当前用 `InventoryPolicy::default_safe()` 重建快照，而 generate 用 CLI/仓库配置策略（`--include/--exclude`、`max_files`、`max_total_bytes`）。窄化运行时两者 chunk 集合不同，直接复用会改变 `chunks.jsonl` 与 `files_eligible`。需先裁决「索引以哪个策略为准」，属预期产物变化。 |
| P1-2 有界模型并发（C=4） | **未实施** | G-MODEL：需先证明同步 HTTP/event-loop bridge 在目标运行时安全重叠（方案 §4.7.1 runtime spike）。未通过前保持串行。 |
| C0 EmptyLanguage（80 文件静默跳过） | **未实施** | 会故意改变 chunks、文件计数、language 列表与提示词，方案要求独立提交 + 独立评审，不得与字节不变组混提。 |
| Q1 按页上下文范围 | **未实施** | 质量实验，非性能等价改动。 |

## 7. 复现方式

```bash
# 门禁（Windows 需隔离 TEMP，避免 _build 锁与 WER）
TEMP="$PWD/_build/tmp-perf" TMP="$PWD/_build/tmp-perf" moon run scripts/gate.mbtx

# 微基准
moon bench -p benchmarks --release

# INDEX-LOCAL 夹具（少量大文件：8 个 2500 行 Markdown）
mkdir -p /tmp/perf-big/docs && cd /tmp/perf-big && git init -q .
for i in $(seq 1 8); do
  { echo "# Chapter $i"; for j in $(seq 1 2500); do
      echo "Line $j of chapter $i carries deterministic prose about component behaviour and evidence."
    done; } > docs/ch$i.md
done
git -c user.email=a@b -c user.name=perf add -A
git -c user.email=a@b -c user.name=perf commit -qm big

mkdir -p /tmp/run && cd /tmp/run
time <build>/mw index rebuild /tmp/perf-big
cmp .moonwiki/index/chunks.jsonl <baseline-run>/.moonwiki/index/chunks.jsonl
```

## 8. 风险与未验证

- **未验证**：真实 provider 的 `generate`/`update` 端到端（开发期禁用真实模型）；CRLF 内容的发布路径只由
  单元测试与差分测试覆盖，未在 CLI 端到端运行中触发（`chunks.jsonl` 始终为 LF）。
- **未验证**：峰值 RSS 未系统采样；本轮改动不延长 chunks 生命周期，理论上不增加峰值，但未给出数字。
- **未验证**：3000+ 文件的超大仓库；本机 Git 子进程成本很高，P0-3 未落地前该场景仍是分钟级。
- **口径风险**：1.96 MB 夹具的 585x 是「归一化主导」场景的倍数，不等于任意仓库的端到端倍数；
  真实仓库因 Git 读取占比高，本轮只体现为「从超时变为 50 s」。
- **兼容性**：全部改动保持公开签名不变（`normalize_newlines` / `chunk_file` / `Session::*`），
  未修改 `api:spi@v2` 与 `api:session@v2` 既有条目；新增仅限包内私有函数、测试与 `benchmarks/`。
