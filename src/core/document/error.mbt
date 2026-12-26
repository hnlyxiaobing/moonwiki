///|
#derive(Eq, Debug)
pub enum DocumentError {
  JsonSyntax(String)
  JsonDuplicateKey(String)
  JsonType(String)
  MissingField(String)
  UnknownField(String)
  UnsupportedSchemaVersion(Int32)
  EmptyPageId
  InvalidPageId(String)
  InvalidConfidence(String)
  UnknownBlockType(String)
  HeadingLevelOutOfRange(Int32)
  InvalidClaimKind(String)
  InvalidCalloutKind(String)
  InvalidTableShape(String)
  EmptyText(String)
  InvalidText(String)
  InvalidEvidenceId(String)
  EmptyTitle
  InvalidSlug(String)
  EmptyGeneratedAt
  EmptyCommit
  EmptyModel
  EmptyLanguage
  InvalidLinkMode(String)
  InvalidOutputFormat(String)
  RemoteLinkRequiresCommit
  UnsafeLink(String)
  MermaidEmpty
  MermaidUnsupportedKind(String)
  MermaidForbidden(String)
}

///|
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
fn safe_field_suffix(prefix : String, path : String) -> String {
  let name = trailing_field_name(path)
  if name.length() > 0 && page_ir_field_name_is_schema_field(name) {
    prefix + ":" + name
  } else {
    prefix
  }
}

///|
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
