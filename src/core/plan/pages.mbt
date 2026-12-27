///|
pub const PAGE_COUNT_HARD_CAP : Int32 = 30

///|
pub const AUTO_PAGES_SMALL : Int32 = 10

///|
pub const AUTO_PAGES_MEDIUM : Int32 = 18

///|
pub const AUTO_PAGES_LARGE : Int32 = 25

///|
pub const AUTO_SIZE_SMALL_MAX_FILES : Int32 = 500

///|
pub const AUTO_SIZE_MEDIUM_MAX_FILES : Int32 = 5_000

///|
fn eligible_file_count(snapshot : @model.Snapshot) -> Int32 {
  let mut n : Int32 = 0
  for entry in snapshot.entries() {
    if entry.eligible() {
      n = n + 1
    }
  }
  n
}

///|
pub fn auto_page_cap(snapshot : @model.Snapshot) -> Int32 {
  let n = eligible_file_count(snapshot)
  if n <= AUTO_SIZE_SMALL_MAX_FILES {
    AUTO_PAGES_SMALL
  } else if n <= AUTO_SIZE_MEDIUM_MAX_FILES {
    AUTO_PAGES_MEDIUM
  } else {
    AUTO_PAGES_LARGE
  }
}

///|
pub fn effective_page_cap(
  snapshot : @model.Snapshot,
  requested : Int32,
) -> Int32 {
  let base = if requested <= 0 { auto_page_cap(snapshot) } else { requested }
  if base > PAGE_COUNT_HARD_CAP {
    PAGE_COUNT_HARD_CAP
  } else if base < 1 {
    1
  } else {
    base
  }
}

///|
pub fn effective_page_cap_for(
  snapshot : @model.Snapshot,
  requested : Int32,
  planning : PlanningMode,
) -> Int32 {
  match planning {
    Deterministic => effective_page_cap(snapshot, requested)
    Llm => {
      let base = if requested <= 0 { PAGE_COUNT_HARD_CAP } else { requested }
      if base > PAGE_COUNT_HARD_CAP {
        PAGE_COUNT_HARD_CAP
      } else if base < 1 {
        1
      } else {
        base
      }
    }
  }
}

///|
pub fn page_cap_clamped(requested : Int32) -> Bool {
  requested > PAGE_COUNT_HARD_CAP
}

///|
pub fn page_count_warnings(plan : PlanResult) -> Array[String] {
  let out : Array[String] = []
  let n = plan.included_count()
  if n > 0 && n < 6 {
    out.push(
      "plan includes " +
      n.to_string() +
      " page(s); content may be insufficient (product-spec 5.2 recommends at least 6)",
    )
  }
  out
}

///|
pub struct PackageVisibility {
  recognized : Int32
  deep : Int32
  thin : Int32
  listed : Int32
  visible : Int32
  percent_bps : Int32
}

///|
pub fn package_visibility(plan : PlanResult) -> PackageVisibility {
  let mut recognized : Int32 = 0
  let mut deep : Int32 = 0
  let mut thin : Int32 = 0
  let mut listed : Int32 = 0
  let index_included = {
    let mut found = false
    for page in plan.pages() {
      if page.is_other_modules_index() && page.included() {
        found = true
      }
    }
    found
  }
  let listed_roots : Array[String] = []
  for page in plan.pages() {
    if page.is_structure_coverage_page() {
      continue
    }
    if !(page.role() is @graph.Product) {
      continue
    }
    if !page.doc_kind().is_package_page() {
      continue
    }
    if page.is_split_child() {
      continue
    }
    recognized = recognized + 1
    if page.thin() {
      thin = thin + 1
    } else if page.included() {
      deep = deep + 1
    } else if index_included {
      let root = page.package_root().to_string()
      let mut seen = false
      for existing in listed_roots {
        if existing == root {
          seen = true
          break
        }
      }
      if !seen {
        listed_roots.push(root)
        listed = listed + 1
      }
    }
  }
  let visible = deep + thin + listed
  let percent_bps = if recognized == 0 {
    10_000
  } else {
    visible * 10_000 / recognized
  }
  PackageVisibility::{ recognized, deep, thin, listed, visible, percent_bps, }
}

///|
pub fn PackageVisibility::recognized(self : PackageVisibility) -> Int32 {
  self.recognized
}

///|
pub fn PackageVisibility::deep(self : PackageVisibility) -> Int32 {
  self.deep
}

///|
pub fn PackageVisibility::thin(self : PackageVisibility) -> Int32 {
  self.thin
}

///|
pub fn PackageVisibility::listed(self : PackageVisibility) -> Int32 {
  self.listed
}

///|
pub fn PackageVisibility::visible(self : PackageVisibility) -> Int32 {
  self.visible
}

///|
pub fn PackageVisibility::percent_bps(self : PackageVisibility) -> Int32 {
  self.percent_bps
}

///|
pub fn PackageVisibility::percent(self : PackageVisibility) -> Double {
  self.percent_bps.to_double() / 100.0
}

///|
pub fn PackageVisibility::is_complete(self : PackageVisibility) -> Bool {
  self.recognized == 0 || self.visible == self.recognized
}

///|
pub fn PackageVisibility::warning(self : PackageVisibility) -> String? {
  if self.is_complete() {
    None
  } else {
    let missing = self.recognized - self.visible
    Some(
      "package visibility " +
      self.visible.to_string() +
      "/" +
      self.recognized.to_string() +
      " (" +
      self.percent().to_string() +
      "%) is below 100%; " +
      missing.to_string() +
      " package(s) have no deep, thin or listed page",
    )
  }
}

///|
pub fn package_visibility_warnings(plan : PlanResult) -> Array[String] {
  let out : Array[String] = []
  match package_visibility(plan).warning() {
    Some(w) => out.push(w)
    None => ()
  }
  out
}

///|
pub fn plan_page_path_conflict(plan : PlanResult) -> (String, Array[String])? {
  let paths : Array[String] = []
  let groups : Array[Array[String]] = []
  for page in plan.pages() {
    if !page.included() {
      continue
    }
    let path = @document.page_tree_file(page.tree_page_id())
    let id = page.page_identity()
    let mut found = -1
    let mut i = 0
    while i < paths.length() {
      if paths[i] == path {
        found = i
        break
      }
      i = i + 1
    }
    if found >= 0 {
      let group = groups[found]
      let mut seen = false
      for existing in group {
        if existing == id {
          seen = true
          break
        }
      }
      if !seen {
        group.push(id)
      }
    } else {
      paths.push(path)
      groups.push([id])
    }
  }
  let mut index = 0
  while index < paths.length() {
    if groups[index].length() > 1 {
      let ids : Array[String] = []
      for id in groups[index] {
        ids.push(id)
      }
      ids.sort_by(fn(a : String, b : String) -> Int32 { a.compare(b) })
      return Some((paths[index], ids))
    }
    index = index + 1
  }
  None
}

///|
pub fn doc_tree_warnings(plan : PlanResult) -> Array[String] {
  let out : Array[String] = []
  if plan.included_count() == 0 {
    return out
  }
  let mut has_overview = false
  let mut has_architecture = false
  let mut has_module = false
  for page in plan.pages() {
    if !page.included() || !(page.role() is @graph.Product) {
      continue
    }
    match page.doc_kind() {
      @document.DocKind::Overview => has_overview = true
      @document.DocKind::Architecture => has_architecture = true
      @document.DocKind::Module
      | @document.DocKind::Layer
      | @document.DocKind::Flow
      | @document.DocKind::Api => has_module = true
      _ => ()
    }
  }
  if !has_overview {
    out.push(
      "page tree is missing required doc kind Overview; overview page was not planned",
    )
  }
  if !has_architecture && !has_module {
    out.push(
      "page tree is missing required doc kinds Architecture/Module; no module page was planned",
    )
  }
  out
}
