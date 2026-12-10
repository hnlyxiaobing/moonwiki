// Adapters from core:reporting@v1 to EvidenceItem.
//
// Converts CoverageSummary and ValidationSummary into context evidence
// items so they can be included in the ContextPack alongside chunk and
// PageIR evidence. This satisfies the contract requirement that page IR
// validation results (four-family tallies) become evidence items.

///|
/// Build a Coverage evidence item from a reporting CoverageSummary.
///
/// The item carries an evidence_id derived from the source snapshot and
/// coverage identity. The text is a deterministic summary line.
pub fn EvidenceItem::from_coverage_summary(
  summary : @reporting.CoverageSummary,
  evidence_id : String,
  snapshot_id : String,
) -> Result[EvidenceItem, ContextError] {
  let meta : Array[String] = []
  meta.push("kind=coverage")
  meta.push("snapshot_id=" + snapshot_id)
  let text = "Coverage: eligible=" +
    summary.eligible().to_string() +
    " analyzed=" +
    summary.analyzed().to_string() +
    " skipped=" +
    summary.skipped().to_string() +
    " uncovered=" +
    summary.uncovered().to_string()
  EvidenceItem::make(evidence_id, Coverage, None, 0.0, text, meta)
}

///|
/// Build a Coverage evidence item from a single reporting ValidationSummary.
///
/// Emits one line per validation category with its error and warning counts,
/// plus the total error/warning tallies. Validation items with codes are
/// rendered as structured lines.
pub fn EvidenceItem::from_validation_summary(
  validation : @reporting.ValidationSummary,
  evidence_id : String,
  page_id : String,
) -> Result[EvidenceItem, ContextError] {
  let meta : Array[String] = []
  meta.push("kind=validation")
  meta.push("page_id=" + page_id)
  let mut text = "Validation: errors=" +
    validation.total_errors().to_string() +
    " warnings=" +
    validation.total_warnings().to_string() +
    "\n"
  for item in validation.items() {
    text = text +
      "  [" +
      item.category().to_string() +
      "/" +
      item.severity().to_string() +
      "] " +
      item.code() +
      " x" +
      item.count().to_string() +
      "\n"
  }
  EvidenceItem::make(evidence_id, Coverage, None, 0.0, text, meta)
}

///|
/// Build a Coverage evidence item from a skipped path observation.
pub fn EvidenceItem::from_coverage_skip(
  skip : @reporting.CoverageSkip,
  evidence_id : String,
) -> Result[EvidenceItem, ContextError] {
  let path = skip.path()
  let meta : Array[String] = []
  meta.push("kind=coverage")
  let text = "Skipped: " + path.to_string() + " reason=" + skip.reason()
  EvidenceItem::make(evidence_id, Coverage, Some(path), 0.0, text, meta)
}
