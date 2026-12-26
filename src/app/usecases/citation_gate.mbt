///|
pub fn is_source_code_path(path : String) -> Bool {
  if path.has_prefix("src/") {
    return true
  }
  let lower = path.to_lower()
  for
    ext in [
      ".mbt", ".rs", ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts",
      ".py", ".go", ".java", ".kt", ".c", ".h", ".cc", ".cpp", ".hpp", ".cs", ".rb",
      ".php", ".swift", ".scala", ".sh", ".ps1", ".sql", ".vue", ".svelte", ".zig",
      ".lua", ".r", ".dart",
    ] {
    if lower.has_suffix(ext) {
      return true
    }
  }
  false
}

///|
pub fn evidence_has_source_path(evidence : Array[@model.Evidence]) -> Bool {
  for item in evidence {
    if is_source_code_path(item.path().to_string()) {
      return true
    }
  }
  false
}

///|
pub fn citation_gate_page_of(
  page_id : String,
  doc_kind : @document.DocKind,
  evidence : Array[@model.Evidence],
  metrics : @reporting.CitationPageMetrics,
) -> Result[@reporting.CitationGatePage, UseCaseError] {
  match
    @reporting.CitationGatePage::make(
      page_id,
      doc_kind.is_package_page(),
      evidence_has_source_path(evidence),
      metrics.valid_citations(),
      metrics.source_citations(),
    ) {
    Ok(value) => Ok(value)
    Err(e) => Err(from_reporting(e))
  }
}

///|
pub fn evaluate_citation_gate(
  threshold_bps : Int32,
  pages : Array[@reporting.CitationGatePage],
) -> Result[@reporting.CitationSourceGate, UseCaseError] {
  match @reporting.CitationSourceGate::evaluate(threshold_bps, pages) {
    Ok(value) => Ok(value)
    Err(e) => Err(from_reporting(e))
  }
}

///|
pub fn citation_gate_failure_error(
  gate : @reporting.CitationSourceGate,
) -> UseCaseError {
  ValidationFailed(gate.failure_detail())
}
