// L3 test suite: fixed rubric judge + assertion-support evaluation.
//
// Everything here is offline and deterministic: the judge is always a
// Recording/Replay provider over fixed scripted outputs. No test opens a
// socket, reads a clock, or calls a real model API. The tests prove:
//   - fixed rubric repeated runs are deterministic and calibrate to the fixed
//     expected page/aggregate scores (median over runs, population variance);
//   - median/variance arithmetic is correct on known samples;
//   - a judge configuration change changes the fingerprint, invalidates the
//     cache and is recorded explicitly;
//   - Replay miss and script exhaustion are explicit failures;
//   - assertion support is reported independently from reference localization;
//   - malformed judge output is unscored with a reason, never scored as zero.

///|
fn[T] must_judge_ok(r : Result[T, @eval.JudgeError], ctx : String) -> T {
  match r {
    Ok(value) => value
    Err(error) => abort(ctx + ": " + error.kind() + ": " + error.message())
  }
}

///|
fn near(actual : Double?, expected : Double, tolerance : Double) -> Bool {
  match actual {
    Some(value) => (value - expected).abs() < tolerance
    None => false
  }
}

///|
fn rubric_page_of(
  report : @eval.RubricReport,
  page_id : String,
) -> @eval.RubricPageReport {
  for page in report.pages {
    if page.page_id == page_id {
      return page
    }
  }
  abort("rubric report has no page: " + page_id)
}

///|
fn support_assertion_of(
  report : @eval.SupportReport,
  assertion_id : String,
) -> @eval.SupportAssertionReport {
  for assertion in report.assertions {
    if assertion.id == assertion_id {
      return assertion
    }
  }
  abort("support report has no assertion: " + assertion_id)
}

///|
/// Compare two rubric reports by every score they report (reproducibility).
fn same_rubric_scores(
  first : @eval.RubricReport,
  second : @eval.RubricReport,
) -> Bool {
  if first.aggregate_score != second.aggregate_score {
    return false
  }
  if first.aggregate_variance != second.aggregate_variance {
    return false
  }
  if first.pages.length() != second.pages.length() {
    return false
  }
  let mut index = 0
  while index < first.pages.length() {
    if first.pages[index].page_id != second.pages[index].page_id {
      return false
    }
    if first.pages[index].run_scores != second.pages[index].run_scores {
      return false
    }
    if first.pages[index].score != second.pages[index].score {
      return false
    }
    index = index + 1
  }
  true
}

///|
test "rubric calibration: fixed expected page and aggregate scores" {
  let report = must_judge_ok(
    @eval.assess_rubric("rubric-calibration"),
    "assess",
  )
  assert_true(report.passed, msg="calibration passed")
  assert_true(report.runs == 3, msg="three repeated judge runs per page")
  assert_true(report.page_count == 3, msg="three calibration pages")
  assert_true(
    report.unscored_pages == 0,
    msg="no unscored pages in the well-formed script",
  )
  assert_true(
    near(report.aggregate_score, 175.0 / 3.0, 0.0001),
    msg="aggregate median score is 58.3333",
  )
  assert_true(
    near(report.aggregate_variance, 0.0, 0.0001),
    msg="identical repeated runs have zero aggregate variance",
  )
  let full = rubric_page_of(report, "page-full")
  assert_true(near(full.score, 100.0, 0.0001), msg="page-full scores 100")
  assert_true(full.samples == 3, msg="page-full has three samples")
  assert_true(full.unscored == 0, msg="page-full has no unscored sample")
  assert_true(full.matches_expected, msg="page-full matches fixed expectation")
  let partial = rubric_page_of(report, "page-partial")
  assert_true(near(partial.score, 75.0, 0.0001), msg="page-partial scores 75")
  let none = rubric_page_of(report, "page-none")
  assert_true(near(none.score, 0.0, 0.0001), msg="page-none scores 0")
  assert_true(
    none.dimensions.length() == 4,
    msg="four rubric dimensions reported per page",
  )
}

///|
test "rubric scoring rule: weighted deterministic arithmetic" {
  let rubric = @eval.builtin_rubric()
  let grades = [
    @eval.DimensionGrade::{ id: "accuracy", grade: 5, },
    @eval.DimensionGrade::{ id: "completeness", grade: 4, },
    @eval.DimensionGrade::{ id: "clarity", grade: 3, },
    @eval.DimensionGrade::{ id: "evidence", grade: 2, },
  ]
  let score = must_judge_ok(@eval.rubric_score(rubric, grades), "rubric_score")
  assert_true(
    (score - 75.0).abs() < 0.0001,
    msg="40*100 + 30*75 + 20*50 + 10*25 over 100 = 75",
  )
  let top = [
    @eval.DimensionGrade::{ id: "accuracy", grade: 5, },
    @eval.DimensionGrade::{ id: "completeness", grade: 5, },
    @eval.DimensionGrade::{ id: "clarity", grade: 5, },
    @eval.DimensionGrade::{ id: "evidence", grade: 5, },
  ]
  let top_score = must_judge_ok(@eval.rubric_score(rubric, top), "top score")
  assert_true(
    (top_score - 100.0).abs() < 0.0001,
    msg="all top grades score 100",
  )
}

///|
test "median and variance math on known samples" {
  assert_true(
    near(@eval.median_of([100.0, 75.0, 50.0]), 75.0, 0.0001),
    msg="odd median is the middle value",
  )
  assert_true(
    near(@eval.median_of([1.0, 2.0, 3.0, 4.0]), 2.5, 0.0001),
    msg="even median averages the two middle values",
  )
  match @eval.median_of([]) {
    None => ()
    Some(_) => abort("empty sample must not have a median")
  }
  assert_true(
    near(@eval.population_variance([100.0, 75.0, 50.0]), 1250.0 / 3.0, 0.0001),
    msg="population variance of 100/75/50 is 416.6667",
  )
  assert_true(
    near(@eval.population_variance([80.0, 80.0, 80.0]), 0.0, 0.0001),
    msg="identical samples have zero variance",
  )
  match @eval.population_variance([]) {
    None => ()
    Some(_) => abort("empty sample must not have a variance")
  }
}

///|
test "rubric repeated runs: same input yields the same scores" {
  let first = must_judge_ok(@eval.assess_rubric("rubric-calibration"), "first")
  let second = must_judge_ok(
    @eval.assess_rubric("rubric-calibration"),
    "second",
  )
  assert_true(
    first.judge_fingerprint == second.judge_fingerprint,
    msg="same fixed judge config yields the same fingerprint",
  )
  assert_true(
    same_rubric_scores(first, second),
    msg="repeated calibration runs report identical scores",
  )
}

///|
test "rubric variance fixture: median and variance across differing runs" {
  let report = must_judge_ok(@eval.assess_rubric("rubric-variance"), "assess")
  assert_true(report.passed, msg="variance calibration passed")
  let page = rubric_page_of(report, "page-var")
  assert_true(near(page.score, 75.0, 0.0001), msg="median of 100/75/50 is 75")
  assert_true(
    near(page.variance, 1250.0 / 3.0, 0.0001),
    msg="population variance of 100/75/50 is 416.6667",
  )
  assert_true(page.matches_expected, msg="matches fixed expectation")
  assert_true(
    report.aggregate_run_scores.length() == 3,
    msg="one per-run aggregate sample",
  )
}

///|
test "judge configuration change invalidates the judge fingerprint and cache" {
  let config_a = @eval.default_rubric_judge_config()
  let config_b = match
    @eval.JudgeConfig::make(
      "eval-judge",
      "judge-rev-2",
      0.0,
      @eval.rubric_prompt_version(),
    ) {
    Ok(config) => config
    Err(error) => abort("config_b: " + error.message())
  }
  assert_true(
    @eval.rubric_judge_fingerprint(config_a, @eval.builtin_rubric()) !=
    @eval.rubric_judge_fingerprint(config_b, @eval.builtin_rubric()),
    msg="different judge config yields a different fingerprint",
  )
  let cache = @eval.JudgeCache::make()
  let first = must_judge_ok(
    @eval.assess_rubric_cached("rubric-calibration", config_a, 3, cache),
    "first",
  )
  assert_true(
    first.cache_misses == 3 && first.cache_hits == 0,
    msg="cold cache misses every page",
  )
  assert_true(
    first.cache_invalidations.length() == 0,
    msg="no invalidation on a cold cache",
  )
  let second = must_judge_ok(
    @eval.assess_rubric_cached("rubric-calibration", config_a, 3, cache),
    "second",
  )
  assert_true(
    second.cache_hits == 3 && second.cache_misses == 0,
    msg="warm cache hits every page",
  )
  // A cache hit must not call the provider at all: an empty script would fail
  // with ScriptExhausted if any call happened.
  let fixture = must_judge_ok(
    @eval.rubric_fixture("rubric-calibration"),
    "fixture",
  )
  let empty_script : Array[@spi.ModelResponse] = []
  let empty_provider = @spi.RecordingModelProvider::make(
    @eval.model_caps(),
    empty_script,
  )
  let cached = must_judge_ok(
    @eval.run_rubric_with_provider(
      fixture,
      @eval.builtin_rubric(),
      config_a,
      3,
      empty_provider,
      cache,
    ),
    "cached run",
  )
  assert_true(
    cached.cache_hits == 3,
    msg="cache hit serves all pages without a provider call",
  )
  // Changed config: explicit invalidation, no stale reuse.
  let changed = must_judge_ok(
    @eval.assess_rubric_cached("rubric-calibration", config_b, 3, cache),
    "changed",
  )
  assert_true(
    changed.cache_hits == 0 && changed.cache_misses == 3,
    msg="changed config cannot reuse stale cached outputs",
  )
  assert_true(
    changed.cache_invalidations.length() == 1,
    msg="config change is recorded as one explicit invalidation",
  )
  assert_true(
    changed.cache_invalidations[0].contains("fingerprint changed"),
    msg="invalidation message names the fingerprint change",
  )
  assert_true(
    first.judge_fingerprint != changed.judge_fingerprint,
    msg="report carries the new fingerprint",
  )
}

///|
test "rubric replay: recorded judge calls reproduce scores; replay miss fails" {
  let config = @eval.default_rubric_judge_config()
  let fixture = must_judge_ok(
    @eval.rubric_fixture("rubric-calibration"),
    "fixture",
  )
  let runs = 3
  let script = @eval.rubric_fixture_script(fixture, runs)
  let recorder = @spi.RecordingModelProvider::make(@eval.model_caps(), script)
  let recorded = must_judge_ok(
    @eval.run_rubric_with_provider(
      fixture,
      @eval.builtin_rubric(),
      config,
      runs,
      recorder,
      @eval.JudgeCache::make(),
    ),
    "record",
  )
  let requests : Array[@spi.ModelRequest] = []
  for request in recorder.recorded_requests() {
    requests.push(request)
  }
  assert_true(
    requests.length() == 9,
    msg="three pages times three runs are recorded",
  )
  let replay = @eval.build_judge_replay(requests, script)
  let replayed = must_judge_ok(
    @eval.run_rubric_with_provider(
      fixture,
      @eval.builtin_rubric(),
      config,
      runs,
      replay,
      @eval.JudgeCache::make(),
    ),
    "replay",
  )
  assert_true(
    same_rubric_scores(recorded, replayed),
    msg="replay reproduces the recorded rubric scores",
  )
  // A replay with no entries must miss on the first request and fail.
  let empty_script : Array[@spi.ModelResponse] = []
  let empty_replay = @eval.build_judge_replay(requests, empty_script)
  match
    @eval.run_rubric_with_provider(
      fixture,
      @eval.builtin_rubric(),
      config,
      runs,
      empty_replay,
      @eval.JudgeCache::make(),
    ) {
    Ok(_) => abort("empty replay must not pass")
    Err(error) =>
      assert_true(
        error.kind() == "replay_failed",
        msg="empty replay is an explicit replay_failed: " + error.kind(),
      )
  }
}

///|
test "rubric script exhaustion is an explicit failure" {
  let config = @eval.default_rubric_judge_config()
  let fixture = must_judge_ok(
    @eval.rubric_fixture("rubric-calibration"),
    "fixture",
  )
  let empty_script : Array[@spi.ModelResponse] = []
  let provider = @spi.RecordingModelProvider::make(
    @eval.model_caps(),
    empty_script,
  )
  match
    @eval.run_rubric_with_provider(
      fixture,
      @eval.builtin_rubric(),
      config,
      1,
      provider,
      @eval.JudgeCache::make(),
    ) {
    Ok(_) => abort("exhausted script must not pass")
    Err(error) =>
      assert_true(
        error.kind() == "script_exhausted",
        msg="exhausted script is explicit: " + error.kind(),
      )
  }
}

///|
test "rubric malformed judge output is unscored with a reason, not zero" {
  let report = must_judge_ok(@eval.assess_rubric("rubric-unscored"), "assess")
  assert_true(!report.passed, msg="unscored fixture cannot pass")
  assert_true(report.unscored_pages == 1, msg="one unscored page")
  assert_true(report.failures.length() > 0, msg="failure is reported")
  let page = rubric_page_of(report, "page-bad")
  assert_true(!page.scored, msg="page is marked unscored")
  match page.score {
    None => ()
    Some(_) => abort("unscored page must not fabricate a score")
  }
  let reason = page.reasons[0]
  assert_true(
    reason.contains("missing dimension"),
    msg="reason names the missing dimension: " + reason,
  )
}

///|
test "rubric judge output parser is strict" {
  let rubric = @eval.builtin_rubric()
  match
    @eval.parse_rubric_judge_output(
      rubric, "{\"dimensions\":{\"accuracy\":5,\"accuracy\":4,\"completeness\":3,\"clarity\":2,\"evidence\":1}}",
    ) {
    Ok(_) => abort("duplicate JSON keys must be rejected")
    Err(reason) =>
      assert_true(
        reason.contains("not valid JSON"),
        msg="duplicate keys rejected by the JSON parser: " + reason,
      )
  }
  match
    @eval.parse_rubric_judge_output(
      rubric, "{\"dimensions\":{\"accuracy\":9,\"completeness\":3,\"clarity\":2,\"evidence\":1}}",
    ) {
    Ok(_) => abort("out-of-range grade must be rejected")
    Err(reason) =>
      assert_true(
        reason.contains("outside"),
        msg="out-of-range grade rejected: " + reason,
      )
  }
  match
    @eval.parse_rubric_judge_output(
      rubric, "{\"dimensions\":{\"accuracy\":5,\"completeness\":3,\"clarity\":2,\"evidence\":1,\"vibes\":4}}",
    ) {
    Ok(_) => abort("unknown dimension must be rejected")
    Err(reason) =>
      assert_true(
        reason.contains("unknown dimension"),
        msg="unknown dimension rejected: " + reason,
      )
  }
  match
    @eval.parse_rubric_judge_output(rubric, "{\"dimensions\":{\"accuracy\":5}}") {
    Ok(_) => abort("missing dimensions must be rejected")
    Err(reason) =>
      assert_true(
        reason.contains("missing dimension"),
        msg="missing dimension rejected: " + reason,
      )
  }
}

///|
test "support calibration: full, partial and unsupported expectations" {
  let full = must_judge_ok(@eval.assess_support("support-full"), "full")
  assert_true(full.passed, msg="fully supported fixture passes")
  assert_true(full.judged == 2, msg="both assertions judged")
  assert_true(full.supported == 2, msg="both assertions fully supported")
  assert_true(
    near(full.support_rate, 1.0, 0.0001),
    msg="full support rate is 1.0",
  )
  assert_true(full.manual_sampled == 1, msg="one manual sample carried")
  assert_true(full.manual_reviewed == 1, msg="manual sample reviewed")
  assert_true(full.manual_agreements == 1, msg="manual disagrees with nobody")
  assert_true(
    full.manual_disagreements == 0,
    msg="manual verdicts agree with the judge",
  )
  let partial = must_judge_ok(
    @eval.assess_support("support-partial"),
    "partial",
  )
  assert_true(partial.passed, msg="partially supported fixture passes")
  assert_true(partial.partial == 2, msg="both assertions partially supported")
  assert_true(
    near(partial.support_rate, 0.5, 0.0001),
    msg="partial support scores 0.5 each",
  )
  let none = must_judge_ok(@eval.assess_support("support-none"), "none")
  assert_true(none.passed, msg="unsupported fixture passes its expectation")
  assert_true(none.unsupported == 2, msg="both assertions unsupported")
  assert_true(
    near(none.support_rate, 0.0, 0.0001),
    msg="unsupported support rate is 0.0",
  )
  assert_true(none.manual_agreements == 1, msg="manual agrees on unsupported")
}

///|
test "support and localization are reported separately, never combined" {
  let support = must_judge_ok(@eval.assess_support("support-none"), "support")
  let localization = must_judge_ok(
    @eval.assess_localization("support-none"),
    "localization",
  )
  assert_true(
    near(support.support_rate, 0.0, 0.0001),
    msg="assertion support rate is 0.0",
  )
  assert_true(localization.reference_count == 2, msg="two references checked")
  assert_true(localization.valid_count == 1, msg="one reference resolves")
  assert_true(
    near(localization.localization_rate, 0.5, 0.0001),
    msg="localization rate is 0.5, a different number from support",
  )
  assert_true(
    !localization.passed,
    msg="unknown evidence id makes localization fail",
  )
  let reference = localization.references[1]
  assert_true(
    reference.verdict.to_string() == "unknown_evidence_id",
    msg="invalid reference reason is unknown_evidence_id",
  )
  assert_true(
    !support.to_json().contains("localization_rate"),
    msg="support report contains no localization rate",
  )
  assert_true(
    !localization.to_json().contains("support_rate"),
    msg="localization report contains no support rate",
  )
  let partial = must_judge_ok(
    @eval.assess_localization("support-partial"),
    "loc",
  )
  assert_true(partial.invalid_count == 1, msg="one invalid line range")
  assert_true(
    near(partial.localization_rate, 2.0 / 3.0, 0.0001),
    msg="two of three references are valid",
  )
}

///|
test "support unscored assertion is explicit and never imputed" {
  let report = must_judge_ok(@eval.assess_support("support-unscored"), "assess")
  assert_true(!report.passed, msg="unscored assertion cannot pass")
  assert_true(report.unscored == 1, msg="one assertion is unscored")
  assert_true(report.judged == 1, msg="the other assertion is judged")
  assert_true(
    near(report.support_rate, 1.0, 0.0001),
    msg="support rate is computed over judged assertions only",
  )
  let unscored = support_assertion_of(report, "a2")
  assert_true(unscored.verdict == "unscored", msg="a2 is reported as unscored")
  match unscored.unscored_reason {
    Some(reason) =>
      assert_true(
        reason.contains("no verdict"),
        msg="unscored reason is explicit: " + reason,
      )
    None => abort("unscored assertion must carry a reason")
  }
  let mut saw_assertion_failure = false
  for failure in report.failures {
    if failure.contains("a2") {
      saw_assertion_failure = true
    }
  }
  assert_true(saw_assertion_failure, msg="failure names the unscored assertion")
}

///|
test "support malformed judge JSON: all assertions unscored, no support rate" {
  let fixture = must_judge_ok(@eval.support_fixture("support-full"), "fixture")
  let script = [@eval.scripted_model_response("not json at all")]
  let provider = @spi.RecordingModelProvider::make(@eval.model_caps(), script)
  let report = must_judge_ok(
    @eval.run_support_with_provider(
      fixture,
      @eval.default_support_judge_config(),
      provider,
    ),
    "malformed",
  )
  assert_true(!report.passed, msg="malformed output cannot pass")
  assert_true(report.judged == 0, msg="no assertion is judged")
  assert_true(report.unscored == 2, msg="both assertions are unscored")
  match report.support_rate {
    None => ()
    Some(_) => abort("no support rate without any judged assertion")
  }
  let mut saw_parse_failure = false
  for failure in report.failures {
    if failure.contains("not valid JSON") {
      saw_parse_failure = true
    }
  }
  assert_true(saw_parse_failure, msg="parse failure is reported")
}

///|
test "support replay: recorded judge call reproduces; missing replay fails" {
  let fixture = must_judge_ok(@eval.support_fixture("support-full"), "fixture")
  let config = @eval.default_support_judge_config()
  let script = @eval.support_fixture_script(fixture)
  let recorder = @spi.RecordingModelProvider::make(@eval.model_caps(), script)
  let recorded = must_judge_ok(
    @eval.run_support_with_provider(fixture, config, recorder),
    "record",
  )
  let requests : Array[@spi.ModelRequest] = []
  for request in recorder.recorded_requests() {
    requests.push(request)
  }
  let replay = @eval.build_judge_replay(requests, script)
  let replayed = must_judge_ok(
    @eval.run_support_with_provider(fixture, config, replay),
    "replay",
  )
  assert_true(
    recorded.support_rate == replayed.support_rate,
    msg="replay reproduces the support rate",
  )
  let empty_script : Array[@spi.ModelResponse] = []
  let empty_replay = @eval.build_judge_replay(requests, empty_script)
  match @eval.run_support_with_provider(fixture, config, empty_replay) {
    Ok(_) => abort("empty support replay must not pass")
    Err(error) =>
      assert_true(
        error.kind() == "replay_failed",
        msg="empty support replay is an explicit failure: " + error.kind(),
      )
  }
}

///|
test "unknown fixtures and invalid judge config are explicit errors" {
  match @eval.assess_rubric("no-such-rubric") {
    Ok(_) => abort("unknown rubric fixture must fail")
    Err(error) =>
      assert_true(
        error.kind() == "invalid_fixture",
        msg="unknown rubric fixture kind: " + error.kind(),
      )
  }
  match @eval.assess_support("no-such-support") {
    Ok(_) => abort("unknown support fixture must fail")
    Err(error) =>
      assert_true(
        error.kind() == "invalid_fixture",
        msg="unknown support fixture kind: " + error.kind(),
      )
  }
  match @eval.JudgeConfig::make("", "rev", 0.0, "p") {
    Ok(_) => abort("empty judge model must fail")
    Err(error) =>
      assert_true(
        error.kind() == "invalid_config",
        msg="invalid judge config kind: " + error.kind(),
      )
  }
  match @eval.JudgeConfig::make("model", "rev", 3.0, "p") {
    Ok(_) => abort("out-of-range temperature must fail")
    Err(error) =>
      assert_true(
        error.kind() == "invalid_config",
        msg="temperature range enforced: " + error.kind(),
      )
  }
}

///|
test "L3 reports are machine-readable and mark judge scores unverified" {
  let rubric = must_judge_ok(
    @eval.assess_rubric("rubric-calibration"),
    "rubric",
  )
  let rubric_json = rubric.to_json()
  assert_true(
    rubric_json.has_prefix("{") && rubric_json.has_suffix("}"),
    msg="rubric report is one JSON object",
  )
  assert_true(
    rubric_json.contains("\"kind\":\"rubric_judge\""),
    msg="rubric report kind",
  )
  assert_true(
    rubric_json.contains("\"judge_fingerprint\":\""),
    msg="judge fingerprint is recorded",
  )
  assert_true(
    rubric_json.contains("\"judge_model\":\"eval-judge\""),
    msg="judge model is recorded",
  )
  assert_true(
    rubric_json.contains("\"judge_revision\":\"judge-rev-1\""),
    msg="judge revision is recorded",
  )
  assert_true(
    rubric_json.contains("\"judge_temperature\":0"),
    msg="judge temperature is recorded",
  )
  assert_true(
    rubric_json.contains("\"aggregate_score\":"),
    msg="aggregate score is recorded",
  )
  assert_true(
    rubric_json.contains("\"aggregate_variance\":"),
    msg="aggregate variance is recorded",
  )
  assert_true(
    rubric_json.contains("\"cache_invalidations\":[]"),
    msg="cache invalidations are part of the schema",
  )
  assert_true(
    rubric_json.contains("\"baseline_status\":\"unverified\""),
    msg="baseline comparison is not claimed",
  )
  assert_true(
    rubric.status == "unverified_offline_fixture",
    msg="offline calibration is labelled unverified",
  )
  let support = must_judge_ok(@eval.assess_support("support-full"), "support")
  let support_json = support.to_json()
  assert_true(
    support_json.contains("\"kind\":\"assertion_support\""),
    msg="support report kind",
  )
  assert_true(
    support_json.contains("\"manual_samples\":["),
    msg="manual sampling marks are in the support schema",
  )
  assert_true(
    support_json.contains("\"support_rate\":1"),
    msg="support rate is recorded",
  )
  let localization = must_judge_ok(
    @eval.assess_localization("support-full"),
    "localization",
  )
  assert_true(
    localization.to_json().contains("\"kind\":\"reference_localization\""),
    msg="localization report kind",
  )
  assert_true(
    localization.to_json().contains("\"localization_rate\":1"),
    msg="localization rate is recorded",
  )
}
