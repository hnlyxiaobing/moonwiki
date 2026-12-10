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
/// Parse one block object.
fn parse_block(
  value : JsonValue,
  path : String,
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
  if block_type == "heading" {
    match reject_unknown_fields(fields, ["type", "level", "text"], path) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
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
    match
      reject_unknown_fields(
        fields,
        ["type", "kind", "text", "evidence_ids"],
        path,
      ) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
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
    match reject_unknown_fields(fields, ["type", "text"], path) {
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
    match validate_plain_text(text, path + ".text") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    Ok(Paragraph(ParagraphBlock::{ text, }))
  } else {
    Err(UnknownBlockType(block_type + " (at " + path + ")"))
  }
}

///|
/// Parse the `blocks` array in model order.
fn parse_blocks(
  value : JsonValue,
  path : String,
) -> Result[Array[Block], DocumentError] {
  match value {
    JArray(items) => {
      let out : Array[Block] = []
      let mut index = 0
      for item in items {
        let block_path = path + "[" + index.to_string() + "]"
        let block = match parse_block(item, block_path) {
          Ok(b) => b
          Err(e) => return Err(e)
        }
        out.push(block)
        index = index + 1
      }
      Ok(out)
    }
    _ => Err(JsonType(path + " must be an array, got " + value.kind_name()))
  }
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
  let blocks = match parse_blocks(blocks_value, "blocks") {
    Ok(b) => b
    Err(e) => return Err(e)
  }
  Ok(PageIr::{ schema_version, page_id, confidence, blocks, })
}
