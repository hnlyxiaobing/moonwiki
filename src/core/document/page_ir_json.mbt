// Deterministic PageIr JSON serialization.
//
// `PageIr::parse_json` accepts a strict subset of JSON; this serializer is the
// inverse for already-validated IR values. The generator persists the
// templated IR (title/TOC/required sections/skeleton diagram applied) as the
// page's sidecar so `mw validate --strict` re-checks the exact IR the page was
// rendered from instead of the pre-template model payload.

///|
/// Escape one string for a JSON double-quoted value.
fn page_ir_json_escape(text : String) -> String {
  let buf = StringBuilder()
  for c in text {
    let code = c.to_int()
    if c == '"' {
      buf.write_char('\\')
      buf.write_char('"')
    } else if c == '\\' {
      buf.write_char('\\')
      buf.write_char('\\')
    } else if code == 10 {
      buf.write_char('\\')
      buf.write_char('n')
    } else if code == 13 {
      buf.write_char('\\')
      buf.write_char('r')
    } else if code == 9 {
      buf.write_char('\\')
      buf.write_char('t')
    } else if code < 0x20 {
      // Remaining control characters are not expected in validated IR, but
      // escape them defensively as \u00XX so the output always stays valid.
      let hi = code / 16
      let lo = code % 16
      let hi_code = if hi < 10 { 48 + hi } else { 87 + hi }
      let lo_code = if lo < 10 { 48 + lo } else { 87 + lo }
      buf.write_char('\\')
      buf.write_char('u')
      buf.write_char('0')
      buf.write_char('0')
      buf.write_char(hi_code.unsafe_to_char())
      buf.write_char(lo_code.unsafe_to_char())
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
/// Serialize a scalar string as a JSON string literal.
fn page_ir_json_string(text : String) -> String {
  "\"" + page_ir_json_escape(text) + "\""
}

///|
/// Serialize an array of strings in order.
fn page_ir_json_string_array(items : ArrayView[String]) -> String {
  let mut out = "["
  let mut first = true
  for item in items {
    if !first {
      out = out + ","
    }
    first = false
    out = out + page_ir_json_string(item)
  }
  out + "]"
}

///|
/// Serialize one block object in schema field order.
fn page_ir_block_json(block : Block) -> String {
  match block {
    Heading(heading) =>
      "{\"type\":\"heading\",\"level\":" +
      heading.level.to_string() +
      ",\"text\":" +
      page_ir_json_string(heading.text) +
      "}"
    Claim(claim) =>
      "{\"type\":\"claim\",\"kind\":" +
      page_ir_json_string(claim.kind.to_string()) +
      ",\"text\":" +
      page_ir_json_string(claim.text) +
      ",\"evidence_ids\":" +
      page_ir_json_string_array(claim.evidence_ids[:]) +
      "}"
    Paragraph(paragraph) =>
      "{\"type\":\"paragraph\",\"text\":" +
      page_ir_json_string(paragraph.text) +
      "}"
    Mermaid(mermaid) =>
      "{\"type\":\"mermaid\",\"source\":" +
      page_ir_json_string(mermaid.diagram.source()) +
      ",\"evidence_ids\":" +
      page_ir_json_string_array(mermaid.evidence_ids[:]) +
      "}"
    Table(table) => {
      let mut out = "{\"type\":\"table\",\"headers\":" +
        page_ir_json_string_array(table.headers[:]) +
        ",\"rows\":["
      let mut row_first = true
      for row in table.rows {
        if !row_first {
          out = out + ","
        }
        row_first = false
        out = out + page_ir_json_string_array(row[:])
      }
      out +
      "],\"evidence_ids\":" +
      page_ir_json_string_array(table.evidence_ids[:]) +
      "}"
    }
    Code(code) =>
      "{\"type\":\"code\",\"language\":" +
      page_ir_json_string(code.language) +
      ",\"text\":" +
      page_ir_json_string(code.text) +
      ",\"evidence_ids\":" +
      page_ir_json_string_array(code.evidence_ids[:]) +
      "}"
    List(list) =>
      "{\"type\":\"list\",\"ordered\":" +
      (if list.ordered { "true" } else { "false" }) +
      ",\"items\":" +
      page_ir_json_string_array(list.items[:]) +
      ",\"evidence_ids\":" +
      page_ir_json_string_array(list.evidence_ids[:]) +
      "}"
    Callout(callout) =>
      "{\"type\":\"callout\",\"kind\":" +
      page_ir_json_string(callout.kind.to_string()) +
      ",\"text\":" +
      page_ir_json_string(callout.text) +
      ",\"evidence_ids\":" +
      page_ir_json_string_array(callout.evidence_ids[:]) +
      "}"
    Toc => "{\"type\":\"toc\"}"
    Citation(citation) =>
      "{\"type\":\"citation\",\"evidence_ids\":" +
      page_ir_json_string_array(citation.evidence_ids[:]) +
      "}"
  }
}

///|
/// Serialize a validated PageIr back to the strict JSON accepted by
/// `PageIr::parse_json`. Field order is fixed, so output is deterministic.
pub fn PageIr::to_json(self : PageIr) -> String {
  let mut out = "{\"schema_version\":" +
    self.schema_version.to_string() +
    ",\"page_id\":" +
    page_ir_json_string(self.page_id) +
    ",\"confidence\":" +
    page_ir_json_string(self.confidence.to_string()) +
    ",\"blocks\":["
  let mut first = true
  for block in self.blocks {
    if !first {
      out = out + ","
    }
    first = false
    out = out + page_ir_block_json(block)
  }
  out + "]}"
}
