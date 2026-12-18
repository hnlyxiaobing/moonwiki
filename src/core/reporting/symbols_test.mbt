// Blackbox L0 tests for the additive `symbols` report summary (ADR-014).

///|
test "symbol summary serializes with fixed key order and participates in the hash" {
  let summary = match
    @reporting.SymbolSummary::make(3, 7, 2, 1, [
      "symbol-extract:unresolved-imports:1", "symbol-extract:unsupported:markdown",
      "symbol-extract:unresolved-imports:1",
    ]) {
    Ok(value) => value
    Err(e) => abort("valid symbol summary rejected: " + e.message())
  }
  assert_eq(summary.files_parsed(), 3)
  assert_eq(summary.symbols(), 7)
  assert_eq(summary.reference_edges(), 2)
  assert_eq(summary.unresolved_imports(), 1)
  let warnings = summary.warnings()
  assert_eq(warnings.length(), 2)
  assert_eq(warnings[0], "symbol-extract:unresolved-imports:1")
  assert_eq(warnings[1], "symbol-extract:unsupported:markdown")
  let report = report_on(base_input().with_symbols(summary), sample_snapshot())
  let json = report.to_json()
  assert_true(
    json.contains(
      "\"symbols\":{\"files_parsed\":3,\"symbols\":7,\"reference_edges\":2,\"unresolved_imports\":1,\"warnings\":[\"symbol-extract:unresolved-imports:1\",\"symbol-extract:unsupported:markdown\"]}",
    ),
    msg=json,
  )
  match report.symbols() {
    Some(value) => assert_eq(value.symbols(), 7)
    None => abort("attached symbol summary missing")
  }
  let bare = report_on(base_input(), sample_snapshot())
  assert_true(bare.to_json().contains("\"symbols\":null"), msg=bare.to_json())
  assert_true(
    report.report_hash() != bare.report_hash(),
    msg="symbol summary participates in the hash",
  )
  let repeat = report_on(base_input().with_symbols(summary), sample_snapshot())
  assert_eq(report.to_json(), repeat.to_json())
  assert_eq(report.report_hash(), repeat.report_hash())
  let zero = @reporting.SymbolSummary::zero()
  assert_eq(zero.files_parsed(), 0)
  assert_eq(zero.symbols(), 0)
  assert_eq(zero.warnings().length(), 0)
}

///|
test "symbol summary rejects negative counts and blank warnings" {
  match @reporting.SymbolSummary::make(-1, 0, 0, 0, []) {
    Err(_) => ()
    Ok(_) => abort("negative files_parsed rejected")
  }
  match @reporting.SymbolSummary::make(0, -1, 0, 0, []) {
    Err(_) => ()
    Ok(_) => abort("negative symbols rejected")
  }
  match @reporting.SymbolSummary::make(0, 0, -1, 0, []) {
    Err(_) => ()
    Ok(_) => abort("negative reference_edges rejected")
  }
  match @reporting.SymbolSummary::make(0, 0, 0, -1, []) {
    Err(_) => ()
    Ok(_) => abort("negative unresolved_imports rejected")
  }
  match @reporting.SymbolSummary::make(0, 0, 0, 0, ["  "]) {
    Err(_) => ()
    Ok(_) => abort("blank warning rejected")
  }
}
