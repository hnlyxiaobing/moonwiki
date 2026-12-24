// Per-run non-SPI reasoning_tokens diagnostic tracker (ADR-043).
//
// Owned by the assembly root and shared by reference with the adapter callback
// (`note_callback` from inside a synchronous `ModelProvider.complete`) and the
// per-run `Services`. No global singleton, no clock, no I/O. `reasoning_tokens`
// is a subset of `output_tokens` — it is never added to usage or budget settle.
// Reasoning aggregates are diagnostic-only and never enter `report_hash`.

///|
pub struct ReasoningTracker {
  callback_pending : Ref[Int32?]
  last_completed : Ref[Int32?]
  mut attempts_with_reasoning : Int32
  mut total_reasoning_tokens : Int64
  mut reasoning_truncated_attempts : Int32
}

///|
/// Construct an empty per-run tracker.
pub fn ReasoningTracker::make() -> ReasoningTracker {
  ReasoningTracker::{
    callback_pending: Ref(None),
    last_completed: Ref(None),
    attempts_with_reasoning: 0,
    total_reasoning_tokens: 0L,
    reasoning_truncated_attempts: 0,
  }
}

///|
/// Adapter-callback entry: record `reasoning_tokens` observed by the just-
/// completed synchronous HTTP exchange. Negative values are ignored.
pub fn ReasoningTracker::note_callback(
  self : ReasoningTracker,
  tokens : Int32,
) -> Unit {
  if tokens >= 0 {
    self.callback_pending.val = Some(tokens)
  }
}

///|
/// Clear any unconsumed adapter callback value (called before each attempt so
/// a cache hit, error or non-reporting provider never inherits stale values).
pub fn ReasoningTracker::clear_pending(self : ReasoningTracker) -> Unit {
  self.callback_pending.val = None
}

///|
/// Consume the callback slot (resets to `None`).
pub fn ReasoningTracker::take_callback(self : ReasoningTracker) -> Int32? {
  let out = self.callback_pending.val
  self.callback_pending.val = None
  out
}

///|
/// Clear the per-page last-completed reasoning value (called at the start of a
/// retry loop so an early failure never leaks a previous page's value).
pub fn ReasoningTracker::clear_last_completed(self : ReasoningTracker) -> Unit {
  self.last_completed.val = None
}

///|
/// Record one completed provider response attempt (not a cache hit).
/// `reasoning_truncated_attempts` counts `length`-finish responses whose
/// reported reasoning tokens consume at least half of `output_tokens`.
pub fn ReasoningTracker::record_completed(
  self : ReasoningTracker,
  reasoning : Int32?,
  output_tokens : Int32,
  finish : @spi.FinishReason,
) -> Unit {
  self.last_completed.val = reasoning
  match reasoning {
    Some(rt) if rt >= 0 => {
      self.attempts_with_reasoning = self.attempts_with_reasoning + 1
      self.total_reasoning_tokens = self.total_reasoning_tokens + rt.to_int64()
      if finish is @spi.FinishReason::Length &&
        output_tokens > 0 &&
        rt.to_int64() * 2L >= output_tokens.to_int64() {
        self.reasoning_truncated_attempts = self.reasoning_truncated_attempts +
          1
      }
    }
    _ => ()
  }
}

///|
/// Consume the last completed attempt's `reasoning_tokens` (`None` if none or
/// already consumed). Used by adaptive page generation to distinguish
/// reasoning-budget exhaustion from visible-body insufficiency.
pub fn ReasoningTracker::take_last_completed(self : ReasoningTracker) -> Int32? {
  let out = self.last_completed.val
  self.last_completed.val = None
  out
}

///|
pub fn ReasoningTracker::attempts_with_reasoning(
  self : ReasoningTracker,
) -> Int32 {
  self.attempts_with_reasoning
}

///|
pub fn ReasoningTracker::total_reasoning_tokens(
  self : ReasoningTracker,
) -> Int64 {
  self.total_reasoning_tokens
}

///|
pub fn ReasoningTracker::reasoning_truncated_attempts(
  self : ReasoningTracker,
) -> Int32 {
  self.reasoning_truncated_attempts
}

///|
/// Build the additive non-hash report summary when at least one provider
/// attempt reported `reasoning_tokens`; otherwise `None` so default offline
/// report bytes stay unchanged.
fn[G, M, E, P] reasoning_diagnostics_of(
  services : Services[G, M, E, P],
) -> @reporting.ReasoningDiagnosticsSummary? {
  match services.reasoning_tracker {
    Some(t) =>
      if t.attempts_with_reasoning() > 0 {
        match
          @reporting.ReasoningDiagnosticsSummary::make(
            t.attempts_with_reasoning(),
            t.total_reasoning_tokens(),
            t.reasoning_truncated_attempts(),
          ) {
          Ok(summary) => Some(summary)
          Err(_) => None
        }
      } else {
        None
      }
    None => None
  }
}
