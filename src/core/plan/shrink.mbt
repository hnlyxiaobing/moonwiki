///|
#derive(Eq, Debug)
enum BudgetExceeded {
  Tokens
  Cost
  Pages
}

///|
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
fn compare_for_shrink(
  pa : PagePlan,
  da : Int32,
  pb : PagePlan,
  db : Int32,
) -> Int32 {
  let ka = pa.priority()
  let kb = pb.priority()
  if ka > kb {
    return -1
  }
  if ka < kb {
    return 1
  }
  let sa_score = pa.scope_score_bps()
  let sb_score = pb.scope_score_bps()
  if sa_score < sb_score {
    return -1
  }
  if sa_score > sb_score {
    return 1
  }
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
pub fn shrink(
  pages : Array[PagePlan],
  depths : Array[Int32],
  budget : BudgetLimit,
) -> (Array[PagePlan], String?) {
  let (result, reason, _) = shrink_detailed(pages, depths, budget)
  (result, reason)
}

///|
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
  let shrinkable : Array[Int32] = []
  let mut i : Int32 = 0
  while i < pages.length() {
    let p = pages[i]
    if p.priority() > 2 && p.included() {
      shrinkable.push(i)
    }
    i = i + 1
  }
  if shrinkable.length() == 0 {
    let reason = match exceeded {
      Some(Tokens) => "entry + architecture pages exceed token budget"
      Some(Cost) => "entry + architecture pages exceed cost budget"
      Some(Pages) => "entry + architecture pages exceed page-count budget"
      None => ""
    }
    return (pages, Some(reason), token_or_cost_capped)
  }
  shrinkable.sort_by(fn(a : Int32, b : Int32) -> Int32 {
    let pa = pages[a]
    let pb = pages[b]
    let da = if a < depths.length() { depths[a] } else { 0 }
    let db = if b < depths.length() { depths[b] } else { 0 }
    compare_for_shrink(pa, da, pb, db)
  })
  let removed : Array[Bool] = []
  let mut j : Int32 = 0
  while j < pages.length() {
    removed.push(false)
    j = j + 1
  }
  let mut reason_text : String? = None
  for idx in shrinkable {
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
        synthetic_structure: src.synthetic_structure,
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
