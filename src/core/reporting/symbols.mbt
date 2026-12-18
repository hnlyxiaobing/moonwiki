// Symbol/reference graph statistics added additively to `report.json`
// (ADR-014). All values are deterministic aggregates over caller-supplied
// extraction results: no clock, filesystem, network or source text echo.

///|
/// Aggregate of the symbol/reference extraction for one run (additive
/// schema-v1 member `symbols` in `report.json`).
///
/// `files_parsed` counts files whose language was supported by the extractor;
/// `symbols` and `reference_edges` count extracted symbols and resolved
/// reference edges; `unresolved_imports` counts import directives without a
/// resolved repository target; `warnings` holds stable non-blank warning tags
/// (sorted and de-duplicated) such as
/// `symbol-extract:unsupported:<language>` and
/// `symbol-extract:unresolved-imports:<n>`.
#derive(Eq, Debug)
pub struct SymbolSummary {
  files_parsed : Int32
  symbols : Int32
  reference_edges : Int32
  unresolved_imports : Int32
  warnings : Array[String]
}

///|
/// Construct a validated symbol summary. Counts must be non-negative; every
/// warning tag must be non-blank and free of control characters. Warnings are
/// sorted and de-duplicated so equal inputs serialize byte-identically.
pub fn SymbolSummary::make(
  files_parsed : Int32,
  symbols : Int32,
  reference_edges : Int32,
  unresolved_imports : Int32,
  warnings : Array[String],
) -> Result[SymbolSummary, ReportingError] {
  if files_parsed < 0 {
    return Err(NegativeValue("symbols.files_parsed"))
  }
  if symbols < 0 {
    return Err(NegativeValue("symbols.symbols"))
  }
  if reference_edges < 0 {
    return Err(NegativeValue("symbols.reference_edges"))
  }
  if unresolved_imports < 0 {
    return Err(NegativeValue("symbols.unresolved_imports"))
  }
  for warning in warnings {
    match require_text(warning, "symbols.warnings") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(SymbolSummary::{
    files_parsed,
    symbols,
    reference_edges,
    unresolved_imports,
    warnings: sort_and_dedupe(warnings),
  })
}

///|
/// The zero summary (extraction ran and found nothing).
pub fn SymbolSummary::zero() -> SymbolSummary {
  SymbolSummary::{
    files_parsed: 0,
    symbols: 0,
    reference_edges: 0,
    unresolved_imports: 0,
    warnings: [],
  }
}

///|
/// Number of files parsed with a supported language.
pub fn SymbolSummary::files_parsed(self : SymbolSummary) -> Int32 {
  self.files_parsed
}

///|
/// Number of extracted symbols.
pub fn SymbolSummary::symbols(self : SymbolSummary) -> Int32 {
  self.symbols
}

///|
/// Number of resolved reference edges.
pub fn SymbolSummary::reference_edges(self : SymbolSummary) -> Int32 {
  self.reference_edges
}

///|
/// Number of unresolved import directives.
pub fn SymbolSummary::unresolved_imports(self : SymbolSummary) -> Int32 {
  self.unresolved_imports
}

///|
/// Sorted, de-duplicated warning tags.
pub fn SymbolSummary::warnings(self : SymbolSummary) -> Array[String] {
  self.warnings.copy()
}

///|
/// Serialize the symbol summary; `null` when the caller did not attach one.
/// Fixed key order: `files_parsed`, `symbols`, `reference_edges`,
/// `unresolved_imports`, `warnings`.
fn symbols_json(summary : SymbolSummary?) -> String {
  match summary {
    None => "null"
    Some(value) =>
      "{\"files_parsed\":" +
      value.files_parsed.to_string() +
      ",\"symbols\":" +
      value.symbols.to_string() +
      ",\"reference_edges\":" +
      value.reference_edges.to_string() +
      ",\"unresolved_imports\":" +
      value.unresolved_imports.to_string() +
      ",\"warnings\":" +
      json_string_array(value.warnings) +
      "}"
  }
}
