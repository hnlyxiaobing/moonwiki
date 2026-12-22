// L0 regression tests for ADR-037 resilience and bounded attempt budgeting:
//   * local deadline timeouts are not retried identically;
//   * the run-level circuit breaker stops after 3 consecutive infrastructure
//     failures before any successful model page;
//   * attempt reservations use the actual prompt + output budget instead of
//     the planner's package-byte proxy.

///|
fn res_big_content(lines : Int32) -> String {
  let sb = StringBuilder()
  let mut i = 0
  while i < lines {
    sb.write_string(
      "pub fn generated_" +
      i.to_string() +
      "() -> Int { " +
      i.to_string() +
      " }\n",
    )
    i = i + 1
  }
  sb.to_string()
}

///|
fn res_many_package_files() -> Array[@spi.FakeFile] {
  let files : Array[@spi.FakeFile] = [
    gen_file("README.md", "# Repo\n\nGeneral project documentation.\n"),
  ]
  let packages = ["pkg-alpha", "pkg-beta", "pkg-gamma", "pkg-delta"]
  for pkg in packages {
    files.push(gen_file(pkg + "/package.json", "{\"name\":\"" + pkg + "\"}\n"))
    files.push(
      gen_file(pkg + "/README.md", "# " + pkg + "\n\nPackage documentation.\n"),
    )
    let mut f = 0
    while f < 4 {
      files.push(
        gen_file(
          pkg + "/src/mod" + f.to_string() + ".mbt",
          "pub fn " +
          pkg.replace_all(old="-", new="_") +
          "_" +
          f.to_string() +
          "() -> Int { " +
          f.to_string() +
          " }\n",
        ),
      )
      f = f + 1
    }
  }
  files
}

///|
fn res_big_package_files() -> Array[@spi.FakeFile] {
  // ~300k bytes in one package: the planner proxy estimate is > 75k tokens
  // while the actual prompt is bounded by the evidence selector.
  [
    gen_file("README.md", "# Big Repo\n\nProject documentation seed.\n"),
    gen_file("bigpkg/package.json", "{\"name\":\"bigpkg\"}\n"),
    gen_file("bigpkg/README.md", "# bigpkg\n\nLarge package.\n"),
    gen_file("bigpkg/big.mbt", res_big_content(5000)),
    gen_file("otherpkg/package.json", "{\"name\":\"otherpkg\"}\n"),
    gen_file("otherpkg/README.md", "# otherpkg\n\nSmall package.\n"),
    gen_file("otherpkg/src/small.mbt", "pub fn small() -> Int { 1 }\n"),
    gen_file("otherpkg/src/small_b.mbt", "pub fn small_b() -> Int { 2 }\n"),
  ]
}

///|
fn res_warning_contains(warnings : Array[String], needle : String) -> Bool {
  for w in warnings {
    if w.contains(needle) {
      return true
    }
  }
  false
}

///|
test "ADR-037 local deadline timeout is not retried identically" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_fail(
      "retryable_timeout", 0, 0, "request timed out after 300000 ms",
    ),
    provider_ok("# Page A\n\nbody a"),
  ])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let delays : Array[Int64] = []
  let services = @usecases.Services::make(git, model, embedding, progress).with_sleeper(fn(
      ms,
    ) {
      delays.push(ms)
    },
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "local timeout generate",
  )
  // One failed page (single attempt, no retry) + one successful page.
  assert_eq(model.requests.length(), 2)
  assert_eq(delays.length(), 0)
  assert_eq(event_count_of_kind(progress, "model.retry"), 0)
  assert_true(
    event_text_of_kind(progress, "model.failed").contains(
      "class=retryable_timeout",
    ),
    msg="terminal local timeout is labelled",
  )
  assert_true(report.partial, msg="failed page makes run partial")
  assert_true(
    res_warning_contains(report.warnings, "timed out after 300000 ms"),
    msg="warning carries the local timeout detail",
  )
  let accounting = accounting_of(report.report)
  assert_eq(accounting.unknown_attempts(), 1L)
  assert_true(
    accounting.unknown_reserved_tokens() > 0L &&
    accounting.unknown_reserved_tokens() < 50_000L,
    msg="unknown reserve is request-bounded, got " +
      accounting.unknown_reserved_tokens().to_string(),
  )
  // Exact request-level reserve: prompt chars/4 + 64 safety + requested output.
  let failed_request = model.requests[0]
  let mut prompt_chars : Int64 = 0L
  for message in failed_request.messages() {
    prompt_chars = prompt_chars + message.content().length().to_int64()
  }
  let requested_output : Int64 = match failed_request.max_output_tokens() {
    Some(value) => value.to_int64()
    None => 0L
  }
  assert_eq(
    accounting.unknown_reserved_tokens(),
    prompt_chars / 4L + 64L + requested_output,
  )
  assert_eq(accounting.committed_tokens(), 150L)
}

///|
test "ADR-037 circuit breaker stops after 3 consecutive local timeouts with no success" {
  let files = res_many_package_files()
  // Confirm the fixture plans more than 3 model pages.
  let dry_git = gen_git(files)
  let dry_model = @spi.RecordingModelProvider::make(model_caps(), [])
  let dry_embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let dry_progress = @spi.RecordingProgressSink::make()
  let dry = must(
    @usecases.generate(
      @usecases.Services::make(dry_git, dry_model, dry_embedding, dry_progress),
      with_dry_run(base_options()),
      @spi.FakeCancellationToken::make(),
    ),
    "dry plan",
  )
  assert_true(
    dry.plan.included_count() >= 4,
    msg="fixture plans multiple model pages: " +
      dry.plan.included_count().to_string(),
  )
  let git = gen_git(files)
  let script : Array[Result[@spi.ModelResponse, @spi.SpiError]] = []
  let mut i = 0
  while i < 12 {
    script.push(
      provider_fail(
        "retryable_timeout", 0, 0, "request timed out after 300000 ms",
      ),
    )
    i = i + 1
  }
  let model = scripted_model(script)
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let outcome = @usecases.generate(
    services,
    base_options(),
    @spi.FakeCancellationToken::make(),
  )
  // No page succeeded: the app reports the unretryable provider failure whose
  // message is the aggregated circuit-breaker warning.
  match outcome {
    Ok(_) => abort("expected all-failed provider error")
    Err(e) => {
      let message = e.message()
      assert_true(
        message.contains("model circuit breaker open"),
        msg="aggregate breaker warning in error: " + message,
      )
      assert_true(message.contains("model=model-x"), msg=message)
      assert_true(message.contains("response_timeout_ms=300000"), msg=message)
      assert_true(message.contains("--timeout-ms"), msg="actionable hint")
      assert_true(message.contains("local-timeout"), msg=message)
    }
  }
  // Exactly 3 model calls (each page single-attempt) then remaining skipped.
  assert_eq(model.requests.length(), 3)
  assert_eq(event_count_of_kind(progress, "model.retry"), 0)
}

///|
test "ADR-037 a successful model page prevents the circuit breaker from opening" {
  let files = res_many_package_files()
  let dry_git = gen_git(files)
  let dry = must(
    @usecases.generate(
      @usecases.Services::make(
        dry_git,
        @spi.RecordingModelProvider::make(model_caps(), []),
        @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
        @spi.RecordingProgressSink::make(),
      ),
      with_dry_run(base_options()),
      @spi.FakeCancellationToken::make(),
    ),
    "dry plan",
  )
  let planned = dry.plan.included_count()
  let git = gen_git(files)
  let script : Array[Result[@spi.ModelResponse, @spi.SpiError]] = [
    provider_ok("# Page A\n\nbody a"),
  ]
  let mut i = 1
  while i < planned {
    script.push(
      provider_fail(
        "retryable_timeout", 0, 0, "request timed out after 300000 ms",
      ),
    )
    i = i + 1
  }
  let model = scripted_model(script)
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "one success then failures",
  )
  assert_true(
    report.accepted_count() >= 1,
    msg="successful page accepted; warnings=" +
      report.warnings.join(" | ") +
      " requests=" +
      model.requests.length().to_string() +
      " planned=" +
      planned.to_string(),
  )
  assert_true(
    model.requests.length() == planned,
    msg="expected " +
      planned.to_string() +
      " requests, got " +
      model.requests.length().to_string() +
      "; warnings=" +
      report.warnings.join(" | "),
  )
  assert_true(
    !res_warning_contains(report.warnings, "model circuit breaker open"),
    msg="breaker stays closed once a model page succeeded",
  )
}

///|
test "ADR-037 big package attempt reserve fits --max-tokens 50000" {
  let files = res_big_package_files()
  let git = gen_git(files)
  let responses : Array[@spi.ModelResponse] = []
  let mut i = 0
  while i < 8 {
    responses.push(model_resp("# Big Page\n\nbody"))
    i = i + 1
  }
  let model = CompatModel::make(model_caps(), responses)
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let options = with_budget(
    base_options(),
    @runner.BudgetCaps::make(50_000L, 0L),
  )
  let report = must(
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()),
    "big package with 50k cap",
  )
  assert_true(
    model.recorded_count() > 0,
    msg="model was called despite package-byte proxy estimate",
  )
  assert_true(report.accepted_count() >= 1, msg="at least one page accepted")
  assert_true(report.committed_tokens > 0L, msg="successful usage settled")
  assert_true(
    !res_warning_contains(report.warnings, "budget exhausted"),
    msg="no false pre-call budget exhaustion",
  )
}

///|
test "ADR-037 unknown reserve for a big-package failure stays bounded" {
  let files = res_big_package_files()
  // First page (large package module) fails with a local timeout; a later
  // page succeeds so the report exposes usage_accounting.
  let git = gen_git(files)
  let model = scripted_model([
    provider_fail(
      "retryable_timeout", 0, 0, "request timed out after 300000 ms",
    ),
    provider_ok("# Page B\n\nbody b"),
    provider_ok("# Page C\n\nbody c"),
    provider_ok("# Page D\n\nbody d"),
  ])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let options = with_budget(
    base_options(),
    @runner.BudgetCaps::make(50_000L, 0L),
  )
  let report = must(
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()),
    "big package failure accounting",
  )
  let accounting = accounting_of(report.report)
  assert_eq(accounting.unknown_attempts(), 1L)
  assert_true(
    accounting.unknown_reserved_tokens() > 0L &&
    accounting.unknown_reserved_tokens() < 50_000L,
    msg="unknown reserve must be request-bounded, got " +
      accounting.unknown_reserved_tokens().to_string(),
  )
}

///|
fn res_usage_response(
  text : String,
  input_tokens : Int32,
  output_tokens : Int32,
) -> @spi.ModelResponse {
  let usage = must_spi(
    @spi.Usage::make(input_tokens, output_tokens, input_tokens + output_tokens),
    "usage",
  )
  @spi.ModelResponse::make(text, @spi.FinishReason::Stop, usage, false)
}

///|
test "ADR-037 provider output_tokens over requested budget emits additive warning" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    Ok(res_usage_response("# Page A\n\nbody a", 100, 600)),
    Ok(res_usage_response("# Page B\n\nbody b", 100, 600)),
  ])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "overshoot generate",
  )
  assert_true(
    res_warning_contains(report.warnings, "provider output_tokens 600 exceeded"),
    msg="overshoot warning present; warnings=" + report.warnings.join(" | "),
  )
  assert_true(report.accepted_count() >= 1, msg="page still processed")
}
