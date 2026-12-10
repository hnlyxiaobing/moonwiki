///|
/// Why a page entered the invalidation set.
///
/// A page can carry several reasons; each reason appears at most once per page.
#derive(Eq, Debug)
pub(all) enum InvalidationReason {
  /// A file the page depends on was added, removed or modified.
  FileChanged
  /// A package the page depends on, directly or transitively, was affected by
  /// a changed file.
  PackageChanged
  /// The current page content hash differs from the last generated hash.
  ManualEdit
  /// The page plan hash changed.
  PlanChanged
  /// The generation fingerprint changed.
  FingerprintChanged
}

///|
/// A stable machine-readable reason code.
pub fn InvalidationReason::code(self : InvalidationReason) -> String {
  match self {
    FileChanged => "file_changed"
    PackageChanged => "package_changed"
    ManualEdit => "manual_edit"
    PlanChanged => "plan_changed"
    FingerprintChanged => "fingerprint_changed"
  }
}

///|
/// One invalidated page and the de-duplicated reasons that invalidated it.
///
/// The reasons are ordered canonically: file change, package change, manual
/// edit, plan change, fingerprint change.
#derive(Eq, Debug)
pub struct PageInvalidation {
  page_id : String
  reasons : Array[InvalidationReason]
}

///|
/// The stable page identity.
pub fn PageInvalidation::page_id(self : PageInvalidation) -> String {
  self.page_id
}

///|
/// The de-duplicated invalidation reasons in canonical order.
pub fn PageInvalidation::reasons(
  self : PageInvalidation,
) -> ArrayView[InvalidationReason] {
  self.reasons.clamped_view()
}

///|
/// Whether this page carries the given reason.
pub fn PageInvalidation::has_reason(
  self : PageInvalidation,
  reason : InvalidationReason,
) -> Bool {
  contains_reason(self.reasons, reason)
}

///|
/// The result of one incremental analysis over two snapshots, a package graph
/// and caller-injected page states.
///
/// `change_set` is the authoritative manifest diff; `affected_packages` is the
/// reverse-dependency closure of packages touched by changed files;
/// `invalidations` is sorted by `page_id` and contains only pages with at least
/// one reason; `warnings` forwards graph warnings verbatim so unresolved
/// dependencies are recorded rather than silently dropped.
///
/// `no_change` is true only when nothing changed at all: the change set is
/// empty and no page is invalidated. A changed file that no page depends on
/// still makes `no_change` false.
#derive(Eq, Debug)
pub struct ChangeReport {
  change_set : ChangeSet
  affected_packages : Array[@graph.PackagePath]
  invalidations : Array[PageInvalidation]
  warnings : Array[@graph.GraphWarning]
  no_change : Bool
}

///|
/// The file-level manifest diff.
pub fn ChangeReport::change_set(self : ChangeReport) -> ChangeSet {
  self.change_set
}

///|
/// Packages affected by changed files, including packages that depend on them
/// directly or transitively, sorted by `PackagePath::compare`.
pub fn ChangeReport::affected_packages(
  self : ChangeReport,
) -> ArrayView[@graph.PackagePath] {
  self.affected_packages.clamped_view()
}

///|
/// Invalidated pages, sorted by `page_id`.
pub fn ChangeReport::invalidations(
  self : ChangeReport,
) -> ArrayView[PageInvalidation] {
  self.invalidations.clamped_view()
}

///|
/// Graph warnings forwarded verbatim. In particular, unresolved dependencies
/// are visible here instead of being dropped.
pub fn ChangeReport::warnings(
  self : ChangeReport,
) -> ArrayView[@graph.GraphWarning] {
  self.warnings.clamped_view()
}

///|
/// Whether the update is a complete no-op: empty change set and no invalidated
/// page.
pub fn ChangeReport::no_change(self : ChangeReport) -> Bool {
  self.no_change
}

///|
/// Whether at least one page is invalidated.
pub fn ChangeReport::has_invalidations(self : ChangeReport) -> Bool {
  self.invalidations.length() > 0
}
