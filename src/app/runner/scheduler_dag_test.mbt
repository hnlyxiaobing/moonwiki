///|
fn sched_dag_manifest(path : String, text : String) -> @graph.ManifestText {
  let rp = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(_) => abort("fixture manifest path")
  }
  @graph.ManifestText::make(rp, text)
}

///|
fn sched_dag_plan() -> @plan.PlanResult {
  let pairs : Array[(String, Int32)] = [
    ("moon.mod", 30),
    ("README.md", 120),
    ("root.mbt", 400),
    ("arch/go.work", 20),
    ("arch/moon.pkg", 20),
    ("arch/arch.mbt", 400),
    ("pkg/moon.pkg", 20),
    ("pkg/pkg.mbt", 400),
  ]
  let snap = test_snapshot_for_sched(pairs)
  let manifests = [
    sched_dag_manifest("moon.mod", "name = \"demo\"\n"),
    sched_dag_manifest("arch/moon.pkg", ""),
    sched_dag_manifest("pkg/moon.pkg", ""),
  ]
  let graph = match @graph.GraphInput::make(snap, manifests) {
    Ok(input) => @graph.analyze(input)
    Err(_) => abort("fixture graph")
  }
  let input = @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "test-model",
  )
  @plan.plan(input, 4.0, 0.002)
}

///|
fn sched_dag_ids(ids : Array[@runner.NodeId]) -> Array[String] {
  let out : Array[String] = []
  for id in ids {
    out.push(id.id())
  }
  out.sort()
  out
}

///|
test "real page DAG: architecture waits for module pages, overview waits for both" {
  let plan = sched_dag_plan()
  let sched = match @runner.Scheduler::make("run-dag", 8) {
    Ok(s) => s
    Err(e) => abort("make: " + e.message())
  }
  let _ = sched.lock().acquire()
  match sched.build_from_plan(plan) {
    Ok(_) => ()
    Err(e) => abort("build: " + e.message())
  }
  sched.lock().release()
  let initial = sched_dag_ids(sched.refresh())
  assert_true(initial.contains("page:pkg"), msg="module page ready first")
  assert_true(!initial.contains("page:arch"), msg="architecture not ready")
  assert_true(!initial.contains("page:"), msg="overview not ready")
  let module_id = match @runner.NodeId::make("page:pkg") {
    Ok(id) => id
    Err(_) => abort("module id")
  }
  match sched.dag().mark_settled(module_id) {
    Ok(_) => ()
    Err(e) => abort("settle module: " + e.message())
  }
  let after_module = sched_dag_ids(sched.refresh())
  assert_true(after_module.contains("page:arch"), msg="architecture ready")
  assert_true(!after_module.contains("page:"), msg="overview still waits")
  let arch_id = match @runner.NodeId::make("page:arch") {
    Ok(id) => id
    Err(_) => abort("arch id")
  }
  match sched.dag().mark_settled(arch_id) {
    Ok(_) => ()
    Err(e) => abort("settle arch: " + e.message())
  }
  let after_arch = sched_dag_ids(sched.refresh())
  assert_true(after_arch.contains("page:"), msg="overview ready last")
  let overview_id = match @runner.NodeId::make("page:") {
    Ok(id) => id
    Err(_) => abort("overview id")
  }
  match sched.dag().mark_settled(overview_id) {
    Ok(_) => ()
    Err(e) => abort("settle overview: " + e.message())
  }
  assert_true(sched.dag().is_complete(), msg="DAG complete without deadlock")
}

///|
test "real page DAG: cancel propagates from dependency to dependents" {
  let plan = sched_dag_plan()
  let sched = match @runner.Scheduler::make("run-dag-cancel", 8) {
    Ok(s) => s
    Err(e) => abort("make: " + e.message())
  }
  let _ = sched.lock().acquire()
  let _ = sched.build_from_plan(plan)
  sched.lock().release()
  let arch_id = match @runner.NodeId::make("page:arch") {
    Ok(id) => id
    Err(_) => abort("arch id")
  }
  match sched.dag().cancel_node(arch_id) {
    Ok(_) => ()
    Err(e) => abort("cancel arch: " + e.message())
  }
  let mut arch_cancelled = false
  let mut overview_cancelled = false
  let mut pkg_cancelled = false
  for node in sched.dag().nodes() {
    match node.id().id() {
      "page:arch" => arch_cancelled = node.is_cancelled()
      "page:" => overview_cancelled = node.is_cancelled()
      "page:pkg" => pkg_cancelled = node.is_cancelled()
      _ => ()
    }
  }
  assert_true(arch_cancelled, msg="arch cancelled")
  assert_true(overview_cancelled, msg="overview cancels with architecture")
  assert_true(!pkg_cancelled, msg="dependency is not cancelled by dependent")
}
