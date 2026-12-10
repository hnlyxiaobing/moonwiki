// Shared blackbox fixtures for core:graph@v1 tests.

///|
/// Build a snapshot entry; fixture paths are compile-time constants, so a
/// validation failure is unreachable and aborts the test harness.
fn test_entry(path : String) -> @model.FileEntry {
  let repo_path = match @model.RepoPath::parse(path) {
    Ok(parsed) => parsed
    Err(_) => abort("invalid fixture path: " + path)
  }
  match
    @model.FileEntry::make(
      repo_path,
      10,
      "",
      @model.FileKind::Other,
      "h",
      true,
      None,
      @model.Sensitivity::Normal,
    ) {
    Ok(entry) => entry
    Err(_) => abort("invalid fixture entry: " + path)
  }
}

///|
/// Build a Git snapshot from fixture paths.
fn test_snapshot(paths : Array[String]) -> @model.Snapshot {
  let entries : Array[@model.FileEntry] = []
  for path in paths {
    entries.push(test_entry(path))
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
    Ok(snapshot) => snapshot
    Err(_) => abort("invalid snapshot fixture")
  }
}

///|
/// Build a manifest text fixture.
fn test_manifest(path : String, text : String) -> @graph.ManifestText {
  let repo_path = match @model.RepoPath::parse(path) {
    Ok(parsed) => parsed
    Err(_) => abort("invalid manifest fixture path: " + path)
  }
  @graph.ManifestText::make(repo_path, text)
}

///|
/// Build a graph input fixture.
fn test_input(
  paths : Array[String],
  manifests : Array[@graph.ManifestText],
) -> @graph.GraphInput {
  match @graph.GraphInput::make(test_snapshot(paths), manifests) {
    Ok(input) => input
    Err(_) => abort("invalid graph input fixture")
  }
}

///|
/// Analyse a fixture snapshot.
fn test_graph(
  paths : Array[String],
  manifests : Array[@graph.ManifestText],
) -> @graph.PackageGraph {
  @graph.analyze(test_input(paths, manifests))
}

///|
/// Node roots in graph order.
fn test_roots(graph : @graph.PackageGraph) -> Array[String] {
  let roots : Array[String] = []
  for node in graph.nodes() {
    roots.push(node.root().to_string())
  }
  roots
}

///|
/// Edge pairs rendered as `from->to` in graph order.
fn test_edges(graph : @graph.PackageGraph) -> Array[String] {
  let edges : Array[String] = []
  for edge in graph.edges() {
    edges.push(edge.from().to_string() + "->" + edge.to().to_string())
  }
  edges
}

///|
/// Warning codes in graph order.
fn test_warning_codes(graph : @graph.PackageGraph) -> Array[String] {
  let codes : Array[String] = []
  for warning in graph.warnings() {
    codes.push(warning.code())
  }
  codes
}

///|
/// Whether the graph carries a warning with this code.
fn has_warning_code(graph : @graph.PackageGraph, code : String) -> Bool {
  for warning in graph.warnings() {
    if warning.code() == code {
      return true
    }
  }
  false
}

///|
/// Find a node by root string.
fn test_node(graph : @graph.PackageGraph, root : String) -> @graph.PackageNode? {
  for node in graph.nodes() {
    if node.root().to_string() == root {
      return Some(node)
    }
  }
  None
}

///|
/// Fan-in count of one package root.
fn test_fan_in(graph : @graph.PackageGraph, root : String) -> Int32 {
  for entry in graph.fan_in() {
    if entry.root().to_string() == root {
      return entry.count()
    }
  }
  -1
}
