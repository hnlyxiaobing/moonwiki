// DocKind page templates guaranteed by the renderer (quality report L1-5).
//
// The model fills content; the renderer guarantees that the page has a title,
// a TOC block, every required section heading of its document kind and (for
// kinds that require one) a validated Mermaid skeleton diagram.

///|
/// Construct a `PageIr` from already-validated blocks (used by the renderer's
/// deterministic template layer). `page_id` must be non-empty and path-shaped.
pub fn PageIr::from_blocks(
  page_id : String,
  confidence : Confidence,
  blocks : Array[Block],
) -> Result[PageIr, DocumentError] {
  if page_id.length() == 0 {
    return Err(EmptyPageId)
  }
  match @model.RepoPath::parse(page_id) {
    Ok(_) => Ok(PageIr::{ schema_version: 1, page_id, confidence, blocks, })
    Err(e) => Err(InvalidPageId(e.message()))
  }
}

///|
/// Human-readable fallback title for a document kind.
fn template_kind_title(doc_kind : DocKind) -> String {
  match doc_kind {
    Overview => "项目概览"
    Architecture => "架构总览"
    Layer => "层级概览"
    Module => "模块说明"
    Flow => "流程说明"
    Api => "API 参考"
    Config => "配置参考"
    Ops => "运维指南"
    Testing => "测试指南"
    Glossary => "术语表"
    Faq => "常见问题"
    Coverage => "覆盖率报告"
    Index => "目录索引"
  }
}

///|
/// Prefix of the paragraph the renderer injects for a required section the
/// model did not fill. It is a detectable contract: `validate_page_contract`
/// excludes such paragraphs from the body length minimum and reports them as
/// `ContractPlaceholderSections` warnings.
pub fn placeholder_paragraph_prefix() -> String {
  "待补充："
}

///|
/// Deterministic Mermaid skeleton for a document kind that requires a diagram.
/// The model may replace/expand it, but the renderer always provides a valid
/// baseline diagram even when the model omitted one.
pub fn template_diagram_source(doc_kind : DocKind) -> String {
  let label = template_kind_title(doc_kind)
  "flowchart TD\n  A[\"" +
  label +
  "\"] --> B[\"核心组件\"]\n  A --> C[\"依赖与边界\"]"
}

///|
/// Ensure `page` satisfies the DocKind skeleton contract before rendering:
/// - an H1 title exists;
/// - a `Toc` block exists immediately after the first heading;
/// - every required section heading for `doc_kind` exists (missing sections
///   are appended with a placeholder paragraph);
/// - a validated Mermaid skeleton is added when the kind requires a diagram
///   and the page has none (grounded in `evidence_id` when supplied).
pub fn apply_page_template(
  page : PageIr,
  doc_kind : DocKind,
  evidence_id? : String,
  diagram_source? : String,
) -> Result[PageIr, DocumentError] {
  let blocks : Array[Block] = []
  let mut has_h1 = false
  let mut has_toc = false
  let mut has_diagram = false
  for block in page.blocks {
    match block {
      Heading(heading) => if heading.level() == 1 { has_h1 = true }
      Toc => has_toc = true
      Mermaid(_) => has_diagram = true
      _ => ()
    }
    blocks.push(block)
  }
  if !has_h1 {
    let title = match @model.RepoPath::parse(page.page_id) {
      Ok(_) => page.page_id
      Err(_) => template_kind_title(doc_kind)
    }
    blocks.insert(0, Heading(HeadingBlock::{ level: 1, text: title, }))
  }
  if !has_toc {
    let mut insert_at = 0
    let mut found_heading = false
    let mut i = 0
    while i < blocks.length() {
      match blocks[i] {
        Heading(_) => {
          insert_at = i + 1
          found_heading = true
          break
        }
        _ => ()
      }
      i = i + 1
    }
    if !found_heading {
      insert_at = 0
    }
    blocks.insert(insert_at, Toc)
  }
  for required in doc_kind.required_sections() {
    let mut found = false
    for block in blocks {
      match block {
        Heading(heading) =>
          if heading_matches_required(heading.text(), required) {
            found = true
            break
          }
        _ => ()
      }
    }
    if !found {
      blocks.push(Heading(HeadingBlock::{ level: 2, text: required, }))
      blocks.push(
        Paragraph(ParagraphBlock::{
          text: placeholder_paragraph_prefix() + required + "。",
        }),
      )
    }
  }
  if doc_kind.min_diagrams() > 0 && !has_diagram {
    let source = match diagram_source {
      Some(value) =>
        if value.length() > 0 {
          value
        } else {
          template_diagram_source(doc_kind)
        }
      None => template_diagram_source(doc_kind)
    }
    match parse_mermaid(source) {
      Ok(diagram) => {
        let ids : Array[String] = []
        match evidence_id {
          Some(id) => if id.length() > 0 { ids.push(id) }
          None => ()
        }
        blocks.push(Mermaid(MermaidBlock::{ diagram, evidence_ids: ids, }))
      }
      Err(e) => return Err(e)
    }
  }
  PageIr::from_blocks(page.page_id, page.confidence, blocks)
}

///|
/// Validate one block list against the kind contract after templating.
/// Convenience wrapper kept pure for callers that only have a page id.
pub fn render_contract_check(
  page : PageIr,
  doc_kind : DocKind,
) -> ValidationReport {
  validate_page_contract(page, doc_kind)
}
