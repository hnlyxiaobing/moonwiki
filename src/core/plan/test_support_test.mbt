// Shared blackbox fixtures for core:plan@v1 tests.
// All fixtures abort only on impossible input (compile-time constants).

///|
/// Build a file entry fixture; abort on validation failure (unreachable).
fn test_entry(path : String, size : Int32) -> @model.FileEntry {
  let rp = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(_) => abort("fixture path: " + path)
  }
  match
    @model.FileEntry::make(
      rp,
      size,
      "",
      @model.FileKind::Source,
      "hash-" + path,
      true,
      None,
      @model.Sensitivity::Normal,
    ) {
    Ok(e) => e
    Err(_) => abort("fixture entry: " + path)
  }
}

///|
/// Build a snapshot from path + size pairs.
fn test_snapshot(pairs : Array[(String, Int32)]) -> @model.Snapshot {
  let entries : Array[@model.FileEntry] = []
  for pair in pairs {
    let (p, s) = pair
    entries.push(test_entry(p, s))
  }
  match
    @model.Snapshot::make(
      "snap",
      Some("commit"),
      @model.SourceKind::Git,
      "",
      "pol",
      "man",
      entries,
    ) {
    Ok(s) => s
    Err(_) => abort("fixture snapshot")
  }
}

///|
/// Build a degenerate graph from a list of directories (no manifests, so
/// we get `Directory` nodes with `Low` confidence). Each package gets a
/// distinct filename so only the first one looks like an entry (`main.mbt`).
fn test_graph(paths : Array[String]) -> @graph.PackageGraph {
  let pairs : Array[(String, Int32)] = []
  let mut i : Int32 = 0
  for p in paths {
    let file_name = if i == 0 { "main.mbt" } else { "mod.mbt" }
    let file = if p.length() == 0 { "README.md" } else { p + "/" + file_name }
    pairs.push((file, 100))
    i = i + 1
  }
  let snap = test_snapshot(pairs)
  match @graph.GraphInput::make(snap, []) {
    Ok(input) => @graph.analyze(input)
    Err(_) => abort("fixture graph input")
  }
}

///|
/// Build a ScopeResult via apply_scope with the supplied policy.
fn scope_result(
  graph : @graph.PackageGraph,
  scope : @plan.ScopePolicy,
) -> @plan.ScopeResult {
  @plan.apply_scope(graph, scope)
}

///|
/// Find a page kind in a PagePlan array.
fn find_page(
  pages : Array[@plan.PagePlan],
  kind : @plan.PageKind,
) -> @plan.PagePlan? {
  for p in pages {
    if p.page_kind() == kind {
      return Some(p)
    }
  }
  None
}

///|
/// Parse a package path; abort only on impossible input.
fn pp(s : String) -> @graph.PackagePath {
  match @graph.PackagePath::parse(s) {
    Ok(p) => p
    Err(_) => abort("valid package path: " + s)
  }
}
