// Additive non-SPI reasoning token diagnostics summary for report.json (ADR-043).
//
// Emitted only when at least one provider attempt reported `reasoning_tokens`.
// Default runs omit the field so their report bytes and `report_hash` are
// byte-identical to runs before ADR-043. Always excluded from `report_hash`,
// `warnings` and `pages`.

///|
/// Diagnostic aggregate of provider-reported `reasoning_tokens` for one run.
#derive(Eq, Debug)
pub(all) struct ReasoningDiagnosticsSummary {
  attempts_with_reasoning : Int32
  total_reasoning_tokens : Int64
  reasoning_truncated_attempts : Int32
}

///|
/// Build and validate a reasoning diagnostics summary. Counts are
/// non-negative and `reasoning_truncated_attempts` never exceeds
/// `attempts_with_reasoning`.
pub fn ReasoningDiagnosticsSummary::make(
  attempts_with_reasoning : Int32,
  total_reasoning_tokens : Int64,
  reasoning_truncated_attempts : Int32,
) -> Result[ReasoningDiagnosticsSummary, ReportingError] {
  if attempts_with_reasoning < 0 || total_reasoning_tokens < 0L {
    return Err(NegativeValue("reasoning_diagnostics.tokens"))
  }
  if reasoning_truncated_attempts < 0 ||
    reasoning_truncated_attempts > attempts_with_reasoning {
    return Err(
      NegativeValue("reasoning_diagnostics.reasoning_truncated_attempts"),
    )
  }
  Ok(ReasoningDiagnosticsSummary::{
    attempts_with_reasoning,
    total_reasoning_tokens,
    reasoning_truncated_attempts,
  })
}

///|
/// Serialize one reasoning diagnostics summary as a compact JSON object.
pub fn reasoning_diagnostics_json(
  summary : ReasoningDiagnosticsSummary,
) -> String {
  "{\"attempts_with_reasoning\":" +
  summary.attempts_with_reasoning.to_string() +
  ",\"total_reasoning_tokens\":" +
  summary.total_reasoning_tokens.to_string() +
  ",\"reasoning_truncated_attempts\":" +
  summary.reasoning_truncated_attempts.to_string() +
  "}"
}
