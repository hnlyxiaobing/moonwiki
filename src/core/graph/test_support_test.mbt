///|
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
fn test_manifest(path : String, text : String) -> @graph.ManifestText {
  let repo_path = match @model.RepoPath::parse(path) {
    Ok(parsed) => parsed
    Err(_) => abort("invalid manifest fixture path: " + path)
  }
  @graph.ManifestText::make(repo_path, text)
}

///|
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
fn test_graph(
  paths : Array[String],
  manifests : Array[@graph.ManifestText],
) -> @graph.PackageGraph {
  @graph.analyze(test_input(paths, manifests))
}

///|
fn test_roots(graph : @graph.PackageGraph) -> Array[String] {
  let roots : Array[String] = []
  for node in graph.nodes() {
    roots.push(node.root().to_string())
  }
  roots
}

///|
fn test_edges(graph : @graph.PackageGraph) -> Array[String] {
  let edges : Array[String] = []
  for edge in graph.edges() {
    edges.push(edge.from().to_string() + "->" + edge.to().to_string())
  }
  edges
}

///|
fn test_warning_codes(graph : @graph.PackageGraph) -> Array[String] {
  let codes : Array[String] = []
  for warning in graph.warnings() {
    codes.push(warning.code())
  }
  codes
}

///|
fn has_warning_code(graph : @graph.PackageGraph, code : String) -> Bool {
  for warning in graph.warnings() {
    if warning.code() == code {
      return true
    }
  }
  false
}

///|
fn test_node(graph : @graph.PackageGraph, root : String) -> @graph.PackageNode? {
  for node in graph.nodes() {
    if node.root().to_string() == root {
      return Some(node)
    }
  }
  None
}

///|
fn test_fan_in(graph : @graph.PackageGraph, root : String) -> Int32 {
  for entry in graph.fan_in() {
    if entry.root().to_string() == root {
      return entry.count()
    }
  }
  -1
}
