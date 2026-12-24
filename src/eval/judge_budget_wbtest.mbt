// Offline whitebox regression tests for JudgeBudget and --max-tokens CLI gate.
// All providers are scripted RecordingModelProvider fakes; no network, no clock,
// no environment credentials.

///|
fn jb_test_request(markdown : String) -> @spi.ModelRequest {
  let config = default_rubric_judge_config()
  let rubric = builtin_rubric()
  let fingerprint = rubric_judge_fingerprint(config, rubric)
  match
    make_rubric_judge_request(
      rubric, config, fingerprint, "page-1", markdown, 0,
    ) {
    Ok(request) => request
    Err(e) => abort("fixture request failed: " + e.message())
  }
}

///|
fn jb_reserve_of(request : @spi.ModelRequest) -> Int64 {
  let mut chars : Int64 = 0L
  for message in request.messages() {
    chars = chars + message.content().length().to_int64()
  }
  let ceiling = match request.max_output_tokens() {
    Some(v) => v.to_int64()
    None => 8192L
  }
  chars / 4L + 64L + ceiling
}

///|
fn jb_budget(max_tokens : Int64) -> JudgeBudget {
  match JudgeBudget::make(max_tokens) {
    Ok(b) => b
    Err(e) => abort("JudgeBudget::make failed: " + e.message())
  }
}

///|
test "JudgeBudget rejects non-positive caps and tags BudgetExceeded kind" {
  assert_true(JudgeBudget::make(0L) is Err(_))
  assert_true(JudgeBudget::make(-5L) is Err(_))
  let err = JudgeError::BudgetExceeded("cap")
  assert_eq(err.kind(), "budget_exceeded")
  assert_true(err.to_json().contains("\"kind\":\"budget_exceeded\""))
}

///|
test "parse_args requires positive --max-tokens with --live and keeps offline optional" {
  let base = [
    "eval", "--mode", "rubric", "--live", "--model", "judge-x", "--base-url", "https://example.invalid",
  ]
  match parse_args(base) {
    Err(msg) => assert_true(msg.contains("--max-tokens"), msg~)
    Ok(_) => abort("--live without --max-tokens must be rejected")
  }
  match parse_args(base + ["--max-tokens", "0"]) {
    Err(msg) => assert_true(msg.contains("--max-tokens"), msg~)
    Ok(_) => abort("--live with --max-tokens 0 must be rejected")
  }
  match parse_args(base + ["--max-tokens", "-1"]) {
    Err(_) => ()
    Ok(_) => abort("--live with negative --max-tokens must be rejected")
  }
  match parse_args(base + ["--max-tokens", "250000"]) {
    Ok(args) => assert_eq(args.max_tokens, 250000L)
    Err(msg) => abort("valid --max-tokens rejected: " + msg)
  }
  match parse_args(["eval", "--mode", "rubric"]) {
    Ok(args) => assert_eq(args.max_tokens, 0L)
    Err(msg) => abort("offline rubric without --max-tokens must pass: " + msg)
  }
}

///|
test "call_judge reserves before call, settles actual usage and blocks further provider calls at cap" {
  let request = jb_test_request("# Page\n\nSome content for judge budget test.")
  let reserve = jb_reserve_of(request)
  let provider = @spi.RecordingModelProvider::make(model_caps(), [
    model_resp("r1"),
    model_resp("r2"),
    model_resp("r3"),
  ])
  // Fits two worst-case reserves only by actual usage (180 per settled call):
  // after two settles committed=360, and 360 + reserve > reserve + 200.
  let budget = jb_budget(reserve + 200L)
  assert_true(call_judge(provider, request, budget~) is Ok(_))
  assert_eq(budget.committed_tokens(), 180L)
  assert_true(budget.is_idle())
  assert_true(call_judge(provider, request, budget~) is Ok(_))
  assert_eq(budget.committed_tokens(), 360L)
  assert_eq(budget.unknown_attempts(), 0L)
  match call_judge(provider, request, budget~) {
    Err(e) => assert_eq(e.kind(), "budget_exceeded")
    Ok(_) => abort("third call must be blocked by hard budget cap")
  }
  assert_eq(provider.recorded_count(), 2)
  assert_eq(budget.committed_tokens(), 360L)
  assert_true(budget.is_idle())
  assert_eq(provider.scripted_remaining(), 1)
}

///|
test "failed judge attempt uses release_unknown and unknown tokens still consume hard cap" {
  let request = jb_test_request("# Page\n\nFailure accounting fixture.")
  let reserve = jb_reserve_of(request)
  let provider = @spi.RecordingModelProvider::make(model_caps(), [])
  let budget = jb_budget(reserve)
  match call_judge(provider, request, budget~) {
    Err(e) => assert_eq(e.kind(), "script_exhausted")
    Ok(_) => abort("empty script must fail")
  }
  assert_eq(budget.committed_tokens(), 0L)
  assert_eq(budget.unknown_attempts(), 1L)
  assert_eq(budget.unknown_reserved_tokens(), reserve)
  assert_true(budget.is_idle())
  match call_judge(provider, request, budget~) {
    Err(e) => assert_eq(e.kind(), "budget_exceeded")
    Ok(_) => abort("unknown reserved tokens must consume budget cap")
  }
  assert_eq(provider.recorded_count(), 1)
  assert_eq(budget.unknown_attempts(), 1L)
}

///|
test "shared JudgeBudget caps a multi-page support sequence and offline mode stays unguarded" {
  let fixture = match support_fixture("support-full") {
    Ok(value) => value
    Err(e) => abort("support fixture: " + e.message())
  }
  let config = default_support_judge_config()
  let sample_request = match
    make_support_judge_request(
      config,
      support_judge_fingerprint(config),
      fixture.page,
    ) {
    Ok(value) => value
    Err(e) => abort("support request: " + e.message())
  }
  let reserve = jb_reserve_of(sample_request)
  assert_true(reserve > 1_000L)
  let script = support_fixture_script(fixture) + support_fixture_script(fixture)
  let provider = @spi.RecordingModelProvider::make(model_caps(), script)
  // After two settled calls committed=360; third reserve needs 360+reserve <= cap.
  let budget = jb_budget(reserve + 200L)
  assert_true(
    run_support_with_provider(fixture, config, provider, budget~) is Ok(_),
  )
  assert_true(
    run_support_with_provider(fixture, config, provider, budget~) is Ok(_),
  )
  assert_eq(budget.committed_tokens(), 360L)
  assert_eq(budget.unknown_attempts(), 0L)
  assert_true(budget.is_idle())
  match run_support_with_provider(fixture, config, provider, budget~) {
    Err(e) => assert_eq(e.kind(), "budget_exceeded")
    Ok(_) => abort("third support page must be blocked by shared budget cap")
  }
  assert_eq(provider.recorded_count(), 2)

  // Without budget (offline calibration/replay) calls are not gated.
  let offline_provider = @spi.RecordingModelProvider::make(
    model_caps(),
    support_fixture_script(fixture),
  )
  assert_true(
    run_support_with_provider(fixture, config, offline_provider) is Ok(_),
  )
}
