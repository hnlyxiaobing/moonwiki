// Deterministic thick-package splitting (ADR-013 P1-1.1).
//
// A package page that is a Module, manifest-backed, non-root, non-thin,
// product-role and included is split into child pages when its eligible files
// qualify:
//   * total eligible files under the package root >= 12;
//   * at least 2 first-level subdirectories each holding >= 3 eligible files
//     and >= 4096 bytes (files directly under the package root are ignored);
//   * take the top 4 qualifying directories by (file count desc, segment asc).
//
// Everything is a pure function of the snapshot and the parent page plan:
// no clock, no randomness, no I/O. The parent page keeps its historical
// identity; each child page gets a deterministic, uniquified section path
// (`modules/<root>/<segment>`, appending `-2`, `-3`, ... on conflict).

///|
/// Minimum total eligible files under the package root before splitting.
const THICK_SPLIT_TOTAL_MIN_FILES : Int32 = 12

///|
/// Minimum eligible files in one qualifying first-level subdirectory.
const THICK_SPLIT_MIN_FILES : Int32 = 3

///|
/// Minimum eligible bytes in one qualifying first-level subdirectory.
const THICK_SPLIT_MIN_BYTES : Int64 = 4096L

///|
/// Maximum number of split child pages per package.
const THICK_SPLIT_MAX_SUBPAGES : Int32 = 4

///|
/// Fixed priority rank of a split child: below every documentation signal
/// page (6..=12), so budget shrinking drops children before signals and
/// package-identity pages.
const THICK_SPLIT_PRIORITY : Int32 = 13

///|
/// One first-level subdirectory group of eligible files.
priv struct SplitGroup {
  segment : String
  files : Int32
}

///|
/// Whether `candidate` collides with any already-planned page identity,
/// section path or DAG node key. `taken` stores page identities, section
/// paths and `dag_node_key` values of every planned page.
fn split_path_taken(taken : Array[String], candidate : String) -> Bool {
  for item in taken {
    if item == candidate || item == "split:" + candidate {
      return true
    }
  }
  false
}

///|
/// Whether a page is eligible for thick-package splitting (ADR-013).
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
/// Build the split child pages for one eligible parent page (deterministic).
///
/// Each child estimates its own bounded context scope rather than scaling the
/// parent's estimate, so parent and split children never double-count the
/// whole package byte volume.
/// `taken` is mutated with each allocated child identity/section path/DAG key
/// so later parents (and the child's own siblings) never collide.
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
  // (file count desc, segment lexicographic asc) — deterministic ordering.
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
      scope_score_bps: parent.scope_score_bps(),
    })
    i = i + 1
  }
  out
}

///|
/// Whether any included split child page belongs to the package page `parent`.
/// Used by the evidence scope: a parent with split children excludes the
/// split-out subdirectories, but keeps every other file.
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
