///|
/// How a page's current on-disk content relates to its last generated content.
///
/// A page is considered manually edited only when both hashes are present and
/// differ. A page that was never generated, or whose file is missing on disk,
/// is not a manual edit.
#derive(Eq, Debug)
pub(all) enum ManualEditStatus {
  /// Both hashes exist and differ: the user edited the page after generation.
  ManualEdit
  /// Both hashes exist and are equal: the page is unmodified.
  Unmodified
  /// No last generated hash is recorded: the page was never generated.
  NeverGenerated
  /// A last generated hash exists but no current page exists on disk.
  Missing
}

///|
/// The default disposition suggested for a page.
///
/// This package only reports the suggestion; it never preserves or overwrites
/// a file itself.
#derive(Eq, Debug)
pub(all) enum PageDisposition {
  /// Keep the current file untouched (manual edit protection).
  Preserve
  /// The page may be overwritten without losing user edits.
  Overwrite
}

///|
/// The default disposition implied by a manual-edit status.
///
/// Only a genuine manual edit is preserved. Unmodified, missing and
/// never-generated pages may be written.
pub fn ManualEditStatus::disposition(
  self : ManualEditStatus,
) -> PageDisposition {
  match self {
    ManualEdit => Preserve
    Unmodified => Overwrite
    NeverGenerated => Overwrite
    Missing => Overwrite
  }
}

///|
/// Caller-injected page state used for incremental decisions.
///
/// `depends_on_files` and `depends_on_packages` are the page's declared inputs;
/// the constructor copies, sorts (by `RepoPath::compare` / `PackagePath::compare`)
/// and de-duplicates them, so input order never affects results. Hashes are
/// opaque to this package; when supplied they must be non-empty.
///
/// Plan and fingerprint hashes carry the previous and current values so the
/// caller can express a plan or fingerprint change without this package
/// computing either hash itself.
#derive(Eq, Debug)
pub struct PageState {
  page_id : String
  depends_on_files : Array[@model.RepoPath]
  depends_on_packages : Array[@graph.PackagePath]
  last_generated_hash : String?
  current_content_hash : String?
  previous_plan_hash : String?
  current_plan_hash : String?
  previous_fingerprint : String?
  current_fingerprint : String?
}

///|
/// Construct a validated page state.
///
/// Rejects an empty `page_id` and empty hash strings supplied as `Some`; all
/// other failures are impossible here because the caller supplies validated
/// `RepoPath` / `PackagePath` values. Dependency arrays are normalised so equal
/// inputs in any order produce equal states.
pub fn PageState::make(
  page_id : String,
  depends_on_files : Array[@model.RepoPath],
  depends_on_packages : Array[@graph.PackagePath],
  last_generated_hash : String?,
  current_content_hash : String?,
  previous_plan_hash : String?,
  current_plan_hash : String?,
  previous_fingerprint : String?,
  current_fingerprint : String?,
) -> Result[PageState, ChangeError] {
  if page_id.length() == 0 {
    return Err(EmptyPageId)
  }
  match
    validate_page_hash(last_generated_hash, page_id, "last_generated_hash") {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  match
    validate_page_hash(current_content_hash, page_id, "current_content_hash") {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  match validate_page_hash(previous_plan_hash, page_id, "previous_plan_hash") {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  match validate_page_hash(current_plan_hash, page_id, "current_plan_hash") {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  match
    validate_page_hash(previous_fingerprint, page_id, "previous_fingerprint") {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  match
    validate_page_hash(current_fingerprint, page_id, "current_fingerprint") {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  let files = depends_on_files.copy()
  files.sort_by(fn(a, b) { a.compare(b) })
  let packages = depends_on_packages.copy()
  packages.sort_by(fn(a, b) { a.compare(b) })
  Ok(PageState::{
    page_id,
    depends_on_files: dedup_repo_paths(files),
    depends_on_packages: dedup_package_paths(packages),
    last_generated_hash,
    current_content_hash,
    previous_plan_hash,
    current_plan_hash,
    previous_fingerprint,
    current_fingerprint,
  })
}

///|
/// Validate that a hash supplied as `Some` is non-empty.
fn validate_page_hash(
  value : String?,
  page_id : String,
  field : String,
) -> Result[Unit, ChangeError] {
  match value {
    Some(hash) =>
      if hash.length() == 0 {
        Err(EmptyPageHash(page_id, field))
      } else {
        Ok(())
      }
    None => Ok(())
  }
}

///|
/// Drop adjacent duplicates from an already sorted repo-path array.
fn dedup_repo_paths(sorted : Array[@model.RepoPath]) -> Array[@model.RepoPath] {
  let out : Array[@model.RepoPath] = []
  for item in sorted {
    let n = out.length()
    if n == 0 || out[n - 1] != item {
      out.push(item)
    }
  }
  out
}

///|
/// Drop adjacent duplicates from an already sorted package-path array.
fn dedup_package_paths(
  sorted : Array[@graph.PackagePath],
) -> Array[@graph.PackagePath] {
  let out : Array[@graph.PackagePath] = []
  for item in sorted {
    let n = out.length()
    if n == 0 || out[n - 1] != item {
      out.push(item)
    }
  }
  out
}

///|
/// The stable page identity.
pub fn PageState::page_id(self : PageState) -> String {
  self.page_id
}

///|
/// Declared dependency files, sorted and de-duplicated.
pub fn PageState::depends_on_files(
  self : PageState,
) -> ArrayView[@model.RepoPath] {
  self.depends_on_files.clamped_view()
}

///|
/// Declared dependency packages, sorted and de-duplicated.
pub fn PageState::depends_on_packages(
  self : PageState,
) -> ArrayView[@graph.PackagePath] {
  self.depends_on_packages.clamped_view()
}

///|
/// The content hash recorded at the last generation, if any.
pub fn PageState::last_generated_hash(self : PageState) -> String? {
  self.last_generated_hash
}

///|
/// The current on-disk page content hash, if the page exists.
pub fn PageState::current_content_hash(self : PageState) -> String? {
  self.current_content_hash
}

///|
/// The plan hash recorded at the last generation, if any.
pub fn PageState::previous_plan_hash(self : PageState) -> String? {
  self.previous_plan_hash
}

///|
/// The current plan hash, if a plan exists.
pub fn PageState::current_plan_hash(self : PageState) -> String? {
  self.current_plan_hash
}

///|
/// The generation fingerprint recorded at the last generation, if any.
pub fn PageState::previous_fingerprint(self : PageState) -> String? {
  self.previous_fingerprint
}

///|
/// The current generation fingerprint, if one can be computed.
pub fn PageState::current_fingerprint(self : PageState) -> String? {
  self.current_fingerprint
}

///|
/// Classify the page as manually edited, unmodified, never generated or
/// missing, based solely on `last_generated_hash` and `current_content_hash`.
pub fn PageState::manual_edit_status(self : PageState) -> ManualEditStatus {
  match (self.last_generated_hash, self.current_content_hash) {
    (Some(generated), Some(current)) =>
      if generated == current {
        Unmodified
      } else {
        ManualEdit
      }
    (Some(_), None) => Missing
    (None, _) => NeverGenerated
  }
}

///|
/// The default disposition suggested for this page. Only a manual edit is
/// preserved; the caller decides whether to honour the suggestion.
pub fn PageState::default_disposition(self : PageState) -> PageDisposition {
  self.manual_edit_status().disposition()
}

///|
/// Whether the plan hash changed between the previous and current values.
///
/// `None` is a real value: a page with no previous plan and no current plan
/// has not changed, while gaining or losing a plan hash counts as a change.
pub fn PageState::plan_changed(self : PageState) -> Bool {
  self.previous_plan_hash != self.current_plan_hash
}

///|
/// Whether the generation fingerprint changed between the previous and current
/// values, using the same `None` semantics as `plan_changed`.
pub fn PageState::fingerprint_changed(self : PageState) -> Bool {
  self.previous_fingerprint != self.current_fingerprint
}
