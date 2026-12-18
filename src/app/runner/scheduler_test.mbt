// app/runner blackbox tests: Scheduler + SchedulerEventFeed +
// WorkspaceWriteLock.

// ---------------------------------------------------------------------------
// Fixtures (mirror core/plan/test_support_test.mbt patterns)
// ---------------------------------------------------------------------------

///|
fn test_entry_for_sched(path : String, size : Int32) -> @model.FileEntry {
  let rp = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(_) => abort("fixture path: " + path)
  }
  match
    @model.FileEntry::make(
      rp,
      size,
      "",
      @model.FileKind::Source,
      "hash-" + path,
      true,
      None,
      @model.Sensitivity::Normal,
    ) {
    Ok(e) => e
    Err(_) => abort("fixture entry: " + path)
  }
}

///|
fn test_snapshot_for_sched(pairs : Array[(String, Int32)]) -> @model.Snapshot {
  let entries : Array[@model.FileEntry] = []
  for pair in pairs {
    let (p, s) = pair
    entries.push(test_entry_for_sched(p, s))
  }
  match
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
}

///|
fn test_graph_for_sched(paths : Array[String]) -> @graph.PackageGraph {
  let pairs : Array[(String, Int32)] = []
  let mut i : Int32 = 0
  for p in paths {
    let file_name = if i == 0 { "main.mbt" } else { "mod.mbt" }
    let file = if p.length() == 0 { "README.md" } else { p + "/" + file_name }
    pairs.push((file, 5000))
    // A moon.mod manifest at every root produces a manifest-backed node,
    // including the repository root (""), so the plan carries a root page
    // and the root-last scheduling rule is actually exercised.
    let manifest = if p.length() == 0 { "moon.mod" } else { p + "/moon.mod" }
    pairs.push((manifest, 100))
    i = i + 1
  }
  let snap = test_snapshot_for_sched(pairs)
  match @graph.GraphInput::make(snap, []) {
    Ok(input) => @graph.analyze(input)
    Err(_) => abort("fixture graph input")
  }
}

///|
fn test_plan_for_sched(package_paths : Array[String]) -> @plan.PlanResult {
  let graph = test_graph_for_sched(package_paths)
  let snap_pairs : Array[(String, Int32)] = []
  let mut i : Int32 = 0
  for p in package_paths {
    let fn_ = if i == 0 { "main.mbt" } else { "mod.mbt" }
    let file = if p.length() == 0 { "README.md" } else { p + "/" + fn_ }
    snap_pairs.push((file, 5000))
    i = i + 1
  }
  let snap = test_snapshot_for_sched(snap_pairs)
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
/// A thick-package plan fixture for the multi-page-per-package scheduler test
/// (ADR-013): root overview + one split package with four child pages.
fn test_split_plan_for_sched() -> @plan.PlanResult {
  let entries : Array[(String, Int32)] = [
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
  ]
  let manifest_texts : Array[@graph.ManifestText] = []
  for
    pair in [
      ("moon.mod", "name = \"demo\"\n"),
      ("moon.pkg", ""),
      ("packages/thick/moon.pkg", ""),
    ] {
    let (path, text) = pair
    let rp = match @model.RepoPath::parse(path) {
      Ok(p) => p
      Err(_) => abort("fixture manifest path")
    }
    manifest_texts.push(@graph.ManifestText::make(rp, text))
  }
  let snap_entries : Array[@model.FileEntry] = []
  for pair in entries {
    let (path, size) = pair
    let rp = match @model.RepoPath::parse(path) {
      Ok(p) => p
      Err(_) => abort("fixture path")
    }
    let entry = match
      @model.FileEntry::make(
        rp,
        size,
        "",
        @model.FileKind::Source,
        "hash-" + path,
        true,
        None,
        @model.Sensitivity::Normal,
      ) {
      Ok(e) => e
      Err(_) => abort("fixture entry")
    }
    snap_entries.push(entry)
  }
  let snap = match
    @model.Snapshot::make(
      "snap",
      Some("commit"),
      @model.SourceKind::Git,
      "",
      "pol",
      "man",
      snap_entries,
    ) {
    Ok(s) => s
    Err(_) => abort("fixture snapshot")
  }
  let graph_input = match @graph.GraphInput::make(snap, manifest_texts) {
    Ok(value) => value
    Err(_) => abort("fixture graph input")
  }
  let graph = @graph.analyze(graph_input)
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
test "Scheduler gives multiple pages of one package unique node ids (ADR-013)" {
  let sched = match @runner.Scheduler::make("run-split", 8) {
    Ok(s) => s
    Err(e) => abort("make: " + e.message())
  }
  let _ = sched.lock().acquire()
  let plan = test_split_plan_for_sched()
  match sched.build_from_plan(plan) {
    Ok(_) => ()
    Err(e) => abort("build: " + e.message())
  }
  let steps = sched.steps()
  // Root + split parent + 4 split children.
  assert_true(plan.included_count() == 6, msg="fixture plans 6 pages")
  assert_true(steps.length() == 6, msg="one step per included page")
  let ids : Array[String] = []
  let mut parent_steps = 0
  let mut saw_root_id = false
  let mut saw_parent_id = false
  for s in steps {
    let id = s.node_id().id()
    for existing in ids {
      assert_true(existing != id, msg="duplicate node id: " + id)
    }
    ids.push(id)
    if s.package_root() == "packages/thick" {
      parent_steps = parent_steps + 1
    }
    if id == "page:" {
      saw_root_id = true
    }
    if id == "page:packages/thick" {
      saw_parent_id = true
    }
  }
  assert_true(parent_steps == 5, msg="parent + 4 children share package root")
  assert_true(saw_root_id, msg="root page keeps old page: node id")
  assert_true(saw_parent_id, msg="main package page keeps old page:<root> id")
  // Split children are all ready in parallel; the root waits for all.
  let ready = sched.refresh()
  let mut root_ready = false
  for r in ready {
    if r.id() == "page:" {
      root_ready = true
    }
  }
  assert_true(ready.length() == 5, msg="five non-root nodes ready")
  assert_true(!root_ready, msg="root waits for every non-root node")
}

///|
test "WorkspaceWriteLock starts not held" {
  let lock = @runner.WorkspaceWriteLock::make()
  assert_true(!lock.is_held(), msg="fresh lock is free")
}

///|
test "WorkspaceWriteLock acquire + release" {
  let lock = @runner.WorkspaceWriteLock::make()
  match lock.acquire() {
    Ok(_) => ()
    Err(e) => abort("acquire failed: " + e.message())
  }
  assert_true(lock.is_held(), msg="held after acquire")
  lock.release()
  assert_true(!lock.is_held(), msg="free after release")
}

///|
test "WorkspaceWriteLock double-acquire is rejected" {
  let lock = @runner.WorkspaceWriteLock::make()
  let _ = lock.acquire()
  match lock.acquire() {
    Ok(_) => abort("expected Err double acquire")
    Err(e) => assert_true(e.kind() == "SchedulerError", msg="error kind")
  }
}

// ---------------------------------------------------------------------------
// SchedulerEventFeed
// ---------------------------------------------------------------------------

///|
test "SchedulerEventFeed rejects non-positive capacity" {
  match @runner.SchedulerEventFeed::make(0) {
    Ok(_) => abort("expected Err zero")
    Err(e) => assert_true(e.kind() == "SchedulerError", msg="error kind")
  }
  match @runner.SchedulerEventFeed::make(-1) {
    Ok(_) => abort("expected Err negative")
    Err(e) => assert_true(e.kind() == "SchedulerError", msg="error kind")
  }
}

///|
test "SchedulerEventFeed records events" {
  let feed = match @runner.SchedulerEventFeed::make(5) {
    Ok(f) => f
    Err(e) => abort("make: " + e.message())
  }
  feed.emit("e1")
  feed.emit("e2")
  feed.emit("e3")
  assert_true(feed.size() == 3, msg="three events")
  let view = feed.events()
  assert_true(view[0] == "e1", msg="first")
  assert_true(view[2] == "e3", msg="third")
}

///|
test "SchedulerEventFeed drops oldest on overflow" {
  let feed = match @runner.SchedulerEventFeed::make(2) {
    Ok(f) => f
    Err(e) => abort("make: " + e.message())
  }
  feed.emit("a")
  feed.emit("b")
  feed.emit("c")
  assert_true(feed.size() == 2, msg="still at cap")
  let view = feed.events()
  assert_true(view[0] == "b", msg="b is now oldest (a dropped)")
  assert_true(view[1] == "c", msg="c added")
}

// ---------------------------------------------------------------------------
// Scheduler
// ---------------------------------------------------------------------------

///|
test "Scheduler rejects empty run_id" {
  match @runner.Scheduler::make("", 32) {
    Ok(_) => abort("expected Err empty run_id")
    Err(e) => assert_true(e.kind() == "SchedulerError", msg="error kind")
  }
}

///|
test "Scheduler build_from_plan requires write lock" {
  let sched = match @runner.Scheduler::make("run-1", 8) {
    Ok(s) => s
    Err(e) => abort("make: " + e.message())
  }
  let plan = test_plan_for_sched(["", "pkg/a"])
  match sched.build_from_plan(plan) {
    Ok(_) => abort("expected Err no lock")
    Err(e) => assert_true(e.kind() == "SchedulerError", msg="error kind")
  }
}

///|
test "Scheduler build_from_plan instantiates DAG from plan pages" {
  let sched = match @runner.Scheduler::make("run-1", 8) {
    Ok(s) => s
    Err(e) => abort("make: " + e.message())
  }
  let _ = sched.lock().acquire()
  let plan = test_plan_for_sched(["", "pkg/a", "pkg/b"])
  match sched.build_from_plan(plan) {
    Ok(_) => ()
    Err(e) => abort("build: " + e.message())
  }
  assert_true(sched.is_built(), msg="plan built")
  assert_true(sched.steps().length() >= 1, msg="at least one step")
  assert_true(sched.dag().node_count() >= 1, msg="at least one node in DAG")
}

///|
test "Scheduler root page runs last (fan-in from non-root)" {
  let sched = match @runner.Scheduler::make("run-1", 8) {
    Ok(s) => s
    Err(e) => abort("make: " + e.message())
  }
  let _ = sched.lock().acquire()
  let plan = test_plan_for_sched(["", "pkg/a"])
  let _ = sched.build_from_plan(plan)
  assert_true(sched.steps().length() == 2, msg="root + non-root steps")
  let ready = sched.refresh()
  assert_true(ready.length() >= 1, msg="at least one ready")
  // Root-last: the non-root page is ready first; the root page must wait
  // until every non-root predecessor is settled.
  let first = ready[0].id()
  assert_true(first != "page:", msg="non-root is first ready, not root")
  for rid in ready {
    assert_true(
      rid.id() != "page:",
      msg="root is not ready before non-root settles",
    )
  }
}

///|
test "Scheduler refresh after root predecessors settled unlocks root" {
  let sched = match @runner.Scheduler::make("run-1", 8) {
    Ok(s) => s
    Err(e) => abort("make: " + e.message())
  }
  let _ = sched.lock().acquire()
  let plan = test_plan_for_sched(["", "pkg/a"])
  let _ = sched.build_from_plan(plan)
  // Find the non-root step (whose package_root is not empty).
  let mut non_root_id : @runner.NodeId? = None
  for s in sched.steps() {
    if s.package_root().length() > 0 {
      non_root_id = Some(s.node_id())
      break
    }
  }
  match non_root_id {
    Some(nr) => {
      match sched.dag().mark_settled(nr) {
        Ok(_) => ()
        Err(e) => abort("mark_settled: " + e.message())
      }
      let ready = sched.refresh()
      let mut saw_root = false
      for rid in ready {
        if rid.id() == "page:" {
          saw_root = true
        }
      }
      assert_true(saw_root, msg="root ready after non-root settled")
    }
    None => ()
  }
}

///|
test "Scheduler emits plan_built event on feed" {
  let sched = match @runner.Scheduler::make("run-1", 8) {
    Ok(s) => s
    Err(e) => abort("make: " + e.message())
  }
  let _ = sched.lock().acquire()
  let plan = test_plan_for_sched([""])
  let _ = sched.build_from_plan(plan)
  assert_true(sched.feed().size() >= 1, msg="event emitted")
  let view = sched.feed().events()
  assert_true(view[0].contains("plan_built"), msg="event text")
}
