///|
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
pub fn compute_depths(
  graph : @graph.PackageGraph,
  seeds : Array[@graph.PackagePath],
) -> Array[Int32] {
  let n = graph.node_count()
  let depths : Array[Int32] = []
  let mut i : Int32 = 0
  while i < n {
    depths.push(n)
    i = i + 1
  }
  if n == 0 {
    return depths
  }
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
pub fn architecture_roots(
  graph : @graph.PackageGraph,
) -> Array[@graph.PackagePath] {
  let nodes = graph.nodes()
  let arch : Array[@graph.PackagePath] = []
  let mut has_root = false
  for node in nodes {
    match node.workspace() {
      Some(ws) => if ws == node.root() { arch.push(node.root()) } else { () }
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
pub fn classify_node(
  graph : @graph.PackageGraph,
  root : @graph.PackagePath,
  arch : Array[@graph.PackagePath],
  entries : Array[@graph.PackagePath],
  depths : Array[Int32],
) -> PageKind {
  for a in arch {
    if a == root {
      return Architecture
    }
  }
  for e in entries {
    if e == root {
      return Entry
    }
  }
  let idx = match node_index(graph, root) {
    Some(i) => i
    None => return ReferencedPackage
  }
  let d = depths[idx]
  if d == 1 {
    return CorePackage
  }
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
pub fn include_reason_for(kind : PageKind) -> String {
  match kind {
    Architecture => "workspace or repository root"
    Entry => "has recognised entry point"
    CorePackage => "direct dependency of architecture or entry package"
    DependencyPackage => "referenced by other recognised packages"
    ReferencedPackage => "remaining reachable package"
  }
}
