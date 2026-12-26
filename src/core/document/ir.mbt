///|
#derive(Eq, Debug)
pub(all) enum Confidence {
  High
  Medium
  Low
}

///|
pub fn Confidence::to_string(self : Confidence) -> String {
  match self {
    High => "high"
    Medium => "medium"
    Low => "low"
  }
}

///|
pub fn Confidence::parse(input : String) -> Result[Confidence, DocumentError] {
  if input == "high" {
    Ok(High)
  } else if input == "medium" {
    Ok(Medium)
  } else if input == "low" {
    Ok(Low)
  } else {
    Err(InvalidConfidence(input))
  }
}

///|
#derive(Eq, Debug)
pub(all) enum ClaimKind {
  Fact
  Inference
}

///|
pub fn ClaimKind::to_string(self : ClaimKind) -> String {
  match self {
    Fact => "fact"
    Inference => "inference"
  }
}

///|
#derive(Eq, Debug)
pub struct HeadingBlock {
  level : Int32
  text : String
}

///|
pub fn HeadingBlock::level(self : HeadingBlock) -> Int32 {
  self.level
}

///|
pub fn HeadingBlock::text(self : HeadingBlock) -> String {
  self.text
}

///|
#derive(Eq, Debug)
pub struct ClaimBlock {
  kind : ClaimKind
  text : String
  evidence_ids : Array[String]
}

///|
pub fn ClaimBlock::kind(self : ClaimBlock) -> ClaimKind {
  self.kind
}

///|
pub fn ClaimBlock::text(self : ClaimBlock) -> String {
  self.text
}

///|
pub fn ClaimBlock::evidence_ids(self : ClaimBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
#derive(Eq, Debug)
pub struct ParagraphBlock {
  text : String
}

///|
pub fn ParagraphBlock::text(self : ParagraphBlock) -> String {
  self.text
}

///|
#derive(Eq, Debug)
pub struct MermaidBlock {
  diagram : MermaidDiagram
  evidence_ids : Array[String]
}

///|
pub fn MermaidBlock::diagram(self : MermaidBlock) -> MermaidDiagram {
  self.diagram
}

///|
pub fn MermaidBlock::evidence_ids(self : MermaidBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
#derive(Eq, Debug)
pub struct TableBlock {
  headers : Array[String]
  rows : Array[Array[String]]
  evidence_ids : Array[String]
}

///|
pub fn TableBlock::headers(self : TableBlock) -> ArrayView[String] {
  self.headers[:]
}

///|
pub fn TableBlock::rows(self : TableBlock) -> ArrayView[Array[String]] {
  self.rows[:]
}

///|
pub fn TableBlock::evidence_ids(self : TableBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
#derive(Eq, Debug)
pub struct CodeBlock {
  language : String
  text : String
  evidence_ids : Array[String]
}

///|
pub fn CodeBlock::language(self : CodeBlock) -> String {
  self.language
}

///|
pub fn CodeBlock::text(self : CodeBlock) -> String {
  self.text
}

///|
pub fn CodeBlock::evidence_ids(self : CodeBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
#derive(Eq, Debug)
pub struct ListBlock {
  ordered : Bool
  items : Array[String]
  evidence_ids : Array[String]
}

///|
pub fn ListBlock::ordered(self : ListBlock) -> Bool {
  self.ordered
}

///|
pub fn ListBlock::items(self : ListBlock) -> ArrayView[String] {
  self.items[:]
}

///|
pub fn ListBlock::evidence_ids(self : ListBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
#derive(Eq, Debug)
pub(all) enum CalloutKind {
  Note
  Warning
  Inference
}

///|
pub fn CalloutKind::parse(input : String) -> Result[CalloutKind, DocumentError] {
  if input == "note" {
    Ok(Note)
  } else if input == "warning" {
    Ok(Warning)
  } else if input == "inference" {
    Ok(Inference)
  } else {
    Err(InvalidCalloutKind(input))
  }
}

///|
pub fn CalloutKind::to_string(self : CalloutKind) -> String {
  match self {
    Note => "note"
    Warning => "warning"
    Inference => "inference"
  }
}

///|
#derive(Eq, Debug)
pub struct CalloutBlock {
  kind : CalloutKind
  text : String
  evidence_ids : Array[String]
}

///|
pub fn CalloutBlock::kind(self : CalloutBlock) -> CalloutKind {
  self.kind
}

///|
pub fn CalloutBlock::text(self : CalloutBlock) -> String {
  self.text
}

///|
pub fn CalloutBlock::evidence_ids(self : CalloutBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
#derive(Eq, Debug)
pub struct CitationBlock {
  evidence_ids : Array[String]
}

///|
pub fn CitationBlock::evidence_ids(self : CitationBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
#derive(Eq, Debug)
pub(all) enum Block {
  Heading(HeadingBlock)
  Claim(ClaimBlock)
  Paragraph(ParagraphBlock)
  Mermaid(MermaidBlock)
  Table(TableBlock)
  Code(CodeBlock)
  List(ListBlock)
  Callout(CalloutBlock)
  Toc
  Citation(CitationBlock)
}

///|
pub fn Block::evidence_ids(self : Block) -> Array[String] {
  match self {
    Claim(claim) => claim.evidence_ids.copy()
    Mermaid(block) => block.evidence_ids.copy()
    Table(block) => block.evidence_ids.copy()
    Code(block) => block.evidence_ids.copy()
    List(block) => block.evidence_ids.copy()
    Callout(block) => block.evidence_ids.copy()
    Citation(block) => block.evidence_ids.copy()
    _ => []
  }
}

///|
#derive(Eq, Debug)
pub struct PageIr {
  schema_version : Int32
  page_id : String
  confidence : Confidence
  blocks : Array[Block]
}

///|
pub fn PageIr::schema_version(self : PageIr) -> Int32 {
  self.schema_version
}

///|
pub fn PageIr::page_id(self : PageIr) -> String {
  self.page_id
}

///|
pub fn PageIr::confidence(self : PageIr) -> Confidence {
  self.confidence
}

///|
pub fn PageIr::blocks(self : PageIr) -> ArrayView[Block] {
  self.blocks[:]
}

///|
pub fn PageIr::cited_evidence_ids(self : PageIr) -> Array[String] {
  let out : Array[String] = []
  for block in self.blocks {
    for evidence_id in block.evidence_ids() {
      out.push(evidence_id)
    }
  }
  out
}
