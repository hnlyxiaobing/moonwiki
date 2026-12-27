///|
test "page cap: auto buckets follow eligible file count" {
  let small = test_snapshot([("a.mbt", 10)])
  assert_true(
    @plan.auto_page_cap(small) == @plan.AUTO_PAGES_SMALL,
    msg="small repo cap",
  )
  let medium_pairs : Array[(String, Int32)] = []
  let mut i : Int32 = 0
  while i < @plan.AUTO_SIZE_SMALL_MAX_FILES + 1 {
    medium_pairs.push(("src/f" + i.to_string() + ".mbt", 10))
    i = i + 1
  }
  assert_true(
    @plan.auto_page_cap(test_snapshot(medium_pairs)) == @plan.AUTO_PAGES_MEDIUM,
    msg="medium repo cap",
  )
  let large_pairs : Array[(String, Int32)] = []
  i = 0
  while i < @plan.AUTO_SIZE_MEDIUM_MAX_FILES + 1 {
    large_pairs.push(("src/f" + i.to_string() + ".mbt", 10))
    i = i + 1
  }
  assert_true(
    @plan.auto_page_cap(test_snapshot(large_pairs)) == @plan.AUTO_PAGES_LARGE,
    msg="large repo cap",
  )
}

///|
test "page cap: explicit request overrides auto and is clamped to 30" {
  let snap = test_snapshot([("a.mbt", 10)])
  assert_true(
    @plan.effective_page_cap(snap, 12) == 12,
    msg="explicit request wins over auto",
  )
  assert_true(
    @plan.effective_page_cap(snap, 100) == @plan.PAGE_COUNT_HARD_CAP,
    msg="hard cap clamps large requests",
  )
  assert_true(
    @plan.effective_page_cap(snap, 0) == @plan.auto_page_cap(snap),
    msg="zero means auto",
  )
  assert_true(
    @plan.effective_page_cap(snap, -3) == @plan.auto_page_cap(snap),
    msg="negative means auto",
  )
  assert_true(@plan.page_cap_clamped(31), msg="31 is clamped")
  assert_true(@plan.page_cap_clamped(30) == false, msg="30 is not clamped")
}

///|
test "page cap: the budget cap shrinks the plan and warns below six pages" {
  let snap = test_snapshot([
    ("pkg-a/main.mbt", 500),
    ("pkg-b/lib.mbt", 300),
    ("pkg-c/util.mbt", 200),
  ])
  let graph = test_graph(["pkg-a", "pkg-b", "pkg-c"])
  let budget = @plan.BudgetLimit::make(0L, 0L, 1)
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    budget,
    "test-model",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  assert_true(
    result.included_count() == 1,
    msg="page cap of 1 keeps exactly one included page",
  )
  let warnings = @plan.page_count_warnings(result)
  assert_true(warnings.length() == 1, msg="fewer than six pages warns once")
  assert_true(
    warnings[0].contains("content may be insufficient"),
    msg="warning text is stable",
  )
}

///|
test "page cap: six pages produce no insufficient-content warning" {
  let paths : Array[String] = [
    "pkg-a", "pkg-b", "pkg-c", "pkg-d", "pkg-e", "pkg-f",
  ]
  let snap = test_snapshot([
    ("pkg-a/main.mbt", 100),
    ("pkg-b/b.mbt", 100),
    ("pkg-c/c.mbt", 100),
    ("pkg-d/d.mbt", 100),
    ("pkg-e/e.mbt", 100),
    ("pkg-f/f.mbt", 100),
  ])
  let graph = test_graph(paths)
  let budget = @plan.BudgetLimit::make(0L, 0L, @plan.PAGE_COUNT_HARD_CAP)
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    budget,
    "test-model",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  assert_true(result.included_count() >= 6, msg="six packages fit the hard cap")
  assert_true(
    @plan.page_count_warnings(result).length() == 0,
    msg="no warning at six or more pages",
  )
}

///|
test "plan_page_path_conflict reports slug collisions among included pages" {
  let (snap, graph) = ss_build(
    [
      ("moon.mod", 30, @model.FileKind::Other),
      ("README.md", 100, @model.FileKind::Documentation),
      ("foo_bar/moon.pkg", 20, @model.FileKind::Other),
      ("foo_bar/lib.mbt", 100, @model.FileKind::Source),
      ("foo-bar/moon.pkg", 20, @model.FileKind::Other),
      ("foo-bar/lib.mbt", 100, @model.FileKind::Source),
    ],
    [
      ("moon.mod", "name = \"demo\"\n"),
      ("foo_bar/moon.pkg", ""),
      ("foo-bar/moon.pkg", ""),
    ],
  )
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "m",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  match @plan.plan_page_path_conflict(result) {
    Some((path, ids)) => {
      assert_eq(path, "modules/foo-bar/foo-bar.md")
      assert_eq(ids.length(), 2)
      assert_eq(ids[0], "foo-bar")
      assert_eq(ids[1], "foo_bar")
    }
    None => abort("expected a page path conflict")
  }
  let (single_snap, single_graph) = ss_build(
    [
      ("moon.mod", 30, @model.FileKind::Other),
      ("README.md", 100, @model.FileKind::Documentation),
      ("foo_bar/moon.pkg", 20, @model.FileKind::Other),
      ("foo_bar/lib.mbt", 100, @model.FileKind::Source),
    ],
    [("moon.mod", "name = \"demo\"\n"), ("foo_bar/moon.pkg", "")],
  )
  let single_input = @plan.PlanInput::make(
    single_snap,
    single_graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "m",
  )
  let single = @plan.plan(single_input, 4.0, 0.002)
  assert_true(
    @plan.plan_page_path_conflict(single) is None,
    msg="single slug has no conflict",
  )
}
