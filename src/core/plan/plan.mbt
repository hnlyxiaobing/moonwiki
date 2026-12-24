///|
/// The single authoritative planning function for `core:plan@v1`.
///
/// Pipeline (all deterministic, no I/O):
/// 1. Guard: empty graph or snapshot → empty plan with `Full`.
/// 2. Apply caller-supplied `ScopePolicy` to the graph's node list.
/// 3. Identify architecture / entry seeds and compute BFS depths.
/// 4. For every in-scope package: classify kind, estimate tokens /
///    cost, build a `PagePlan`.
/// 5. For every out-of-scope package: build an excluded `PagePlan`.
/// 6. Sort pages by stable ordering (kind rank → depth → path).
/// 7. Monotonically shrink against hard budget caps.
/// 8. Sum totals and return `PlanResult`.
///
/// `bytes_per_token` is the average bytes per token for the model in
/// use (a deterministic approximation). `price_per_1k` is the dollar
/// cost per thousand tokens; negatives are treated as zero.
pub fn plan(
  input : PlanInput,
  bytes_per_token : Double,
  price_per_1k : Double,
) -> PlanResult {
  plan_with_selection(input, bytes_per_token, price_per_1k, None)
}

///|
/// ADR-023: expand an accepted editorial plan against the current snapshot,
/// budget and deterministic planner rules. The plan can only select among
/// candidate package units; scope/depth/role/thin gates, documentation-signal
/// pages, thick-package splitting, shrinking and the other-modules index stay
/// system-owned and deterministic.
pub fn plan_with_editorial(
  input : PlanInput,
  bytes_per_token : Double,
  price_per_1k : Double,
  editorial : EditorialPlan,
) -> PlanResult {
  plan_with_selection(input, bytes_per_token, price_per_1k, Some(editorial))
}

///|
/// Shared planner implementation: `None` selection is the historical
/// deterministic plan; `Some` applies the editorial selection to eligible
/// product packages.
fn plan_with_selection(
  input : PlanInput,
  bytes_per_token : Double,
  price_per_1k : Double,
  editorial : EditorialPlan?,
) -> PlanResult {
  let graph = input.graph()
  let snapshot = input.snapshot()
  let budget = input.budget()

  // Guard: nothing to plan.
  if graph.node_count() == 0 {
    return PlanResult::{
      outcome: Full,
      pages: [],
      included_count: 0,
      total_tokens: 0,
      total_cost_cents: 0,
      token_or_cost_capped: false,
    }
  }
  if snapshot.entry_count() == 0 {
    return PlanResult::{
      outcome: Full,
      pages: [],
      included_count: 0,
      total_tokens: 0,
      total_cost_cents: 0,
      token_or_cost_capped: false,
    }
  }

  // Step 2: scope application.
  let scope_result = apply_scope(graph, input.scope())
  let in_scope = scope_result.included()
  let out_of_scope = scope_result.excluded()

  // Step 3: seeds + depths.
  let arch = architecture_roots(graph)
  let entries = entry_roots(graph)
  // Seeds = arch ∪ entries (dedup; preserve order).
  let seeds : Array[@graph.PackagePath] = []
  for a in arch {
    let mut dup = false
    for s in seeds {
      if s == a {
        dup = true
      }
    }
    if !dup {
      seeds.push(a)
    }
  }
  for e in entries {
    let mut dup = false
    for s in seeds {
      if s == e {
        dup = true
      }
    }
    if !dup {
      seeds.push(e)
    }
  }
  let depths = compute_depths(graph, seeds)
  let max_deep = input.max_deep_packages()
  let thin_max_files = effective_thin_max_files(input.thin_max_files())
  let thin_max_bytes = effective_thin_max_bytes(input.thin_max_bytes())

  // Sanitise negatives.
  let bpt = if bytes_per_token < 0.0 { 0.0 } else { bytes_per_token }
  let prc = if price_per_1k < 0.0 { 0.0 } else { price_per_1k }
  let score_ctx = scope_score_context(snapshot, graph, input.churn_counts)

  // Step 4+5: build every candidate PagePlan.
  let all_plan : Array[PagePlan] = []
  let plan_depth : Array[Int32] = []

  for root in in_scope {
    let kind = classify_node(graph, root, arch, entries, depths)
    let idx = match node_index(graph, root) {
      Some(i) => i
      None => -1
    }
    let d = if idx >= 0 && idx < depths.length() {
      depths[idx]
    } else {
      graph.node_count()
    }
    let tok = estimate_bounded_page_tokens(
      bytes_in_root(snapshot, root),
      kind,
      bpt,
    )
    let cost = estimate_cost_cents(tok, prc)
    let role = @graph.classify_package_role(root.to_string())
    let manifest_backed = match graph.find_node(root) {
      Some(node) =>
        match node.kind() {
          @graph.PackageKind::Manifest => true
          _ => false
        }
      None => false
    }
    if !(role is @graph.Product) && manifest_backed {
      all_plan.push(
        build_page_plan(
          snapshot,
          graph,
          root,
          kind,
          tok,
          cost,
          false,
          include_reason_for(kind),
          Some(
            "package role " +
            role.label() +
            " does not produce module pages (L1-7)",
          ),
          false,
          score_ctx,
          prc,
        ),
      )
    } else if max_deep > 0 && package_path_depth(root) > max_deep {
      all_plan.push(
        build_page_plan(
          snapshot,
          graph,
          root,
          kind,
          tok,
          cost,
          false,
          include_reason_for(kind),
          Some(
            "package depth exceeds monorepo.max_deep_packages=" +
            max_deep.to_string(),
          ),
          false,
          score_ctx,
          prc,
        ),
      )
    } else {
      let thin = is_thin_package(
        snapshot, graph, root, kind, thin_max_files, thin_max_bytes,
      )
      let root_str = root.to_string()
      let editorial_eligible = !thin &&
        root_str.length() > 0 &&
        role is @graph.Product &&
        manifest_backed
      let (included, exclude_reason) = if thin {
        (false, Some("thin package merged into parent page"))
      } else if !editorial_eligible {
        (true, None)
      } else {
        match editorial {
          None => (true, None)
          Some(plan) =>
            match plan.action_for(editorial_unit_id(root_str)) {
              Some(Include) => (true, None)
              Some(MergeInto(target)) =>
                (false, Some("editorial plan: merged into " + target))
              _ =>
                (
                  false,
                  Some("editorial plan: omitted (kept in other-modules index)"),
                )
            }
        }
      }
      all_plan.push(
        build_page_plan(
          snapshot,
          graph,
          root,
          kind,
          tok,
          cost,
          included,
          include_reason_for(kind),
          exclude_reason,
          thin,
          score_ctx,
          prc,
        ),
      )
    }
    plan_depth.push(d)
  }

  for root in out_of_scope {
    let kind = classify_node(graph, root, arch, entries, depths)
    let idx = match node_index(graph, root) {
      Some(i) => i
      None => -1
    }
    let d = if idx >= 0 && idx < depths.length() {
      depths[idx]
    } else {
      graph.node_count()
    }
    let tok = estimate_bounded_page_tokens(
      bytes_in_root(snapshot, root),
      kind,
      bpt,
    )
    let cost = estimate_cost_cents(tok, prc)
    all_plan.push(
      build_page_plan(
        snapshot,
        graph,
        root,
        kind,
        tok,
        cost,
        false,
        include_reason_for(kind),
        Some("excluded by scope policy"),
        false,
        score_ctx,
        prc,
      ),
    )
    plan_depth.push(d)
  }

  // Step 5b: documentation-signal pages (ADR-012 §E). They are appended after
  // every package page so page ids stay unique; their priority (6-12) makes
  // the budget shrink drop them before any package page.
  let existing_roots : Array[String] = []
  for page in all_plan {
    existing_roots.push(page.package_root().to_string())
  }
  for
    signal_page in document_signal_pages(
      snapshot, graph, existing_roots, bpt, prc, score_ctx,
    ) {
    plan_depth.push(0)
    all_plan.push(signal_page)
  }

  // Step 5c: thick-package split child pages (ADR-013). Every base page
  // (in-scope, out-of-scope and documentation-signal) is planned before this
  // step so the uniquifying allocator sees every page identity/section path
  // that already exists; split children are appended after their parent's
  // position with the parent's depth.
  let taken : Array[String] = []
  for page in all_plan {
    taken.push(page.page_identity())
    taken.push(page.section_path())
    taken.push(page.dag_node_key())
  }
  let extra_pages : Array[PagePlan] = []
  let extra_depths : Array[Int32] = []
  let mut base_index = 0
  while base_index < all_plan.length() {
    let page = all_plan[base_index]
    if page_is_splittable(graph, page) {
      for child in thick_split_children(snapshot, page, taken, bpt, prc) {
        extra_pages.push(child)
        extra_depths.push(plan_depth[base_index])
      }
    }
    base_index = base_index + 1
  }
  for i in 0..<extra_pages.length() {
    all_plan.push(extra_pages[i])
    plan_depth.push(extra_depths[i])
  }

  // Step 6: stably sort by priority, depth and path string.
  let (sorted_pages, sorted_depths) = sort_pages_with_depths(
    all_plan, plan_depth,
  )

  // Step 7: monotonic shrink against budget.
  let (first_shrunk, first_reason, first_tc_capped) = shrink_detailed(
    sorted_pages, sorted_depths, budget,
  )
  // Step 7a: ADR-015 other-modules index page. When shrinking/scope/depth
  // excluded recognised product packages, add exactly one synthetic Index
  // page (priority 0, immune to shrink) and re-shrink so it fits the budget
  // without displacing Architecture/Entry pages. If the page cap cannot fit
  // even the immune pages plus the index, the page is omitted explicitly
  // (scope_contraction_warnings reports the omission).
  let (shrunk_raw, shrink_reason, shrink_tc_capped) = match
    attach_other_modules_index(
      first_shrunk, first_reason, sorted_pages, sorted_depths, budget, prc,
    ) {
    Some(value) => value
    None => (first_shrunk, first_reason, first_tc_capped)
  }
  // Step 7b: populate the documentation tree (L1-3/L1-4): parent/children
  // links over included pages, path-style tree ids and deterministic order.
  let shrunk = attach_tree_links(shrunk_raw)

  // Step 8: sum totals.
  let mut total_tokens : Int64 = 0
  let mut total_cost : Int64 = 0
  let mut included : Int32 = 0
  for p in shrunk {
    if p.included() {
      total_tokens = total_tokens + p.token_estimate()
      total_cost = total_cost + p.cost_estimate_cents()
      included = included + 1
    }
  }

  let outcome = match shrink_reason {
    None => Full
    Some(r) => Partial(r)
  }

  PlanResult::{
    outcome,
    pages: shrunk,
    included_count: included,
    total_tokens,
    total_cost_cents: total_cost,
    token_or_cost_capped: first_tc_capped || shrink_tc_capped,
  }
}

///|
/// Count eligible files and bytes directly scoped to a package root.
fn package_file_stats(
  snapshot : @model.Snapshot,
  root : @graph.PackagePath,
) -> (Int32, Int64) {
  let root_str = root.to_string()
  let mut files : Int32 = 0
  let mut bytes : Int64 = 0
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    let p = entry.path().to_string()
    let under = if root_str.length() == 0 {
      true
    } else {
      p == root_str || p.has_prefix(root_str + "/")
    }
    if under {
      files = files + 1
      bytes = bytes + entry.size().to_int64()
    }
  }
  (files, bytes)
}

///|
/// L1-8 thin-package rule: a non-root manifest package with at most one
/// eligible file and at most 4 KiB of content is merged into its parent page
/// instead of getting a dedicated page. Degraded directory-fallback packages
/// and architecture/entry packages are never treated as thin.
fn is_thin_package(
  snapshot : @model.Snapshot,
  graph : @graph.PackageGraph,
  root : @graph.PackagePath,
  kind : PageKind,
  thin_max_files : Int32,
  thin_max_bytes : Int64,
) -> Bool {
  if root.is_root() {
    return false
  }
  match kind {
    Architecture | Entry => return false
    _ => ()
  }
  match graph.find_node(root) {
    None => return false
    Some(node) =>
      match node.kind() {
        @graph.PackageKind::Manifest => ()
        _ => return false
      }
  }
  let (files, bytes) = package_file_stats(snapshot, root)
  files <= thin_max_files && bytes <= thin_max_bytes
}

///|
/// Effective thin-package max files: `0` uses the default `1`; positives are
/// clamped to the documented upper bound `8` (ADR-013).
fn effective_thin_max_files(raw : Int32) -> Int32 {
  if raw <= 0 {
    1
  } else if raw > 8 {
    8
  } else {
    raw
  }
}

///|
/// Effective thin-package max bytes: `0` uses the default `4096`; values are
/// clamped to the documented bounds `[4096, 65536]` (ADR-013).
fn effective_thin_max_bytes(raw : Int64) -> Int64 {
  if raw <= 0L {
    4096L
  } else if raw < 4096L {
    4096L
  } else if raw > 65_536L {
    65_536L
  } else {
    raw
  }
}

///|
/// Construct a structured PagePlan for a package: documentation kind,
/// hierarchy parent/section path and thin-package flag (L1-3/L1-4/L1-8).
fn build_page_plan(
  snapshot : @model.Snapshot,
  graph : @graph.PackageGraph,
  root : @graph.PackagePath,
  kind : PageKind,
  tok : Int64,
  cost : Int64,
  included : Bool,
  include_reason : String,
  exclude_reason : String?,
  thin : Bool,
  score_ctx : ScopeScoreContext,
  price_per_1k : Double,
) -> PagePlan {
  let root_str = root.to_string()
  let (doc_kind, section_path) = package_doc_placement(root_str, kind, graph)
  let parent_id = if root_str.length() == 0 { None } else { Some("overview") }
  PagePlan::{
    package_root: root,
    page_kind: kind,
    priority: kind.priority_rank(),
    token_estimate: tok,
    cost_estimate_cents: cost,
    cost_estimate_micros: estimate_cost_micros(tok, price_per_1k),
    included,
    include_reason,
    exclude_reason,
    doc_kind,
    parent_id,
    children: [],
    section_path,
    thin,
    role: @graph.classify_package_role(root_str),
    split_segment: None,
    synthetic_index: false,
    scope_score_bps: scope_score_bps_of(score_ctx, snapshot, graph, root),
  }
}

///|
/// Stable outward tree page id for one plan page (L1-4 path-style slug):
/// root `overview`, architecture pages `architecture/<root>`, module pages
/// `modules/<root>`.
fn tree_id_of(page : PagePlan) -> String {
  page.section_path()
}

///|
/// Whether an included page is a candidate ancestor for `root` by package
/// path prefix (longest prefix wins, root page excluded from prefix match).
fn ancestor_tree_id(
  pages : Array[PagePlan],
  root : String,
  architecture_id : String?,
  overview_id : String?,
) -> String? {
  let mut best_root = ""
  let mut best_id : String? = None
  for candidate in pages {
    if !candidate.included() ||
      candidate.is_split_child() ||
      candidate.is_other_modules_index() {
      continue
    }
    let cand_root = candidate.package_root().to_string()
    if cand_root.length() == 0 || cand_root == root {
      continue
    }
    if root.has_prefix(cand_root + "/") &&
      cand_root.length() > best_root.length() {
      best_root = cand_root
      best_id = Some(tree_id_of(candidate))
    }
  }
  match best_id {
    Some(id) => Some(id)
    None =>
      match architecture_id {
        Some(id) => Some(id)
        None => overview_id
      }
  }
}

///|
/// Copy one PagePlan with tree links populated, preserving every other field.
fn page_with_tree(
  page : PagePlan,
  parent_id : String?,
  children : Array[String],
) -> PagePlan {
  PagePlan::{
    package_root: page.package_root,
    page_kind: page.page_kind,
    priority: page.priority,
    token_estimate: page.token_estimate,
    cost_estimate_cents: page.cost_estimate_cents,
    cost_estimate_micros: page.cost_estimate_micros,
    included: page.included,
    include_reason: page.include_reason,
    exclude_reason: page.exclude_reason,
    doc_kind: page.doc_kind,
    parent_id,
    children,
    section_path: page.section_path,
    thin: page.thin,
    role: page.role,
    split_segment: page.split_segment,
    synthetic_index: page.synthetic_index,
    scope_score_bps: page.scope_score_bps,
  }
}

///|
/// Build deterministic parent/children links over the planned pages. Included
/// pages form the tree; excluded pages keep their position but carry no
/// parent/child links beyond their own structural `section_path`.
fn attach_tree_links(pages : Array[PagePlan]) -> Array[PagePlan] {
  let mut overview_id : String? = None
  let mut architecture_id : String? = None
  for page in pages {
    if !page.included() {
      continue
    }
    match page.doc_kind() {
      @document.DocKind::Overview =>
        if overview_id == None {
          overview_id = Some(tree_id_of(page))
        }
      @document.DocKind::Architecture =>
        if architecture_id == None {
          architecture_id = Some(tree_id_of(page))
        }
      _ => ()
    }
  }
  let parents : Array[String?] = []
  let children : Array[Array[String]] = []
  let mut i = 0
  while i < pages.length() {
    let page = pages[i]
    if !page.included() {
      parents.push(None)
    } else if page.is_split_child() {
      // A split child hangs directly below its package page's tree id.
      let parent_identity = match page.split_parent_id() {
        Some(id) => id
        None => ""
      }
      let mut found : String? = None
      for candidate in pages {
        if candidate.included() &&
          !candidate.is_split_child() &&
          candidate.page_identity() == parent_identity {
          found = Some(tree_id_of(candidate))
        }
      }
      parents.push(found)
    } else if page.package_root().is_root() {
      parents.push(None)
    } else {
      let parent = ancestor_tree_id(
        pages,
        page.package_root().to_string(),
        architecture_id,
        overview_id,
      )
      let norm = match parent {
        Some(id) => if id == tree_id_of(page) { overview_id } else { Some(id) }
        None => None
      }
      parents.push(norm)
    }
    children.push([])
    i = i + 1
  }
  // Second pass: append child ids to their parent in deterministic tree-id
  // order (sort by tree id string before appending).
  let child_ids : Array[String] = []
  let mut idx = 0
  while idx < pages.length() {
    if pages[idx].included() {
      child_ids.push(tree_id_of(pages[idx]))
    }
    idx = idx + 1
  }
  child_ids.sort()
  for child_id in child_ids {
    let mut pi = 0
    while pi < pages.length() {
      if pages[pi].included() && tree_id_of(pages[pi]) == child_id {
        match parents[pi] {
          Some(parent) => {
            let mut pidx = 0
            while pidx < pages.length() {
              if pages[pidx].included() && tree_id_of(pages[pidx]) == parent {
                children[pidx].push(child_id)
              }
              pidx = pidx + 1
            }
          }
          None => ()
        }
      }
      pi = pi + 1
    }
  }
  let out : Array[PagePlan] = []
  let mut k = 0
  while k < pages.length() {
    out.push(page_with_tree(pages[k], parents[k], children[k]))
    k = k + 1
  }
  out
}

///|
/// Deterministically order plan pages with their BFS depths: priority
/// ascending, depth ascending, package root ascending, then section path
/// ascending (split parent/children share a package root).
fn sort_pages_with_depths(
  pages : Array[PagePlan],
  depths : Array[Int32],
) -> (Array[PagePlan], Array[Int32]) {
  let n = pages.length()
  let order : Array[Int32] = []
  let mut m : Int32 = 0
  while m < n {
    order.push(m)
    m = m + 1
  }
  order.sort_by(fn(a_idx : Int32, b_idx : Int32) -> Int32 {
    let pa = pages[a_idx]
    let pb = pages[b_idx]
    let da = if a_idx < depths.length() { depths[a_idx] } else { 0 }
    let db = if b_idx < depths.length() { depths[b_idx] } else { 0 }
    if pa.priority() < pb.priority() {
      return -1
    }
    if pa.priority() > pb.priority() {
      return 1
    }
    if da < db {
      return -1
    }
    if da > db {
      return 1
    }
    let sa = pa.package_root().to_string()
    let sb = pb.package_root().to_string()
    if sa < sb {
      return -1
    }
    if sa > sb {
      return 1
    }
    pa.section_path().lexical_compare(pb.section_path())
  })
  let sorted_pages : Array[PagePlan] = []
  let sorted_depths : Array[Int32] = []
  for idx in order {
    sorted_pages.push(pages[idx])
    sorted_depths.push(if idx < depths.length() { depths[idx] } else { 0 })
  }
  (sorted_pages, sorted_depths)
}

///|
/// Attach the synthetic other-modules index page after the first shrink and
/// re-shrink so the new page fits the budget (ADR-015). Returns `None` when no
/// recognised product package was excluded, or when the page cap cannot fit
/// the index page next to the immune (Architecture/Entry) pages.
fn attach_other_modules_index(
  first_shrunk : Array[PagePlan],
  first_reason : String?,
  base_pages : Array[PagePlan],
  base_depths : Array[Int32],
  budget : BudgetLimit,
  price_per_1k : Double,
) -> (Array[PagePlan], String?, Bool)? {
  let listed = excluded_product_roots_in_pages(first_shrunk)
  if listed.length() == 0 {
    return None
  }
  let mut immune_count : Int32 = 0
  for page in first_shrunk {
    if page.included() && page.priority() <= 2 {
      immune_count = immune_count + 1
    }
  }
  if budget.max_pages() > 0 && immune_count + 1 > budget.max_pages() {
    return None
  }
  let synthetic = match
    build_other_modules_index_page(base_pages, listed, price_per_1k) {
    Some(page) => page
    None => return None
  }
  let combined_pages = base_pages.copy()
  combined_pages.push(synthetic)
  let combined_depths = base_depths.copy()
  combined_depths.push(0)
  let (sorted_pages, sorted_depths) = sort_pages_with_depths(
    combined_pages, combined_depths,
  )
  let (second_shrunk, second_reason, second_tc_capped) = shrink_detailed(
    sorted_pages, sorted_depths, budget,
  )
  let listed_final = excluded_product_roots_in_pages(second_shrunk)
  let with_reason = with_other_modules_include_reason(
    second_shrunk, listed_final,
  )
  let _ = first_reason
  Some((with_reason, second_reason, second_tc_capped))
}

///|
/// Path-segment depth of a package root (`""` -> 0, `a/b` -> 2).
fn package_path_depth(root : @graph.PackagePath) -> Int32 {
  let text = root.to_string()
  if text.length() == 0 {
    return 0
  }
  text.split("/").count()
}
