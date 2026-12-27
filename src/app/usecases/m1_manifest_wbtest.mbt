///|
fn m1_manifest_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: @encoding/utf8.encode(content).to_array(), }
}

///|
test "M1-1 pipeline collects gradle settings text without changing package roots" {
  let files : Array[@spi.FakeFile] = [
    m1_manifest_file(
      "settings.gradle", "rootProject.name = 'demo'\ninclude ':app', ':lib'\n",
    ),
    m1_manifest_file(
      "app/build.gradle", "dependencies {\n  implementation project(':lib')\n}\n",
    ),
    m1_manifest_file("lib/build.gradle", ""),
  ]
  let git = match @spi.FakeGitAccess::make(files, None, None) {
    Ok(g) => g
    Err(e) => abort("fake git: " + e.message())
  }
  let cancel = @spi.FakeCancellationToken::make()
  let source = match @spi.Source::make_local("repo", "") {
    Ok(s) => s
    Err(e) => abort("source fixture: " + e.message())
  }
  let policy = match @spi.InventoryPolicy::make([], [], 100, 1_000_000) {
    Ok(p) => p
    Err(e) => abort("policy fixture: " + e.message())
  }
  let handle = match git.prepare(source, policy, cancel) {
    Ok(h) => h
    Err(e) => abort("prepare: " + e.message())
  }
  let raw = match collect_raw_files(git, handle, cancel) {
    Ok(v) => v
    Err(_) => abort("raw files")
  }
  let snapshot = match
    build_canonical_snapshot_with_commit(handle, source, policy, raw, None) {
    Ok(s) => s
    Err(e) => abort("snapshot: " + e.kind())
  }
  for path in ["settings.gradle", "app/build.gradle", "lib/build.gradle"] {
    let mut found = false
    for entry in snapshot.entries() {
      if entry.path().to_string() == path {
        found = true
      }
    }
    assert_true(found, msg="snapshot contains " + path)
  }
  let manifests = match collect_manifest_texts(git, handle, snapshot, cancel) {
    Ok(m) => m
    Err(_) => abort("manifest collection")
  }
  let mut has_settings = false
  for m in manifests {
    if m.path().to_string() == "settings.gradle" {
      has_settings = true
    }
  }
  assert_true(has_settings, msg="settings.gradle text collected")
  let graph = match build_graph(snapshot, manifests) {
    Ok(g) => g
    Err(_) => abort("graph build")
  }
  let roots : Array[String] = []
  for node in graph.nodes() {
    roots.push(node.root().to_string())
  }
  assert_true(roots == ["app", "lib"], msg="settings is not a package root")
  let edges : Array[String] = []
  for edge in graph.edges() {
    edges.push(edge.from().to_string() + "->" + edge.to().to_string())
  }
  assert_true(edges == ["app->lib"], msg="gradle project edge resolved")
}
