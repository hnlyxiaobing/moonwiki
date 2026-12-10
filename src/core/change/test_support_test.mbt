// Shared blackbox fixtures for core:change@v1 tests.

///|
/// Build a source file entry from a fixture path and content hash. Fixture
/// paths and hashes are compile-time constants, so a validation failure is
/// unreachable and aborts the test harness.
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
/// Render repo paths as strings, for assertions on ordered results.
fn test_paths(paths : ArrayView[@model.RepoPath]) -> Array[String] {
  let out : Array[String] = []
  for path in paths {
    out.push(path.to_string())
  }
  out
}

///|
/// Build a Git snapshot from fixture entries.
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
/// Parse fixture repo paths.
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
/// Parse fixture package paths.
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
/// Build a validated page state fixture.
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
/// Build a page state fixture with no recorded hashes.
fn test_page(
  page_id : String,
  files : Array[String],
  packages : Array[String],
) -> @change.PageState {
  test_page_state(page_id, files, packages, None, None, None, None, None, None)
}

///|
/// Build a manifest text fixture.
fn test_manifest(path : String, text : String) -> @graph.ManifestText {
  match @model.RepoPath::parse(path) {
    Ok(repo_path) => @graph.ManifestText::make(repo_path, text)
    Err(_) => abort("invalid manifest fixture path: " + path)
  }
}

///|
/// Analyse a fixture snapshot into a package graph.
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
/// Render package paths as strings, for assertions on ordered results.
fn test_package_strings(paths : ArrayView[@graph.PackagePath]) -> Array[String] {
  let out : Array[String] = []
  for path in paths {
    out.push(path.to_string())
  }
  out
}

///|
/// Render invalidation reason codes, for assertions on ordered results.
fn test_reason_codes(page : @change.PageInvalidation) -> Array[String] {
  let out : Array[String] = []
  for reason in page.reasons() {
    out.push(reason.code())
  }
  out
}
