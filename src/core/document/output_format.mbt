// Page output protocol selection (L2-1).
//
// The default protocol is strict PageIr JSON; Markdown is an explicit
// degradation that must be reported honestly (references are not machine
// verified and the state records a distinct protocol version).

///|
/// Output protocol requested for generated pages.
#derive(Eq, Debug)
pub(all) enum OutputFormat {
  /// Strict PageIr JSON validated and rendered by `core/document`.
  PageJson
  /// Explicit legacy Markdown fallback (references are not verified).
  Markdown
}

///|
/// Parse the CLI spelling `json` or `markdown`.
pub fn OutputFormat::parse(
  input : String,
) -> Result[OutputFormat, DocumentError] {
  if input == "json" {
    Ok(PageJson)
  } else if input == "markdown" {
    Ok(Markdown)
  } else {
    Err(InvalidOutputFormat(input))
  }
}

///|
/// Canonical CLI spelling (`json` / `markdown`).
pub fn OutputFormat::to_string(self : OutputFormat) -> String {
  match self {
    PageJson => "json"
    Markdown => "markdown"
  }
}

///|
/// Protocol version recorded in workspace state and page fingerprints.
pub fn OutputFormat::protocol_version(self : OutputFormat) -> String {
  match self {
    PageJson => "page-json@1"
    Markdown => "markdown-fallback@1"
  }
}

///|
/// The canonical PageIr JSON Schema matching the strict parser in `parse.mbt`.
/// This string is exposed both on `ModelRequest.schema` and in the user prompt
/// message because some provider adapters only toggle JSON mode and never
/// forward the schema text.
pub const PAGE_IR_SCHEMA : String = "{\"title\":\"PageIr\",\"type\":\"object\",\"additionalProperties\":false,\"required\":[\"schema_version\",\"page_id\",\"confidence\",\"blocks\"],\"properties\":{\"schema_version\":{\"const\":1},\"page_id\":{\"type\":\"string\",\"minLength\":1},\"confidence\":{\"type\":\"string\",\"enum\":[\"high\",\"medium\",\"low\"]},\"blocks\":{\"type\":\"array\",\"items\":{\"oneOf\":[{\"type\":\"object\",\"additionalProperties\":false,\"required\":[\"type\",\"level\",\"text\"],\"properties\":{\"type\":{\"const\":\"heading\"},\"level\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":6},\"text\":{\"type\":\"string\",\"minLength\":1}}},{\"type\":\"object\",\"additionalProperties\":false,\"required\":[\"type\",\"kind\",\"text\",\"evidence_ids\"],\"properties\":{\"type\":{\"const\":\"claim\"},\"kind\":{\"type\":\"string\",\"enum\":[\"fact\",\"inference\"]},\"text\":{\"type\":\"string\",\"minLength\":1},\"evidence_ids\":{\"type\":\"array\",\"items\":{\"type\":\"string\",\"minLength\":1}}}},{\"type\":\"object\",\"additionalProperties\":false,\"required\":[\"type\",\"text\"],\"properties\":{\"type\":{\"const\":\"paragraph\"},\"text\":{\"type\":\"string\",\"minLength\":1}}}]}}}}"
