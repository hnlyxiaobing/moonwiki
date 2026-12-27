///|
const STRUCTURE_COVERAGE_OVERVIEW_PRIORITY : Int32 = 2

///|
const STRUCTURE_COVERAGE_PAGE_PRIORITY : Int32 = 3

///|
fn structure_coverage_taken(pages : Array[PagePlan]) -> Array[String] {
  let taken : Array[String] = []
  for page in pages {
    for
      value in [
        page.page_identity(),
        page.section_path(),
        page.dag_node_key(),
        "split:" + page.section_path(),
        "section:" + page.section_path(),
        page.package_root().to_string(),
      ] {
      if !taken.contains(value) {
        taken.push(value)
      }
    }
  }
  taken
}

///|
fn structure_coverage_unique_section(
  base : String,
  taken : Array[String],
) -> String {
  let mut candidate = base
  let mut suffix = 2
  while taken.contains(candidate) ||
        taken.contains("section:" + candidate) ||
        taken.contains("split:" + candidate) {
    candidate = base + "-" + suffix.to_string()
    suffix = suffix + 1
  }
  candidate
}

///|
fn structure_coverage_token_estimate(
  snapshot : @model.Snapshot,
  root : @graph.PackagePath,
  kind : PageKind,
  bytes_per_token : Double,
) -> Int64 {
  estimate_bounded_page_tokens(
    bytes_in_root(snapshot, root),
    kind,
    bytes_per_token,
  )
}

///|
fn structure_coverage_page(
  package_root : @graph.PackagePath,
  page_kind : PageKind,
  priority : Int32,
  doc_kind : @document.DocKind,
  section_path : String,
  include_reason : String,
  snapshot : @model.Snapshot,
  bytes_per_token : Double,
  price_per_1k : Double,
) -> PagePlan {
  let token_estimate = structure_coverage_token_estimate(
    snapshot, package_root, page_kind, bytes_per_token,
  )
  let cost = estimate_cost_cents(token_estimate, price_per_1k)
  PagePlan::{
    package_root,
    page_kind,
    priority,
    token_estimate,
    cost_estimate_cents: cost,
    cost_estimate_micros: estimate_cost_micros(token_estimate, price_per_1k),
    included: true,
    include_reason,
    exclude_reason: None,
    doc_kind,
    parent_id: None,
    children: [],
    section_path,
    thin: false,
    role: @graph.Role::Product,
    split_segment: None,
    synthetic_index: false,
    synthetic_structure: true,
    scope_score_bps: 0,
  }
}

///|
fn structure_coverage_root_label(root : @graph.PackagePath) -> String {
  let text = root.to_string()
  if text.length() == 0 {
    "repository root"
  } else {
    text
  }
}

///|
fn structure_coverage_in_scope(
  in_scope : ArrayView[@graph.PackagePath],
  root : @graph.PackagePath,
) -> Bool {
  for candidate in in_scope {
    if candidate == root {
      return true
    }
  }
  false
}

///|
/// Deterministic opt-in page structure compensation (`--structure-coverage complete`).
/// Legacy mode never calls this function. Every synthesized page has real scope
/// evidence, participates in shrink/max_pages via its priority, is excluded from
/// package visibility/scope statistics, and is uniquified against existing pages.
fn structure_coverage_pages(
  snapshot : @model.Snapshot,
  graph : @graph.PackageGraph,
  in_scope : ArrayView[@graph.PackagePath],
  arch : Array[@graph.PackagePath],
  entries : Array[@graph.PackagePath],
  existing_pages : Array[PagePlan],
  bytes_per_token : Double,
  price_per_1k : Double,
) -> Array[PagePlan] {
  let _ = graph
  let out : Array[PagePlan] = []
  let taken = structure_coverage_taken(existing_pages)
  let mut has_overview = false
  let mut has_architecture = false
  let mut has_flow = false
  let mut root_package_page_present = false
  for page in existing_pages {
    if page.package_root().is_root() {
      root_package_page_present = true
    }
    if !page.included() {
      continue
    }
    match page.doc_kind() {
      @document.DocKind::Overview => has_overview = true
      @document.DocKind::Architecture => has_architecture = true
      @document.DocKind::Flow => has_flow = true
      _ => ()
    }
  }
  let mut has_in_scope_product = false
  for root in in_scope {
    if @graph.classify_package_role(root.to_string()) is @graph.Role::Product {
      has_in_scope_product = true
    }
  }
  if !has_overview && !root_package_page_present && has_in_scope_product {
    match @graph.PackagePath::parse("") {
      Ok(root) => {
        let section = structure_coverage_unique_section("overview", taken)
        taken.push(section)
        out.push(
          structure_coverage_page(
            root,
            PageKind::Architecture,
            STRUCTURE_COVERAGE_OVERVIEW_PRIORITY,
            @document.DocKind::Overview,
            section,
            "structure coverage: overview page for product packages",
            snapshot,
            bytes_per_token,
            price_per_1k,
          ),
        )
      }
      Err(_) => ()
    }
  }
  if !has_architecture {
    let mut target : @graph.PackagePath? = None
    for root in arch {
      if structure_coverage_in_scope(in_scope, root) {
        if target == None || root.is_root() {
          target = Some(root)
        }
      }
    }
    match target {
      Some(root) => {
        let base = if root.is_root() {
          "architecture/repository"
        } else {
          "architecture/" + root.to_string()
        }
        let section = structure_coverage_unique_section(base, taken)
        taken.push(section)
        out.push(
          structure_coverage_page(
            root,
            PageKind::Architecture,
            STRUCTURE_COVERAGE_PAGE_PRIORITY,
            @document.DocKind::Architecture,
            section,
            "structure coverage: independent architecture page for " +
            structure_coverage_root_label(root),
            snapshot,
            bytes_per_token,
            price_per_1k,
          ),
        )
      }
      None => ()
    }
  }
  if !has_flow {
    let candidates : Array[@graph.PackagePath] = []
    for root in entries {
      if structure_coverage_in_scope(in_scope, root) &&
        !candidates.contains(root) {
        candidates.push(root)
      }
    }
    candidates.sort_by(fn(
      a : @graph.PackagePath,
      b : @graph.PackagePath,
    ) -> Int32 {
      a.to_string().lexical_compare(b.to_string())
    })
    if candidates.length() > 0 {
      let root = candidates[0]
      let base = if root.is_root() {
        "flows/repository"
      } else {
        "flows/" + root.to_string()
      }
      let section = structure_coverage_unique_section(base, taken)
      taken.push(section)
      out.push(
        structure_coverage_page(
          root,
          PageKind::Entry,
          STRUCTURE_COVERAGE_PAGE_PRIORITY,
          @document.DocKind::Flow,
          section,
          "structure coverage: flow page for entry root " +
          structure_coverage_root_label(root),
          snapshot,
          bytes_per_token,
          price_per_1k,
        ),
      )
    }
  }
  out
}
