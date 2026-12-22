// Context-build index (ADR-033 Phase 1 P0).
//
// `build_page_context` used to re-scan every chunk per page, re-tokenize chunk
// paths/headings per page, re-run `has_public_symbol` per page and call
// `PagePlan::has_split_children` (which scans the whole plan) for every chunk.
// This cache precomputes all page-independent work once per run and provides
// the exact same page-scope predicates as `path_in_page_scope` without the
// quadratic plan scan. Output order, scores, selected evidence ids and scan
// statistics are preserved byte-for-byte.

///|
priv struct PreparedChunk {
  chunk : @retrieval.Chunk
  path : String
  path_tokens : Array[String]
  heading_tokens : Array[String]
  has_public_symbol : Bool
  base : String
  is_manifest : Bool
  is_doc : Bool
  repo_path : @model.RepoPath?
}

///|
priv struct ContextCache {
  chunks : Array[PreparedChunk]
  first_line_chunks : Array[PreparedChunk]
  eligible_paths : Array[String]
  eligible : @hashmap.HashMap[String, Unit]
  split_children_by_root : @hashmap.HashMap[String, Array[String]]
  scope_paths : @hashmap.HashMap[String, Array[String]]
  scope_sets : @hashmap.HashMap[String, @hashmap.HashMap[String, Unit]]
}

///|
fn context_contains_string(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn build_context_cache(
  plan_result : @plan.PlanResult,
  chunks : Array[@retrieval.Chunk],
  snapshot : @model.Snapshot,
) -> ContextCache {
  let eligible_paths : Array[String] = []
  let eligible : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  for entry in snapshot.entries() {
    if entry.eligible() {
      let path = entry.path().to_string()
      eligible_paths.push(path)
      eligible.set(path, ())
    }
  }
  // Pre-index included split children by package root so the parent scope
  // predicate never scans the whole plan per chunk.
  let split_children_by_root : @hashmap.HashMap[String, Array[String]] = @hashmap.HashMap([],
  )
  for page in plan_result.pages() {
    if page.included() && page.is_split_child() {
      match page.split_segment() {
        Some(seg) => {
          let root = page.package_root().to_string()
          let existing = match split_children_by_root.get(root) {
            Some(values) => values
            None => {
              let values : Array[String] = []
              split_children_by_root.set(root, values)
              values
            }
          }
          if !context_contains_string(existing, seg) {
            existing.push(seg)
          }
        }
        None => ()
      }
    }
  }
  let path_token_cache : @hashmap.HashMap[String, Array[String]] = @hashmap.HashMap([],
  )
  let prepared : Array[PreparedChunk] = []
  let first_line : Array[PreparedChunk] = []
  for chunk in chunks {
    let path = chunk.path()
    if @graph.is_skipped_evidence_path(path) || chunk.text().length() == 0 {
      continue
    }
    let path_tokens = match path_token_cache.get(path) {
      Some(tokens) => tokens
      None => {
        let tokens : Array[String] = []
        for
          token in @retrieval.tokenize(path, @retrieval.TokenPolicy::default()) {
          tokens.push(token.text())
        }
        path_token_cache.set(path, tokens)
        tokens
      }
    }
    let heading_tokens : Array[String] = []
    for heading in chunk.heading_path() {
      for
        token in @retrieval.tokenize(heading, @retrieval.TokenPolicy::default()) {
        heading_tokens.push(token.text())
      }
    }
    let base = path_base_name(path)
    let is_manifest = match @graph.ManifestKind::from_file_name(base) {
      Some(_) => true
      None => false
    }
    let is_doc = is_doc_path(path) || chunk.kind() == @retrieval.ChunkKind::Doc
    let repo_path = match @model.RepoPath::parse(path) {
      Ok(p) => Some(p)
      Err(_) => None
    }
    let item = PreparedChunk::{
      chunk,
      path,
      path_tokens,
      heading_tokens,
      has_public_symbol: has_public_symbol(chunk.text()),
      base,
      is_manifest,
      is_doc,
      repo_path,
    }
    prepared.push(item)
    if chunk.start_line() == 1 {
      first_line.push(item)
    }
  }
  ContextCache::{
    chunks: prepared,
    first_line_chunks: first_line,
    eligible_paths,
    eligible,
    split_children_by_root,
    scope_paths: @hashmap.HashMap([]),
    scope_sets: @hashmap.HashMap([]),
  }
}

///|
/// Cached equivalent of `path_in_page_scope` (ADR-013). Uses the pre-indexed
/// split children map instead of scanning `PlanResult::pages()`.
fn path_in_page_scope_cached(
  cache : ContextCache,
  plan : @plan.PlanResult,
  page : @plan.PagePlan,
  path : String,
) -> Bool {
  let root = page.package_root().to_string()
  if page.is_split_child() {
    match page.split_segment() {
      Some(seg) => {
        let child_root = root + "/" + seg
        if path == child_root || path.has_prefix(child_root + "/") {
          return true
        }
        if root.length() > 0 && path.has_prefix(root + "/") {
          let rest = path[root.length() + 1:].to_owned()
          match rest.find("/") {
            None => return true
            Some(_) => return false
          }
        }
        return false
      }
      None => return path_under_root(path, root)
    }
  }
  let _ = plan
  match cache.split_children_by_root.get(root) {
    Some(segs) =>
      for seg in segs {
        let child_root = root + "/" + seg
        if path == child_root || path.has_prefix(child_root + "/") {
          return false
        }
      }
    None => ()
  }
  path_under_root(path, root)
}

///|
/// Eligible snapshot paths in `page`'s scope, in snapshot order, plus the
/// cached membership set. Built once per page.
fn ensure_scope_entries(
  cache : ContextCache,
  plan : @plan.PlanResult,
  page : @plan.PagePlan,
) -> (Array[String], @hashmap.HashMap[String, Unit]) {
  let page_id = page.page_identity()
  match (cache.scope_paths.get(page_id), cache.scope_sets.get(page_id)) {
    (Some(paths), Some(set)) => (paths, set)
    _ => {
      let paths : Array[String] = []
      let set : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
      for path in cache.eligible_paths {
        if path_in_page_scope_cached(cache, plan, page, path) {
          paths.push(path)
          set.set(path, ())
        }
      }
      cache.scope_paths.set(page_id, paths)
      cache.scope_sets.set(page_id, set)
      (paths, set)
    }
  }
}

///|
fn context_scope_paths(
  cache : ContextCache,
  plan : @plan.PlanResult,
  page : @plan.PagePlan,
) -> Array[String] {
  let (paths, _) = ensure_scope_entries(cache, plan, page)
  paths
}

///|
fn context_scope_set(
  cache : ContextCache,
  plan : @plan.PlanResult,
  page : @plan.PagePlan,
) -> @hashmap.HashMap[String, Unit] {
  let (_, set) = ensure_scope_entries(cache, plan, page)
  set
}
