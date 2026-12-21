// Strict schema mapping from JSON to `PageIr`.
//
// The reader lives in `json.mbt` and guarantees RFC 8259 syntax plus duplicate
// key rejection. This file enforces the page IR schema: unknown fields,
// missing fields, wrong JSON types, out-of-range heading levels, empty text and
// illegal confidence / claim kinds all yield a diagnostic `DocumentError`.

///|
/// Require a JSON object and return its ordered fields.
fn object_fields(
  value : JsonValue,
  path : String,
) -> Result[Array[(String, JsonValue)], DocumentError] {
  match value {
    JObject(fields) => Ok(fields)
    _ =>
      Err(JsonType(path + " must be a JSON object, got " + value.kind_name()))
  }
}

///|
/// Look up a required field by name.
fn required_field(
  fields : Array[(String, JsonValue)],
  name : String,
  path : String,
) -> Result[JsonValue, DocumentError] {
  for pair in fields {
    if pair.0 == name {
      return Ok(pair.1)
    }
  }
  Err(MissingField(path + "." + name))
}

///|
/// Reject any field that is not in the schema allow-list.
fn reject_unknown_fields(
  fields : Array[(String, JsonValue)],
  allowed : Array[String],
  path : String,
) -> Result[Unit, DocumentError] {
  for pair in fields {
    let mut known = false
    for name in allowed {
      if pair.0 == name {
        known = true
      }
    }
    if !known {
      return Err(UnknownField(path + "." + pair.0))
    }
  }
  Ok(())
}

///|
/// Require a JSON string.
fn as_json_string(
  value : JsonValue,
  path : String,
) -> Result[String, DocumentError] {
  match value {
    JString(s) => Ok(s)
    _ => Err(JsonType(path + " must be a string, got " + value.kind_name()))
  }
}

///|
/// Require an integer JSON number. Fractions and exponents are rejected rather
/// than truncated.
fn as_json_int(
  value : JsonValue,
  path : String,
) -> Result[Int32, DocumentError] {
  match value {
    JNumber(raw) => parse_integer_token(raw, path)
    _ => Err(JsonType(path + " must be an integer, got " + value.kind_name()))
  }
}

///|
/// Convert an integer-only JSON number token, rejecting fractions, exponents
/// and signed-overflow.
fn parse_integer_token(
  raw : String,
  path : String,
) -> Result[Int32, DocumentError] {
  let n = raw.length()
  if n == 0 {
    return Err(JsonType(path + " must be an integer"))
  }
  let mut i : Int32 = 0
  let mut negative = false
  if raw.at(0).to_int() == 45 {
    negative = true
    i = 1
  }
  if i >= n {
    return Err(JsonType(path + " must be an integer"))
  }
  let mut acc = 0
  while i < n {
    let code = raw.at(i).to_int()
    if !is_digit_code(code) {
      return Err(JsonType(path + " must be an integer"))
    }
    let digit = code - 48
    // Guard against overflow before multiplying (Int is 32-bit).
    if acc > (2147483647 - digit) / 10 {
      return Err(JsonType(path + " is out of range"))
    }
    acc = acc * 10 + digit
    i = i + 1
  }
  if negative {
    Ok(-acc)
  } else {
    Ok(acc)
  }
}

///|
/// Require non-empty, single-line plain text.
fn validate_plain_text(
  text : String,
  path : String,
) -> Result[Unit, DocumentError] {
  if text.length() == 0 {
    return Err(EmptyText(path))
  }
  if has_control_char(text) {
    return Err(InvalidText(path))
  }
  Ok(())
}

///|
/// Parse a claim kind. The field path is carried into the diagnostic so a
/// block-level schema error can be located precisely.
fn parse_claim_kind(
  value : String,
  path : String,
) -> Result[ClaimKind, DocumentError] {
  if value == "fact" {
    Ok(Fact)
  } else if value == "inference" {
    Ok(Inference)
  } else {
    Err(InvalidClaimKind(value + " (at " + path + ")"))
  }
}

///|
/// Parse and validate the `evidence_ids` array. Duplicates and order are
/// preserved; whether a fact actually has evidence is a validation-segment
/// decision, not a parsing decision.
fn parse_evidence_ids(
  value : JsonValue,
  path : String,
) -> Result[Array[String], DocumentError] {
  match value {
    JArray(items) => {
      let out : Array[String] = []
      let mut index = 0
      for item in items {
        let item_path = path + "[" + index.to_string() + "]"
        let id = match as_json_string(item, item_path) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
        if id.length() == 0 {
          return Err(InvalidEvidenceId(item_path + " is empty"))
        }
        if has_control_char(id) {
          return Err(
            InvalidEvidenceId(item_path + " contains control characters"),
          )
        }
        out.push(id)
        index = index + 1
      }
      Ok(out)
    }
    _ => Err(JsonType(path + " must be an array of strings"))
  }
}

///|
/// Require a JSON boolean.
fn as_json_bool(
  value : JsonValue,
  path : String,
) -> Result[Bool, DocumentError] {
  match value {
    JBool(b) => Ok(b)
    _ => Err(JsonType(path + " must be a boolean, got " + value.kind_name()))
  }
}

///|
/// True when `text` contains a control character other than newline and tab.
/// Multi-line fields (`mermaid.source`, `code.text`) allow `\n` and `\t` only.
fn has_multiline_control_char(text : String) -> Bool {
  for c in text {
    let code = c.to_int()
    if code == 10 || code == 9 {
      continue
    }
    if code < 32 ||
      (code >= 127 && code <= 159) ||
      code == 0x2028 ||
      code == 0x2029 {
      return true
    }
  }
  false
}

///|
/// Require non-empty multi-line text (newlines/tabs allowed, other controls
/// rejected).
fn validate_block_text(
  text : String,
  path : String,
) -> Result[Unit, DocumentError] {
  if text.length() == 0 {
    return Err(EmptyText(path))
  }
  if has_multiline_control_char(text) {
    return Err(InvalidText(path))
  }
  Ok(())
}

///|
/// Validate an optional code fence language token: empty, or ASCII letters,
/// digits and `_ + - # .` only (never whitespace, newlines or markup).
fn validate_code_language(
  language : String,
  path : String,
) -> Result[Unit, DocumentError] {
  if language.length() == 0 {
    return Ok(())
  }
  if has_control_char(language) {
    return Err(InvalidText(path))
  }
  for c in language {
    let code = c.to_int()
    let letter = (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
    let digit = is_digit_code(code)
    let extra = code == 95 ||
      code == 43 ||
      code == 45 ||
      code == 35 ||
      code == 46
    if !letter && !digit && !extra {
      return Err(InvalidText(path))
    }
  }
  Ok(())
}

///|
/// Parse an array of strings. Each entry is single-line; `allow_empty` permits
/// empty table cells while list items and headers must be non-empty.
fn parse_plain_string_array(
  value : JsonValue,
  path : String,
  allow_empty : Bool,
) -> Result[Array[String], DocumentError] {
  match value {
    JArray(items) => {
      let out : Array[String] = []
      let mut index = 0
      for item in items {
        let item_path = path + "[" + index.to_string() + "]"
        let text = match as_json_string(item, item_path) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
        if allow_empty {
          if has_control_char(text) {
            return Err(InvalidText(item_path))
          }
        } else {
          match validate_plain_text(text, item_path) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
        }
        out.push(text)
        index = index + 1
      }
      Ok(out)
    }
    _ => Err(JsonType(path + " must be an array of strings"))
  }
}

///|
/// Parse rectangular table rows: every row must have exactly `width` cells.
fn parse_table_rows(
  value : JsonValue,
  path : String,
  width : Int32,
) -> Result[Array[Array[String]], DocumentError] {
  match value {
    JArray(items) => {
      let out : Array[Array[String]] = []
      let mut row_index = 0
      for item in items {
        let row_path = path + "[" + row_index.to_string() + "]"
        let cells = match parse_plain_string_array(item, row_path, true) {
          Ok(c) => c
          Err(e) => return Err(e)
        }
        if cells.length() != width {
          return Err(
            InvalidTableShape(
              row_path + " must have " + width.to_string() + " cells",
            ),
          )
        }
        out.push(cells)
        row_index = row_index + 1
      }
      Ok(out)
    }
    _ => Err(JsonType(path + " must be an array of rows"))
  }
}

///|
/// Parse a callout kind with its field path carried into the diagnostic.
fn parse_callout_kind(
  value : String,
  path : String,
) -> Result[CalloutKind, DocumentError] {
  match CalloutKind::parse(value) {
    Ok(kind) => Ok(kind)
    Err(_) => Err(InvalidCalloutKind(value + " (at " + path + ")"))
  }
}

///|
/// Mutable counters for the bounded recovering parse (ADR-024).
priv struct ParseRecoveryState {
  mut degraded_diagrams : Int32
  mut normalized_paragraphs : Int32
}

///|
/// Whether the object carries a field with this exact name.
fn has_field_name(fields : Array[(String, JsonValue)], name : String) -> Bool {
  for pair in fields {
    if pair.0 == name {
      return true
    }
  }
  false
}

///|
/// Parse one block object.
///
/// The allowed field set comes from `page_ir_block_allowed_fields` (ADR-024)
/// so prompt, schema and parser share one canonical contract. When `recovery`
/// is `Some(state)` the caller is using the recovering entry point:
/// - a Mermaid source that fails the restricted parser is degraded to an
///   inert warning callout (never dropped silently);
/// - a `paragraph` carrying exactly the extra field `evidence_ids` with a
///   non-empty valid string array is normalized deterministically to a `claim`
///   (`kind: fact`) preserving the original text and evidence ids (ADR-024).
/// The strict entry point passes `None` and keeps rejecting both shapes.
fn parse_block(
  value : JsonValue,
  path : String,
  recovery : ParseRecoveryState?,
) -> Result[Block, DocumentError] {
  let fields = match object_fields(value, path) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let type_value = match required_field(fields, "type", path) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let block_type = match as_json_string(type_value, path + ".type") {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  // ADR-024 bounded canonicalization: only the exact paragraph shape
  // `{type, text, evidence_ids}` with non-empty valid string ids is accepted
  // in recovering mode; everything else goes through the strict closed-field
  // validation below unchanged.
  match recovery {
    Some(state) =>
      if block_type == "paragraph" && has_field_name(fields, "evidence_ids") {
        match
          reject_unknown_fields(fields, ["type", "text", "evidence_ids"], path) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        let text_value = match required_field(fields, "text", path) {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        let text = match as_json_string(text_value, path + ".text") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        match validate_plain_text(text, path + ".text") {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        let ids_value = match required_field(fields, "evidence_ids", path) {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        let evidence_ids = match
          parse_evidence_ids(ids_value, path + ".evidence_ids") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        if evidence_ids.length() == 0 {
          return Err(UnknownField(path + ".evidence_ids"))
        }
        state.normalized_paragraphs += 1
        return Ok(Claim(ClaimBlock::{ kind: Fact, text, evidence_ids, }))
      }
    None => ()
  }
  let allowed_fields = match page_ir_block_allowed_fields(block_type) {
    Some(fields) => fields
    None => return Err(UnknownBlockType(block_type + " (at " + path + ")"))
  }
  match reject_unknown_fields(fields, allowed_fields, path) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if block_type == "heading" {
    let level_value = match required_field(fields, "level", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let level = match as_json_int(level_value, path + ".level") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    if level < 1 || level > 6 {
      return Err(HeadingLevelOutOfRange(level))
    }
    let text_value = match required_field(fields, "text", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let text = match as_json_string(text_value, path + ".text") {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    match validate_plain_text(text, path + ".text") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    Ok(Heading(HeadingBlock::{ level, text, }))
  } else if block_type == "claim" {
    let kind_value = match required_field(fields, "kind", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let kind_text = match as_json_string(kind_value, path + ".kind") {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    let kind = match parse_claim_kind(kind_text, path + ".kind") {
      Ok(k) => k
      Err(e) => return Err(e)
    }
    let text_value = match required_field(fields, "text", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let text = match as_json_string(text_value, path + ".text") {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    match validate_plain_text(text, path + ".text") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    let ids_value = match required_field(fields, "evidence_ids", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let evidence_ids = match
      parse_evidence_ids(ids_value, path + ".evidence_ids") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    Ok(Claim(ClaimBlock::{ kind, text, evidence_ids, }))
  } else if block_type == "paragraph" {
    let text_value = match required_field(fields, "text", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let text = match as_json_string(text_value, path + ".text") {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    match validate_plain_text(text, path + ".text") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    Ok(Paragraph(ParagraphBlock::{ text, }))
  } else if block_type == "mermaid" {
    let source_value = match required_field(fields, "source", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let source = match as_json_string(source_value, path + ".source") {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    if has_multiline_control_char(source) {
      return Err(InvalidText(path + ".source"))
    }
    match parse_mermaid(source) {
      Ok(diagram) => {
        let ids_value = match required_field(fields, "evidence_ids", path) {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        let evidence_ids = match
          parse_evidence_ids(ids_value, path + ".evidence_ids") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        Ok(Mermaid(MermaidBlock::{ diagram, evidence_ids, }))
      }
      Err(e) =>
        match recovery {
          None => Err(e)
          Some(state) => {
            // `parse_mermaid` already trims lines and drops blank lines, so a
            // second normalization pass cannot change the verdict. Degrade
            // exactly once, keeping the model's original evidence ids so
            // nothing is fabricated.
            let ids_value = match required_field(fields, "evidence_ids", path) {
              Ok(v) => v
              Err(e) => return Err(e)
            }
            let evidence_ids = match
              parse_evidence_ids(ids_value, path + ".evidence_ids") {
              Ok(v) => v
              Err(e) => return Err(e)
            }
            state.degraded_diagrams = state.degraded_diagrams + 1
            Ok(
              Callout(CalloutBlock::{
                kind: CalloutKind::Warning,
                text: "[Mermaid diagram omitted: " +
                mermaid_failure_label(e) +
                "]",
                evidence_ids,
              }),
            )
          }
        }
    }
  } else if block_type == "table" {
    let headers_value = match required_field(fields, "headers", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let headers = match
      parse_plain_string_array(headers_value, path + ".headers", false) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    if headers.length() == 0 {
      return Err(InvalidTableShape(path + ".headers must not be empty"))
    }
    let rows_value = match required_field(fields, "rows", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let rows = match
      parse_table_rows(rows_value, path + ".rows", headers.length()) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let ids_value = match required_field(fields, "evidence_ids", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let evidence_ids = match
      parse_evidence_ids(ids_value, path + ".evidence_ids") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    Ok(Table(TableBlock::{ headers, rows, evidence_ids, }))
  } else if block_type == "code" {
    let language_value = match required_field(fields, "language", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let language = match as_json_string(language_value, path + ".language") {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    match validate_code_language(language, path + ".language") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    let text_value = match required_field(fields, "text", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let text = match as_json_string(text_value, path + ".text") {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    match validate_block_text(text, path + ".text") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    let ids_value = match required_field(fields, "evidence_ids", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let evidence_ids = match
      parse_evidence_ids(ids_value, path + ".evidence_ids") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    Ok(Code(CodeBlock::{ language, text, evidence_ids, }))
  } else if block_type == "list" {
    let ordered_value = match required_field(fields, "ordered", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let ordered = match as_json_bool(ordered_value, path + ".ordered") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let items_value = match required_field(fields, "items", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let items = match
      parse_plain_string_array(items_value, path + ".items", false) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    if items.length() == 0 {
      return Err(EmptyText(path + ".items"))
    }
    let ids_value = match required_field(fields, "evidence_ids", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let evidence_ids = match
      parse_evidence_ids(ids_value, path + ".evidence_ids") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    Ok(List(ListBlock::{ ordered, items, evidence_ids, }))
  } else if block_type == "callout" {
    let kind_value = match required_field(fields, "kind", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let kind_text = match as_json_string(kind_value, path + ".kind") {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    let kind = match parse_callout_kind(kind_text, path + ".kind") {
      Ok(k) => k
      Err(e) => return Err(e)
    }
    let text_value = match required_field(fields, "text", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let text = match as_json_string(text_value, path + ".text") {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    match validate_plain_text(text, path + ".text") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    let ids_value = match required_field(fields, "evidence_ids", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let evidence_ids = match
      parse_evidence_ids(ids_value, path + ".evidence_ids") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    Ok(Callout(CalloutBlock::{ kind, text, evidence_ids, }))
  } else if block_type == "toc" {
    Ok(Toc)
  } else if block_type == "citation" {
    let ids_value = match required_field(fields, "evidence_ids", path) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let evidence_ids = match
      parse_evidence_ids(ids_value, path + ".evidence_ids") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    if evidence_ids.length() == 0 {
      return Err(
        InvalidEvidenceId(path + ".evidence_ids must contain at least one id"),
      )
    }
    Ok(Citation(CitationBlock::{ evidence_ids, }))
  } else {
    Err(UnknownBlockType(block_type + " (at " + path + ")"))
  }
}

///|
/// Preserve the source of a degraded Mermaid block as literal text: a plain
/// `text` fenced block carrying the model's original source and evidence ids.
/// Returns `None` when there is no non-empty source to preserve.
fn degraded_mermaid_literal(value : JsonValue) -> CodeBlock? {
  match value {
    JObject(fields) => {
      let mut source = ""
      let evidence_ids : Array[String] = []
      for pair in fields {
        if pair.0 == "source" {
          match pair.1 {
            JString(text) => source = text
            _ => ()
          }
        } else if pair.0 == "evidence_ids" {
          match pair.1 {
            JArray(items) =>
              for item in items {
                match item {
                  JString(id) => evidence_ids.push(id)
                  _ => ()
                }
              }
            _ => ()
          }
        }
      }
      if source.length() == 0 {
        None
      } else {
        Some(CodeBlock::{ language: "text", text: source, evidence_ids, })
      }
    }
    _ => None
  }
}

///|
/// Content-free label for a rejected Mermaid source. The label never echoes the
/// model's diagram text.
fn mermaid_failure_label(error : DocumentError) -> String {
  match error {
    MermaidUnsupportedKind(_) => "unsupported diagram kind"
    MermaidForbidden(_) => "restricted diagram syntax"
    MermaidEmpty => "empty diagram"
    _ => "invalid diagram"
  }
}

///|
/// Parse the `blocks` array in model order.
///
/// In recovering mode a degraded Mermaid block keeps its original source as a
/// trailing literal `text` block, so the information is preserved without
/// emitting an invalid diagram fence.
fn parse_blocks(
  value : JsonValue,
  path : String,
  recovery : ParseRecoveryState?,
) -> Result[Array[Block], DocumentError] {
  match value {
    JArray(items) => {
      let out : Array[Block] = []
      let mut index = 0
      for item in items {
        let block_path = path + "[" + index.to_string() + "]"
        let before = match recovery {
          Some(state) => state.degraded_diagrams
          None => 0
        }
        let block = match parse_block(item, block_path, recovery) {
          Ok(b) => b
          Err(e) => return Err(e)
        }
        out.push(block)
        match recovery {
          Some(state) =>
            if state.degraded_diagrams > before {
              match degraded_mermaid_literal(item) {
                Some(literal) => out.push(Code(literal))
                None => ()
              }
            }
          None => ()
        }
        index = index + 1
      }
      Ok(out)
    }
    _ => Err(JsonType(path + " must be an array, got " + value.kind_name()))
  }
}

///|
/// Shared strict reader for both entry points. `recovery = None` is the frozen
/// strict behaviour; `Some(state)` applies only the bounded recoveries in
/// `parse_block` and records their counts.
fn parse_json_impl(
  text : String,
  recovery : ParseRecoveryState?,
) -> Result[PageIr, DocumentError] {
  let root = match parse_json_strict(text) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let fields = match object_fields(root, "root") {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  match
    reject_unknown_fields(
      fields,
      ["schema_version", "page_id", "confidence", "blocks"],
      "root",
    ) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let schema_value = match required_field(fields, "schema_version", "root") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let schema_version = match as_json_int(schema_value, "schema_version") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if schema_version != 1 {
    return Err(UnsupportedSchemaVersion(schema_version))
  }
  let page_id_value = match required_field(fields, "page_id", "root") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let page_id = match as_json_string(page_id_value, "page_id") {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  if page_id.length() == 0 {
    return Err(EmptyPageId)
  }
  if has_control_char(page_id) {
    return Err(InvalidText("page_id"))
  }
  match @model.RepoPath::parse(page_id) {
    Ok(_) => ()
    Err(e) => return Err(InvalidPageId(e.message()))
  }
  let confidence_value = match required_field(fields, "confidence", "root") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let confidence_text = match as_json_string(confidence_value, "confidence") {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let confidence = match Confidence::parse(confidence_text) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  let blocks_value = match required_field(fields, "blocks", "root") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let blocks = match parse_blocks(blocks_value, "blocks", recovery) {
    Ok(b) => b
    Err(e) => return Err(e)
  }
  Ok(PageIr::{ schema_version, page_id, confidence, blocks, })
}

///|
/// Parse a model response into a `PageIr`.
///
/// Strictness rules (architecture §5.3):
/// - the input must be exactly one JSON object with no trailing content;
/// - duplicate object keys are rejected by the reader;
/// - only `schema_version`, `page_id`, `confidence` and `blocks` are allowed at
///   the root, and only the documented keys inside each block;
/// - `schema_version` must be `1`, `page_id` must be non-empty, `confidence`
///   must be `high`, `medium` or `low`;
/// - heading levels must be in `1..=6`; every text field must be a non-empty
///   single printable line; `evidence_ids` entries must be non-empty;
/// - JSON container nesting is capped at 64, so adversarial input yields a
///   `JsonSyntax` error instead of exhausting the process stack.
///
/// The function never panics: every failure is a `DocumentError`.
pub fn PageIr::parse_json(text : String) -> Result[PageIr, DocumentError] {
  parse_json_impl(text, None)
}

///|
/// Outcome of a recovering parse (`PageIr::parse_json_recovering`).
///
/// `page` is always a strictly valid `PageIr` (it serializes and re-parses
/// through the strict entry point). A degraded diagram keeps the model's
/// original evidence ids and its original source as a literal `text` block; a
/// normalized paragraph keeps its text and evidence ids as a `claim` (`fact`),
/// so recovery never fabricates structure or sources.
#derive(Eq, Debug)
pub struct PageIrRecovery {
  page : PageIr
  degraded_diagrams : Int32
  normalized_paragraphs : Int32
}

///|
/// The recovered, strictly re-parseable page.
pub fn PageIrRecovery::page(self : PageIrRecovery) -> PageIr {
  self.page
}

///|
/// Number of Mermaid blocks degraded to inert text (0 when no recovery was
/// needed).
pub fn PageIrRecovery::degraded_diagrams(self : PageIrRecovery) -> Int32 {
  self.degraded_diagrams
}

///|
/// Number of `paragraph` blocks normalized to `claim` (`fact`) because they
/// carried a non-empty `evidence_ids` array (ADR-024; 0 when none).
pub fn PageIrRecovery::normalized_paragraphs(self : PageIrRecovery) -> Int32 {
  self.normalized_paragraphs
}

///|
/// Additive recovering entry point for model output with bounded, auditable
/// canonicalizations (ADR-009 §2, ADR-024):
/// - an invalid Mermaid source is degraded to an inert warning callout plus a
///   literal `text` block carrying its original source and evidence ids;
/// - a `paragraph` carrying exactly the extra field `evidence_ids` with a
///   non-empty valid string array is normalized to a `claim` (`kind: fact`)
///   preserving text and ids.
///
/// Every other strictness rule is unchanged: schema fields, other block
/// shapes, heading levels, text/evidence-id validation and the root envelope
/// all still yield a `DocumentError`. A paragraph with an empty or malformed
/// `evidence_ids`, or any other extra field, stays rejected; an evidence id
/// that is not in the page evidence pool still fails reference validation.
pub fn PageIr::parse_json_recovering(
  text : String,
) -> Result[PageIrRecovery, DocumentError] {
  let state = ParseRecoveryState::{
    degraded_diagrams: 0,
    normalized_paragraphs: 0,
  }
  let page = match parse_json_impl(text, Some(state)) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  Ok(PageIrRecovery::{
    page,
    degraded_diagrams: state.degraded_diagrams,
    normalized_paragraphs: state.normalized_paragraphs,
  })
}
