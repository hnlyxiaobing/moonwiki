// Additive validated block constructors (ADR-033 Phase 2).
//
// The strict JSON parser already validates every block field; these
// constructors expose the same invariants to pure core compilers (for example
// the deterministic page compiler) so blocks built in memory can never bypass
// the PageIr contract. No new block type or field is introduced.

///|
/// Validate an evidence id array: every id is a non-empty single-line string.
fn validate_block_make_ids(
  ids : Array[String],
  path : String,
) -> Result[Unit, DocumentError] {
  let mut index = 0
  while index < ids.length() {
    let id = ids[index]
    if id.length() == 0 {
      return Err(
        InvalidEvidenceId(path + "[" + index.to_string() + "] is empty"),
      )
    }
    if has_control_char(id) {
      return Err(
        InvalidEvidenceId(
          path + "[" + index.to_string() + "] contains control characters",
        ),
      )
    }
    index = index + 1
  }
  Ok(())
}

///|
/// Build a validated heading block (`level` in `1..=6`, non-empty plain text).
pub fn HeadingBlock::make(
  level : Int32,
  text : String,
) -> Result[HeadingBlock, DocumentError] {
  if level < 1 || level > 6 {
    return Err(HeadingLevelOutOfRange(level))
  }
  match validate_plain_text(text, "heading.text") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(HeadingBlock::{ level, text, })
}

///|
/// Build a validated claim block.
pub fn ClaimBlock::make(
  kind : ClaimKind,
  text : String,
  evidence_ids : Array[String],
) -> Result[ClaimBlock, DocumentError] {
  match validate_plain_text(text, "claim.text") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match validate_block_make_ids(evidence_ids, "claim.evidence_ids") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(ClaimBlock::{ kind, text, evidence_ids: evidence_ids.copy(), })
}

///|
/// Build a validated paragraph block.
pub fn ParagraphBlock::make(
  text : String,
) -> Result[ParagraphBlock, DocumentError] {
  match validate_plain_text(text, "paragraph.text") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(ParagraphBlock::{ text, })
}

///|
/// Build a validated Mermaid block (source parsed by the restricted parser).
pub fn MermaidBlock::make(
  source : String,
  evidence_ids : Array[String],
) -> Result[MermaidBlock, DocumentError] {
  if has_multiline_control_char(source) {
    return Err(InvalidText("mermaid.source"))
  }
  let diagram = match parse_mermaid(source) {
    Ok(d) => d
    Err(e) => return Err(e)
  }
  match validate_block_make_ids(evidence_ids, "mermaid.evidence_ids") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(MermaidBlock::{ diagram, evidence_ids: evidence_ids.copy(), })
}

///|
/// Build a validated table block (non-empty single-line headers, rectangular
/// rows of single-line cells, validated evidence ids).
pub fn TableBlock::make(
  headers : Array[String],
  rows : Array[Array[String]],
  evidence_ids : Array[String],
) -> Result[TableBlock, DocumentError] {
  if headers.length() == 0 {
    return Err(InvalidTableShape("table.headers must not be empty"))
  }
  for header in headers {
    match validate_plain_text(header, "table.headers") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  let mut row_index = 0
  while row_index < rows.length() {
    let row = rows[row_index]
    if row.length() != headers.length() {
      return Err(
        InvalidTableShape(
          "table row " +
          row_index.to_string() +
          " must have " +
          headers.length().to_string() +
          " cells",
        ),
      )
    }
    for cell in row {
      if has_control_char(cell) {
        return Err(InvalidText("table row " + row_index.to_string() + " cell"))
      }
    }
    row_index = row_index + 1
  }
  match validate_block_make_ids(evidence_ids, "table.evidence_ids") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(TableBlock::{
    headers: headers.copy(),
    rows: rows.copy(),
    evidence_ids: evidence_ids.copy(),
  })
}

///|
/// Build a validated fenced code block.
pub fn CodeBlock::make(
  language : String,
  text : String,
  evidence_ids : Array[String],
) -> Result[CodeBlock, DocumentError] {
  match validate_code_language(language, "code.language") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match validate_block_text(text, "code.text") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match validate_block_make_ids(evidence_ids, "code.evidence_ids") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(CodeBlock::{ language, text, evidence_ids: evidence_ids.copy(), })
}

///|
/// Build a validated list block (non-empty items).
pub fn ListBlock::make(
  ordered : Bool,
  items : Array[String],
  evidence_ids : Array[String],
) -> Result[ListBlock, DocumentError] {
  if items.length() == 0 {
    return Err(EmptyText("list.items"))
  }
  for item in items {
    match validate_plain_text(item, "list.items") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  match validate_block_make_ids(evidence_ids, "list.evidence_ids") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(ListBlock::{
    ordered,
    items: items.copy(),
    evidence_ids: evidence_ids.copy(),
  })
}

///|
/// Build a validated callout block.
pub fn CalloutBlock::make(
  kind : CalloutKind,
  text : String,
  evidence_ids : Array[String],
) -> Result[CalloutBlock, DocumentError] {
  match validate_plain_text(text, "callout.text") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match validate_block_make_ids(evidence_ids, "callout.evidence_ids") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(CalloutBlock::{ kind, text, evidence_ids: evidence_ids.copy(), })
}

///|
/// Build a validated citation block (at least one evidence id).
pub fn CitationBlock::make(
  evidence_ids : Array[String],
) -> Result[CitationBlock, DocumentError] {
  if evidence_ids.length() == 0 {
    return Err(
      InvalidEvidenceId("citation.evidence_ids must contain at least one id"),
    )
  }
  match validate_block_make_ids(evidence_ids, "citation.evidence_ids") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(CitationBlock::{ evidence_ids: evidence_ids.copy(), })
}
