// Page-count policy (product-spec §5.2 / §5.6; architecture §5.2 rule 8).
//
// `auto` derives a deterministic cap from the repository size; an explicit
// `--max-pages <n>` / `project.max_pages` value overrides it. Both paths are
// clamped to the 30-page hard upper bound. The cap enters the planner through
// `BudgetLimit::max_pages`, so the existing monotonic shrink (low-priority
// pages first, architecture/entry pages immune) enforces it without a second
// planning algorithm.

///|
/// Hard upper bound for every plan, regardless of the requested value
/// (product-spec §5.2: "硬上限 30 页").
pub const PAGE_COUNT_HARD_CAP : Int32 = 30

///|
/// Automatic page cap for a small repository (product-spec §5.2: 6–10 pages).
pub const AUTO_PAGES_SMALL : Int32 = 10

///|
/// Automatic page cap for a medium repository (product-spec §5.2: 10–18 pages).
pub const AUTO_PAGES_MEDIUM : Int32 = 18

///|
/// Automatic page cap for a large repository (product-spec §5.2: 15–25 pages).
pub const AUTO_PAGES_LARGE : Int32 = 25

///|
/// Eligible file-count pivot between the small and medium auto buckets.
pub const AUTO_SIZE_SMALL_MAX_FILES : Int32 = 500

///|
/// Eligible file-count pivot between the medium and large auto buckets.
pub const AUTO_SIZE_MEDIUM_MAX_FILES : Int32 = 5_000

///|
/// Number of inventory-eligible files in the snapshot.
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
/// Deterministic auto page cap derived from the eligible file count.
///
/// Size proxy (documented implementation choice; the product spec fixes the
/// page ranges but not the size metric):
///   * up to 500 eligible files  -> 10 pages (small);
///   * up to 5,000 eligible files -> 18 pages (medium);
///   * more files                 -> 25 pages (large).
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
/// Resolve the effective page cap for a run.
///
/// `requested <= 0` means "auto" (the flag was not given). Any positive request
/// is honoured but clamped to `PAGE_COUNT_HARD_CAP`; auto values are already
/// below the hard cap. Never returns `0`, so `BudgetLimit::max_pages` is always
/// an active cap.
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
/// Effective page cap for a run under the selected planning mode (ADR-023).
///
/// `Deterministic` keeps the historical file-count-derived auto tiers
/// (`10/18/25`). `Llm` (editorial planning) replaces the size proxy with the
/// model's unit selection, bounded only by the 30-page hard cap (or a smaller
/// explicit `--max-pages` request). Explicit requests are always clamped to
/// the hard cap in both modes.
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
/// Whether an explicit request was clamped by the 30-page hard cap.
pub fn page_cap_clamped(requested : Int32) -> Bool {
  requested > PAGE_COUNT_HARD_CAP
}

///|
/// Stable warnings about the produced plan's page count.
///
/// Product-spec §5.2 requires a "content may be insufficient" warning when the
/// plan ends up with fewer than 6 pages. The text is deterministic (sorted into
/// the report's warning set downstream).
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
/// Package visibility summary (L3-4, ADR-015).
///
/// `recognized` counts every package candidate in the plan (including
/// out-of-scope entries); `deep` counts packages with a dedicated included
/// page; `thin` counts packages merged into a parent page; `listed` counts
/// excluded product packages kept visible by the included other-modules index
/// page (0 when no such index page is included). Target:
/// `(deep + thin + listed) / recognized = 100%`.
pub struct PackageVisibility {
  recognized : Int32
  deep : Int32
  thin : Int32
  listed : Int32
  visible : Int32
  percent_bps : Int32
}

///|
/// Compute package visibility from the final plan.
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
    if !(page.role() is @graph.Product) {
      continue
    }
    // Documentation-signal pages (ADR-012 §E) are scoped to a file/directory,
    // not a package, so they must not inflate the visibility ratio.
    if !page.doc_kind().is_package_page() {
      continue
    }
    // Thick-package split children (ADR-013) are sub-pages of the same
    // package identity page and must not inflate recognized/deep counts.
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
/// Visibility ratio in basis points (10000 = 100%).
pub fn PackageVisibility::percent_bps(self : PackageVisibility) -> Int32 {
  self.percent_bps
}

///|
/// Visibility as a percentage (0.0–100.0).
pub fn PackageVisibility::percent(self : PackageVisibility) -> Double {
  self.percent_bps.to_double() / 100.0
}

///|
/// Whether every recognized package has a deep, thin or listed page.
pub fn PackageVisibility::is_complete(self : PackageVisibility) -> Bool {
  self.recognized == 0 || self.visible == self.recognized
}

///|
/// Stable warning when package visibility falls below 100%.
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
/// Visibility warnings for the report warning set (empty when complete).
pub fn package_visibility_warnings(plan : PlanResult) -> Array[String] {
  let out : Array[String] = []
  match package_visibility(plan).warning() {
    Some(w) => out.push(w)
    None => ()
  }
  out
}

///|
/// Structured page-tree warnings (§8.7): the plan must cover Overview and at
/// least one Module/Architecture page. Emitted only for non-empty plans so
/// an intentionally empty scope stays silent.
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
