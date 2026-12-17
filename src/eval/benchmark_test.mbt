// L0 tests for the L4 offline benchmark (ADR-012 §F).

///|
fn bench_metrics(
  contract : Int32,
  citation : Int32,
  line : Int32,
  rubric : Int32,
  support : Int32,
  placeholder : Int32,
) -> @eval.BenchmarkMetrics {
  @eval.BenchmarkMetrics::{
    schema_version: 1,
    fixture: "test",
    pages: 10,
    accepted_pages: 10,
    contract_pass_bps: contract,
    citation_audit_pass_bps: citation,
    citation_line_accuracy_bps: line,
    rubric_score_bps: rubric,
    assertion_support_bps: support,
    placeholder_ratio_bps: placeholder,
    tokens_input: 100,
    tokens_output: 50,
    tokens_total: 150,
    deterministic: true,
  }
}

///|
test "benchmark thresholds pass when every metric meets the bar" {
  let metrics = bench_metrics(10_000, 10_000, 10_000, 6_000, 9_000, 0)
  let violations = @eval.evaluate_benchmark_thresholds(
    metrics,
    @eval.default_benchmark_thresholds(),
  )
  assert_true(violations.length() == 0, msg="clean metrics pass")
}

///|
test "benchmark thresholds fail individually" {
  let thresholds = @eval.default_benchmark_thresholds()
  let contract = @eval.evaluate_benchmark_thresholds(
    bench_metrics(9_000, 10_000, 10_000, 6_000, 9_000, 0),
    thresholds,
  )
  assert_true(contract.length() == 1, msg="contract violation")
  assert_true(contract[0].has_prefix("contract_pass_bps"), msg=contract[0])
  let citation = @eval.evaluate_benchmark_thresholds(
    bench_metrics(10_000, 9_000, 10_000, 6_000, 9_000, 0),
    thresholds,
  )
  assert_true(citation.length() == 1, msg="citation violation")
  let line = @eval.evaluate_benchmark_thresholds(
    bench_metrics(10_000, 10_000, 9_000, 6_000, 9_000, 0),
    thresholds,
  )
  assert_true(line.length() == 1, msg="line accuracy violation")
  let rubric = @eval.evaluate_benchmark_thresholds(
    bench_metrics(10_000, 10_000, 10_000, 4_000, 9_000, 0),
    thresholds,
  )
  assert_true(rubric.length() == 1, msg="rubric violation")
  let support = @eval.evaluate_benchmark_thresholds(
    bench_metrics(10_000, 10_000, 10_000, 6_000, 7_000, 0),
    thresholds,
  )
  assert_true(support.length() == 1, msg="support violation")
  let placeholder = @eval.evaluate_benchmark_thresholds(
    bench_metrics(10_000, 10_000, 10_000, 6_000, 9_000, 1_000),
    thresholds,
  )
  assert_true(placeholder.length() == 1, msg="placeholder violation")
}

///|
test "benchmark skips unmeasurable metrics instead of fabricating zero" {
  let metrics = bench_metrics(10_000, 10_000, -1, -1, -1, 0)
  let violations = @eval.evaluate_benchmark_thresholds(
    metrics,
    @eval.default_benchmark_thresholds(),
  )
  assert_true(
    violations.length() == 0,
    msg="null metrics are excluded from threshold evaluation",
  )
  let result = @eval.benchmark_result_json(
    metrics,
    @eval.default_benchmark_thresholds(),
    violations,
  )
  assert_true(
    result.contains("\"citation_line_accuracy_bps\":null"),
    msg=result,
  )
  assert_true(result.contains("\"rubric_score_bps\":null"), msg=result)
  assert_true(result.contains("\"ok\":true"), msg=result)
}

///|
test "offline benchmark is deterministic and passes its own gate" {
  let first = match @eval.run_offline_benchmark() {
    Ok(value) => value
    Err(e) => abort("offline benchmark: " + e.message())
  }
  let second = match @eval.run_offline_benchmark() {
    Ok(value) => value
    Err(e) => abort("offline benchmark: " + e.message())
  }
  let (first_json, first_ok) = first
  let (second_json, second_ok) = second
  assert_true(first_json == second_json, msg="same input yields identical JSON")
  assert_true(first_ok, msg=first_json)
  assert_true(second_ok, msg=second_json)
  assert_true(
    first_json.contains("\"contract_pass_bps\":10000"),
    msg=first_json,
  )
}
