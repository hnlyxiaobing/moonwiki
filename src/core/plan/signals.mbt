// Deterministic DocKind planning signals (ADR-012 §E).
//
// Two mechanisms extend the historical Overview/Architecture/Module mapping
// without breaking the one-page-per-package-root identity:
//
// 1. Package-path specialisation: an aggregate package becomes `Layer`, an
//    entry package `Flow`, an `api`/`sdk` package `Api`.
// 2. Documentation-signal pages: at most one page per non-package kind, scoped
//    to the first eligible signal path. The page's `package_root` is that
//    path, so its evidence scope, tree id and page id stay unique.
//
// Everything here is a pure function of the snapshot and the package graph.

///|
/// Split a repository path into non-empty segments.
fn doc_signal_segments(path : String) -> Array[String] {
  let out : Array[String] = []
  for raw in path.split("/") {
    let seg = raw.trim().to_owned()
    if seg.length() > 0 {
      out.push(seg)
    }
  }
  out
}

///|
/// ASCII-lowercase one segment (keeps non-ASCII unchanged).
fn doc_signal_lower(text : String) -> String {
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
/// Join the first `count` segments (inclusive index `count - 1`).
fn doc_signal_prefix_path(segments : Array[String], count : Int32) -> String {
  let out = StringBuilder()
  let mut i = 0
  while i < count && i < segments.length() {
    if i > 0 {
      out.write_char('/')
    }
    out.write_string(segments[i])
    i = i + 1
  }
  out.to_string()
}

///|
/// True when the lowercased segment is one of `wanted`.
fn doc_signal_segment_in(segment : String, wanted : Array[String]) -> Bool {
  let lower = doc_signal_lower(segment)
  for candidate in wanted {
    if lower == candidate {
      return true
    }
  }
  false
}

///|
/// The documentation-signal root for one path under `kind`, or `None`.
///
/// Directory signals return the directory that owns the signal; file signals
/// return the file path itself (so the page scope is exactly that file).
fn doc_signal_root_for(kind : @document.DocKind, path : String) -> String? {
  let segments = doc_signal_segments(path)
  if segments.length() == 0 {
    return None
  }
  let file = segments[segments.length() - 1]
  let file_lower = doc_signal_lower(file)
  let dirs = segments.length() - 1
  match kind {
    @document.DocKind::Config => {
      let mut i = 0
      while i < dirs {
        if doc_signal_segment_in(segments[i], ["config", "configs", ".config"]) {
          return Some(doc_signal_prefix_path(segments, i + 1))
        }
        i = i + 1
      }
      None
    }
    @document.DocKind::Ops => {
      if doc_signal_segment_in(file_lower, [
          "dockerfile", "makefile", "docker-compose.yml", "docker-compose.yaml",
          "justfile", "procfile",
        ]) {
        return Some(path)
      }
      let mut i = 0
      while i < dirs {
        if doc_signal_segment_in(segments[i], [
            "deploy", "deployment", "ops", "infra", "infrastructure",
          ]) {
          return Some(doc_signal_prefix_path(segments, i + 1))
        }
        i = i + 1
      }
      None
    }
    @document.DocKind::Testing => {
      let mut i = 0
      while i < dirs {
        if doc_signal_segment_in(segments[i], [
            "tests", "test", "__tests__", "testing",
          ]) {
          return Some(doc_signal_prefix_path(segments, i + 1))
        }
        i = i + 1
      }
      None
    }
    @document.DocKind::Glossary =>
      if doc_signal_segment_in(file_lower, [
          "glossary.md", "glossary.mdx", "glossary.rst", "glossary.txt", "glossary.adoc",
        ]) {
        Some(path)
      } else {
        None
      }
    @document.DocKind::Faq =>
      if doc_signal_segment_in(file_lower, [
          "faq.md", "faq.mdx", "faq.rst", "faq.txt", "faq.adoc",
        ]) {
        Some(path)
      } else {
        None
      }
    @document.DocKind::Coverage => {
      let mut i = 0
      while i < dirs {
        if doc_signal_segment_in(segments[i], ["coverage"]) {
          return Some(doc_signal_prefix_path(segments, i + 1))
        }
        i = i + 1
      }
      if doc_signal_segment_in(file_lower, [
          "coverage.md", "coverage.json", "coverage.xml", "lcov.info",
        ]) {
        Some(path)
      } else {
        None
      }
    }
    @document.DocKind::Index => {
      if file == "INDEX.md" {
        return Some(path)
      }
      let mut i = 0
      while i < dirs {
        if doc_signal_segment_in(segments[i], ["docs"]) {
          if file_lower == "index.md" {
            return Some(doc_signal_prefix_path(segments, i + 1))
          }
          return None
        }
        i = i + 1
      }
      None
    }
    _ => None
  }
}

///|
/// Stable priority rank for a documentation-signal page (after the five
/// package ranks, so budget shrinking drops these first).
fn doc_signal_priority(kind : @document.DocKind) -> Int32 {
  match kind {
    @document.DocKind::Config => 6
    @document.DocKind::Ops => 7
    @document.DocKind::Testing => 8
    @document.DocKind::Glossary => 9
    @document.DocKind::Faq => 10
    @document.DocKind::Coverage => 11
    @document.DocKind::Index => 12
    _ => 13
  }
}

///|
/// The documentation-signal kinds the planner can emit, in deterministic
/// priority order.
fn doc_signal_kinds() -> Array[@document.DocKind] {
  [
    @document.DocKind::Config,
    @document.DocKind::Ops,
    @document.DocKind::Testing,
    @document.DocKind::Glossary,
    @document.DocKind::Faq,
    @document.DocKind::Coverage,
    @document.DocKind::Index,
  ]
}

///|
/// Whether an eligible path is under a skipped evidence directory (mirrors
/// the graph helper so signal pages never target fixture/generated trees).
fn doc_signal_path_allowed(path : String) -> Bool {
  !@graph.is_skipped_evidence_path(path)
}

///|
/// Build the documentation-signal pages for this snapshot.
///
/// `existing_roots` are the package roots already in the plan (included or
/// excluded); a signal page never reuses one, so page ids, DAG node ids and
/// evidence scopes stay unique. At most one page per kind is emitted, chosen
/// by the lexicographically smallest matching signal path.
fn document_signal_pages(
  snapshot : @model.Snapshot,
  graph : @graph.PackageGraph,
  existing_roots : Array[String],
  bytes_per_token : Double,
  price_per_1k : Double,
  score_ctx : ScopeScoreContext,
) -> Array[PagePlan] {
  let out : Array[PagePlan] = []
  let used_roots : Array[String] = []
  for existing in existing_roots {
    used_roots.push(existing)
  }
  for kind in doc_signal_kinds() {
    let mut best : String? = None
    for entry in snapshot.entries() {
      if !entry.eligible() {
        continue
      }
      let path = entry.path().to_string()
      if !doc_signal_path_allowed(path) {
        continue
      }
      match doc_signal_root_for(kind, path) {
        Some(root) => {
          if root.length() == 0 {
            continue
          }
          let taken = {
            let mut found = false
            for used in used_roots {
              if used == root {
                found = true
                break
              }
            }
            found
          }
          if taken {
            continue
          }
          best = match best {
            None => Some(root)
            Some(current) =>
              if root < current {
                Some(root)
              } else {
                Some(current)
              }
          }
        }
        None => ()
      }
    }
    match best {
      None => ()
      Some(root) =>
        match @graph.PackagePath::parse(root) {
          Ok(package_root) => {
            let token_estimate = estimate_bounded_page_tokens(
              bytes_in_root(snapshot, package_root),
              ReferencedPackage,
              bytes_per_token,
            )
            out.push(PagePlan::{
              package_root,
              page_kind: ReferencedPackage,
              priority: doc_signal_priority(kind),
              token_estimate,
              cost_estimate_cents: estimate_cost_cents(
                token_estimate, price_per_1k,
              ),
              cost_estimate_micros: estimate_cost_micros(
                token_estimate, price_per_1k,
              ),
              included: true,
              include_reason: "documentation signal: " + kind.to_string(),
              exclude_reason: None,
              doc_kind: kind,
              parent_id: None,
              children: [],
              section_path: kind.to_string() + "/" + root,
              thin: false,
              role: @graph.classify_path_role(root),
              split_segment: None,
              synthetic_index: false,
              scope_score_bps: scope_score_bps_of(
                score_ctx, snapshot, graph, package_root,
              ),
            })
            used_roots.push(root)
          }
          Err(_) => ()
        }
    }
  }
  out
}

///|
/// Number of direct child package roots in the graph (`root` -> `root/x`).
fn doc_signal_direct_child_packages(
  graph : @graph.PackageGraph,
  root : String,
) -> Int32 {
  let prefix = root + "/"
  let mut count = 0
  let seen : Array[String] = []
  for node in graph.nodes() {
    let candidate = node.root().to_string()
    if candidate.length() > prefix.length() && candidate.has_prefix(prefix) {
      let rest = candidate[prefix.length():].to_owned()
      let direct = match rest.find("/") {
        None => true
        Some(_) => false
      }
      if direct {
        let mut duplicate = false
        for existing in seen {
          if existing == candidate {
            duplicate = true
          }
        }
        if !duplicate {
          seen.push(candidate)
          count = count + 1
        }
      }
    }
  }
  count
}

///|
/// Whether a package root carries an `api`/`sdk`-style path segment.
fn doc_signal_has_api_segment(root : String) -> Bool {
  for segment in doc_signal_segments(root) {
    if doc_signal_segment_in(segment, [
        "api", "apis", "sdk", "interface", "interfaces",
      ]) {
      return true
    }
  }
  false
}

///|
/// Deterministic DocKind and section path for one package page (ADR-012 §E).
///
/// Precedence: root Overview, Architecture seed, aggregate Layer, entry Flow,
/// `api`-shaped Api, otherwise Module. Each root still yields exactly one page.
fn package_doc_placement(
  root : String,
  kind : PageKind,
  graph : @graph.PackageGraph,
) -> (@document.DocKind, String) {
  if root.length() == 0 {
    return (@document.DocKind::Overview, "overview")
  }
  match kind {
    Architecture =>
      return (@document.DocKind::Architecture, "architecture/" + root)
    _ => ()
  }
  if doc_signal_direct_child_packages(graph, root) >= 2 {
    return (@document.DocKind::Layer, "layers/" + root)
  }
  match kind {
    Entry => return (@document.DocKind::Flow, "flows/" + root)
    _ => ()
  }
  if doc_signal_has_api_segment(root) {
    return (@document.DocKind::Api, "api/" + root)
  }
  (@document.DocKind::Module, "modules/" + root)
}
