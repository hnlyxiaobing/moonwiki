///|
pub fn page_path_slug(page_id : String) -> String {
  if page_id.length() == 0 {
    return "overview"
  }
  let mut out = ""
  let mut pending_dash = false
  for c in page_id {
    let code = c.to_int()
    let is_digit = code >= 48 && code <= 57
    let is_upper = code >= 65 && code <= 90
    let is_lower = code >= 97 && code <= 122
    if is_digit || is_upper || is_lower {
      if pending_dash && out.length() > 0 {
        out = out + "-"
      }
      pending_dash = false
      out = out + c.to_string()
    } else {
      pending_dash = out.length() > 0
    }
  }
  if out.length() == 0 {
    "page"
  } else {
    out
  }
}

///|
pub fn page_tree_segments(tree_id : String) -> Array[String] {
  let segments : Array[String] = []
  for raw in tree_id.split("/") {
    let trimmed = raw.trim()
    if trimmed.length() > 0 {
      segments.push(page_path_slug(trimmed.to_owned()))
    }
  }
  if segments.length() == 0 {
    segments.push("overview")
  }
  segments
}

///|
pub fn page_tree_file(tree_id : String) -> String {
  let segments = page_tree_segments(tree_id)
  let mut dir = ""
  for i, segment in segments {
    if i > 0 {
      dir = dir + "/"
    }
    dir = dir + segment
  }
  let leaf = segments[segments.length() - 1]
  dir + "/" + leaf + ".md"
}
