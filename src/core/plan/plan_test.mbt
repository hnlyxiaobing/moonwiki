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
  assert_true(result.included_count() == 0, msg="nothing in scope")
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
