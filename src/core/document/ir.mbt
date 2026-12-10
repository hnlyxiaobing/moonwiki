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
/// One IR block.
///
/// Only the three block kinds the product spec allows are representable, so no
/// executable or vendor-specific content block can enter a `PageIr`.
#derive(Eq, Debug)
pub(all) enum Block {
  /// A heading.
  Heading(HeadingBlock)
  /// A fact or inference claim.
  Claim(ClaimBlock)
  /// A plain paragraph.
  Paragraph(ParagraphBlock)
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
