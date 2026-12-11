///|
/// Structured errors produced by the runner layer.
///
/// All variants carry a stable string message. The scheduler and publish
/// transaction wrap lower-level `SpiError` / core errors into this type so
/// callers never have to juggle multiple error enums; the original error
/// type is preserved by `inner` as an opaque label for diagnostics.
#derive(Eq, Debug)
pub(all) enum RunnerError {
  /// Budget ledger rejected a reserve because the run's budget cap
  /// (`max_tokens` or `max_cost_cents`) would be exceeded.
  BudgetExceeded(String)
  /// A reserve / settle / cancel call references a reserve handle that
  /// the ledger has already settled or cancelled.
  ReserveNotFound(String)
  /// The cancellation token fired before the operation could complete.
  Cancelled(String)
  /// A DAG build or traversal hit a cycle or an unknown dependency.
  DAGError(String)
  /// Scheduler rejected a transition because another step must finish
  /// first, or the run has already moved past this stage.
  SchedulerError(String)
  /// A publish-phase invariant was broken (artifacts missing, manifest
  /// hash mismatch, state written before artifacts, ...).
  PublishError(String)
  /// The SPI boundary returned an error; the message is the underlying
  /// `SpiError` text so diagnostics stay human-readable.
  Spi(String)
  /// A bug / contract violation inside the runner (should never surface
  /// from legitimate usage; used for assertions whose violation must
  /// stop the run).
  Internal(String)
  /// A policy value (currently `RetryPolicy`) failed validation, e.g.
  /// `max_attempts < 1` or `base_delay_ms > max_delay_ms`.
  InvalidPolicy(String)
}

///|
/// Short stable label that classifies the variant without pulling in the
/// message string. Useful for logs and structured diagnostics.
pub fn RunnerError::kind(self : RunnerError) -> String {
  match self {
    BudgetExceeded(_) => "BudgetExceeded"
    ReserveNotFound(_) => "ReserveNotFound"
    Cancelled(_) => "Cancelled"
    DAGError(_) => "DAGError"
    SchedulerError(_) => "SchedulerError"
    PublishError(_) => "PublishError"
    Spi(_) => "Spi"
    Internal(_) => "Internal"
    InvalidPolicy(_) => "InvalidPolicy"
  }
}

///|
/// The payload string. Never empty on construction.
pub fn RunnerError::message(self : RunnerError) -> String {
  match self {
    BudgetExceeded(m) => m
    ReserveNotFound(m) => m
    Cancelled(m) => m
    DAGError(m) => m
    SchedulerError(m) => m
    PublishError(m) => m
    Spi(m) => m
    Internal(m) => m
    InvalidPolicy(m) => m
  }
}

///|
/// Convert an `api:spi::SpiError` into a runner error (keeps the original
/// SPI kind label).
pub fn RunnerError::from_spi(e : @spi.SpiError) -> RunnerError {
  Spi(e.message())
}
