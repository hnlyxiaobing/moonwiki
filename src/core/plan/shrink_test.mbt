// Blackbox L0 tests for shrink (contract: core:plan@v1).

///|
test "shrink: pages fit budget -> outcome None" {
  let p1 = @plan.PagePlan::make(
    pp("a"),
    @plan.CorePackage,
    3,
    100,
    1,
    true,
    "core",
    None,
  )
  let p2 = @plan.PagePlan::make(
    pp("b"),
    @plan.ReferencedPackage,
    5,
    200,
    2,
    true,
    "ref",
    None,
  )
  let budget = @plan.BudgetLimit::default()
  let depths : Array[Int32] = [1, 5]
  let (result, reason) = @plan.shrink([p1, p2], depths, budget)
  assert_true(reason == None, msg="no shrinking needed")
  assert_true(result.length() == 2, msg="both pages kept")
  for page in result {
    assert_true(page.included(), msg="each page still included")
  }
}

///|
test "shrink: token budget exceeded -> removes lowest priority page" {
  let arch = @plan.PagePlan::make(
    pp(""),
    @plan.Architecture,
    1,
    100,
    1,
    true,
    "root",
    None,
  )
  let entry = @plan.PagePlan::make(
    pp("main"),
    @plan.Entry,
    2,
    100,
    1,
    true,
    "entry",
    None,
  )
  let ref_pkg = @plan.PagePlan::make(
    pp("deep"),
    @plan.ReferencedPackage,
    5,
    500,
    5,
    true,
    "ref",
    None,
  )
  // Token cap at 300: arch(100) + entry(100) = 200, ref_pkg(500) overflows.
  let limited = @plan.BudgetLimit::make(300, 0, 0)
  let depths : Array[Int32] = [0, 1, 8]
  let pages : Array[@plan.PagePlan] = [arch, entry, ref_pkg]
  let (result, reason) = @plan.shrink(pages, depths, limited)
  assert_true(reason != None, msg="shrink reason expected")
  let reasons = match reason {
    Some(r) => r
    None => ""
  }
  assert_true(reasons.contains("token"), msg="token budget reason: " + reasons)
  // Architecture and Entry must survive.
  match find_page(result, @plan.Architecture) {
    Some(p) => assert_true(p.included(), msg="arch included")
    None => abort("architecture must not be removed")
  }
  match find_page(result, @plan.Entry) {
    Some(p) => assert_true(p.included(), msg="entry included")
    None => abort("entry must not be removed")
  }
  match find_page(result, @plan.ReferencedPackage) {
    Some(p) => assert_true(!p.included(), msg="referenced excluded")
    None => abort("referenced page missing")
  }
}

///|
test "shrink: pages fit unlimited budget -> no removal" {
  let p = @plan.PagePlan::make(
    pp("x"),
    @plan.ReferencedPackage,
    5,
    999_999,
    99999,
    true,
    "hi",
    None,
  )
  let budget = @plan.BudgetLimit::unlimited()
  let depths : Array[Int32] = [1]
  let (result, reason) = @plan.shrink([p], depths, budget)
  assert_true(reason == None, msg="unlimited no reason")
  assert_true(result[0].included(), msg="page kept")
}

///|
test "shrink: entry + arch alone exceed token budget -> Partial with reason" {
  let arch = @plan.PagePlan::make(
    pp(""),
    @plan.Architecture,
    1,
    500,
    5,
    true,
    "root",
    None,
  )
  let entry = @plan.PagePlan::make(
    pp("main"),
    @plan.Entry,
    2,
    500,
    5,
    true,
    "entry",
    None,
  )
  // Only 50 token budget — arch alone is 500.
  let limited = @plan.BudgetLimit::make(50, 0, 0)
  let depths : Array[Int32] = [0, 1]
  let pages : Array[@plan.PagePlan] = [arch, entry]
  let (result, reason) = @plan.shrink(pages, depths, limited)
  assert_true(
    reason != None,
    msg="shrink reason expected for immune over budget",
  )
  let reasons = match reason {
    Some(r) => r
    None => ""
  }
  assert_true(
    reasons.contains("entry + architecture"),
    msg="immune over budget reason",
  )
  // Both must still be included (shrink does NOT remove immune pages).
  assert_true(result.length() == 2, msg="both pages preserved")
}

///|
test "shrink: page-count cap removes low-priority pages before high" {
  let arch = @plan.PagePlan::make(
    pp(""),
    @plan.Architecture,
    1,
    50,
    1,
    true,
    "root",
    None,
  )
  let entry = @plan.PagePlan::make(
    pp("main"),
    @plan.Entry,
    2,
    50,
    1,
    true,
    "entry",
    None,
  )
  let core = @plan.PagePlan::make(
    pp("core"),
    @plan.CorePackage,
    3,
    50,
    1,
    true,
    "core",
    None,
  )
  let dep = @plan.PagePlan::make(
    pp("dep"),
    @plan.DependencyPackage,
    4,
    50,
    1,
    true,
    "dep",
    None,
  )
  let ref_pkg = @plan.PagePlan::make(
    pp("ref"),
    @plan.ReferencedPackage,
    5,
    50,
    1,
    true,
    "ref",
    None,
  )
  // Only allow 3 pages total.
  let limited = @plan.BudgetLimit::make(0, 0, 3)
  let depths : Array[Int32] = [0, 1, 1, 3, 8]
  let pages : Array[@plan.PagePlan] = [arch, entry, core, dep, ref_pkg]
  let (result, reason) = @plan.shrink(pages, depths, limited)
  assert_true(reason != None, msg="shrink reason expected")
  // Architecture, Entry, Core should stay (priority 1,2,3).
  // Dependency and Referenced should go (priority 4,5).
  let arch_p = match find_page(result, @plan.Architecture) {
    Some(p) => p
    None => abort("arch")
  }
  assert_true(arch_p.included(), msg="arch kept")
  let entry_p = match find_page(result, @plan.Entry) {
    Some(p) => p
    None => abort("entry")
  }
  assert_true(entry_p.included(), msg="entry kept")
  let core_p = match find_page(result, @plan.CorePackage) {
    Some(p) => p
    None => abort("core")
  }
  assert_true(core_p.included(), msg="core kept")
  let dep_p = match find_page(result, @plan.DependencyPackage) {
    Some(p) => p
    None => abort("dep")
  }
  assert_true(!dep_p.included(), msg="dep removed")
  let ref_p = match find_page(result, @plan.ReferencedPackage) {
    Some(p) => p
    None => abort("ref")
  }
  assert_true(!ref_p.included(), msg="ref removed")
}

///|
test "shrink: scope-excluded page preserves its original exclude_reason" {
  // A page already excluded by scope must not be touched by shrinking.
  let excluded_by_scope = @plan.PagePlan::make(
    pp("ghost"),
    @plan.ReferencedPackage,
    5,
    500,
    5,
    false, // already excluded by scope
    "remaining reachable package",
    Some("excluded by scope policy"),
  )
  let core = @plan.PagePlan::make(
    pp("core"),
    @plan.CorePackage,
    3,
    500,
    5,
    true,
    "core",
    None,
  )
  // Tiny token budget forces shrink to remove `core`.
  let limited = @plan.BudgetLimit::make(100, 0, 0)
  let depths : Array[Int32] = [8, 1]
  let pages : Array[@plan.PagePlan] = [excluded_by_scope, core]
  let (result, reason) = @plan.shrink(pages, depths, limited)
  assert_true(reason != None, msg="shrink reason expected")
  // The scope-excluded page must keep its original reason unchanged.
  let ghost_p = result[0]
  let ghost_reason = ghost_p.exclude_reason()
  match ghost_reason {
    Some(r) =>
      assert_true(
        r == "excluded by scope policy",
        msg="scope reason preserved, got: " + r,
      )
    None => assert_true(false, msg="scope reason missing")
  }
  assert_true(!ghost_p.included(), msg="still not included")
  // Core got shrunk because it was included.
  let core_p = result[1]
  assert_true(!core_p.included(), msg="core removed by shrink")
  let core_reason = match core_p.exclude_reason() {
    Some(r) => r
    None => ""
  }
  assert_true(
    core_reason.contains("token budget"),
    msg="core has budget reason, got: " + core_reason,
  )
}
