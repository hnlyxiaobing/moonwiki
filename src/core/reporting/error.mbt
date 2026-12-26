///|
#derive(Eq, Debug)
pub enum ReportingError {
  EmptyField(String)
  InvalidText(String)
  NegativeValue(String)
  ZeroCount(String)
  DuplicatePhase(String)
  PageStatusConflict(String)
  CountOverflow
  UnknownCoveragePath(String)
  IneligibleCoveragePath(String)
  DuplicateSkipReason(String)
  UnsupportedSchemaVersion(Int32)
  InvalidPageId(String)
  CredentialInUrl
  InconsistentIndexMode(String)
  InvalidScope(String)
  DuplicatePageOutcome(String)
}

///|
pub fn ReportingError::message(self : ReportingError) -> String {
  match self {
    EmptyField(field) => "field must not be empty: " + field
    InvalidText(field) => "field contains control characters: " + field
    NegativeValue(field) => "value must not be negative: " + field
    ZeroCount(field) => "count must be positive: " + field
    DuplicatePhase(phase) => "duplicate phase entry: " + phase
    PageStatusConflict(page) => "page is both written and failed: " + page
    InvalidPageId(page) => "page id is not a repository-relative path: " + page
    CountOverflow => "validation count exceeds the supported range"
    UnknownCoveragePath(path) => "coverage path is not in the snapshot: " + path
    IneligibleCoveragePath(path) => "coverage path is not eligible: " + path
    DuplicateSkipReason(path) => "path has conflicting skip reasons: " + path
    UnsupportedSchemaVersion(version) =>
      "unsupported schema_version: " + version.to_string()
    CredentialInUrl => "repo_url must not contain credentials"
    InconsistentIndexMode(mode) =>
      "embedding_model does not match index_mode: " + mode
    InvalidScope(detail) => "invalid scope manifest: " + detail
    DuplicatePageOutcome(page) => "duplicate page outcome: " + page
  }
}
