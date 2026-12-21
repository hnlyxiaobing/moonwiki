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
  /// `page_id` is not a valid repository-relative path shape. The payload is
  /// the underlying `ModelError` message.
  InvalidPageId(String)
  /// `confidence` is not one of `high`, `medium` or `low`.
  InvalidConfidence(String)
  /// A block object has an unsupported `type` value. The payload is the value
  /// followed by its block path (for example `html (at blocks[0])`).
  UnknownBlockType(String)
  /// A heading `level` is outside the closed range `1..=6`.
  HeadingLevelOutOfRange(Int32)
  /// A claim `kind` is neither `fact` nor `inference`. The payload is the value
  /// followed by its field path (for example `guess (at blocks[1].kind)`).
  InvalidClaimKind(String)
  /// A callout `kind` is neither `note`, `warning` nor `inference`. The payload
  /// is the value followed by its field path.
  InvalidCalloutKind(String)
  /// A table row width does not match the header width, or the header list is
  /// empty. The payload is the field path.
  InvalidTableShape(String)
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
  /// A source-link mode is not one of `relative`, `remote` or `none`.
  InvalidLinkMode(String)
  /// An output format is not one of `json` or `markdown`.
  InvalidOutputFormat(String)
  /// `remote` source links require the caller-resolved commit.
  RemoteLinkRequiresCommit
  /// A link target is unsafe: it is empty, carries control characters or raw
  /// HTML, is protocol-relative, or uses a scheme other than `http`/`https`
  /// (for example `javascript:` or `data:`). The payload carries the detail.
  UnsafeLink(String)
  /// A Mermaid source had no non-blank line.
  MermaidEmpty
  /// The Mermaid diagram kind is outside the five supported kinds. The payload
  /// is the first token of the source.
  MermaidUnsupportedKind(String)
  /// A Mermaid source contains a forbidden construct (`click`, a directive,
  /// a callback/href token, a `javascript:`/`data:` URI or raw HTML). The
  /// payload names the construct.
  MermaidForbidden(String)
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
    InvalidPageId(detail) => "page_id is not a valid path shape: " + detail
    InvalidConfidence(value) =>
      "confidence must be one of high, medium, low; got: " + value
    UnknownBlockType(value) => "unknown block type: " + value
    HeadingLevelOutOfRange(level) =>
      "heading level must be in 1..=6; got: " + level.to_string()
    InvalidClaimKind(value) =>
      "claim kind must be fact or inference; got: " + value
    InvalidCalloutKind(value) =>
      "callout kind must be note, warning or inference; got: " + value
    InvalidTableShape(path) =>
      "table must have a non-empty header and rectangular rows: " + path
    EmptyText(path) => "text must not be empty: " + path
    InvalidText(path) => "text must be a single printable line: " + path
    InvalidEvidenceId(detail) => "invalid evidence id: " + detail
    EmptyTitle => "frontmatter title must not be empty"
    InvalidSlug(detail) => "frontmatter slug is invalid: " + detail
    EmptyGeneratedAt => "frontmatter generated_at must not be empty"
    EmptyCommit => "frontmatter commit must not be empty"
    EmptyModel => "frontmatter model must not be empty"
    EmptyLanguage => "frontmatter language must not be empty"
    InvalidLinkMode(value) =>
      "source link mode must be relative, remote or none; got: " + value
    InvalidOutputFormat(value) =>
      "output format must be json or markdown; got: " + value
    RemoteLinkRequiresCommit =>
      "remote source links require the resolved commit"
    UnsafeLink(detail) => "unsafe link: " + detail
    MermaidEmpty => "mermaid diagram must not be empty"
    MermaidUnsupportedKind(kind) =>
      "mermaid diagram kind is not supported: " + kind
    MermaidForbidden(detail) => "mermaid construct is not allowed: " + detail
  }
}

///|
/// Last path segment after the final `.` (empty when there is none).
fn trailing_field_name(path : String) -> String {
  let mut last = -1
  let mut i = 0
  while i < path.length() {
    if path.at(i).to_int() == 46 {
      last = i
    }
    i = i + 1
  }
  if last >= 0 && last + 1 < path.length() {
    path[last + 1:path.length()].to_owned()
  } else {
    ""
  }
}

///|
/// Attach a schema field suffix only when the trailing path segment is one of
/// our own schema field names, so model-supplied text is never echoed.
fn safe_field_suffix(prefix : String, path : String) -> String {
  let name = trailing_field_name(path)
  if name.length() > 0 && page_ir_field_name_is_schema_field(name) {
    prefix + ":" + name
  } else {
    prefix
  }
}

///|
/// Stable, content-free diagnostic code for a parse failure (ADR-024).
///
/// The code names only fixed categories and schema field names from the
/// canonical block contract; model-supplied text, paths and arbitrary unknown
/// keys are never echoed.
pub fn DocumentError::diagnostic_code(self : DocumentError) -> String {
  match self {
    JsonSyntax(_) => "json-syntax"
    JsonDuplicateKey(_) => "duplicate-key"
    JsonType(_) => "json-type"
    MissingField(path) => safe_field_suffix("missing-field", path)
    UnknownField(path) => safe_field_suffix("unknown-field", path)
    UnsupportedSchemaVersion(_) => "unsupported-schema-version"
    EmptyPageId | InvalidPageId(_) => "invalid-page-id"
    InvalidConfidence(_) => "invalid-confidence"
    UnknownBlockType(_) => "unknown-block-type"
    HeadingLevelOutOfRange(_) => "heading-level"
    InvalidClaimKind(_) => "invalid-claim-kind"
    InvalidCalloutKind(_) => "invalid-callout-kind"
    InvalidTableShape(_) => "invalid-table-shape"
    EmptyText(path) => safe_field_suffix("empty-text", path)
    InvalidText(path) => safe_field_suffix("invalid-text", path)
    InvalidEvidenceId(_) => "invalid-evidence-id"
    MermaidEmpty | MermaidUnsupportedKind(_) | MermaidForbidden(_) =>
      "invalid-mermaid"
    EmptyTitle
    | InvalidSlug(_)
    | EmptyGeneratedAt
    | EmptyCommit
    | EmptyModel
    | EmptyLanguage
    | InvalidLinkMode(_)
    | InvalidOutputFormat(_)
    | RemoteLinkRequiresCommit
    | UnsafeLink(_) => "invalid-document"
  }
}
