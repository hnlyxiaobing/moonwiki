// Blackbox L0 tests for six-factor scope scoring and micro-USD cost shrinking
// (ADR-052, product-spec §5.6). Pure offline fixtures only.

///|
fn ss_repo_path(path : String) -> @model.RepoPath {
  match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(_) => abort("fixture path invalid: " + path)
  }
}

///|
fn ss_file(
  path : String,
  size : Int32,
  kind : @model.FileKind,
) -> @model.FileEntry {
  match
    @model.FileEntry::make(
      ss_repo_path(path),
      size,
      "ts",
      kind,
      "hash-" + path,
      true,
      None,
      @model.Sensitivity::Normal,
    ) {
    Ok(e) => e
    Err(_) => abort("fixture file entry failed: " + path)
  }
}

///|
fn ss_build(
  files : Array[(String, Int32, @model.FileKind)],
  manifests : Array[(String, String)],
) -> (@model.Snapshot, @graph.PackageGraph) {
  let entries : Array[@model.FileEntry] = []
  for f in files {
    entries.push(ss_file(f.0, f.1, f.2))
  }
  let snap = match
    @model.Snapshot::make(
      "ss-snap",
      Some("commit"),
      @model.SourceKind::Git,
      "",
      "pol",
      "man",
      entries,
    ) {
    Ok(s) => s
    Err(_) => abort("fixture snapshot failed")
  }
  let mtexts : Array[@graph.ManifestText] = []
  for m in manifests {
    mtexts.push(@graph.ManifestText::make(ss_repo_path(m.0), m.1))
  }
  let ginput = match @graph.GraphInput::make(snap, mtexts) {
    Ok(g) => g
    Err(_) => abort("fixture graph input failed")
  }
  (snap, @graph.analyze(ginput))
}

///|
fn ss_plan_input(
  snap : @model.Snapshot,
  graph : @graph.PackageGraph,
  budget : @plan.BudgetLimit,
) -> @plan.PlanInput {
  @plan.PlanInput::make(snap, graph, @plan.ScopePolicy::Auto, budget, "m")
}

///|
fn ss_node_bytes(snap : @model.Snapshot, root_str : String) -> Int64 {
  let mut total = 0L
  for entry in snap.entries() {
    if !entry.eligible() {
      continue
    }
    let p = entry.path().to_string()
    let under = if root_str.length() == 0 {
      true
    } else {
      p == root_str || p.has_prefix(root_str + "/")
    }
    if under {
      total = total + entry.size().to_int64()
    }
  }
  total
}

///|
fn ss_pct(value : Int64, max_value : Int64) -> Int32 {
  if value <= 0L || max_value <= 0L {
    0
  } else {
    let v = value * 100L / max_value
    if v > 100L {
      100
    } else {
      v.to_int()
    }
  }
}

///|
fn ss_fan_in_of(graph : @graph.PackageGraph, root_str : String) -> Int64 {
  for fi in graph.fan_in() {
    if fi.root().to_string() == root_str {
      let c = fi.count().to_int64()
      return if c > 0L { c } else { 0L }
    }
  }
  0L
}

///|
fn ss_is_entry(graph : @graph.PackageGraph, root_str : String) -> Bool {
  match graph.find_node(pp(root_str)) {
    Some(node) =>
      match node.entry() {
        Some(_) => true
        None => false
      }
    None => false
  }
}

///|
fn ss_package_page(
  result : @plan.PlanResult,
  root_str : String,
) -> @plan.PagePlan? {
  for page in result.pages() {
    if !page.is_split_child() &&
      !page.is_other_modules_index() &&
      page.package_root().to_string() == root_str {
      return Some(page)
    }
  }
  None
}

///|
fn ss_expect_score(
  result : @plan.PlanResult,
  root_str : String,
  expected : Int32,
) -> Unit raise {
  match ss_package_page(result, root_str) {
    Some(page) => {
      assert_true(
        page.scope_score_bps() >= 0 && page.scope_score_bps() <= 10000,
      )
      assert_eq(
        page.scope_score_bps(),
        expected,
        msg="scope score mismatch for " + root_str,
      )
    }
    None => abort("package page missing: " + root_str)
  }
}

///|
test "estimate_cost_micros rounds up conservatively and PagePlan::make keeps legacy defaults" {
  assert_eq(@plan.estimate_cost_micros(1000, 0.0003), 300L)
  assert_eq(@plan.estimate_cost_micros(2000, 0.0003), 600L)
  assert_eq(@plan.estimate_cost_micros(0, 0.002), 0L)
  assert_eq(@plan.estimate_cost_micros(-5, 0.002), 0L)
  assert_eq(@plan.estimate_cost_micros(1000, 0.0), 0L)
  assert_eq(@plan.estimate_cost_micros(1000, -0.002), 0L)
  // Sub-micro fractions round up to 1 micro-USD, never silently to zero.
  assert_eq(@plan.estimate_cost_micros(1, 0.0000015), 1L)
  // Per-page cent rounding inflates a 300 micro-USD estimate to 1 cent.
  assert_eq(@plan.estimate_cost_cents(1000, 0.0003), 1L)
  let p = @plan.PagePlan::make(
    pp("pkg/x"),
    @plan.PageKind::DependencyPackage,
    4,
    1000L,
    3L,
    true,
    "ok",
    None,
  )
  assert_eq(p.cost_estimate_cents(), 3L)
  assert_eq(p.cost_estimate_micros(), 30_000L)
  assert_eq(p.scope_score_bps(), 0)
  let z = @plan.PagePlan::make(
    pp("pkg/z"),
    @plan.PageKind::DependencyPackage,
    4,
    0L,
    0L,
    true,
    "ok",
    None,
  )
  assert_eq(z.cost_estimate_micros(), 0L)
  let neg = @plan.PagePlan::make(
    pp("pkg/n"),
    @plan.PageKind::DependencyPackage,
    4,
    0L,
    -2L,
    true,
    "ok",
    None,
  )
  assert_eq(neg.cost_estimate_micros(), 0L)
}

///|
test "six-factor scope score matches weights normalization and bounds exactly" {
  let files : Array[(String, Int32, @model.FileKind)] = [
    ("packages/a/package.json", 60, @model.FileKind::Manifest),
    ("packages/a/lib.ts", 400, @model.FileKind::Source),
    ("packages/a/internal/secret.ts", 200, @model.FileKind::Source),
    ("packages/a/_gen.ts", 100, @model.FileKind::Source),
    ("packages/a/README.md", 100, @model.FileKind::Documentation),
    ("packages/b/package.json", 50, @model.FileKind::Manifest),
    ("packages/b/index.ts", 300, @model.FileKind::Source),
    ("packages/b/src/util.ts", 200, @model.FileKind::Source),
    ("packages/b/private/key.ts", 100, @model.FileKind::Source),
    ("packages/b/README.md", 300, @model.FileKind::Documentation),
    ("packages/c/package.json", 40, @model.FileKind::Manifest),
    ("packages/c/mod.ts", 500, @model.FileKind::Source),
    ("packages/c/README.md", 200, @model.FileKind::Documentation),
    ("packages/d/package.json", 40, @model.FileKind::Manifest),
    ("packages/d/test_helper.ts", 150, @model.FileKind::Source),
    ("packages/d/api.ts", 350, @model.FileKind::Source),
    ("packages/d/README.md", 50, @model.FileKind::Documentation),
  ]
  let manifests : Array[(String, String)] = [
    (
      "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
    ),
    ("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
    (
      "packages/c/package.json", "{\n  \"name\": \"c\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\",\n    \"d\": \"workspace:*\"\n  }\n}\n",
    ),
    (
      "packages/d/package.json", "{\n  \"name\": \"d\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
    ),
  ]
  let (snap, graph) = ss_build(files, manifests)
  let budget = @plan.BudgetLimit::make(0L, 0L, 0)
  let input = ss_plan_input(snap, graph, budget)
  let res = @plan.plan(input, 4.0, 0.0003)

  // Fixture preconditions: graph recognized expected nodes/fan-in/entrypoints.
  let max_fan_in = 3L
  assert_eq(ss_fan_in_of(graph, "packages/b"), 3L)
  assert_eq(ss_fan_in_of(graph, "packages/d"), 1L)
  assert_true(ss_is_entry(graph, "packages/b"))
  assert_true(!ss_is_entry(graph, "packages/a"))

  let mut max_size = 0L
  for node in graph.nodes() {
    let b = ss_node_bytes(snap, node.root().to_string())
    if b > max_size {
      max_size = b
    }
  }
  assert_true(max_size > 0L)

  // Hand-derived per-package factors (each 0..=100):
  // a: f=0, e=0, p=1/3->33, d=100-100/800=88, churn=0
  let f_a = ss_pct(ss_fan_in_of(graph, "packages/a"), max_fan_in)
  let p_a = 33
  let d_a = 88
  let s_a = ss_pct(ss_node_bytes(snap, "packages/a"), max_size)
  let e_a : Int32 = 0
  assert_eq(f_a, 0)
  let expected_a_no_churn = 30 * f_a + 20 * e_a + 15 * p_a + 15 * d_a + 10 * s_a
  ss_expect_score(res, "packages/a", expected_a_no_churn)

  // b: f=100, e=100, p=2/3->66, d=100-300/900=67, size
  let f_b = ss_pct(ss_fan_in_of(graph, "packages/b"), max_fan_in)
  assert_eq(f_b, 100)
  let expected_b_no_churn = 30 * 100 +
    20 * 100 +
    15 * 66 +
    15 * 67 +
    10 * ss_pct(ss_node_bytes(snap, "packages/b"), max_size)
  ss_expect_score(res, "packages/b", expected_b_no_churn)

  // d: f=1/3->33, e=0, p=1/2->50, d=100-50/550=91
  let f_d = ss_pct(ss_fan_in_of(graph, "packages/d"), max_fan_in)
  assert_eq(f_d, 33)
  let expected_d_no_churn = 30 * f_d +
    15 * 50 +
    15 * 91 +
    10 * ss_pct(ss_node_bytes(snap, "packages/d"), max_size)
  ss_expect_score(res, "packages/d", expected_d_no_churn)

  // Churn input: duplicate roots sum, negatives clamp to 0, permutation invariant.
  let churn_a = [("packages/b", 60L), ("packages/d", 30L)]
  let churn_b = [("packages/d", 10L), ("packages/b", 60L), ("packages/d", 20L)]
  let churn_c = [("packages/a", -50L), ("packages/d", 30L), ("packages/b", 60L)]
  let input_a = input.with_churn_counts(churn_a)
  // Original caller array is not mutated and input remains immutable copy.
  assert_eq(churn_a.length(), 2)
  let res_a = @plan.plan(input_a, 4.0, 0.0003)
  let res_b = @plan.plan(input.with_churn_counts(churn_b), 4.0, 0.0003)
  let res_c = @plan.plan(input.with_churn_counts(churn_c), 4.0, 0.0003)
  assert_eq(res_a.pages(), res_b.pages())
  assert_eq(res_a.pages(), res_c.pages())

  // Churn adds exactly 10 * churn_pct basis points relative to churn=0 baseline.
  // max_churn = 60 -> b:100, d:50, a:0, c:0.
  ss_expect_score(res_a, "packages/a", expected_a_no_churn + 0)
  ss_expect_score(res_a, "packages/b", expected_b_no_churn + 10 * 100)
  ss_expect_score(res_a, "packages/d", expected_d_no_churn + 10 * 50)
  let c_no_churn_pct : Int32 = 100
  let expected_c_churn = 30 * 0 +
    20 * 0 +
    15 * c_no_churn_pct +
    15 * 72 +
    10 * ss_pct(ss_node_bytes(snap, "packages/c"), max_size) +
    10 * 0
  ss_expect_score(res_a, "packages/c", expected_c_churn)
}

///|
test "planner micro-USD cost budget avoids per-page cent inflation and shrinks by score" {
  let files : Array[(String, Int32, @model.FileKind)] = []
  let manifests : Array[(String, String)] = []
  let expected_roots : Array[String] = []
  for i in 0..<14 {
    let suffix = if i < 10 { "0" + i.to_string() } else { i.to_string() }
    let dir = "packages/p" + suffix
    let root = dir
    let manifest_path = dir + "/package.json"
    files.push((manifest_path, 40, @model.FileKind::Manifest))
    files.push((dir + "/lib.ts", 12000 + i * 313, @model.FileKind::Source))
    files.push((dir + "/README.md", 100, @model.FileKind::Documentation))
    manifests.push((manifest_path, "{\"name\":\"p" + suffix + "\"}"))
    expected_roots.push(root)
  }
  let (snap, graph) = ss_build(files, manifests)
  let prc = 0.01 // USD per 1k tokens ($10 / 1M tokens)
  let bpt = 4.0
  let churn : Array[(String, Int64)] = []
  for i in 0..<14 {
    let suffix = if i < 10 { "0" + i.to_string() } else { i.to_string() }
    churn.push(("packages/p" + suffix, (i * 10).to_int64()))
  }
  let base_budget = @plan.BudgetLimit::make(0L, 0L, 0)
  let base_input = ss_plan_input(snap, graph, base_budget).with_churn_counts(
    churn,
  )
  let base = @plan.plan(base_input, bpt, prc)

  let mut micro_sum = 0L
  let mut cent_sum = 0L
  let shrinkable : Array[@plan.PagePlan] = []
  for p in base.pages() {
    if p.included() {
      micro_sum = micro_sum + p.cost_estimate_micros()
      cent_sum = cent_sum + p.cost_estimate_cents()
    }
    if p.included() && p.priority() > 2 {
      assert_eq(
        p.cost_estimate_micros(),
        @plan.estimate_cost_micros(p.token_estimate(), prc),
      )
      shrinkable.push(p)
    }
  }
  assert_true(shrinkable.length() >= 10, msg="enough shrinkable pages")
  assert_true(micro_sum > 0L && cent_sum > micro_sum / 10_000L)

  // Fit case: cap micro-USD fits exact micro sum, but is below cent-rounded sum.
  let fit_cents = (micro_sum + 9_999L) / 10_000L
  assert_true(fit_cents >= 1L && fit_cents < cent_sum)
  let fit_budget = @plan.BudgetLimit::make(0L, fit_cents, 0)
  let fit_result = @plan.plan(
    ss_plan_input(snap, graph, fit_budget).with_churn_counts(churn),
    bpt,
    prc,
  )
  assert_eq(fit_result.pages(), base.pages())
  assert_eq(fit_result.included_count(), base.included_count())
  assert_true(!fit_result.token_or_cost_capped())
  match fit_result.outcome() {
    @plan.PlanOutcome::Full => ()
    @plan.PlanOutcome::Partial(r) =>
      abort("unexpected shrink at micro-fit cap: " + r)
  }

  // Tight case: one cent below micro fit forces cost shrink and reports Partial.
  let tight_budget = @plan.BudgetLimit::make(0L, fit_cents - 1L, 0)
  let tight_result = @plan.plan(
    ss_plan_input(snap, graph, tight_budget).with_churn_counts(churn),
    bpt,
    prc,
  )
  assert_true(tight_result.token_or_cost_capped())
  match tight_result.outcome() {
    @plan.PlanOutcome::Partial(_) => ()
    @plan.PlanOutcome::Full => abort("expected Partial under tight cost cap")
  }

  // Greedy-prefix order property: for a removed shrinkable page y and a retained
  // shrinkable page x, x must not rank strictly before y in the removal order
  // (priority rank desc, then scope_score_bps asc — both independent of depth).
  let mut removed_shrinkable_count = 0
  for y in shrinkable {
    let mut y_page : @plan.PagePlan? = None
    for p in tight_result.pages() {
      if p.section_path() == y.section_path() {
        y_page = Some(p)
      }
    }
    let yp = match y_page {
      Some(p) => p
      None => abort("planned page missing in tight result by section_path")
    }
    if yp.included() {
      continue
    }
    removed_shrinkable_count = removed_shrinkable_count + 1
    match yp.exclude_reason() {
      Some(reason) => assert_true(reason.contains("cost budget"))
      None => abort("removed page must carry exclude reason")
    }
    for x in shrinkable {
      let mut x_retained = false
      for p in tight_result.pages() {
        if p.section_path() == x.section_path() && p.included() {
          x_retained = true
        }
      }
      if !x_retained {
        continue
      }
      let x_before_y = x.priority() > y.priority() ||
        (
          x.priority() == y.priority() &&
          x.scope_score_bps() < y.scope_score_bps()
        )
      assert_true(
        !x_before_y,
        msg="higher-value page removed before lower-score peer",
      )
    }
  }
  assert_true(
    removed_shrinkable_count >= 1,
    msg="tight cap removes at least one shrinkable page",
  )
}
