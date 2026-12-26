// Deterministic cross-member search hit merging (ADR-067).
//
// Each member is queried independently through the existing single-repo search
// path (its own prebuilt BM25 index and trust-filtered repository policy); this
// package only merges and orders the returned hits. Ordering is score
// descending with tie-breaks member id ascending, path ascending, start_line
// ascending, then end_line ascending and chunk id ascending for a total order.
// Same inputs always produce byte-identical output.

///|
/// One search hit annotated with its workspace member id. Field values and
/// semantics mirror the single-repo `hit_details` object; `member` is the only
/// additive field.
#derive(Eq, Debug)
pub(all) struct WorkspaceSearchHit {
  member_id : String
  id : String
  path : String
  start_line : Int32
  end_line : Int32
  score : Double
  heading_path : Array[String]
  snippet : String
  text : String
  content_hash : String
}

///|
/// The hits returned by one member's search report.
#derive(Eq, Debug)
pub(all) struct WorkspaceMemberHits {
  member_id : String
  hits : Array[WorkspaceSearchHit]
}

///|
fn ws_compare_hits(a : WorkspaceSearchHit, b : WorkspaceSearchHit) -> Int32 {
  if a.score > b.score {
    return -1
  }
  if a.score < b.score {
    return 1
  }
  let by_member = a.member_id.lexical_compare(b.member_id)
  if by_member != 0 {
    return by_member
  }
  let by_path = a.path.lexical_compare(b.path)
  if by_path != 0 {
    return by_path
  }
  if a.start_line < b.start_line {
    return -1
  }
  if a.start_line > b.start_line {
    return 1
  }
  if a.end_line < b.end_line {
    return -1
  }
  if a.end_line > b.end_line {
    return 1
  }
  a.id.lexical_compare(b.id)
}

///|
/// Merge member hit lists and keep the first `limit` hits in deterministic
/// order (score desc; member id, path, start_line asc; then end_line, id asc).
/// `limit <= 0` returns an empty array.
pub fn merge_workspace_hits(
  inputs : Array[WorkspaceMemberHits],
  limit : Int32,
) -> Array[WorkspaceSearchHit] {
  let merged : Array[WorkspaceSearchHit] = []
  for group in inputs {
    for hit in group.hits {
      merged.push(hit)
    }
  }
  merged.sort_by(ws_compare_hits)
  let out : Array[WorkspaceSearchHit] = []
  let n = if limit <= 0 {
    0
  } else if limit < merged.length() {
    limit
  } else {
    merged.length()
  }
  let mut i = 0
  while i < n {
    out.push(merged[i])
    i = i + 1
  }
  out
}
