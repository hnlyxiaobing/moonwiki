///|
#derive(Eq, Debug)
pub(all) enum ManualEditStatus {
  ManualEdit
  Unmodified
  NeverGenerated
  Missing
}

///|
#derive(Eq, Debug)
pub(all) enum PageDisposition {
  Preserve
  Overwrite
}

///|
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
pub fn PageState::page_id(self : PageState) -> String {
  self.page_id
}

///|
pub fn PageState::depends_on_files(
  self : PageState,
) -> ArrayView[@model.RepoPath] {
  self.depends_on_files.clamped_view()
}

///|
pub fn PageState::depends_on_packages(
  self : PageState,
) -> ArrayView[@graph.PackagePath] {
  self.depends_on_packages.clamped_view()
}

///|
pub fn PageState::last_generated_hash(self : PageState) -> String? {
  self.last_generated_hash
}

///|
pub fn PageState::current_content_hash(self : PageState) -> String? {
  self.current_content_hash
}

///|
pub fn PageState::previous_plan_hash(self : PageState) -> String? {
  self.previous_plan_hash
}

///|
pub fn PageState::current_plan_hash(self : PageState) -> String? {
  self.current_plan_hash
}

///|
pub fn PageState::previous_fingerprint(self : PageState) -> String? {
  self.previous_fingerprint
}

///|
pub fn PageState::current_fingerprint(self : PageState) -> String? {
  self.current_fingerprint
}

///|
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
pub fn PageState::default_disposition(self : PageState) -> PageDisposition {
  self.manual_edit_status().disposition()
}

///|
pub fn PageState::plan_changed(self : PageState) -> Bool {
  self.previous_plan_hash != self.current_plan_hash
}

///|
pub fn PageState::fingerprint_changed(self : PageState) -> Bool {
  self.previous_fingerprint != self.current_fingerprint
}
