# MoonWiki 离线性能基线（摘要）

复现：`moon run scripts/perf_fixtures.mbtx` 生成 fixtures；`moon run src/eval --mode perf --fixture <path>`（真实快照+空录制模型，零网络）。

- 2026-12-22 同机单次：自仓 context 4,000→3,735 ms；共享 index export 3,906/4,547→687 ms（零模型尾部 7.9→4.4 s）。`synth_4k` context 82,359→2,094 ms；共享 export 47/109/187 ms（1.5k/3k/6k）。
- 400 混合文件 `index rebuild` 79–81 s→0.9–1.1 s（G-BULK）；Q1 allowed 20≈38.5×（5000 chunks）；审计 release 微基准 152.86 ms/246.15 ms（1000/2000 evidence）。
- 剩余热点：自仓 `build_bm25_index`≈2,266 ms、`synth_4k` graph≈12 s。更大规模仓库与真实模型延迟/成本 unverified；不得把本机单次结果当行业基准。
- 2026-12-23/27 同机单次离线大目录检查（`scripts/offline_large_fixture_check.mbtx`，3,005 个 `.mbt` 文件 + `moon.mod`/README 的非 Git 本地目录；`--generator deterministic` 零模型零网络）：2026-12-23 generate 19,108 ms、validate `--strict` 8,639 ms、index rebuild 4,336 ms、prebuilt search 239 ms；2026-12-27 复测 generate ≈3.5 s、validate `--strict` ≈1.1 s、index rebuild ≈1.0 s、prebuilt search 73 ms；全部 exit 0。该结果只证明离线大目录路径可完成，不代表真实模型性能或业务仓库基线。
- 命令说明：`perf_fixtures.mbtx` 需传入输出根目录：`moon run scripts/perf_fixtures.mbtx -- <out-root>`。
- 2026-12-23 同机 release 微基准复测（`moon bench -p benchmarks --release`，13 tests passed）：Q1 full 5000 chunks `452.91 µs ± 9.94 µs` vs allowed-scoped（20 ids）`12.88 µs ± 176.87 ns`（约 35.2×；仅本机单次微基准）；大页面引用审计 `validate_rendered_citations` 200 blocks × 1000 evidence `284.69 ms ± 11.00 ms`、× 2000 evidence `464.89 ms ± 8.98 ms`；PowerShell 采样 `moon bench -p benchmarks -f audit_bench.mbt --release` 子进程峰值工作集 ≈10.4 MiB（Windows 单次，含运行时开销，不代表跨平台/全量进程峰值）。
