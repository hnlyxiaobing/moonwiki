// eval: offline evaluation harness (M1 skeleton).
//
// Drives an api:session@v1 Session with injected Recording / Replay providers
// over a fixed offline fixture and produces a machine-parseable report. No
// real model, no network, no clock: every provider is an api:spi fake.

///|
/// Machine-parseable outcome of an offline eval run.
pub(all) struct EvalReport {
  passed : Bool
  page_count : Int32
}

///|
pub fn EvalReport::make(passed : Bool, page_count : Int32) -> EvalReport {
  EvalReport::{ passed, page_count, }
}
