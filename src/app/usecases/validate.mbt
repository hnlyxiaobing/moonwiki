///|
fn page_scope_root(page_id : String) -> String {
  if page_id.length() == 0 || page_id == "overview" {
    ""
  } else {
    page_id
  }
}

///|
fn validate_page_dir(path : String) -> String {
  let normalized = path.replace_all(old="\\", new="/")
  let mut last_slash = -1
  let mut i = 0
  while i < normalized.length() {
    if normalized.at(i) == '/' {
      last_slash = i
    }
    i = i + 1
  }
  if last_slash > 0 {
    normalized[0:last_slash].to_owned()
  } else {
    ""
  }
}

///|
fn validate_is_split_child(page_path : String, ir_page_id : String) -> Bool {
  ir_page_id.has_prefix("modules/") &&
  validate_page_dir(page_path) == ir_page_id
}

///|
fn validate_path_under(path : String, root : String) -> Bool {
  root.length() == 0 || path == root || path.has_prefix(root + "/")
}

///|
fn validate_strip_numeric_suffix(segment : String) -> String? {
  let n = segment.length()
  let mut i = n - 1
  while i >= 0 {
    let c = segment.at(i)
    if c >= '0' && c <= '9' {
      i = i - 1
    } else if c == '-' && i < n - 1 && i > 0 {
      return Some(segment[0:i].to_owned())
    } else {
      return None
    }
  }
  None
}

///|
fn validate_resolve_split_segment(
  snapshot : @model.Snapshot,
  parent_root : String,
  candidate : String,
) -> String {
  let mut current = candidate
  let mut attempts = 0
  while attempts < 32 {
    let prefix = parent_root + "/" + current + "/"
    let mut found = false
    for entry in snapshot.entries() {
      if entry.eligible() && entry.path().to_string().has_prefix(prefix) {
        found = true
        break
      }
    }
    if found {
      return current
    }
    match validate_strip_numeric_suffix(current) {
      Some(base) =>
        if base.length() > 0 && base != current {
          current = base
          attempts = attempts + 1
        } else {
          return candidate
        }
      None => return candidate
    }
  }
  current
}

///|
fn validate_split_child_key(
  snapshot : @model.Snapshot,
  page_path : String,
  ir_page_id : String,
) -> (String, String)? {
  if !validate_is_split_child(page_path, ir_page_id) {
    return None
  }
  let dir = validate_page_dir(page_path)
  if !dir.has_prefix("modules/") {
    return None
  }
  let rel = dir[8:dir.length()].to_owned()
  let mut last_slash = -1
  let mut i = 0
  while i < rel.length() {
    if rel.at(i) == '/' {
      last_slash = i
    }
    i = i + 1
  }
  if last_slash <= 0 {
    return None
  }
  let parent_root = rel[0:last_slash].to_owned()
  let candidate = rel[last_slash + 1:].to_owned()
  let seg = validate_resolve_split_segment(snapshot, parent_root, candidate)
  Some((parent_root, seg))
}

///|
fn validate_page_available_sources(
  snapshot : @model.Snapshot,
  page : ValidatePageInput,
  ir : @document.PageIr,
  split_children : Array[(String, String)],
) -> Int32 {
  match validate_split_child_key(snapshot, page.page_id, ir.page_id()) {
    Some(pair) => {
      let parent_root = pair.0
      let child_root = parent_root + "/" + pair.1
      let mut count : Int32 = 0
      for entry in snapshot.entries() {
        if !entry.eligible() {
          continue
        }
        let path = entry.path().to_string()
        if path == child_root || path.has_prefix(child_root + "/") {
          count = count + 1
        } else if path.has_prefix(parent_root + "/") {
          let rest = path[parent_root.length() + 1:].to_owned()
          match rest.find("/") {
            None => count = count + 1
            Some(_) => ()
          }
        }
      }
      return count
    }
    None => ()
  }
  let root = page_scope_root(ir.page_id())
  let mut has_split_dirs = false
  for pair in split_children {
    if pair.0 == root {
      has_split_dirs = true
      break
    }
  }
  if !has_split_dirs {
    return page_available_sources(snapshot, root)
  }
  let mut count : Int32 = 0
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    let path = entry.path().to_string()
    if !validate_path_under(path, root) {
      continue
    }
    let mut excluded = false
    for pair in split_children {
      if pair.0 == root {
        let child_root = root + "/" + pair.1
        if path == child_root || path.has_prefix(child_root + "/") {
          excluded = true
          break
        }
      }
    }
    if !excluded {
      count = count + 1
    }
  }
  count
}

///|
pub fn[G, M, E, P : @spi.ProgressSink, C : @spi.CancellationToken] validate(
  services : Services[G, M, E, P],
  options : ValidateOptions,
  cancel : C,
) -> Result[ValidateReport, UseCaseError] {
  if options.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  match check_cancel(cancel) {
    Err(e) => return Err(e)
    _ => ()
  }
  emit_progress(
    services.progress,
    run_event("validate.start", options.run_id, 0, "validate"),
  )
  let refs_possible = match options.snapshot {
    None => false
    Some(_) => options.evidence.length() > 0
  }
  let mut any_unverified = false
  let page_results : Array[PageValidationResult] = []
  let mut merged = @document.ValidationReport::empty()
  let split_children : Array[(String, String)] = []
  match options.snapshot {
    Some(snap) =>
      for p in options.pages {
        match p.ir_json {
          Some(json) =>
            match @document.PageIr::parse_json(json) {
              Ok(ir) =>
                match validate_split_child_key(snap, p.page_id, ir.page_id()) {
                  Some(pair) => {
                    let mut seen = false
                    for existing in split_children {
                      if existing.0 == pair.0 && existing.1 == pair.1 {
                        seen = true
                        break
                      }
                    }
                    if !seen {
                      split_children.push(pair)
                    }
                  }
                  None => ()
                }
              Err(_) => ()
            }
          None => ()
        }
      }
    None => ()
  }
  for page in options.pages {
    match check_cancel(cancel) {
      Err(e) => return Err(e)
      _ => ()
    }
    let link_report = @document.validate_markdown_links(
      page.markdown,
      options.allowed_paths,
    )
    let mermaid_report = @document.validate_markdown_mermaid(page.markdown)
    let frontmatter_report = @document.validate_rendered_frontmatter_if_present_shape(
      page.markdown,
    )
    let (ref_report, verified) = match options.snapshot {
      None => (@document.ValidationReport::empty(), false)
      Some(snap) =>
        if options.evidence.length() == 0 {
          (@document.ValidationReport::empty(), false)
        } else {
          match page.ir_json {
            None => (@document.ValidationReport::empty(), false)
            Some(json) =>
              match @document.PageIr::parse_json(json) {
                Ok(ir) =>
                  (
                    @document.validate_references_with_available_sources(
                      ir,
                      snap,
                      options.evidence,
                      validate_page_available_sources(
                        snap, page, ir, split_children,
                      ),
                    ),
                    true,
                  )
                Err(_) => (@document.ValidationReport::empty(), false)
              }
          }
        }
    }
    let page_unverified = !verified
    let page_merged = link_report
      .merge(ref_report)
      .merge(mermaid_report)
      .merge(frontmatter_report)
    merged = merged.merge(page_merged)
    if page_unverified {
      any_unverified = true
    }
    page_results.push(PageValidationResult::{
      page_id: page.page_id,
      is_ok: page_merged.is_ok(),
      error_count: page_merged.errors().length(),
      warning_count: page_merged.warnings().length(),
      unverified: page_unverified,
    })
  }
  Ok(ValidateReport::{
    run_id: options.run_id,
    merged,
    page_results,
    is_ok: merged.is_ok(),
    unverified: !refs_possible || any_unverified,
  })
}
