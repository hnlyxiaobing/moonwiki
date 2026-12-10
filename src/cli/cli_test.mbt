// L0 tests for src/cli (M1): exit-code mapping full coverage, param parsing,
// and generate/update end-to-end against an offline fake session.
//
// Blackbox: cli symbols are referenced as @cli.* (unqualified self-package
// references trigger [0025] under `moon check -d`). cli is an executable
// package, so its types are read-only here: tests construct only library
// types (@session.* / @spi.*) and read fields of values returned from cli
// (like eval_test does); flag/sink construction goes through @cli builder fns.
// Every provider is an spi fake -- no network, no real model, no clock.
// `abort` is only used in fixture helpers for unreachable-in-test failures.

// --- fixture helpers -------------------------------------------------------

///|
fn[T] must_spi(r : Result[T, @spi.SpiError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn model_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
fn emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
fn model_resp(text : String) -> @spi.ModelResponse {
  let usage = must_spi(@spi.Usage::make(100, 50, 150), "usage")
  @spi.ModelResponse::make(text, @spi.FinishReason::Stop, usage, false)
}

///|
fn script(n : Int32) -> Array[@spi.ModelResponse] {
  let out : Array[@spi.ModelResponse] = []
  let mut i : Int32 = 0
  while i < n {
    out.push(model_resp("# Page " + i.to_string() + "\n\nbody"))
    i = i + 1
  }
  out
}

///|
fn fake_session() -> (
  @session.Session[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  let git = must_spi(@spi.FakeGitAccess::default(), "fake git")
  let model = @spi.RecordingModelProvider::make(model_caps(), script(16))
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let cfg = @session.SessionConfig::make("model-x", "provider-x", "en")
  let session = @session.Session::open(cfg, git, model, embedding)
  (session, model)
}

///|
fn se(u : @session.UseCaseError) -> @session.SessionError {
  @session.SessionError::UseCase(u)
}

///|
fn spi(s : @spi.SpiError) -> @session.UseCaseError {
  @session.UseCaseError::Spi(s)
}

///|
fn code_of(o : @cli.CliOutcome) -> Int32 {
  @cli.exit_code_of(o)
}

// --- exit-code mapping (product-spec §6.4: 0/2/3/4/5/6/7/8) -----------------
//
// Each exit code has at least one fixture. UseCaseError variants whose payload
// is a core-typed error (Model/Inventory/Document/Runner/Graph/Retrieval/
// Context/Change/Reporting) cannot be constructed here, but the codes they map
// to (2/3/6/8) are covered by other constructible fixtures; the mapping itself
// is compile-verified by the exhaustive `match` in exit_codes.mbt (a missing
// arm would fail `moon check -d`).

///|
test "exit code 0 on success" {
  assert_true(
    code_of(@cli.classify_generate_outcome(false, [], 0, 0, false)) == 0,
    msg="non-partial -> 0",
  )
}

///|
test "exit code 2 on arg / config errors" {
  let f = @cli.exit_code_of_session_error
  assert_true(
    f(@session.SessionError::InvalidInput("x")) == 2,
    msg="InvalidInput -> 2",
  )
  assert_true(
    f(se(@session.UseCaseError::InvalidInput("x"))) == 2,
    msg="UseCase InvalidInput -> 2",
  )
  assert_true(
    f(se(spi(@spi.SpiError::InvalidArgument("x")))) == 2,
    msg="Spi InvalidArgument -> 2",
  )
  assert_true(
    f(se(spi(@spi.SpiError::InvalidPolicy("x")))) == 2,
    msg="Spi InvalidPolicy -> 2",
  )
  assert_true(
    f(se(spi(@spi.SpiError::EmptyBatch))) == 2,
    msg="Spi EmptyBatch -> 2",
  )
}

///|
test "exit code 3 on repo access failures" {
  let f = @cli.exit_code_of_session_error
  let variants : Array[@spi.SpiError] = [
    @spi.SpiError::InvalidSource("x"),
    @spi.SpiError::PathNotFound("x"),
    @spi.SpiError::SnapshotNotFound("x"),
  ]
  for v in variants {
    assert_true(f(se(spi(v))) == 3, msg="repo-access SpiError -> 3")
  }
}

///|
test "exit code 4 on scope contraction without --allow-partial" {
  assert_true(
    code_of(@cli.classify_generate_outcome(true, [], 10, 4, false)) == 4,
    msg="contracted + no allow -> 4",
  )
  assert_true(
    code_of(@cli.classify_generate_outcome(true, [], 10, 4, true)) == 0,
    msg="contracted + allow -> 0",
  )
}

///|
test "exit code 5 on budget cap with partial output" {
  let f = @cli.exit_code_of_session_error
  assert_true(
    code_of(
      @cli.classify_generate_outcome(
        true,
        ["budget exhausted: cap reached"],
        10,
        10,
        false,
      ),
    ) ==
    5,
    msg="budget warning -> 5",
  )
  assert_true(
    f(se(@session.UseCaseError::BudgetExhausted("x"))) == 5,
    msg="UseCase BudgetExhausted -> 5",
  )
}

///|
test "exit code 6 on validation failure" {
  let f = @cli.exit_code_of_session_error
  assert_true(
    f(se(@session.UseCaseError::ValidationFailed("x"))) == 6,
    msg="UseCase ValidationFailed -> 6",
  )
}

///|
test "exit code 7 on unretryable model/provider failures" {
  let f = @cli.exit_code_of_session_error
  let variants : Array[@spi.SpiError] = [
    @spi.SpiError::Provider("x"),
    @spi.SpiError::ScriptExhausted("x"),
    @spi.SpiError::ReplayMiss("x"),
    @spi.SpiError::ReplayConsumed("x"),
    @spi.SpiError::DimensionMismatch("x"),
  ]
  for v in variants {
    assert_true(f(se(spi(v))) == 7, msg="provider-class SpiError -> 7")
  }
}

///|
test "exit code 8 on internal / cancelled errors" {
  let f = @cli.exit_code_of_session_error
  assert_true(f(@session.SessionError::Closed("x")) == 8, msg="Closed -> 8")
  assert_true(
    f(se(@session.UseCaseError::Cancelled)) == 8,
    msg="UseCase Cancelled -> 8",
  )
  assert_true(
    f(se(@session.UseCaseError::Plan("x"))) == 8,
    msg="UseCase Plan -> 8",
  )
  assert_true(
    f(se(spi(@spi.SpiError::Cancelled))) == 8,
    msg="Spi Cancelled -> 8",
  )
  assert_true(f(se(spi(@spi.SpiError::Sink("x")))) == 8, msg="Spi Sink -> 8")
}

// --- param parsing ----------------------------------------------------------

///|
test "parse: version and help" {
  match @cli.parse_args(["mw", "--version"]) {
    Ok(@cli.Command::Version) => ()
    _ => abort("expected Version")
  }
  match @cli.parse_args(["mw", "-v"]) {
    Ok(@cli.Command::Version) => ()
    _ => abort("expected Version")
  }
  match @cli.parse_args(["mw", "version"]) {
    Ok(@cli.Command::Version) => ()
    _ => abort("expected Version")
  }
  match @cli.parse_args(["mw", "help"]) {
    Ok(@cli.Command::Help) => ()
    _ => abort("expected Help")
  }
  match @cli.parse_args(["mw"]) {
    Ok(@cli.Command::Help) => ()
    _ => abort("no args -> Help")
  }
}

///|
test "parse: generate applies defaults and flags" {
  match
    @cli.parse_args([
      "mw", "generate", "/tmp/repo", "--dry-run", "--lang", "en", "--allow-partial",
      "--subdir", "src",
    ]) {
    Ok(@cli.Command::Generate(f)) => {
      assert_true(f.source == Some("/tmp/repo"), msg="source parsed")
      assert_true(f.dry_run, msg="dry_run parsed")
      assert_true(f.lang == "en", msg="lang parsed")
      assert_true(f.allow_partial, msg="allow_partial parsed")
      assert_true(f.subdir == "src", msg="subdir parsed")
      assert_true(f.out == "wiki", msg="out default")
    }
    Err(e) => abort("expected Ok generate: " + e)
    _ => abort("expected Generate")
  }
}

///|
test "parse: update parses --snapshot and --model" {
  match
    @cli.parse_args([
      "mw", "update", "/tmp/repo", "--snapshot", "prev", "--model", "gpt-4o",
    ]) {
    Ok(@cli.Command::Update(f)) => {
      assert_true(f.source == Some("/tmp/repo"), msg="source parsed")
      assert_true(f.snapshot == Some("prev"), msg="snapshot parsed")
      assert_true(f.model == "gpt-4o", msg="model parsed")
    }
    Err(e) => abort("expected Ok update: " + e)
    _ => abort("expected Update")
  }
}

///|
test "parse: unknown command is an error" {
  match @cli.parse_args(["mw", "frobnicate"]) {
    Err(_) => ()
    _ => abort("expected Err for unknown command")
  }
}

///|
test "parse: unknown flag is an error" {
  match @cli.parse_args(["mw", "generate", "/tmp/repo", "--nope"]) {
    Err(_) => ()
    _ => abort("expected Err for unknown flag")
  }
}

///|
test "parse: flag missing its value is an error" {
  match @cli.parse_args(["mw", "generate", "/tmp/repo", "--lang"]) {
    Err(_) => ()
    _ => abort("expected Err for missing value")
  }
}

///|
test "parse: value that looks like a flag is rejected" {
  match
    @cli.parse_args(["mw", "generate", "/tmp/repo", "--lang", "--dry-run"]) {
    Err(_) => ()
    _ => abort("expected Err when value is a flag")
  }
}

// --- end-to-end: generate / update against a fake session -------------------

///|
test "generate e2e (dry-run) succeeds offline and exits 0" {
  let (session, model) = fake_session()
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate(
    @cli.dry_generate_flags("/tmp/repo"),
    session,
    io,
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry-run generate -> exit 0")
  assert_true(model.recorded_count() == 0, msg="dry-run makes no model call")
  assert_true(err.length() == 0, msg="no diagnostics on a clean dry-run")
}

///|
test "generate with no source is an arg error (exit 2)" {
  let (session, _model) = fake_session()
  let (io, _out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate(@cli.no_source_generate_flags(), session, io)
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 2, msg="missing source -> 2")
}

///|
test "update e2e (dry-run) drives the facade and exits 0" {
  let (session, _model) = fake_session()
  let (io, _out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_update(@cli.dry_update_flags("/tmp/repo"), session, io)
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry-run update -> exit 0")
}
