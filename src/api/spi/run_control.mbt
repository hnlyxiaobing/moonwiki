///|
#derive(Debug)
pub(all) enum RunEventPayload {
  Text(String)
  Stage(String)
  Usage(Usage)
  Metric(String, Double)
  Error(String)
}

///|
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

///|
pub(open) trait ProgressSink {
  fn emit(Self, event : RunEvent) -> Result[Unit, SpiError]
}

///|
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
pub fn CancelRegistration::dispose(self : CancelRegistration) -> Unit {
  (self.dispose_fn)(())
}

///|
pub(open) trait CancellationToken {
  fn is_cancelled(Self) -> Bool
  fn on_cancel(Self, callback : (Unit) -> Unit) -> CancelRegistration
  fn cancel(Self) -> Unit
}
