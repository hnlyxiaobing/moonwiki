// L0 tests for ADR-042 additive `eligible_code` / `eligible_supported_code`
// denominator fields and `graph_analyzed / eligible_code` target ratio.

///|
test "ADR-042 code denominators default to absent and stay out of legacy bytes" {
  let input = @reporting.CoverageInput::make([path("src/lib.mbt")], []).with_graph_analyzed([
      path("src/lib.mbt"),
      path("README.md"),
    ],
  )
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: " + e.message())
  }
  assert_true(summary.eligible_code() is None)
  assert_true(summary.eligible_supported_code() is None)
  assert_true(summary.graph_analyzed_code_ratio_bps() is None)
  assert_true(!summary.to_json().contains("eligible_code"))
  assert_true(!summary.to_json().contains("eligible_supported_code"))
  assert_true(
    !summary
    .to_json_with_scope(None, None, false, [], [], [])
    .contains("eligible_code"),
  )
  assert_true(
    !@reporting.coverage_markdown(summary, None).contains("eligible_code"),
  )
}

///|
test "ADR-042 with_code_denominators validates bounds and exposes target ratio on eligible_code" {
  let input = @reporting.CoverageInput::make([path("src/lib.mbt")], []).with_graph_analyzed([
      path("src/lib.mbt"),
      path("README.md"),
    ],
  )
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: " + e.message())
  }
  // eligible == 4; code == 3, supported == 2, graph_analyzed == 2.
  assert_eq(summary.eligible(), 4)
  assert_eq(summary.graph_analyzed_ratio_bps(), 5000)
  assert_true(summary.with_code_denominators(-1, 0) is Err(_))
  assert_true(summary.with_code_denominators(2, -1) is Err(_))
  assert_true(summary.with_code_denominators(2, 3) is Err(_))
  assert_true(summary.with_code_denominators(5, 2) is Err(_))

  let enriched = match summary.with_code_denominators(3, 2) {
    Ok(value) => value
    Err(e) => abort("expected valid code denominators: " + e.message())
  }
  assert_eq(enriched.eligible_code(), Some(3))
  assert_eq(enriched.eligible_supported_code(), Some(2))
  // 2 / 3 (eligible_code), NOT 2 / 2 (supported subset) and NOT 2 / 4 (eligible).
  assert_eq(enriched.graph_analyzed_code_ratio_bps(), Some(6666))
  assert_eq(enriched.graph_analyzed_ratio_bps(), 5000)
  let json = enriched.to_json()
  assert_true(json.contains("\"eligible_code\":3"), msg=json)
  assert_true(json.contains("\"eligible_supported_code\":2"), msg=json)
  assert_true(json.contains("\"graph_analyzed_code_ratio_bps\":6666"), msg=json)
  assert_true(
    enriched
    .to_json_with_scope(None, None, false, [], [], [])
    .contains("\"eligible_code\":3"),
  )
  let md = @reporting.coverage_markdown(enriched, None)
  assert_true(md.contains("- eligible_code: 3"), msg=md)
  assert_true(md.contains("- eligible_supported_code: 2"), msg=md)

  let zero_code = match summary.with_code_denominators(0, 0) {
    Ok(value) => value
    Err(e) => abort(e.message())
  }
  assert_eq(zero_code.graph_analyzed_code_ratio_bps(), Some(0))
}
