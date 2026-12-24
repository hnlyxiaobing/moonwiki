///|
/// Monotonic shrinking: starting from a full set of in-scope pages,
/// remove pages with priority > 2 (largest rank number first: split children
/// 13, signal pages 6..=12, package pages 5/4/3), breaking ties by lower
/// `scope_score_bps`, then deepest depth, then reverse package/section path,
/// until every hard budget cap is satisfied (cost compared in micro-USD).
///
/// Pages with priority <= 2 (Architecture, Entry, synthetic other-modules
/// index) are **never** removed. If even those
/// two exceed the combined budget the planner returns a `Partial`
/// outcome with an explanation.

///|
/// Which hard budget dimension is currently violated.
#derive(Eq, Debug)
enum BudgetExceeded {
  Tokens
  Cost
  Pages
}

///|
/// Cost budget cap expressed in micro-USD (`0` = unlimited). Caps that would
/// overflow micro-USD `Int64` are clamped to `Int64` max (effectively infinite).
fn budget_cost_cap_micros(max_cost_cents : Int64) -> Int64 {
  if max_cost_cents <= 0L {
    0L
  } else if max_cost_cents > 922_337_203_685_477L {
    9_223_372_036_854_775_807L
  } else {
    max_cost_cents * 10_000L
  }
}

///|
/// Whether the currently-included pages violate any hard budget cap.
/// Only budget dimensions that are active (non-zero) are checked. Cost is
/// compared in micro-USD (`total_cost_micros` vs `max_cost_cents * 10_000`)
/// so planner pages do not accumulate per-page cent rounding error (ADR-052).
fn budget_violated(
  total_tokens : Int64,
  total_cost_micros : Int64,
  count : Int32,
  budget : BudgetLimit,
) -> BudgetExceeded? {
  if budget.max_tokens() > 0 && total_tokens > budget.max_tokens() {
    return Some(Tokens)
  }
  let cap_micros = budget_cost_cap_micros(budget.max_cost_cents())
  if cap_micros > 0L && total_cost_micros > cap_micros {
    return Some(Cost)
  }
  if budget.max_pages() > 0 && count > budget.max_pages() {
    return Some(Pages)
  }
  None
}

///|
/// Total tokens / cost / count summed over pages whose `included` flag
/// is currently `true`.
fn included_totals(pages : Array[PagePlan]) -> (Int64, Int64, Int32) {
  let mut tok : Int64 = 0
  let mut cost : Int64 = 0
  let mut cnt : Int32 = 0
  for p in pages {
    if p.included() {
      tok = tok + p.token_estimate()
      cost = cost + p.cost_estimate_micros()
      cnt = cnt + 1
    }
  }
  (tok, cost, cnt)
}

///|
/// Compare two candidate pages for shrinking order: highest priority rank
/// number first (least important removed first), then lower six-factor
/// `scope_score_bps` first, then deepest depth first, then reverse path string.
/// Returns negative if `pa` should be removed before `pb`. Pages built via
/// `PagePlan::make` default `scope_score_bps` to 0 so legacy shrink ordering
/// for direct `shrink` callers is unchanged (ADR-052).
fn compare_for_shrink(
  pa : PagePlan,
  da : Int32,
  pb : PagePlan,
  db : Int32,
) -> Int32 {
  let ka = pa.priority()
  let kb = pb.priority()
  // Higher rank = lower priority, removed first.
  if ka > kb {
    return -1
  }
  if ka < kb {
    return 1
  }
  // Same priority rank: lower six-factor score removed first.
  let sa_score = pa.scope_score_bps()
  let sb_score = pb.scope_score_bps()
  if sa_score < sb_score {
    return -1
  }
  if sa_score > sb_score {
    return 1
  }
  // Same score: deeper pages removed first.
  if da > db {
    return -1
  }
  if da < db {
    return 1
  }
  let sa = pa.package_root().to_string()
  let sb = pb.package_root().to_string()
  if sa > sb {
    return -1
  }
  if sa < sb {
    return 1
  }
  // Split parent and children share a package root: order deterministically by
  // section path (reverse, matching the reverse-path tie rule above).
  pb.section_path().lexical_compare(pa.section_path())
}

///|
fn is_token_or_cost_exceeded(exceeded : BudgetExceeded?) -> Bool {
  match exceeded {
    Some(Tokens) | Some(Cost) => true
    _ => false
  }
}

///|
/// Given the full set of candidate pages in deterministic order plus
/// the BFS depth for each, remove pages monotonically until all active
/// budget caps are satisfied.
///
/// Architecture and Entry pages are held immune from removal. The
/// function returns the shrunk page set and a `Partial` reason string
/// if any pages were removed (or if even the immune set exceeds
/// budget).
pub fn shrink(
  pages : Array[PagePlan],
  depths : Array[Int32],
  budget : BudgetLimit,
) -> (Array[PagePlan], String?) {
  let (result, reason, _) = shrink_detailed(pages, depths, budget)
  (result, reason)
}

///|
/// Like `shrink`, also reporting whether a token or cost budget cap was
/// violated at any point (including immune-set overflow), as distinct from
/// a page-count-only budget contraction. Never derived from reason strings.
fn shrink_detailed(
  pages : Array[PagePlan],
  depths : Array[Int32],
  budget : BudgetLimit,
) -> (Array[PagePlan], String?, Bool) {
  let (t0, c0, n0) = included_totals(pages)
  let exceeded = budget_violated(t0, c0, n0, budget)
  if exceeded == None {
    return (pages, None, false)
  }
  let mut token_or_cost_capped = is_token_or_cost_exceeded(exceeded)
  // Collect shrinkable indices: must be both low-priority AND currently
  // included. Scope-excluded pages never enter this set — shrinking
  // operates only on pages that made it past scope filtering.
  let shrinkable : Array[Int32] = []
  let mut i : Int32 = 0
  while i < pages.length() {
    let p = pages[i]
    if p.priority() > 2 && p.included() {
      shrinkable.push(i)
    }
    i = i + 1
  }
  // If nothing shrinkable, the immune set itself is over budget.
  if shrinkable.length() == 0 {
    let reason = match exceeded {
      Some(Tokens) => "entry + architecture pages exceed token budget"
      Some(Cost) => "entry + architecture pages exceed cost budget"
      Some(Pages) => "entry + architecture pages exceed page-count budget"
      None => ""
    }
    return (pages, Some(reason), token_or_cost_capped)
  }
  // Sort shrinkable indices by removal order.
  shrinkable.sort_by(fn(a : Int32, b : Int32) -> Int32 {
    let pa = pages[a]
    let pb = pages[b]
    let da = if a < depths.length() { depths[a] } else { 0 }
    let db = if b < depths.length() { depths[b] } else { 0 }
    compare_for_shrink(pa, da, pb, db)
  })
  // Mark pages for removal and rebuild the array with reasons.
  let removed : Array[Bool] = []
  let mut j : Int32 = 0
  while j < pages.length() {
    removed.push(false)
    j = j + 1
  }
  let mut reason_text : String? = None
  for idx in shrinkable {
    // Re-check budget after each potential removal.
    let (tt, tc, tn) = totals_with_flags(pages, removed)
    match budget_violated(tt, tc, tn, budget) {
      None => break
      Some(kind) => {
        removed[idx] = true
        if is_token_or_cost_exceeded(Some(kind)) {
          token_or_cost_capped = true
        }
        match kind {
          Tokens =>
            reason_text = Some(
              "token budget exceeded; removed low-priority pages",
            )
          Cost =>
            reason_text = Some(
              "cost budget exceeded; removed low-priority pages",
            )
          Pages =>
            reason_text = Some(
              "page-count budget exceeded; removed low-priority pages",
            )
        }
      }
    }
  }
  // Build result array with exclude reasons.
  let result : Array[PagePlan] = []
  let mut k : Int32 = 0
  while k < pages.length() {
    let src = pages[k]
    if removed[k] {
      result.push(PagePlan::{
        package_root: src.package_root(),
        page_kind: src.page_kind(),
        priority: src.priority(),
        token_estimate: src.token_estimate(),
        cost_estimate_cents: src.cost_estimate_cents(),
        cost_estimate_micros: src.cost_estimate_micros(),
        included: false,
        include_reason: src.include_reason(),
        exclude_reason: reason_text,
        doc_kind: src.doc_kind(),
        parent_id: src.parent_id(),
        children: src.children().to_owned(),
        section_path: src.section_path(),
        thin: src.thin(),
        role: src.role(),
        split_segment: src.split_segment,
        synthetic_index: src.synthetic_index,
        scope_score_bps: src.scope_score_bps(),
      })
    } else {
      result.push(src)
    }
    k = k + 1
  }
  (result, reason_text, token_or_cost_capped)
}

///|
/// Totals calculated from `pages` with entries marked removed by the
/// boolean flag excluded from the sum.
fn totals_with_flags(
  pages : Array[PagePlan],
  removed : Array[Bool],
) -> (Int64, Int64, Int32) {
  let mut tok : Int64 = 0
  let mut cost : Int64 = 0
  let mut cnt : Int32 = 0
  let n = pages.length()
  let mut j : Int32 = 0
  while j < n {
    if !removed[j] && pages[j].included() {
      tok = tok + pages[j].token_estimate()
      cost = cost + pages[j].cost_estimate_micros()
      cnt = cnt + 1
    }
    j = j + 1
  }
  (tok, cost, cnt)
}
