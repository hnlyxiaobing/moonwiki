///|
/// Internal helper: node index inside the graph's sorted node array.
/// Returns `None` when the root is not present (shouldn't happen on the
/// planner's main path but is cheap to guard).
fn node_index(graph : @graph.PackageGraph, root : @graph.PackagePath) -> Int32? {
  let nodes = graph.nodes()
  let mut i : Int32 = 0
  while i < nodes.length() {
    if nodes[i].root() == root {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// Compute the shortest topological depth of every node from the planner's
/// seed set (Architecture + Entry). Unreachable nodes get `max_depth`, which
/// guarantees they are considered last for both priority and shrinking.
///
/// The algorithm is a deterministic BFS over the undirected version of the
/// edge set so fan-in doesn't block discovery. Results are indexed by the
/// same array position as `graph.nodes()`.
pub fn compute_depths(
  graph : @graph.PackageGraph,
  seeds : Array[@graph.PackagePath],
) -> Array[Int32] {
  let n = graph.node_count()
  let depths : Array[Int32] = []
  let mut i : Int32 = 0
  while i < n {
    depths.push(n) // unreachable sentinel
    i = i + 1
  }
  if n == 0 {
    return depths
  }
  // Build undirected adjacency list.
  let adj : Array[Array[Int32]] = []
  let mut j : Int32 = 0
  while j < n {
    adj.push([])
    j = j + 1
  }
  let edges = graph.edges()
  for edge in edges {
    let fi = match node_index(graph, edge.from()) {
      Some(idx) => idx
      None => continue
    }
    let ti = match node_index(graph, edge.to()) {
      Some(idx) => idx
      None => continue
    }
    adj[fi].push(ti)
    adj[ti].push(fi)
  }
  // Initialise seeds at depth 0.
  let queue : Array[Int32] = []
  for seed in seeds {
    let idx = match node_index(graph, seed) {
      Some(val) => val
      None => continue
    }
    if depths[idx] == n {
      depths[idx] = 0
      queue.push(idx)
    }
  }
  // BFS level by level.
  let mut qhead : Int32 = 0
  while qhead < queue.length() {
    let idx = queue[qhead]
    qhead = qhead + 1
    let d = depths[idx]
    let neighbors = adj[idx]
    let mut k : Int32 = 0
    while k < neighbors.length() {
      let nb = neighbors[k]
      if depths[nb] > d + 1 {
        depths[nb] = d + 1
        queue.push(nb)
      }
      k = k + 1
    }
  }
  depths
}

///|
/// Identify which package roots are Architecture-level page candidates.
///
/// The rule is deterministic and independent of workspace markers when
/// none exist:
/// 1. A node that declares itself as its own workspace root is always
///    Architecture.
/// 2. Otherwise a node whose root is the repository root (`""`) is
///    Architecture.
/// 3. If neither exists we fall back to the first node by path order.
pub fn architecture_roots(graph : @graph.PackageGraph) -> Array[@graph.PackagePath] {
  let nodes = graph.nodes()
  let arch : Array[@graph.PackagePath] = []
  let mut has_root = false
  for node in nodes {
    match node.workspace() {
      Some(ws) =>
        if ws == node.root() {
          arch.push(node.root())
        } else {
          ()
        }
      None => ()
    }
    if node.root().is_root() {
      has_root = true
    }
  }
  if arch.length() == 0 {
    if has_root {
      for node in nodes {
        if node.root().is_root() {
          arch.push(node.root())
        }
      }
    } else if nodes.length() > 0 {
      arch.push(nodes[0].root())
    }
  }
  arch
}

///|
/// Collect every package that has a recognised entry point.
pub fn entry_roots(graph : @graph.PackageGraph) -> Array[@graph.PackagePath] {
  let out : Array[@graph.PackagePath] = []
  for node in graph.nodes() {
    match node.entry() {
      Some(_) => out.push(node.root())
      None => ()
    }
  }
  out
}

///|
/// Classify one candidate node into a `PageKind` using the graph,
/// previously-computed architecture set, entry set and BFS depth.
pub fn classify_node(
  graph : @graph.PackageGraph,
  root : @graph.PackagePath,
  arch : Array[@graph.PackagePath],
  entries : Array[@graph.PackagePath],
  depths : Array[Int32],
) -> PageKind {
  // Architecture is the highest rank.
  for a in arch {
    if a == root {
      return Architecture
    }
  }
  // Entry comes next.
  for e in entries {
    if e == root {
      return Entry
    }
  }
  // Core package: depth 1 from a seed.
  let idx = match node_index(graph, root) {
    Some(i) => i
    None => return ReferencedPackage // shouldn't happen
  }
  let d = depths[idx]
  if d == 1 {
    return CorePackage
  }
  // Dependency package: has non-zero fan-in at low confidence or medium depth.
  let fan = graph.fan_in()
  let fan_here = if idx >= 0 && idx < fan.length() {
    fan[idx].count()
  } else {
    0
  }
  if fan_here > 0 && d <= 3 {
    return DependencyPackage
  }
  ReferencedPackage
}

///|
/// Human-readable reason explaining why a node qualified for each page kind.
pub fn include_reason_for(kind : PageKind) -> String {
  match kind {
    Architecture => "workspace or repository root"
    Entry => "has recognised entry point"
    CorePackage => "direct dependency of architecture or entry package"
    DependencyPackage => "referenced by other recognised packages"
    ReferencedPackage => "remaining reachable package"
  }
}
