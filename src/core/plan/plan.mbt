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
    }
  }
  if snapshot.entry_count() == 0 {
    return PlanResult::{
      outcome: Full,
      pages: [],
      included_count: 0,
      total_tokens: 0,
      total_cost_cents: 0,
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

  // Sanitise negatives.
  let bpt = if bytes_per_token < 0.0 { 0.0 } else { bytes_per_token }
  let prc = if price_per_1k < 0.0 { 0.0 } else { price_per_1k }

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
    let tok = estimate_tokens(snapshot, root, kind, bpt)
    let cost = estimate_cost_cents(tok, prc)
    all_plan.push(PagePlan::{
      package_root: root,
      page_kind: kind,
      priority: kind.priority_rank(),
      token_estimate: tok,
      cost_estimate_cents: cost,
      included: true,
      include_reason: include_reason_for(kind),
      exclude_reason: None,
    })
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
    let tok = estimate_tokens(snapshot, root, kind, bpt)
    let cost = estimate_cost_cents(tok, prc)
    all_plan.push(PagePlan::{
      package_root: root,
      page_kind: kind,
      priority: kind.priority_rank(),
      token_estimate: tok,
      cost_estimate_cents: cost,
      included: false,
      include_reason: include_reason_for(kind),
      exclude_reason: Some("excluded by scope policy"),
    })
    plan_depth.push(d)
  }

  // Step 6: stably sort by priority, depth and path string.
  let n = all_plan.length()
  let order : Array[Int32] = []
  let mut m : Int32 = 0
  while m < n {
    order.push(m)
    m = m + 1
  }
  order.sort_by(fn(a_idx : Int32, b_idx : Int32) -> Int32 {
    let pa = all_plan[a_idx]
    let pb = all_plan[b_idx]
    let da = plan_depth[a_idx]
    let db = plan_depth[b_idx]
    // Priority ascending.
    if pa.priority() < pb.priority() {
      return -1
    }
    if pa.priority() > pb.priority() {
      return 1
    }
    // Depth ascending.
    if da < db {
      return -1
    }
    if da > db {
      return 1
    }
    // Path ascending.
    let sa = pa.package_root().to_string()
    let sb = pb.package_root().to_string()
    if sa < sb {
      return -1
    }
    if sa > sb {
      return 1
    }
    0
  })
  let sorted_pages : Array[PagePlan] = []
  let sorted_depths : Array[Int32] = []
  for idx in order {
    sorted_pages.push(all_plan[idx])
    sorted_depths.push(plan_depth[idx])
  }

  // Step 7: monotonic shrink against budget.
  let (shrunk, shrink_reason) = shrink(sorted_pages, sorted_depths, budget)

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
  }
}
