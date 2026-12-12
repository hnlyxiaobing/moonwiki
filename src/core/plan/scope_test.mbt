// Blackbox L0 tests for apply_scope (contract: core:plan@v1).

///|
test "apply_scope: Auto includes every recognised package" {
  let graph = test_graph(["pkg-a", "pkg-b", "pkg-c"])
  let result = scope_result(graph, @plan.ScopePolicy::Auto)
  let included = result.included()
  assert_true(
    included.length() == 3,
    msg="auto should include all three packages",
  )
}

///|
test "apply_scope: IncludeList keeps only listed packages" {
  let graph = test_graph(["pkg-a", "pkg-b", "pkg-c"])
  let result = scope_result(graph, @plan.ScopePolicy::IncludeList(["pkg-a"]))
  assert_true(result.included().length() == 1, msg="exactly one included")
  let first = result.included()[0]
  assert_true(first.to_string() == "pkg-a", msg="pkg-a selected")
  assert_true(result.excluded().length() == 2, msg="two excluded")
}

///|
test "apply_scope: IncludeList silently ignores absent roots" {
  let graph = test_graph(["pkg-a"])
  let result = scope_result(
    graph,
    @plan.ScopePolicy::IncludeList(["pkg-a", "does-not-exist"]),
  )
  assert_true(result.included().length() == 1, msg="only pkg-a included")
}

///|
test "apply_scope: ExcludeList drops listed packages" {
  let graph = test_graph(["pkg-a", "pkg-b", "pkg-c"])
  let result = scope_result(graph, @plan.ScopePolicy::ExcludeList(["pkg-b"]))
  assert_true(result.included().length() == 2, msg="2 included after exclude")
  assert_true(result.excluded().length() == 1, msg="1 excluded")
}

///|
test "apply_scope: ExcludeList with absent roots is a no-op" {
  let graph = test_graph(["pkg-a"])
  let result = scope_result(graph, @plan.ScopePolicy::ExcludeList(["ghost"]))
  assert_true(result.included().length() == 1, msg="nothing excluded")
}

///|
test "apply_scope: empty graph yields empty included/excluded" {
  let graph = test_graph([])
  let result = scope_result(graph, @plan.ScopePolicy::Auto)
  assert_true(result.included().length() == 0, msg="no packages in empty graph")
  assert_true(result.excluded().length() == 0, msg="no excluded either")
}

///|
test "apply_scope: included order matches deterministic graph order" {
  let graph = test_graph(["z", "a", "m"])
  let result = scope_result(graph, @plan.ScopePolicy::Auto)
  let inc = result.included()
  assert_true(inc.length() >= 3, msg="three packages")
  // By code-unit path order: "a" < "m" < "z".
  assert_true(inc[0].to_string() == "a", msg="a first")
  assert_true(inc[1].to_string() == "m", msg="m second")
  assert_true(inc[2].to_string() == "z", msg="z third")
}

///|
test "apply_scope: IncludeList expands package globs deterministically" {
  let graph = test_graph(["apps", "pkg-api", "pkg-shared"])
  let result = scope_result(graph, @plan.ScopePolicy::IncludeList(["pkg-*"]))
  let inc = result.included()
  assert_true(inc.length() == 2, msg="two packages matched")
  assert_true(inc[0].to_string() == "pkg-api", msg="lexicographic first")
  assert_true(inc[1].to_string() == "pkg-shared", msg="lexicographic second")
  assert_true(result.excluded().length() == 1, msg="apps excluded")
}

///|
test "apply_scope: ExcludeList expands package globs" {
  let graph = test_graph(["apps", "pkg-api", "pkg-shared"])
  let result = scope_result(graph, @plan.ScopePolicy::ExcludeList(["pkg-*"]))
  assert_true(result.included().length() == 1, msg="one package kept")
  assert_true(result.included()[0].to_string() == "apps", msg="apps kept")
}

///|
test "apply_scope: Filtered adds includes and removes excludes" {
  let graph = test_graph(["apps", "pkg-api", "pkg-old"])
  let result = scope_result(
    graph,
    @plan.ScopePolicy::Filtered(["pkg-*"], ["apps"], ["pkg-old"]),
  )
  let inc = result.included()
  assert_true(inc.length() == 2, msg="two included")
  assert_true(inc[0].to_string() == "apps", msg="force-included app")
  assert_true(inc[1].to_string() == "pkg-api", msg="base package")
  assert_true(result.excluded().length() == 1, msg="force-excluded pkg-old")
}

///|
test "apply_scope: Filtered exclusion wins over inclusion" {
  let graph = test_graph(["pkg-a", "pkg-b"])
  let result = scope_result(
    graph,
    @plan.ScopePolicy::Filtered([], ["pkg-a"], ["pkg-a"]),
  )
  assert_true(result.included().length() == 1, msg="only pkg-b kept")
  assert_true(
    result.included()[0].to_string() == "pkg-b",
    msg="the intersection is excluded",
  )
}
