// L0 tests for ADR-012 §E: package DocKind specialisation, documentation
// signal pages, tree ids and deterministic ordering.

///|
fn signal_entry(path : String) -> @model.FileEntry {
  let rp = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(_) => abort("fixture path: " + path)
  }
  match
    @model.FileEntry::make(
      rp,
      100,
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
fn signal_manifest(path : String, text : String) -> @graph.ManifestText {
  let rp = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(_) => abort("fixture manifest path: " + path)
  }
  @graph.ManifestText::make(rp, text)
}

///|
/// A repository that exercises all thirteen DocKinds at once.
fn signal_fixture() -> (@model.Snapshot, @graph.PackageGraph) {
  let paths : Array[String] = [
    "moon.mod", "README.md", "root.mbt", "arch/go.work", "arch/moon.pkg", "arch/arch.mbt",
    "layer/moon.pkg", "layer/layer.mbt", "layer/a/moon.pkg", "layer/a/a.mbt", "layer/b/moon.pkg",
    "layer/b/b.mbt", "flowpkg/moon.pkg", "flowpkg/main.mbt", "sdk/moon.pkg", "sdk/sdk.mbt",
    "modulepkg/moon.pkg", "modulepkg/mod.mbt", "config/app.toml", "deploy/app.yml",
    "tests/a_test.mbt", "docs/glossary.md", "docs/faq.md", "docs/coverage.md", "docs/index.md",
  ]
  let entries : Array[@model.FileEntry] = []
  for path in paths {
    entries.push(signal_entry(path))
  }
  let snap = match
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
  let manifests : Array[@graph.ManifestText] = [
    signal_manifest("moon.mod", "name = \"demo\"\n"),
    signal_manifest("arch/moon.pkg", ""),
    signal_manifest("layer/moon.pkg", ""),
    signal_manifest("layer/a/moon.pkg", ""),
    signal_manifest("layer/b/moon.pkg", ""),
    signal_manifest("flowpkg/moon.pkg", ""),
    signal_manifest("sdk/moon.pkg", ""),
    signal_manifest("modulepkg/moon.pkg", ""),
  ]
  let graph = match @graph.GraphInput::make(snap, manifests) {
    Ok(input) => @graph.analyze(input)
    Err(_) => abort("fixture graph")
  }
  (snap, graph)
}

///|
fn signal_plan(cap : Int32) -> @plan.PlanResult {
  let (snap, graph) = signal_fixture()
  @plan.plan(
    @plan.PlanInput::make(
      snap,
      graph,
      @plan.ScopePolicy::Auto,
      @plan.BudgetLimit::make(0, 0, cap),
      "m",
    ),
    4.0,
    0.002,
  )
}

///|
test "all thirteen DocKinds are reachable and tree ids round-trip" {
  let result = signal_plan(30)
  let kinds : Array[@document.DocKind] = []
  let roots : Array[String] = []
  let paths : Array[String] = []
  for page in result.pages() {
    if !page.included() {
      continue
    }
    assert_true(
      @document.doc_kind_for_tree_path(page.section_path() + "/page.md") ==
      Some(page.doc_kind()),
      msg="tree path derives the same DocKind: " + page.section_path(),
    )
    let root = page.package_root().to_string()
    for existing in roots {
      assert_true(existing != root, msg="unique package root: " + root)
    }
    roots.push(root)
    let path = page.section_path()
    for existing in paths {
      assert_true(existing != path, msg="unique tree id: " + path)
    }
    paths.push(path)
    kinds.push(page.doc_kind())
  }
  let wanted : Array[@document.DocKind] = [
    @document.DocKind::Overview,
    @document.DocKind::Architecture,
    @document.DocKind::Layer,
    @document.DocKind::Flow,
    @document.DocKind::Api,
    @document.DocKind::Module,
    @document.DocKind::Config,
    @document.DocKind::Ops,
    @document.DocKind::Testing,
    @document.DocKind::Glossary,
    @document.DocKind::Faq,
    @document.DocKind::Coverage,
    @document.DocKind::Index,
  ]
  for kind in wanted {
    let mut found = false
    for actual in kinds {
      if actual == kind {
        found = true
      }
    }
    assert_true(found, msg="missing DocKind " + kind.to_string())
  }
}

///|
test "package pages specialise by signal and keep one page per root" {
  let result = signal_plan(30)
  let expectations : Array[(String, @document.DocKind)] = [
    ("", @document.DocKind::Overview),
    ("arch", @document.DocKind::Architecture),
    ("layer", @document.DocKind::Layer),
    ("flowpkg", @document.DocKind::Flow),
    ("sdk", @document.DocKind::Api),
    ("modulepkg", @document.DocKind::Module),
  ]
  for expectation in expectations {
    let (root, kind) = expectation
    let mut found = false
    for page in result.pages() {
      if page.package_root().to_string() == root {
        found = true
        assert_true(
          page.doc_kind() == kind,
          msg="root " +
            root +
            " expected " +
            kind.to_string() +
            " got " +
            page.doc_kind().to_string(),
        )
      }
    }
    assert_true(found, msg="missing package page " + root)
  }
}

///|
test "documentation signal pages shrink before package pages" {
  let result = signal_plan(6)
  assert_true(result.included_count() == 6, msg="six pages survive")
  for page in result.pages() {
    if !page.included() {
      continue
    }
    // ADR-015: the synthetic other-modules index page (priority 0, not a
    // documentation signal page) survives the cap to keep excluded packages
    // visible; every other winner is still a package-identity page.
    assert_true(
      page.doc_kind().is_package_page() || page.is_other_modules_index(),
      msg="no documentation signal page wins the cap: " + page.section_path(),
    )
  }
  assert_true(
    @plan.listed_package_roots(result).length() > 0,
    msg="shrink-excluded packages are listed in the other-modules index",
  )
}

///|
test "documentation signal selection is lexicographically stable" {
  let first = signal_plan(30)
  let second = signal_plan(30)
  assert_true(
    first.pages().length() == second.pages().length(),
    msg="same page count on repeat",
  )
  let mut i = 0
  while i < first.pages().length() {
    let a = first.pages()[i]
    let b = second.pages()[i]
    assert_true(
      a.section_path() == b.section_path(),
      msg="same order on repeat at " + i.to_string(),
    )
    i = i + 1
  }
}
