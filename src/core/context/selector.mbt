// Evidence selector for core:context@v1.
//
// Picks top-K chunk evidence by RRF score, always includes every PageIR item
// and coverage observation, and sorts the final selection by score descending
// with evidence_id ascending as a tie-breaker. When the combined selection
// exceeds the single-page token budget, items are truncated lowest-score first
// -- again preserving stable ordering.

///|
/// Default top-K chunk count used by `select` when the caller does not
/// specify one. Chosen to be reasonably wide without overwhelming small
/// models.
pub const DEFAULT_TOP_K : Int32 = 10

///|
/// Default single-page character budget used as a proxy for tokens when the
/// caller does not specify a finer budget. This is a deliberate proxy -- the
/// real tokenizer lives outside core.
pub const DEFAULT_PAGE_CHAR_BUDGET : Int32 = 8000

///|
/// Selection policy injected by the caller.
///
/// `top_k` caps the number of ranked chunk items; non-positive values are
/// clamped to `DEFAULT_TOP_K`. `max_chars` is the single-page character budget
/// (a conservative proxy for tokens); non-positive values are clamped to
/// `DEFAULT_PAGE_CHAR_BUDGET`.
#derive(Eq, Debug)
pub struct SelectorPolicy {
  top_k : Int32
  max_chars : Int32
}

///|
/// Build a selector policy, applying defaults for non-positive fields.
pub fn SelectorPolicy::make(top_k : Int32, max_chars : Int32) -> SelectorPolicy {
  let effective_k = if top_k <= 0 { DEFAULT_TOP_K } else { top_k }
  let effective_chars = if max_chars <= 0 {
    DEFAULT_PAGE_CHAR_BUDGET
  } else {
    max_chars
  }
  SelectorPolicy::{ top_k: effective_k, max_chars: effective_chars, }
}

///|
/// The default selector policy (`top_k = DEFAULT_TOP_K`,
/// `max_chars = DEFAULT_PAGE_CHAR_BUDGET`).
pub fn SelectorPolicy::default() -> SelectorPolicy {
  SelectorPolicy::make(0, 0)
}

///|
/// The effective top-K cap.
pub fn SelectorPolicy::top_k(self : SelectorPolicy) -> Int32 {
  self.top_k
}

///|
/// The effective per-page character budget.
pub fn SelectorPolicy::max_chars(self : SelectorPolicy) -> Int32 {
  self.max_chars
}

// ---------------------------------------------------------------------------

///|
/// Select evidence items from the table according to the caller-injected
/// policy.
///
/// Selection rules:
/// 1. All items are filtered through the whitelist first; non-whitelisted
///    items are silently dropped.
/// 2. Whitelisted chunk items are sorted by RRF score descending (tie-break
///    by evidence_id ascending) and truncated to `top_k`.
/// 3. Every non-chunk item (PageIR, Coverage) is always included.
/// 4. The combined selection is sorted by score descending with evidence_id
///    ascending as tie-breaker, so equal inputs always yield equal output.
/// 5. When the combined text exceeds `max_chars`, items are dropped
///    lowest-score first until the budget fits; the order of retained
///    items stays stable.
///
/// The caller-supplied table is never mutated.
pub fn select(
  table : EvidenceTable,
  whitelist : EvidenceWhitelist,
  policy : SelectorPolicy,
) -> Result[Array[EvidenceItem], ContextError] {
  // Whitelist filter -- reject outright if evidence is missing.
  let (accepted, rejected) = table.filter_by_whitelist(whitelist)
  if rejected.length() > 0 {
    return Err(EvidenceNotWhitelisted(rejected[0]))
  }

  // Split into chunk vs non-chunk
  let chunks : Array[EvidenceItem] = []
  let others : Array[EvidenceItem] = []
  for item in accepted {
    match item.kind {
      Chunk => chunks.push(item)
      _ => others.push(item)
    }
  }

  // Sort chunks by RRF score desc, tie-break evidence_id asc; then truncate.
  chunks.sort_by(fn(a, b) {
    if a.rrf_score > b.rrf_score {
      -1
    } else if a.rrf_score < b.rrf_score {
      1
    } else {
      a.evidence_id.lexical_compare(b.evidence_id)
    }
  })
  let selected_chunks : Array[EvidenceItem] = []
  let limit = policy.top_k
  let count = if chunks.length() < limit { chunks.length() } else { limit }
  let mut i = 0
  while i < count {
    selected_chunks.push(chunks[i])
    i = i + 1
  }

  // Combine chunks + always-included others.
  let combined : Array[EvidenceItem] = []
  for c in selected_chunks {
    combined.push(c)
  }
  for o in others {
    combined.push(o)
  }

  // Final stable sort: score desc, then evidence_id asc.
  combined.sort_by(fn(a, b) {
    if a.rrf_score > b.rrf_score {
      -1
    } else if a.rrf_score < b.rrf_score {
      1
    } else {
      a.evidence_id.lexical_compare(b.evidence_id)
    }
  })

  // Character-budget truncation: drop lowest-score items first.
  let total = total_char_count(combined)
  if total > policy.max_chars {
    // Find which items to drop (lowest score first).
    let kept : Array[EvidenceItem] = []
    // Iterate from the end (lowest scores) and remove until budget fits.
    // This is deterministic because items are already sorted score-desc.
    let work = combined.copy()
    // Drop tail items until budget fits.
    while work.length() > 0 && total_char_count(work) > policy.max_chars {
      work.truncate(work.length() - 1)
    }
    // Now work[] is within budget and still score-desc / id-asc ordered.
    for item in work {
      kept.push(item)
    }
    Ok(kept)
  } else {
    Ok(combined)
  }
}

///|
/// Total character count across an evidence item list (sum of `text`
/// lengths).
fn total_char_count(items : Array[EvidenceItem]) -> Int32 {
  let mut total : Int32 = 0
  for item in items {
    total = total + item.text.length()
  }
  total
}
