// Blackbox L0 tests for plan (contract: core:plan@v1).
// Covers task-invariants from task.md §5.

///|
test "plan: empty graph returns Full with zero pages" {
  let graph = test_graph([])
  let snap = test_snapshot([])
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "test-model",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  match result.outcome() {
    @plan.Full => assert_true(true, msg="Full expected")
    @plan.Partial(_) => assert_true(false, msg="should be Full")
  }
  assert_true(result.included_count() == 0, msg="zero included pages")
  assert_true(result.total_tokens() == 0, msg="zero tokens")
  assert_true(result.total_cost_cents() == 0, msg="zero cost")
}

///|
test "plan: empty snapshot returns Full with zero pages" {
  let graph = test_graph(["pkg-a"])
  let snap = test_snapshot([])
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "test-model",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  match result.outcome() {
    @plan.Full => assert_true(true, msg="Full expected")
    @plan.Partial(_) => assert_true(false, msg="should be Full")
  }
}

///|
test "plan: default budget fits typical repository -> Full outcome" {
  let snap = test_snapshot([
    ("pkg-a/main.mbt", 500),
    ("pkg-b/lib.mbt", 300),
    ("pkg-c/util.mbt", 200),
  ])
  let graph = test_graph(["pkg-a", "pkg-b", "pkg-c"])
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "test-model",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  match result.outcome() {
    @plan.Full => assert_true(true, msg="default budget fits small repo")
    @plan.Partial(r) => assert_true(false, msg="unexpected Partial: " + r)
  }
  assert_true(result.included_count() >= 1, msg="at least one page")
  assert_true(result.total_tokens() > 0, msg="positive token estimate")
  assert_true(result.total_cost_cents() >= 0, msg="non-negative cost")
}

///|
test "plan: scope IncludeList with non-existent roots -> empty Full result" {
  let snap = test_snapshot([("a.mbt", 100)])
  let graph = test_graph(["pkg-a"])
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::IncludeList(["ghost"]),
    @plan.BudgetLimit::default(),
    "m",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  // ADR-015: the scope-excluded product package produces no deep page, but it
  // is still visible through the single synthetic other-modules index page.
  assert_true(
    result.included_count() == 1,
    msg="only the synthetic other-modules index page is included",
  )
  let mut saw_index = false
  for page in result.pages() {
    if page.included() {
      assert_true(
        page.is_other_modules_index(),
        msg="the included page is the other-modules index",
      )
      assert_true(
        page.page_identity() == "index/other-modules",
        msg="synthetic page identity",
      )
      saw_index = true
    }
  }
  assert_true(saw_index, msg="other-modules index page present")
  assert_true(
    @plan.listed_package_roots(result) == ["pkg-a"],
    msg="the out-of-scope product package is listed",
  )
}

///|
test "plan: identical input twice yields identical result" {
  let snap = test_snapshot([("pkg-a/main.mbt", 420), ("pkg-b/lib.mbt", 180)])
  let graph = test_graph(["pkg-a", "pkg-b"])
  let input1 = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "m",
  )
  let result1 = @plan.plan(input1, 4.0, 0.002)
  let input2 = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "m",
  )
  let result2 = @plan.plan(input2, 4.0, 0.002)
  assert_true(
    result1.included_count() == result2.included_count(),
    msg="same count",
  )
  assert_true(
    result1.total_tokens() == result2.total_tokens(),
    msg="same tokens",
  )
  assert_true(
    result1.total_cost_cents() == result2.total_cost_cents(),
    msg="same cost",
  )
  assert_true(result1.outcome() == result2.outcome(), msg="same outcome")
}

///|
test "plan: extreme page-count cap triggers shrinking" {
  let snap = test_snapshot([
    ("pkg-a/main.mbt", 50),
    ("pkg-b/lib.mbt", 50),
    ("pkg-c/util.mbt", 50),
  ])
  let graph = test_graph(["pkg-a", "pkg-b", "pkg-c"])
  // Only allow 1 page total.
  let budget = @plan.BudgetLimit::make(0, 0, 1)
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    budget,
    "m",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  match result.outcome() {
    @plan.Partial(_) => assert_true(true, msg="Partial expected for page cap")
    @plan.Full => assert_true(false, msg="should be Partial with cap=1")
  }
  assert_true(
    result.included_count() <= 1,
    msg="at most 1 page included, got " + result.included_count().to_string(),
  )
  assert_true(
    !result.token_or_cost_capped(),
    msg="page-count-only cap shrink is not a token/cost budget cap",
  )
  assert_false(
    @plan.plan(
      @plan.PlanInput::make(
        snap,
        graph,
        @plan.ScopePolicy::Auto,
        @plan.BudgetLimit::default(),
        "m",
      ),
      4.0,
      0.002,
    ).token_or_cost_capped(),
  )
}

///|
test "plan: token_or_cost_capped distinguishes token/cost shrink from page-count" {
  let snap = test_snapshot([
    ("pkg-a/main.mbt", 10000),
    ("pkg-b/lib.mbt", 10000),
    ("pkg-c/util.mbt", 10000),
  ])
  let graph = test_graph(["pkg-a", "pkg-b", "pkg-c"])
  let token_capped = @plan.plan(
    @plan.PlanInput::make(
      snap,
      graph,
      @plan.ScopePolicy::Auto,
      @plan.BudgetLimit::make(2000L, 0, 0),
      "m",
    ),
    4.0,
    0.002,
  )
  assert_true(
    token_capped.token_or_cost_capped(),
    msg="token cap shrink sets token_or_cost_capped",
  )
  let cost_capped = @plan.plan(
    @plan.PlanInput::make(
      snap,
      graph,
      @plan.ScopePolicy::Auto,
      @plan.BudgetLimit::make(0L, 1, 0),
      "m",
    ),
    4.0,
    0.1,
  )
  assert_true(
    cost_capped.token_or_cost_capped(),
    msg="cost cap shrink sets token_or_cost_capped",
  )
  // Immune-set overflow: only page-count cap -> false even if immune overflow.
  let immune_pages_cap = @plan.plan(
    @plan.PlanInput::make(
      test_snapshot([("main.mbt", 100), ("src/main.mbt", 100)]),
      test_graph([""]),
      @plan.ScopePolicy::Auto,
      @plan.BudgetLimit::make(0L, 0, 0),
      "m",
    ),
    4.0,
    0.002,
  )
  assert_true(immune_pages_cap.token_or_cost_capped() == false)
}

///|
test "plan: cost cap triggers shrinking" {
  let snap = test_snapshot([("pkg-a/main.mbt", 10000), ("pkg-b/lib.mbt", 10000)])
  let graph = test_graph(["pkg-a", "pkg-b"])
  // $0.01 cap (1 cent) with expensive model price.
  let budget = @plan.BudgetLimit::make(0, 1, 0)
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    budget,
    "m",
  )
  let result = @plan.plan(input, 4.0, 0.1)
  match result.outcome() {
    @plan.Partial(_) => assert_true(true, msg="Partial expected for cost cap")
    @plan.Full => assert_true(false, msg="should be Partial")
  }
}

///|
test "plan: page ordering is stable across repeated calls" {
  let snap = test_snapshot([
    ("z/pkg.mbt", 100),
    ("a/pkg.mbt", 100),
    ("m/pkg.mbt", 100),
  ])
  let graph = test_graph(["pkg-z", "pkg-a", "pkg-m"])
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "m",
  )
  let r1 = @plan.plan(input, 4.0, 0.002)
  let r2 = @plan.plan(input, 4.0, 0.002)
  let p1 = r1.pages()
  let p2 = r2.pages()
  assert_true(p1.length() == p2.length(), msg="same number of pages")
  let mut i : Int32 = 0
  while i < p1.length() {
    assert_true(
      p1[i].package_root() == p2[i].package_root(),
      msg="stable order at " + i.to_string(),
    )
    assert_true(
      p1[i].page_kind() == p2[i].page_kind(),
      msg="same kind at " + i.to_string(),
    )
    i = i + 1
  }
}

///|
/// Build a graph with a root module and one deeply nested MoonBit package.
fn test_deep_graph() -> (@model.Snapshot, @graph.PackageGraph) {
  let paths : Array[String] = [
    "moon.mod", "root.mbt", "a/b/c/d/moon.pkg", "a/b/c/d/x.mbt", "a/b/c/d/y.mbt",
  ]
  let entries : Array[@model.FileEntry] = []
  for path in paths {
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
      Ok(e) => entries.push(e)
      Err(_) => abort("fixture entry: " + path)
    }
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
  let manifest_path = match @model.RepoPath::parse("moon.mod") {
    Ok(p) => p
    Err(_) => abort("manifest path")
  }
  let manifest = @graph.ManifestText::make(manifest_path, "name = \"demo\"\n")
  let pkg_path = match @model.RepoPath::parse("a/b/c/d/moon.pkg") {
    Ok(p) => p
    Err(_) => abort("pkg path")
  }
  let pkg_manifest = @graph.ManifestText::make(pkg_path, "")
  let input = match @graph.GraphInput::make(snap, [manifest, pkg_manifest]) {
    Ok(i) => i
    Err(_) => abort("graph input")
  }
  (snap, @graph.analyze(input))
}

///|
test "plan: max_deep_packages excludes packages deeper than the cap" {
  let (snap, graph) = test_deep_graph()
  let unlimited = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "m",
  )
  let all = @plan.plan(unlimited, 4.0, 0.002)
  let mut deep_present = false
  for page in all.pages() {
    if page.package_root().to_string() == "a/b/c/d" {
      deep_present = true
      assert_true(page.included(), msg="deep package included by default")
    }
  }
  assert_true(deep_present, msg="deep package planned")
  let capped = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "m",
  ).with_max_deep_packages(3)
  let limited = @plan.plan(capped, 4.0, 0.002)
  let mut found = false
  for page in limited.pages() {
    if page.package_root().to_string() == "a/b/c/d" {
      found = true
      assert_true(!page.included(), msg="deep package excluded by depth gate")
      match page.exclude_reason() {
        Some(reason) =>
          assert_true(
            reason.contains("monorepo.max_deep_packages=3"),
            msg="reason names the cap: " + reason,
          )
        None => assert_true(false, msg="excluded page has reason")
      }
    }
  }
  assert_true(found, msg="deep package remains in plan as excluded")
}

///|
test "plan: large package bytes do not falsely shrink pages under token budget" {
  let pairs : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("main.mbt", 100),
  ]
  let manifests : Array[@graph.ManifestText] = [
    tree_manifest("moon.mod", "name = \"demo\"\n"),
    tree_manifest("moon.pkg", ""),
  ]
  let mut i = 0
  while i < 6 {
    let p = "packages/p" + i.to_string()
    pairs.push((p + "/moon.pkg", 20))
    pairs.push((p + "/mod_a.mbt", 120_000))
    pairs.push((p + "/mod_b.mbt", 120_000))
    manifests.push(tree_manifest(p + "/moon.pkg", ""))
    i = i + 1
  }
  let snap = test_snapshot(pairs)
  let graph_input = match @graph.GraphInput::make(snap, manifests) {
    Ok(gi) => gi
    Err(_) => abort("fixture graph input")
  }
  let graph = @graph.analyze(graph_input)
  // 6 packages x 240KB each plus root files: whole-package proxy sums to
  // ~900k tokens against a 450k token budget, while bounded evidence context
  // (<= 40-48K chars per page) fits in well under 150k tokens.
  let budget = @plan.BudgetLimit::make(450_000L, 0L, 0)
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    budget,
    "m",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  for k in 0..<6 {
    let want_root = "packages/p" + k.to_string()
    let mut found = false
    for page in result.pages() {
      if page.package_root().to_string() == want_root {
        found = true
        assert_true(
          page.included(),
          msg="large package page kept by bounded estimate: " +
            want_root +
            " exclude_reason=" +
            page.exclude_reason().unwrap_or(""),
        )
      }
    }
    assert_true(found, msg="package page present in plan: " + want_root)
  }
  assert_true(
    result.outcome() is @plan.Full,
    msg="no budget contraction for bounded evidence context",
  )
  assert_true(result.total_tokens() < 150_000L, msg="bounded total tokens")
}
