// Six-factor package scope scoring (product-spec §5.6, ADR-052).
//
// Pure integer formula: every factor is normalized to `0..=100` percent, and
// the integer weights `30/20/15/15/10/10` (sum 100) multiply percentages to
// produce basis points directly (`10000` bps = `100%`), so no float rounding
// ever enters `scope.json.scores`.

///|
priv struct ScopeScoreContext {
  max_fan_in : Int64
  max_size_bytes : Int64
  max_churn : Int64
  churn_counts : Array[(String, Int64)]
}

///|
/// Canonicalize caller-supplied churn counts: clamp negatives to zero, sum
/// duplicate package roots (commutative, hence permutation-invariant) and sort
/// by package root string.
fn normalize_churn_counts(
  raw : Array[(String, Int64)],
) -> Array[(String, Int64)] {
  let acc : Array[(String, Int64)] = []
  for pair in raw {
    let key = pair.0
    let value = if pair.1 < 0L { 0L } else { pair.1 }
    let mut found = false
    let mut i = 0
    while i < acc.length() {
      if acc[i].0 == key {
        acc[i] = (key, acc[i].1 + value)
        found = true
        break
      }
      i = i + 1
    }
    if !found {
      acc.push((key, value))
    }
  }
  acc.sort_by(fn(a : (String, Int64), b : (String, Int64)) -> Int32 {
    a.0.lexical_compare(b.0)
  })
  acc
}

///|
fn score_percent(value : Int64, max_value : Int64) -> Int32 {
  if value <= 0L || max_value <= 0L {
    return 0
  }
  let scaled = value * 100L / max_value
  if scaled < 0L {
    0
  } else if scaled > 100L {
    100
  } else {
    scaled.to_int()
  }
}

///|
fn scope_score_context(
  snapshot : @model.Snapshot,
  graph : @graph.PackageGraph,
  churn_counts : Array[(String, Int64)],
) -> ScopeScoreContext {
  let mut max_fan_in = 0L
  for fi in graph.fan_in() {
    let c = fi.count().to_int64()
    if c > max_fan_in {
      max_fan_in = c
    }
  }
  let mut max_size_bytes = 0L
  for node in graph.nodes() {
    let b = bytes_in_root(snapshot, node.root())
    if b > max_size_bytes {
      max_size_bytes = b
    }
  }
  let mut max_churn = 0L
  for pair in churn_counts {
    let v = if pair.1 < 0L { 0L } else { pair.1 }
    if v > max_churn {
      max_churn = v
    }
  }
  { max_fan_in, max_size_bytes, max_churn, churn_counts: churn_counts.copy(), }
}

///|
fn churn_for_root(ctx : ScopeScoreContext, root_str : String) -> Int64 {
  for pair in ctx.churn_counts {
    if pair.0 == root_str {
      return pair.1
    }
    if pair.0 > root_str {
      return 0L
    }
  }
  0L
}

///|
fn scope_score_lower(text : String) -> String {
  let buf = StringBuilder()
  for c in text {
    let code = c.to_int()
    if code >= 65 && code <= 90 {
      buf.write_char((code + 32).unsafe_to_char())
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
/// Public-API heuristic on path segments relative to the package root:
/// directory segments must not be `internal`/`private` (case-insensitive), and
/// the file name must not start with `_` or `test_` nor contain `_test.`.
fn is_public_api_source_segments(rel : Array[String]) -> Bool {
  let n = rel.length()
  if n == 0 {
    return false
  }
  let mut i = 0
  while i < n - 1 {
    let dir = scope_score_lower(rel[i])
    if dir == "internal" || dir == "private" {
      return false
    }
    i = i + 1
  }
  let file = scope_score_lower(rel[n - 1])
  if file.has_prefix("_") || file.has_prefix("test_") {
    return false
  }
  file.split("_test.").count() <= 1
}

///|
fn entry_fan_in(graph : @graph.PackageGraph, root_str : String) -> Int64 {
  for fi in graph.fan_in() {
    if fi.root().to_string() == root_str {
      let c = fi.count().to_int64()
      return if c > 0L { c } else { 0L }
    }
  }
  0L
}

///|
fn entry_is_entrypoint(
  graph : @graph.PackageGraph,
  root : @graph.PackagePath,
) -> Int32 {
  match graph.find_node(root) {
    Some(node) =>
      match node.entry() {
        Some(_) => 100
        None => 0
      }
    None => 0
  }
}

///|
/// Compute the six-factor score in basis points (`0..=10000`):
/// `30*fan_in + 20*entrypoint + 15*public_api + 15*doc_gap + 10*size + 10*churn`.
fn scope_score_bps_of(
  ctx : ScopeScoreContext,
  snapshot : @model.Snapshot,
  graph : @graph.PackageGraph,
  root : @graph.PackagePath,
) -> Int32 {
  let root_str = root.to_string()
  let prefix = root_str + "/"
  let root_segs : Int32 = if root_str.length() == 0 {
    0
  } else {
    root_str.split("/").count()
  }
  let mut src_files : Int64 = 0L
  let mut public_files : Int64 = 0L
  let mut src_bytes : Int64 = 0L
  let mut doc_bytes : Int64 = 0L
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    let p = entry.path().to_string()
    let under = if root_str.length() == 0 {
      true
    } else {
      p == root_str || p.has_prefix(prefix)
    }
    if !under {
      continue
    }
    let kind = entry.kind()
    if kind == @model.FileKind::Source {
      src_bytes = src_bytes + entry.size().to_int64()
      src_files = src_files + 1L
      let segs : Array[String] = []
      for raw in p.split("/") {
        segs.push(raw.to_owned())
      }
      let rel : Array[String] = []
      for i in root_segs..<segs.length() {
        rel.push(segs[i])
      }
      if is_public_api_source_segments(rel) {
        public_files = public_files + 1L
      }
    } else if kind == @model.FileKind::Documentation {
      doc_bytes = doc_bytes + entry.size().to_int64()
    }
  }
  let fan_in_pct = score_percent(entry_fan_in(graph, root_str), ctx.max_fan_in)
  let entry_pct = entry_is_entrypoint(graph, root)
  let public_pct = if src_files <= 0L {
    0
  } else {
    score_percent(public_files, src_files)
  }
  let doc_gap_pct = if src_bytes + doc_bytes <= 0L {
    0
  } else {
    let denom = src_bytes + doc_bytes
    let gap = 100L - doc_bytes * 100L / denom
    if gap < 0L {
      0
    } else if gap > 100L {
      100
    } else {
      gap.to_int()
    }
  }
  let size_pct = score_percent(
    bytes_in_root(snapshot, root),
    ctx.max_size_bytes,
  )
  let churn_pct = score_percent(churn_for_root(ctx, root_str), ctx.max_churn)
  30 * fan_in_pct +
  20 * entry_pct +
  15 * public_pct +
  15 * doc_gap_pct +
  10 * size_pct +
  10 * churn_pct
}
