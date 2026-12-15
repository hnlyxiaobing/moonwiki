///|
/// Page-level confidence emitted by the model.
///
/// This is the IR value. The value written into the page frontmatter is a
/// separate, system-injected `RenderContext` field, so the model IR can never
/// override frontmatter metadata.
#derive(Eq, Debug)
pub(all) enum Confidence {
  /// High confidence.
  High
  /// Medium confidence.
  Medium
  /// Low confidence.
  Low
}

///|
/// The canonical lowercase spelling used in JSON and frontmatter.
pub fn Confidence::to_string(self : Confidence) -> String {
  match self {
    High => "high"
    Medium => "medium"
    Low => "low"
  }
}

///|
/// Parse the canonical lowercase spelling. Only `high`, `medium` and `low` are
/// accepted; any other casing or value yields `InvalidConfidence`.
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
/// Whether a claim asserts a fact or an inference.
///
/// The distinction is structural and is never collapsed: parsing preserves it
/// and rendering marks inferences explicitly.
#derive(Eq, Debug)
pub(all) enum ClaimKind {
  /// A factual claim, expected to carry evidence ids.
  Fact
  /// An explicitly labeled inference.
  Inference
}

///|
/// The canonical lowercase spelling used in JSON.
pub fn ClaimKind::to_string(self : ClaimKind) -> String {
  match self {
    Fact => "fact"
    Inference => "inference"
  }
}

///|
/// A heading block: a Markdown level (`1..=6`) plus plain heading text.
///
/// Text is stored verbatim; escaping happens at render time.
#derive(Eq, Debug)
pub struct HeadingBlock {
  level : Int32
  text : String
}

///|
/// The heading level, already validated to be in `1..=6` by the parser.
pub fn HeadingBlock::level(self : HeadingBlock) -> Int32 {
  self.level
}

///|
/// The heading text exactly as accepted from the IR.
pub fn HeadingBlock::text(self : HeadingBlock) -> String {
  self.text
}

///|
/// A claim block: `kind` (`fact` or `inference`), plain text and the ordered
/// evidence ids attached by the model.
///
/// Whether a `fact` really has evidence is validated by the document
/// validation segment (`M1-core-document-002`); this parser only preserves the
/// structure, including an empty `evidence_ids` array.
#derive(Eq, Debug)
pub struct ClaimBlock {
  kind : ClaimKind
  text : String
  evidence_ids : Array[String]
}

///|
/// Whether the claim is a fact or an inference.
pub fn ClaimBlock::kind(self : ClaimBlock) -> ClaimKind {
  self.kind
}

///|
/// The claim text exactly as accepted from the IR.
pub fn ClaimBlock::text(self : ClaimBlock) -> String {
  self.text
}

///|
/// The evidence ids in model order (a view, not a copy).
pub fn ClaimBlock::evidence_ids(self : ClaimBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
/// A plain paragraph block.
#derive(Eq, Debug)
pub struct ParagraphBlock {
  text : String
}

///|
/// The paragraph text exactly as accepted from the IR.
pub fn ParagraphBlock::text(self : ParagraphBlock) -> String {
  self.text
}

///|
/// A Mermaid diagram block: a validated diagram plus the evidence ids that
/// ground it. The diagram is already canonicalised by `parse_mermaid`, so a
/// rejected source can never enter a `PageIr`.
#derive(Eq, Debug)
pub struct MermaidBlock {
  diagram : MermaidDiagram
  evidence_ids : Array[String]
}

///|
/// The validated Mermaid diagram.
pub fn MermaidBlock::diagram(self : MermaidBlock) -> MermaidDiagram {
  self.diagram
}

///|
/// The evidence ids in model order (a view, not a copy).
pub fn MermaidBlock::evidence_ids(self : MermaidBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
/// A Markdown table block: `headers` is non-empty and every row carries exactly
/// `headers.length()` single-line cells.
#derive(Eq, Debug)
pub struct TableBlock {
  headers : Array[String]
  rows : Array[Array[String]]
  evidence_ids : Array[String]
}

///|
/// The table header cells.
pub fn TableBlock::headers(self : TableBlock) -> ArrayView[String] {
  self.headers[:]
}

///|
/// The table body rows (each row has the header width).
pub fn TableBlock::rows(self : TableBlock) -> ArrayView[Array[String]] {
  self.rows[:]
}

///|
/// The evidence ids in model order (a view, not a copy).
pub fn TableBlock::evidence_ids(self : TableBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
/// A fenced code block: an optional language token (validated at parse time)
/// plus multi-line literal text.
#derive(Eq, Debug)
pub struct CodeBlock {
  language : String
  text : String
  evidence_ids : Array[String]
}

///|
/// The optional code fence language token (empty for a plain fence).
pub fn CodeBlock::language(self : CodeBlock) -> String {
  self.language
}

///|
/// The literal code text.
pub fn CodeBlock::text(self : CodeBlock) -> String {
  self.text
}

///|
/// The evidence ids in model order (a view, not a copy).
pub fn CodeBlock::evidence_ids(self : CodeBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
/// A list block: ordered (`1.`) or bulleted (`-`), with non-empty items.
#derive(Eq, Debug)
pub struct ListBlock {
  ordered : Bool
  items : Array[String]
  evidence_ids : Array[String]
}

///|
/// True for an ordered (numbered) list.
pub fn ListBlock::ordered(self : ListBlock) -> Bool {
  self.ordered
}

///|
/// The list items in model order (a view, not a copy).
pub fn ListBlock::items(self : ListBlock) -> ArrayView[String] {
  self.items[:]
}

///|
/// The evidence ids in model order (a view, not a copy).
pub fn ListBlock::evidence_ids(self : ListBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
/// Callout kind (`note`, `warning` or `inference`).
#derive(Eq, Debug)
pub(all) enum CalloutKind {
  /// Advisory note.
  Note
  /// Warning.
  Warning
  /// Explicitly labeled inference.
  Inference
}

///|
/// Parse the canonical callout spelling (`note` / `warning` / `inference`).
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
/// The canonical lowercase spelling.
pub fn CalloutKind::to_string(self : CalloutKind) -> String {
  match self {
    Note => "note"
    Warning => "warning"
    Inference => "inference"
  }
}

///|
/// A callout block: a kind marker, single-line text and evidence ids.
#derive(Eq, Debug)
pub struct CalloutBlock {
  kind : CalloutKind
  text : String
  evidence_ids : Array[String]
}

///|
/// The callout kind.
pub fn CalloutBlock::kind(self : CalloutBlock) -> CalloutKind {
  self.kind
}

///|
/// The callout text exactly as accepted from the IR.
pub fn CalloutBlock::text(self : CalloutBlock) -> String {
  self.text
}

///|
/// The evidence ids in model order (a view, not a copy).
pub fn CalloutBlock::evidence_ids(self : CalloutBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
/// A standalone citation block: at least one evidence id.
#derive(Eq, Debug)
pub struct CitationBlock {
  evidence_ids : Array[String]
}

///|
/// The evidence ids in model order (a view, not a copy).
pub fn CitationBlock::evidence_ids(self : CitationBlock) -> ArrayView[String] {
  self.evidence_ids[:]
}

///|
/// One IR block.
///
/// Only the block kinds the product spec allows are representable, so no
/// executable or vendor-specific content block can enter a `PageIr`. Every
/// content block that can be grounded in the repository carries `evidence_ids`;
/// `Toc` is expanded by the renderer from the page's actual heading blocks.
#derive(Eq, Debug)
pub(all) enum Block {
  /// A heading.
  Heading(HeadingBlock)
  /// A fact or inference claim.
  Claim(ClaimBlock)
  /// A plain paragraph.
  Paragraph(ParagraphBlock)
  /// A validated Mermaid diagram.
  Mermaid(MermaidBlock)
  /// A Markdown table.
  Table(TableBlock)
  /// A fenced code block.
  Code(CodeBlock)
  /// An ordered or bulleted list.
  List(ListBlock)
  /// A note / warning / inference callout.
  Callout(CalloutBlock)
  /// A table-of-contents marker expanded from the page headings.
  Toc
  /// A standalone source citation.
  Citation(CitationBlock)
}

///|
/// The evidence ids attached to a block, in model order. Blocks that cannot
/// carry evidence (`Heading`, `Paragraph`, `Toc`) return an empty array.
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
/// A parsed page IR as defined by architecture §5.3.
///
/// Instances are only produced by `PageIr::parse_json`, which rejects unknown
/// fields, duplicate object keys and out-of-range values. The type carries no
/// system-injected frontmatter metadata.
#derive(Eq, Debug)
pub struct PageIr {
  schema_version : Int32
  page_id : String
  confidence : Confidence
  blocks : Array[Block]
}

///|
/// The schema version this package parses (always `1`).
pub fn PageIr::schema_version(self : PageIr) -> Int32 {
  self.schema_version
}

///|
/// The page identifier supplied by the plan (for example `modules/auth`).
pub fn PageIr::page_id(self : PageIr) -> String {
  self.page_id
}

///|
/// The model-reported page confidence.
pub fn PageIr::confidence(self : PageIr) -> Confidence {
  self.confidence
}

///|
/// The blocks in model order (a view, not a copy).
pub fn PageIr::blocks(self : PageIr) -> ArrayView[Block] {
  self.blocks[:]
}

///|
/// Every evidence id cited by the page in block order, duplicates preserved.
/// Used by the caller to resolve frontmatter `sources` across all
/// evidence-carrying blocks, not only claims.
pub fn PageIr::cited_evidence_ids(self : PageIr) -> Array[String] {
  let out : Array[String] = []
  for block in self.blocks {
    for evidence_id in block.evidence_ids() {
      out.push(evidence_id)
    }
  }
  out
}
