///|
const THICK_SPLIT_TOTAL_MIN_FILES : Int32 = 12

///|
const THICK_SPLIT_MIN_FILES : Int32 = 3

///|
const THICK_SPLIT_MIN_BYTES : Int64 = 4096L

///|
const THICK_SPLIT_MAX_SUBPAGES : Int32 = 4

///|
const THICK_SPLIT_PRIORITY : Int32 = 13

///|
priv struct SplitGroup {
  segment : String
  files : Int32
}

///|
fn split_path_taken(taken : Array[String], candidate : String) -> Bool {
  for item in taken {
    if item == candidate || item == "split:" + candidate {
      return true
    }
  }
  false
}

///|
fn page_is_splittable(graph : @graph.PackageGraph, page : PagePlan) -> Bool {
  if !page.included() || page.thin() {
    return false
  }
  if page.doc_kind() != @document.DocKind::Module {
    return false
  }
  if !(page.role() is @graph.Product) {
    return false
  }
  if page.package_root().is_root() || page.is_split_child() {
    return false
  }
  match graph.find_node(page.package_root()) {
    Some(node) =>
      match node.kind() {
        @graph.PackageKind::Manifest => true
        _ => false
      }
    None => false
  }
}

///|
fn thick_split_children(
  snapshot : @model.Snapshot,
  parent : PagePlan,
  taken : Array[String],
  bytes_per_token : Double,
  price_per_1k : Double,
) -> Array[PagePlan] {
  let out : Array[PagePlan] = []
  let root = parent.package_root().to_string()
  let prefix = root + "/"
  let mut total_files : Int32 = 0
  let group_segments : Array[String] = []
  let group_files : Array[Int32] = []
  let group_bytes : Array[Int64] = []
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    let path = entry.path().to_string()
    if path == root || !path.has_prefix(prefix) {
      continue
    }
    total_files = total_files + 1
    let size = entry.size().to_int64()
    let rest = path[prefix.length():].to_owned()
    let segment = match rest.find("/") {
      Some(pos) => rest[0:pos].to_owned()
      None => continue
    }
    if segment.length() == 0 {
      continue
    }
    let mut found = -1
    let mut i = 0
    while i < group_segments.length() {
      if group_segments[i] == segment {
        found = i
        break
      }
      i = i + 1
    }
    if found >= 0 {
      group_files[found] = group_files[found] + 1
      group_bytes[found] = group_bytes[found] + size
    } else {
      group_segments.push(segment)
      group_files.push(1)
      group_bytes.push(size)
    }
  }
  if total_files < THICK_SPLIT_TOTAL_MIN_FILES {
    return out
  }
  let qualifying : Array[SplitGroup] = []
  for i in 0..<group_segments.length() {
    if group_files[i] >= THICK_SPLIT_MIN_FILES &&
      group_bytes[i] >= THICK_SPLIT_MIN_BYTES {
      qualifying.push(SplitGroup::{
        segment: group_segments[i],
        files: group_files[i],
      })
    }
  }
  if qualifying.length() < 2 {
    return out
  }
  qualifying.sort_by(fn(a : SplitGroup, b : SplitGroup) -> Int32 {
    if a.files > b.files {
      return -1
    }
    if a.files < b.files {
      return 1
    }
    a.segment.lexical_compare(b.segment)
  })
  let limit = if qualifying.length() < THICK_SPLIT_MAX_SUBPAGES {
    qualifying.length()
  } else {
    THICK_SPLIT_MAX_SUBPAGES
  }
  let parent_identity = parent.page_identity()
  let mut i = 0
  while i < limit {
    let group = qualifying[i]
    let base = "modules/" + root + "/" + group.segment
    let mut candidate = base
    let mut suffix = 2
    while split_path_taken(taken, candidate) {
      candidate = base + "-" + suffix.to_string()
      suffix = suffix + 1
    }
    taken.push(candidate)
    taken.push("split:" + candidate)
    let tok = estimate_bounded_page_tokens(
      split_child_scope_bytes(snapshot, root, group.segment),
      parent.page_kind(),
      bytes_per_token,
    )
    let cost = estimate_cost_cents(tok, price_per_1k)
    out.push(PagePlan::{
      package_root: parent.package_root(),
      page_kind: parent.page_kind(),
      priority: THICK_SPLIT_PRIORITY,
      token_estimate: tok,
      cost_estimate_cents: cost,
      cost_estimate_micros: estimate_cost_micros(tok, price_per_1k),
      included: true,
      include_reason: "thick package split: " + group.segment,
      exclude_reason: None,
      doc_kind: @document.DocKind::Module,
      parent_id: Some(parent_identity),
      children: [],
      section_path: candidate,
      thin: false,
      role: parent.role(),
      split_segment: Some(group.segment),
      synthetic_index: false,
      synthetic_structure: false,
      scope_score_bps: parent.scope_score_bps(),
    })
    i = i + 1
  }
  out
}

///|
pub fn PagePlan::has_split_children(self : PagePlan, plan : PlanResult) -> Bool {
  for candidate in plan.pages() {
    if candidate.included() &&
      candidate.is_split_child() &&
      candidate.package_root() == self.package_root() {
      return true
    }
  }
  false
}
