// L0 tests for ADR-043 non-hash reasoning_diagnostics report section.

///|
test "reasoning_diagnostics validates counts and relationships" {
  match @reporting.ReasoningDiagnosticsSummary::make(2, 1500L, 1) {
    Ok(summary) => {
      assert_eq(summary.attempts_with_reasoning, 2)
      assert_eq(summary.total_reasoning_tokens, 1500L)
      assert_eq(summary.reasoning_truncated_attempts, 1)
    }
    Err(e) => abort("expected valid summary: " + e.message())
  }
  assert_true(@reporting.ReasoningDiagnosticsSummary::make(-1, 0L, 0) is Err(_))
  assert_true(@reporting.ReasoningDiagnosticsSummary::make(1, -1L, 0) is Err(_))
  assert_true(
    @reporting.ReasoningDiagnosticsSummary::make(1, 10L, -1) is Err(_),
  )
  assert_true(@reporting.ReasoningDiagnosticsSummary::make(1, 10L, 2) is Err(_))
}

///|
test "reasoning_diagnostics is omitted when absent and excluded from report_hash" {
  let base = report_of(base_input())
  assert_true(base.reasoning_diagnostics() is None)
  assert_true(!base.to_json().contains("reasoning_diagnostics"))

  let summary = match
    @reporting.ReasoningDiagnosticsSummary::make(3, 2200L, 1) {
    Ok(value) => value
    Err(e) => abort(e.message())
  }
  let enriched = report_of(base_input().with_reasoning_diagnostics(summary))
  assert_eq(enriched.report_hash(), base.report_hash())
  assert_true(enriched.reasoning_diagnostics() == Some(summary))
  assert_true(
    enriched
    .to_json()
    .contains(
      "\"reasoning_diagnostics\":{\"attempts_with_reasoning\":3,\"total_reasoning_tokens\":2200,\"reasoning_truncated_attempts\":1}",
    ),
  )
  assert_true(enriched.to_json().has_suffix("}"))
}
