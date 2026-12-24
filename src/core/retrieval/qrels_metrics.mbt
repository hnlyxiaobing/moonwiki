// Pure qrels relevance metrics for retrieval baselines (ADR-044).
//
// File-level Recall@K and Reciprocal Rank@K deduplicate ranked chunk paths so
// that multiple chunks from the same file never inflate recall. Line-range
// relevance is evaluated separately via span hit rate@K over raw top-K chunks.
// All functions are pure and deterministic: no IO, clock or random source.

///|
/// One qrels relevance target: a repository-relative file path, optionally
/// narrowed to an inclusive 1-based line range `[start_line, end_line]`.
pub struct RelevantSpan {
  path : String
  start_line : Int32?
  end_line : Int32?
}

///|
pub fn RelevantSpan::make(
  path : String,
  start_line? : Int32,
  end_line? : Int32,
) -> RelevantSpan {
  RelevantSpan::{ path: normalize_qrels_path(path), start_line, end_line, }
}

///|
pub fn RelevantSpan::path(self : RelevantSpan) -> String {
  self.path
}

///|
pub fn RelevantSpan::start_line(self : RelevantSpan) -> Int32? {
  self.start_line
}

///|
pub fn RelevantSpan::end_line(self : RelevantSpan) -> Int32? {
  self.end_line
}

///|
fn normalize_qrels_path(path : String) -> String {
  let normalized = path.replace_all(old="\\", new="/")
  let n = normalized.length()
  let mut start = 0
  let mut end = n
  while start < end && normalized.at(start) == '/' {
    start += 1
  }
  while end > start && normalized.at(end - 1) == '/' {
    end -= 1
  }
  normalized[start:end].to_owned()
}

///|
/// Match a chunk's `(path, start_line, end_line)` against a relevance target.
///
/// When the target omits `start_line` or `end_line` (or either is non-positive),
/// matching is path-only; otherwise the two inclusive line intervals must
/// overlap. Paths are compared with forward slashes and case-sensitively.
pub fn chunk_matches_span(
  chunk_path : String,
  chunk_start : Int32,
  chunk_end : Int32,
  target : RelevantSpan,
) -> Bool {
  if normalize_qrels_path(chunk_path) != target.path {
    return false
  }
  match (target.start_line, target.end_line) {
    (Some(start), Some(end)) =>
      if start <= 0 || end <= 0 {
        true
      } else {
        chunk_end >= start && chunk_start <= end
      }
    _ => true
  }
}

///|
/// Deduplicate ranked paths preserving first-seen rank order.
pub fn dedupe_ranked_paths(ranked_paths : Array[String]) -> Array[String] {
  let seen : Map[String, Bool] = Map([])
  let out : Array[String] = []
  for p in ranked_paths {
    let norm = normalize_qrels_path(p)
    if !seen.contains(norm) {
      seen[norm] = true
      out.push(norm)
    }
  }
  out
}

///|
/// Project a ranked chunk list onto its deduplicated file path ranking.
pub fn ranked_paths_of_chunks(chunks : Array[Chunk]) -> Array[String] {
  let raw : Array[String] = []
  for c in chunks {
    raw.push(c.path())
  }
  dedupe_ranked_paths(raw)
}

///|
fn relevant_path_set(relevant_paths : Array[String]) -> Map[String, Bool] {
  let set : Map[String, Bool] = Map([])
  for p in relevant_paths {
    set[normalize_qrels_path(p)] = true
  }
  set
}

///|
/// File-level Recall@K: fraction of distinct `relevant_paths` appearing in the
/// deduplicated top-`k` of `ranked_paths`. Returns 0.0 when `k <= 0` or the
/// relevant set is empty.
pub fn recall_at_k(
  ranked_paths : Array[String],
  relevant_paths : Array[String],
  k : Int32,
) -> Double {
  if k <= 0 {
    return 0.0
  }
  let targets = relevant_path_set(relevant_paths)
  if targets.length() == 0 {
    return 0.0
  }
  let ranked = dedupe_ranked_paths(ranked_paths)
  let limit = if k < ranked.length() { k } else { ranked.length() }
  let mut hits = 0
  let mut i = 0
  while i < limit {
    if targets.contains(ranked[i]) {
      hits += 1
    }
    i += 1
  }
  hits.to_double() / targets.length().to_double()
}

///|
/// Reciprocal rank of the first relevant file within the deduplicated top-`k`
/// of `ranked_paths` (0.0 when none appears in the top-`k`).
pub fn reciprocal_rank_at_k(
  ranked_paths : Array[String],
  relevant_paths : Array[String],
  k : Int32,
) -> Double {
  if k <= 0 {
    return 0.0
  }
  let targets = relevant_path_set(relevant_paths)
  if targets.length() == 0 {
    return 0.0
  }
  let ranked = dedupe_ranked_paths(ranked_paths)
  let limit = if k < ranked.length() { k } else { ranked.length() }
  let mut i = 0
  while i < limit {
    if targets.contains(ranked[i]) {
      return 1.0 / (i + 1).to_double()
    }
    i += 1
  }
  0.0
}

///|
/// Line-range (or path) hit indicator for the top-`k` raw chunks (before path
/// deduplication, because a later chunk of the same file may carry the target
/// line range). Used for the supplementary span hit-rate@K metric.
pub fn span_hit_at_k(
  ranked_chunks : Array[Chunk],
  target : RelevantSpan,
  k : Int32,
) -> Bool {
  if k <= 0 {
    return false
  }
  let limit = if k < ranked_chunks.length() {
    k
  } else {
    ranked_chunks.length()
  }
  let mut i = 0
  while i < limit {
    let c = ranked_chunks[i]
    if chunk_matches_span(c.path(), c.start_line(), c.end_line(), target) {
      return true
    }
    i += 1
  }
  false
}

///|
/// Arithmetic mean of `values` (0.0 for an empty input).
pub fn average(values : Array[Double]) -> Double {
  if values.length() == 0 {
    return 0.0
  }
  let mut sum = 0.0
  for v in values {
    sum += v
  }
  sum / values.length().to_double()
}
