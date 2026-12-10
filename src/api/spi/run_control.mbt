///|
/// RunControl: progress events, the `ProgressSink` and `CancellationToken`
/// extension boundaries (architecture §4.3 / §5.5 / §8.1).
///
/// This package never reads the clock: any timestamp on a `RunEvent` is
/// injected by the caller (`None` when not provided). Key progress events whose
/// sink write fails must surface as `Err` so the caller can abort rather than
/// silently dropping usage / budget / terminal events.

// ---------------------------------------------------------------------------
// RunEvent
// ---------------------------------------------------------------------------

///|
/// Structured payload of a `RunEvent`. Known variants cover the common cases;
/// an unknown `kind` is preserved verbatim (with any payload) so consumers can
/// ignore what they do not understand instead of crashing (forward compatible).
#derive(Debug)
pub(all) enum RunEventPayload {
  Text(String)
  Stage(String)
  Usage(Usage)
  Metric(String, Double)
  Error(String)
}

///|
/// A monotonic progress event. `kind` is a stable string identifier, `run_id`
/// scopes it to a run, `sequence` is monotonic within the run, and `payload`
/// is structured. `timestamp_ns` is injected by the caller (`None` if absent);
/// this package never generates it.
#derive(Debug)
pub struct RunEvent {
  kind : String
  run_id : String
  sequence : Int32
  payload : RunEventPayload
  timestamp_ns : Int64?
}

///|
pub fn RunEvent::make(
  kind : String,
  run_id : String,
  sequence : Int32,
  payload : RunEventPayload,
  timestamp_ns : Int64?,
) -> Result[RunEvent, SpiError] {
  if kind.length() == 0 {
    return Err(InvalidArgument("event kind is empty"))
  }
  if run_id.length() == 0 {
    return Err(InvalidArgument("event run_id is empty"))
  }
  if sequence < 0 {
    return Err(InvalidArgument("event sequence must be >= 0"))
  }
  Ok(RunEvent::{ kind, run_id, sequence, payload, timestamp_ns, })
}

///|
pub fn RunEvent::kind(self : RunEvent) -> String {
  self.kind
}

///|
pub fn RunEvent::run_id(self : RunEvent) -> String {
  self.run_id
}

///|
pub fn RunEvent::sequence(self : RunEvent) -> Int32 {
  self.sequence
}

///|
pub fn RunEvent::payload(self : RunEvent) -> RunEventPayload {
  self.payload
}

///|
pub fn RunEvent::timestamp_ns(self : RunEvent) -> Int64? {
  self.timestamp_ns
}

// ---------------------------------------------------------------------------
// ProgressSink / CancellationToken
// ---------------------------------------------------------------------------

///|
/// The progress sink boundary. `emit` returns `Result` so a failed write of a
/// key event (usage, budget, page terminal, validation, error, run/stage
/// terminal) is observable to the caller; it must not be silently dropped.
///
/// Declared `pub(open)` (api:spi@v2) so downstream `cli` / `platform` adapters
/// can implement it: a plain `pub trait` is readonly and rejects cross-package
/// `impl` with `[4145]`. The method set and semantics are unchanged.
pub(open) trait ProgressSink {
  fn emit(Self, event : RunEvent) -> Result[Unit, SpiError]
}

///|
/// A registration handle returned by `CancellationToken::on_cancel`. `dispose`
/// unregisters the callback and is idempotent (a second dispose is a no-op).
/// Implemented as a concrete holder (trait objects are not first-class types on
/// this toolchain); each token builds one with `CancelRegistration::make`.
pub struct CancelRegistration {
  dispose_fn : (Unit) -> Unit
}

///|
pub fn CancelRegistration::make(
  dispose_fn : (Unit) -> Unit,
) -> CancelRegistration {
  CancelRegistration::{ dispose_fn, }
}

///|
/// Unregister the callback. Idempotent: calling it more than once is a no-op.
pub fn CancelRegistration::dispose(self : CancelRegistration) -> Unit {
  (self.dispose_fn)(())
}

///|
/// The cancellation boundary. `cancel` is idempotent (a second call does not
/// re-fire callbacks); `is_cancelled` reflects the current state; `on_cancel`
/// registers a callback that fires once on cancellation and returns a handle
/// that can `dispose` to unregister.
///
/// Declared `pub(open)` (api:spi@v2) so downstream `platform/**` adapters can
/// implement it: a plain `pub trait` is readonly and rejects cross-package
/// `impl` with `[4145]`. The method set and semantics are unchanged.
pub(open) trait CancellationToken {
  fn is_cancelled(Self) -> Bool
  fn on_cancel(Self, callback : (Unit) -> Unit) -> CancelRegistration
  fn cancel(Self) -> Unit
}
