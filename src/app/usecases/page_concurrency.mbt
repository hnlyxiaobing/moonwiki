///|
priv enum PrefetchedAttempt {
  CacheHit(@spi.ModelResponse)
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
