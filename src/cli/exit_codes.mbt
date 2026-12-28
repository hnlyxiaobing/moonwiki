///|
pub enum CliOutcome {
  Ok
  ArgError(String)
  ScopeContracted
  BudgetPartial
  ValidationIssues
  SessionFailed(@session.SessionError)
  Internal(String)
}

///|
pub fn exit_code_of(o : CliOutcome) -> Int32 {
  match o {
    Ok => 0
    ArgError(_) => 2
    ScopeContracted => 4
    BudgetPartial => 5
    ValidationIssues => 6
    SessionFailed(e) => exit_code_of_session_error(e)
    Internal(_) => 8
  }
}

///|
pub fn exit_code_of_session_error(e : @session.SessionError) -> Int32 {
  match e {
    @session.SessionError::Closed(_) => 8
    @session.SessionError::InvalidInput(_) => 2
    @session.SessionError::UseCase(u) => exit_code_of_usecase(u)
  }
}

///|
fn exit_code_of_usecase(u : @session.UseCaseError) -> Int32 {
  match u {
    @session.UseCaseError::InvalidInput(_) => 2
    @session.UseCaseError::Model(_) => 2
    @session.UseCaseError::BudgetExhausted(_) => 5
    @session.UseCaseError::ValidationFailed(_) => 6
    @session.UseCaseError::Document(_) => 6
    @session.UseCaseError::Inventory(_) =>
      if @session.usecase_error_is_repo_limit(u) {
        4
      } else {
        3
      }
    @session.UseCaseError::Spi(s) => exit_code_of_spi(s)
    @session.UseCaseError::Cancelled => 8
    @session.UseCaseError::Plan(_) => 8
    @session.UseCaseError::Runner(_) => 8
    @session.UseCaseError::Graph(_) => 8
    @session.UseCaseError::Retrieval(_) => 8
    @session.UseCaseError::Context(_) => 8
    @session.UseCaseError::Change(_) => 8
    @session.UseCaseError::Reporting(_) => 8
  }
}

///|
fn exit_code_of_spi(s : @spi.SpiError) -> Int32 {
  match s {
    @spi.SpiError::Provider(_) => 7
    @spi.SpiError::ScriptExhausted(_) => 7
    @spi.SpiError::ReplayMiss(_) => 7
    @spi.SpiError::ReplayConsumed(_) => 7
    @spi.SpiError::DimensionMismatch(_) => 7
    @spi.SpiError::InvalidSource(_) => 3
    @spi.SpiError::PathNotFound(_) => 3
    @spi.SpiError::SnapshotNotFound(_) => 3
    @spi.SpiError::InvalidArgument(_) => 2
    @spi.SpiError::InvalidPolicy(_) => 2
    @spi.SpiError::EmptyBatch => 2
    @spi.SpiError::Cancelled => 8
    @spi.SpiError::Sink(_) => 8
  }
}

///|
fn warning_is_budget(w : String) -> Bool {
  w.has_prefix("budget exhausted")
}

///|
pub fn classify_generate_outcome(
  partial : Bool,
  warnings : Array[String],
  plan_total : Int32,
  plan_included : Int32,
  allow_partial : Bool,
) -> CliOutcome {
  classify_generate_outcome_with_policy(
    partial, warnings, plan_total, plan_included, allow_partial, false, false,
  )
}

///|
pub fn classify_generate_outcome_with_policy(
  partial : Bool,
  warnings : Array[String],
  plan_total : Int32,
  plan_included : Int32,
  allow_partial : Bool,
  auto_page_cap : Bool,
  dry_run : Bool,
) -> CliOutcome {
  if dry_run {
    return Ok
  }
  if !partial {
    return Ok
  }
  for w in warnings {
    if warning_is_budget(w) {
      return BudgetPartial
    }
  }
  if plan_included < plan_total && !allow_partial && !auto_page_cap {
    return ScopeContracted
  }
  Ok
}

///|
/// Only an otherwise-Ok update whose every page failed and left no preserved
/// or manual-preserved page is an all-model-failure (exit 7). Budget partials
/// stay exit 5, and preserved pages mean the run is not a total failure.
pub fn update_needs_all_failed_provider(
  outcome : CliOutcome,
  dry_run : Bool,
  failed : Int32,
  regenerated_success : Int32,
  preserved : Int32,
  manual_preserved : Int32,
) -> Bool {
  if dry_run {
    return false
  }
  match outcome {
    Ok =>
      failed > 0 &&
      regenerated_success == 0 &&
      preserved == 0 &&
      manual_preserved == 0
    _ => false
  }
}

///|
pub fn classify_validate_outcome(is_ok : Bool) -> CliOutcome {
  if is_ok {
    Ok
  } else {
    ValidationIssues
  }
}
