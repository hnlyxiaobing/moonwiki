// PageFacts value types (ADR-033 Phase 2).
//
// Every fact record carries the page evidence ids it was derived from. Facts
// never carry executable content, credentials or model-authored prose; the
// deterministic compiler consumes only these records.

///|
/// One evidence coordinate bound to a fact.
#derive(Eq, Debug)
pub(all) struct FactEvidenceCoord {
  evidence_id : String
  path : String
  start_line : Int32
  end_line : Int32
}

///|
/// Package-level fact (package root, role, manifest and entry metadata).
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
/// One file in the page evidence scope (generic fact for every language).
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
/// One extracted symbol declaration with its signature line (only for
/// languages with a deterministic symbol extractor; never fabricated).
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
/// One dependency fact: either an import/require reference edge or a package
/// graph edge. `to_path`/`to_package` may be empty when unresolved; nothing is
/// fabricated to fill an unresolved edge.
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
/// One entry point fact from the package graph.
#derive(Eq, Debug)
pub(all) struct FactEntry {
  package_root : String
  kind : String
  path : String
  evidence_ids : Array[String]
}

///|
/// One configuration key/value fact extracted from config/manifest evidence.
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
/// One test fact (a test symbol name when extracted, otherwise a test file).
#derive(Eq, Debug)
pub(all) struct FactTest {
  path : String
  name : String
  line : Int32
  evidence_ids : Array[String]
}

///|
/// One coverage observation fact (from coverage evidence items).
#derive(Eq, Debug)
pub(all) struct FactCoverage {
  label : String
  text : String
  evidence_ids : Array[String]
}

///|
/// One sanitized evidence excerpt usable as a deterministic extension block.
#derive(Eq, Debug)
pub(all) struct FactExcerpt {
  path : String
  language : String
  category : String
  evidence_id : String
  text : String
}

///|
/// Structured fact card for one planned page (ADR-033 §4.2).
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
/// Maximum characters kept from one sanitized evidence excerpt.
pub const FACT_EXCERPT_MAX_CHARS : Int32 = 1_800

///|
/// Maximum characters kept for one signature cell/line.
pub const FACT_SIGNATURE_MAX_CHARS : Int32 = 160

///|
/// Input for building a page fact card. `items` must be the page's selected
/// evidence items; the builder sanitizes them again through
/// `@context.sanitize_evidence_table` before deriving any fact.
pub struct PageFactsInput {
  page_id : String
  package_root : String
  doc_kind : @document.DocKind
  language : String
  items : Array[@context.EvidenceItem]
  graph : @graph.PackageGraph
}

///|
/// Build a page fact input from the page identity and its selected evidence.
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
/// Input for the deterministic block compiler.
pub struct DeterministicInput {
  facts : PageFacts
  language : String
}

///|
/// Build deterministic compiler input from a fact card and the output language.
pub fn DeterministicInput::make(
  facts : PageFacts,
  language : String,
) -> DeterministicInput {
  DeterministicInput::{ facts, language, }
}

///|
/// Result of the deterministic block compiler.
pub struct DeterministicPage {
  ir : @document.PageIr
  facts : PageFacts
  warnings : Array[String]
}

///|
/// The compiled strict PageIr.
pub fn DeterministicPage::ir(self : DeterministicPage) -> @document.PageIr {
  self.ir
}

///|
/// The strict PageIr JSON body accepted by the existing pipeline gate.
pub fn DeterministicPage::ir_json(self : DeterministicPage) -> String {
  self.ir.to_json()
}

///|
/// The fact card the page was compiled from.
pub fn DeterministicPage::facts(self : DeterministicPage) -> PageFacts {
  self.facts
}

///|
/// Deterministic compiler warnings (fixed tags only, never source text).
pub fn DeterministicPage::warnings(self : DeterministicPage) -> Array[String] {
  self.warnings.copy()
}

///|
/// Whether the deterministic compiler supports this document kind
/// (ADR-033 §5.1: module/architecture/overview/flow/config/ops/index; the
/// remaining kinds stay on the existing `llm` path).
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
/// Rebuild a deterministic page container from a fact card and a strictly
/// parsed PageIr (used when a validated cached base payload is reused). The
/// caller must pass an IR parsed by `@document.PageIr::parse_json`.
pub fn deterministic_page_from_ir(
  facts : PageFacts,
  ir : @document.PageIr,
) -> DeterministicPage {
  DeterministicPage::{ ir, facts, warnings: [], }
}
