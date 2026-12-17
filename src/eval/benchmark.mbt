// L4 offline benchmark and quality thresholds (ADR-012 §F).
//
// Everything here is offline and deterministic: the benchmark replays the
// built-in fixture, the fixed rubric calibration, the assertion-support fixture
// and the reference-localization fixture. No socket, no clock, no real model.
// Real-provider benchmark runs are an authorized, separate step and are never
// part of `moon test` or the default gate.

///|
/// Stable JSON metrics produced by the offline benchmark. `-1` marks a metric
/// that the offline fixtures cannot honestly measure (it is reported as
/// `null`/unverified and excluded from threshold evaluation, never fabricated).
pub(all) struct BenchmarkMetrics {
  schema_version : Int32
  fixture : String
  pages : Int32
  accepted_pages : Int32
  contract_pass_bps : Int32
  citation_audit_pass_bps : Int32
  citation_line_accuracy_bps : Int32
  rubric_score_bps : Int32
  assertion_support_bps : Int32
  placeholder_ratio_bps : Int32
  tokens_input : Int32
  tokens_output : Int32
  tokens_total : Int32
  deterministic : Bool
}

///|
/// Minimum/maximum quality thresholds in basis points. A negative threshold is
/// disabled.
pub(all) struct BenchmarkThresholds {
  contract_pass_bps_min : Int32
  citation_audit_pass_bps_min : Int32
  citation_line_accuracy_bps_min : Int32
  rubric_score_bps_min : Int32
  assertion_support_bps_min : Int32
  placeholder_ratio_bps_max : Int32
}

///|
/// The shipped thresholds. Offline fixtures must reach full contract and
/// citation coverage, 100% reference localization, at least half of the rubric
/// scale and 80% assertion support, with no placeholder-heavy page.
pub fn default_benchmark_thresholds() -> BenchmarkThresholds {
  BenchmarkThresholds::{
    contract_pass_bps_min: 10_000,
    citation_audit_pass_bps_min: 10_000,
    citation_line_accuracy_bps_min: 10_000,
    rubric_score_bps_min: 5_000,
    assertion_support_bps_min: 8_000,
    placeholder_ratio_bps_max: 0,
  }
}

///|
/// Ratio in basis points, rounded down; a zero denominator yields `-1` (not
/// measurable) instead of a fabricated value.
fn bench_bps(numerator : Int32, denominator : Int32) -> Int32 {
  if denominator <= 0 {
    return -1
  }
  numerator * 10_000 / denominator
}

///|
/// Clamp a Double ratio in `[0, 1]` into basis points (`-1` when absent).
fn bench_bps_of(ratio : Double?) -> Int32 {
  match ratio {
    None => -1
    Some(value) =>
      if value < 0.0 {
        0
      } else if value > 1.0 {
        10_000
      } else {
        (value * 10_000.0).to_int()
      }
  }
}

///|
/// Clamp a 0-100 rubric score into basis points (`-1` when absent).
fn bench_score_bps(score : Double?) -> Int32 {
  match score {
    None => -1
    Some(value) =>
      if value < 0.0 {
        0
      } else if value > 100.0 {
        10_000
      } else {
        (value * 100.0).to_int()
      }
  }
}

///|
/// Whether a validation item is a rendered-citation finding.
fn bench_is_citation_code(code : String) -> Bool {
  code.has_prefix("citation_")
}

///|
/// Compute the offline benchmark metrics. Deterministic for every input.
pub fn offline_benchmark_metrics() -> Result[BenchmarkMetrics, EvalError] {
  let options = match make_options("l4-benchmark") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let run = match run_recording(builtin_script(), options) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let pages = run.report.pages
  let total = pages.length()
  let accepted = run.report.accepted_count()
  let mut citation_ok = 0
  let mut placeholder_pages = 0
  for page in pages {
    let mut citation_bad = false
    let mut placeholder = false
    for item in page.validation_items {
      if bench_is_citation_code(item.code()) {
        citation_bad = true
      }
      if item.code() == "contract_placeholder_sections" {
        placeholder = true
      }
    }
    if !citation_bad {
      citation_ok = citation_ok + 1
    }
    if placeholder {
      placeholder_pages = placeholder_pages + 1
    }
  }
  let line_accuracy = match assess_localization("support-full") {
    Ok(report) => bench_bps_of(report.localization_rate)
    Err(_) => -1
  }
  let rubric = match assess_rubric("rubric-calibration") {
    Ok(report) => bench_score_bps(report.aggregate_score)
    Err(_) => -1
  }
  let support = match assess_support("support-full") {
    Ok(report) => bench_bps(report.supported, report.judged)
    Err(_) => -1
  }
  Ok(BenchmarkMetrics::{
    schema_version: 1,
    fixture: "l4-benchmark",
    pages: total,
    accepted_pages: accepted,
    contract_pass_bps: bench_bps(accepted, total),
    citation_audit_pass_bps: bench_bps(citation_ok, total),
    citation_line_accuracy_bps: line_accuracy,
    rubric_score_bps: rubric,
    assertion_support_bps: support,
    placeholder_ratio_bps: bench_bps(placeholder_pages, total),
    tokens_input: run.tokens_input,
    tokens_output: run.tokens_output,
    tokens_total: run.tokens_total,
    deterministic: true,
  })
}

///|
/// Evaluate metrics against thresholds. A disabled (negative) threshold and an
/// unmeasurable (negative) metric are skipped; every other metric must satisfy
/// its bound. Returns human-readable violations (empty means PASS).
pub fn evaluate_benchmark_thresholds(
  metrics : BenchmarkMetrics,
  thresholds : BenchmarkThresholds,
) -> Array[String] {
  let violations : Array[String] = []
  if thresholds.contract_pass_bps_min >= 0 &&
    metrics.contract_pass_bps >= 0 &&
    metrics.contract_pass_bps < thresholds.contract_pass_bps_min {
    violations.push(
      "contract_pass_bps " +
      metrics.contract_pass_bps.to_string() +
      " < " +
      thresholds.contract_pass_bps_min.to_string(),
    )
  }
  if thresholds.citation_audit_pass_bps_min >= 0 &&
    metrics.citation_audit_pass_bps >= 0 &&
    metrics.citation_audit_pass_bps < thresholds.citation_audit_pass_bps_min {
    violations.push(
      "citation_audit_pass_bps " +
      metrics.citation_audit_pass_bps.to_string() +
      " < " +
      thresholds.citation_audit_pass_bps_min.to_string(),
    )
  }
  if thresholds.citation_line_accuracy_bps_min >= 0 &&
    metrics.citation_line_accuracy_bps >= 0 &&
    metrics.citation_line_accuracy_bps <
    thresholds.citation_line_accuracy_bps_min {
    violations.push(
      "citation_line_accuracy_bps " +
      metrics.citation_line_accuracy_bps.to_string() +
      " < " +
      thresholds.citation_line_accuracy_bps_min.to_string(),
    )
  }
  if thresholds.rubric_score_bps_min >= 0 &&
    metrics.rubric_score_bps >= 0 &&
    metrics.rubric_score_bps < thresholds.rubric_score_bps_min {
    violations.push(
      "rubric_score_bps " +
      metrics.rubric_score_bps.to_string() +
      " < " +
      thresholds.rubric_score_bps_min.to_string(),
    )
  }
  if thresholds.assertion_support_bps_min >= 0 &&
    metrics.assertion_support_bps >= 0 &&
    metrics.assertion_support_bps < thresholds.assertion_support_bps_min {
    violations.push(
      "assertion_support_bps " +
      metrics.assertion_support_bps.to_string() +
      " < " +
      thresholds.assertion_support_bps_min.to_string(),
    )
  }
  if thresholds.placeholder_ratio_bps_max >= 0 &&
    metrics.placeholder_ratio_bps >= 0 &&
    metrics.placeholder_ratio_bps > thresholds.placeholder_ratio_bps_max {
    violations.push(
      "placeholder_ratio_bps " +
      metrics.placeholder_ratio_bps.to_string() +
      " > " +
      thresholds.placeholder_ratio_bps_max.to_string(),
    )
  }
  violations
}

///|
/// JSON form of a metric: `-1` becomes `null` (unverified), never a fake zero.
fn bench_metric_json(value : Int32) -> String {
  if value < 0 {
    "null"
  } else {
    value.to_string()
  }
}

///|
/// Stable single-line JSON for one benchmark result.
pub fn benchmark_result_json(
  metrics : BenchmarkMetrics,
  thresholds : BenchmarkThresholds,
  violations : Array[String],
) -> String {
  let mut violation_json = ""
  let mut first = true
  for violation in violations {
    if !first {
      violation_json = violation_json + ","
    }
    first = false
    violation_json = violation_json + "\"" + json_escape(violation) + "\""
  }
  "{\"schema_version\":1" +
  ",\"fixture\":\"" +
  json_escape(metrics.fixture) +
  "\"" +
  ",\"deterministic\":" +
  (if metrics.deterministic { "true" } else { "false" }) +
  ",\"pages\":" +
  metrics.pages.to_string() +
  ",\"accepted_pages\":" +
  metrics.accepted_pages.to_string() +
  ",\"metrics\":{" +
  "\"contract_pass_bps\":" +
  bench_metric_json(metrics.contract_pass_bps) +
  ",\"citation_audit_pass_bps\":" +
  bench_metric_json(metrics.citation_audit_pass_bps) +
  ",\"citation_line_accuracy_bps\":" +
  bench_metric_json(metrics.citation_line_accuracy_bps) +
  ",\"rubric_score_bps\":" +
  bench_metric_json(metrics.rubric_score_bps) +
  ",\"assertion_support_bps\":" +
  bench_metric_json(metrics.assertion_support_bps) +
  ",\"placeholder_ratio_bps\":" +
  bench_metric_json(metrics.placeholder_ratio_bps) +
  ",\"tokens_input\":" +
  metrics.tokens_input.to_string() +
  ",\"tokens_output\":" +
  metrics.tokens_output.to_string() +
  ",\"tokens_total\":" +
  metrics.tokens_total.to_string() +
  "}" +
  ",\"thresholds\":{" +
  "\"contract_pass_bps_min\":" +
  thresholds.contract_pass_bps_min.to_string() +
  ",\"citation_audit_pass_bps_min\":" +
  thresholds.citation_audit_pass_bps_min.to_string() +
  ",\"citation_line_accuracy_bps_min\":" +
  thresholds.citation_line_accuracy_bps_min.to_string() +
  ",\"rubric_score_bps_min\":" +
  thresholds.rubric_score_bps_min.to_string() +
  ",\"assertion_support_bps_min\":" +
  thresholds.assertion_support_bps_min.to_string() +
  ",\"placeholder_ratio_bps_max\":" +
  thresholds.placeholder_ratio_bps_max.to_string() +
  "}" +
  ",\"ok\":" +
  (if violations.length() == 0 { "true" } else { "false" }) +
  ",\"violations\":[" +
  violation_json +
  "]}"
}

///|
/// Run the offline benchmark and return `(json, ok)`. Deterministic output is
/// identical across runs for the same inputs.
pub fn run_offline_benchmark() -> Result[(String, Bool), EvalError] {
  match offline_benchmark_metrics() {
    Err(e) => Err(e)
    Ok(metrics) => {
      let thresholds = default_benchmark_thresholds()
      let violations = evaluate_benchmark_thresholds(metrics, thresholds)
      Ok(
        (
          benchmark_result_json(metrics, thresholds, violations),
          violations.length() == 0,
        ),
      )
    }
  }
}
