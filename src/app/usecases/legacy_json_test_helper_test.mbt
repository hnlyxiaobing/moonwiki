// Test-only PageJson adapter for the app legacy fixtures (ADR-010 §B test
// migration). This file lives ONLY in the blackbox test target (suffix
// `_test.mbt`): it never compiles into product code and never changes the
// production protocol.
//
// Purpose:
//   * The retired Markdown fixture protocol is gone: generate/update only
//     publish strict PageIr JSON rendered by the system template, then audited
//     by `validate_rendered_citations`.
//   * `CompatModel` wraps a scripted response queue and converts plain
//     Markdown script bodies into contract-compliant PageIr JSON grounded in
//     the evidence ids actually offered by that request prompt. Script bodies
//     that already start with `{` (JSON fixtures, forged/malformed JSON cases)
//     pass through untouched, so gate/withhold tests keep their exact shape.
//   * `LegacyBlocksModel` / `LegacyMermaidModel` build PageJson pages with
//     explicit model-supplied blocks so the security/audit tests can inject
//     unsafe text, raw anchors or Mermaid sources while still satisfying the
//     page contract.
//
// The adapter is deterministic and offline: no clock, RNG, network or file IO.

// ---------------------------------------------------------------------------
// JSON string escaping
// ---------------------------------------------------------------------------

///|
fn legacy_hex2(code : Int32) -> String {
  let digits : Array[String] = [
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f",
  ]
  digits[code / 16] + digits[code % 16]
}

///|
/// Escape one string for a JSON string literal. Control characters below 0x20
/// are emitted as `\u00XX` (NUL stays `\u0000`) so the strict PageIr parser
/// still sees and rejects them instead of silently laundering control text.
fn legacy_json_escape(s : String) -> String {
  let mut out = ""
  for c in s {
    let code = c.to_int()
    if c == '\\' {
      out = out + "\\\\"
    } else if c == '"' {
      out = out + "\\\""
    } else if code == 10 {
      out = out + "\\n"
    } else if code == 13 {
      out = out + "\\r"
    } else if code == 9 {
      out = out + "\\t"
    } else if code < 32 || (code >= 127 && code <= 159) {
      out = out + "\\u00" + legacy_hex2(code)
    } else {
      out = out + c.to_string()
    }
  }
  out
}

// ---------------------------------------------------------------------------
// Request prompt inspection
// ---------------------------------------------------------------------------

///|
/// The user message of a request (empty when the request has no user message).
fn legacy_prompt_user(request : @spi.ModelRequest) -> String {
  if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
}

///|
/// Extract distinct `(path, first evidence id)` bindings from the fenced
/// evidence headers in a rendered user prompt, preserving prompt order.
fn legacy_evidence_bindings(user : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for raw in user.split("\n") {
    let line = raw.to_owned()
    if !line.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
      continue
    }
    let mut id = ""
    let mut path = ""
    for part in line.split(" ") {
      let token = part.to_owned()
      if token.has_prefix("id=") {
        id = token[3:token.length()].to_owned()
      } else if token.has_prefix("path=") {
        path = token[5:token.length()].to_owned()
      }
    }
    if id.length() == 0 || path.length() == 0 {
      continue
    }
    let mut seen = false
    for pair in out {
      if pair.0 == path {
        seen = true
        break
      }
    }
    if !seen {
      out.push((path, id))
    }
  }
  out
}

///|
/// The package root named by the request prompt ("" for the repository root).
fn legacy_prompt_package_root(user : String) -> String {
  let prefix = "Generate the wiki page for package: "
  if !user.has_prefix(prefix) {
    return ""
  }
  let rest = user[prefix.length():user.length()]
  let mut i = 0
  while i < rest.length() && rest.at(i).to_int() != 10 {
    i = i + 1
  }
  rest[:i].to_owned()
}

///|
/// Document kind for one request: repository root -> Overview, an Architecture
/// page kind -> Architecture, everything else -> Module (mirrors core:plan).
fn legacy_prompt_doc_kind(user : String) -> String {
  let root = legacy_prompt_package_root(user)
  if root.length() == 0 {
    "overview"
  } else if user.contains("Page kind: Architecture") {
    "architecture"
  } else {
    "module"
  }
}

///|
fn legacy_required_sections(doc_kind : String) -> Array[String] {
  if doc_kind == "overview" {
    ["项目概览", "核心组件", "快速开始"]
  } else if doc_kind == "architecture" {
    ["架构概览", "组件边界", "依赖方向", "关键流程"]
  } else {
    [
      "定位与职责", "文件与符号", "依赖与被依赖", "关键流程",
      "常见改动点", "排障",
    ]
  }
}

///|
/// Padding beyond the DocKind minimum (Overview 1500 / Architecture 8000 /
/// Module 4000) so a converted page clears the contract length check with
/// margin even after placeholders/citation text are accounted for.
fn legacy_padding_chars(doc_kind : String) -> Int32 {
  if doc_kind == "overview" {
    1700
  } else if doc_kind == "architecture" {
    8400
  } else {
    4400
  }
}

///|
fn legacy_default_title(user : String) -> String {
  let root = legacy_prompt_package_root(user)
  if root.length() == 0 {
    "Overview"
  } else if legacy_prompt_doc_kind(user) == "architecture" {
    "Architecture"
  } else {
    root
  }
}

// ---------------------------------------------------------------------------
// PageIr JSON block builders
// ---------------------------------------------------------------------------

///|
fn legacy_block_heading(level : Int32, text : String) -> String {
  "{\"type\":\"heading\",\"level\":" +
  level.to_string() +
  ",\"text\":\"" +
  legacy_json_escape(text) +
  "\"}"
}

///|
fn legacy_block_paragraph(text : String) -> String {
  "{\"type\":\"paragraph\",\"text\":\"" + legacy_json_escape(text) + "\"}"
}

///|
fn legacy_block_claim(text : String, evidence_id : String) -> String {
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"" +
  legacy_json_escape(text) +
  "\",\"evidence_ids\":[\"" +
  legacy_json_escape(evidence_id) +
  "\"]}"
}

///|
fn legacy_block_mermaid(source : String, evidence_id : String) -> String {
  "{\"type\":\"mermaid\",\"source\":\"" +
  legacy_json_escape(source) +
  "\",\"evidence_ids\":[\"" +
  legacy_json_escape(evidence_id) +
  "\"]}"
}

///|
fn legacy_block_code(
  language : String,
  text : String,
  evidence_ids : Array[String],
) -> String {
  let mut ids = ""
  let mut i = 0
  while i < evidence_ids.length() {
    if i > 0 {
      ids = ids + ","
    }
    ids = ids + "\"" + legacy_json_escape(evidence_ids[i]) + "\""
    i = i + 1
  }
  "{\"type\":\"code\",\"language\":\"" +
  legacy_json_escape(language) +
  "\",\"text\":\"" +
  legacy_json_escape(text) +
  "\",\"evidence_ids\":[" +
  ids +
  "]}"
}

// ---------------------------------------------------------------------------
// Contract-compliant PageJson builder
// ---------------------------------------------------------------------------

///|
/// Build a strict PageIr JSON page for `user` with `intro_blocks` placed at
/// the start of the first required section, fact claims citing every distinct
/// evidence binding, a short paragraph per remaining required section and
/// contract padding in the last required section. The H1 is `title`.
fn legacy_json_page_build(
  user : String,
  title : String,
  intro_blocks : Array[String],
  include_claims~ : Bool = true,
) -> String {
  let doc_kind = legacy_prompt_doc_kind(user)
  let sections = legacy_required_sections(doc_kind)
  let bindings = legacy_evidence_bindings(user)
  let blocks : Array[String] = []
  blocks.push(legacy_block_heading(1, title))
  let mut section_index = 0
  let per_section_pad = if sections.length() > 0 {
    legacy_padding_chars(doc_kind) / sections.length()
  } else {
    0
  }
  while section_index < sections.length() {
    let section = sections[section_index]
    blocks.push(legacy_block_heading(2, section))
    if section_index == 0 {
      if intro_blocks.length() > 0 {
        for extra in intro_blocks {
          blocks.push(extra)
        }
      } else {
        blocks.push(legacy_block_paragraph("本节内容基于页面证据。"))
      }
      if include_claims {
        let mut cited = 0
        for pair in bindings {
          blocks.push(
            legacy_block_claim(
              "来源依据 " + (cited + 1).to_string() + "。",
              pair.1,
            ),
          )
          cited = cited + 1
        }
      }
    } else {
      blocks.push(legacy_block_paragraph(section + "相关说明。"))
    }
    // ADR-012 §D: every required section needs real content, so the padding
    // is spread across all sections instead of concentrating in the last one.
    if per_section_pad > 0 {
      blocks.push(legacy_block_paragraph("x".repeat(per_section_pad)))
    }
    section_index = section_index + 1
  }
  let mut body = ""
  let mut i = 0
  while i < blocks.length() {
    if i > 0 {
      body = body + ","
    }
    body = body + blocks[i]
    i = i + 1
  }
  let page_id = if doc_kind == "overview" {
    "overview"
  } else if doc_kind == "architecture" {
    "architecture"
  } else {
    "module"
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  page_id +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  body +
  "]}"
}

///|
/// Build a contract-compliant PageJson page with explicit model blocks in the
/// first required section (and claims citing every available evidence binding).
fn legacy_json_page_with_blocks(
  user : String,
  blocks : Array[String],
) -> String {
  legacy_json_page_build(user, legacy_default_title(user), blocks)
}

///|
/// Convert a legacy Markdown script body into a contract-compliant PageJson
/// page for `user`. JSON bodies (trimmed prefix `{`) are returned untouched
/// so malformed/forged JSON fixture cases keep their exact payload.
///
/// The first `# ` heading becomes the H1; every non-heading non-empty line is
/// preserved as a paragraph at the start of the first required section (so
/// security/audit fixtures can inject model prose, which ADR-018 synthesis
/// summaries never read); evidence bindings become fact claims; the rest of
/// the skeleton is filled deterministically.
fn legacy_json_page_from_markdown(user : String, markdown : String) -> String {
  let trimmed = markdown.trim().to_owned()
  if trimmed.has_prefix("{") {
    return markdown
  }
  let lines = markdown.split("\n").collect()
  let mut title = ""
  let intro : Array[String] = []
  for raw in lines {
    let line = raw.trim().to_owned()
    if line.length() == 0 {
      continue
    }
    if line.has_prefix("# ") {
      if title.length() == 0 {
        let candidate = line[2:line.length()].trim().to_owned()
        if candidate.length() > 0 {
          title = candidate
        }
      }
      continue
    }
    if line.has_prefix("#") {
      continue
    }
    intro.push(legacy_block_paragraph(line))
  }
  if title.length() == 0 {
    title = legacy_default_title(user)
  }
  legacy_json_page_build(user, title, intro)
}

// ---------------------------------------------------------------------------
// CompatModel: legacy Markdown script queue converted to PageJson
// ---------------------------------------------------------------------------

///|
/// Offline provider mirroring `RecordingModelProvider` semantics (script queue,
/// recorded requests, explicit script-exhausted failure) while converting
/// non-JSON scripted bodies into contract-compliant PageJson for the request.
struct CompatModel {
  caps : @spi.ModelCapabilities
  scripted : Array[@spi.ModelResponse]
  cursor : Array[Int32]
  recorded : Array[@spi.ModelRequest]
}

///|
fn CompatModel::make(
  caps : @spi.ModelCapabilities,
  scripted : Array[@spi.ModelResponse],
) -> CompatModel {
  CompatModel::{ caps, scripted, cursor: [0], recorded: [], }
}

///|
fn CompatModel::recorded_count(self : CompatModel) -> Int32 {
  self.recorded.length()
}

///|
fn CompatModel::recorded_requests(
  self : CompatModel,
) -> ArrayView[@spi.ModelRequest] {
  self.recorded.clamped_view()
}

///|
fn CompatModel::scripted_remaining(self : CompatModel) -> Int32 {
  let remaining = self.scripted.length() - self.cursor[0]
  if remaining < 0 {
    0
  } else {
    remaining
  }
}

///|
fn CompatModel::capabilities(self : CompatModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CompatModel with fn capabilities(self : CompatModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CompatModel with fn[T : @spi.CancellationToken] complete(
  self : CompatModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.recorded.push(request)
  if self.cursor[0] >= self.scripted.length() {
    return Err(
      @spi.SpiError::ScriptExhausted("no scripted model response remaining"),
    )
  }
  let response = self.scripted[self.cursor[0]]
  self.cursor[0] = self.cursor[0] + 1
  let raw = response.text()
  let converted = if raw.trim().to_owned().has_prefix("{") {
    raw
  } else {
    legacy_json_page_from_markdown(legacy_prompt_user(request), raw)
  }
  Ok(
    @spi.ModelResponse::make(
      converted,
      response.finish_reason(),
      response.usage(),
      response.usage_estimated(),
    ),
  )
}

// ---------------------------------------------------------------------------
// Explicit-block providers for security / audit / Mermaid migrations
// ---------------------------------------------------------------------------

///|
fn legacy_model_response(body : String) -> @spi.ModelResponse {
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(value) => value
    Err(_) => abort("legacy fixture usage must be valid")
  }
  @spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false)
}

///|
/// Provider returning a PageJson page whose first required section carries the
/// supplied explicit blocks. With `first_only`, later calls receive a clean
/// contract-compliant page (used to leave a clean sibling for partial reports).
struct LegacyBlocksModel {
  caps : @spi.ModelCapabilities
  blocks : Array[String]
  first_only : Bool
  calls : Array[Int32]
  recorded : Array[@spi.ModelRequest]
  first_key : Array[String]
}

///|
fn LegacyBlocksModel::make(
  caps : @spi.ModelCapabilities,
  blocks : Array[String],
) -> LegacyBlocksModel {
  LegacyBlocksModel::{
    caps,
    blocks,
    first_only: false,
    calls: [0],
    recorded: [],
    first_key: [""],
  }
}

///|
fn LegacyBlocksModel::make_first_only(
  caps : @spi.ModelCapabilities,
  blocks : Array[String],
) -> LegacyBlocksModel {
  LegacyBlocksModel::{
    caps,
    blocks,
    first_only: true,
    calls: [0],
    recorded: [],
    first_key: [""],
  }
}

///|
fn LegacyBlocksModel::recorded_requests(
  self : LegacyBlocksModel,
) -> ArrayView[@spi.ModelRequest] {
  self.recorded.clamped_view()
}

///|
impl @spi.ModelProvider for LegacyBlocksModel with fn capabilities(
  self : LegacyBlocksModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for LegacyBlocksModel with fn[
  T : @spi.CancellationToken,
] complete(self : LegacyBlocksModel, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let user = legacy_prompt_user(request)
  self.recorded.push(request)
  // ADR-022: first_only keeps the supplied blocks for the first page across
  // adaptive correction retries; later pages stay clean.
  let key = test_page_key(user)
  if self.first_key[0].length() == 0 {
    self.first_key[0] = key
  }
  let first_page = key == self.first_key[0]
  self.calls[0] = self.calls[0] + 1
  let body = if self.first_only && !first_page {
    legacy_json_page_with_blocks(user, [])
  } else {
    legacy_json_page_with_blocks(user, self.blocks)
  }
  Ok(legacy_model_response(body))
}

///|
/// Provider returning a PageJson page whose first required section carries one
/// Mermaid block built from `source` and the first evidence binding of the
/// request. Covers both recovery/degradation of invalid sources and
/// deterministic rendering of valid sources.
struct LegacyMermaidModel {
  caps : @spi.ModelCapabilities
  source : String
  calls : Array[Int32]
}

///|
fn LegacyMermaidModel::make(
  caps : @spi.ModelCapabilities,
  source : String,
) -> LegacyMermaidModel {
  LegacyMermaidModel::{ caps, source, calls: [0], }
}

///|
impl @spi.ModelProvider for LegacyMermaidModel with fn capabilities(
  self : LegacyMermaidModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for LegacyMermaidModel with fn[
  T : @spi.CancellationToken,
] complete(self : LegacyMermaidModel, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let user = legacy_prompt_user(request)
  self.calls[0] = self.calls[0] + 1
  let bindings = legacy_evidence_bindings(user)
  let blocks : Array[String] = []
  if bindings.length() > 0 {
    blocks.push(legacy_block_mermaid(self.source, bindings[0].1))
  }
  Ok(legacy_model_response(legacy_json_page_with_blocks(user, blocks)))
}

///|
test "compat adapter keeps control characters so strict PageIr parsing rejects them" {
  let body = legacy_json_page_from_markdown("", "# A\n\nbad\u{0}text")
  assert_true(
    body.contains("\\u0000"),
    msg="NUL is escaped as \\u0000 instead of being dropped: " + body,
  )
  match @document.PageIr::parse_json(body) {
    Err(_) => ()
    Ok(_) => abort("control text must be rejected by the strict PageIr parser")
  }
}
