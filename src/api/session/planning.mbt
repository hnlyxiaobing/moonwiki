// ADR-023: session-boundary helpers for the editorial planner. The CLI must
// not import core:plan; these additive functions re-expose the pure planning
// vocabulary and the `.moonwiki/plan.json` serializer/parser through api:session.

///|
/// Set the planning mode from its CLI spelling (`deterministic` | `llm`).
pub fn with_planning(
  options : GenerateOptions,
  spec : String,
) -> Result[GenerateOptions, SessionError] {
  match @plan.parse_planning_mode(spec) {
    Some(mode) => Ok({ ..options, planning: mode, })
    None =>
      Err(
        InvalidInput(
          "invalid --planning value: " +
          spec +
          " (expected deterministic or llm)",
        ),
      )
  }
}

///|
/// Set the generator mode from its CLI spelling (`llm` | `hybrid` |
/// `deterministic`). Default remains `llm` for every existing caller.
pub fn with_generator(
  options : GenerateOptions,
  spec : String,
) -> Result[GenerateOptions, SessionError] {
  match @document.parse_generator_mode(spec) {
    Some(mode) => Ok({ ..options, generator: mode, })
    None =>
      Err(
        InvalidInput(
          "invalid --generator value: " +
          spec +
          " (expected llm, hybrid or deterministic)",
        ),
      )
  }
}

///|
/// Attach a previously persisted editorial plan for reuse when its structure
/// key/model/prompt identity still matches the current candidate set.
pub fn with_previous_editorial_plan(
  options : GenerateOptions,
  plan : @plan.EditorialPlan,
) -> GenerateOptions {
  { ..options, previous_editorial_plan: Some(plan), }
}

///|
/// Parse `.moonwiki/plan.json` strictly. `Err` carries a stable reason token;
/// the caller ignores the file and lets the planner re-plan.
pub fn parse_editorial_plan_json(
  text : String,
) -> Result[@plan.EditorialPlan, String] {
  @plan.editorial_plan_from_json(text)
}

///|
/// Canonical `.moonwiki/plan.json` text for an accepted editorial plan.
pub fn editorial_plan_to_json(plan : @plan.EditorialPlan) -> String {
  plan.to_json()
}

///|
/// `.moonwiki/plan.json` text for a generate report, or `None` when no
/// editorial plan was accepted/reused.
pub fn generate_editorial_plan_json(report : GenerateReport) -> String? {
  match report.editorial_plan {
    Some(plan) => Some(plan.to_json())
    None => None
  }
}

///|
/// `.moonwiki/plan.json` text for an update report, or `None`.
pub fn update_editorial_plan_json(report : UpdateReport) -> String? {
  match report.editorial_plan {
    Some(plan) => Some(plan.to_json())
    None => None
  }
}

///|
/// `.moonwiki/plan.json` text for an incremental update report, or `None`.
pub fn incremental_update_editorial_plan_json(
  report : IncrementalUpdateReport,
) -> String? {
  match report.editorial_plan {
    Some(plan) => Some(plan.to_json())
    None => None
  }
}
