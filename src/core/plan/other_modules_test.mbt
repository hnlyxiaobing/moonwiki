// L0 tests for ADR-015: the synthetic "other modules index" page, scope
// contraction helpers, listed package visibility and shrink immunity.

///|
fn om_plan_fixture(
  paths : Array[String],
  scope : @plan.ScopePolicy,
  cap : Int32,
) -> @plan.PlanResult {
  let pairs : Array[(String, Int32)] = []
  let mut i = 0
  for p in paths {
    let file_name = if i == 0 { "main.mbt" } else { "mod.mbt" }
    pairs.push((p + "/" + file_name, 100))
    i = i + 1
  }
  let snap = test_snapshot(pairs)
  let graph = test_graph(paths)
  let budget = @plan.BudgetLimit::make(0L, 0L, cap)
  let input = @plan.PlanInput::make(snap, graph, scope, budget, "test-model")
  @plan.plan(input, 4.0, 0.002)
}

///|
test "ADR-015: shrink-excluded packages produce one immune index page and re-shrink fits it" {
  let paths = ["pkg-a", "pkg-b", "pkg-c", "pkg-d", "pkg-e"]
  let result = om_plan_fixture(paths, @plan.ScopePolicy::Auto, 3)
  let index_pages : Array[@plan.PagePlan] = []
  let identities : Array[String] = []
  let sections : Array[String] = []
  let dag_keys : Array[String] = []
  for page in result.pages() {
    for existing in identities {
      assert_true(existing != page.page_identity(), msg="unique page id")
    }
    for existing in sections {
      assert_true(existing != page.section_path(), msg="unique section path")
    }
    for existing in dag_keys {
      assert_true(existing != page.dag_node_key(), msg="unique dag node key")
    }
    identities.push(page.page_identity())
    sections.push(page.section_path())
    dag_keys.push(page.dag_node_key())
    if page.is_other_modules_index() {
      index_pages.push(page)
    }
  }
  assert_true(index_pages.length() == 1, msg="exactly one index page")
  let index = index_pages[0]
  assert_true(index.included(), msg="index page included")
  assert_true(
    index.doc_kind() == @document.DocKind::Index,
    msg="doc kind Index",
  )
  assert_true(
    index.section_path() == "index/other-modules",
    msg="section path index/other-modules",
  )
  assert_true(
    index.page_identity() == "index/other-modules",
    msg="page identity index/other-modules",
  )
  assert_true(index.priority() == 0, msg="priority 0 immune")
  assert_true(
    !(index.role() is @graph.Product),
    msg="index role is not product",
  )
  let synthetic_root = index.package_root().to_string()
  let mut collides = false
  for real_root in ["pkg-a", "pkg-b", "pkg-c", "pkg-d", "pkg-e"] {
    if real_root == synthetic_root {
      collides = true
    }
  }
  assert_true(
    !collides,
    msg="synthetic package root never collides with a real package",
  )
  // Cap 3: Entry pkg-a + one referenced page + the index page survive; the
  // re-shrink dropped an additional package page which must also be listed.
  assert_true(result.included_count() == 3, msg="page cap obeyed")
  let listed = @plan.listed_package_roots(result)
  assert_true(listed.length() == 3, msg="three listed packages")
  assert_true(listed[0] == "pkg-c", msg="listed sorted first: " + listed[0])
  assert_true(listed[1] == "pkg-d", msg="listed sorted second: " + listed[1])
  assert_true(listed[2] == "pkg-e", msg="listed sorted third: " + listed[2])
  let visibility = @plan.package_visibility(result)
  assert_true(visibility.recognized() == 5, msg="all packages recognized")
  assert_true(visibility.deep() == 2, msg="two deep packages survive")
  assert_true(visibility.thin() == 0, msg="no thin packages")
  assert_true(visibility.listed() == 3, msg="three listed packages")
  assert_true(
    visibility.visible() ==
    visibility.deep() + visibility.thin() + visibility.listed(),
    msg="visible is deep + thin + listed",
  )
  assert_true(
    visibility.visible() == visibility.recognized(),
    msg="visibility complete",
  )
  assert_true(
    @plan.package_visibility_warnings(result).length() == 0,
    msg="no below-100 visibility warning when listed fills the gap",
  )
  let warnings = @plan.scope_contraction_warnings(result)
  assert_true(warnings.length() == 1, msg="contraction warning emitted")
  assert_true(
    warnings[0].contains("scope contracted: 3 package(s)"),
    msg="warning names listed count: " + warnings[0],
  )
  assert_true(
    warnings[0].contains("mw generate . --package 'pkg-c'"),
    msg="warning carries exact command: " + warnings[0],
  )
  assert_true(@plan.scope_contracted(result), msg="scope contracted flag")
  match result.outcome() {
    @plan.Partial(_) => ()
    @plan.Full => abort("expected Partial after shrink")
  }
  // Determinism: identical input yields an equal plan.
  let again = om_plan_fixture(paths, @plan.ScopePolicy::Auto, 3)
  assert_true(again == result, msg="deterministic plan with synthetic page")
}

///|
test "ADR-015: no excluded package produces no index page" {
  let result = om_plan_fixture(["pkg-a", "pkg-b"], @plan.ScopePolicy::Auto, 30)
  let mut index_count = 0
  for page in result.pages() {
    if page.is_other_modules_index() {
      index_count = index_count + 1
    }
  }
  assert_true(index_count == 0, msg="no synthetic index page")
  assert_true(
    @plan.listed_package_roots(result).length() == 0,
    msg="no listed packages",
  )
  assert_true(!@plan.scope_contracted(result), msg="not contracted")
  assert_true(
    @plan.scope_contraction_warnings(result).length() == 0,
    msg="no contraction warning",
  )
}

///|
test "ADR-015: budget that cannot fit the index page omits it with an explicit warning" {
  let result = om_plan_fixture(
    ["pkg-a", "pkg-b", "pkg-c"],
    @plan.ScopePolicy::Auto,
    1,
  )
  assert_true(result.included_count() == 1, msg="cap of 1 keeps one page")
  let mut included_index = false
  for page in result.pages() {
    if page.is_other_modules_index() && page.included() {
      included_index = true
    }
  }
  assert_true(!included_index, msg="index page omitted when it cannot fit")
  assert_true(
    @plan.listed_package_roots(result).length() == 0,
    msg="listed is 0 without an included index page",
  )
  let visibility = @plan.package_visibility(result)
  assert_true(visibility.listed() == 0, msg="listed count is 0")
  assert_true(visibility.visible() < visibility.recognized(), msg="below 100")
  assert_true(
    @plan.package_visibility_warnings(result).length() == 1,
    msg="below-100 visibility warning still applies",
  )
  let warnings = @plan.scope_contraction_warnings(result)
  assert_true(warnings.length() == 1, msg="omission warning emitted")
  assert_true(
    warnings[0].contains("other modules index omitted"),
    msg="warning explains omission: " + warnings[0],
  )
  assert_true(@plan.scope_contracted(result), msg="still contracted")
}

///|
test "ADR-015: synthetic section path and identity are uniquified on collision" {
  // The excluded package root `index/other-modules` owns the natural page
  // identity; the synthetic page must take a deterministic -2 suffix.
  let snap = test_snapshot([
    ("other/moon.pkg", 20),
    ("other/a.mbt", 100),
    ("other/b.mbt", 100),
    ("index/other-modules/moon.pkg", 20),
    ("index/other-modules/a.mbt", 100),
    ("index/other-modules/b.mbt", 100),
  ])
  let manifest = fn(path : String, text : String) -> @graph.ManifestText {
    match @model.RepoPath::parse(path) {
      Ok(p) => @graph.ManifestText::make(p, text)
      Err(_) => abort("fixture manifest path: " + path)
    }
  }
  let graph = match
    @graph.GraphInput::make(snap, [
      manifest("other/moon.pkg", ""),
      manifest("index/other-modules/moon.pkg", ""),
    ]) {
    Ok(input) => @graph.analyze(input)
    Err(_) => abort("fixture graph")
  }
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::IncludeList(["other"]),
    @plan.BudgetLimit::make(0L, 0L, 30),
    "test-model",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  let mut synthetic : @plan.PagePlan? = None
  for page in result.pages() {
    if page.is_other_modules_index() {
      synthetic = Some(page)
    }
  }
  let index = match synthetic {
    Some(page) => page
    None => abort("synthetic index page missing")
  }
  assert_true(
    index.section_path() == "index/other-modules-2",
    msg="uniquified section path: " + index.section_path(),
  )
  assert_true(
    index.page_identity() == "index/other-modules-2",
    msg="identity follows the uniquified section path",
  )
  assert_true(
    @plan.listed_package_roots(result) == ["index/other-modules"],
    msg="excluded package still listed",
  )
  // Every page identity/section stays unique.
  let identities : Array[String] = []
  for page in result.pages() {
    for existing in identities {
      assert_true(existing != page.page_identity(), msg="no duplicate identity")
    }
    identities.push(page.page_identity())
  }
}
