///|
pub(all) enum UseCaseError {
  InvalidInput(String)
  Spi(@spi.SpiError)
  Runner(@runner.RunnerError)
  Inventory(@inventory.InventoryError)
  Graph(@graph.GraphError)
  Plan(String)
  Retrieval(@retrieval.RetrievalError)
  Context(@context.ContextError)
  Document(@document.DocumentError)
  Change(@change.ChangeError)
  Reporting(@reporting.ReportingError)
  Model(@model.ModelError)
  Cancelled
  BudgetExhausted(String)
  ValidationFailed(String)
}

///|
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

///|
fn reject_plan_path_conflict(
  plan_result : @plan.PlanResult,
) -> Result[Unit, UseCaseError] {
  match @plan.plan_page_path_conflict(plan_result) {
    None => Ok(())
    Some((path, ids)) =>
      Err(
        InvalidInput(
          "planned page paths conflict after slug normalization: " +
          path +
          " (pages: " +
          ids.join(", ") +
          ")",
        ),
      )
  }
}
