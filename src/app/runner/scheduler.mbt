///|
pub struct WorkspaceWriteLock {
  held : Array[Bool]
}

///|
pub fn WorkspaceWriteLock::make() -> WorkspaceWriteLock {
  WorkspaceWriteLock::{ held: [false], }
}

///|
pub fn WorkspaceWriteLock::acquire(
  self : WorkspaceWriteLock,
) -> Result[Unit, RunnerError] {
  if self.held[0] {
    return Err(SchedulerError("workspace write lock is already held"))
  }
  self.held[0] = true
  Ok(())
}

///|
pub fn WorkspaceWriteLock::release(self : WorkspaceWriteLock) -> Unit {
  self.held[0] = false
  ()
}

///|
pub fn WorkspaceWriteLock::is_held(self : WorkspaceWriteLock) -> Bool {
  self.held[0]
}

///|
#derive(Eq, Debug)
pub(all) struct SchedStep {
  node_id : NodeId
  package_root : String
  step_index : Int32
}

///|
pub fn SchedStep::make_step(
  node_id : NodeId,
  package_root : String,
  step_index : Int32,
) -> SchedStep {
  SchedStep::{ node_id, package_root, step_index, }
}

///|
pub fn SchedStep::node_id(self : SchedStep) -> NodeId {
  self.node_id
}

///|
pub fn SchedStep::package_root(self : SchedStep) -> String {
  self.package_root
}

///|
pub fn SchedStep::step_index(self : SchedStep) -> Int32 {
  self.step_index
}

///|
pub struct SchedulerEventFeed {
  capacity : Int32
  events : Array[String]
}

///|
pub fn SchedulerEventFeed::make(
  capacity : Int32,
) -> Result[SchedulerEventFeed, RunnerError] {
  if capacity <= 0 {
    return Err(SchedulerError("feed capacity must be > 0"))
  }
  Ok(SchedulerEventFeed::{ capacity, events: [], })
}

///|
pub fn SchedulerEventFeed::size(self : SchedulerEventFeed) -> Int32 {
  self.events.length()
}

///|
fn shift_drop_oldest(arr : Array[String]) -> Unit {
  let n = arr.length()
  let mut i = 0
  while i + 1 < n {
    arr[i] = arr[i + 1]
    i = i + 1
  }
  let _ = arr.pop()
  ()
}

///|
pub fn SchedulerEventFeed::emit(
  self : SchedulerEventFeed,
  event : String,
) -> Unit {
  if self.events.length() >= self.capacity {
    shift_drop_oldest(self.events)
  }
  self.events.push(event)
  ()
}

///|
pub fn SchedulerEventFeed::events(
  self : SchedulerEventFeed,
) -> ArrayView[String] {
  self.events.clamped_view()
}

///|
pub struct Scheduler {
  run_id : String
  lock : WorkspaceWriteLock
  dag : DAG
  steps : Array[SchedStep]
  feed : SchedulerEventFeed
  built : Array[Bool]
}

///|
pub fn Scheduler::make(
  run_id : String,
  feed_capacity : Int32,
) -> Result[Scheduler, RunnerError] {
  if run_id.length() == 0 {
    return Err(SchedulerError("run_id must be non-empty"))
  }
  let feed = match SchedulerEventFeed::make(feed_capacity) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  Ok(Scheduler::{
    run_id,
    lock: WorkspaceWriteLock::make(),
    dag: DAG::make(),
    steps: [],
    feed,
    built: [false],
  })
}

///|
pub fn Scheduler::dag(self : Scheduler) -> DAG {
  self.dag
}

///|
pub fn Scheduler::run_id(self : Scheduler) -> String {
  self.run_id
}

///|
pub fn Scheduler::lock(self : Scheduler) -> WorkspaceWriteLock {
  self.lock
}

///|
pub fn Scheduler::feed(self : Scheduler) -> SchedulerEventFeed {
  self.feed
}

///|
pub fn Scheduler::steps(self : Scheduler) -> ArrayView[SchedStep] {
  self.steps.clamped_view()
}

///|
pub fn Scheduler::is_built(self : Scheduler) -> Bool {
  self.built[0]
}

///|
pub fn Scheduler::build_from_plan(
  self : Scheduler,
  plan : @plan.PlanResult,
) -> Result[Unit, RunnerError] {
  if !self.lock.is_held() {
    return Err(SchedulerError("write lock must be acquired before build"))
  }
  let mut idx : Int32 = 0
  let mut root_node : NodeId? = None
  for p in plan.pages() {
    if !p.included() {
      continue
    }
    let root = p.package_root().to_string()
    let node_id = node_id_for_page_key(p.dag_node_key())
    let node = DAGNode::make(node_id, root)
    match self.dag.add_node(node) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    self.steps.push(SchedStep::make_step(node_id, root, idx))
    idx = idx + 1
    if root.length() == 0 && !p.is_split_child() {
      root_node = Some(node_id)
    }
  }
  match root_node {
    Some(root_n) =>
      for s in self.steps {
        if s.node_id() != root_n {
          match self.dag.add_edge(root_n, s.node_id()) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
        }
      }
    None => ()
  }
  self.built[0] = true
  self.feed.emit("plan_built run=" + self.run_id)
  Ok(())
}

///|
pub fn Scheduler::refresh(self : Scheduler) -> Array[NodeId] {
  self.dag.ready_nodes()
}

///|
pub fn node_id_for_path(path : @graph.PackagePath) -> NodeId {
  node_id_for_page_key(path.to_string())
}

///|
pub fn node_id_for_page_key(key : String) -> NodeId {
  match NodeId::make("page:" + key) {
    Ok(n) => n
    Err(_) => NodeId::make_unchecked("page:invalid")
  }
}

///|
pub fn snapshot_has_source(snap : @model.Snapshot) -> Bool {
  for _ in snap.entries() {
    return true
  }
  false
}
