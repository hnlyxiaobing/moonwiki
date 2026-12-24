// Blackbox L0 tests for thick-package splitting, page identity helpers and
// configurable thin thresholds (ADR-013 P1-1.1).

///|
fn split_plan(
  entries : Array[(String, Int32)],
  manifests : Array[@graph.ManifestText],
  input_mod : (@plan.PlanInput) -> @plan.PlanInput,
  budget : @plan.BudgetLimit,
) -> @plan.PlanResult {
  let snap = test_snapshot(entries)
  let graph_input = match @graph.GraphInput::make(snap, manifests) {
    Ok(value) => value
    Err(_) => abort("fixture graph input")
  }
  let graph = @graph.analyze(graph_input)
  let input = input_mod(
    @plan.PlanInput::make(
      snap,
      graph,
      @plan.ScopePolicy::Auto,
      budget,
      "test-model",
    ),
  )
  @plan.plan(input, 4.0, 0.002)
}

///|
fn split_identity_input(input : @plan.PlanInput) -> @plan.PlanInput {
  input
}

///|
fn split_manifests_with_thick() -> Array[@graph.ManifestText] {
  [
    tree_manifest("moon.mod", "name = \"demo\"\n"),
    tree_manifest("moon.pkg", ""),
    tree_manifest("packages/thick/moon.pkg", ""),
  ]
}

///|
/// Snapshot entries for a root manifest plus one thick package:
/// alpha has 4 files (6000 bytes), beta/delta/epsilon/gamma have 3 files
/// (4200 bytes each), all above the min bytes; direct package files are
/// ignored for grouping but count toward the total.
fn split_thick_entries() -> Array[(String, Int32)] {
  [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/thick/moon.pkg", 20),
    ("packages/thick/README.md", 80),
    ("packages/thick/alpha/a1.mbt", 1500),
    ("packages/thick/alpha/a2.mbt", 1500),
    ("packages/thick/alpha/a3.mbt", 1500),
    ("packages/thick/alpha/a4.mbt", 1500),
    ("packages/thick/beta/b1.mbt", 1400),
    ("packages/thick/beta/b2.mbt", 1400),
    ("packages/thick/beta/b3.mbt", 1400),
    ("packages/thick/delta/d1.mbt", 1400),
    ("packages/thick/delta/d2.mbt", 1400),
    ("packages/thick/delta/d3.mbt", 1400),
    ("packages/thick/epsilon/e1.mbt", 1400),
    ("packages/thick/epsilon/e2.mbt", 1400),
    ("packages/thick/epsilon/e3.mbt", 1400),
    ("packages/thick/gamma/g1.mbt", 1400),
    ("packages/thick/gamma/g2.mbt", 1400),
    ("packages/thick/gamma/g3.mbt", 1400),
  ]
}

///|
fn plan_page_by_identity(
  plan : @plan.PlanResult,
  identity : String,
) -> @plan.PagePlan? {
  for page in plan.pages() {
    if page.page_identity() == identity {
      return Some(page)
    }
  }
  None
}

///|
test "thick package splits deterministically into top-4 child pages" {
  let entries = split_thick_entries()
  let manifests = split_manifests_with_thick()
  let result = split_plan(
    entries,
    manifests,
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  let parent = match plan_page_by_identity(result, "packages/thick") {
    Some(p) => p
    None => abort("thick parent page planned")
  }
  assert_true(!parent.is_split_child(), msg="parent is not a split child")
  assert_true(parent.included(), msg="parent included")
  assert_true(parent.priority() < 13, msg="parent keeps package priority")
  assert_true(
    parent.page_identity() == "packages/thick",
    msg="parent identity unchanged",
  )
  assert_true(
    parent.section_path() == "modules/packages/thick",
    msg="parent section path unchanged: " + parent.section_path(),
  )

  let children : Array[@plan.PagePlan] = []
  for page in result.pages() {
    if page.is_split_child() {
      children.push(page)
    }
  }
  assert_true(children.length() == 4, msg="top 4 child pages planned")
  // Top-4 by (file count desc, segment asc): alpha(4), beta, delta, epsilon.
  let expected = ["alpha", "beta", "delta", "epsilon"]
  let mut matched = 0
  for child in children {
    assert_true(child.included(), msg="child included")
    assert_true(child.priority() == 13, msg="child priority is 13")
    assert_true(
      child.doc_kind() == @document.DocKind::Module,
      msg="child doc kind is Module",
    )
    assert_true(!child.thin(), msg="child is not thin")
    assert_true(
      child.page_identity() == child.section_path(),
      msg="child identity equals its section path",
    )
    assert_true(
      child.split_parent_id() == Some("packages/thick"),
      msg="split parent id is the parent package root",
    )
    let parent_text = match child.parent_id() {
      Some(v) => v
      None => "None"
    }
    assert_true(
      child.parent_id() == Some("modules/packages/thick"),
      msg="tree parent is the parent page tree id: " + parent_text,
    )
    assert_true(child.token_estimate() > 0L, msg="positive token estimate")
    assert_true(child.cost_estimate_cents() > 0L, msg="positive cost estimate")
    assert_true(
      child.include_reason().contains("thick package split"),
      msg="include reason names the split",
    )
    match child.split_segment() {
      Some(seg) =>
        if child.section_path() == "modules/packages/thick/" + seg {
          for want in expected {
            if seg == want {
              matched = matched + 1
            }
          }
        }
      None => ()
    }
  }
  assert_true(matched == 4, msg="exactly the top-4 qualifying segments")
  // Parent children list contains the split children in deterministic order.
  let mut child_count = 0
  for child_id in parent.children() {
    if child_id.has_prefix("modules/packages/thick/") {
      child_count = child_count + 1
    }
  }
  assert_true(child_count == 4, msg="parent lists all split children")
  // No duplicate page identity or section path anywhere.
  let identities : Array[String] = []
  let sections : Array[String] = []
  for page in result.pages() {
    for existing in identities {
      assert_true(
        existing != page.page_identity(),
        msg="duplicate page identity: " + existing,
      )
    }
    for existing in sections {
      assert_true(
        existing != page.section_path(),
        msg="duplicate section path: " + existing,
      )
    }
    identities.push(page.page_identity())
    sections.push(page.section_path())
    // Every DAG node key is unique too.
  }
  let keys : Array[String] = []
  for page in result.pages() {
    for existing in keys {
      assert_true(
        existing != page.dag_node_key(),
        msg="duplicate dag key: " + existing,
      )
    }
    keys.push(page.dag_node_key())
  }
  // Repeated planning produces identical identities and order.
  let again = split_plan(
    entries,
    manifests,
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  let first_order : Array[String] = []
  for page in result.pages() {
    first_order.push(page.page_identity() + "|" + page.section_path())
  }
  let second_order : Array[String] = []
  for page in again.pages() {
    second_order.push(page.page_identity() + "|" + page.section_path())
  }
  assert_true(first_order.length() == second_order.length(), msg="same length")
  for i in 0..<first_order.length() {
    assert_true(
      first_order[i] == second_order[i],
      msg="deterministic plan order at " + i.to_string(),
    )
  }
  // Child tree ids remain Module in strict validate derivation.
  assert_true(
    @document.doc_kind_for_tree_path("modules/packages/thick/alpha/page.md") ==
    Some(@document.DocKind::Module),
    msg="child tree path derives Module",
  )
}

///|
test "thick split thresholds: total files, group count, files and bytes" {
  // Total eligible files under the package root < 12 -> no split even when
  // two groups each qualify internally (8 + 2 manifest/direct = 10).
  let small_total : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/thick/moon.pkg", 20),
    ("packages/thick/README.md", 80),
    ("packages/thick/alpha/a1.mbt", 1500),
    ("packages/thick/alpha/a2.mbt", 1500),
    ("packages/thick/alpha/a3.mbt", 1500),
    ("packages/thick/beta/b1.mbt", 1500),
    ("packages/thick/beta/b2.mbt", 1500),
    ("packages/thick/beta/b3.mbt", 1500),
  ]
  let r1 = split_plan(
    small_total,
    split_manifests_with_thick(),
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  for page in r1.pages() {
    assert_true(!page.is_split_child(), msg="total below 12: no split")
  }
  // Only one qualifying subdir (second group has 2 files) -> no split.
  let one_group : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/thick/moon.pkg", 20),
    ("packages/thick/alpha/a1.mbt", 1500),
    ("packages/thick/alpha/a2.mbt", 1500),
    ("packages/thick/alpha/a3.mbt", 1500),
    ("packages/thick/alpha/a4.mbt", 1500),
    ("packages/thick/alpha/a5.mbt", 1500),
    ("packages/thick/alpha/a6.mbt", 1500),
    ("packages/thick/alpha/a7.mbt", 1500),
    ("packages/thick/alpha/a8.mbt", 1500),
    ("packages/thick/beta/b1.mbt", 1500),
    ("packages/thick/beta/b2.mbt", 1500),
  ]
  let r2 = split_plan(
    one_group,
    split_manifests_with_thick(),
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  for page in r2.pages() {
    assert_true(!page.is_split_child(), msg="one qualifying group: no split")
  }
  // A group below the byte threshold (3 files x 1000 = 3000 < 4096) does not
  // qualify; only alpha qualifies -> no split.
  let low_bytes : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/thick/moon.pkg", 20),
    ("packages/thick/alpha/a1.mbt", 1500),
    ("packages/thick/alpha/a2.mbt", 1500),
    ("packages/thick/alpha/a3.mbt", 1500),
    ("packages/thick/alpha/a4.mbt", 1500),
    ("packages/thick/alpha/a5.mbt", 1500),
    ("packages/thick/alpha/a6.mbt", 1500),
    ("packages/thick/beta/b1.mbt", 1000),
    ("packages/thick/beta/b2.mbt", 1000),
    ("packages/thick/beta/b3.mbt", 1000),
  ]
  let r3 = split_plan(
    low_bytes,
    split_manifests_with_thick(),
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  for page in r3.pages() {
    assert_true(!page.is_split_child(), msg="subdir below 4096 bytes: no split")
  }
  // A group with fewer than 3 files (2 x 3000 bytes) does not qualify.
  let low_files : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/thick/moon.pkg", 20),
    ("packages/thick/alpha/a1.mbt", 1500),
    ("packages/thick/alpha/a2.mbt", 1500),
    ("packages/thick/alpha/a3.mbt", 1500),
    ("packages/thick/alpha/a4.mbt", 1500),
    ("packages/thick/alpha/a5.mbt", 1500),
    ("packages/thick/alpha/a6.mbt", 1500),
    ("packages/thick/beta/b1.mbt", 3000),
    ("packages/thick/beta/b2.mbt", 3000),
  ]
  let r4 = split_plan(
    low_files,
    split_manifests_with_thick(),
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  for page in r4.pages() {
    assert_true(!page.is_split_child(), msg="subdir below 3 files: no split")
  }
}

///|
test "split child path collision with nested package is uniquified" {
  let entries : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/thick/moon.pkg", 20),
    ("packages/thick/alpha/moon.pkg", 20),
    ("packages/thick/alpha/a1.mbt", 1500),
    ("packages/thick/alpha/a2.mbt", 1500),
    ("packages/thick/alpha/a3.mbt", 1500),
    ("packages/thick/alpha/a4.mbt", 1500),
    ("packages/thick/beta/b1.mbt", 1400),
    ("packages/thick/beta/b2.mbt", 1400),
    ("packages/thick/beta/b3.mbt", 1400),
    ("packages/thick/delta/d1.mbt", 1400),
    ("packages/thick/delta/d2.mbt", 1400),
    ("packages/thick/delta/d3.mbt", 1400),
    ("packages/thick/epsilon/e1.mbt", 1400),
    ("packages/thick/epsilon/e2.mbt", 1400),
    ("packages/thick/epsilon/e3.mbt", 1400),
  ]
  let manifests = [
    tree_manifest("moon.mod", "name = \"demo\"\n"),
    tree_manifest("moon.pkg", ""),
    tree_manifest("packages/thick/moon.pkg", ""),
    tree_manifest("packages/thick/alpha/moon.pkg", ""),
  ]
  let result = split_plan(
    entries,
    manifests,
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  let nested = match plan_page_by_identity(result, "packages/thick/alpha") {
    Some(p) => p
    None => abort("nested package page planned")
  }
  assert_true(
    nested.section_path() == "modules/packages/thick/alpha",
    msg="nested package keeps its natural path: " + nested.section_path(),
  )
  assert_true(!nested.is_split_child(), msg="nested package is not a child")
  let mut split_alpha : @plan.PagePlan? = None
  for page in result.pages() {
    if page.is_split_child() && page.split_segment() == Some("alpha") {
      split_alpha = Some(page)
    }
  }
  let child = match split_alpha {
    Some(p) => p
    None => abort("split alpha child planned")
  }
  assert_true(
    child.section_path() == "modules/packages/thick/alpha-2",
    msg="colliding child path gets a -2 suffix: " + child.section_path(),
  )
  assert_true(
    child.page_identity() == "modules/packages/thick/alpha-2",
    msg="child identity uses the uniquified section path",
  )
  assert_true(
    child.split_segment() == Some("alpha"),
    msg="evidence scope segment stays the real directory",
  )
  let identities : Array[String] = []
  let sections : Array[String] = []
  for page in result.pages() {
    for existing in identities {
      assert_true(existing != page.page_identity(), msg="unique page id")
    }
    for existing in sections {
      assert_true(existing != page.section_path(), msg="unique section path")
    }
    identities.push(page.page_identity())
    sections.push(page.section_path())
  }
}

///|
test "shrink drops split children first and visibility ignores them" {
  let entries = split_thick_entries()
  let manifests = split_manifests_with_thick()
  let full = split_plan(
    entries,
    manifests,
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  let visibility = @plan.package_visibility(full)
  assert_true(visibility.recognized() == 2, msg="root + thick recognized")
  assert_true(visibility.deep() == 2, msg="both deep; children not counted")
  assert_true(visibility.thin() == 0, msg="no thin packages")

  // Cap at 2 pages: only root overview (priority 1) and the thick package
  // page survive; all priority-13 children are dropped first.
  let shrunk = split_plan(
    entries,
    manifests,
    split_identity_input,
    @plan.BudgetLimit::make(0L, 0L, 2),
  )
  assert_true(shrunk.included_count() == 2, msg="two pages survive")
  let mut parent_included = false
  for page in shrunk.pages() {
    if page.page_identity() == "packages/thick" {
      parent_included = page.included()
    }
    if page.is_split_child() {
      assert_true(!page.included(), msg="split child dropped first")
    }
  }
  assert_true(parent_included, msg="package identity page survives")
  match shrunk.outcome() {
    @plan.Partial(_) => ()
    @plan.Full => abort("expected Partial after shrink")
  }
  let shrunk_visibility = @plan.package_visibility(shrunk)
  assert_true(
    shrunk_visibility.recognized() == 2,
    msg="visibility recognized unaffected by children",
  )
  assert_true(shrunk_visibility.deep() == 2, msg="visibility still complete")
  // Children never inflate the plan structural page count beyond the cap.
  assert_true(shrunk.included_count() <= 2, msg="hard page cap holds")
}

///|
test "thin thresholds default unchanged and configurable" {
  // tiny: one manifest file (20 bytes) -> thin under defaults.
  let entries : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/small/moon.pkg", 20),
    ("packages/small/x.mbt", 100),
    ("packages/bigfile/moon.pkg", 5000),
  ]
  let manifests = [
    tree_manifest("moon.mod", "name = \"demo\"\n"),
    tree_manifest("moon.pkg", ""),
    tree_manifest("packages/small/moon.pkg", ""),
    tree_manifest("packages/bigfile/moon.pkg", ""),
  ]
  let r = split_plan(
    entries,
    manifests,
    split_identity_input,
    @plan.BudgetLimit::default(),
  )
  let mut small_default : @plan.PagePlan? = None
  let mut bigfile_default : @plan.PagePlan? = None
  for page in r.pages() {
    if page.package_root().to_string() == "packages/small" {
      small_default = Some(page)
    }
    if page.package_root().to_string() == "packages/bigfile" {
      bigfile_default = Some(page)
    }
  }
  match small_default {
    Some(p) => {
      assert_true(!p.thin(), msg="2 files > default 1: not thin")
      assert_true(p.included(), msg="included under defaults")
    }
    None => abort("small page planned")
  }
  match bigfile_default {
    Some(p) => {
      assert_true(!p.thin(), msg="5000 bytes > default 4096: not thin")
      assert_true(p.included(), msg="bigfile included under defaults")
    }
    None => abort("bigfile page planned")
  }
  // Explicit (0, 0) means built-in defaults -> identical behaviour.
  let r_defaults = split_plan(
    entries,
    manifests,
    fn(input) { input.with_thin_thresholds(0, 0L) },
    @plan.BudgetLimit::default(),
  )
  for page in r_defaults.pages() {
    if page.package_root().to_string() == "packages/small" {
      assert_true(!page.thin(), msg="0/0 keeps default thin rule")
    }
  }
  // Configured thresholds: files <= 2 makes packages/small thin; bytes
  // <= 8192 makes packages/bigfile (1 file, 5000 bytes) thin.
  let r_configured = split_plan(
    entries,
    manifests,
    fn(input) { input.with_thin_thresholds(2, 8192L) },
    @plan.BudgetLimit::default(),
  )
  let mut saw_small_thin = false
  let mut saw_bigfile_thin = false
  for page in r_configured.pages() {
    if page.package_root().to_string() == "packages/small" {
      saw_small_thin = page.thin() && !page.included()
    }
    if page.package_root().to_string() == "packages/bigfile" {
      saw_bigfile_thin = page.thin() && !page.included()
    }
  }
  assert_true(saw_small_thin, msg="configured file threshold makes small thin")
  assert_true(
    saw_bigfile_thin,
    msg="configured byte threshold makes bigfile thin",
  )
}

///|
test "split child token estimates reflect bounded context scope not whole package bytes" {
  let entries : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 100),
    ("packages/thick/moon.pkg", 20),
    ("packages/thick/README.md", 80),
  ]
  for seg in ["alpha", "beta", "gamma", "delta"] {
    for idx in 1..<=3 {
      entries.push(
        ("packages/thick/" + seg + "/f" + idx.to_string() + ".mbt", 60_000),
      )
    }
  }
  let result = split_plan(
    entries,
    split_manifests_with_thick(),
    split_identity_input,
    @plan.BudgetLimit::unlimited(),
  )
  let mut parent_seen = false
  let mut child_count = 0
  for page in result.pages() {
    if page.included() &&
      page.package_root().to_string() == "packages/thick" &&
      !page.is_split_child() {
      parent_seen = true
      assert_true(
        page.token_estimate() <= 20_000L,
        msg="parent estimate bounded by context cap, got " +
          page.token_estimate().to_string(),
      )
    }
    if page.included() && page.is_split_child() {
      child_count = child_count + 1
      assert_true(
        page.token_estimate() > 0L && page.token_estimate() <= 20_000L,
        msg="child estimate bounded by own context cap, got " +
          page.token_estimate().to_string(),
      )
    }
  }
  assert_true(parent_seen, msg="thick parent page present")
  assert_eq(child_count, 4, msg="four split children planned")
}
