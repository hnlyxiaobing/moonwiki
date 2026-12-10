// Incremental analysis: manifest comparison plus dependency impact
// propagation and page invalidation (contract: core:change@v1).

///|
/// Compute the incremental change report for one update.
///
/// Inputs are entirely caller-supplied: the old and new snapshots, the package
/// graph built from the new snapshot, and the page states. The old/new manifest
/// and page hashes are the final authority; this package never consults git
/// diff, the file system, the environment, a clock or a random source.
///
/// Steps:
/// 1. Compare snapshot manifests by `path + content_hash`.
/// 2. Map each changed file to every package root that contains it (a file can
///    belong to several nested packages).
/// 3. Walk dependency edges in reverse so packages that depend directly or
///    transitively on a changed package become affected; a visited set makes
///    dependency cycles terminate without duplicate work.
/// 4. Invalidate a page for a changed dependency file, an affected dependency
///    package, a manual edit, a plan change or a fingerprint change; reasons
///    are de-duplicated.
/// 5. Sort invalidations by `page_id`.
///
/// Unresolved dependencies from the graph are forwarded verbatim in
/// `warnings`; they do not create edges (the target is unknown), so they never
/// become a guessed page invalidation.
///
/// Fails only when two page states share a `page_id`.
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
/// Whether a repository-relative file path lies in a package root directory.
/// The repository root (`""`) contains every file.
fn is_under_package(file : String, root : String) -> Bool {
  root.length() == 0 || file == root || file.has_prefix(root + "/")
}

///|
/// Reverse-dependency closure: start from directly affected packages and add
/// every package that depends on an affected package, directly or transitively.
/// The visited set makes cycles terminate and prevents duplicates. Result is
/// sorted by `PackagePath::compare`.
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
/// Whether the page declares any changed dependency file.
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
/// Whether the page declares any affected dependency package.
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
/// Append a reason unless it is already present.
fn push_reason(
  reasons : Array[InvalidationReason],
  reason : InvalidationReason,
) -> Unit {
  if !contains_reason(reasons, reason) {
    reasons.push(reason)
  }
}

///|
/// Linear membership test for an invalidation reason.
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
/// Linear membership test for a string.
fn contains_string(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
/// Linear membership test for a repository path.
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
/// Linear membership test for a package path.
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
/// Code-unit lexicographic comparison for page ids. This deliberately does not
/// use `String::compare`, which orders by length first on this toolchain.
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
