///|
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
