///|
pub fn compute_changes(
  previous : @model.Snapshot,
  current : @model.Snapshot,
  graph : @graph.PackageGraph,
  pages : Array[PageState],
) -> Result[ChangeReport, ChangeError] {
  let seen_ids : Array[String] = []
  for page in pages {
    if contains_string(seen_ids, page.page_id) {
      return Err(DuplicatePageId(page.page_id))
    }
    seen_ids.push(page.page_id)
  }
  let change_set = compare_snapshots(previous, current)
  let changed = change_set.changed_paths()
  let initial : Array[@graph.PackagePath] = []
  for path in changed {
    let file = path.to_string()
    for node in graph.nodes() {
      let root = node.root()
      if is_under_package(file, root.to_string()) &&
        !contains_package_path(initial, root) {
        initial.push(root)
      }
    }
  }
  let affected = dependent_closure(initial, graph)
  let invalidations : Array[PageInvalidation] = []
  for page in pages {
    let reasons : Array[InvalidationReason] = []
    if page_has_changed_file(page, changed) {
      push_reason(reasons, FileChanged)
    }
    if page_has_affected_package(page, affected) {
      push_reason(reasons, PackageChanged)
    }
    match page.manual_edit_status() {
      ManualEditStatus::ManualEdit =>
        push_reason(reasons, InvalidationReason::ManualEdit)
      _ => ()
    }
    if page.plan_changed() {
      push_reason(reasons, PlanChanged)
    }
    if page.fingerprint_changed() {
      push_reason(reasons, FingerprintChanged)
    }
    if reasons.length() > 0 {
      invalidations.push(PageInvalidation::{ page_id: page.page_id, reasons, })
    }
  }
  invalidations.sort_by(fn(a, b) { compare_strings(a.page_id, b.page_id) })
  let warnings : Array[@graph.GraphWarning] = []
  for warning in graph.warnings() {
    warnings.push(warning)
  }
  let no_change = change_set.is_empty() && invalidations.length() == 0
  Ok(ChangeReport::{
    change_set,
    affected_packages: affected,
    invalidations,
    warnings,
    no_change,
  })
}

///|
fn is_under_package(file : String, root : String) -> Bool {
  root.length() == 0 || file == root || file.has_prefix(root + "/")
}

///|
fn dependent_closure(
  initial : Array[@graph.PackagePath],
  graph : @graph.PackageGraph,
) -> Array[@graph.PackagePath] {
  let visited : Array[@graph.PackagePath] = []
  let queue : Array[@graph.PackagePath] = []
  for root in initial {
    if !contains_package_path(visited, root) {
      visited.push(root)
      queue.push(root)
    }
  }
  let mut head = 0
  while head < queue.length() {
    let target = queue[head]
    head = head + 1
    for edge in graph.edges() {
      if edge.to() == target {
        let from = edge.from()
        if !contains_package_path(visited, from) {
          visited.push(from)
          queue.push(from)
        }
      }
    }
  }
  visited.sort_by(fn(a, b) { a.compare(b) })
  visited
}

///|
fn page_has_changed_file(
  page : PageState,
  changed : Array[@model.RepoPath],
) -> Bool {
  for path in page.depends_on_files {
    if contains_repo_path(changed, path) {
      return true
    }
  }
  false
}

///|
fn page_has_affected_package(
  page : PageState,
  affected : Array[@graph.PackagePath],
) -> Bool {
  for root in page.depends_on_packages {
    if contains_package_path(affected, root) {
      return true
    }
  }
  false
}

///|
fn push_reason(
  reasons : Array[InvalidationReason],
  reason : InvalidationReason,
) -> Unit {
  if !contains_reason(reasons, reason) {
    reasons.push(reason)
  }
}

///|
fn contains_reason(
  reasons : Array[InvalidationReason],
  value : InvalidationReason,
) -> Bool {
  for reason in reasons {
    if reason == value {
      return true
    }
  }
  false
}

///|
fn contains_string(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn contains_repo_path(
  items : Array[@model.RepoPath],
  value : @model.RepoPath,
) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn contains_package_path(
  items : Array[@graph.PackagePath],
  value : @graph.PackagePath,
) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn compare_strings(a : String, b : String) -> Int32 {
  let na = a.length()
  let nb = b.length()
  let n = if na < nb { na } else { nb }
  let mut i = 0
  while i < n {
    let ca = a.at(i)
    let cb = b.at(i)
    if ca < cb {
      return -1
    }
    if ca > cb {
      return 1
    }
    i = i + 1
  }
  if na < nb {
    -1
  } else if na > nb {
    1
  } else {
    0
  }
}
