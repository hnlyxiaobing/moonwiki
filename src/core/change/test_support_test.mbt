///|
fn test_entry(path : String, hash : String) -> @model.FileEntry {
  let repo_path = match @model.RepoPath::parse(path) {
    Ok(parsed) => parsed
    Err(_) => abort("invalid fixture path: " + path)
  }
  match
    @model.FileEntry::make(
      repo_path,
      1,
      "text",
      @model.FileKind::Source,
      hash,
      true,
      None,
      @model.Sensitivity::Normal,
    ) {
    Ok(entry) => entry
    Err(_) => abort("invalid fixture entry: " + path)
  }
}

///|
fn test_paths(paths : ArrayView[@model.RepoPath]) -> Array[String] {
  let out : Array[String] = []
  for path in paths {
    out.push(path.to_string())
  }
  out
}

///|
fn test_snapshot(
  id : String,
  entries : Array[@model.FileEntry],
) -> @model.Snapshot {
  match
    @model.Snapshot::make(
      id,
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
fn test_repo_paths(paths : Array[String]) -> Array[@model.RepoPath] {
  let out : Array[@model.RepoPath] = []
  for path in paths {
    match @model.RepoPath::parse(path) {
      Ok(parsed) => out.push(parsed)
      Err(_) => abort("invalid fixture path: " + path)
    }
  }
  out
}

///|
fn test_package_paths(paths : Array[String]) -> Array[@graph.PackagePath] {
  let out : Array[@graph.PackagePath] = []
  for path in paths {
    match @graph.PackagePath::parse(path) {
      Ok(parsed) => out.push(parsed)
      Err(_) => abort("invalid fixture package path: " + path)
    }
  }
  out
}

///|
fn test_page_state(
  page_id : String,
  files : Array[String],
  packages : Array[String],
  last_generated : String?,
  current_content : String?,
  previous_plan : String?,
  current_plan : String?,
  previous_fingerprint : String?,
  current_fingerprint : String?,
) -> @change.PageState {
  match
    @change.PageState::make(
      page_id,
      test_repo_paths(files),
      test_package_paths(packages),
      last_generated,
      current_content,
      previous_plan,
      current_plan,
      previous_fingerprint,
      current_fingerprint,
    ) {
    Ok(page) => page
    Err(_) => abort("invalid page fixture: " + page_id)
  }
}

///|
fn test_page(
  page_id : String,
  files : Array[String],
  packages : Array[String],
) -> @change.PageState {
  test_page_state(page_id, files, packages, None, None, None, None, None, None)
}

///|
fn test_manifest(path : String, text : String) -> @graph.ManifestText {
  match @model.RepoPath::parse(path) {
    Ok(repo_path) => @graph.ManifestText::make(repo_path, text)
    Err(_) => abort("invalid manifest fixture path: " + path)
  }
}

///|
fn test_graph(
  paths : Array[String],
  manifests : Array[@graph.ManifestText],
) -> @graph.PackageGraph {
  let entries : Array[@model.FileEntry] = []
  for path in paths {
    entries.push(test_entry(path, "h"))
  }
  let snapshot = test_snapshot("graph", entries)
  match @graph.GraphInput::make(snapshot, manifests) {
    Ok(input) => @graph.analyze(input)
    Err(_) => abort("invalid graph fixture")
  }
}

///|
fn test_package_strings(paths : ArrayView[@graph.PackagePath]) -> Array[String] {
  let out : Array[String] = []
  for path in paths {
    out.push(path.to_string())
  }
  out
}

///|
fn test_reason_codes(page : @change.PageInvalidation) -> Array[String] {
  let out : Array[String] = []
  for reason in page.reasons() {
    out.push(reason.code())
  }
  out
}
