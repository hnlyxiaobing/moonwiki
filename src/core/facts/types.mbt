///|
#derive(Eq, Debug)
pub(all) struct FactEvidenceCoord {
  evidence_id : String
  path : String
  start_line : Int32
  end_line : Int32
}

///|
#derive(Eq, Debug)
pub(all) struct FactPackage {
  root : String
  role : String
  kind : String
  manifest_path : String?
  manifest_kind : String?
  entry_path : String?
  entry_kind : String?
  evidence_ids : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct FactFile {
  path : String
  language : String
  role : String
  start_line : Int32
  end_line : Int32
  evidence_ids : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct FactSymbol {
  path : String
  name : String
  kind : String
  container : String?
  start_line : Int32
  end_line : Int32
  signature : String
  language : String
  evidence_ids : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct FactDependency {
  from_path : String
  from_package : String
  to_package : String
  specifier : String
  to_path : String
  kind : String
  line : Int32
  evidence_ids : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct FactEntry {
  package_root : String
  kind : String
  path : String
  evidence_ids : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct FactConfigKey {
  path : String
  key : String
  value : String
  line : Int32
  is_default : Bool
  evidence_ids : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct FactTest {
  path : String
  name : String
  line : Int32
  evidence_ids : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct FactCoverage {
  label : String
  text : String
  evidence_ids : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct FactExcerpt {
  path : String
  language : String
  category : String
  evidence_id : String
  text : String
}

///|
#derive(Eq, Debug)
pub(all) struct PageFacts {
  page_id : String
  package_root : String
  doc_kind : @document.DocKind
  language : String
  package_fact : FactPackage?
  package_evidence_ids : Array[String]
  files : Array[FactFile]
  symbols : Array[FactSymbol]
  dependencies : Array[FactDependency]
  entries : Array[FactEntry]
  config_keys : Array[FactConfigKey]
  tests : Array[FactTest]
  coverage : Array[FactCoverage]
  evidence_coords : Array[FactEvidenceCoord]
  excerpts : Array[FactExcerpt]
  supported_languages : Array[String]
  unsupported_languages : Array[String]
  warnings : Array[String]
  dropped_sensitive_items : Int32
}

///|
pub const FACT_EXCERPT_MAX_CHARS : Int32 = 1_800

///|
pub const FACT_SIGNATURE_MAX_CHARS : Int32 = 160

///|
pub struct PageFactsInput {
  page_id : String
  package_root : String
  doc_kind : @document.DocKind
  language : String
  items : Array[@context.EvidenceItem]
  graph : @graph.PackageGraph
}

///|
pub fn PageFactsInput::make(
  page_id : String,
  package_root : String,
  doc_kind : @document.DocKind,
  language : String,
  items : Array[@context.EvidenceItem],
  graph : @graph.PackageGraph,
) -> PageFactsInput {
  PageFactsInput::{
    page_id,
    package_root,
    doc_kind,
    language,
    items: items.copy(),
    graph,
  }
}

///|
pub struct DeterministicInput {
  facts : PageFacts
  language : String
}

///|
pub fn DeterministicInput::make(
  facts : PageFacts,
  language : String,
) -> DeterministicInput {
  DeterministicInput::{ facts, language, }
}

///|
pub struct DeterministicPage {
  ir : @document.PageIr
  facts : PageFacts
  warnings : Array[String]
}

///|
pub fn DeterministicPage::ir(self : DeterministicPage) -> @document.PageIr {
  self.ir
}

///|
pub fn DeterministicPage::ir_json(self : DeterministicPage) -> String {
  self.ir.to_json()
}

///|
pub fn DeterministicPage::facts(self : DeterministicPage) -> PageFacts {
  self.facts
}

///|
pub fn DeterministicPage::warnings(self : DeterministicPage) -> Array[String] {
  self.warnings.copy()
}

///|
pub fn deterministic_compiler_supports(doc_kind : @document.DocKind) -> Bool {
  match doc_kind {
    @document.DocKind::Module
    | @document.DocKind::Architecture
    | @document.DocKind::Overview
    | @document.DocKind::Flow
    | @document.DocKind::Config
    | @document.DocKind::Ops
    | @document.DocKind::Index => true
    _ => false
  }
}

///|
pub fn deterministic_page_from_ir(
  facts : PageFacts,
  ir : @document.PageIr,
) -> DeterministicPage {
  DeterministicPage::{ ir, facts, warnings: [], }
}
