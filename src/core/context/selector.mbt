///|
pub const DEFAULT_TOP_K : Int32 = 10

///|
pub const DEFAULT_PAGE_CHAR_BUDGET : Int32 = 8000

///|
#derive(Eq, Debug)
pub struct SelectorPolicy {
  top_k : Int32
  max_chars : Int32
}

///|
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
pub fn SelectorPolicy::default() -> SelectorPolicy {
  SelectorPolicy::make(0, 0)
}

///|
pub fn SelectorPolicy::top_k(self : SelectorPolicy) -> Int32 {
  self.top_k
}

///|
pub fn SelectorPolicy::max_chars(self : SelectorPolicy) -> Int32 {
  self.max_chars
}

///|
pub fn select(
  table : EvidenceTable,
  whitelist : EvidenceWhitelist,
  policy : SelectorPolicy,
) -> Result[Array[EvidenceItem], ContextError] {
  let (accepted, rejected) = table.filter_by_whitelist(whitelist)
  if rejected.length() > 0 {
    return Err(EvidenceNotWhitelisted(rejected[0]))
  }

  let chunks : Array[EvidenceItem] = []
  let others : Array[EvidenceItem] = []
  for item in accepted {
    match item.kind {
      Chunk => chunks.push(item)
      _ => others.push(item)
    }
  }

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

  let combined : Array[EvidenceItem] = []
  for c in selected_chunks {
    combined.push(c)
  }
  for o in others {
    combined.push(o)
  }

  combined.sort_by(fn(a, b) {
    if a.rrf_score > b.rrf_score {
      -1
    } else if a.rrf_score < b.rrf_score {
      1
    } else {
      a.evidence_id.lexical_compare(b.evidence_id)
    }
  })

  let total = total_char_count(combined)
  if total > policy.max_chars {
    let kept : Array[EvidenceItem] = []
    let work = combined.copy()
    while work.length() > 0 && total_char_count(work) > policy.max_chars {
      work.truncate(work.length() - 1)
    }
    for item in work {
      kept.push(item)
    }
    Ok(kept)
  } else {
    Ok(combined)
  }
}

///|
fn total_char_count(items : Array[EvidenceItem]) -> Int32 {
  let mut total : Int32 = 0
  for item in items {
    total = total + item.text.length()
  }
  total
}
