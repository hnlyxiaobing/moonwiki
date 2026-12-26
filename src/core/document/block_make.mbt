///|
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
