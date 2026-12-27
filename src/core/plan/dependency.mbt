///|
fn dependency_edge_less(a : (String, String), b : (String, String)) -> Bool {
  let first = a.0.lexical_compare(b.0)
  if first != 0 {
    return first < 0
  }
  a.1.lexical_compare(b.1) < 0
}

///|
fn dependency_reachable(
  edges : Array[(String, String)],
  from : String,
  target : String,
) -> Bool {
  if from == target {
    return true
  }
  let queue : Array[String] = [from]
  let seen : Array[String] = []
  let mut head = 0
  while head < queue.length() {
    let current = queue[head]
    head = head + 1
    if seen.contains(current) {
      continue
    }
    seen.push(current)
    for edge in edges {
      if edge.0 == current && !seen.contains(edge.1) {
        if edge.1 == target {
          return true
        }
        queue.push(edge.1)
      }
    }
  }
  false
}

///|
/// Deterministically sanitize candidate page dependency edges.
/// Edge direction matches DAG::add_edge: `(dependent, dependency)` means
/// `dependent` waits for `dependency` to settle.
/// Self-loops, duplicates and any edge that would close a cycle are dropped
/// in sorted order so callers can never deadlock.
fn sanitize_page_dependency_edges(
  candidates : Array[(String, String)],
) -> Array[(String, String)] {
  let sorted = candidates.copy()
  sorted.sort_by(fn(a : (String, String), b : (String, String)) -> Int32 {
    if dependency_edge_less(a, b) {
      -1
    } else if dependency_edge_less(b, a) {
      1
    } else {
      0
    }
  })
  let out : Array[(String, String)] = []
  for edge in sorted {
    if edge.0 == edge.1 {
      continue
    }
    let mut duplicate = false
    for existing in out {
      if existing.0 == edge.0 && existing.1 == edge.1 {
        duplicate = true
        break
      }
    }
    if duplicate {
      continue
    }
    if dependency_reachable(out, edge.1, edge.0) {
      continue
    }
    out.push(edge)
  }
  out
}

///|
/// Pure deterministic page dependency edges derived from a PlanResult.
///
/// Only real cross-page generation dependencies become edges:
/// - every included Overview consumes module and architecture summaries, so it
///   waits for every other included page (the legacy root star generalized);
/// - every included Architecture consumes module summaries, so it waits for
///   every included module-summary producer (all docs except Overview,
///   Architecture and the synthetic other-modules index).
///
/// Tree parent/child navigation links and split parent/child scopes do not
/// consume another page's generated content, so they are not scheduling
/// edges; split pages still participate as independent summary producers.
/// Candidate edges are sorted and cycle-sanitized before returning.
pub fn page_dependency_edges(plan : PlanResult) -> Array[(String, String)] {
  let keys : Array[String] = []
  let kinds : Array[@document.DocKind] = []
  let index_flags : Array[Bool] = []
  for page in plan.pages() {
    if !page.included() {
      continue
    }
    let key = page.dag_node_key()
    if keys.contains(key) {
      continue
    }
    keys.push(key)
    kinds.push(page.doc_kind())
    index_flags.push(page.is_other_modules_index())
  }
  let candidates : Array[(String, String)] = []
  let mut i = 0
  while i < keys.length() {
    let kind = kinds[i]
    match kind {
      @document.DocKind::Overview =>
        for j in 0..<keys.length() {
          if i != j {
            candidates.push((keys[i], keys[j]))
          }
        }
      @document.DocKind::Architecture =>
        for j in 0..<keys.length() {
          if i != j {
            let other_kind = kinds[j]
            let is_summary_producer = match other_kind {
              @document.DocKind::Overview | @document.DocKind::Architecture =>
                false
              _ => !index_flags[j]
            }
            if is_summary_producer {
              candidates.push((keys[i], keys[j]))
            }
          }
        }
      _ => ()
    }
    i = i + 1
  }
  sanitize_page_dependency_edges(candidates)
}
