# MoonWiki 离线性能基线（摘要）

复现：`moon run scripts/perf_fixtures.mbtx` 生成 fixtures；`moon run src/eval --mode perf --fixture <path>`（真实快照+空录制模型，零网络）。

- 2026-12-22 同机单次：自仓 context 4,000→3,735 ms；共享 index export 3,906/4,547→687 ms（零模型尾部 7.9→4.4 s）。`synth_4k` context 82,359→2,094 ms；共享 export 47/109/187 ms（1.5k/3k/6k）。
- 400 混合文件 `index rebuild` 79–81 s→0.9–1.1 s（G-BULK）；Q1 allowed 20≈38.5×（5000 chunks）；审计 release 微基准 152.86 ms/246.15 ms（1000/2000 evidence）。
- 剩余热点：自仓 `build_bm25_index`≈2,266 ms、`synth_4k` graph≈12 s。3000+ 文件、预构建搜索大规模与真实模型延迟/成本 unverified；不得把本机单次结果当行业基准。
