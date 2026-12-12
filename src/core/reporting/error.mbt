///|
/// Errors returned by `core/reporting`.
///
/// Expected failures are expressed as `Result[T, ReportingError]`; this package
/// never panics or aborts on caller-supplied input. Variants are comparable
/// (`Eq`) and render a stable diagnostic through `message`, so callers and L0
/// tests can assert on observable outcomes.
#derive(Eq, Debug)
pub enum ReportingError {
  /// A required field is empty or whitespace-only. The payload is the field
  /// name.
  EmptyField(String)
  /// A single-line field contains tab, newline or another control character.
  /// The payload is the field name.
  InvalidText(String)
  /// A count, token total, cost or duration is negative. The payload is the
  /// field name.
  NegativeValue(String)
  /// A count that must be strictly positive is zero. The payload is the field
  /// name.
  ZeroCount(String)
  /// Two phase entries share the same phase name. The payload is the name.
  DuplicatePhase(String)
  /// A page is reported both as written and as failed. The payload is the page
  /// id.
  PageStatusConflict(String)
  /// Aggregating per-item validation counts overflowed `Int32`.
  CountOverflow
  /// An analyzed or skipped coverage path does not exist in the snapshot. The
  /// payload is the path.
  UnknownCoveragePath(String)
  /// An analyzed or skipped coverage path refers to an inventory-ineligible
  /// entry. The payload is the path.
  IneligibleCoveragePath(String)
  /// The same coverage path was skipped twice with different reasons. The
  /// payload is the path.
  DuplicateSkipReason(String)
  /// A manifest carries a `schema_version` that this package does not support.
  /// The payload is the observed version.
  UnsupportedSchemaVersion(Int32)
  /// A page id is not a repository-relative path shape (absolute, drive-letter,
  /// UNC, backslash, empty or dot segment, or raw HTML delimiters). The payload
  /// is the offending page id.
  InvalidPageId(String)
  /// A repository URL carries user-info credentials (`user:token@host`) or a
  /// credential-bearing query/fragment parameter.
  ///
  /// The variant deliberately carries **no payload**: diagnostics must never
  /// echo a credential-bearing URL into logs, reports or events.
  CredentialInUrl
  /// `index_mode` and `embedding_model` disagree (`hybrid` requires an
  /// embedding model, `bm25` must not carry one). The payload is the mode.
  InconsistentIndexMode(String)
  /// A scope manifest violates one of its structural invariants. The payload is
  /// a stable description of the violation.
  InvalidScope(String)
  /// The same page id appears twice in `pages.page_outcomes`. The payload is
  /// the page id.
  DuplicatePageOutcome(String)
}

///|
/// Stable, human-readable diagnostic for `ReportingError`.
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
