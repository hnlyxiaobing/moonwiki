///|
#derive(Eq, Debug)
pub struct SymbolSummary {
  files_parsed : Int32
  symbols : Int32
  reference_edges : Int32
  unresolved_imports : Int32
  warnings : Array[String]
}

///|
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
pub fn SymbolSummary::files_parsed(self : SymbolSummary) -> Int32 {
  self.files_parsed
}

///|
pub fn SymbolSummary::symbols(self : SymbolSummary) -> Int32 {
  self.symbols
}

///|
pub fn SymbolSummary::reference_edges(self : SymbolSummary) -> Int32 {
  self.reference_edges
}

///|
pub fn SymbolSummary::unresolved_imports(self : SymbolSummary) -> Int32 {
  self.unresolved_imports
}

///|
pub fn SymbolSummary::warnings(self : SymbolSummary) -> Array[String] {
  self.warnings.copy()
}

///|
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
