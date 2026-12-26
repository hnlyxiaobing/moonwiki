///|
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
pub fn placeholder_paragraph_prefix() -> String {
  "待补充："
}

///|
pub fn is_placeholder_paragraph(text : String) -> Bool {
  let trimmed = text.trim().to_owned()
  trimmed.has_prefix(placeholder_paragraph_prefix())
}

///|
pub fn appendix_section_title() -> String {
  "补充说明"
}

///|
#derive(Eq, Debug)
pub struct SystemDiagram {
  source : String
  evidence_ids : Array[String]
}

///|
pub fn SystemDiagram::make(
  source : String,
  evidence_ids : Array[String],
) -> SystemDiagram {
  SystemDiagram::{ source, evidence_ids: evidence_ids.copy(), }
}

///|
pub fn SystemDiagram::source(self : SystemDiagram) -> String {
  self.source
}

///|
pub fn SystemDiagram::evidence_ids(self : SystemDiagram) -> Array[String] {
  self.evidence_ids.copy()
}

///|
fn template_system_diagram_anchor(doc_kind : DocKind) -> String? {
  match doc_kind {
    Architecture => Some("架构概览")
    Module | Layer => Some("定位与职责")
    Flow => Some("流程概述")
    Api => Some("接口概览")
    _ => None
  }
}

///|
pub fn template_diagram_source(doc_kind : DocKind) -> String {
  let label = template_kind_title(doc_kind)
  "flowchart TD\n  A[\"" +
  label +
  "\"] --> B[\"核心组件\"]\n  A --> C[\"依赖与边界\"]"
}

///|
priv struct TemplateSection {
  title : String
  blocks : Array[Block]
}

///|
fn template_section_position(
  sections : Array[TemplateSection],
  title : String,
) -> Int32? {
  let mut index = 0
  while index < sections.length() {
    if sections[index].title == title {
      return Some(index)
    }
    index = index + 1
  }
  None
}

///|
fn template_required_title(doc_kind : DocKind, text : String) -> String? {
  for required in doc_kind.required_sections() {
    if heading_matches_required(text, required) {
      return Some(required)
    }
  }
  None
}

///|
fn template_fallback_title(page_id : String, doc_kind : DocKind) -> String {
  match @model.RepoPath::parse(page_id) {
    Ok(_) => page_id
    Err(_) => template_kind_title(doc_kind)
  }
}

///|
fn template_demoted_heading(heading : HeadingBlock) -> Block {
  let level = if heading.level() < 6 { heading.level() + 1 } else { 6 }
  Heading(HeadingBlock::{ level, text: heading.text(), })
}

///|
fn template_demoted_block(block : Block) -> Block {
  match block {
    Heading(heading) => template_demoted_heading(heading)
    _ => block
  }
}

///|
fn template_has_mermaid(blocks : Array[Block]) -> Bool {
  for block in blocks {
    match block {
      Mermaid(_) => return true
      _ => ()
    }
  }
  false
}

///|
pub fn apply_page_template(
  page : PageIr,
  doc_kind : DocKind,
  evidence_id? : String,
  diagram_source? : String,
  system_diagram? : SystemDiagram,
) -> Result[PageIr, DocumentError] {
  let mut title : String? = None
  let preamble : Array[Block] = []
  let sections : Array[TemplateSection] = []
  let mut current : Int32? = None
  for block in page.blocks {
    match block {
      Toc => ()
      Heading(heading) =>
        if heading.level() == 1 && title is None {
          title = Some(heading.text())
        } else if heading.level() <= 2 {
          let raw = heading.text()
          let name = match template_required_title(doc_kind, raw) {
            Some(required) => required
            None => raw.trim().to_owned()
          }
          match template_section_position(sections, name) {
            Some(index) => current = Some(index)
            None => {
              sections.push(TemplateSection::{ title: name, blocks: [], })
              current = Some(sections.length() - 1)
            }
          }
        } else {
          match current {
            Some(index) => sections[index].blocks.push(block)
            None => preamble.push(block)
          }
        }
      _ =>
        match current {
          Some(index) => sections[index].blocks.push(block)
          None => preamble.push(block)
        }
    }
  }
  let title_text = match title {
    Some(value) => value
    None => template_fallback_title(page.page_id, doc_kind)
  }
  let blocks : Array[Block] = []
  blocks.push(Heading(HeadingBlock::{ level: 1, text: title_text, }))
  blocks.push(Toc)
  for block in preamble {
    blocks.push(block)
  }
  let required_sections = doc_kind.required_sections()
  let anchor = template_system_diagram_anchor(doc_kind)
  let mut system_block : MermaidBlock? = None
  match anchor {
    Some(_) =>
      match system_diagram {
        Some(diagram) => {
          let ids : Array[String] = []
          for id in diagram.evidence_ids() {
            if id.length() > 0 {
              ids.push(id)
            }
          }
          if ids.length() > 0 {
            match parse_mermaid(diagram.source()) {
              Ok(parsed) =>
                system_block = Some(MermaidBlock::{
                  diagram: parsed,
                  evidence_ids: ids,
                })
              Err(_) => ()
            }
          }
        }
        None => ()
      }
    None => ()
  }
  for required in required_sections {
    let is_anchor = match anchor {
      Some(name) => required == name
      None => false
    }
    match template_section_position(sections, required) {
      Some(index) => {
        blocks.push(Heading(HeadingBlock::{ level: 2, text: required, }))
        if is_anchor {
          match system_block {
            Some(block) => blocks.push(Mermaid(block))
            None => ()
          }
        }
        for block in sections[index].blocks {
          blocks.push(block)
        }
      }
      None => {
        blocks.push(Heading(HeadingBlock::{ level: 2, text: required, }))
        if is_anchor {
          match system_block {
            Some(block) => blocks.push(Mermaid(block))
            None => ()
          }
        }
        blocks.push(
          Paragraph(ParagraphBlock::{
            text: placeholder_paragraph_prefix() + required + "。",
          }),
        )
      }
    }
  }
  let extras : Array[Int32] = []
  let mut section_index = 0
  while section_index < sections.length() {
    let section_title = sections[section_index].title
    let mut is_required = false
    for required in required_sections {
      if section_title == required {
        is_required = true
        break
      }
    }
    if !is_required {
      extras.push(section_index)
    }
    section_index = section_index + 1
  }
  if extras.length() > 0 {
    let appendix_title = appendix_section_title()
    blocks.push(Heading(HeadingBlock::{ level: 2, text: appendix_title, }))
    for index in extras {
      let section = sections[index]
      if section.title == appendix_title {
        for block in section.blocks {
          blocks.push(block)
        }
      } else {
        blocks.push(
          template_demoted_heading(HeadingBlock::{
            level: 2,
            text: section.title,
          }),
        )
        for block in section.blocks {
          blocks.push(template_demoted_block(block))
        }
      }
    }
  }
  if doc_kind.min_diagrams() > 0 && !template_has_mermaid(blocks) {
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
pub fn render_contract_check(
  page : PageIr,
  doc_kind : DocKind,
) -> ValidationReport {
  validate_page_contract(page, doc_kind)
}
