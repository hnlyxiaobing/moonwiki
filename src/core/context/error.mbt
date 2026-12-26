///|
#derive(Eq, Debug)
pub enum ContextError {
  MissingEvidenceId
  EvidenceNotWhitelisted(String)
  DangerousJavaScript(String)
  DangerousScriptTag(String)
  ForbiddenConfigPath(String)
  RestrictedMermaid(String)
  InvalidPromptVersion(String)
  ForbiddenParameterValue(String)
}

///|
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
