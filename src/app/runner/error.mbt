///|
#derive(Eq, Debug)
pub(all) enum RunnerError {
  BudgetExceeded(String)
  ReserveNotFound(String)
  Cancelled(String)
  DAGError(String)
  SchedulerError(String)
  PublishError(String)
  Spi(String)
  Internal(String)
  InvalidPolicy(String)
}

///|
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
pub fn RunnerError::from_spi(e : @spi.SpiError) -> RunnerError {
  Spi(e.message())
}
