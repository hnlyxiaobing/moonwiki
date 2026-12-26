///|
#derive(Eq, Debug)
pub(all) enum SpiError {
  Cancelled
  InvalidSource(String)
  InvalidPolicy(String)
  InvalidArgument(String)
  PathNotFound(String)
  SnapshotNotFound(String)
  Provider(String)
  ReplayMiss(String)
  ReplayConsumed(String)
  ScriptExhausted(String)
  DimensionMismatch(String)
  EmptyBatch
  Sink(String)
}

///|
pub fn SpiError::message(self : SpiError) -> String {
  match self {
    Cancelled => "cancelled"
    InvalidSource(m) => "invalid source: " + m
    InvalidPolicy(m) => "invalid policy: " + m
    InvalidArgument(m) => "invalid argument: " + m
    PathNotFound(p) => "path not found: " + p
    SnapshotNotFound(h) => "snapshot not found: " + h
    Provider(m) => "provider error: " + m
    ReplayMiss(k) => "replay miss: " + k
    ReplayConsumed(k) => "replay already consumed: " + k
    ScriptExhausted(m) => "script exhausted: " + m
    DimensionMismatch(m) => "dimension mismatch: " + m
    EmptyBatch => "empty embedding batch"
    Sink(m) => "progress sink error: " + m
  }
}
