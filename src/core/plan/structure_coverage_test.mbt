///|
fn cov_root_repo_entries(with_entry : Bool) -> Array[(String, Int32)] {
  let entries : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("moon.pkg", 20),
    ("README.md", 120),
    ("a.mbt", 500),
    ("b.mbt", 500),
    ("c.mbt", 500),
    ("d.mbt", 500),
  ]
  if with_entry {
    entries.push(("main.mbt", 600))
  }
  entries
}

///|
fn cov_root_manifests() -> Array[@graph.ManifestText] {
  [
    tree_manifest("moon.mod", "name = \"demo\"\n"),
    tree_manifest("moon.pkg", ""),
  ]
}

///|
fn cov_plan(
  entries : Array[(String, Int32)],
  manifests : Array[@graph.ManifestText],
  mode : @plan.StructureCoverage,
  budget : @plan.BudgetLimit,
) -> @plan.PlanResult {
  let snap = test_snapshot(entries)
  let graph = match @graph.GraphInput::make(snap, manifests) {
    Ok(input) => @graph.analyze(input)
    Err(_) => abort("fixture graph")
  }
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    budget,
    "test-model",
  ).with_structure_coverage(mode)
  @plan.plan(input, 4.0, 0.002)
}

///|
fn cov_kinds(plan : @plan.PlanResult) -> Array[String] {
  let out : Array[String] = []
  for page in plan.pages() {
    if page.included() {
      out.push(page.doc_kind().to_string() + "|" + page.section_path())
    }
  }
  out
}

///|
fn cov_has_identity(plan : @plan.PlanResult, identity : String) -> Bool {
  for page in plan.pages() {
    if page.included() && page.page_identity() == identity {
      return true
    }
  }
  false
}

///|
test "structure coverage legacy keeps root single-package plan unchanged" {
  let legacy = cov_plan(
    cov_root_repo_entries(true),
    cov_root_manifests(),
    @plan.StructureCoverage::Legacy,
    @plan.BudgetLimit::default(),
  )
  assert_eq(cov_kinds(legacy), ["overview|overview"])
  assert_true(legacy.included_count() == 1, msg="legacy single overview")
}

///|
test "structure coverage complete adds root Architecture and Flow pages deterministically" {
  let complete = cov_plan(
    cov_root_repo_entries(true),
    cov_root_manifests(),
    @plan.StructureCoverage::Complete,
    @plan.BudgetLimit::default(),
  )
  assert_true(cov_has_identity(complete, "overview"), msg="overview kept")
  let arch = cov_has_identity(complete, "architecture/repository")
  let flow = cov_has_identity(complete, "flows/repository")
  assert_true(arch, msg="independent architecture page added")
  assert_true(flow, msg="flow page added for root entry")
  assert_eq(complete.included_count(), 3)
  let mut overviews = 0
  let mut architectures = 0
  let mut flows = 0
  for page in complete.pages() {
    if !page.included() {
      continue
    }
    match page.doc_kind() {
      @document.DocKind::Overview => overviews = overviews + 1
      @document.DocKind::Architecture => architectures = architectures + 1
      @document.DocKind::Flow => flows = flows + 1
      _ => ()
    }
    if page.is_structure_coverage_page() {
      assert_true(
        page.priority() > 2 || page.is_overview(),
        msg="coverage priority",
      )
      assert_true(
        page.include_reason().has_prefix("structure coverage:"),
        msg="explicit include reason",
      )
    }
  }
  assert_eq(overviews, 1)
  assert_eq(architectures, 1)
  assert_eq(flows, 1)
  let again = cov_plan(
    cov_root_repo_entries(true),
    cov_root_manifests(),
    @plan.StructureCoverage::Complete,
    @plan.BudgetLimit::default(),
  )
  assert_eq(cov_kinds(complete), cov_kinds(again))
  assert_eq(
    @plan.page_dependency_edges(complete),
    @plan.page_dependency_edges(again),
  )
  assert_eq(@plan.doc_tree_warnings(complete).length(), 0)
  assert_true(
    @plan.doc_tree_warnings(
      cov_plan(
        cov_root_repo_entries(true),
        cov_root_manifests(),
        @plan.StructureCoverage::Legacy,
        @plan.BudgetLimit::default(),
      ),
    ).length() >
    0,
    msg="legacy still reports missing architecture/module kinds",
  )
}

///|
test "structure coverage complete omits Flow when no entry root exists" {
  let complete = cov_plan(
    cov_root_repo_entries(false),
    cov_root_manifests(),
    @plan.StructureCoverage::Complete,
    @plan.BudgetLimit::default(),
  )
  assert_true(cov_has_identity(complete, "overview"), msg="overview")
  assert_true(cov_has_identity(complete, "architecture/repository"), msg="arch")
  assert_true(!cov_has_identity(complete, "flows/repository"), msg="no flow")
  assert_eq(complete.included_count(), 2)
}

///|
test "structure coverage complete adds Overview for packages-only repos without duplicating visibility" {
  let entries : Array[(String, Int32)] = []
  let manifests : Array[@graph.ManifestText] = []
  for name in ["a", "b", "c"] {
    let p = "packages/" + name
    entries.push((p + "/package.json", 40))
    entries.push((p + "/src/" + name + ".mbt", 500))
    entries.push((p + "/src/" + name + "_extra.mbt", 500))
    manifests.push(
      tree_manifest(p + "/package.json", "{\"name\":\"" + name + "\"}"),
    )
  }
  let legacy = cov_plan(
    entries,
    manifests,
    @plan.StructureCoverage::Legacy,
    @plan.BudgetLimit::default(),
  )
  let complete = cov_plan(
    entries,
    manifests,
    @plan.StructureCoverage::Complete,
    @plan.BudgetLimit::default(),
  )
  assert_true(
    !cov_has_identity(legacy, "overview"),
    msg="legacy has no overview",
  )
  assert_true(
    cov_has_identity(complete, "overview"),
    msg="complete adds overview",
  )
  let legacy_vis = @plan.package_visibility(legacy)
  let complete_vis = @plan.package_visibility(complete)
  assert_eq(complete_vis.recognized(), legacy_vis.recognized())
  assert_eq(complete_vis.deep(), legacy_vis.deep())
  assert_eq(complete_vis.thin(), legacy_vis.thin())
  assert_eq(complete_vis.listed(), legacy_vis.listed())
  let identities : Array[String] = []
  for page in complete.pages() {
    for existing in identities {
      assert_true(existing != page.page_identity(), msg="unique page id")
    }
    identities.push(page.page_identity())
  }
  assert_true(
    @plan.deep_package_roots(complete).length() ==
    @plan.deep_package_roots(legacy).length(),
    msg="deep package roots not duplicated",
  )
}

///|
test "structure coverage complete pages obey max-pages shrink and never loop" {
  let capped = cov_plan(
    cov_root_repo_entries(true),
    cov_root_manifests(),
    @plan.StructureCoverage::Complete,
    @plan.BudgetLimit::make(0L, 0L, 1),
  )
  assert_true(capped.included_count() <= 1, msg="cap respected")
  assert_true(capped.included_count() == 1, msg="overview survives cap 1")
  for page in capped.pages() {
    if page.is_structure_coverage_page() && page.included() {
      assert_true(
        page.doc_kind() is @document.DocKind::Overview,
        msg="only overview",
      )
    }
  }
  assert_true(
    capped.outcome() is @plan.Partial(_),
    msg="shrinking compensation pages marks partial",
  )
  let packages_entries : Array[(String, Int32)] = []
  let packages_manifests : Array[@graph.ManifestText] = []
  for name in ["a", "b", "c", "d", "e"] {
    let p = "packages/" + name
    packages_entries.push((p + "/package.json", 40))
    packages_entries.push((p + "/" + name + ".mbt", 500))
    packages_manifests.push(
      tree_manifest(p + "/package.json", "{\"name\":\"" + name + "\"}"),
    )
  }
  let packages_capped = cov_plan(
    packages_entries,
    packages_manifests,
    @plan.StructureCoverage::Complete,
    @plan.BudgetLimit::make(0L, 0L, 2),
  )
  assert_true(
    packages_capped.included_count() <= 2,
    msg="packages cap respected",
  )
  assert_true(
    cov_has_identity(packages_capped, "overview"),
    msg="overview survives",
  )
  let again = cov_plan(
    packages_entries,
    packages_manifests,
    @plan.StructureCoverage::Complete,
    @plan.BudgetLimit::make(0L, 0L, 2),
  )
  assert_eq(cov_kinds(packages_capped), cov_kinds(again))
}

///|
test "structure coverage complete: workspace signals plan has no duplicate pages or visibility drift" {
  let (snap, graph) = signal_fixture()
  let legacy = @plan.plan(
    @plan.PlanInput::make(
      snap,
      graph,
      @plan.ScopePolicy::Auto,
      @plan.BudgetLimit::default(),
      "m",
    ),
    4.0,
    0.002,
  )
  let complete = @plan.plan(
    @plan.PlanInput::make(
      snap,
      graph,
      @plan.ScopePolicy::Auto,
      @plan.BudgetLimit::default(),
      "m",
    ).with_structure_coverage(@plan.StructureCoverage::Complete),
    4.0,
    0.002,
  )
  assert_eq(cov_kinds(complete), cov_kinds(legacy))
  let legacy_vis = @plan.package_visibility(legacy)
  let complete_vis = @plan.package_visibility(complete)
  assert_eq(complete_vis.recognized(), legacy_vis.recognized())
  assert_eq(complete_vis.visible(), legacy_vis.visible())
  assert_eq(complete_vis.percent_bps(), legacy_vis.percent_bps())
  let identities : Array[String] = []
  for page in complete.pages() {
    for existing in identities {
      assert_true(existing != page.page_identity(), msg="unique identity")
    }
    identities.push(page.page_identity())
  }
  assert_eq(
    @plan.page_dependency_edges(complete),
    @plan.page_dependency_edges(legacy),
  )
}
