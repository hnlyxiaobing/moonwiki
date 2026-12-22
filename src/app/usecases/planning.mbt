// ADR-023 planning orchestration shared by generate / update / incremental
// update. It is the only place that calls the editorial planner model; every
// structural decision, validation and expansion stays in core:plan.

///|
/// Result of the planning phase for one use-case run.
priv struct PlanningOutcome {
  plan_result : @plan.PlanResult
  editorial_plan : @plan.EditorialPlan?
  summary : @reporting.EditorialPlanningSummary?
  input_tokens : Int64
  output_tokens : Int64
}

///|
/// Emit one deterministic `plan.decision` progress event (editorial mode only).
fn[P : @spi.ProgressSink] emit_planning_decision(
  progress : P,
  run_id : String,
  seq : Array[Int32],
  outcome : String,
  candidate_count : Int32,
  prompt_count : Int32,
  selected : Int32,
  merged : Int32,
  omitted : Int32,
  rejected : Int32,
) -> Unit {
  emit_progress(
    progress,
    run_event(
      "plan.decision",
      run_id,
      seq[0],
      "outcome=" +
      outcome +
      " candidates=" +
      candidate_count.to_string() +
      " prompted=" +
      prompt_count.to_string() +
      " selected=" +
      selected.to_string() +
      " merged=" +
      merged.to_string() +
      " omitted=" +
      omitted.to_string() +
      " rejected=" +
      rejected.to_string(),
    ),
  )
  seq[0] = seq[0] + 1
}

///|
/// Count decisions of one editorial plan relative to the full candidate set.
fn plan_counts_of(
  plan : @plan.EditorialPlan,
  candidate_count : Int32,
) -> (Int32, Int32, Int32) {
  let mut selected = 0
  let mut merged = 0
  for decision in plan.decisions {
    match decision.action {
      @plan.EditorialAction::Include => selected = selected + 1
      @plan.EditorialAction::MergeInto(_) => merged = merged + 1
      @plan.EditorialAction::Omit => ()
    }
  }
  let omitted_raw = candidate_count - selected - merged
  let omitted = if omitted_raw < 0 { 0 } else { omitted_raw }
  (selected, merged, omitted)
}

///|
/// Build one validated reporting summary. Returns `None` only if the summary
/// itself violates the reporting contract (defensive; never expected).
fn planning_summary_of(
  outcome : String,
  prompt_version : String,
  structure_key : String,
  proposal_hash : String,
  candidate_count : Int32,
  prompt_unit_count : Int32,
  selected_count : Int32,
  merged_count : Int32,
  omitted_count : Int32,
  rejected_count : Int32,
  fallback_reason : String?,
  suggested_page_count : Int32?,
  planner_input_tokens : Int64,
  planner_output_tokens : Int64,
) -> @reporting.EditorialPlanningSummary? {
  let result = @reporting.EditorialPlanningSummary::make(
    "llm", outcome, prompt_version, structure_key, proposal_hash, candidate_count,
    prompt_unit_count, selected_count, merged_count, omitted_count, rejected_count,
    fallback_reason, suggested_page_count, planner_input_tokens, planner_output_tokens,
  )
  match result {
    Ok(summary) => Some(summary)
    Err(_) => None
  }
}

///|
/// Construct the single strict-JSON planning request.
fn build_editorial_request(
  options : GenerateOptions,
  visible_units : Array[@plan.EditorialUnit],
  total_units : Int32,
  page_cap : Int32,
  output_tokens : Int32,
) -> Result[@spi.ModelRequest, UseCaseError] {
  let system_text = @plan.editorial_plan_system_prompt()
  let user_text = @plan.editorial_plan_user_prompt(
    options.language,
    visible_units,
    total_units,
    page_cap,
  )
  let system_msg = match
    @spi.Message::make(@spi.MessageRole::System, system_text, None) {
    Ok(m) => m
    Err(e) => return Err(from_spi(e))
  }
  let user_msg = match
    @spi.Message::make(@spi.MessageRole::User, user_text, None) {
    Ok(m) => m
    Err(e) => return Err(from_spi(e))
  }
  let req_r = @spi.ModelRequest::make(
    options.run_id + ":editorial-plan",
    options.model_name,
    None,
    Some(@plan.EDITORIAL_SCHEMA),
    Some(options.language),
    Some(0.0),
    Some(output_tokens),
    [system_msg, user_msg],
  )
  match req_r {
    Ok(r) => Ok(r)
    Err(e) => Err(from_spi(e))
  }
}

///|
/// Shared planning entry point (ADR-023).
///
/// * `deterministic`: historical `core:plan::plan` behaviour, zero extra model
///   calls and no editorial summary (existing report bytes unchanged).
/// * `llm`: reuse a matching persisted plan when offered; otherwise call the
///   planner once (when `allow_model_call` is true), validate/normalise the
///   response in core and expand it with `plan_with_editorial`. Any failure
///   falls back to the deterministic plan with an explicit warning; only
///   cancellation aborts the run. The planning call is budget-reserved and
///   settled like every other model attempt and its token usage is returned
///   for the run's totals/report.
fn[
  G,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] plan_for_run(
  services : Services[G, M, E, P],
  options : GenerateOptions,
  snapshot : @model.Snapshot,
  graph : @graph.PackageGraph,
  ledger : @runner.BudgetLedger,
  retry_policy : @runner.RetryPolicy,
  run_id : String,
  seq : Array[Int32],
  warnings : Array[String],
  cancel : C,
  allow_model_call : Bool,
) -> Result[PlanningOutcome, UseCaseError] {
  let page_cap = @plan.effective_page_cap_for(
    snapshot,
    options.max_pages,
    options.planning,
  )
  let budget_limit = @plan.BudgetLimit::make(
    options.budget.max_tokens(),
    options.budget.max_cost_cents(),
    page_cap,
  )
  let plan_input = @plan.PlanInput::make(
      snapshot,
      graph,
      options.scope,
      budget_limit,
      options.model_name,
    )
    .with_max_deep_packages(options.max_deep_packages)
    .with_thin_thresholds(options.thin_max_files, options.thin_max_bytes)

  match options.planning {
    @plan.PlanningMode::Deterministic => {
      let plan_result = @plan.plan(
        plan_input,
        options.bytes_per_token,
        options.price_per_1k,
      )
      Ok(PlanningOutcome::{
        plan_result,
        editorial_plan: None,
        summary: None,
        input_tokens: 0L,
        output_tokens: 0L,
      })
    }
    @plan.PlanningMode::Llm => {
      let units = @plan.editorial_units(
        plan_input,
        options.bytes_per_token,
        options.price_per_1k,
      )
      let structure_key = @plan.editorial_structure_key(plan_input)
      // Reuse a matching persisted plan before considering any model call.
      let reusable : @plan.EditorialPlan? = match
        options.previous_editorial_plan {
        Some(previous) =>
          if previous.prompt_version == @plan.EDITORIAL_PROMPT_VERSION &&
            previous.model == options.model_name &&
            previous.structure_key == structure_key &&
            @plan.editorial_plan_unit_ids_valid(previous, units) {
            Some(previous)
          } else {
            None
          }
        None => None
      }
      match reusable {
        Some(previous) => {
          let plan_result = @plan.plan_with_editorial(
            plan_input,
            options.bytes_per_token,
            options.price_per_1k,
            previous,
          )
          let (selected, merged, omitted) = plan_counts_of(
            previous,
            units.length(),
          )
          let summary = planning_summary_of(
            "reused",
            previous.prompt_version,
            structure_key,
            previous.proposal_hash,
            units.length(),
            units.length(),
            selected,
            merged,
            omitted,
            previous.rejected_count(),
            None,
            previous.suggested_page_count,
            0L,
            0L,
          )
          let _ = match summary {
            Some(_) =>
              emit_planning_decision(
                services.progress,
                run_id,
                seq,
                "reused",
                units.length(),
                units.length(),
                selected,
                merged,
                omitted,
                previous.rejected_count(),
              )
            None => ()
          }
          Ok(PlanningOutcome::{
            plan_result,
            editorial_plan: Some(previous),
            summary,
            input_tokens: 0L,
            output_tokens: 0L,
          })
        }
        None => {
          // No model call allowed (dry-run / no-change) or nothing to select:
          // deterministic expansion without spending budget.
          if !allow_model_call || units.length() == 0 {
            let reason = if units.length() == 0 {
              "no-candidate-units"
            } else {
              "no-model-call"
            }
            let plan_result = @plan.plan(
              plan_input,
              options.bytes_per_token,
              options.price_per_1k,
            )
            warnings.push(
              "editorial planner skipped (" +
              reason +
              "); using deterministic plan",
            )
            let summary = planning_summary_of(
              "skipped",
              @plan.EDITORIAL_PROMPT_VERSION,
              structure_key,
              "",
              units.length(),
              0,
              0,
              0,
              0,
              0,
              Some(reason),
              None,
              0L,
              0L,
            )
            let _ = match summary {
              Some(_) =>
                emit_planning_decision(
                  services.progress,
                  run_id,
                  seq,
                  "skipped",
                  units.length(),
                  0,
                  0,
                  0,
                  0,
                  0,
                )
              None => ()
            }
            return Ok(PlanningOutcome::{
              plan_result,
              editorial_plan: None,
              summary,
              input_tokens: 0L,
              output_tokens: 0L,
            })
          }
          // Bounded model call with deterministic fallback.
          let caps = services.model.capabilities()
          let output_tokens = @plan.editorial_plan_output_tokens(
            caps.max_output_tokens,
          )
          let mut mut_input_tokens : Int64 = 0L
          let mut mut_output_tokens : Int64 = 0L
          let mut fallback_reason : String? = None
          let mut accepted : @plan.EditorialPlan? = None
          let mut prompt_count = 0
          if output_tokens < @plan.EDITORIAL_OUTPUT_TOKENS_MIN {
            fallback_reason = Some("provider-output-too-small")
          } else {
            let limit = @plan.editorial_visible_unit_limit(
              units.length(),
              caps.context_window,
              output_tokens,
            )
            if limit <= 0 {
              fallback_reason = Some("context-window")
            } else {
              let visible = @plan.editorial_prompt_units(units, limit)
              prompt_count = visible.length()
              match
                build_editorial_request(
                  options,
                  visible,
                  units.length(),
                  page_cap,
                  output_tokens,
                ) {
                Err(e) =>
                  match e {
                    Cancelled => return Err(Cancelled)
                    _ => fallback_reason = Some("request-error")
                  }
                Ok(request) => {
                  // Conservative worst-case reservation for the planning call.
                  let mut prompt_chars = 0
                  for message in request.messages() {
                    prompt_chars = prompt_chars + message.content().length()
                  }
                  let estimated_input = prompt_chars / 4 + 64
                  if caps.context_window > 0 &&
                    estimated_input + output_tokens > caps.context_window {
                    fallback_reason = Some("context-window")
                  } else {
                    let worst_tokens = @plan.estimate_attempt_reserve_tokens(
                      prompt_chars.to_int64(),
                      output_tokens.to_int64(),
                    )
                    let worst_cost = @plan.estimate_cost_cents(
                      worst_tokens,
                      options.price_per_1k,
                    )
                    let attempt = model_attempt_with_retry(
                      services,
                      retry_policy,
                      ledger,
                      request,
                      run_id + ":editorial-plan",
                      worst_tokens,
                      worst_cost,
                      options.price_per_1k,
                      run_id,
                      "editorial-plan",
                      seq,
                      warnings,
                      cancel,
                      None,
                    )
                    match attempt {
                      Err(Cancelled) => return Err(Cancelled)
                      Err(e) => {
                        let reason = match e {
                          BudgetExhausted(_) => "budget-exhausted"
                          _ => "provider-error"
                        }
                        fallback_reason = Some(reason)
                      }
                      Ok(response) => {
                        let usage = response.usage()
                        mut_input_tokens = mut_input_tokens +
                          usage.input_tokens().to_int64()
                        mut_output_tokens = mut_output_tokens +
                          usage.output_tokens().to_int64()
                        if response.finish_reason() is @spi.FinishReason::Length {
                          fallback_reason = Some("truncated")
                        } else {
                          match
                            @plan.parse_editorial_response(
                              response.text(),
                              options.model_name,
                              structure_key,
                              visible,
                            ) {
                            Ok(plan) => accepted = Some(plan)
                            Err(reason) => fallback_reason = Some(reason)
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
          match accepted {
            Some(plan) => {
              let plan_result = @plan.plan_with_editorial(
                plan_input,
                options.bytes_per_token,
                options.price_per_1k,
                plan,
              )
              let (selected, merged, omitted) = plan_counts_of(
                plan,
                units.length(),
              )
              let rejected = plan.rejected_count()
              if rejected > 0 {
                warnings.push(
                  "editorial planner neutralized " +
                  rejected.to_string() +
                  " invalid decision(s)",
                )
              }
              let summary = planning_summary_of(
                "accepted",
                plan.prompt_version,
                structure_key,
                plan.proposal_hash,
                units.length(),
                prompt_count,
                selected,
                merged,
                omitted,
                rejected,
                None,
                plan.suggested_page_count,
                mut_input_tokens,
                mut_output_tokens,
              )
              let _ = match summary {
                Some(_) =>
                  emit_planning_decision(
                    services.progress,
                    run_id,
                    seq,
                    "accepted",
                    units.length(),
                    prompt_count,
                    selected,
                    merged,
                    omitted,
                    rejected,
                  )
                None => ()
              }
              Ok(PlanningOutcome::{
                plan_result,
                editorial_plan: Some(plan),
                summary,
                input_tokens: mut_input_tokens,
                output_tokens: mut_output_tokens,
              })
            }
            None => {
              let reason = match fallback_reason {
                Some(r) => r
                None => "unknown"
              }
              let plan_result = @plan.plan(
                plan_input,
                options.bytes_per_token,
                options.price_per_1k,
              )
              warnings.push(
                "editorial planner fallback (" +
                reason +
                "); using deterministic plan",
              )
              let summary = planning_summary_of(
                "fallback",
                @plan.EDITORIAL_PROMPT_VERSION,
                structure_key,
                "",
                units.length(),
                prompt_count,
                0,
                0,
                0,
                0,
                Some(reason),
                None,
                mut_input_tokens,
                mut_output_tokens,
              )
              let _ = match summary {
                Some(_) =>
                  emit_planning_decision(
                    services.progress,
                    run_id,
                    seq,
                    "fallback",
                    units.length(),
                    prompt_count,
                    0,
                    0,
                    0,
                    0,
                  )
                None => ()
              }
              Ok(PlanningOutcome::{
                plan_result,
                editorial_plan: None,
                summary,
                input_tokens: mut_input_tokens,
                output_tokens: mut_output_tokens,
              })
            }
          }
        }
      }
    }
  }
}
