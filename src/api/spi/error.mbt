///|
/// The single error type for every SPI operation. All expected failures of
/// GitAccess / ModelProvider / EmbeddingProvider / ProgressSink are reported as
/// `Result[T, SpiError]`; nothing in this package aborts or panics on a
/// cancel, a replay miss, an over-limit read or a sink write failure.
///
/// `pub(all)` so platform adapters and the api assembly root can construct and
/// match variants; the variants carry no secrets.
#derive(Eq, Debug)
pub(all) enum SpiError {
  /// The operation was cancelled via the supplied CancellationToken.
  Cancelled
  /// A Source was invalid (empty, userinfo in URL, bad subdir, ...).
  InvalidSource(String)
  /// An InventoryPolicy was invalid (negative limit, ...).
  InvalidPolicy(String)
  /// A generic argument was invalid (negative byte limit, empty id, ...).
  InvalidArgument(String)
  /// The requested path is not present in the snapshot.
  PathNotFound(String)
  /// The snapshot handle is unknown to the provider.
  SnapshotNotFound(String)
  /// A provider-side failure that is none of the above.
  Provider(String)
  /// Replay had no entry matching the request.
  ReplayMiss(String)
  /// A replay entry was already consumed (repeated play).
  ReplayConsumed(String)
  /// A recording script had no further response to return.
  ScriptExhausted(String)
  /// Embedding vectors had inconsistent dimensions.
  DimensionMismatch(String)
  /// An embedding batch was empty.
  EmptyBatch
  /// A ProgressSink failed to persist an event.
  Sink(String)
}

///|
/// A stable, human-readable diagnostic for the error. Never contains secrets.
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
