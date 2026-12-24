// ADR-029 parent-side opt-in page concurrency.
//
// The parent process pre-builds the first adaptive-round request for each
// eligible `llm` page in a ready chunk, performs cache lookup and budget
// reservation, then submits the requests as one worker batch. Results are
// settled/released immediately by the parent (never in the worker) and later
// consumed in deterministic Plan order by `generate_page_adaptive`. Cache
// misses/hits and adaptive retry rounds keep the exact serial semantics; the
// serial path never calls this module.

///|
/// First-round outcome pre-fetched by the parent for one Llm page. Ledger
/// reserve/settle/release_unknown has already been performed by the parent.
priv enum PrefetchedAttempt {
  /// Cache hit (zero usage, no provider call, no budget reservation).
  CacheHit(@spi.ModelResponse)
  /// Provider result (already settled on success or release_unknown on error),
  /// an optional cache warning-miss diagnostic to surface in page order, and
  /// the worker-reported `reasoning_tokens` diagnostic for this attempt
  /// (ADR-043; `None` on error/absent, never reused across indices), plus the
  /// worker-measured `elapsed_ms` of `provider_complete` (prefetch runs before
  /// `model.attempt.start` is emitted, so `ts` diff alone would read ~0 ms).
  FirstAttempt(
    Result[@spi.ModelResponse, UseCaseError],
    String?,
    Int32?,
    Int64?,
  )
}

///|
priv struct LlmPrefetchCandidate {
  key : String
  reserve_base : String
  page_plan : @plan.PagePlan
  pack : @context.ContextPack
  phase_context : String
}

///|
priv struct PendingLlmAttempt {
  key : String
  reserve_id : String
  cache_warning : String?
  request : @spi.ModelRequest
}

///|
/// Effective ADR-029 worker page concurrency: the CLI clamps explicit values
/// above 4 to 4; clamping here as well keeps library callers within the same
/// documented ceiling.
fn effective_page_concurrency(options : GenerateOptions) -> Int32 {
  let raw = options.concurrency
  if raw < 1 {
    1
  } else if raw > 4 {
    4
  } else {
    raw
  }
}

///|
fn[G, M, E, P] page_concurrency_enabled(
  services : Services[G, M, E, P],
  options : GenerateOptions,
) -> Bool {
  effective_page_concurrency(options) > 1 &&
  options.generator is @document.GeneratorMode::Llm &&
  (match services.page_worker {
    Some(_) => true
    None => false
  })
}

///|
/// Prefetch one bounded batch of eligible Llm pages. The caller passes at most
/// `concurrency` candidates belonging to the same deterministic ready chunk;
/// all reservations are settled/released before returning so cancellation and
/// errors never leave pending budget behind.
fn[G, M : @spi.ModelProvider, E, P, C : @spi.CancellationToken] prefetch_llm_batch(
  services : Services[G, M, E, P],
  options : GenerateOptions,
  ledger : @runner.BudgetLedger,
  candidates : Array[LlmPrefetchCandidate],
  concurrency : Int32,
  cancel : C,
) -> Map[String, PrefetchedAttempt] {
  let out : Map[String, PrefetchedAttempt] = Map([])
  let pending : Array[PendingLlmAttempt] = []
  let runner = match services.page_worker {
    Some(value) => value
    None => return out
  }
  let provider_max = services.model.capabilities().max_output_tokens
  for candidate in candidates {
    if cancel.is_cancelled() {
      continue
    }
    let page_plan = candidate.page_plan
    let budget_plan = @document.plan_page_output_tokens(
      page_plan.doc_kind(),
      options.language,
      options.max_output_tokens,
      provider_max,
    )
    let output_tokens = budget_plan.request_tokens()
    let compact = budget_plan.compact()
    let request = match
      build_page_request(
        options,
        page_plan,
        candidate.pack,
        candidate.phase_context,
        output_tokens,
        compact,
        None,
      ) {
      Ok(value) => value
      // Build failures are reproduced by the serial adaptive path (no model
      // call, no reservation) when the page is processed.
      Err(_) => continue
    }
    let mut cache_warning : String? = None
    let mut cache_hit : @spi.ModelResponse? = None
    match services.model_cache {
      Some(hooks) =>
        match hooks.load(request) {
          Hit(response) => cache_hit = Some(response)
          Miss => ()
          WarningMiss(warning) => cache_warning = Some(warning)
        }
      None => ()
    }
    match cache_hit {
      Some(response) => out.set(candidate.key, CacheHit(response))
      None => {
        let reserve_id = candidate.reserve_base + ":attempt-1"
        let reserve_tokens = model_request_reserve_tokens(request)
        let reserve_cost = model_request_reserve_cost(
          reserve_tokens,
          options.price_per_1k,
        )
        match ledger.reserve(reserve_id, reserve_tokens, reserve_cost) {
          Ok(_) =>
            pending.push(PendingLlmAttempt::{
              key: candidate.key,
              reserve_id,
              cache_warning,
              request,
            })
          Err(e) =>
            out.set(
              candidate.key,
              FirstAttempt(Err(from_runner(e)), cache_warning, None, None),
            )
        }
      }
    }
  }
  if pending.length() == 0 {
    return out
  }
  let requests : Array[@spi.ModelRequest] = []
  for item in pending {
    requests.push(item.request)
  }
  let skipped = cancel.is_cancelled()
  let batch : (Array[Result[@spi.ModelResponse, @spi.SpiError]], Array[Int32?]) = if skipped {
    ignore(runner.take_batch_reasoning())
    ignore(runner.take_batch_elapsed_ms())
    ([], [])
  } else {
    let r = runner.run_batch(requests, concurrency, fn() {
      cancel.is_cancelled()
    })
    (r, runner.take_batch_reasoning())
  }
  let batch_elapsed : Array[Int64?] = if skipped {
    []
  } else {
    runner.take_batch_elapsed_ms()
  }
  let results = batch.0
  let batch_reasoning = batch.1
  let mut index = 0
  while index < pending.length() {
    let item = pending[index]
    let rt : Int32? = if index < batch_reasoning.length() {
      batch_reasoning[index]
    } else {
      None
    }
    let el_ms : Int64? = if index < batch_elapsed.length() {
      batch_elapsed[index]
    } else {
      None
    }
    let result : Result[@spi.ModelResponse, @spi.SpiError] = if index <
      results.length() {
      results[index]
    } else if cancel.is_cancelled() {
      Err(@spi.SpiError::Cancelled)
    } else {
      // No worker result without cancellation: record as an unknown-usage
      // infrastructure failure, never as a silent zero.
      Err(@spi.SpiError::Provider("fatal_transport|0|0|worker-missing-result"))
    }
    match result {
      Ok(response) => {
        let tokens = response.usage().total_tokens().to_int64()
        let cost = @plan.estimate_cost_cents(tokens, options.price_per_1k)
        let _ = ledger.settle(item.reserve_id, tokens, cost)
        out.set(
          item.key,
          FirstAttempt(Ok(response), item.cache_warning, rt, el_ms),
        )
      }
      Err(error) => {
        let _ = ledger.release_unknown(item.reserve_id)
        out.set(
          item.key,
          FirstAttempt(Err(from_spi(error)), item.cache_warning, None, el_ms),
        )
      }
    }
    index = index + 1
  }
  out
}
