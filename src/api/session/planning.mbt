///|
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
pub fn with_structure_coverage(
  options : GenerateOptions,
  spec : String,
) -> Result[GenerateOptions, SessionError] {
  match @plan.parse_structure_coverage(spec) {
    Some(mode) => Ok({ ..options, structure_coverage: mode, })
    None =>
      Err(
        InvalidInput(
          "invalid --structure-coverage value: " +
          spec +
          " (expected legacy or complete)",
        ),
      )
  }
}

///|
pub fn with_previous_editorial_plan(
  options : GenerateOptions,
  plan : @plan.EditorialPlan,
) -> GenerateOptions {
  { ..options, previous_editorial_plan: Some(plan), }
}

///|
pub fn parse_editorial_plan_json(
  text : String,
) -> Result[@plan.EditorialPlan, String] {
  @plan.editorial_plan_from_json(text)
}

///|
pub fn editorial_plan_to_json(plan : @plan.EditorialPlan) -> String {
  plan.to_json()
}

///|
pub fn generate_editorial_plan_json(report : GenerateReport) -> String? {
  match report.editorial_plan {
    Some(plan) => Some(plan.to_json())
    None => None
  }
}

///|
pub fn update_editorial_plan_json(report : UpdateReport) -> String? {
  match report.editorial_plan {
    Some(plan) => Some(plan.to_json())
    None => None
  }
}

///|
pub fn incremental_update_editorial_plan_json(
  report : IncrementalUpdateReport,
) -> String? {
  match report.editorial_plan {
    Some(plan) => Some(plan.to_json())
    None => None
  }
}
