///|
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
