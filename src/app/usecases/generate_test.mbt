// Blackbox L0 tests for the `generate` use case (app:usecases@v1).
//
// Offline only: every dependency is an spi Recording/Replay fake. No network,
// no real model, no clock. Deterministic fixtures assert orchestration, budget
// reserve/settle discipline, cancellation propagation and the dry-run branch.

// ---------------------------------------------------------------------------
// Fixture helpers (unreachable-error abort is allowed in test fixtures)
// ---------------------------------------------------------------------------

///|
fn[T] must(r : Result[T, @usecases.UseCaseError], ctx : String) -> T {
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
/// A model response with deterministic usage: 100 input / 50 output / 150 total.
fn model_resp(text : String) -> @spi.ModelResponse {
  let usage = must_spi(@spi.Usage::make(100, 50, 150), "usage")
  @spi.ModelResponse::make(text, @spi.FinishReason::Stop, usage, false)
}

///|
fn base_options() -> @usecases.GenerateOptions {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  @usecases.GenerateOptions::default(
    "run-gen", source, policy, "model-x", "provider-x", "en", "2026-01-01T00:00:00Z",
  )
}

///|
/// Rebuild a GenerateOptions with `dry_run` flipped on (MoonBit has no record
/// update sugar in this toolchain, so copy every field explicitly).
fn with_dry_run(o : @usecases.GenerateOptions) -> @usecases.GenerateOptions {
  @usecases.GenerateOptions::{
    run_id: o.run_id,
    source: o.source,
    inventory_policy: o.inventory_policy,
    model_name: o.model_name,
    provider: o.provider,
    language: o.language,
    generated_at: o.generated_at,
    dry_run: true,
    budget: o.budget,
    scope: o.scope,
    bytes_per_token: o.bytes_per_token,
    price_per_1k: o.price_per_1k,
    source_link_mode: o.source_link_mode,
    source_link_commit: o.source_link_commit,
    source_link_remote_base: o.source_link_remote_base,
  }
}

///|
fn with_budget(
  o : @usecases.GenerateOptions,
  b : @runner.BudgetCaps,
) -> @usecases.GenerateOptions {
  @usecases.GenerateOptions::{
    run_id: o.run_id,
    source: o.source,
    inventory_policy: o.inventory_policy,
    model_name: o.model_name,
    provider: o.provider,
    language: o.language,
    generated_at: o.generated_at,
    dry_run: o.dry_run,
    budget: b,
    scope: o.scope,
    bytes_per_token: o.bytes_per_token,
    price_per_1k: o.price_per_1k,
    source_link_mode: o.source_link_mode,
    source_link_commit: o.source_link_commit,
    source_link_remote_base: o.source_link_remote_base,
  }
}

///|
fn make_services() -> (
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
  @spi.RecordingProgressSink,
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
  let progress = @spi.RecordingProgressSink::make()
  (git, model, embedding, progress)
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

///|
test "generate full pipeline commits state and settles actual usage" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let cancel = @spi.FakeCancellationToken::make()
  let report = must(
    @usecases.generate(services, base_options(), cancel),
    "generate ok",
  )
  let calls = model.recorded_count()
  // Diagnostic: surface the actual values if the structural assertions fail.
  if calls < 1 {
    abort(
      "expected at least one model call, got 0; pages=" +
      report.pages.length().to_string(),
    )
  }
  if report.report == None {
    abort("expected a rendered report")
  }
  let expected_tokens = calls.to_int64() * 150L
  if report.committed_tokens != expected_tokens {
    abort(
      "committed_tokens mismatch: got " +
      report.committed_tokens.to_string() +
      " expected " +
      expected_tokens.to_string(),
    )
  }
  if report.committed_cost_cents != 0L {
    abort(
      "expected 0 cost cents (price_per_1k=0), got " +
      report.committed_cost_cents.to_string(),
    )
  }
  if report.chunks_built < 1 {
    abort("expected chunks built, got " + report.chunks_built.to_string())
  }
  // Publish phase: a clean run with all reserves settled must reach the final
  // committed phase. Surface the actual label if it does not.
  match report.publish_phase {
    @runner.PublishPhase::StateCommitted => ()
    other =>
      abort(
        "expected StateCommitted, got " +
        other.label() +
        "; partial=" +
        report.partial.to_string() +
        "; warnings=" +
        report.warnings.length().to_string(),
      )
  }
  assert_true(!report.partial, msg="clean run is not partial")
  assert_true(progress.event_count() > 0, msg="progress events emitted")
  assert_true(
    report.accepted_count() == calls,
    msg="every model call produced an accepted page",
  )
}

///|
test "generate dry-run never calls the model and stays Idle" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let cancel = @spi.FakeCancellationToken::make()
  let opts = with_dry_run(base_options())
  let report = must(@usecases.generate(services, opts, cancel), "dry-run ok")
  assert_true(model.recorded_count() == 0, msg="no model calls in dry-run")
  assert_true(report.committed_tokens == 0L, msg="no tokens committed")
  assert_true(report.report == None, msg="no report in dry-run")
  assert_true(
    report.publish_phase == @runner.PublishPhase::Idle,
    msg="publish stays Idle in dry-run",
  )
  assert_true(report.chunks_built == 0, msg="no chunks built in dry-run")
}

///|
test "budget cap only reduces calls and keeps settlement exact" {
  // Unlimited baseline: every planned page reaches the model.
  let (g1, m1, e1, p1) = make_services()
  let s1 = @usecases.Services::make(g1, m1, e1, p1)
  let r1 = must(
    @usecases.generate(s1, base_options(), @spi.FakeCancellationToken::make()),
    "unlimited ok",
  )
  let calls_u = m1.recorded_count()

  // Tight cap: a page whose worst-case reserve exceeds the remaining budget is
  // skipped (no model call) and recorded as a budget failure.
  let (g2, m2, e2, p2) = make_services()
  let s2 = @usecases.Services::make(g2, m2, e2, p2)
  let opts = with_budget(base_options(), @runner.BudgetCaps::make(1L, 0L))
  let r2 = must(
    @usecases.generate(s2, opts, @spi.FakeCancellationToken::make()),
    "capped ok",
  )
  let calls_c = m2.recorded_count()

  // Core budget invariant: settled tokens always equal actual recorded usage —
  // no speculative or leaked reservation is ever committed.
  assert_true(
    r2.committed_tokens == calls_c.to_int64() * 150L,
    msg="settlement exact under budget pressure",
  )
  // Budget can only reduce, never expand, the model call count; when it does,
  // the run is flagged partial (the plan goes Partial under a tight cap, which
  // sets cost_capped -> partial).
  assert_true(calls_c <= calls_u, msg="budget does not increase calls")
  if calls_c < calls_u {
    assert_true(r2.partial, msg="budget pressure marks the run partial")
  }
  // The baseline (unlimited) run is a clean commit for comparison.
  assert_true(
    r1.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="baseline run commits",
  )
}

///|
test "generate propagates cancellation before any model call" {
  let (git, model, embedding, _progress) = make_services()
  let services = @usecases.Services::make(
    git,
    model,
    embedding,
    @spi.RecordingProgressSink::make(),
  )
  let cancel = @spi.FakeCancellationToken::make()
  cancel.cancel()
  match @usecases.generate(services, base_options(), cancel) {
    Err(@usecases.UseCaseError::Cancelled) => ()
    Ok(_) => abort("expected Err(Cancelled), got Ok")
    Err(other) => abort("expected Cancelled, got " + other.kind())
  }
  assert_true(model.recorded_count() == 0, msg="no model call when cancelled")
}

// ---------------------------------------------------------------------------
// Mid-run cancellation: a custom ModelProvider flips the (shared) cancel token
// after the first successful completion, proving the token propagates into the
// DAG drive loop and stops further model calls gracefully.
// ---------------------------------------------------------------------------

///|
struct CancelAfterFirst {
  token : @spi.FakeCancellationToken
  count : Array[Int32]
  caps : @spi.ModelCapabilities
}

///|
impl @spi.ModelProvider for CancelAfterFirst with fn capabilities(
  self : CancelAfterFirst,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CancelAfterFirst with fn[T : @spi.CancellationToken] complete(
  self : CancelAfterFirst,
  _req : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    Err(@spi.SpiError::Cancelled)
  } else {
    let n = self.count[0]
    self.count[0] = n + 1
    if n == 0 {
      // Flip the shared token after the first successful completion; the drive
      // loop must observe it on the next iteration / next node and stop.
      self.token.cancel()
    }
    Ok(model_resp("# Page " + n.to_string()))
  }
}

///|
test "cancellation mid-run stops the DAG drive gracefully" {
  let counter : Array[Int32] = [0]
  let token = @spi.FakeCancellationToken::make()
  let provider = CancelAfterFirst::{
    token,
    count: counter,
    caps: model_caps(),
  }
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, provider, embedding, progress)
  match @usecases.generate(services, base_options(), token) {
    Err(e) => abort("mid-run cancel must not error: " + e.message())
    Ok(report) => {
      assert_true(report.partial, msg="cancelled run is flagged partial")
      assert_true(counter[0] >= 1, msg="at least one page ran before cancel")
      // The default fixture plans 2 pages; cancel after page 1 must prevent
      // the second model call, so exactly one completion is recorded.
      assert_true(counter[0] == 1, msg="cancel stopped the run after page 1")
    }
  }
}
