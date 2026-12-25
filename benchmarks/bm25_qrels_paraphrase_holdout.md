# BM25 独立纯释义查询 holdout（ADR-058）

- 查询文件：`benchmarks/bm25_qrels_paraphrase_holdout.json`
- SHA256：`451cb4418ff934c2cde7ea3babfb432f319a659f603fa74ac04188ed591970dc`
- 创建：2026-12-25，在运行这 12 条查询的检索结果之前定义；语料为当前 `.moonwiki/index/bm25`（1710 块，`content_digest=fnv1a32:5ed9cf6e`，实测匹配）。
- 定义：12 条 `natural-language-zh`，目标按源码语义选择（path-only relevance）；每条查询的 token 与其 target 路径 token 及 target 文件所有索引块 token 均零交集（按索引 token policy 验证）。它补齐 ADR-056 的同集诊断子集，但仍与旧查询同语料、由开发者编写而非盲测，也不是新仓库。

## 结果

| profile | query_count | Recall@1 | Recall@5 | Recall@10 | MRR@10 | SpanHit@5 | SpanHit@10 |
|---|---:|---:|---:|---:|---:|---:|---:|
| baseline | 12 | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% |
| path-code | 12 | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% | 0.00% |

12 条全部被报告的 `paraphrase_subset` 选中。两种确定性 profile 均无法命中任何 target；这说明纯词法 BM25 在零词面重叠的纯释义查询上存在明确短板，但**不足以直接触发 `--embed`**（样本为同语料、开发者构造、非盲、全中文；ADR-049 仍 No-Go，六 `model.*` 键不变）。下一步需要真实用户查询样本或先预注册的更大 holdout 才能评估 embedding 的收益与成本。

## 复现

```bash
moon run src/eval -- --mode bm25-qrels --index-dir .moonwiki/index/bm25 \
  --qrels-file benchmarks/bm25_qrels_paraphrase_holdout.json --bm25-profile baseline
moon run src/eval -- --mode bm25-qrels --index-dir .moonwiki/index/bm25 \
  --qrels-file benchmarks/bm25_qrels_paraphrase_holdout.json --bm25-profile path-code
```

结果 JSON 见 `benchmarks/bm25_qrels_paraphrase_holdout_baseline.json` 与 `benchmarks/bm25_qrels_paraphrase_holdout_path_code.json`。
