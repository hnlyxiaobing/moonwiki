///|
#derive(Eq, Debug)
pub(all) enum InvalidationReason {
  FileChanged
  PackageChanged
  ManualEdit
  PlanChanged
  FingerprintChanged
}

///|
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
#derive(Eq, Debug)
pub struct PageInvalidation {
  page_id : String
  reasons : Array[InvalidationReason]
}

///|
pub fn PageInvalidation::page_id(self : PageInvalidation) -> String {
  self.page_id
}

///|
pub fn PageInvalidation::reasons(
  self : PageInvalidation,
) -> ArrayView[InvalidationReason] {
  self.reasons.clamped_view()
}

///|
pub fn PageInvalidation::has_reason(
  self : PageInvalidation,
  reason : InvalidationReason,
) -> Bool {
  contains_reason(self.reasons, reason)
}

///|
#derive(Eq, Debug)
pub struct ChangeReport {
  change_set : ChangeSet
  affected_packages : Array[@graph.PackagePath]
  invalidations : Array[PageInvalidation]
  warnings : Array[@graph.GraphWarning]
  no_change : Bool
}

///|
pub fn ChangeReport::change_set(self : ChangeReport) -> ChangeSet {
  self.change_set
}

///|
pub fn ChangeReport::affected_packages(
  self : ChangeReport,
) -> ArrayView[@graph.PackagePath] {
  self.affected_packages.clamped_view()
}

///|
pub fn ChangeReport::invalidations(
  self : ChangeReport,
) -> ArrayView[PageInvalidation] {
  self.invalidations.clamped_view()
}

///|
pub fn ChangeReport::warnings(
  self : ChangeReport,
) -> ArrayView[@graph.GraphWarning] {
  self.warnings.clamped_view()
}

///|
pub fn ChangeReport::no_change(self : ChangeReport) -> Bool {
  self.no_change
}

///|
pub fn ChangeReport::has_invalidations(self : ChangeReport) -> Bool {
  self.invalidations.length() > 0
}
