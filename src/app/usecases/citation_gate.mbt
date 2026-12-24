// Aggregate source-citation-ratio gate (ADR-017).
//
// Pure helpers shared by generate/update (pre-publish gate), `mw validate
// --strict` (IR sidecar re-check) and the config/CLI plumbing. The gate only
// aggregates numbers: failure diagnostics and report records never carry page
// prose, paths or credentials.

///|
/// Whether a repository path is source code for the source-citation ratio
/// (ADR-017): `src/**` or a product-code extension.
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
/// Whether the page evidence pool contains at least one source-code path. A
/// page whose pool has none is exempt from the gate as a whole (ADR-017).
pub fn evidence_has_source_path(evidence : Array[@model.Evidence]) -> Bool {
  for item in evidence {
    if is_source_code_path(item.path().to_string()) {
      return true
    }
  }
  false
}

///|
/// Build one gate page input from an accepted page's document kind, page
/// evidence pool and citation metrics. Only package-identity DocKinds count
/// toward the numerator/denominator; documentation-signal pages are ignored by
/// the gate.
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
/// Evaluate the aggregate source-citation-ratio gate (ADR-017). Threshold 0
/// explicitly disables the gate; a denominator below 10 waives it as
/// insufficient sample.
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
/// The stable blocking use-case error of a failed gate: code
/// `citation_source_ratio_low` plus aggregate numbers only.
pub fn citation_gate_failure_error(
  gate : @reporting.CitationSourceGate,
) -> UseCaseError {
  ValidationFailed(gate.failure_detail())
}
