// Blackbox L0 tests for api:session@v1 (milestone 1: lifecycle + generate).
//
// Offline only: every provider is an spi fake (FakeGitAccess /
// RecordingModelProvider / RecordingEmbeddingProvider / FakeCancellationToken /
// RecordingProgressSink). No network, no real model, no clock. Assertions
// cover: open/close idempotency, closed-Session rejection, facade pass-through
// to app:usecases, and independence of two Sessions.

// ---------------------------------------------------------------------------
// Fixture helpers (unreachable-error abort is allowed in test fixtures)
// ---------------------------------------------------------------------------

///|
fn[T] must(r : Result[T, @session.SessionError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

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
fn fake_session() -> (
  @session.Session[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  let git = must_spi(@spi.FakeGitAccess::default(), "fake git")
  let script : Array[@spi.ModelResponse] = [
    model_resp("# Page A\n\nbody a"),
    model_resp("# Page B\n\nbody b"),
    model_resp("# Page C\n\nbody c"),
    model_resp("# Page D\n\nbody d"),
    model_resp("# Page E\n\nbody e"),
    model_resp("# Page F\n\nbody f"),
    model_resp("# Page G\n\nbody g"),
    model_resp("# Page H\n\nbody h"),
  ]
  let model = @spi.RecordingModelProvider::make(model_caps(), script)
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let cfg = @session.SessionConfig::make("model-x", "provider-x", "en")
  let session = @session.Session::open(cfg, git, model, embedding)
  (session, model)
}

///|
fn base_opts(run_id : String) -> @usecases.GenerateOptions {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  @usecases.GenerateOptions::default(
    run_id, source, policy, "model-x", "provider-x", "en", "2026-01-01T00:00:00Z",
  )
}

///|
fn rc() -> @session.RunControl[
  @spi.RecordingProgressSink,
  @spi.FakeCancellationToken,
] {
  @session.RunControl::make(
    @spi.RecordingProgressSink::make(),
    @spi.FakeCancellationToken::make(),
  )
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

///|
test "generate passes through to usecases and drives the model" {
  let (session, model) = fake_session()
  let report = must(session.generate(base_opts("run-gen"), rc()), "generate ok")
  assert_true(!session.is_closed(), msg="session stays open after a run")
  assert_true(
    report.pages.length() >= 1,
    msg="facade produced at least one page through usecases",
  )
  assert_true(
    model.recorded_count() >= 1,
    msg="model provider was invoked through the facade",
  )
  assert_true(
    report.chunks_built >= 1,
    msg="chunks were built (full pipeline ran)",
  )
}

///|
test "close is idempotent and rejects operations on a closed session" {
  let (session, _model) = fake_session()
  assert_true(!session.is_closed(), msg="fresh session is open")
  // First close marks it closed and would cancel any in-flight run.
  session.close()
  assert_true(session.is_closed(), msg="session is closed after close")
  // Second close is a no-op (idempotent): must not panic or error.
  session.close()
  assert_true(session.is_closed(), msg="still closed after second close")
  // A closed Session rejects a new operation before touching providers.
  match session.generate(base_opts("run-closed"), rc()) {
    Err(@session.SessionError::Closed(_)) => ()
    Ok(_) => abort("expected Err(Closed) on a closed session")
    Err(other) => abort("expected Closed, got " + other.kind())
  }
}

///|
test "two sessions are independent: closing one does not affect the other" {
  let (s1, _m1) = fake_session()
  let (s2, _m2) = fake_session()
  s1.close()
  assert_true(s1.is_closed(), msg="s1 is closed")
  assert_true(!s2.is_closed(), msg="s2 is unaffected by s1.close")
  // s2 can still run; s1 cannot.
  let r2 = must(s2.generate(base_opts("run-s2"), rc()), "s2 generate ok")
  assert_true(r2.pages.length() >= 1, msg="s2 produced pages")
  match s1.generate(base_opts("run-s1"), rc()) {
    Err(@session.SessionError::Closed(_)) => ()
    Ok(_) => abort("expected s1 to reject after close")
    Err(other) => abort("expected Closed, got " + other.kind())
  }
}
