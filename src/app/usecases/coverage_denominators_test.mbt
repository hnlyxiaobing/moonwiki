// L1 offline regression for ADR-042 code denominator attachment in product
// coverage summaries and separation from report.json / report_hash.

///|
test "ADR-042 generate coverage carries eligible_code and eligible_supported_code while report.json omits them" {
  let model = LegacyBlocksModel::make(model_caps(), [])
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate for coverage denominators",
  )
  let code = match report.coverage.eligible_code() {
    Some(value) => value
    None => abort("expected eligible_code attached on product coverage")
  }
  let supported = match report.coverage.eligible_supported_code() {
    Some(value) => value
    None =>
      abort("expected eligible_supported_code attached on product coverage")
  }
  assert_true(code > 0, msg="fixture snapshot contains source-code paths")
  assert_true(supported >= 0 && supported <= code)
  assert_true(code <= report.coverage.eligible())
  let cov_json = report.coverage.to_json()
  assert_true(cov_json.contains("\"eligible_code\":" + code.to_string()))
  assert_true(
    cov_json.contains("\"eligible_supported_code\":" + supported.to_string()),
  )
  let scope_json = report.coverage.to_json_with_scope(
    None,
    None,
    false,
    [],
    [],
    [],
  )
  assert_true(scope_json.contains("\"eligible_code\":" + code.to_string()))
  match report.report {
    Some(r) => {
      assert_true(
        !r.to_json().contains("eligible_code"),
        msg="report.json must not gain additive coverage.json fields",
      )
      assert_true(report.coverage.graph_analyzed_ratio_bps() >= 0)
    }
    None => abort("expected committed report for accepted run")
  }
}
