// Page output protocol selection (L2-1).
//
// Strict PageIr JSON is the sole publishable protocol (ADR-010): pages are
// rendered by the system template and audited on the actual Markdown before
// publication. The Markdown enum variant is kept only for source compatibility
// and legacy state recognition; generation rejects it before any model call,
// and Markdown exists only as the rendering product of PageJson.

///|
/// Version token of the citation rendering contract (ADR-010 §G).
///
/// It is part of the page protocol version, the generation policy hash and
/// the page fingerprint, so artifacts rendered before the citation provenance
/// hardening can never be reused silently as if they were current.
pub let citation_render_contract_version : String = "citation-render@1"

///|
/// Version token of the page structure contract (ADR-013/ADR-014, C2).
///
/// The system now injects the dependency/file system diagram into the anchored
/// required section (ADR-008 C2); the structure token is part of the protocol
/// version, generation policy hash and per-page fingerprint so states written
/// under the old `page-json@1+citation-render@1` token are never carried
/// forward silently.
pub let structure_version : String = "structure@2"

///|
/// Output protocol requested for generated pages.
#derive(Eq, Debug)
pub(all) enum OutputFormat {
  /// Strict PageIr JSON validated and rendered by `core/document`.
  PageJson
  /// Retired standalone Markdown protocol (ADR-010 §B): retained for source
  /// compatibility and legacy state recognition only; generation rejects it and
  /// Markdown is never published without the PageJson render + audit chain.
  Markdown
}

///|
/// Lexically parse the CLI spelling `json` or `markdown`.
///
/// `markdown` still parses so old state and legacy flags remain recognisable,
/// but the api/CLI policy layer rejects it as a generation protocol (ADR-010 §B).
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
///
/// `PageJson` combines the PageIr schema version (`page-json@1`) with the
/// citation rendering contract version (`citation-render@1`) and the page
/// structure version (`structure@2`, ADR-013/ADR-014); `Markdown` keeps its
/// historical `markdown-fallback@1` value so old state can still be recognised
/// and invalidated.
pub fn OutputFormat::protocol_version(self : OutputFormat) -> String {
  match self {
    PageJson =>
      "page-json@1+" +
      citation_render_contract_version +
      "+" +
      structure_version
    Markdown => "markdown-fallback@1"
  }
}

///|
/// The canonical PageIr JSON Schema matching the strict parser in `parse.mbt`.
/// This string is exposed both on `ModelRequest.schema` and in the user prompt
/// message because some provider adapters only toggle JSON mode and never
/// forward the schema text.
pub const PAGE_IR_SCHEMA : String = "{\"title\":\"PageIr\",\"type\":\"object\",\"additionalProperties\":false,\"required\":[\"schema_version\",\"page_id\",\"confidence\",\"blocks\"],\"properties\":{\"" +
  "schema_version\":{\"const\":1},\"page_id\":{\"type\":\"string\",\"minLength\":1},\"confidence\":{\"type\":\"string\",\"enum\":[\"high\",\"medium\",\"low\"]},\"blocks\"" +
  ":{\"type\":\"array\",\"items\":{\"oneOf\":[{\"type\":\"object\",\"additionalProperties\":false,\"required\":[\"type\",\"level\",\"text\"],\"properties\":{\"type\":{\"c" +
  "onst\":\"heading\"},\"level\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":6},\"text\":{\"type\":\"string\",\"minLength\":1}}},{\"type\":\"object\",\"additionalPro" +
  "perties\":false,\"required\":[\"type\",\"kind\",\"text\",\"evidence_ids\"],\"properties\":{\"type\":{\"const\":\"claim\"},\"kind\":{\"type\":\"string\",\"enum\":[\"fact" +
  "\",\"inference\"]},\"text\":{\"type\":\"string\",\"minLength\":1},\"evidence_ids\":{\"type\":\"array\",\"items\":{\"type\":\"string\",\"minLength\":1}}}},{\"type\":\"ob" +
  "ject\",\"additionalProperties\":false,\"required\":[\"type\",\"text\"],\"properties\":{\"type\":{\"const\":\"paragraph\"},\"text\":{\"type\":\"string\",\"minLength\"" +
  ":1}}},{\"type\":\"object\",\"additionalProperties\":false,\"required\":[\"type\",\"source\",\"evidence_ids\"],\"properties\":{\"type\":{\"const\":\"mermaid\"},\"so" +
  "urce\":{\"type\":\"string\",\"minLength\":1},\"evidence_ids\":{\"type\":\"array\",\"items\":{\"type\":\"string\",\"minLength\":1}}}},{\"type\":\"object\",\"additional" +
  "Properties\":false,\"required\":[\"type\",\"headers\",\"rows\",\"evidence_ids\"],\"properties\":{\"type\":{\"const\":\"table\"},\"headers\":{\"type\":\"array\",\"minI" +
  "tems\":1,\"items\":{\"type\":\"string\",\"minLength\":1}},\"rows\":{\"type\":\"array\",\"items\":{\"type\":\"array\",\"items\":{\"type\":\"string\"}}},\"evidence_ids\":{" +
  "\"type\":\"array\",\"items\":{\"type\":\"string\",\"minLength\":1}}}},{\"type\":\"object\",\"additionalProperties\":false,\"required\":[\"type\",\"language\",\"text\"" +
  ",\"evidence_ids\"],\"properties\":{\"type\":{\"const\":\"code\"},\"language\":{\"type\":\"string\"},\"text\":{\"type\":\"string\",\"minLength\":1},\"evidence_ids\":{\"" +
  "type\":\"array\",\"items\":{\"type\":\"string\",\"minLength\":1}}}},{\"type\":\"object\",\"additionalProperties\":false,\"required\":[\"type\",\"ordered\",\"items\"," +
  "\"evidence_ids\"],\"properties\":{\"type\":{\"const\":\"list\"},\"ordered\":{\"type\":\"boolean\"},\"items\":{\"type\":\"array\",\"minItems\":1,\"items\":{\"type\":\"str" +
  "ing\",\"minLength\":1}},\"evidence_ids\":{\"type\":\"array\",\"items\":{\"type\":\"string\",\"minLength\":1}}}},{\"type\":\"object\",\"additionalProperties\":false" +
  ",\"required\":[\"type\",\"kind\",\"text\",\"evidence_ids\"],\"properties\":{\"type\":{\"const\":\"callout\"},\"kind\":{\"type\":\"string\",\"enum\":[\"note\",\"warning\"," +
  "\"inference\"]},\"text\":{\"type\":\"string\",\"minLength\":1},\"evidence_ids\":{\"type\":\"array\",\"items\":{\"type\":\"string\",\"minLength\":1}}}},{\"type\":\"obje" +
  "ct\",\"additionalProperties\":false,\"required\":[\"type\"],\"properties\":{\"type\":{\"const\":\"toc\"}}},{\"type\":\"object\",\"additionalProperties\":false,\"r" +
  "equired\":[\"type\",\"evidence_ids\"],\"properties\":{\"type\":{\"const\":\"citation\"},\"evidence_ids\":{\"type\":\"array\",\"minItems\":1,\"items\":{\"type\":\"stri" +
  "ng\",\"minLength\":1}}}}]}}}}"
