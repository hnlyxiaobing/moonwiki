// Blackbox L0 tests for document tree metadata, thin-package merge and
// visibility/doc-tree warnings (L1-3/L1-4/L1-8/L3-4).

///|
fn tree_manifest(path : String, text : String) -> @graph.ManifestText {
  let rp = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(_) => abort("fixture manifest path")
  }
  @graph.ManifestText::make(rp, text)
}

///|
fn tree_plan(
  entries : Array[(String, Int32)],
  manifests : Array[@graph.ManifestText],
  scope : @plan.ScopePolicy,
) -> @plan.PlanResult {
  let snap = test_snapshot(entries)
  let input = match @graph.GraphInput::make(snap, manifests) {
    Ok(value) => value
    Err(_) => abort("fixture graph input")
  }
  let graph = @graph.analyze(input)
  let plan_input = @plan.PlanInput::make(
    snap,
    graph,
    scope,
    @plan.BudgetLimit::default(),
    "test-model",
  )
  @plan.plan(plan_input, 4.0, 0.002)
}

///|
test "tree: page plans carry path-style ids, parent and children links" {
  let entries : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/a/moon.pkg", 20),
    ("packages/a/a.mbt", 100),
    ("packages/a/a2.mbt", 100),
    ("packages/a/b/moon.pkg", 20),
    ("packages/a/b/b.mbt", 100),
    ("packages/a/b/b2.mbt", 100),
  ]
  let manifests = [
    tree_manifest("moon.mod", "name = \"demo\"\n"),
    tree_manifest("moon.pkg", ""),
    tree_manifest("packages/a/moon.pkg", ""),
    tree_manifest("packages/a/b/moon.pkg", ""),
  ]
  let result = tree_plan(entries, manifests, @plan.ScopePolicy::Auto)
  let mut saw_overview = false
  let mut saw_a = false
  let mut saw_b = false
  for page in result.pages() {
    if !page.included() {
      continue
    }
    let root = page.package_root().to_string()
    if root.length() == 0 {
      saw_overview = true
      assert_true(page.doc_kind() == @document.DocKind::Overview, msg="root")
      assert_true(page.tree_page_id() == "overview", msg="root tree id")
      assert_true(page.parent_id() == None, msg="root parent")
    }
    if root == "packages/a" {
      saw_a = true
      assert_true(page.doc_kind() == @document.DocKind::Module, msg="module")
      assert_true(
        page.tree_page_id() == "modules/packages/a",
        msg="path-style id: " + page.tree_page_id(),
      )
      assert_true(page.parent_id() == Some("overview"), msg="parent overview")
      let mut has_b = false
      for child in page.children() {
        if child == "modules/packages/a/b" {
          has_b = true
        }
      }
      assert_true(has_b, msg="children includes nested module")
    }
    if root == "packages/a/b" {
      saw_b = true
      assert_true(
        page.parent_id() == Some("modules/packages/a"),
        msg="nearest ancestor parent",
      )
    }
  }
  assert_true(saw_overview && saw_a && saw_b, msg="all tree pages planned")
}

///|
test "thin package is merged into its parent page instead of a dedicated page" {
  let entries : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/a/moon.pkg", 20),
    ("packages/a/a.mbt", 100),
    ("packages/a/a2.mbt", 100),
    ("packages/tiny/moon.pkg", 20),
  ]
  let manifests = [
    tree_manifest("moon.mod", "name = \"demo\"\n"),
    tree_manifest("moon.pkg", ""),
    tree_manifest("packages/a/moon.pkg", ""),
    tree_manifest("packages/tiny/moon.pkg", ""),
  ]
  let result = tree_plan(entries, manifests, @plan.ScopePolicy::Auto)
  let mut saw_tiny = false
  for page in result.pages() {
    if page.package_root().to_string() == "packages/tiny" {
      saw_tiny = true
      assert_true(page.thin(), msg="detected as thin")
      assert_true(!page.included(), msg="no dedicated page")
      assert_true(
        page.exclude_reason() == Some("thin package merged into parent page"),
        msg="merge reason",
      )
    }
  }
  assert_true(saw_tiny, msg="thin package appears in plan metadata")
  let visibility = @plan.package_visibility(result)
  assert_true(visibility.visible() == visibility.recognized(), msg="100%")
  assert_true(visibility.thin() == 1, msg="one thin package counted")
}

///|
test "visibility and doc-tree warnings report excluded packages and missing kinds" {
  let entries : Array[(String, Int32)] = [
    ("packages/a/moon.pkg", 20),
    ("packages/a/a.mbt", 100),
    ("packages/a/a2.mbt", 100),
    ("packages/b/moon.pkg", 20),
    ("packages/b/b.mbt", 100),
    ("packages/b/b2.mbt", 100),
  ]
  let manifests = [
    tree_manifest("packages/a/moon.pkg", ""),
    tree_manifest("packages/b/moon.pkg", ""),
  ]
  let result = tree_plan(
    entries,
    manifests,
    @plan.ScopePolicy::IncludeList(["packages/a"]),
  )
  let visibility = @plan.package_visibility(result)
  assert_true(visibility.recognized() == 2, msg="both packages recognized")
  assert_true(visibility.deep() == 1, msg="one deep package")
  // ADR-015: the scope-excluded product package is kept visible by the
  // synthetic other-modules index page, so visibility is 100% and the old
  // "below 100%" warning is no longer appropriate; the contraction warning
  // carries the actionable inclusion command instead.
  assert_true(visibility.listed() == 1, msg="listed package counted")
  assert_true(visibility.visible() == 2, msg="listed counts as visible")
  assert_true(visibility.is_complete(), msg="visibility is complete")
  assert_true(
    @plan.package_visibility_warnings(result).length() == 0,
    msg="no below-100 visibility warning when listed covers the gap",
  )
  let contraction = @plan.scope_contraction_warnings(result)
  assert_true(contraction.length() == 1, msg="contraction warning emitted")
  assert_true(
    contraction[0].contains("scope contracted: 1 package(s)"),
    msg="contraction warning names the count: " + contraction[0],
  )
  assert_true(
    contraction[0].contains("mw generate . --package 'packages/b'"),
    msg="contraction warning carries the inclusion command: " + contraction[0],
  )
  let tree_warnings = @plan.doc_tree_warnings(result)
  let mut mentions_overview = false
  for warning in tree_warnings {
    if warning.contains("Overview") {
      mentions_overview = true
    }
  }
  assert_true(mentions_overview, msg="missing Overview warning emitted")
}
