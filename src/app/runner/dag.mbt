///|
/// Deterministic DAG scheduler core.
///
/// Design constraints (architecture redlines §并发契约):
///   * No filesystem, network, clock or randomness. Every DAG with identical
///     input produces identical node order and identical cancellation state.
///   * Cancellation is a first-class side input: when a node is cancelled
///     every descendant is automatically marked cancelled (no waiting for
///     a downstream task to observe the parent).
///   * Edges only point from dependency -> dependent (a node may start when
///     all its dependencies have been *settled* or *cancelled*).
///   * Kahn's algorithm produces a stable topological order (ties broken by
///     node id ascending).

// ---------------------------------------------------------------------------
// NodeId
// ---------------------------------------------------------------------------

///|
/// Stable opaque node identifier inside a DAG. Currently just a wrapped
/// string; the wrapper keeps the type distinct from free-form package paths
/// or plan step ids.
#derive(Eq, Debug)
pub(all) struct NodeId {
  id : String
}

///|
pub fn NodeId::make(id : String) -> Result[NodeId, RunnerError] {
  if id.length() == 0 {
    return Err(DAGError("node id must be non-empty"))
  }
  Ok(NodeId::{ id, })
}

///|
pub fn NodeId::make_unchecked(id : String) -> NodeId {
  NodeId::{ id, }
}

///|
pub fn NodeId::id(self : NodeId) -> String {
  self.id
}

// ---------------------------------------------------------------------------
// Node
// ---------------------------------------------------------------------------

///|
/// A single DAG node. `id` is unique within one DAG; `payload` is opaque
/// runtime data (the scheduler will attach a plan step / page spec here).
/// `cancelled` starts `false`; setting it cancels every descendant.
///
/// MoonBit record fields are immutable by default; mutable state lives in
/// an `Array[Bool]` wrapper so `cancel_node` can flip the flag in place.
pub struct DAGNode {
  id : NodeId
  payload : String
  cancelled : Array[Bool]
}

///|
pub fn DAGNode::make(id : NodeId, payload : String) -> DAGNode {
  DAGNode::{ id, payload, cancelled: [false], }
}

///|
pub fn DAGNode::id(self : DAGNode) -> NodeId {
  self.id
}

///|
pub fn DAGNode::payload(self : DAGNode) -> String {
  self.payload
}

///|
pub fn DAGNode::is_cancelled(self : DAGNode) -> Bool {
  self.cancelled[0]
}

///|
pub fn DAGNode::mark_cancelled(self : DAGNode) -> Unit {
  self.cancelled[0] = true
  ()
}

// ---------------------------------------------------------------------------
// DAG
// ---------------------------------------------------------------------------

///|
/// A deterministic directed-acyclic graph of `DAGNode`s. The scheduler
/// adds / removes nodes, records edges, and queries ready nodes for
/// execution.
///
/// `nodes` owns every node exactly once; edges are represented as two
/// maps (predecessors of id, successors of id). The topological order
/// is recomputed after every structural change.
///
/// Mutable state lives in `Array[...]` wrappers.
pub struct DAG {
  nodes : Array[DAGNode]
  predecessors : Array[Array[NodeId]]
  successors : Array[Array[NodeId]]
  order : Array[Array[Int32]]
}

///|
/// Build an empty DAG.
pub fn DAG::make() -> DAG {
  DAG::{
    nodes: [],
    predecessors: [],
    successors: [],
    order: [[]],
  }
}

///|
/// Number of nodes currently in the graph.
pub fn DAG::node_count(self : DAG) -> Int32 {
  self.nodes.length()
}

///|
/// Read-only view over all nodes (in add order).
pub fn DAG::nodes(self : DAG) -> ArrayView[DAGNode] {
  self.nodes.clamped_view()
}

///|
/// Topological order (indices into `nodes`). Exposed for debugging / tests.
pub fn DAG::topological_order(self : DAG) -> ArrayView[Int32] {
  self.order[0].clamped_view()
}

fn index_of(self : DAG, id : NodeId) -> Int32? {
  let mut i = 0
  while i < self.nodes.length() {
    if self.nodes[i].id() == id {
      return Some(i)
    }
    i = i + 1
  }
  None
}

fn predecessors_of(self : DAG, idx : Int32) -> Array[NodeId] {
  if idx < 0 || idx >= self.nodes.length() {
    return []
  }
  self.predecessors[idx]
}

fn successors_of(self : DAG, idx : Int32) -> Array[NodeId] {
  if idx < 0 || idx >= self.nodes.length() {
    return []
  }
  self.successors[idx]
}

///|
/// Add a node to the graph. Returns an error if the id already exists.
/// After every structural change the topological order is re-computed.
pub fn DAG::add_node(
  self : DAG,
  node : DAGNode,
) -> Result[Unit, RunnerError] {
  match index_of(self, node.id()) {
    Some(_) => return Err(DAGError("duplicate node id: " + node.id().id()))
    None => ()
  }
  self.nodes.push(node)
  self.predecessors.push([])
  self.successors.push([])
  let _ = recompute_topological(self)
  Ok(())
}

///|
/// Add a directed edge `from -> to` (`from` depends on `to`, i.e. `to`
/// must finish before `from` can start). Both ids must already exist
/// in the graph, and adding the edge must not create a cycle.
pub fn DAG::add_edge(
  self : DAG,
  from : NodeId,
  to : NodeId,
) -> Result[Unit, RunnerError] {
  let from_idx = match index_of(self, from) {
    Some(i) => i
    None => return Err(DAGError("unknown edge source id: " + from.id()))
  }
  let to_idx = match index_of(self, to) {
    Some(i) => i
    None => return Err(DAGError("unknown edge target id: " + to.id()))
  }
  // Self-loop = cycle.
  if from_idx == to_idx {
    return Err(DAGError("self-loop edge on node: " + from.id()))
  }
  // Check duplicate edge.
  let preds = self.predecessors[from_idx]
  for p in preds {
    if p == to {
      return Ok(())
    }
  }
  self.predecessors[from_idx].push(to)
  self.successors[to_idx].push(from)
  match recompute_topological(self) {
    Ok(_) => Ok(())
    Err(e) => {
      // Roll back the edge we just added (preserve existing state if the
      // new edge would create a cycle).
      let _ = self.predecessors[from_idx].pop()
      let _ = self.successors[to_idx].pop()
      Err(e)
    }
  }
}

///|
/// Mark a node and every descendant as cancelled. Idempotent.
pub fn DAG::cancel_node(self : DAG, id : NodeId) -> Result[Unit, RunnerError] {
  let idx = match index_of(self, id) {
    Some(i) => i
    None => return Err(DAGError("unknown node id: " + id.id()))
  }
  // Work stack — we only push/pop from the end so no front-pop needed.
  let stack : Array[Int32] = [idx]
  while stack.length() > 0 {
    let top = stack[stack.length() - 1]
    let _ = stack.pop()
    if self.nodes[top].is_cancelled() {
      continue
    }
    self.nodes[top].mark_cancelled()
    for succ_id in successors_of(self, top) {
      match index_of(self, succ_id) {
        Some(si) =>
          if !self.nodes[si].is_cancelled() {
            stack.push(si)
          }
        None => ()
      }
    }
  }
  Ok(())
}

///|
/// Cancel every node in the DAG (shortcut used when the run-level
/// `CancellationToken` fires).
pub fn DAG::cancel_all(self : DAG) -> Unit {
  let mut i = 0
  while i < self.nodes.length() {
    self.nodes[i].mark_cancelled()
    i = i + 1
  }
  ()
}

///|
/// Return the set of ready node ids. A node is ready when:
///   * every one of its predecessors is either cancelled or settled
///     (settled nodes are tracked by marking them cancelled too — both
///     states mean "this predecessor is no longer blocking"); and
///   * the node itself is not cancelled.
///
/// The returned array is stable: nodes appear in the topological order
/// that the last `recompute_topological` produced.
pub fn DAG::ready_nodes(self : DAG) -> Array[NodeId] {
  let result : Array[NodeId] = []
  let mut i = 0
  while i < self.order[0].length() {
    let idx = self.order[0][i]
    let node = self.nodes[idx]
    if node.is_cancelled() {
      i = i + 1
      continue
    }
    let preds = predecessors_of(self, idx)
    let mut pred_ok = true
    for pid in preds {
      match index_of(self, pid) {
        Some(pi) =>
          if !self.nodes[pi].is_cancelled() {
            pred_ok = false
            break
          }
        None => ()
      }
    }
    if pred_ok {
      result.push(node.id())
    }
    i = i + 1
  }
  result
}

///|
/// True when every node has either finished or been cancelled.
pub fn DAG::is_complete(self : DAG) -> Bool {
  let mut i = 0
  while i < self.nodes.length() {
    if !self.nodes[i].is_cancelled() {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Mark `id` as settled (same representation as cancelled — both mean
/// "predecessor no longer blocks its descendants").
pub fn DAG::mark_settled(self : DAG, id : NodeId) -> Result[Unit, RunnerError] {
  let idx = match index_of(self, id) {
    Some(i) => i
    None => return Err(DAGError("unknown node id: " + id.id()))
  }
  self.nodes[idx].mark_cancelled()
  Ok(())
}

// ---------------------------------------------------------------------------
// Topological sort (Kahn's algorithm, stable by node id)
// ---------------------------------------------------------------------------

fn sort_by_id(self : DAG, ready : Array[Int32]) -> Unit {
  ready.sort_by(fn(a : Int32, b : Int32) -> Int32 {
    let sa = self.nodes[a].id().id()
    let sb = self.nodes[b].id().id()
    if sa < sb {
      -1
    } else if sa > sb {
      1
    } else {
      0
    }
  })
  ()
}

fn pop_front(arr : Array[Int32]) -> Int32 {
  // Shift every element left; O(n) — acceptable for runner sizes (<500).
  let first = arr[0]
  let n = arr.length()
  let mut i = 0
  while i + 1 < n {
    arr[i] = arr[i + 1]
    i = i + 1
  }
  let _ = arr.pop()
  first
}

///|
/// Recompute the topological order using Kahn's algorithm. Edges are
/// interpreted as "from depends on to" -> `to` must come before `from`.
///
/// Returns `Err(DAGError)` when the graph contains a cycle; in that case
/// the previous `order` is preserved (the graph is still queryable).
fn recompute_topological(self : DAG) -> Result[Unit, RunnerError] {
  let n = self.nodes.length()
  let indeg : Array[Int32] = []
  let mut i = 0
  while i < n {
    indeg.push(self.predecessors[i].length())
    i = i + 1
  }
  // Ready pool: indices with indeg 0.
  let ready : Array[Int32] = []
  let mut j = 0
  while j < n {
    if indeg[j] == 0 {
      ready.push(j)
    }
    j = j + 1
  }
  sort_by_id(self, ready)
  let out : Array[Int32] = []
  while ready.length() > 0 {
    let cur = pop_front(ready)
    out.push(cur)
    // For each successor of cur, decrement indeg.
    for succ_id in self.successors[cur] {
      match index_of(self, succ_id) {
        Some(si) => {
          indeg[si] = indeg[si] - 1
          if indeg[si] == 0 {
            ready.push(si)
          }
        }
        None => ()
      }
    }
    sort_by_id(self, ready)
  }
  if out.length() != n {
    return Err(DAGError("cycle detected in DAG"))
  }
  self.order[0] = out
  Ok(())
}
