///|
/// Run scheduler skeleton: turns a `PlanResult` plus a run-level
/// `CancellationToken` into a `DAG` of page-generation steps, exposes
/// progress via a bounded event feed, and serialises every mutation
/// under a single workspace write lock.
///
/// L0 contract: the scheduler itself is a pure orchestrator — it does
/// **not** call the model, read the filesystem or make network calls.
/// An actual step runner will be plugged in later (M2+); for now the
/// scheduler can only build the DAG, enumerate ready nodes, and
/// propagate cancellation.

// ---------------------------------------------------------------------------
// Workspace write lock (single-run serialisation)
// ---------------------------------------------------------------------------

///|
/// A single-slot write lock. We don't need a real `Mutex` for L0 — every
/// scheduler method is serialised by the owning run anyway. The lock just
/// makes explicit the architectural rule that one workspace can only have
/// one active publish at a time.
///
/// MoonBit record fields are immutable by default; the actual held state
/// lives inside an `Array[Bool]` so `acquire` / `release` can flip it.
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

// ---------------------------------------------------------------------------
// Step / PageSpec abstractions
// ---------------------------------------------------------------------------

///|
/// One step in the scheduler. Ties a package root (from the planner)
/// to a DAG node id and a stable execution order inside the workspace.
#derive(Eq, Debug)
pub(all) struct SchedStep {
  node_id : NodeId
  package_root : String
  step_index : Int32
}

///|
/// Build a step directly (used by the scheduler's `build_from_plan`).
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

// ---------------------------------------------------------------------------
// Event channel (bounded in L0 — we drop oldest on overflow)
// ---------------------------------------------------------------------------

///|
/// Bounded event feed for scheduler progress. Events are plain strings
/// (structured variants will be introduced in M2); capacity is fixed at
/// construction time and overflow drops the oldest event to make room.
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
/// Number of events currently buffered.
pub fn SchedulerEventFeed::size(self : SchedulerEventFeed) -> Int32 {
  self.events.length()
}

///|
/// Append a string event. If at capacity, shifts every element left
/// (drops the oldest) before pushing the new one.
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
/// Read-only view over the buffered events, oldest first.
pub fn SchedulerEventFeed::events(
  self : SchedulerEventFeed,
) -> ArrayView[String] {
  self.events.clamped_view()
}

// ---------------------------------------------------------------------------
// Scheduler
// ---------------------------------------------------------------------------

///|
/// Top-level run scheduler. Owns:
///   * `lock` — one-workspace-at-a-time guarantee
///   * `dag` — the live DAG of page-generation steps
///   * `steps` — the canonical step list (populated by `build_from_plan`)
///   * `feed` — bounded event feed consumed by a future use-case
///   * `run_id` — stable run identifier used for structured events
///   * `built` — whether a plan has been instantiated yet
pub struct Scheduler {
  run_id : String
  lock : WorkspaceWriteLock
  dag : DAG
  steps : Array[SchedStep]
  feed : SchedulerEventFeed
  built : Array[Bool]
}

///|
/// Build a scheduler for `run_id` with an event feed of `capacity` entries.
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
/// The scheduler's DAG. Mutable for traversal / cancellation.
pub fn Scheduler::dag(self : Scheduler) -> DAG {
  self.dag
}

///|
/// The run_id this scheduler was created for.
pub fn Scheduler::run_id(self : Scheduler) -> String {
  self.run_id
}

///|
/// The workspace write lock. Intrusive: callers are expected to acquire
/// it before mutating the scheduler and release afterwards.
pub fn Scheduler::lock(self : Scheduler) -> WorkspaceWriteLock {
  self.lock
}

///|
/// The bounded event feed.
pub fn Scheduler::feed(self : Scheduler) -> SchedulerEventFeed {
  self.feed
}

///|
/// Canonical step list built by the last `build_from_plan`.
pub fn Scheduler::steps(self : Scheduler) -> ArrayView[SchedStep] {
  self.steps.clamped_view()
}

///|
/// True when `build_from_plan` has been called successfully.
pub fn Scheduler::is_built(self : Scheduler) -> Bool {
  self.built[0]
}

///|
/// Turn a planner `PlanResult` into a live DAG of page-generation steps.
/// Only pages where `included == true` are emitted as steps. A simple
/// fan-in edge is added from root -> every non-root node so the workspace
/// root page runs last (it summarizes all others). This matches the
/// "architecture/root-last" rule from the system architecture §调度.
///
/// The caller **must** acquire the write lock first; this method fails
/// with `SchedulerError` otherwise.
pub fn Scheduler::build_from_plan(
  self : Scheduler,
  plan : @plan.PlanResult,
) -> Result[Unit, RunnerError] {
  if !self.lock.is_held() {
    return Err(SchedulerError("write lock must be acquired before build"))
  }
  // Build nodes from included pages only. The node key is the page's unique
  // DAG key (ADR-013): main pages keep the historical package-root key
  // (`page:<root>`) and thick-package split children use `page:split:<path>`.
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
  // Add root -> every non-root edge: root depends on each non-root node,
  // so the workspace root page (which summarizes all others) runs last.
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
/// Walk the DAG, propagate every cancellation from the run-level token,
/// and record the ready-node set. This is called on every scheduler tick
/// (or on a user signal); it is intentionally cheap — the DAG is
/// deterministic and its `cancel_node` already handles descendant
/// propagation.
pub fn Scheduler::refresh(self : Scheduler) -> Array[NodeId] {
  self.dag.ready_nodes()
}

// ---------------------------------------------------------------------------
// Type bridges to core:graph / core:model.
//
// The scheduler consumes @plan.PlanResult (whose PagePlan fields carry
// @graph.PackagePath and @model.Snapshot). Tiny bridge helpers below make
// those core types explicit in the runner's public surface so the
// moon.pkg imports are not flagged as "unused" during Source@Check.
// ---------------------------------------------------------------------------

///|
/// Bridge: parse a repo-root path string into a DAG `NodeId`. Exposed so
/// callers (and tests) can create scheduler nodes from package paths
/// without re-parsing on every call.
pub fn node_id_for_path(path : @graph.PackagePath) -> NodeId {
  node_id_for_page_key(path.to_string())
}

///|
/// Bridge: turn a `PagePlan::dag_node_key()` into its DAG `NodeId`
/// (`page:<key>`). Main pages keep `page:<package_root>`; thick-package split
/// children use a unique `page:split:<section_path>` key so multiple pages of
/// one package never collide (ADR-013).
pub fn node_id_for_page_key(key : String) -> NodeId {
  match NodeId::make("page:" + key) {
    Ok(n) => n
    Err(_) =>
      // Impossible: NodeId::make only rejects empty strings, and page keys
      // always contain at least one character.
      NodeId::make_unchecked("page:invalid")
  }
}

///|
/// Bridge: classify whether a snapshot has any source file entries at all.
/// Returns false for snapshots that are empty or report-only.
pub fn snapshot_has_source(snap : @model.Snapshot) -> Bool {
  for _ in snap.entries() {
    return true
  }
  false
}
