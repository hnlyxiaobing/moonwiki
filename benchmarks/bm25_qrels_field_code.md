# BM25 qrels 相关性基线（ADR-044）

> 结果绑定 HEAD `7856e20` 语料排除 `benchmarks/bm25_qrels*` 后的隔离快照（1899 块，`fnv1a32:d42545f9`）；历史 qrels 行号仍绑定旧语料（16/50 越界），SpanHit 仅参考；不改变历史 `bm25_qrels.md`/`bm25_qrels_path_code.md` 记录。

- 检索器：BM25（`core/retrieval` 预建索引，`search` 取全量候选排序，文件级指标在去重路径全序上计算，SpanHit 在原始 top-K 块上判定）
- 排序配置：field-code (path BM25 1.0 + test prior 0.5 + heading/symbol/exact path/error phrase; ADR-076)
- 指标：`core/retrieval/qrels_metrics.mbt` 文件级 Recall@1/5/10（路径去重后计算）与 MRR@10（首个相关文件倒数排名，cutoff 10）、span hit rate@5/10（原始 top-K 块中命中任一目标行区间的查询比例）
- 索引块数：1899
- 索引 `content_digest`：`fnv1a32:d42545f9`
- qrels 声明 `content_digest`：`fnv1a32:5ed9cf6e`
- 数据集：`benchmarks/bm25_qrels.json`（60 条查询，6 类）
- 复现命令（离线、无网络、无模型调用）：`moon run src/eval -- --mode bm25-qrels --index-dir .moonwiki/index/bm25 --qrels-file benchmarks/bm25_qrels.json --markdown`

## 总体指标

| 范围 | Recall@1 | Recall@5 | Recall@10 | MRR@10 | SpanHit@5 | SpanHit@10 |
|---|---|---|---|---|---|---|
| overall (n=60) | 80.00% | 81.67% | 81.67% | 80.83% | 66.67% | 68.33% |

## 纯释义子集（零词面重叠 NL 查询）

- 定义：`natural-language-*` 查询的 token 与全部 target 路径 token、target 文件所有索引块 token 均无交集；仅作诊断，不是独立 holdout。
- 查询数：4；id：`nl-zh-manual_edit`, `nl-zh-model_cache`, `nl-zh-retry`, `nl-zh-symbol_graph`

| 范围 | Recall@1 | Recall@5 | Recall@10 | MRR@10 | SpanHit@5 | SpanHit@10 |
|---|---|---|---|---|---|---|
| paraphrase (n=4) | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% |

## 按查询类型

| query_type | Recall@1 | Recall@5 | Recall@10 | MRR@10 | SpanHit@5 | SpanHit@10 |
|---|---|---|---|---|---|---|
| natural-language-en (n=10) | 90.00% | 90.00% | 90.00% | 90.00% | 70.00% | 70.00% |
| natural-language-zh (n=10) | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% |
| concept (n=10) | 90.00% | 100.00% | 100.00% | 95.00% | 70.00% | 80.00% |
| symbol (n=10) | 100.00% | 100.00% | 100.00% | 100.00% | 80.00% | 80.00% |
| path (n=10) | 100.00% | 100.00% | 100.00% | 100.00% | 100.00% | 100.00% |
| error-string (n=10) | 100.00% | 100.00% | 100.00% | 100.00% | 80.00% | 80.00% |

## 逐查询结果

| id | type | Recall@1 | Recall@5 | Recall@10 | RR@10 | SpanHit@10 | top-1 文件 |
|---|---|---|---|---|---|---|---|
| `nl-en-bm25_store` | natural-language-en | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/bm25_store.mbt` |
| `nl-en-budget` | natural-language-en | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `benchmarks/real_model_runs.schema.json` |
| `nl-en-citation_audit` | natural-language-en | 100% | 100.00% | 100.00% | 100.00% | 0.00% | `src/core/document/rendered_citations.mbt` |
| `nl-en-manual_edit` | natural-language-en | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/usecases/update.mbt` |
| `nl-en-model_cache` | natural-language-en | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/model_cache.mbt` |
| `nl-en-plan_shrink` | natural-language-en | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/plan/shrink.mbt` |
| `nl-en-retry` | natural-language-en | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/runner/retry.mbt` |
| `nl-en-symbol_graph` | natural-language-en | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/symbol_graph.mbt` |
| `nl-en-tokenize_cjk` | natural-language-en | 100% | 100.00% | 100.00% | 100.00% | 0.00% | `src/core/retrieval/token.mbt` |
| `nl-en-worker_ipc` | natural-language-en | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/worker.mbt` |
| `nl-zh-bm25_store` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/product-spec.md` |
| `nl-zh-budget` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/system-architecture.md` |
| `nl-zh-citation_audit` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/product-spec.md` |
| `nl-zh-manual_edit` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/system-architecture.md` |
| `nl-zh-model_cache` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/system-architecture.md` |
| `nl-zh-plan_shrink` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/product-spec.md` |
| `nl-zh-retry` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/system-architecture.md` |
| `nl-zh-symbol_graph` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/decisions.md` |
| `nl-zh-tokenize_cjk` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/product-spec.md` |
| `nl-zh-worker_ipc` | natural-language-zh | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | `docs/system-architecture.md` |
| `concept-bm25_store` | concept | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/bm25_store.mbt` |
| `concept-budget` | concept | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/runner/budget.mbt` |
| `concept-citation_audit` | concept | 100% | 100.00% | 100.00% | 100.00% | 0.00% | `src/core/document/rendered_citations.mbt` |
| `concept-manual_edit` | concept | 0.00% | 100.00% | 100.00% | 50.00% | 0.00% | `scripts/m4_offline_matrix.mbtx` |
| `concept-model_cache` | concept | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/model_cache.mbt` |
| `concept-plan_shrink` | concept | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/plan/shrink.mbt` |
| `concept-retry` | concept | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/runner/retry.mbt` |
| `concept-symbol_graph` | concept | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/symbol_graph.mbt` |
| `concept-tokenize_cjk` | concept | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/token.mbt` |
| `concept-worker_ipc` | concept | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/worker.mbt` |
| `sym-bm25_store` | symbol | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/bm25_store.mbt` |
| `sym-budget` | symbol | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/runner/budget.mbt` |
| `sym-citation_audit` | symbol | 100% | 100.00% | 100.00% | 100.00% | 0.00% | `src/core/document/rendered_citations.mbt` |
| `sym-manual_edit` | symbol | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/usecases/update.mbt` |
| `sym-model_cache` | symbol | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/model_cache.mbt` |
| `sym-plan_shrink` | symbol | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/plan/shrink.mbt` |
| `sym-retry` | symbol | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/runner/retry.mbt` |
| `sym-symbol_graph` | symbol | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/symbol_graph.mbt` |
| `sym-tokenize_cjk` | symbol | 100% | 100.00% | 100.00% | 100.00% | 0.00% | `src/core/retrieval/token.mbt` |
| `sym-worker_ipc` | symbol | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/worker.mbt` |
| `path-bm25_store` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/bm25_store.mbt` |
| `path-budget` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/runner/budget.mbt` |
| `path-citation_audit` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/document/rendered_citations.mbt` |
| `path-manual_edit` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/usecases/update.mbt` |
| `path-model_cache` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/model_cache.mbt` |
| `path-plan_shrink` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/plan/shrink.mbt` |
| `path-retry` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/runner/retry.mbt` |
| `path-symbol_graph` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/symbol_graph.mbt` |
| `path-tokenize_cjk` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/token.mbt` |
| `path-worker_ipc` | path | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/worker.mbt` |
| `err-bm25_store` | error-string | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/bm25_store.mbt` |
| `err-budget` | error-string | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/runner/budget.mbt` |
| `err-citation_audit` | error-string | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/document/rendered_citations.mbt` |
| `err-manual_edit` | error-string | 100% | 100.00% | 100.00% | 100.00% | 0.00% | `src/app/usecases/update.mbt` |
| `err-model_cache` | error-string | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/model_cache.mbt` |
| `err-plan_shrink` | error-string | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/plan/shrink.mbt` |
| `err-retry` | error-string | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/app/runner/retry.mbt` |
| `err-symbol_graph` | error-string | 100% | 100.00% | 100.00% | 100.00% | 0.00% | `src/core/retrieval/symbol_graph.mbt` |
| `err-tokenize_cjk` | error-string | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/core/retrieval/token.mbt` |
| `err-worker_ipc` | error-string | 100% | 100.00% | 100.00% | 100.00% | 100.00% | `src/api/session/worker.mbt` |

