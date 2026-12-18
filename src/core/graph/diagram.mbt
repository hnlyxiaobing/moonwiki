// Deterministic structure-driven Mermaid skeletons (quality report L2-5).
//
// Layer, dependency and module-file diagrams are generated from package graph
// data so the model only fills labels/groups instead of inventing structure.
// Every label is sanitized and the result is parsed through `parse_mermaid`
// before it can be attached to a page.

///|
/// Sanitize one diagram label: strip Mermaid/HTML-significant punctuation and
/// avoid forbidden token substrings (the strict parser rejects them anywhere).
fn diagram_label(text : String) -> String {
  let out = StringBuilder()
  for c in text {
    let code = c.to_int()
    let keep = code >= 128 ||
      (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code == 95 ||
      code == 45 ||
      code == 46 ||
      code == 47
    if keep {
      out.write_char(c)
    } else {
      out.write_char('_')
    }
  }
  let value = out.to_string()
  if value.length() == 0 {
    "node"
  } else {
    let lower = diagram_ascii_lower(value)
    if lower.contains("click") ||
      lower.contains("callback") ||
      lower.contains("onclick") ||
      lower.contains("href") ||
      lower.contains("javascript") ||
      lower.contains("data_") {
      "node"
    } else {
      value
    }
  }
}

///|
/// ASCII lowercase helper kept local to keep label validation pure.
fn diagram_ascii_lower(text : String) -> String {
  let out = StringBuilder()
  for c in text {
    let code = c.to_int()
    if code >= 65 && code <= 90 {
      out.write_char((code + 32).unsafe_to_char())
    } else {
      out.write_char(c)
    }
  }
  out.to_string()
}

///|
/// Deterministic package dependency diagram over up to `max_nodes` graph nodes
/// in graph order. Edges whose endpoints are both included are emitted; a
/// graph with no edges still yields a valid node-only flowchart.
pub fn package_dependency_diagram(
  graph : PackageGraph,
  max_nodes : Int32,
) -> String {
  let limit = if max_nodes <= 0 { 0 } else { max_nodes }
  let nodes = graph.nodes()
  let shown = if nodes.length() < limit { nodes.length() } else { limit }
  let lines : Array[String] = ["flowchart TD"]
  let mut i = 0
  while i < shown {
    let root = nodes[i].root().to_string()
    let label = if root.length() == 0 {
      "repository_root"
    } else {
      diagram_label(root)
    }
    lines.push("  N" + i.to_string() + "[\"" + label + "\"]")
    i = i + 1
  }
  if shown == 0 {
    lines.push("  N0[\"empty_graph\"]")
  }
  for edge in graph.edges() {
    let from_root = edge.from().to_string()
    let to_root = edge.to().to_string()
    let mut from_idx = -1
    let mut to_idx = -1
    let mut j = 0
    while j < shown {
      let root = nodes[j].root().to_string()
      if root == from_root {
        from_idx = j
      }
      if root == to_root {
        to_idx = j
      }
      j = j + 1
    }
    if from_idx >= 0 && to_idx >= 0 {
      lines.push("  N" + from_idx.to_string() + " --> N" + to_idx.to_string())
    }
  }
  let mut out = ""
  for line in lines {
    out = out + line + "\n"
  }
  out
}

///|
/// Deterministic layered overview: packages grouped by their top-level
/// directory (or repository root), using Mermaid subgraphs.
pub fn layer_flow_diagram(graph : PackageGraph, max_nodes : Int32) -> String {
  let limit = if max_nodes <= 0 { 0 } else { max_nodes }
  let nodes = graph.nodes()
  let shown = if nodes.length() < limit { nodes.length() } else { limit }
  let lines : Array[String] = ["flowchart TD"]
  let group_names : Array[String] = []
  let group_lines : Array[Array[String]] = []
  let mut i = 0
  while i < shown {
    let root = nodes[i].root().to_string()
    let group = if root.length() == 0 {
      "root"
    } else {
      let slash = root.find("/")
      match slash {
        Some(index) => diagram_label(root[:index].to_owned())
        None => "root"
      }
    }
    let mut group_idx = -1
    let mut g = 0
    while g < group_names.length() {
      if group_names[g] == group {
        group_idx = g
        break
      }
      g = g + 1
    }
    if group_idx < 0 {
      group_idx = group_names.length()
      group_names.push(group)
      group_lines.push([])
    }
    let label = if root.length() == 0 {
      "repository_root"
    } else {
      diagram_label(root)
    }
    group_lines[group_idx].push("    N" + i.to_string() + "[\"" + label + "\"]")
    i = i + 1
  }
  if shown == 0 {
    lines.push("  N0[\"empty_graph\"]")
  }
  let mut gi = 0
  while gi < group_names.length() {
    lines.push(
      "  subgraph L" + gi.to_string() + "[\"" + group_names[gi] + "\"]",
    )
    for line in group_lines[gi] {
      lines.push(line)
    }
    lines.push("  end")
    gi = gi + 1
  }
  let mut out = ""
  for line in lines {
    out = out + line + "\n"
  }
  out
}

///|
/// Deterministic edge diagram for an explicit, caller-ordered node and edge
/// list (ADR-014 C2 system diagram). Labels are sanitized with `diagram_label`;
/// node ids are positional (`N0`, `N1`, ...) and edges whose endpoints are not
/// in `nodes` are skipped. The caller is responsible for passing a
/// deterministic, evidence-backed node/edge list.
pub fn package_edge_diagram(
  nodes : Array[String],
  edges : Array[(String, String)],
) -> String {
  let lines : Array[String] = ["flowchart TD"]
  let mut i = 0
  while i < nodes.length() {
    let root = nodes[i]
    let label = if root.length() == 0 {
      "repository_root"
    } else {
      diagram_label(root)
    }
    lines.push("  N" + i.to_string() + "[\"" + label + "\"]")
    i = i + 1
  }
  if nodes.length() == 0 {
    lines.push("  N0[\"empty_graph\"]")
  }
  for edge in edges {
    let mut from_idx = -1
    let mut to_idx = -1
    let mut j = 0
    while j < nodes.length() {
      if nodes[j] == edge.0 {
        from_idx = j
      }
      if nodes[j] == edge.1 {
        to_idx = j
      }
      j = j + 1
    }
    if from_idx >= 0 && to_idx >= 0 {
      lines.push("  N" + from_idx.to_string() + " --> N" + to_idx.to_string())
    }
  }
  let mut out = ""
  for line in lines {
    out = out + line + "\n"
  }
  out
}

///|
/// Deterministic module-file diagram for one package root: the root connects
/// to up to `max_files` repository files below it (sorted code-unit order).
pub fn package_file_diagram(
  root : String,
  files : Array[String],
  max_files : Int32,
) -> String {
  let sorted = files.copy()
  sorted.sort()
  let limit = if max_files <= 0 { 0 } else { max_files }
  let shown = if sorted.length() < limit { sorted.length() } else { limit }
  let root_label = if root.length() == 0 {
    "repository_root"
  } else {
    diagram_label(root)
  }
  let lines : Array[String] = ["flowchart LR", "  R[\"" + root_label + "\"]"]
  let mut i = 0
  while i < shown {
    let label = diagram_label(sorted[i])
    lines.push("  F" + i.to_string() + "[\"" + label + "\"]")
    lines.push("  R --> F" + i.to_string())
    i = i + 1
  }
  let mut out = ""
  for line in lines {
    out = out + line + "\n"
  }
  out
}
