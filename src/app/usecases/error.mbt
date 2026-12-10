// Unified use-case error type for app:usecases@v1.
//
// Every public use-case function returns `Result[T, UseCaseError]`. Upstream
// errors from the frozen core / runner / spi contracts are wrapped (not
// re-exported) so api/session, cli and eval consume a single error surface.
// Cancellation and budget exhaustion are first-class variants because the
// pipeline must release reserved budget on both paths (architecture §8.1).

///|
/// Stable error kind label. Used by cli to map domain errors to exit codes
/// (the mapping lives only in cli, per architecture §4.1).
pub(all) enum UseCaseError {
  /// Caller-supplied input failed validation (empty source, bad policy, ...).
  InvalidInput(String)
  /// An injected SPI operation failed (git / model / embedding / sink).
  Spi(@spi.SpiError)
  /// The runner (budget / DAG / scheduler / publish) reported a failure.
  Runner(@runner.RunnerError)
  /// core:inventory rejected the manifest build.
  Inventory(@inventory.InventoryError)
  /// core:graph rejected the graph input.
  Graph(@graph.GraphError)
  /// core:plan produced an unusable plan (degraded to a message).
  Plan(String)
  /// core:retrieval failed to chunk or build the index.
  Retrieval(@retrieval.RetrievalError)
  /// core:context failed to build or select evidence.
  Context(@context.ContextError)
  /// core:document failed to parse or validate a page.
  Document(@document.DocumentError)
  /// core:change failed to compare snapshots or compute invalidations.
  Change(@change.ChangeError)
  /// core:reporting failed to assemble a report.
  Reporting(@reporting.ReportingError)
  /// core:model rejected a value object.
  Model(@model.ModelError)
  /// The run-level cancellation token fired before the use case finished.
  Cancelled
  /// A budget reservation could not be satisfied (hard cap reached).
  BudgetExhausted(String)
  /// A use case finished with blocking validation issues (non-fatal channel).
  ValidationFailed(String)
}

///|
/// Human-readable message for diagnostics / logs. Never contains secrets.
pub fn UseCaseError::message(self : UseCaseError) -> String {
  match self {
    InvalidInput(s) => "invalid input: " + s
    Spi(e) => "spi: " + e.message()
    Runner(e) => "runner: " + e.message()
    Inventory(e) => "inventory: " + e.message()
    Graph(e) => "graph: " + e.message()
    Plan(s) => "plan: " + s
    Retrieval(e) => "retrieval: " + e.message()
    Context(e) => "context: " + e.message()
    Document(e) => "document: " + e.message()
    Change(e) => "change: " + e.message()
    Reporting(e) => "reporting: " + e.message()
    Model(e) => "model: " + e.message()
    Cancelled => "cancelled"
    BudgetExhausted(s) => "budget exhausted: " + s
    ValidationFailed(s) => "validation failed: " + s
  }
}

///|
/// Stable machine-readable kind for exit-code mapping in cli.
pub fn UseCaseError::kind(self : UseCaseError) -> String {
  match self {
    InvalidInput(_) => "InvalidInput"
    Spi(_) => "Spi"
    Runner(_) => "Runner"
    Inventory(_) => "Inventory"
    Graph(_) => "Graph"
    Plan(_) => "Plan"
    Retrieval(_) => "Retrieval"
    Context(_) => "Context"
    Document(_) => "Document"
    Change(_) => "Change"
    Reporting(_) => "Reporting"
    Model(_) => "Model"
    Cancelled => "Cancelled"
    BudgetExhausted(_) => "BudgetExhausted"
    ValidationFailed(_) => "ValidationFailed"
  }
}

// --- Conversion helpers (keep Result-returning callers free of try!) -------

///|
pub fn from_spi(e : @spi.SpiError) -> UseCaseError {
  match e {
    @spi.SpiError::Cancelled => Cancelled
    other => Spi(other)
  }
}

///|
pub fn from_runner(e : @runner.RunnerError) -> UseCaseError {
  match e {
    @runner.RunnerError::Cancelled(_) => Cancelled
    @runner.RunnerError::BudgetExceeded(s) => BudgetExhausted(s)
    @runner.RunnerError::Spi(s) => Spi(@spi.SpiError::Provider(s))
    other => Runner(other)
  }
}

///|
pub fn from_model(e : @model.ModelError) -> UseCaseError {
  Model(e)
}

///|
pub fn from_inventory(e : @inventory.InventoryError) -> UseCaseError {
  match e {
    @inventory.InventoryError::Model(m) => Model(m)
    other => Inventory(other)
  }
}

///|
pub fn from_graph(e : @graph.GraphError) -> UseCaseError {
  Graph(e)
}

///|
pub fn from_retrieval(e : @retrieval.RetrievalError) -> UseCaseError {
  Retrieval(e)
}

///|
pub fn from_context(e : @context.ContextError) -> UseCaseError {
  Context(e)
}

///|
pub fn from_document(e : @document.DocumentError) -> UseCaseError {
  Document(e)
}

///|
pub fn from_change(e : @change.ChangeError) -> UseCaseError {
  Change(e)
}

///|
pub fn from_reporting(e : @reporting.ReportingError) -> UseCaseError {
  Reporting(e)
}
