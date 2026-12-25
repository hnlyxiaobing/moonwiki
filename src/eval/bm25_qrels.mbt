// ADR-044 BM25 qrels relevance baseline (file Recall@1/5/10, MRR@10 and
// line-span hit rate@5/10). Pure computation and deterministic rendering:
// no clock, no timestamps, no absolute paths and no network access.

///|
fn bm25_qrels_allowed_types() -> Array[String] {
  [
    "natural-language-en", "natural-language-zh", "concept", "symbol", "path", "error-string",
  ]
}

///|
struct Bm25QrelsQuery {
  id : String
  query_type : String
  query : String
  targets : Array[@retrieval.RelevantSpan]
}

///|
struct Bm25QrelsQueryScore {
  id : String
  query_type : String
  query : String
  relevant_paths : Array[String]
  recall_at_1 : Double
  recall_at_5 : Double
  recall_at_10 : Double
  rr_at_10 : Double
  span_hit_at_5 : Double
  span_hit_at_10 : Double
  top_paths : Array[String]
}

///|
struct Bm25QrelsMetrics {
  recall_at_1 : Double
  recall_at_5 : Double
  recall_at_10 : Double
  mrr_at_10 : Double
  span_hit_at_5 : Double
  span_hit_at_10 : Double
}

///|
struct Bm25QrelsGroupScore {
  name : String
  count : Int32
  metrics : Bm25QrelsMetrics
}

///|
struct Bm25QrelsReport {
  index_chunk_count : Int32
  index_content_digest : String
  expected_content_digest : String
  /// `baseline` (historical text-only BM25) or `path-code` (ADR-055
  /// deterministic path field + test/fixture prior).
  profile : String
  query_count : Int32
  overall : Bm25QrelsMetrics
  /// Zero-lexical-overlap natural-language subset (ADR-049/056): query tokens
  /// have no intersection with any target path token or any indexed chunk
  /// token of the target files. Diagnostic only; not an independent holdout.
  paraphrase_query_count : Int32
  paraphrase_query_ids : Array[String]
  paraphrase_overall : Bm25QrelsMetrics
  by_type : Array[Bm25QrelsGroupScore]
  scores : Array[Bm25QrelsQueryScore]
}

///|
/// Render the deterministic search profile label used in reports.
fn bm25_qrels_profile_label(profile : String) -> String {
  if profile == "path-code" {
    "path-code (path BM25 weight 1.0 + test/fixture prior 0.5; ADR-055)"
  } else {
    "baseline (text-only BM25; ADR-044)"
  }
}

///|
fn bq_field(fields : Map[String, Json], key : String) -> Result[Json, String] {
  match fields.get(key) {
    Some(v) => Ok(v)
    None => Err("missing JSON field: " + key)
  }
}

///|
fn bq_string(value : Json) -> Result[String, String] {
  match value {
    String(s) => Ok(s)
    _ => Err("expected JSON string")
  }
}

///|
fn bq_opt_line(value : Json?) -> Result[Int32?, String] {
  match value {
    None | Some(Null) => Ok(None)
    Some(Number(n, ..)) =>
      if n >= 1.0 && n <= 2147483647.0 && n - n.floor() == 0.0 {
        Ok(Some(n.to_int()))
      } else {
        Err("line number must be a positive integer")
      }
    _ => Err("line number must be a positive integer")
  }
}

///|
fn parse_bm25_qrels(
  text : String,
) -> Result[(String, Array[Bm25QrelsQuery]), String] {
  let root = @json.parse(text) catch { _ => return Err("invalid qrels JSON") }
  let fields = match root {
    Object(m) => m
    _ => return Err("qrels root must be an object")
  }
  let schema = match bq_field(fields, "schema_version") {
    Ok(Number(n, ..)) => n
    _ => return Err("qrels schema_version must be 1")
  }
  if schema != 1.0 {
    return Err("qrels schema_version must be 1")
  }
  let digest = match bq_field(fields, "content_digest") {
    Ok(value) =>
      match bq_string(value) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
    Err(e) => return Err(e)
  }
  let items = match bq_field(fields, "queries") {
    Ok(Array(a)) => a
    _ => return Err("qrels queries must be an array")
  }
  if items.length() == 0 {
    return Err("qrels queries must not be empty")
  }
  let allowed = bm25_qrels_allowed_types()
  let seen_ids : Map[String, Bool] = Map([])
  let queries : Array[Bm25QrelsQuery] = []
  for item in items {
    let qf = match item {
      Object(m) => m
      _ => return Err("qrels query entry must be an object")
    }
    let id = match bq_field(qf, "id") {
      Ok(value) =>
        match bq_string(value) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
      Err(e) => return Err(e)
    }
    if id == "" || seen_ids.contains(id) {
      return Err("qrels id empty or duplicated: " + id)
    }
    seen_ids[id] = true
    let qtype = match bq_field(qf, "query_type") {
      Ok(value) =>
        match bq_string(value) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
      Err(e) => return Err(e)
    }
    if !allowed.contains(qtype) {
      return Err("unknown query_type in " + id + ": " + qtype)
    }
    let query = match bq_field(qf, "query") {
      Ok(value) =>
        match bq_string(value) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
      Err(e) => return Err(e)
    }
    if query == "" {
      return Err("empty query string in " + id)
    }
    let rel_items = match bq_field(qf, "relevant") {
      Ok(Array(a)) => a
      _ => return Err("relevant must be a non-empty array in " + id)
    }
    if rel_items.length() == 0 {
      return Err("relevant must be a non-empty array in " + id)
    }
    let targets : Array[@retrieval.RelevantSpan] = []
    for rel in rel_items {
      let rf = match rel {
        Object(m) => m
        _ => return Err("relevant entry must be an object in " + id)
      }
      let path = match bq_field(rf, "path") {
        Ok(value) =>
          match bq_string(value) {
            Ok(s) => s
            Err(e) => return Err(e)
          }
        Err(e) => return Err(e)
      }
      if path == "" {
        return Err("empty relevant path in " + id)
      }
      let start_line = match bq_opt_line(rf.get("start_line")) {
        Ok(v) => v
        Err(e) => return Err(e + " in " + id)
      }
      let end_line = match bq_opt_line(rf.get("end_line")) {
        Ok(v) => v
        Err(e) => return Err(e + " in " + id)
      }
      targets.push(@retrieval.RelevantSpan::make(path, start_line?, end_line?))
    }
    queries.push({ id, query_type: qtype, query, targets, })
  }
  Ok((digest, queries))
}

///|
fn bq_bps(value : Double) -> Int32 {
  (value * 10000.0).round().to_int()
}

///|
fn bq_average_metrics(rows : Array[Bm25QrelsMetrics]) -> Bm25QrelsMetrics {
  {
    recall_at_1: @retrieval.average(rows.map(fn(r) { r.recall_at_1 })),
    recall_at_5: @retrieval.average(rows.map(fn(r) { r.recall_at_5 })),
    recall_at_10: @retrieval.average(rows.map(fn(r) { r.recall_at_10 })),
    mrr_at_10: @retrieval.average(rows.map(fn(r) { r.mrr_at_10 })),
    span_hit_at_5: @retrieval.average(rows.map(fn(r) { r.span_hit_at_5 })),
    span_hit_at_10: @retrieval.average(rows.map(fn(r) { r.span_hit_at_10 })),
  }
}

///|
fn bm25_qrels_metrics_json(m : Bm25QrelsMetrics) -> String {
  "{\"recall_at_1_bps\":" +
  bq_bps(m.recall_at_1).to_string() +
  ",\"recall_at_5_bps\":" +
  bq_bps(m.recall_at_5).to_string() +
  ",\"recall_at_10_bps\":" +
  bq_bps(m.recall_at_10).to_string() +
  ",\"mrr_at_10_bps\":" +
  bq_bps(m.mrr_at_10).to_string() +
  ",\"span_hit_at_5_bps\":" +
  bq_bps(m.span_hit_at_5).to_string() +
  ",\"span_hit_at_10_bps\":" +
  bq_bps(m.span_hit_at_10).to_string() +
  "}"
}

///|
fn bq_insert_metric_fields(prefix : String, m : Bm25QrelsMetrics) -> String {
  let tail = bm25_qrels_metrics_json(m)
  // Strip outer braces and append after prefix (prefix must end with ',').
  let inner = tail[1:tail.length() - 1].to_owned()
  prefix + inner
}

///|
fn bm25_qrels_markdown_pct(value : Double) -> String {
  let bps = bq_bps(value)
  let whole = bps / 100
  let frac = bps % 100
  let frac_s = if frac < 10 { "0" + frac.to_string() } else { frac.to_string() }
  whole.to_string() + "." + frac_s + "%"
}

///|
fn bm25_qrels_md_row(label : String, m : Bm25QrelsMetrics) -> String {
  "| " +
  label +
  " | " +
  bm25_qrels_markdown_pct(m.recall_at_1) +
  " | " +
  bm25_qrels_markdown_pct(m.recall_at_5) +
  " | " +
  bm25_qrels_markdown_pct(m.recall_at_10) +
  " | " +
  bm25_qrels_markdown_pct(m.mrr_at_10) +
  " | " +
  bm25_qrels_markdown_pct(m.span_hit_at_5) +
  " | " +
  bm25_qrels_markdown_pct(m.span_hit_at_10) +
  " |"
}

///|
fn Bm25QrelsReport::to_markdown(self : Bm25QrelsReport) -> String {
  let mut out = "# BM25 qrels 相关性基线（ADR-044）\n\n"
  out = out +
    "- 检索器：BM25（`core/retrieval` 预建索引，`search` 取全量候选排序，文件级指标在去重路径全序上计算，SpanHit 在原始 top-K 块上判定）\n"
  out = out +
    "- 排序配置：" +
    bm25_qrels_profile_label(self.profile) +
    "\n"
  out = out +
    "- 指标：`core/retrieval/qrels_metrics.mbt` 文件级 Recall@1/5/10（路径去重后计算）与 MRR@10（首个相关文件倒数排名，cutoff 10）、span hit rate@5/10（原始 top-K 块中命中任一目标行区间的查询比例）\n"
  out = out + "- 索引块数：" + self.index_chunk_count.to_string() + "\n"
  out = out +
    "- 索引 `content_digest`：`" +
    self.index_content_digest +
    "`\n"
  out = out +
    "- qrels 声明 `content_digest`：`" +
    self.expected_content_digest +
    "`\n"
  out = out +
    "- 数据集：`benchmarks/bm25_qrels.json`（" +
    self.query_count.to_string() +
    " 条查询，6 类）\n"
  out = out +
    "- 复现命令（离线、无网络、无模型调用）：`moon run src/eval -- --mode bm25-qrels --index-dir .moonwiki/index/bm25 --qrels-file benchmarks/bm25_qrels.json --markdown`\n\n"
  out = out + "## 总体指标\n\n"
  out = out +
    "| 范围 | Recall@1 | Recall@5 | Recall@10 | MRR@10 | SpanHit@5 | SpanHit@10 |\n"
  out = out + "|---|---|---|---|---|---|---|\n"
  out = out +
    bm25_qrels_md_row(
      "overall (n=" + self.query_count.to_string() + ")",
      self.overall,
    ) +
    "\n\n"
  out = out + "## 纯释义子集（零词面重叠 NL 查询）\n\n"
  out = out +
    "- 定义：`natural-language-*` 查询的 token 与全部 target 路径 token、target 文件所有索引块 token 均无交集；仅作诊断，不是独立 holdout。\n"
  out = out +
    "- 查询数：" +
    self.paraphrase_query_count.to_string() +
    "；id："
  for i in 0..<self.paraphrase_query_ids.length() {
    if i > 0 {
      out = out + ", "
    }
    out = out + "`" + self.paraphrase_query_ids[i] + "`"
  }
  out = out + "\n\n"
  out = out +
    "| 范围 | Recall@1 | Recall@5 | Recall@10 | MRR@10 | SpanHit@5 | SpanHit@10 |\n"
  out = out + "|---|---|---|---|---|---|---|\n"
  out = out +
    bm25_qrels_md_row(
      "paraphrase (n=" + self.paraphrase_query_count.to_string() + ")",
      self.paraphrase_overall,
    ) +
    "\n\n"
  out = out + "## 按查询类型\n\n"
  out = out +
    "| query_type | Recall@1 | Recall@5 | Recall@10 | MRR@10 | SpanHit@5 | SpanHit@10 |\n"
  out = out + "|---|---|---|---|---|---|---|\n"
  for g in self.by_type {
    out = out +
      bm25_qrels_md_row(g.name + " (n=" + g.count.to_string() + ")", g.metrics) +
      "\n"
  }
  out = out + "\n## 逐查询结果\n\n"
  out = out +
    "| id | type | Recall@1 | Recall@5 | Recall@10 | RR@10 | SpanHit@10 | top-1 文件 |\n"
  out = out + "|---|---|---|---|---|---|---|---|\n"
  for s in self.scores {
    let r1 = if s.recall_at_1 > 0.999 {
      "100%"
    } else {
      bm25_qrels_markdown_pct(s.recall_at_1)
    }
    let top1 = if s.top_paths.length() > 0 {
      "`" + s.top_paths[0] + "`"
    } else {
      "-"
    }
    out = out +
      "| `" +
      s.id +
      "` | " +
      s.query_type +
      " | " +
      r1 +
      " | " +
      bm25_qrels_markdown_pct(s.recall_at_5) +
      " | " +
      bm25_qrels_markdown_pct(s.recall_at_10) +
      " | " +
      bm25_qrels_markdown_pct(s.rr_at_10) +
      " | " +
      bm25_qrels_markdown_pct(s.span_hit_at_10) +
      " | " +
      top1 +
      " |\n"
  }
  out
}

///|
fn bm25_qrels_per_query_json(s : Bm25QrelsQueryScore) -> String {
  "{\"id\":" +
  json_str(s.id) +
  ",\"query_type\":" +
  json_str(s.query_type) +
  ",\"query\":" +
  json_str(s.query) +
  ",\"relevant_paths\":" +
  json_str_list(s.relevant_paths) +
  ",\"recall_at_1_bps\":" +
  bq_bps(s.recall_at_1).to_string() +
  ",\"recall_at_5_bps\":" +
  bq_bps(s.recall_at_5).to_string() +
  ",\"recall_at_10_bps\":" +
  bq_bps(s.recall_at_10).to_string() +
  ",\"rr_at_10_bps\":" +
  bq_bps(s.rr_at_10).to_string() +
  ",\"span_hit_at_5_bps\":" +
  bq_bps(s.span_hit_at_5).to_string() +
  ",\"span_hit_at_10_bps\":" +
  bq_bps(s.span_hit_at_10).to_string() +
  ",\"top_paths\":" +
  json_str_list(s.top_paths) +
  "}"
}

///|
fn Bm25QrelsReport::to_json(self : Bm25QrelsReport) -> String {
  let mut by_type_json = "["
  for i in 0..<self.by_type.length() {
    if i > 0 {
      by_type_json = by_type_json + ","
    }
    let g = self.by_type[i]
    by_type_json = by_type_json +
      bq_insert_metric_fields(
        "{\"query_type\":" +
        json_str(g.name) +
        ",\"query_count\":" +
        g.count.to_string() +
        ",",
        g.metrics,
      ) +
      "}"
  }
  by_type_json = by_type_json + "]"
  let mut scores_json = "["
  for i in 0..<self.scores.length() {
    if i > 0 {
      scores_json = scores_json + ","
    }
    scores_json = scores_json + bm25_qrels_per_query_json(self.scores[i])
  }
  scores_json = scores_json + "]"
  "{\"schema_version\":1,\"kind\":\"bm25-qrels-baseline\",\"retriever\":\"bm25\"" +
  ",\"search_profile\":" +
  json_str(self.profile) +
  ",\"index_chunk_count\":" +
  self.index_chunk_count.to_string() +
  ",\"index_content_digest\":" +
  json_str(self.index_content_digest) +
  ",\"expected_content_digest\":" +
  json_str(self.expected_content_digest) +
  ",\"index_digest_matches_qrels\":" +
  (self.index_content_digest == self.expected_content_digest).to_string() +
  ",\"query_count\":" +
  self.query_count.to_string() +
  ",\"overall\":" +
  bm25_qrels_metrics_json(self.overall) +
  ",\"paraphrase_subset\":{\"query_count\":" +
  self.paraphrase_query_count.to_string() +
  ",\"query_ids\":" +
  json_str_list(self.paraphrase_query_ids) +
  ",\"overall\":" +
  bm25_qrels_metrics_json(self.paraphrase_overall) +
  "}" +
  ",\"by_query_type\":" +
  by_type_json +
  ",\"queries\":" +
  scores_json +
  "}"
}

///|
/// Operational pure-paraphrase subset (ADR-049/056): a natural-language query
/// whose tokenized terms have zero overlap with every target path token and
/// every indexed chunk token of the target files. This is a diagnostic proxy
/// for lexical-only failure, not an independently collected holdout.
fn bm25_qrels_is_pure_paraphrase(
  index : @retrieval.Bm25Index,
  q : Bm25QrelsQuery,
) -> Bool {
  if q.query_type != "natural-language-en" &&
    q.query_type != "natural-language-zh" {
    return false
  }
  let query_tokens = @retrieval.tokenize(q.query, index.token_policy())
  if query_tokens.length() == 0 {
    return false
  }
  let entries = index.entries()
  for target in q.targets {
    let path_tokens = @retrieval.tokenize(target.path(), index.token_policy())
    for qt in query_tokens {
      for pt in path_tokens {
        if qt.text() == pt.text() {
          return false
        }
      }
    }
    for entry in entries {
      if entry.chunk().path() == target.path() {
        for qt in query_tokens {
          if entry.term_frequency(qt.text()) > 0 {
            return false
          }
        }
      }
    }
  }
  true
}

///|
fn evaluate_bm25_qrels_with_profile(
  index : @retrieval.Bm25Index,
  manifest_text : String,
  expected_digest : String,
  queries : Array[Bm25QrelsQuery],
  profile : String,
) -> Result[Bm25QrelsReport, String] {
  let manifest = @json.parse(manifest_text) catch {
    _ => return Err("invalid manifest.json")
  }
  let index_digest = match manifest {
    Object(m) =>
      match m.get("content_digest") {
        Some(String(s)) => s
        _ => ""
      }
    _ => ""
  }
  let scores : Array[Bm25QrelsQueryScore] = []
  let paraphrase_ids : Array[String] = []
  let paraphrase_metrics : Array[Bm25QrelsMetrics] = []
  for q in queries {
    let tokens = @retrieval.tokenize(q.query, index.token_policy())
    let scored = if profile == "path-code" {
      @retrieval.search_weighted(
        index,
        tokens,
        index.length(),
        @retrieval.Bm25SearchWeights::path_code(),
      )
    } else {
      @retrieval.search(index, tokens, index.length())
    }
    let raw_chunks : Array[@retrieval.Chunk] = scored.map(fn(s) { s.chunk() })
    let ranked_paths = @retrieval.ranked_paths_of_chunks(raw_chunks)
    let relevant_paths : Array[String] = []
    for t in q.targets {
      if !relevant_paths.contains(t.path()) {
        relevant_paths.push(t.path())
      }
    }
    let mut span5 = 0.0
    let mut span10 = 0.0
    for t in q.targets {
      if @retrieval.span_hit_at_k(raw_chunks, t, 5) {
        span5 = 1.0
      }
      if @retrieval.span_hit_at_k(raw_chunks, t, 10) {
        span10 = 1.0
      }
    }
    let top_paths : Array[String] = []
    let mut ti = 0
    while ti < 10 && ti < ranked_paths.length() {
      top_paths.push(ranked_paths[ti])
      ti += 1
    }
    scores.push({
      id: q.id,
      query_type: q.query_type,
      query: q.query,
      relevant_paths,
      recall_at_1: @retrieval.recall_at_k(ranked_paths, relevant_paths, 1),
      recall_at_5: @retrieval.recall_at_k(ranked_paths, relevant_paths, 5),
      recall_at_10: @retrieval.recall_at_k(ranked_paths, relevant_paths, 10),
      rr_at_10: @retrieval.reciprocal_rank_at_k(
        ranked_paths, relevant_paths, 10,
      ),
      span_hit_at_5: span5,
      span_hit_at_10: span10,
      top_paths,
    })
    if bm25_qrels_is_pure_paraphrase(index, q) {
      paraphrase_ids.push(q.id)
      let row = scores[scores.length() - 1]
      paraphrase_metrics.push({
        recall_at_1: row.recall_at_1,
        recall_at_5: row.recall_at_5,
        recall_at_10: row.recall_at_10,
        mrr_at_10: row.rr_at_10,
        span_hit_at_5: row.span_hit_at_5,
        span_hit_at_10: row.span_hit_at_10,
      })
    }
  }
  let all_metrics = scores.map(fn(s) {
    {
      recall_at_1: s.recall_at_1,
      recall_at_5: s.recall_at_5,
      recall_at_10: s.recall_at_10,
      mrr_at_10: s.rr_at_10,
      span_hit_at_5: s.span_hit_at_5,
      span_hit_at_10: s.span_hit_at_10,
    }
  })
  let by_type : Array[Bm25QrelsGroupScore] = []
  for qt in bm25_qrels_allowed_types() {
    let sub : Array[Bm25QrelsMetrics] = []
    for s in scores {
      if s.query_type == qt {
        sub.push({
          recall_at_1: s.recall_at_1,
          recall_at_5: s.recall_at_5,
          recall_at_10: s.recall_at_10,
          mrr_at_10: s.rr_at_10,
          span_hit_at_5: s.span_hit_at_5,
          span_hit_at_10: s.span_hit_at_10,
        })
      }
    }
    if sub.length() > 0 {
      by_type.push({
        name: qt,
        count: sub.length(),
        metrics: bq_average_metrics(sub),
      })
    }
  }
  Ok({
    index_chunk_count: index.length(),
    index_content_digest: index_digest,
    expected_content_digest: expected_digest,
    profile,
    query_count: scores.length(),
    overall: bq_average_metrics(all_metrics),
    paraphrase_query_count: paraphrase_ids.length(),
    paraphrase_query_ids: paraphrase_ids,
    paraphrase_overall: bq_average_metrics(paraphrase_metrics),
    by_type,
    scores,
  })
}

///|
fn run_bm25_qrels_files_with_profile(
  files : Array[(String, String)],
  qrels_text : String,
  profile : String,
) -> Result[Bm25QrelsReport, String] {
  if profile != "baseline" && profile != "path-code" {
    return Err("unknown bm25 search profile: " + profile)
  }
  let (digest, queries) = match parse_bm25_qrels(qrels_text) {
    Ok(parsed) => parsed
    Err(e) => return Err(e)
  }
  let index = match @retrieval.parse_bm25_index(files) {
    Ok(idx) => idx
    Err(e) => return Err("failed to parse BM25 index: " + e.message())
  }
  let mut manifest = ""
  for pair in files {
    if pair.0 == "manifest.json" {
      manifest = pair.1
    }
  }
  evaluate_bm25_qrels_with_profile(index, manifest, digest, queries, profile)
}
