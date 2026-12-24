// Whitebox L0 tests for model_attempt ledger accounting and ReasoningTracker
// callback-slot hygiene (ADR-043). No I/O, no network.

///|
priv struct WbCallbackModel {
  tracker : ReasoningTracker
  callback_rt : Int32?
  fail : Bool
}

///|
impl @spi.ModelProvider for WbCallbackModel with fn capabilities(
  _self : WbCallbackModel,
) -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 8192,
    max_output_tokens: 4096,
    context_window: 8192,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
impl @spi.ModelProvider for WbCallbackModel with fn[C : @spi.CancellationToken] complete(
  self : WbCallbackModel,
  _request : @spi.ModelRequest,
  cancel : C,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  match self.callback_rt {
    Some(rt) => self.tracker.note_callback(rt)
    None => ()
  }
  if self.fail {
    return Err(@spi.SpiError::Provider("retryable_rate_limit|429|0|rate limit"))
  }
  let usage = match @spi.Usage::make(100, 350, 450) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  Ok(
    @spi.ModelResponse::make(
      "{\"ok\":true}",
      @spi.FinishReason::Stop,
      usage,
      false,
    ),
  )
}

///|
fn wb_rt_request() -> @spi.ModelRequest {
  let sys = match @spi.Message::make(@spi.MessageRole::System, "sys", None) {
    Ok(value) => value
    Err(e) => abort(e.message())
  }
  let usr = match @spi.Message::make(@spi.MessageRole::User, "user", None) {
    Ok(value) => value
    Err(e) => abort(e.message())
  }
  match
    @spi.ModelRequest::make(
      "req-1",
      "model-x",
      None,
      None,
      None,
      None,
      Some(4096),
      [sys, usr],
    ) {
    Ok(value) => value
    Err(e) => abort(e.message())
  }
}

///|
test "model_attempt settles usage tokens only and clears stale callback slots before each attempt" {
  let ledger = @runner.BudgetLedger::make(@runner.BudgetCaps::unlimited())
  let tracker = ReasoningTracker::make()
  // Pre-seed a stale callback value: model_attempt must clear it before calling model.
  tracker.note_callback(999)
  let reporting = WbCallbackModel::{
    tracker,
    callback_rt: Some(300),
    fail: false,
  }
  let r1 = model_attempt(
    reporting,
    wb_rt_request(),
    ledger,
    "run:p:attempt-1",
    1000L,
    0L,
    0.0,
    @spi.FakeCancellationToken::make(),
    reasoning_tracker=tracker,
  )
  match r1.0 {
    Ok(_) => ()
    Err(e) => abort("expected Ok: " + e.message())
  }
  assert_eq(r1.1, Some(300))
  // usage output_tokens=350 already includes rt=300; ledger settles total=450.
  assert_eq(ledger.committed_tokens(), 450L)
  assert_true(ledger.is_idle())
  assert_eq(tracker.take_callback(), None)

  // Non-reporting second call: stale slot cleared, returns None.
  let silent = WbCallbackModel::{ tracker, callback_rt: None, fail: false, }
  tracker.note_callback(777)
  let r2 = model_attempt(
    silent,
    wb_rt_request(),
    ledger,
    "run:p:attempt-2",
    1000L,
    0L,
    0.0,
    @spi.FakeCancellationToken::make(),
    reasoning_tracker=tracker,
  )
  assert_true(r2.0 is Ok(_))
  assert_eq(r2.1, None)
  assert_eq(ledger.committed_tokens(), 900L)

  // Failed attempt: callback value discarded, reservation release_unknown'd.
  let failing = WbCallbackModel::{
    tracker,
    callback_rt: Some(222),
    fail: true,
  }
  let r3 = model_attempt(
    failing,
    wb_rt_request(),
    ledger,
    "run:p:attempt-3",
    1000L,
    0L,
    0.0,
    @spi.FakeCancellationToken::make(),
    reasoning_tracker=tracker,
  )
  assert_true(r3.0 is Err(_))
  assert_eq(r3.1, None)
  assert_eq(ledger.committed_tokens(), 900L)
  assert_eq(ledger.unknown_attempts(), 1L)
  assert_true(ledger.is_idle())
  assert_eq(
    tracker.take_callback(),
    None,
    msg="callback slot drained on failure",
  )
}

///|
test "ReasoningTracker record_completed aggregates exact diagnostics and truncation subset" {
  let tracker = ReasoningTracker::make()
  tracker.record_completed(None, 500, @spi.FinishReason::Stop)
  assert_eq(tracker.attempts_with_reasoning(), 0)
  assert_eq(tracker.total_reasoning_tokens(), 0L)
  assert_eq(tracker.reasoning_truncated_attempts(), 0)
  assert_eq(tracker.take_last_completed(), None)

  tracker.record_completed(Some(100), 500, @spi.FinishReason::Stop)
  assert_eq(tracker.attempts_with_reasoning(), 1)
  assert_eq(tracker.total_reasoning_tokens(), 100L)
  assert_eq(tracker.reasoning_truncated_attempts(), 0)
  assert_eq(tracker.take_last_completed(), Some(100))
  assert_eq(tracker.take_last_completed(), None)

  tracker.record_completed(Some(300), 600, @spi.FinishReason::Length)
  assert_eq(tracker.attempts_with_reasoning(), 2)
  assert_eq(tracker.total_reasoning_tokens(), 400L)
  assert_eq(tracker.reasoning_truncated_attempts(), 1)
}
