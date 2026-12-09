///|
/// Offline test doubles for the run-control boundaries (`CancellationToken`
/// and `ProgressSink`, architecture §4.3 / §5.5 / §8.1). No clock, no network.
///
/// `FakeCancellationToken` is manually cancelled (`cancel`) and verifies the
/// contract: cancellation is idempotent, disposed callbacks never fire, and
/// `dispose` itself is idempotent. `RecordingProgressSink` records every event
/// and can be configured to fail a specific emit so callers can assert that a
/// failed sink write propagates as `Err(Sink(...))` instead of being dropped.

// ---------------------------------------------------------------------------
// FakeCancellationToken
// ---------------------------------------------------------------------------

///|
/// A manually-controlled `CancellationToken` for offline tests.
pub struct FakeCancellationToken {
  cancelled : Array[Bool]
  callbacks : Array[(Unit) -> Unit]
  active : Array[Bool]
}

///|
/// Build a token that is not yet cancelled.
pub fn FakeCancellationToken::make() -> FakeCancellationToken {
  FakeCancellationToken::{ cancelled: [false], callbacks: [], active: [], }
}

///|
/// Number of callbacks currently registered (test observability).
pub fn FakeCancellationToken::registered_count(
  self : FakeCancellationToken,
) -> Int32 {
  self.callbacks.length()
}

///|
pub fn FakeCancellationToken::is_cancelled(
  self : FakeCancellationToken,
) -> Bool {
  self.cancelled[0]
}

///|
pub impl CancellationToken for FakeCancellationToken with fn is_cancelled(
  self : FakeCancellationToken,
) -> Bool {
  FakeCancellationToken::is_cancelled(self)
}

///|
pub fn FakeCancellationToken::cancel(self : FakeCancellationToken) -> Unit {
  // Idempotent: a second cancel does not re-fire callbacks.
  if self.cancelled[0] {
    return
  }
  self.cancelled[0] = true
  let mut i = 0
  while i < self.callbacks.length() {
    if self.active[i] {
      self.callbacks[i](())
    }
    i = i + 1
  }
}

///|
pub impl CancellationToken for FakeCancellationToken with fn cancel(
  self : FakeCancellationToken,
) -> Unit {
  FakeCancellationToken::cancel(self)
}

///|
pub fn FakeCancellationToken::on_cancel(
  self : FakeCancellationToken,
  callback : (Unit) -> Unit,
) -> CancelRegistration {
  let idx = self.callbacks.length()
  self.callbacks.push(callback)
  self.active.push(true)
  let active_ref = self.active
  let disposed : Array[Bool] = [false]
  let dispose_fn = fn(_ : Unit) {
    // Idempotent: a second dispose is a no-op.
    if disposed[0] {
      return
    }
    disposed[0] = true
    if idx < active_ref.length() {
      active_ref[idx] = false
    }
  }
  CancelRegistration::make(dispose_fn)
}

///|
pub impl CancellationToken for FakeCancellationToken with fn on_cancel(
  self : FakeCancellationToken,
  callback : (Unit) -> Unit,
) -> CancelRegistration {
  FakeCancellationToken::on_cancel(self, callback)
}

// ---------------------------------------------------------------------------
// RecordingProgressSink
// ---------------------------------------------------------------------------

///|
/// A `ProgressSink` that records every event it receives.
pub struct RecordingProgressSink {
  events : Array[RunEvent]
  fail_at : Array[Int32]
}

///|
/// Build a sink that never fails.
pub fn RecordingProgressSink::make() -> RecordingProgressSink {
  RecordingProgressSink::{ events: [], fail_at: [-1], }
}

///|
/// Build a sink whose `at`-th emit (0-based) returns `Err(Sink(...))`. The
/// failing event is still recorded so tests can observe ordering; earlier and
/// later emits succeed. Use `at = -1` to never fail (same as `make`).
pub fn RecordingProgressSink::with_failure(at : Int32) -> RecordingProgressSink {
  RecordingProgressSink::{ events: [], fail_at: [at], }
}

///|
/// Number of events recorded so far.
pub fn RecordingProgressSink::event_count(
  self : RecordingProgressSink,
) -> Int32 {
  self.events.length()
}

///|
/// Read-only view over the recorded events, in emit order.
pub fn RecordingProgressSink::events(
  self : RecordingProgressSink,
) -> ArrayView[RunEvent] {
  self.events.clamped_view()
}

///|
/// The recorded event at index `i`, or `None` if out of range.
pub fn RecordingProgressSink::event_at(
  self : RecordingProgressSink,
  i : Int32,
) -> RunEvent? {
  if i < 0 || i >= self.events.length() {
    None
  } else {
    Some(self.events[i])
  }
}

///|
pub fn RecordingProgressSink::emit(
  self : RecordingProgressSink,
  event : RunEvent,
) -> Result[Unit, SpiError] {
  let idx = self.events.length()
  self.events.push(event)
  if self.fail_at[0] >= 0 && idx == self.fail_at[0] {
    return Err(Sink("injected sink failure at index " + idx.to_string()))
  }
  Ok(())
}

///|
pub impl ProgressSink for RecordingProgressSink with fn emit(
  self : RecordingProgressSink,
  event : RunEvent,
) -> Result[Unit, SpiError] {
  RecordingProgressSink::emit(self, event)
}
