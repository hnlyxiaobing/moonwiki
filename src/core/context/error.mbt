///|
/// Errors returned by `core:context@v1`.
///
/// Every fallible public function returns `Result[_, ContextError]`; no
/// function in this package panics or aborts on caller-supplied input.
/// Variants are comparable (`Eq`) and render a stable, human-readable
/// diagnostic through `message`, so callers and L0 tests can assert on
/// observable outcomes.
#derive(Eq, Debug)
pub enum ContextError {
  /// An evidence item is missing its evidence_id (empty string).
  MissingEvidenceId
  /// The requested evidence_id is not present in the caller-supplied
  /// whitelist mapping.
  EvidenceNotWhitelisted(String)
  /// An evidence item carries text that contains a `javascript:` URI.
  DangerousJavaScript(String)
  /// An evidence item carries a bare `<script>` tag.
  DangerousScriptTag(String)
  /// An evidence item references a `.moonwiki.toml` path entry, which the
  /// redline forbids.
  ForbiddenConfigPath(String)
  /// An evidence item carries a Mermaid diagram kind outside the allowlist.
  RestrictedMermaid(String)
  /// The prompt template version is malformed (not `v` followed by a positive
  /// integer).
  InvalidPromptVersion(String)
  /// A prompt parameter value carries forbidden content.
  ForbiddenParameterValue(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn ContextError::message(self : ContextError) -> String {
  match self {
    MissingEvidenceId => "evidence item must carry a non-empty evidence_id"
    EvidenceNotWhitelisted(id) =>
      "evidence_id is not in the caller-supplied whitelist: " + id
    DangerousJavaScript(snippet) =>
      "evidence contains a dangerous javascript: URI: " + snippet
    DangerousScriptTag(snippet) =>
      "evidence contains a bare <script> tag: " + snippet
    ForbiddenConfigPath(path) =>
      "evidence references forbidden .moonwiki.toml path: " + path
    RestrictedMermaid(kind) =>
      "evidence contains a restricted Mermaid diagram kind: " + kind
    InvalidPromptVersion(version) =>
      "prompt template version is malformed: " + version
    ForbiddenParameterValue(key) =>
      "prompt parameter carries forbidden content: " + key
  }
}
