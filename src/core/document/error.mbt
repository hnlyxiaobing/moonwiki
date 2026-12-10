///|
/// Errors returned by `core/document` parsing and rendering.
///
/// Expected failures are always expressed as `Result[T, DocumentError]`; this
/// package never panics or aborts on model-supplied input. Variants are
/// comparable (`Eq`) and render a stable diagnostic via `message`, so callers
/// and L0 tests can assert on observable outcomes.
#derive(Eq, Debug)
pub enum DocumentError {
  /// The input is not valid JSON. The payload carries a byte offset.
  JsonSyntax(String)
  /// A JSON object repeated the same key; payload is the key name.
  JsonDuplicateKey(String)
  /// A field has the wrong JSON type. The payload names the field and the
  /// expected type.
  JsonType(String)
  /// A required field is missing. The payload is the field path.
  MissingField(String)
  /// An object carries a field that the schema does not allow. The payload is
  /// the fully qualified field path.
  UnknownField(String)
  /// `schema_version` is present but is not the supported version `1`.
  UnsupportedSchemaVersion(Int32)
  /// `page_id` was empty.
  EmptyPageId
  /// `confidence` is not one of `high`, `medium` or `low`.
  InvalidConfidence(String)
  /// A block object has an unsupported `type` value.
  UnknownBlockType(String)
  /// A heading `level` is outside the closed range `1..=6`.
  HeadingLevelOutOfRange(Int32)
  /// A claim `kind` is neither `fact` nor `inference`.
  InvalidClaimKind(String)
  /// A required text field was empty. The payload is the field path.
  EmptyText(String)
  /// A text field contains control characters or is otherwise not renderable
  /// as a single line. The payload is the field path.
  InvalidText(String)
  /// An `evidence_ids` entry is empty or carries control characters. The
  /// payload is the field path.
  InvalidEvidenceId(String)
  /// `RenderContext.title` was empty.
  EmptyTitle
  /// `RenderContext.slug` is not a valid repository-relative path. The payload
  /// is the underlying `ModelError` message.
  InvalidSlug(String)
  /// `RenderContext.generated_at` was empty.
  EmptyGeneratedAt
  /// `RenderContext.commit` was empty.
  EmptyCommit
  /// `RenderContext.model` was empty.
  EmptyModel
  /// `RenderContext.language` was empty.
  EmptyLanguage
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn DocumentError::message(self : DocumentError) -> String {
  match self {
    JsonSyntax(detail) => "invalid JSON: " + detail
    JsonDuplicateKey(key) => "duplicate JSON object key: " + key
    JsonType(detail) => "JSON type mismatch: " + detail
    MissingField(path) => "missing required field: " + path
    UnknownField(path) => "unknown field: " + path
    UnsupportedSchemaVersion(version) =>
      "unsupported schema_version: " + version.to_string()
    EmptyPageId => "page_id must not be empty"
    InvalidConfidence(value) =>
      "confidence must be one of high, medium, low; got: " + value
    UnknownBlockType(value) => "unknown block type: " + value
    HeadingLevelOutOfRange(level) =>
      "heading level must be in 1..=6; got: " + level.to_string()
    InvalidClaimKind(value) =>
      "claim kind must be fact or inference; got: " + value
    EmptyText(path) => "text must not be empty: " + path
    InvalidText(path) => "text must be a single printable line: " + path
    InvalidEvidenceId(path) => "evidence id must be non-empty: " + path
    EmptyTitle => "frontmatter title must not be empty"
    InvalidSlug(detail) => "frontmatter slug is invalid: " + detail
    EmptyGeneratedAt => "frontmatter generated_at must not be empty"
    EmptyCommit => "frontmatter commit must not be empty"
    EmptyModel => "frontmatter model must not be empty"
    EmptyLanguage => "frontmatter language must not be empty"
  }
}
