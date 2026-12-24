// "Other modules index" synthetic page and scope-contraction helpers (ADR-015).
//
// Excluded recognised product packages (scope, depth, budget or shrink) are
// not silently lost: when at least one exists the planner adds exactly one
// system-generated Index page (`index/other-modules`) that lists them. The
// page has the highest priority (0) so monotonic shrinking never drops it, and
// it is counted against the page/token/cost budget like every other page.

///|
/// Base tree/page id of the synthetic other-modules index page.
const OTHER_MODULES_INDEX_SECTION_BASE : String = "index/other-modules"

///|
/// Base synthetic package root. It never matches a real package root (real
/// roots come from repository manifests) and owns no snapshot files, so it
/// never inflates package visibility or evidence scopes.
const OTHER_MODULES_INDEX_ROOT_BASE : String = ".moonwiki/other-modules"

///|
/// Fixed highest priority: shrink only removes pages with priority > 2.
const OTHER_MODULES_INDEX_PRIORITY : Int32 = 0

///|
/// Deterministic token estimate for the synthetic page (counts toward the
/// token budget while staying independent of the listed package count).
const OTHER_MODULES_INDEX_TOKEN_ESTIMATE : Int64 = 512L

///|
/// Whether a page is an excluded recognised product package identity page
/// (ADR-015): product role, package-identity DocKind, not thin, not a split
/// child, not included and not the synthetic index itself.
fn is_excluded_product_package_page(page : PagePlan) -> Bool {
  if page.is_other_modules_index() {
    return false
  }
  if !(page.role() is @graph.Product) {
    return false
  }
  if !page.doc_kind().is_package_page() {
    return false
  }
  if page.thin() || page.is_split_child() || page.included() {
    return false
  }
  true
}

///|
/// Append `value` unless already present.
fn om_push_unique(items : Array[String], value : String) -> Unit {
  for existing in items {
    if existing == value {
      return
    }
  }
  items.push(value)
}

///|
/// Sort strings lexicographically and remove duplicates.
fn om_sorted_unique(items : Array[String]) -> Array[String] {
  let sorted = items.copy()
  sorted.sort_by(fn(a, b) { a.lexical_compare(b) })
  let out : Array[String] = []
  for item in sorted {
    let last = out.length() - 1
    if last < 0 || out[last] != item {
      out.push(item)
    }
  }
  out
}

///|
/// Whether `pages` contains an included synthetic other-modules index page.
fn has_included_other_modules_index(pages : Array[PagePlan]) -> Bool {
  for page in pages {
    if page.is_other_modules_index() && page.included() {
      return true
    }
  }
  false
}

///|
/// Excluded recognised product package roots (raw package-root spelling,
/// sorted and de-duplicated), regardless of whether the index page is included.
fn excluded_product_roots_in_pages(pages : Array[PagePlan]) -> Array[String] {
  let roots : Array[String] = []
  for page in pages {
    if is_excluded_product_package_page(page) {
      om_push_unique(roots, page.package_root().to_string())
    }
  }
  om_sorted_unique(roots)
}

///|
/// Build the synthetic other-modules index page. `taken_pages` supplies every
/// existing page identity / section path / DAG key / package root so the new
/// page can never collide with a real package or documentation-signal page.
fn build_other_modules_index_page(
  taken_pages : Array[PagePlan],
  listed : Array[String],
  price_per_1k : Double,
) -> PagePlan? {
  let taken : Array[String] = []
  for page in taken_pages {
    om_push_unique(taken, page.page_identity())
    om_push_unique(taken, page.section_path())
    om_push_unique(taken, page.dag_node_key())
    om_push_unique(taken, "split:" + page.section_path())
    om_push_unique(taken, page.package_root().to_string())
  }
  let mut section = OTHER_MODULES_INDEX_SECTION_BASE
  let mut section_suffix = 2
  while om_contains(taken, section) {
    section = OTHER_MODULES_INDEX_SECTION_BASE +
      "-" +
      section_suffix.to_string()
    section_suffix = section_suffix + 1
  }
  let mut root_text = OTHER_MODULES_INDEX_ROOT_BASE
  let mut root_suffix = 2
  while om_contains(taken, root_text) || root_text == section {
    root_text = OTHER_MODULES_INDEX_ROOT_BASE + "-" + root_suffix.to_string()
    root_suffix = root_suffix + 1
  }
  match @graph.PackagePath::parse(root_text) {
    Err(_) => None
    Ok(root) => {
      let mut reason = "other modules index: " +
        listed.length().to_string() +
        " excluded package(s):"
      for entry in listed {
        reason = reason + " " + entry
      }
      let cost = estimate_cost_cents(
        OTHER_MODULES_INDEX_TOKEN_ESTIMATE,
        price_per_1k,
      )
      Some(PagePlan::{
        package_root: root,
        page_kind: ReferencedPackage,
        priority: OTHER_MODULES_INDEX_PRIORITY,
        token_estimate: OTHER_MODULES_INDEX_TOKEN_ESTIMATE,
        cost_estimate_cents: cost,
        cost_estimate_micros: estimate_cost_micros(
          OTHER_MODULES_INDEX_TOKEN_ESTIMATE,
          price_per_1k,
        ),
        included: true,
        include_reason: reason,
        exclude_reason: None,
        doc_kind: @document.DocKind::Index,
        parent_id: None,
        children: [],
        section_path: section,
        thin: false,
        role: @graph.Role::Doc,
        split_segment: None,
        synthetic_index: true,
        scope_score_bps: 0,
      })
    }
  }
}

///|
/// Whether `items` contains `value`.
fn om_contains(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
/// Replace the included synthetic index page's `include_reason` with the final
/// listed package set (the second shrink can remove additional package pages)
/// while preserving every other field including its included flag.
fn with_other_modules_include_reason(
  pages : Array[PagePlan],
  listed : Array[String],
) -> Array[PagePlan] {
  let out : Array[PagePlan] = []
  for page in pages {
    if page.is_other_modules_index() {
      let mut reason = "other modules index: " +
        listed.length().to_string() +
        " excluded package(s):"
      for entry in listed {
        reason = reason + " " + entry
      }
      out.push({ ..page, include_reason: reason, })
    } else {
      out.push(page)
    }
  }
  out
}

///|
/// Root strings of the product package pages that have a dedicated included
/// page (deep pages), sorted and de-duplicated (raw package-root spelling).
pub fn deep_package_roots(plan : PlanResult) -> Array[String] {
  let roots : Array[String] = []
  for page in plan.pages() {
    if page.is_other_modules_index() {
      continue
    }
    if !(page.role() is @graph.Product) {
      continue
    }
    if !page.doc_kind().is_package_page() || page.is_split_child() {
      continue
    }
    if page.thin() || !page.included() {
      continue
    }
    om_push_unique(roots, page.package_root().to_string())
  }
  om_sorted_unique(roots)
}

///|
/// Root strings of the product package pages merged as thin pages, sorted and
/// de-duplicated (raw package-root spelling).
pub fn thin_package_roots(plan : PlanResult) -> Array[String] {
  let roots : Array[String] = []
  for page in plan.pages() {
    if page.is_other_modules_index() {
      continue
    }
    if !(page.role() is @graph.Product) {
      continue
    }
    if !page.doc_kind().is_package_page() || page.is_split_child() {
      continue
    }
    if !page.thin() {
      continue
    }
    om_push_unique(roots, page.package_root().to_string())
  }
  om_sorted_unique(roots)
}

///|
/// Root strings listed in the included other-modules index page, sorted and
/// de-duplicated. Empty when no included other-modules index page exists.
pub fn listed_package_roots(plan : PlanResult) -> Array[String] {
  let pages : Array[PagePlan] = []
  for page in plan.pages() {
    pages.push(page)
  }
  if !has_included_other_modules_index(pages) {
    return []
  }
  excluded_product_roots_in_pages(pages)
}

///|
/// All excluded recognised product package roots (sorted, de-duplicated)
/// regardless of whether the synthetic index page could be included. Used by
/// the coverage scope explanation to name the exact inclusion commands even
/// when the page budget could not fit the index page.
pub fn excluded_product_package_roots(plan : PlanResult) -> Array[String] {
  let pages : Array[PagePlan] = []
  for page in plan.pages() {
    pages.push(page)
  }
  excluded_product_roots_in_pages(pages)
}

///|
/// Whether the plan contracted the default coverage: at least one recognised
/// product package has no deep/thin page (listed or omitted) or the plan
/// outcome is Partial (budget shrink).
pub fn scope_contracted(plan : PlanResult) -> Bool {
  let pages : Array[PagePlan] = []
  for page in plan.pages() {
    pages.push(page)
  }
  if excluded_product_roots_in_pages(pages).length() > 0 {
    return true
  }
  match plan.outcome() {
    Full => false
    Partial(_) => true
  }
}

///|
/// Actionable scope-contraction warnings (ADR-015): the other-modules index
/// keeps excluded packages visible, but the run is still explicitly
/// contracted and names the exact inclusion command. When the budget cannot
/// fit the index page at all the omission is reported instead.
pub fn scope_contraction_warnings(plan : PlanResult) -> Array[String] {
  let out : Array[String] = []
  let pages : Array[PagePlan] = []
  for page in plan.pages() {
    pages.push(page)
  }
  let excluded = excluded_product_roots_in_pages(pages)
  if excluded.length() == 0 {
    // A Partial outcome can also come from dropping documentation-signal or
    // split pages while every product package is still covered: never report
    // that contraction silently.
    match plan.outcome() {
      Partial(reason) =>
        if reason.length() > 0 {
          out.push("scope contracted: budget shrink applied (" + reason + ")")
        }
      Full => ()
    }
    return out
  }
  if has_included_other_modules_index(pages) {
    let first = excluded[0]
    out.push(
      "scope contracted: " +
      excluded.length().to_string() +
      " package(s) are listed in the other modules index; include one with mw generate . --package '" +
      first +
      "'",
    )
  } else {
    let first = excluded[0]
    out.push(
      "other modules index omitted: page budget cannot fit it; " +
      excluded.length().to_string() +
      " package(s) have no deep, thin or listed page; include one with mw generate . --package '" +
      first +
      "'",
    )
  }
  out
}
