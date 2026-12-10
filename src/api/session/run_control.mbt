// RunControl: per-run cancellation token + progress sink (architecture §5.4).
//
// The Session holds the long-lived providers; the progress sink and the
// cancellation token are per-run and arrive through RunControl, so a caller can
// observe events and cancel one run without tearing down the Session. This
// deliberately does not expose the experimental async runtime type.

///|
/// A per-run control bundle: where progress events go and the token that can
/// cancel the run. Fields are `pub(all)` so callers (cli / eval) can build and
/// read them directly; trait bounds live on the facade methods that consume it.
pub(all) struct RunControl[P, C] {
  progress : P
  cancel : C
}

///|
pub fn[P, C] RunControl::make(progress : P, cancel : C) -> RunControl[P, C] {
  RunControl::{ progress, cancel, }
}

///|
pub fn[P, C] RunControl::progress(self : RunControl[P, C]) -> P {
  self.progress
}

///|
pub fn[P, C] RunControl::cancel(self : RunControl[P, C]) -> C {
  self.cancel
}
