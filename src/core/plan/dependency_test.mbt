///|
fn dep_sorted_contains(
  edges : Array[(String, String)],
  from : String,
  to : String,
) -> Bool {
  for edge in edges {
    if edge.0 == from && edge.1 == to {
      return true
    }
  }
  false
}

///|
fn dep_edges_sorted(edges : Array[(String, String)]) -> Bool {
  let mut i = 1
  while i < edges.length() {
    let prev = edges[i - 1]
    let cur = edges[i]
    if prev.0.lexical_compare(cur.0) > 0 {
      return false
    }
    if prev.0 == cur.0 && prev.1.lexical_compare(cur.1) >= 0 {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn dep_assert_acyclic(edges : Array[(String, String)]) -> Unit {
  let nodes : Array[String] = []
  for (a, b) in edges {
    if !nodes.contains(a) {
      nodes.push(a)
    }
    if !nodes.contains(b) {
      nodes.push(b)
    }
  }
  for start in nodes {
    let seen : Array[String] = []
    let queue : Array[String] = [start]
    let mut head = 0
    while head < queue.length() {
      let current = queue[head]
      head = head + 1
      for (a, b) in edges {
        if a == current {
          if b == start {
            abort("dependency edges contain a cycle")
          }
          if !seen.contains(b) {
            seen.push(b)
            queue.push(b)
          }
        }
      }
    }
  }
}

///|
test "page dependency edges: overview and architecture consume module summaries" {
  let result = signal_plan(30)
  let edges = @plan.page_dependency_edges(result)
  assert_true(dep_edges_sorted(edges), msg="edges are deterministically sorted")
  dep_assert_acyclic(edges)
  let keys : Array[String] = []
  for page in result.pages() {
    if page.included() {
      keys.push(page.dag_node_key())
    }
  }
  assert_true(keys.contains(""), msg="root overview node present")
  assert_true(keys.contains("arch"), msg="workspace architecture node present")
  for key in keys {
    if key != "" {
      assert_true(
        dep_sorted_contains(edges, "", key),
        msg="overview waits for every non-overview page: " + key,
      )
    }
  }
  for key in keys {
    if key != "" && key != "arch" {
      assert_true(
        dep_sorted_contains(edges, "arch", key),
        msg="architecture waits for module summary producer: " + key,
      )
    }
  }
  assert_true(
    !dep_sorted_contains(edges, "arch", ""),
    msg="architecture never waits for overview",
  )
  for key in keys {
    if key != "" && key != "arch" {
      assert_true(
        !dep_sorted_contains(edges, key, "arch"),
        msg="module page never waits for architecture",
      )
      assert_true(
        !dep_sorted_contains(edges, key, ""),
        msg="module page never waits for overview",
      )
    }
  }
}

///|
test "page dependency edges: split parent and children are independent summary producers" {
  let result = split_plan(
    split_thick_entries(),
    split_manifests_with_thick(),
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  let edges = @plan.page_dependency_edges(result)
  assert_true(dep_edges_sorted(edges), msg="sorted")
  dep_assert_acyclic(edges)
  let included : Array[String] = []
  for page in result.pages() {
    if page.included() {
      included.push(page.dag_node_key())
    }
  }
  assert_eq(edges.length(), included.length() - 1)
  for key in included {
    if key != "" {
      assert_true(
        dep_sorted_contains(edges, "", key),
        msg="overview waits for split page: " + key,
      )
    }
  }
  let split_keys : Array[String] = []
  for key in included {
    if key.has_prefix("split:") {
      split_keys.push(key)
    }
  }
  assert_true(split_keys.length() == 4, msg="four split children")
  for (a, b) in edges {
    if a.has_prefix("split:") || b.has_prefix("split:") {
      assert_true(
        a == "" || b == "",
        msg="split parent/child edges are only overview fan-in",
      )
    }
  }
}

///|
test "page dependency edges: no-root plan and empty plan are safe" {
  let graph = test_graph(["pkg-a", "pkg-b", "pkg-c"])
  let snap = test_snapshot([
    ("pkg-a/a.mbt", 500),
    ("pkg-b/b.mbt", 500),
    ("pkg-c/c.mbt", 500),
  ])
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "m",
  )
  let result = @plan.plan(input, 4.0, 0.002)
  let edges = @plan.page_dependency_edges(result)
  assert_true(dep_edges_sorted(edges), msg="sorted")
  dep_assert_acyclic(edges)
  let mut has_overview = false
  let mut arch_key = ""
  for page in result.pages() {
    if page.included() && page.is_overview() {
      has_overview = true
    }
    if page.included() && page.is_architecture() {
      arch_key = page.dag_node_key()
    }
  }
  assert_true(!has_overview, msg="no root package means no overview")
  assert_true(arch_key.length() > 0, msg="architecture root exists")
  for (from, to) in edges {
    assert_true(from != "", msg="no overview key in no-root plan")
    if from == arch_key {
      assert_true(to != arch_key, msg="no self loop")
    }
  }
  let empty_snap = test_snapshot([])
  let empty_graph = test_graph([])
  let empty = @plan.plan(
    @plan.PlanInput::make(
      empty_snap,
      empty_graph,
      @plan.ScopePolicy::Auto,
      @plan.BudgetLimit::default(),
      "m",
    ),
    4.0,
    0.002,
  )
  assert_eq(@plan.page_dependency_edges(empty), [])
}

///|
test "page dependency edges are deterministic across repeated plans" {
  let first = signal_plan(30)
  let second = signal_plan(30)
  assert_eq(
    @plan.page_dependency_edges(first),
    @plan.page_dependency_edges(second),
  )
}
