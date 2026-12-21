// Exit-code mapping: the ONLY place domain errors are translated to process
// exit codes (architecture §5.5 red line; product-spec §6.4).
//
// The mapping is pure and fully unit-tested: every code in {0,2,3,4,5,6,7,8}
// has a fixture (code 6 is reached via UseCaseError::ValidationFailed through
// SessionFailed). Report-derived outcomes (scope contraction, partial budget)
// are classified from primitive report fields so the classifier stays
// core-import-free and testable without constructing core value objects.

///|
/// Classified outcome of one CLI invocation, before exit-code translation.
pub enum CliOutcome {
  /// Command succeeded (exit 0).
  Ok
  /// Argument / usage / config error (exit 2).
  ArgError(String)
  /// Scope contracted / repo limit hit without --allow-partial (exit 4).
  ScopeContracted
  /// Budget cap reached with partial output preserved (exit 5).
  BudgetPartial
  /// Validation found issues in the generated wiki (exit 6).
  ValidationIssues
  /// The Session facade returned an error; mapped by `exit_code_of_session_error`.
  SessionFailed(@session.SessionError)
  /// An entry-layer (cli-owned) failure, e.g. an artifact could not be written.
  /// This is an internal error (exit 8), never a domain condition.
  Internal(String)
}

///|
/// Translate a classified outcome to the process exit code. This table is the
/// single source of truth for exit codes; nothing outside this file maps a
/// domain condition to a number.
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
/// Map a Session facade error to an exit code (product-spec §6.4).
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
/// Classify a generate/update report's primitive fields into an outcome. Pure:
/// takes only primitives so it is testable without constructing core types.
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
/// ADR-022 outcome classifier:
/// * `--dry-run` is a preview: planning contraction never turns it into a
///   failure; argument/config errors are rejected earlier;
/// * `auto_page_cap` marks a contraction caused by the automatic page cap
///   (no explicit `--max-pages`/`project.max_pages` value): it publishes the
///   planned subset with warnings and exits 0; an explicit cap still requires
///   `--allow-partial` (exit 4);
/// * budget exhaustion still maps to exit 5 with partial output preserved.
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
/// Classify a validate report into an outcome. Pure: takes only the boolean
/// `is_ok` field so the classifier stays core-import-free and testable without
/// constructing core value objects (exit 6 when validation found issues).
pub fn classify_validate_outcome(is_ok : Bool) -> CliOutcome {
  if is_ok {
    Ok
  } else {
    ValidationIssues
  }
}
