// ADR-022 adaptive per-page generation recovery shared by generate, update and
// incremental update. Each adaptive round still goes through the existing
// provider-retry helper (fresh reserve/settle per attempt); this layer only
// decides whether a bounded second/third request can recover a truncation or
// an invalid/blocked output.
//
// Bounded policy: at most 3 adaptive rounds per page (ADR-022/059).
//   1. initial request (contract-driven budget; compact prompt when the
//      available output room is below the contract target);
//   2. on FinishReason::Length: escalate once only when a declared provider
//      limit is higher than the current request and no explicit override is
//      active; otherwise compact retry; on malformed/invalid/blocked output:
//      a targeted correction retry (fixed instructions/codes only);
//   3. remaining adaptive round: compact retry after an escalated truncation,
//      or a second targeted correction retry (at most two repairs within the
//      three-round budget) before withholding the page.
// All returned response usage is accumulated so the caller's totals include
// every adaptive attempt; unknown-usage attempts still flow through the ledger.

///|
priv enum PageRunOutcome {
  PageAccepted(ProcessedPage)
  /// Hybrid page published from deterministic base + accepted slots while one
  /// or more slots fell back to deterministic content (fallback slot ids, fixed
  /// reason tag).
  PageSlotFallback(ProcessedPage, Array[String], String)
  PageWithheld(String, ProcessedPage?)
  PageCancelled
  PageBudgetExhausted(String)
  /// Model failure message + coarse infrastructure failure category (used by
  /// the run-level circuit breaker; "other" for non-infrastructure failures).
  PageModelFailed(String, String)
}

///|
priv struct PageRunResult {
  outcome : PageRunOutcome
  input_tokens : Int64
  output_tokens : Int64
  /// Number of deterministic-compiler blocks contained in the accepted page
  /// (0 for pure model pages). Used only for the additive report generation
  /// ratio (ADR-033 Phase 4).
  deterministic_blocks : Int32
  /// Number of model-authored (hybrid slot) blocks contained in the accepted
  /// page (0 for deterministic/fallback pages).
  model_blocks : Int32
}

///|
fn PageRunResult::make(
  outcome : PageRunOutcome,
  input_tokens : Int64,
  output_tokens : Int64,
) -> PageRunResult {
  PageRunResult::{
    outcome,
    input_tokens,
    output_tokens,
    deterministic_blocks: 0,
    model_blocks: 0,
  }
}

///|
/// Build a result that records the deterministic/model block counts of the
/// accepted page (hybrid/deterministic paths).
fn PageRunResult::make_with_blocks(
  outcome : PageRunOutcome,
  input_tokens : Int64,
  output_tokens : Int64,
  deterministic_blocks : Int32,
  model_blocks : Int32,
) -> PageRunResult {
  PageRunResult::{
    outcome,
    input_tokens,
    output_tokens,
    deterministic_blocks,
    model_blocks,
  }
}

///|
fn[P : @spi.ProgressSink] emit_adaptive_retry_event(
  progress : P,
  run_id : String,
  seq : Array[Int32],
  page_id : String,
  attempt : Int32,
  class_label : String,
) -> Unit {
  emit_progress(
    progress,
    run_event(
      "model.retry",
      run_id,
      seq[0],
      "page=" +
      page_id +
      " attempt=" +
      attempt.to_string() +
      " delay_ms=0 class=" +
      class_label,
    ),
  )
  seq[0] = seq[0] + 1
}

///|
/// Targeted correction instruction for an adaptive repair retry (ADR-022; at
/// most two repairs within the three-round budget, ADR-059). `diagnostic` is
/// the content-free parse diagnostic code from ADR-024; it never contains
/// model text.
fn repair_instruction_for(reason : String, diagnostic : String?) -> String {
  if reason == "malformed-json" {
    match diagnostic {
      Some(code) =>
        if code == "unknown-field:evidence_ids" {
          "The previous reply was not valid strict PageIr JSON: an evidence_ids field appeared on a block type that does not accept it. A paragraph, heading or toc block must not carry evidence_ids (a paragraph accepts only type and text); use a claim block with type, kind, text and evidence_ids to attach evidence to prose, or a citation block for a standalone citation. Return exactly one JSON object matching the schema and the block field guide with no Markdown fences or extra text."
        } else {
          "The previous reply was not valid strict PageIr JSON (parse diagnostic: " +
          code +
          "). Follow the block field guide exactly: use only the listed keys for each block type. Return exactly one JSON object matching the schema with no Markdown fences or extra text."
        }
      None =>
        "The previous reply was not valid strict PageIr JSON. Return exactly one JSON object matching the schema with no Markdown fences or extra text."
    }
  } else if reason == "invalid-references" {
    "The previous reply referenced evidence that is not in this page's evidence pool. Use only evidence_id values listed in the evidence block and keep each fact evidence-backed. Return exactly one JSON object matching the schema with no Markdown fences or extra text."
  } else {
    "Return a strict PageIr JSON page that satisfies the page contract."
  }
}

///|
fn validation_repair_instruction(
  items : Array[@reporting.ValidationItem],
) -> String {
  let suffix = blocking_validation_diagnostic(items)
  let mut has_citation_leak = false
  for item in items {
    match item.severity() {
      @reporting.ValidationSeverity::Error =>
        if item.code() == "citation_id_leaked" {
          has_citation_leak = true
        }
      _ => ()
    }
  }
  if has_citation_leak {
    return "The previous reply failed blocking page validation" +
      suffix +
      ". Remove every bare evidence id, bare #Lx-Ly anchor and path:Lx-Ly citation-shaped text from prose; keep citations only through claim.evidence_ids or citation blocks, and describe line numbers in natural language. Use only the listed evidence_id values and return one complete strict PageIr JSON page with no Markdown fences or extra text."
  }
  "The previous reply failed blocking page validation" +
  suffix +
  ". Fix only those blocking findings and return a complete strict PageIr JSON page using only the listed evidence_id values."
}

///|
fn[
  G,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] generate_page_adaptive(
  services : Services[G, M, E, P],
  retry_policy : @runner.RetryPolicy,
  ledger : @runner.BudgetLedger,
  options : GenerateOptions,
  page_plan : @plan.PagePlan,
  ctx_pack : @context.ContextPack,
  phase_context : String,
  snapshot : @model.Snapshot,
  page_evidence : Array[@model.Evidence],
  available_sources : Int32,
  diagram_source : String?,
  system_diagram : @document.SystemDiagram?,
  reserve_id_base : String,
  seq : Array[Int32],
  warnings : Array[String],
  cancel : C,
  prefetched : PrefetchedAttempt?,
) -> PageRunResult {
  let provider_max = services.model.capabilities().max_output_tokens
  let budget_plan = @document.plan_page_output_tokens(
    page_plan.doc_kind(),
    options.language,
    options.max_output_tokens,
    provider_max,
  )
  let max_rounds = 3
  let max_repair_retries : Int32 = 2
  let mut round = 0
  let attempt_counter = [0]
  let mut output_tokens = budget_plan.request_tokens()
  let mut compact = budget_plan.compact()
  let mut escalated = false
  let mut compact_retried = false
  let mut repair_retries = 0
  let mut correction : String? = None
  let mut fallback_reason : String? = None
  let mut fallback_processed : ProcessedPage? = None
  let mut total_input : Int64 = 0L
  let mut total_output : Int64 = 0L
  let mut overshoot_warned = false
  let label = page_label(page_plan)
  while round < max_rounds {
    round = round + 1
    let request = match
      build_page_request(
        options, page_plan, ctx_pack, phase_context, output_tokens, compact, correction,
      ) {
      Ok(r) => r
      Err(e) =>
        return PageRunResult::make(
          PageModelFailed(e.message(), "other"),
          total_input,
          total_output,
        )
    }
    let round_base = if round == 1 {
      reserve_id_base
    } else {
      reserve_id_base + ":round-" + round.to_string()
    }
    let reserve_tokens = model_request_reserve_tokens(request)
    let reserve_cost = model_request_reserve_cost(
      reserve_tokens,
      options.price_per_1k,
    )
    let attempt = model_attempt_with_retry(
      services,
      retry_policy,
      ledger,
      request,
      round_base,
      reserve_tokens,
      reserve_cost,
      options.price_per_1k,
      options.run_id,
      page_plan.page_identity(),
      seq,
      warnings,
      cancel,
      if round == 1 {
        prefetched
      } else {
        None
      },
      attempt_counter~,
    )
    match attempt {
      Err(Cancelled) =>
        return PageRunResult::make(PageCancelled, total_input, total_output)
      Err(BudgetExhausted(msg)) =>
        return PageRunResult::make(
          PageBudgetExhausted(msg),
          total_input,
          total_output,
        )
      Err(e) =>
        match fallback_reason {
          Some(reason) => {
            warnings.push(
              label +
              ": recovery retry failed (" +
              e.message() +
              "); keeping the original withhold reason " +
              reason,
            )
            return PageRunResult::make(
              PageWithheld(reason, fallback_processed),
              total_input,
              total_output,
            )
          }
          None =>
            return PageRunResult::make(
              PageModelFailed(e.message(), model_failure_category(e)),
              total_input,
              total_output,
            )
        }
      Ok(resp) => {
        total_input = total_input + resp.usage().input_tokens().to_int64()
        total_output = total_output + resp.usage().output_tokens().to_int64()
        if !overshoot_warned && resp.usage().output_tokens() > output_tokens {
          overshoot_warned = true
          warnings.push(
            label +
            ": provider output_tokens " +
            resp.usage().output_tokens().to_string() +
            " exceeded requested max_output_tokens " +
            output_tokens.to_string(),
          )
        }
        let truncated = resp.finish_reason() is @spi.FinishReason::Length
        let reasoning_tokens = match services.reasoning_tracker {
          Some(t) => t.take_last_completed()
          None => None
        }
        if truncated {
          let reasoning_dominated = match reasoning_tokens {
            Some(rt) =>
              rt > 0 &&
              output_tokens > 0 &&
              rt.to_int64() * 2L >= output_tokens.to_int64()
            None => false
          }
          let rt_label = match reasoning_tokens {
            Some(rt) => rt.to_string()
            None => "unknown"
          }
          let body_overlength_confirmed = match reasoning_tokens {
            Some(rt) => rt >= 0 && !reasoning_dominated
            None => false
          }
          if reasoning_dominated {
            // ADR-043/050: reasoning budget exhaustion (reasoning_tokens >= 50%
            // of output budget with finish=length), NOT visible-body
            // overlength. Escalate headroom once, else at most one
            // reasoning-budget guidance retry that never switches a full
            // budget into compact mode or emits blind "shorten prose".
            let cap = if provider_max > 0 &&
              provider_max < @document.PAGE_OUTPUT_TOKENS_MAX {
              provider_max
            } else {
              @document.PAGE_OUTPUT_TOKENS_MAX
            }
            let ceiling = if options.max_output_tokens > 0 &&
              options.max_output_tokens < cap {
              options.max_output_tokens
            } else {
              cap
            }
            let doubled = if output_tokens > ceiling / 2 {
              ceiling
            } else {
              output_tokens * 2
            }
            let candidate = if budget_plan.preferred_tokens() > doubled {
              budget_plan.preferred_tokens()
            } else {
              doubled
            }
            let next = if candidate > ceiling { ceiling } else { candidate }
            if !escalated && round < max_rounds && next > output_tokens {
              escalated = true
              fallback_reason = Some("truncated-output")
              warnings.push(
                label +
                ": reasoning-dominated output truncation at max_output_tokens=" +
                output_tokens.to_string() +
                " (reasoning_tokens=" +
                rt_label +
                "); escalating budget to " +
                next.to_string(),
              )
              emit_adaptive_retry_event(
                services.progress,
                options.run_id,
                seq,
                page_plan.page_identity(),
                attempt_counter[0],
                "truncated-output",
              )
              output_tokens = next
              continue
            }
            if !compact_retried && round < max_rounds {
              compact_retried = true
              fallback_reason = Some("truncated-output")
              correction = Some(
                "The previous response spent most of its output token budget on internal reasoning (finish_reason=length). Keep internal reasoning well under half of the output token budget and emit the complete strict PageIr JSON directly with every required section and valid evidence_id citations.",
              )
              warnings.push(
                label +
                ": reasoning-dominated output truncation at max_output_tokens=" +
                output_tokens.to_string() +
                " (reasoning_tokens=" +
                rt_label +
                "); retrying once with reasoning-budget guidance instead of blind shorten-prose",
              )
              emit_adaptive_retry_event(
                services.progress,
                options.run_id,
                seq,
                page_plan.page_identity(),
                attempt_counter[0],
                "truncated-output",
              )
              continue
            }
            return PageRunResult::make(
              PageWithheld("truncated-output", None),
              total_input,
              total_output,
            )
          }
          let can_escalate = !escalated &&
            !compact &&
            options.max_output_tokens <= 0 &&
            provider_max > output_tokens &&
            round < max_rounds
          if can_escalate {
            let doubled = if output_tokens >
              @document.PAGE_OUTPUT_TOKENS_MAX / 2 {
              @document.PAGE_OUTPUT_TOKENS_MAX
            } else {
              output_tokens * 2
            }
            let candidate = if budget_plan.preferred_tokens() > doubled {
              budget_plan.preferred_tokens()
            } else {
              doubled
            }
            let next = if candidate > provider_max {
              provider_max
            } else if candidate > @document.PAGE_OUTPUT_TOKENS_MAX {
              @document.PAGE_OUTPUT_TOKENS_MAX
            } else {
              candidate
            }
            escalated = true
            fallback_reason = Some("truncated-output")
            warnings.push(
              label +
              ": truncated-output at max_output_tokens=" +
              output_tokens.to_string() +
              "; retrying with declared provider budget " +
              next.to_string(),
            )
            emit_adaptive_retry_event(
              services.progress,
              options.run_id,
              seq,
              page_plan.page_identity(),
              attempt_counter[0],
              "truncated-output",
            )
            output_tokens = next
            continue
          }
          if !compact_retried &&
            round < max_rounds &&
            (
              compact ||
              output_tokens < budget_plan.required_tokens() ||
              body_overlength_confirmed
            ) {
            // Compact retry at unchanged budget only when the budget itself
            // is compact or visible-body overlength is positively measured
            // (low reasoning share). Never blind on a full budget (ADR-050).
            compact_retried = true
            compact = true
            fallback_reason = Some("truncated-output")
            correction = Some(
              "The previous response was truncated by the output limit. Return a compact page that fits: keep every required section heading and evidence-backed citations, and shorten prose.",
            )
            warnings.push(
              label +
              ": truncated-output at max_output_tokens=" +
              output_tokens.to_string() +
              "; retrying once with compact completeness" +
              (if provider_max <= 0 && options.max_output_tokens <= 0 {
                "; provider output limit is unknown; declare model.max_output_tokens in user config or pass --max-output-tokens"
              } else {
                ""
              }),
            )
            emit_adaptive_retry_event(
              services.progress,
              options.run_id,
              seq,
              page_plan.page_identity(),
              attempt_counter[0],
              "truncated-output",
            )
            continue
          }
          if !compact_retried && round < max_rounds {
            warnings.push(
              label +
              ": truncated-output at max_output_tokens=" +
              output_tokens.to_string() +
              "; skipping blind same-budget compact retry (reasoning_tokens unreported and budget already meets full contract)" +
              (if options.max_output_tokens > 0 {
                "; raise/remove --max-output-tokens or set --reasoning-effort low for reasoning-heavy models"
              } else if provider_max <= 0 {
                "; provider output limit is unknown; declare model.max_output_tokens in user config or pass --max-output-tokens"
              } else {
                ""
              }),
            )
          }
          return PageRunResult::make(
            PageWithheld("truncated-output", None),
            total_input,
            total_output,
          )
        }
        let withhold = output_withhold_check(
          resp.text(),
          snapshot,
          page_evidence,
          available_sources,
          false,
        )
        match withhold.reason {
          Some(reason) =>
            if (reason == "malformed-json" || reason == "invalid-references") &&
              repair_retries < max_repair_retries &&
              round < max_rounds {
              repair_retries = repair_retries + 1
              let retry_phrase = if repair_retries == 1 {
                "retrying once with a correction instruction"
              } else {
                "retrying again with a correction instruction"
              }
              correction = Some(
                repair_instruction_for(reason, withhold.diagnostic),
              )
              fallback_reason = Some(reason)
              warnings.push(
                label +
                ": model output withheld (" +
                reason +
                "); " +
                retry_phrase,
              )
              match withhold.diagnostic {
                Some(code) =>
                  warnings.push(label + ": malformed-json diagnostic " + code)
                None => ()
              }
              emit_adaptive_retry_event(
                services.progress,
                options.run_id,
                seq,
                page_plan.page_identity(),
                attempt_counter[0],
                reason,
              )
              continue
            } else {
              match withhold.diagnostic {
                Some(code) =>
                  warnings.push(label + ": malformed-json diagnostic " + code)
                None => ()
              }
              return PageRunResult::make(
                PageWithheld(reason, None),
                total_input,
                total_output,
              )
            }
          None => ()
        }
        let compact_min = if compact {
          Some(
            @document.page_compact_min_chars(
              page_plan.doc_kind(),
              options.language,
              output_tokens,
            ),
          )
        } else {
          None
        }
        let processed = match
          process_page_output(
            resp.text(),
            snapshot,
            page_evidence,
            available_sources,
            options.output_format,
            options,
            page_plan,
            diagram_source?,
            system_diagram?,
            compact_min_chars?=compact_min,
          ) {
          Ok(value) => value
          Err(reason) =>
            return PageRunResult::make(
              PageWithheld(reason, None),
              total_input,
              total_output,
            )
        }
        if !processed.validation_ok {
          if repair_retries < max_repair_retries && round < max_rounds {
            repair_retries = repair_retries + 1
            let retry_phrase = if repair_retries == 1 {
              "retrying once with a correction instruction"
            } else {
              "retrying again with a correction instruction"
            }
            correction = Some(
              validation_repair_instruction(processed.validation_items),
            )
            fallback_reason = Some("validation-failed")
            fallback_processed = Some(processed)
            warnings.push(
              label +
              ": model output withheld (validation-failed)" +
              blocking_validation_diagnostic(processed.validation_items) +
              "; " +
              retry_phrase,
            )
            emit_adaptive_retry_event(
              services.progress,
              options.run_id,
              seq,
              page_plan.page_identity(),
              attempt_counter[0],
              "validation-failed",
            )
            continue
          }
          return PageRunResult::make(
            PageWithheld("validation-failed", Some(processed)),
            total_input,
            total_output,
          )
        }
        return PageRunResult::make(
          PageAccepted(processed),
          total_input,
          total_output,
        )
      }
    }
  }
  PageRunResult::make(
    PageWithheld("truncated-output", None),
    total_input,
    total_output,
  )
}
