// Blackbox L0 tests for provider retry / budget-per-attempt / cancellation
// between retries (task-9). Offline only: a scripted `ModelProvider` plays a
// fixed sequence of successes / frozen provider-failure encodings, and the
// injected sleeper records every backoff delay instead of sleeping.
//
// The failure literals below are the frozen task-1 wire syntax
// `"<class>|<http_status>|<retry_after_ms>|<detail>"`; `app` never imports
// `platform`, so these literals are the cross-package contract lock.

// ---------------------------------------------------------------------------
// Scripted provider + fixtures
// ---------------------------------------------------------------------------

///|
/// A `ModelProvider` that plays a fixed script of `Result`s (one per attempt)
/// and records every request it receives. A script exhaustion maps to the
/// non-retryable `SpiError::ScriptExhausted` so a test cannot silently retry
/// into a missing script entry.
struct ScriptedModelProvider {
  caps : @spi.ModelCapabilities
  script : Array[Result[@spi.ModelResponse, @spi.SpiError]]
  cursor : Array[Int32]
  requests : Array[@spi.ModelRequest]
}

///|
fn scripted_model(
  script : Array[Result[@spi.ModelResponse, @spi.SpiError]],
) -> ScriptedModelProvider {
  ScriptedModelProvider::{
    caps: model_caps(),
    script,
    cursor: [0],
    requests: [],
  }
}

///|
impl @spi.ModelProvider for ScriptedModelProvider with fn capabilities(
  self : ScriptedModelProvider,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for ScriptedModelProvider with fn[
  T : @spi.CancellationToken,
] complete(self : ScriptedModelProvider, req : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let i = self.cursor[0]
  self.requests.push(req)
  self.cursor[0] = i + 1
  if i >= self.script.length() {
    return Err(@spi.SpiError::ScriptExhausted("scripted provider exhausted"))
  }
  // ADR-010 §B: fixture bodies are written as legacy Markdown; convert them
  // into contract-compliant PageJson for the request (JSON bodies pass
  // through untouched). Usage/finish metadata stays byte-identical so the
  // retry/budget accounting assertions remain exact.
  match self.script[i] {
    Ok(resp) => {
      let raw = resp.text()
      let converted = if raw.trim().to_owned().has_prefix("{") {
        raw
      } else {
        let user = if req.messages().length() >= 2 {
          req.messages()[1].content()
        } else {
          ""
        }
        legacy_json_page_from_markdown(user, raw)
      }
      Ok(
        @spi.ModelResponse::make(
          converted,
          resp.finish_reason(),
          resp.usage(),
          resp.usage_estimated(),
        ),
      )
    }
    Err(e) => Err(e)
  }
}

///|
/// A frozen provider failure wrapped in the expected `Result` shape.
fn provider_fail(
  class_token : String,
  status : Int32,
  retry_after_ms : Int32,
  detail : String,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  Err(
    @spi.SpiError::Provider(
      class_token +
      "|" +
      status.to_string() +
      "|" +
      retry_after_ms.to_string() +
      "|" +
      detail,
    ),
  )
}

///|
/// A successful scripted completion (deterministic 150 total tokens).
fn provider_ok(text : String) -> Result[@spi.ModelResponse, @spi.SpiError] {
  Ok(model_resp(text))
}

///|
/// Count the recorded progress events with the given kind.
fn event_count_of_kind(
  sink : @spi.RecordingProgressSink,
  kind : String,
) -> Int32 {
  let mut n : Int32 = 0
  for e in sink.events() {
    if e.kind() == kind {
      n = n + 1
    }
  }
  n
}

///|
/// Concatenate the `Text` payloads of every event with `kind` (diagnostics).
fn event_text_of_kind(
  sink : @spi.RecordingProgressSink,
  kind : String,
) -> String {
  let mut out = ""
  for e in sink.events() {
    if e.kind() == kind {
      match e.payload() {
        @spi.RunEventPayload::Text(t) => out = out + t + ";"
        _ => ()
      }
    }
  }
  out
}

///|
/// True when any warning starts with `prefix` (budget warnings etc.).
fn has_warning_like(warnings : Array[String], prefix : String) -> Bool {
  for w in warnings {
    if w.has_prefix(prefix) {
      return true
    }
  }
  false
}

// ---------------------------------------------------------------------------
// Retry classification end-to-end
// ---------------------------------------------------------------------------

///|
test "429 retries once then succeeds with a fresh reserve per attempt" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_fail("retryable_rate_limit", 429, 0, "rate limited"),
    provider_ok("# Page A\n\nbody a"),
    provider_ok("# Page B\n\nbody b"),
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
    "retry-then-success",
  )
  // One failed attempt + one retried success + one clean second page.
  assert_true(model.requests.length() == 3, msg="attempt count includes retry")
  assert_true(report.accepted_count() == 2, msg="both pages produced")
  // Every attempt settles/cancels its own reserve: only the two successes
  // commit tokens (the failed attempt released its reservation).
  assert_true(
    report.committed_tokens == 300L,
    msg="retry attempt must not leak or double-count tokens: " +
      report.committed_tokens.to_string(),
  )
  assert_true(delays.length() == 1, msg="one backoff sleep")
  assert_true(delays[0] >= 500L, msg="first backoff at least the base delay")
  assert_true(delays[0] <= 600L, msg="default jitter is bounded")
  assert_true(
    event_count_of_kind(progress, "model.retry") == 1,
    msg="retry event emitted",
  )
  let retry_text = event_text_of_kind(progress, "model.retry")
  assert_true(
    retry_text.has_suffix("class=retryable_rate_limit;"),
    msg="retry event carries the frozen class token: " + retry_text,
  )
  // Settled spend no longer blocks the state commit (ICR app:runner@v1 fix).
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="retried clean run reaches StateCommitted",
  )
}

///|
test "5xx and timeout are retried; Retry-After drives the injected delay" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_fail("retryable_server", 503, 0, "server error"),
    provider_fail("retryable_timeout", 408, 0, "timed out"),
    provider_ok("# Page A\n\nbody a"),
    provider_ok("# Page B\n\nbody b"),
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
    "retry 5xx/timeout",
  )
  assert_true(model.requests.length() == 4, msg="two failures + two successes")
  assert_true(delays.length() == 2, msg="two backoff sleeps")
  assert_true(
    event_count_of_kind(progress, "model.retry") == 2,
    msg="both retry classes emitted a retry event",
  )
  let classes = event_text_of_kind(progress, "model.retry")
  assert_true(
    classes.has_suffix("class=retryable_timeout;"),
    msg="timeout retry classified: " + classes,
  )
  assert_true(report.accepted_count() == 2, msg="run eventually succeeds")
  assert_true(report.committed_tokens == 300L, msg="only successes are settled")
}

///|
test "Retry-After is honoured precisely through the injected sleeper" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_fail("retryable_rate_limit", 429, 2000, "slow down"),
    provider_ok("# Page A\n\nbody a"),
    provider_ok("# Page B\n\nbody b"),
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
  let _ = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "retry-after",
  )
  assert_true(delays.length() == 1, msg="one backoff sleep")
  assert_true(
    model.requests.length() >= 1,
    msg="the first attempt request is recorded",
  )
  // The delay is deterministic: recompute the policy value from the recorded
  // request id + attempt and compare exactly, so the sleeper contract is
  // pinned (no wall clock, no RNG).
  let policy = @runner.RetryPolicy::default()
  let expected = policy.delay_ms(1, 2000L, model.requests[0].request_id())
  assert_true(
    delays[0] == expected,
    msg="sleeper delay must equal policy.delay_ms: " +
      delays[0].to_string() +
      " vs " +
      expected.to_string(),
  )
  assert_true(delays[0] >= 2000L, msg="Retry-After is a floor")
  assert_true(delays[0] <= 2100L, msg="jitter stays bounded")
}

///|
test "401 fatal_auth is never retried (zero retries)" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_fail("fatal_auth", 401, 0, "bad api key"),
    provider_ok("# Page B\n\nbody b"),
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
    "fatal auth",
  )
  // The fatal page fails without a retry; the independent second page still
  // succeeds, so the run is partial but can still publish its artifact.
  assert_true(
    model.requests.length() == 2,
    msg="fatal_auth must not be retried, calls=" +
      model.requests.length().to_string(),
  )
  assert_true(delays.length() == 0, msg="no backoff sleep on a fatal error")
  assert_true(report.accepted_count() == 1, msg="the healthy page is accepted")
  assert_true(
    report.failed_count() == 1,
    msg="one page degrades to a placeholder",
  )
  assert_true(report.partial, msg="fatal page failure marks the run partial")
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="partial run publishes its successful artifact",
  )
  assert_true(
    event_count_of_kind(progress, "model.retry") == 0,
    msg="no retry event for a fatal class",
  )
  let failed = event_text_of_kind(progress, "model.failed")
  assert_true(
    failed.has_suffix("class=fatal_auth;"),
    msg="final failure event carries the class: " + failed,
  )
}

// ---------------------------------------------------------------------------
// Attempt limits, cancellation between retries, budget exhaustion
// ---------------------------------------------------------------------------

///|
test "retryable failures stop at max_attempts and report the failure" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_fail("retryable_rate_limit", 429, 0, "attempt 1"),
    provider_fail("retryable_server", 503, 0, "attempt 2"),
    provider_fail("retryable_timeout", 408, 0, "attempt 3"),
    provider_ok("# Page B\n\nbody b"),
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
    "max attempts",
  )
  // Default policy = 3 attempts: 3 failed calls for page 1, then the
  // independent page 2 still runs (1 call).
  assert_true(
    model.requests.length() == 4,
    msg="attempts stop at max_attempts, calls=" +
      model.requests.length().to_string(),
  )
  assert_true(delays.length() == 2, msg="backoff only between attempts")
  assert_true(
    event_count_of_kind(progress, "model.retry") == 2,
    msg="retry event per backoff",
  )
  assert_true(
    event_count_of_kind(progress, "model.failed") == 1,
    msg="one terminal failure event",
  )
  assert_true(
    report.failed_count() == 1,
    msg="the page degrades to a placeholder",
  )
  assert_true(report.accepted_count() == 1, msg="the independent page succeeds")
  // No reserve leak: the failed attempts settled nothing and page 2 settled its
  // 150 tokens; a pending reserve would have blocked the state commit.
  assert_true(report.committed_tokens == 150L, msg="only the success settled")
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="partial run still commits its successful artifact",
  )
}

///|
test "cancellation between retries stops the run and releases the reserve" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_ok("# Page A\n\nbody a"),
    provider_fail("retryable_rate_limit", 429, 0, "rate limited"),
    provider_ok("# Page B\n\nbody b"),
  ])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let token = @spi.FakeCancellationToken::make()
  let delays : Array[Int64] = []
  let services = @usecases.Services::make(git, model, embedding, progress).with_sleeper(fn(
      ms,
    ) {
      delays.push(ms)
      token.cancel()
    },
  )
  let report = must(
    @usecases.generate(services, base_options(), token),
    "cancel between retries",
  )
  // Page 1 succeeds; page 2's first attempt fails retryably, then the injected
  // sleeper cancels the token, so the retry is never issued.
  assert_true(
    model.requests.length() == 2,
    msg="no attempt after cancellation, calls=" +
      model.requests.length().to_string(),
  )
  assert_true(
    delays.length() == 1,
    msg="cancel observed after the first backoff, delays=" +
      delays.length().to_string() +
      " calls=" +
      model.requests.length().to_string(),
  )
  assert_true(report.partial, msg="cancelled run is partial")
  assert_true(report.accepted_count() == 1, msg="page 1 was published")
  // The cancelled page's reservation was released by model_attempt; page 1's
  // settled spend does not block the commit (ICR fix), proving pending == 0.
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="no pending reserve leaked by the cancelled retry",
  )
}

///|
test "budget exhaustion is not retried and fails gracefully" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_fail("retryable_rate_limit", 429, 0, "rate limited"),
    provider_ok("# Page A\n\nbody a"),
    provider_ok("# Page B\n\nbody b"),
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
  // Cap allows page 1's request-level reserve(s) (ADR-037: ~3161 tokens for
  // the fixture prompt + 500 output + safety); after its 150-token settle the
  // next page's reserve (150 + 3161 > 3300) no longer fits, so the runner
  // fails that page WITHOUT asking the model and without any backoff retry.
  let opts = with_budget(base_options(), @runner.BudgetCaps::make(3300L, 0L))
  let report = must(
    @usecases.generate(services, opts, @spi.FakeCancellationToken::make()),
    "budget exhausted",
  )
  assert_true(
    model.requests.length() == 2,
    msg="only page 1 called the model (1 fail + 1 retry), calls=" +
      model.requests.length().to_string(),
  )
  assert_true(
    delays.length() == 1,
    msg="only the legitimate provider retry sleeps; budget failure is not retried",
  )
  assert_true(report.partial, msg="budget exhaustion marks the run partial")
  assert_true(report.failed_count() >= 1, msg="over-budget page degrades")
  assert_true(
    has_warning_like(report.warnings, "budget exhausted"),
    msg="budget failure surfaced as a warning",
  )
  assert_true(
    report.committed_tokens == 150L,
    msg="the successful attempt's spend is still booked exactly",
  )
}

// ---------------------------------------------------------------------------
// Embedding / SPEC-6 and Services sleeper seam
// ---------------------------------------------------------------------------

///|
test "Services::with_sleeper injects the delay and default is a no-op" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let captured : Array[Int64] = []
  let services = @usecases.Services::make(git, model, embedding, progress).with_sleeper(fn(
      ms,
    ) {
      captured.push(ms)
    },
  )
  services.sleep(1234L)
  assert_true(captured.length() == 1, msg="sleeper invoked once")
  assert_true(captured[0] == 1234L, msg="delay passed through unchanged")
  // The 4-arg `Services::make` keeps the additive constructor contract and must
  // provide a no-op sleeper (offline tests never block).
  let plain = @usecases.Services::make(git, model, embedding, progress)
  plain.sleep(999L)
  assert_true(
    captured.length() == 1,
    msg="default no-op sleeper is not the injected one",
  )
  assert_true(model.requests.length() == 0, msg="sleep never calls the model")
}

///|
test "embedding stays off the model path (SPEC-6: BM25 only, no hybrid claim)" {
  // This task deliberately adds no embedding call path: generate must issue
  // zero embedding requests and the report must not claim a hybrid index.
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_ok("# Page A\n\nbody a"),
    provider_ok("# Page B\n\nbody b"),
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
    "bm25 only",
  )
  assert_true(
    embedding.recorded_count() == 0,
    msg="generate issues no embedding request in M2 (BM25 only)",
  )
  assert_true(report.chunks_built > 0, msg="BM25 index built from chunks")
  // No warning / report text may advertise hybrid retrieval without vectors.
  assert_true(
    !has_warning_like(report.warnings, "hybrid"),
    msg="report warns nothing about hybrid (no vectors exist)",
  )
}

// ---------------------------------------------------------------------------
// Progress-sink failure semantics
// ---------------------------------------------------------------------------

///|
/// A test sink that records every event and fails exactly one emit: the
/// `model.retry` event (located by kind, robust against the event vocabulary
/// growing). Exercises the §6.1 degradation contract end to end.
struct FailOnRetrySink {
  events : Array[@spi.RunEvent]
  mut fail_seen : Bool
}

///|
fn FailOnRetrySink::make() -> FailOnRetrySink {
  FailOnRetrySink::{ events: [], fail_seen: false, }
}

///|
impl @spi.ProgressSink for FailOnRetrySink with fn emit(
  self : FailOnRetrySink,
  event : @spi.RunEvent,
) -> Result[Unit, @spi.SpiError] {
  self.events.push(event)
  if event.kind() == "model.retry" {
    self.fail_seen = true
    return Err(@spi.SpiError::Sink("sink failure injected at model.retry"))
  }
  Ok(())
}

///|
test "retry event sink failure is observable and does not corrupt accounting" {
  // Existing use-case semantics (§6.1): a progress sink failure is degraded
  // (never aborts the pipeline). The failure is still observable at the sink
  // (the sink records the event that failed), and the retry budget
  // accounting stays exact.
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_fail("retryable_rate_limit", 429, 0, "rate limited"),
    provider_ok("# Page A\n\nbody a"),
    provider_ok("# Page B\n\nbody b"),
  ])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = FailOnRetrySink::make()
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
    "sink failure",
  )
  assert_true(
    progress.events.length() >= 2,
    msg="the failing emit is recorded (observable failure point)",
  )
  assert_true(
    progress.fail_seen,
    msg="the failed sink write was the retry event",
  )
  assert_true(
    model.requests.length() == 3,
    msg="retry still ran after the sink failure",
  )
  assert_true(
    report.committed_tokens == 300L,
    msg="accounting unaffected by sink failure",
  )
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="run still commits after a degraded progress write",
  )
}
