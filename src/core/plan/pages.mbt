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
